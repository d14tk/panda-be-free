@preconcurrency import CoreBluetooth
import Foundation
import Observation
import PandaLogger

/// Prints on a NIIMBOT M2 over Bluetooth.
@MainActor
@Observable
public final class NiimbotPrinter: NSObject {
    public struct Device: Identifiable, Hashable, Sendable {
        public let id: UUID
        public let name: String
    }

    private struct Waiter {
        let number: Int
        let response: UInt8
        let continuation: CheckedContinuation<NiimbotPacket, any Error>
    }

    /// 48 mm at 300 dpi, rounded down to full bytes
    public static let maximumWidth = 560
    private static let supportedModel = 4608
    private static let service = CBUUID(string: "e7810a71-73ae-499d-8c15-faa9aef0c3f2")

    public private(set) var devices: [Device] = []
    /// nil until Bluetooth has reported its state
    public private(set) var isBluetoothAvailable: Bool?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var characteristic: CBCharacteristic?
    @ObservationIgnored private var pendingServices = 0
    @ObservationIgnored private var buffer: [UInt8] = []
    @ObservationIgnored private var isScanning = false

    @ObservationIgnored private var linking: CheckedContinuation<Void, any Error>?
    @ObservationIgnored private var waiter: Waiter?
    @ObservationIgnored private var waiterNumber = 0
    /// Reported by the printer without being asked
    @ObservationIgnored private var printError: LabelPrinterError?

    override public init() {
        super.init()
    }

    // MARK: - Search

    /// The first call asks for the Bluetooth permission.
    public func startScan() {
        isScanning = true
        if let central {
            scan(central)
        } else {
            central = CBCentralManager(delegate: self, queue: .main)
        }
    }

    public func stopScan() {
        isScanning = false
        if central?.state == .poweredOn { central?.stopScan() }
    }

    private func scan(_ central: CBCentralManager) {
        guard isScanning, central.state == .poweredOn else { return }
        // The printer doesn't always advertise its service, so the name has to do
        central.scanForPeripherals(withServices: nil)
    }

    // MARK: - Print

    /// Returns when all labels are printed.
    /// - Parameter progress: 0 to 1
    public func print(_ bitmap: LabelBitmap, copies: Int, on device: UUID, progress: (Double) -> Void) async throws {
        guard let central, central.state == .poweredOn else { throw LabelPrinterError.bluetoothUnavailable }
        guard let peripheral = peripherals[device] else { throw LabelPrinterError.disconnected }
        central.stopScan()
        defer {
            disconnect()
            scan(central)
        }

        try await link(to: peripheral, central)
        try await send(NiimbotPacket.Request.connect, expecting: NiimbotPacket.Response.connect)
        let model = try await send(NiimbotPacket.Request.printerInfo, [8], expecting: NiimbotPacket.Response.modelID).data
        let modelID = model.count == 1 ? Int(model[0]) << 8 : model.reduce(0) { $0 << 8 | Int($1) }
        appLog(.info, category: "Labels", "NIIMBOT model \(modelID)")
        guard modelID == Self.supportedModel else { throw LabelPrinterError.unsupportedModel(modelID) }

        let head = await headWidth()
        guard head == 0 || bitmap.width <= head else { throw LabelPrinterError.labelTooWide }

        do {
            try await sendJob(bitmap, copies: copies, headWidth: head, progress: progress)
        } catch {
            // Otherwise the printer waits for the rest of the job
            _ = try? await send(NiimbotPacket.Request.printEnd, expecting: NiimbotPacket.Response.printEnd)
            throw error
        }
        try await send(NiimbotPacket.Request.printEnd, expecting: NiimbotPacket.Response.printEnd)
    }

    /// Dots of the print head, 0 if the printer doesn't tell.
    private func headWidth() async -> Int {
        let info = try? await send(NiimbotPacket.Request.heartbeat, [3], expecting: NiimbotPacket.Response.heartbeatPrinterInfo)
        guard let data = info?.data, data.count == 10 else { return 0 }
        return Int(data[4]) << 8 | Int(data[5])
    }

    private func sendJob(_ bitmap: LabelBitmap, copies: Int, headWidth: Int, progress: (Double) -> Void) async throws {
        typealias Request = NiimbotPacket.Request
        typealias Response = NiimbotPacket.Response
        let count = NiimbotPacket.number(copies)

        printError = nil
        try await send(Request.density, [3], expecting: Response.density)
        // Labels with gaps
        try await send(Request.labelType, [1], expecting: Response.labelType)
        try await send(Request.printStart, count + [0, 0, 0, 0, 0], expecting: Response.printStart)
        try await send(Request.pageStart, expecting: Response.pageStart, timeout: .seconds(10))
        let columns = (bitmap.width + 7) / 8 * 8
        try await send(
            Request.pageSize,
            NiimbotPacket.number(bitmap.height) + NiimbotPacket.number(columns) + count,
            expecting: Response.pageSize,
            timeout: .seconds(10)
        )

        let rows = NiimbotPacket.image(bitmap, headWidth: headWidth)
        for (index, row) in rows.enumerated() {
            try await write(row)
            progress(Double(index + 1) / Double(rows.count) * 0.5)
        }
        try await send(Request.pageEnd, expecting: Response.pageEnd, timeout: .seconds(10))

        // Give up if no label comes out for a while
        var lastPage = -1
        var lastChange = ContinuousClock.now
        while true {
            let status = try await send(Request.printStatus, expecting: Response.printStatus, timeout: .seconds(5)).data
            guard status.count >= 4 else { throw LabelPrinterError.timeout }
            if status.count == 10, status[6] != 0 { throw LabelPrinterError.printer(Int(status[6])) }
            let page = Int(status[0]) << 8 | Int(status[1])
            progress(0.5 + min(Double(page) / Double(copies), 1) * 0.5)
            if page >= copies { return }
            if page != lastPage {
                lastPage = page
                lastChange = .now
            } else if ContinuousClock.now - lastChange > .seconds(30) {
                throw LabelPrinterError.timeout
            }
            try await Task.sleep(for: .milliseconds(300))
        }
    }

    // MARK: - Connection

    private func link(to peripheral: CBPeripheral, _ central: CBCentralManager) async throws {
        buffer = []
        characteristic = nil
        self.peripheral = peripheral
        peripheral.delegate = self

        let timer = Task {
            try await Task.sleep(for: .seconds(15))
            finishLinking(.failure(LabelPrinterError.timeout))
        }
        defer { timer.cancel() }
        try await withCheckedThrowingContinuation { continuation in
            linking = continuation
            central.connect(peripheral)
        }
    }

    private func finishLinking(_ result: Result<Void, any Error>) {
        linking?.resume(with: result)
        linking = nil
    }

    private func disconnect() {
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        connectionEnded()
    }

    private func connectionEnded() {
        peripheral = nil
        characteristic = nil
        finishLinking(.failure(LabelPrinterError.disconnected))
        finishWaiting(.failure(LabelPrinterError.disconnected))
    }

    // MARK: - Packets

    @discardableResult
    private func send(
        _ command: UInt8, _ data: [UInt8] = [1], expecting response: UInt8, timeout: Duration = .seconds(3)
    ) async throws -> NiimbotPacket {
        try await write(NiimbotPacket(command, data))
        waiterNumber += 1
        let number = waiterNumber
        let timer = Task {
            try await Task.sleep(for: timeout)
            guard waiter?.number == number else { return }
            finishWaiting(.failure(LabelPrinterError.timeout))
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiter = Waiter(number: number, response: response, continuation: continuation)
        }
    }

    private func finishWaiting(_ result: Result<NiimbotPacket, any Error>) {
        waiter?.continuation.resume(with: result)
        waiter = nil
    }

    private func write(_ packet: NiimbotPacket) async throws {
        try await Task.sleep(for: .milliseconds(10))
        // The system reports late that it is ready, so don't rely on it
        for _ in 0 ..< 100 where peripheral?.canSendWriteWithoutResponse == false {
            try await Task.sleep(for: .milliseconds(5))
        }
        if let printError { throw printError }
        guard let peripheral, let characteristic else { throw LabelPrinterError.disconnected }

        let data = Data(packet.bytes)
        let size = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        for start in stride(from: 0, to: data.count, by: size) {
            peripheral.writeValue(
                data.subdata(in: start ..< min(start + size, data.count)), for: characteristic, type: .withoutResponse
            )
        }
    }

    private func receive(_ data: Data) {
        buffer += data
        for packet in NiimbotPacket.take(from: &buffer) {
            switch packet.command {
            case NiimbotPacket.Response.printError:
                let error = LabelPrinterError.printer(Int(packet.data.first ?? 0))
                if waiter == nil { printError = error } else { finishWaiting(.failure(error)) }
            case NiimbotPacket.Response.notSupported:
                finishWaiting(.failure(LabelPrinterError.printer(0)))
            case _ where packet.command == waiter?.response:
                finishWaiting(.success(packet))
            default:
                break
            }
        }
    }
}

// MARK: - Bluetooth Callbacks

/// The central manager calls on the main queue.
extension NiimbotPrinter: @preconcurrency CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .unknown, .resetting:
            isBluetoothAvailable = nil
        case .poweredOn:
            isBluetoothAvailable = true
            scan(central)
        default:
            isBluetoothAvailable = false
            devices = []
            peripherals = [:]
            connectionEnded()
        }
    }

    public func centralManager(
        _: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi _: NSNumber
    ) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard !name.isEmpty, name.hasPrefix("M2") || services.contains(Self.service) else { return }
        peripherals[peripheral.identifier] = peripheral
        let device = Device(id: peripheral.identifier, name: name)
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            if devices[index] != device { devices[index] = device }
        } else {
            devices.append(device)
        }
    }

    public func centralManager(_: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    public func centralManager(_: CBCentralManager, didFailToConnect _: CBPeripheral, error: (any Error)?) {
        finishLinking(.failure(error ?? LabelPrinterError.disconnected))
    }

    public func centralManager(_: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error _: (any Error)?) {
        // May arrive after the next connection was started
        guard peripheral == self.peripheral else { return }
        connectionEnded()
    }
}

extension NiimbotPrinter: @preconcurrency CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        // Standard services have short numbers
        let services = (peripheral.services ?? []).filter { $0.uuid.data.count > 2 }
        guard error == nil, !services.isEmpty else {
            finishLinking(.failure(error ?? LabelPrinterError.disconnected))
            return
        }
        pendingServices = services.count
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error _: (any Error)?) {
        pendingServices -= 1
        guard characteristic == nil else { return }
        if let match = service.characteristics?.first(where: { $0.properties.isSuperset(of: [.notify, .writeWithoutResponse]) }) {
            characteristic = match
            peripheral.setNotifyValue(true, for: match)
        } else if pendingServices == 0 {
            finishLinking(.failure(LabelPrinterError.disconnected))
        }
    }

    public func peripheral(_: CBPeripheral, didUpdateNotificationStateFor _: CBCharacteristic, error: (any Error)?) {
        finishLinking(error.map { .failure($0) } ?? .success(()))
    }

    public func peripheral(_: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error _: (any Error)?) {
        if let value = characteristic.value { receive(value) }
    }
}
