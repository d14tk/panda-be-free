import Foundation
import Network

/// A roll for Brother QL label printers. Sizes in millimeters, dots at 300 dpi.
public struct BrotherRoll: Identifiable, Hashable, Sendable {
    public let width: Int
    /// 0 for a continuous roll
    public let length: Int
    public let printableWidth: Int
    let printableLength: Int
    let offset: Int

    public var id: String {
        isContinuous ? "\(width)" : "\(width)x\(length)"
    }

    public var isContinuous: Bool {
        length == 0
    }

    /// Unprinted dots before and after the image
    var margin: Int {
        isContinuous ? 35 : 0
    }

    public static let all = [
        BrotherRoll(width: 62, length: 0, printableWidth: 696, printableLength: 0, offset: 12),
        BrotherRoll(width: 54, length: 0, printableWidth: 590, printableLength: 0, offset: 0),
        BrotherRoll(width: 50, length: 0, printableWidth: 554, printableLength: 0, offset: 12),
        BrotherRoll(width: 38, length: 0, printableWidth: 413, printableLength: 0, offset: 12),
        BrotherRoll(width: 29, length: 0, printableWidth: 306, printableLength: 0, offset: 6),
        BrotherRoll(width: 62, length: 100, printableWidth: 696, printableLength: 1109, offset: 12),
        BrotherRoll(width: 62, length: 29, printableWidth: 696, printableLength: 271, offset: 12),
        BrotherRoll(width: 38, length: 90, printableWidth: 413, printableLength: 991, offset: 12),
        BrotherRoll(width: 29, length: 90, printableWidth: 306, printableLength: 991, offset: 6),
        BrotherRoll(width: 29, length: 42, printableWidth: 306, printableLength: 425, offset: 6),
        BrotherRoll(width: 17, length: 87, printableWidth: 165, printableLength: 956, offset: 0),
        BrotherRoll(width: 17, length: 54, printableWidth: 165, printableLength: 566, offset: 0),
    ]

    /// Dots along the roll.
    /// - Parameter cutLength: Length of a label from a continuous roll in millimeters
    public func imageLength(cutLength: Int) -> Int {
        isContinuous ? max(150, Int((Double(cutLength) * 300 / 25.4).rounded()) - 2 * margin) : printableLength
    }
}

/// Prints on a Brother QL-710W and similar models over the network.
public enum BrotherLabelPrinter {
    private static let bytesPerRow = 90

    /// The print job in Brother's raster language.
    static func job(_ bitmap: LabelBitmap, roll: BrotherRoll, copies: Int) throws -> Data {
        guard bitmap.width + roll.offset <= bytesPerRow * 8 else { throw LabelPrinterError.labelTooWide }

        var raster = Data()
        for y in 0 ..< bitmap.height {
            // The print head starts at the right edge of the label
            var row = [UInt8](repeating: 0, count: bytesPerRow)
            for x in 0 ..< bitmap.width where bitmap[x, y] {
                let position = roll.offset + bitmap.width - 1 - x
                row[position / 8] |= 0x80 >> UInt8(position % 8)
            }
            raster += [0x67, 0x00, UInt8(bytesPerRow)] + row
        }

        let rasterMode: [UInt8] = [0x1B, 0x69, 0x61, 0x01]
        var job = Data(rasterMode)
        job += [UInt8](repeating: 0, count: 200) // Discards an incomplete job
        job += [0x1B, 0x40]
        job += rasterMode
        for page in 0 ..< copies {
            let rows = UInt32(bitmap.height)
            job += [0x1B, 0x69, 0x7A, 0xCE, roll.isContinuous ? 0x0A : 0x0B, UInt8(roll.width), UInt8(roll.length)]
            job += (0 ..< 4).map { UInt8(truncatingIfNeeded: rows >> ($0 * 8)) }
            job += [page == 0 ? 0 : 1, 0]
            job += [0x1B, 0x69, 0x4D, 0x40] // Cut automatically
            job += [0x1B, 0x69, 0x41, 0x01] // after each label
            job += [0x1B, 0x69, 0x4B, 0x08] // and at the end
            job += [0x1B, 0x69, 0x64, UInt8(roll.margin), 0]
            job += raster
            job += [page == copies - 1 ? 0x1A : 0x0C]
        }
        return job
    }

    /// Returns when the printer has received the job. It doesn't report over the network whether it was printed.
    public static func print(_ bitmap: LabelBitmap, roll: BrotherRoll, copies: Int, address: String) async throws {
        let data = try job(bitmap, roll: roll, copies: copies)
        let connection = NWConnection(host: NWEndpoint.Host(address), port: 9100, using: .tcp)
        defer { connection.cancel() }

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withTaskCancellationHandler {
                    try await connect(connection)
                    try await send(data, over: connection)
                } onCancel: {
                    // Ends the pending callbacks
                    connection.cancel()
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(15))
                throw LabelPrinterError.timeout
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }

    private static func connect(_ connection: NWConnection) async throws {
        let states = AsyncStream<NWConnection.State> { continuation in
            connection.stateUpdateHandler = { continuation.yield($0) }
            connection.start(queue: .global())
        }
        for await state in states {
            switch state {
            case .ready: return
            case let .failed(error): throw LabelPrinterError.network(error.localizedDescription)
            case .cancelled: throw CancellationError()
            default: break // Waiting ends with the timeout
            }
        }
        throw CancellationError()
    }

    private static func send(_ job: Data, over connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: job, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: LabelPrinterError.network(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
        // The data is only in the send buffer. Wait until the printer closes the connection or has had enough time.
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await withCheckedContinuation { continuation in
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 64) { _, _, _, _ in continuation.resume() }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                // Also ends the pending receive
                connection.cancel()
            }
            await group.next()
            group.cancelAll()
            connection.cancel()
        }
    }
}
