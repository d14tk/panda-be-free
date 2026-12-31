import CoreGraphics
import Foundation

/// Black and white image of a label.
public struct LabelBitmap: Equatable, Sendable {
    public let width: Int
    public let height: Int
    private var pixels: [Bool]

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = Array(repeating: false, count: width * height)
    }

    /// Everything darker than medium gray becomes black.
    public init?(_ image: CGImage) {
        self.init(width: image.width, height: image.height)
        var gray = [UInt8](repeating: 255, count: width * height)
        let isDrawn = gray.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        pixels = gray.map { $0 < 128 }
    }

    /// true is black
    public subscript(x: Int, y: Int) -> Bool {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }

    /// Turned clockwise by 90 degrees.
    public func rotated() -> LabelBitmap {
        var result = LabelBitmap(width: height, height: width)
        for y in 0 ..< result.height {
            for x in 0 ..< result.width {
                result[x, y] = self[y, height - 1 - x]
            }
        }
        return result
    }

    /// Eight pixels per byte, the leftmost one in the highest bit.
    func packedRow(_ y: Int) -> [UInt8] {
        var row = [UInt8](repeating: 0, count: (width + 7) / 8)
        for x in 0 ..< width where self[x, y] {
            row[x / 8] |= 0x80 >> UInt8(x % 8)
        }
        return row
    }
}

public enum LabelPrinterError: LocalizedError, Equatable {
    case bluetoothUnavailable
    case disconnected
    case timeout
    case unsupportedModel(Int)
    case labelTooWide
    /// Error number reported by the printer
    case printer(Int)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable: String(localized: "Bluetooth is switched off or not allowed for this app.", bundle: .main)
        case .disconnected: String(localized: "The connection to the label printer was lost.", bundle: .main)
        case .timeout: String(localized: "The label printer doesn't respond.", bundle: .main)
        case let .unsupportedModel(id): String(localized: "This label printer model is not supported (\(id)).", bundle: .main)
        case .labelTooWide: String(localized: "The label is wider than the print head.", bundle: .main)
        case .printer(1): String(localized: "The cover of the label printer is open.", bundle: .main)
        case .printer(2), .printer(8): String(localized: "The label printer is out of labels.", bundle: .main)
        case .printer(3): String(localized: "The battery of the label printer is low.", bundle: .main)
        case .printer(5): String(localized: "Printing was cancelled on the label printer.", bundle: .main)
        case .printer(7): String(localized: "The label printer is too hot.", bundle: .main)
        case .printer(13), .printer(14), .printer(15):
            String(localized: "The ribbon of the label printer is missing, used up or doesn't match.", bundle: .main)
        case .printer(16): String(localized: "The labels don't match the label printer.", bundle: .main)
        case let .printer(code): String(localized: "The label printer reports error \(code).", bundle: .main)
        case let .network(message): message
        }
    }
}
