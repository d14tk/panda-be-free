import Foundation

/// Packets of NIIMBOT label printers, as documented by the niimbluelib project (MIT license).
struct NiimbotPacket: Equatable, Sendable {
    enum Request {
        static let connect: UInt8 = 0xC1
        static let printerInfo: UInt8 = 0x40
        static let heartbeat: UInt8 = 0xDC
        static let density: UInt8 = 0x21
        static let labelType: UInt8 = 0x23
        static let printStart: UInt8 = 0x01
        static let pageStart: UInt8 = 0x03
        static let pageSize: UInt8 = 0x13
        static let emptyRows: UInt8 = 0x84
        static let rows: UInt8 = 0x85
        static let sparseRows: UInt8 = 0x83
        static let pageEnd: UInt8 = 0xE3
        static let printStatus: UInt8 = 0xA3
        static let printEnd: UInt8 = 0xF3
    }

    enum Response {
        static let notSupported: UInt8 = 0x00
        static let connect: UInt8 = 0xC2
        static let modelID: UInt8 = 0x48
        static let heartbeatPrinterInfo: UInt8 = 0xDF
        static let density: UInt8 = 0x31
        static let labelType: UInt8 = 0x33
        static let printStart: UInt8 = 0x02
        static let pageStart: UInt8 = 0x04
        static let pageSize: UInt8 = 0x14
        static let pageEnd: UInt8 = 0xE4
        static let printStatus: UInt8 = 0xB3
        static let printEnd: UInt8 = 0xF4
        static let printError: UInt8 = 0xDB
    }

    let command: UInt8
    let data: [UInt8]

    init(_ command: UInt8, _ data: [UInt8] = [1]) {
        self.command = command
        self.data = data
    }

    var bytes: [UInt8] {
        let checksum = data.reduce(command ^ UInt8(data.count), ^)
        let packet = [0x55, 0x55, command, UInt8(data.count)] + data + [checksum, 0xAA, 0xAA]
        return command == Request.connect ? [3] + packet : packet
    }

    /// Takes all complete packets from the start of the buffer.
    static func take(from buffer: inout [UInt8]) -> [NiimbotPacket] {
        var packets: [NiimbotPacket] = []
        while buffer.count >= 7 {
            let size = 7 + Int(buffer[3])
            guard buffer[0] == 0x55, buffer[1] == 0x55 else {
                buffer.removeFirst()
                continue
            }
            guard buffer.count >= size else { break }
            let packet = NiimbotPacket(buffer[2], Array(buffer[4 ..< size - 3]))
            if packet.bytes.suffix(size) == buffer[..<size] {
                packets.append(packet)
                buffer.removeFirst(size)
            } else {
                buffer.removeFirst()
            }
        }
        return packets
    }

    static func number(_ value: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
    }

    /// The image row by row, equal rows only once.
    /// - Parameter headWidth: Dots of the print head, 0 if unknown
    static func image(_ bitmap: LabelBitmap, headWidth: Int) -> [NiimbotPacket] {
        var packets: [NiimbotPacket] = []
        var start = 0
        while start < bitmap.height {
            let row = bitmap.packedRow(start)
            var end = start + 1
            // The repetition is a single byte
            while end < bitmap.height, end % 200 != 0, bitmap.packedRow(end) == row { end += 1 }
            packets.append(rows(row, at: start, repeats: UInt8(end - start), headWidth: headWidth))
            start = end
        }
        return packets
    }

    private static func rows(_ row: [UInt8], at position: Int, repeats: UInt8, headWidth: Int) -> NiimbotPacket {
        let total = row.reduce(0) { $0 + $1.nonzeroBitCount }
        guard total > 0 else { return NiimbotPacket(Request.emptyRows, number(position) + [repeats]) }

        // Black dots of each third of the print head, or their total
        let third = headWidth / 8 / 3
        var counts = [0, UInt8(truncatingIfNeeded: total), UInt8(truncatingIfNeeded: total >> 8)]
        if row.count <= third * 3 {
            counts = (0 ..< 3).map { index in
                let part = row.dropFirst(index * third).prefix(third)
                return UInt8(truncatingIfNeeded: part.reduce(0) { $0 + $1.nonzeroBitCount })
            }
        }

        // Rows with few dots must name the dots
        if total <= 6 {
            let dots = (0 ..< row.count * 8).filter { row[$0 / 8] & (0x80 >> UInt8($0 % 8)) != 0 }
            return NiimbotPacket(Request.sparseRows, number(position) + counts + [repeats] + dots.flatMap(number))
        }
        return NiimbotPacket(Request.rows, number(position) + counts + [repeats] + row)
    }
}
