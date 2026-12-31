import CoreImage.CIFilterBuiltins
import Networking
import UIKit

/// Label of a spool with a QR code, which the app and Bambuddy can open.
struct SpoolLabel {
    let spool: BambuddySpool
    let serverURL: URL

    var code: String {
        serverURL.appending(path: "inventory").appending(queryItems: [URLQueryItem(name: "spool", value: String(spool.id))]).absoluteString
    }

    private var lines: [(text: String, font: UIFont.Weight, share: CGFloat)] {
        let temperature: String? = if let low = spool.nozzleTempMin, let high = spool.nozzleTempMax {
            "\(low)\u{2013}\(high) \u{00B0}C"
        } else {
            nil
        }
        let all: [(String?, UIFont.Weight, CGFloat)] = [
            (spool.brand, .regular, 1),
            (spool.materialName, .bold, 1.5),
            (spool.colorName, .semibold, 1.1),
            (temperature, .regular, 1),
            ("#\(spool.id)", .bold, 1.1),
        ]
        return all.compactMap { text, weight, share in
            guard let text, !text.isEmpty else { return nil }
            return (text, weight, share)
        }
    }

    /// - Parameters:
    ///   - width: Dots across the roll
    ///   - length: Dots along the roll. A long label is printed sideways.
    func bitmap(width: Int, length: Int) -> LabelBitmap? {
        let isSideways = length > width
        let size = isSideways ? CGSize(width: length, height: width) : CGSize(width: width, height: length)
        guard let image = image(size: size).cgImage, let bitmap = LabelBitmap(image) else { return nil }
        return isSideways ? bitmap.rotated() : bitmap
    }

    /// The label as it is read, one point per dot.
    func image(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let margin: CGFloat = 18
            let content = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin)
            let codeSize = drawCode(in: context.cgContext, at: content.origin, side: min(content.height, content.width * 0.45))
            let textX = content.minX + codeSize + margin
            drawText(in: CGRect(x: textX, y: content.minY, width: content.maxX - textX, height: content.height))
        }
    }

    /// Each module covers whole dots, otherwise the code is hard to read. Returns the used width.
    private func drawCode(in context: CGContext, at origin: CGPoint, side: CGFloat) -> CGFloat {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent),
              let modules = LabelBitmap(image) else { return 0 }
        let dots = max(1, (side / CGFloat(modules.width)).rounded(.down))
        UIColor.black.setFill()
        for y in 0 ..< modules.height {
            for x in 0 ..< modules.width where modules[x, y] {
                context.fill(CGRect(x: origin.x + CGFloat(x) * dots, y: origin.y + CGFloat(y) * dots, width: dots, height: dots))
            }
        }
        return CGFloat(modules.width) * dots
    }

    private func drawText(in area: CGRect) {
        let lines = lines
        let unit = min(area.height / lines.reduce(0) { $0 + $1.share }, 90)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        var y = area.minY
        for line in lines {
            let height = unit * line.share
            var fontSize = height * 0.8
            func attributes() -> [NSAttributedString.Key: Any] {
                [.font: UIFont.systemFont(ofSize: fontSize, weight: line.font), .foregroundColor: UIColor.black, .paragraphStyle: paragraph]
            }
            // Below this size the text would be hard to read
            while fontSize > 24, line.text.size(withAttributes: attributes()).width > area.width { fontSize -= 1 }
            line.text.draw(
                with: CGRect(x: area.minX, y: y, width: area.width, height: height + 4),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: attributes(),
                context: nil
            )
            y += height
        }
    }
}
