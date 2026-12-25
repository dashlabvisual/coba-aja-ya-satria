import CoreImage.CIFilterBuiltins
import UIKit

enum QRCode {
    static func image(_ text: String, side: CGFloat = 600) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scale = (side / output.extent.width).rounded(.down)
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return FilterEngine.context.createCGImage(scaled, from: scaled.extent).map(UIImage.init(cgImage:))
    }
}
