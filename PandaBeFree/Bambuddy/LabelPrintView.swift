import Networking
import SwiftUI

/// Prints the label of a spool on a NIIMBOT M2 (Bluetooth) or a Brother QL (Wi-Fi).
struct LabelPrintView: View {
    @Environment(\.dismiss) private var dismiss
    let label: SpoolLabel

    private enum Connection: String {
        case bluetooth, wifi
    }

    /// Width across the roll and length in millimeters
    private static let niimbotSizes = ["40x30", "50x30", "50x40", "50x50", "50x80", "40x20", "30x20", "30x15"]

    @AppStorage("labelConnection") private var connection = Connection.bluetooth
    @AppStorage("labelNiimbotSize") private var niimbotSize = "40x30"
    @AppStorage("labelNiimbotDevice") private var savedDevice = ""
    @AppStorage("labelBrotherAddress") private var address = ""
    @AppStorage("labelBrotherRoll") private var rollID = BrotherRoll.all[0].id
    @AppStorage("labelBrotherLength") private var cutLength = 30

    @State private var niimbot = NiimbotPrinter()
    @State private var device: UUID?
    @State private var copies = 1
    @State private var isPrinting = false
    @State private var progress = 0.0
    @State private var isSent = false
    @State private var errorMessage: String?

    private var roll: BrotherRoll {
        BrotherRoll.all.first { $0.id == rollID } ?? BrotherRoll.all[0]
    }

    /// Dots across and along the roll at 300 dpi
    private var dots: (width: Int, length: Int) {
        switch connection {
        case .bluetooth:
            let size = niimbotSize.split(separator: "x").compactMap { Double($0) }.map { Int($0 * 300 / 25.4) }
            guard size.count == 2 else { return (472, 354) }
            return (min(size[0], NiimbotPrinter.maximumWidth), size[1])
        case .wifi:
            return (roll.printableWidth, roll.imageLength(cutLength: cutLength))
        }
    }

    private var canPrint: Bool {
        switch connection {
        case .bluetooth: device != nil
        case .wifi: !address.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    preview
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }

                Section {
                    Picker("Connection", selection: $connection) {
                        Text(verbatim: "Bluetooth").tag(Connection.bluetooth)
                        Text("Wi-Fi").tag(Connection.wifi)
                    }
                    .pickerStyle(.segmented)
                }

                switch connection {
                case .bluetooth: bluetoothSettings
                case .wifi: wifiSettings
                }

                Section {
                    Stepper("Copies: \(copies)", value: $copies, in: 1...20)
                }

                if isPrinting {
                    if connection == .bluetooth {
                        ProgressView(value: progress)
                    } else {
                        ProgressView()
                    }
                }
            }
            .disabled(isPrinting)
            .navigationTitle("Print Label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .disabled(isPrinting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start Printing") { startPrinting() }
                        .disabled(!canPrint || isPrinting)
                }
            }
            .task(id: connection) {
                if connection == .bluetooth { niimbot.startScan() } else { niimbot.stopScan() }
            }
            .onDisappear { niimbot.stopScan() }
            .onChange(of: niimbot.devices) { _, devices in selectDevice(from: devices) }
            .interactiveDismissDisabled(isPrinting)
            .errorAlert($errorMessage)
            .alert("Label Sent", isPresented: $isSent) {
                Button("OK", role: .cancel) { dismiss() }
            } message: {
                Text("The label printer has received the label. If nothing is printed, check whether the selected roll is inserted.")
            }
        }
    }

    private var preview: some View {
        let dots = dots
        let size = CGSize(width: max(dots.width, dots.length), height: min(dots.width, dots.length))
        return Image(uiImage: label.image(size: size))
            .resizable()
            .scaledToFit()
            .frame(maxHeight: 170)
            .border(Color(.systemGray3))
            .accessibilityLabel("Label Preview")
    }

    @ViewBuilder
    private var bluetoothSettings: some View {
        Section {
            if niimbot.isBluetoothAvailable == false {
                Text("Bluetooth is switched off or not allowed for this app.")
                    .foregroundStyle(.orange)
            } else if niimbot.devices.isEmpty {
                HStack {
                    Text("Searching for Label Printers")
                    Spacer()
                    ProgressView()
                }
            } else {
                Picker("Label Printer", selection: $device) {
                    ForEach(niimbot.devices) { device in
                        Text(verbatim: device.name).tag(UUID?.some(device.id))
                    }
                }
            }
            Picker("Label Size", selection: $niimbotSize) {
                ForEach(Self.niimbotSizes, id: \.self) { size in
                    Text(verbatim: size.replacing("x", with: " \u{00D7} ") + " mm").tag(size)
                }
            }
        } footer: {
            Text("NIIMBOT M2. The printer must be switched on and not connected to another device.")
        }
    }

    @ViewBuilder
    private var wifiSettings: some View {
        Section {
            TextField("IP Address", text: $address)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Picker("Roll", selection: $rollID) {
                ForEach(BrotherRoll.all) { roll in
                    if roll.isContinuous {
                        Text("\(roll.width) mm continuous").tag(roll.id)
                    } else {
                        Text(verbatim: "\(roll.width) \u{00D7} \(roll.length) mm").tag(roll.id)
                    }
                }
            }
            if roll.isContinuous {
                Stepper("Length: \(cutLength) mm", value: $cutLength, in: 20...100, step: 5)
            }
        } footer: {
            Text("Brother QL-710W. The selected roll must be the inserted one, otherwise the printer reports an error.")
        }
    }

    private func selectDevice(from devices: [NiimbotPrinter.Device]) {
        if device == nil || !devices.contains(where: { $0.id == device }) {
            device = (devices.first { $0.id.uuidString == savedDevice } ?? devices.first)?.id
        }
    }

    private func startPrinting() {
        let dots = dots
        guard let bitmap = label.bitmap(width: dots.width, length: dots.length) else { return }
        isPrinting = true
        progress = 0
        Task {
            do {
                switch connection {
                case .bluetooth:
                    guard let device else { break }
                    try await niimbot.print(bitmap, copies: copies, on: device) { progress = $0 }
                    savedDevice = device.uuidString
                    dismiss()
                case .wifi:
                    try await BrotherLabelPrinter.print(
                        bitmap, roll: roll, copies: copies, address: address.trimmingCharacters(in: .whitespaces)
                    )
                    isSent = true
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isPrinting = false
        }
    }
}
