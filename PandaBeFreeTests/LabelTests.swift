import CoreImage
import CryptoKit
import Foundation
@testable import Networking
@testable import PandaBeFree
import PandaModels
import Testing
import UIKit

@Suite("Label Printing")
@MainActor
struct LabelTests {
    private func hash(_ data: some DataProtocol) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func bitmap(_ width: Int, _ height: Int, isBlack: (Int, Int) -> Bool) -> LabelBitmap {
        var bitmap = LabelBitmap(width: width, height: height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                bitmap[x, y] = isBlack(x, y)
            }
        }
        return bitmap
    }

    // MARK: - Brother

    /// The expected values were created with brother_ql for the QL-710W, without its status request.
    @Test("Brother jobs match the reference", arguments: [
        ("62", 284, "9e3d1e548e94aa2fe8d43d58946d86fa900232c09c72bb6c4dbfc44c01cd0453"),
        ("29x90", 991, "3e4afdf92e0d469d2af0fdf58df91aa4846f50eb5c1cad8fbac6fc23e20eb449"),
    ])
    func brother(rollID: String, length: Int, expected: String) throws {
        let roll = try #require(BrotherRoll.all.first { $0.id == rollID })
        #expect(roll.imageLength(cutLength: 30) == length)
        let image = bitmap(roll.printableWidth, length) { x, y in
            let value: Int = x * 7 + y * 13
            return value % 11 < 3 || y % 40 == 0
        }
        let job = try BrotherLabelPrinter.job(image, roll: roll, copies: 1)
        #expect(hash(job) == expected)
    }

    @Test("Each Brother copy is a page of the same job")
    func brotherCopies() throws {
        let roll = BrotherRoll.all[0]
        let image = bitmap(roll.printableWidth, 150) { _, _ in false }
        let one = try BrotherLabelPrinter.job(image, roll: roll, copies: 1)
        let two = try BrotherLabelPrinter.job(image, roll: roll, copies: 2)
        #expect(one.last == 0x1A)
        #expect(two[one.count - 1] == 0x0C)
        #expect(two.last == 0x1A)
        let secondPage = 150 * 93 + 31
        #expect(two.count == one.count + secondPage)
    }

    // MARK: - NIIMBOT

    /// The expected values were created with niimbluelib.
    @Test("NIIMBOT images match the reference", arguments: [
        (0, "559418db24d6c21fbfc16b53dac96d19fd9abc6115c47742654eb85b38fdd7b6"),
        (576, "f71cefdcce75c44b40a592dd78614797269d851bd824376191094a822030235c"),
        (567, "309ce5012602de4779027c5af25140ccf038a523cbbdf99da73023bd6cbc9e96"),
    ])
    func niimbotImage(headWidth: Int, expected: String) {
        let image = bitmap(472, 354) { x, y in
            guard y >= 20, y < 300 else { return false }
            if y >= 100, y % 50 < 10 { return x < 4 }
            let value: Int = x * 7 + (y / 2) * 13
            return value % 11 < 3
        }
        let packets = NiimbotPacket.image(image, headWidth: headWidth)
        #expect(packets.count == 126)
        let bytes: [UInt8] = packets.flatMap(\.bytes)
        #expect(hash(bytes) == expected)
    }

    @Test("NIIMBOT commands match the reference")
    func niimbotCommands() {
        func hex(_ packet: NiimbotPacket) -> String {
            packet.bytes.map { String(format: "%02x", $0) }.joined()
        }
        #expect(hex(NiimbotPacket(NiimbotPacket.Request.connect)) == "035555c10101c1aaaa")
        #expect(hex(NiimbotPacket(NiimbotPacket.Request.printStart, [0, 2, 0, 0, 0, 0, 0])) == "555501070002000000000004aaaa")
        let size: [UInt8] = NiimbotPacket.number(354) + NiimbotPacket.number(472) + NiimbotPacket.number(2)
        #expect(hex(NiimbotPacket(NiimbotPacket.Request.pageSize, size)) == "55551306016201d80002adaaaa")
        #expect(hex(NiimbotPacket(NiimbotPacket.Request.printerInfo, [8])) == "555540010849aaaa")
    }

    @Test("NIIMBOT responses are found in split and damaged data")
    func niimbotParser() {
        let first = NiimbotPacket(0x48, [0x12, 0x00])
        let second = NiimbotPacket(0xB3, [0, 1, 100, 100])
        var damaged = first.bytes
        damaged[4] ^= 1
        var buffer = damaged + first.bytes + second.bytes.prefix(5)
        #expect(NiimbotPacket.take(from: &buffer) == [first])
        buffer += second.bytes.dropFirst(5)
        #expect(NiimbotPacket.take(from: &buffer) == [second])
        #expect(buffer.isEmpty)
    }

    // MARK: - Label

    @Test("Turning moves the top left dot to the top right")
    func rotation() {
        let turned = bitmap(3, 2) { x, y in x == 0 && y == 0 }.rotated()
        #expect(turned == bitmap(2, 3) { x, y in x == 1 && y == 0 })
    }

    @Test("The QR code of a label opens the spool", arguments: [(472, 354), (354, 177), (696, 284), (306, 991)])
    func readableCode(width: Int, length: Int) throws {
        let json = """
        {"id": 42, "material": "PLA", "subtype": "Matte", "brand": "Bambu Lab", "color_name": "Dunkelblau", "nozzle_temp_min": 190, "nozzle_temp_max": 230}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let spool = try decoder.decode(BambuddySpool.self, from: Data(json.utf8))
        let label = try SpoolLabel(spool: spool, serverURL: #require(URL(string: "https://bambuddy.example.com")))
        #expect(BambuddyQRCode(label.code) == .spool(42))

        let bitmap = try #require(label.bitmap(width: width, length: length))
        #expect(bitmap.width == width)
        #expect(bitmap.height == length)

        let image = label.image(size: CGSize(width: max(width, length), height: min(width, length)))
        let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let codes = try detector.features(in: CIImage(cgImage: #require(image.cgImage))).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(codes == [label.code])
    }
}
