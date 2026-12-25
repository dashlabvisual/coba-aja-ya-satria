import UIKit

/// Foto contoh buatan untuk pratinjau frame dan kamera simulasi.
enum SamplePhoto {
    private static let palettes: [(sky: UIColor, ground: UIColor, people: [UIColor])] = [
        (.init(red: 0.86, green: 0.80, blue: 0.72, alpha: 1), .init(red: 0.55, green: 0.47, blue: 0.40, alpha: 1),
         [.init(red: 0.20, green: 0.24, blue: 0.30, alpha: 1), .init(red: 0.95, green: 0.93, blue: 0.90, alpha: 1)]),
        (.init(red: 0.62, green: 0.72, blue: 0.70, alpha: 1), .init(red: 0.27, green: 0.38, blue: 0.36, alpha: 1),
         [.init(red: 0.78, green: 0.35, blue: 0.27, alpha: 1), .init(red: 0.93, green: 0.80, blue: 0.55, alpha: 1), .init(red: 0.22, green: 0.24, blue: 0.33, alpha: 1)]),
        (.init(red: 0.83, green: 0.68, blue: 0.66, alpha: 1), .init(red: 0.46, green: 0.29, blue: 0.31, alpha: 1),
         [.init(red: 0.25, green: 0.33, blue: 0.29, alpha: 1), .init(red: 0.97, green: 0.90, blue: 0.84, alpha: 1)]),
    ]

    static func make(index: Int, size: CGSize, label: String? = nil) -> UIImage {
        let palette = palettes[abs(index) % palettes.count]
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            palette.sky.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            palette.ground.setFill()
            context.fill(CGRect(x: 0, y: size.height * 0.78, width: size.width, height: size.height * 0.22))
            let unit = min(size.width, size.height)
            let skin = UIColor(red: 0.80, green: 0.61, blue: 0.47, alpha: 1)
            for (i, color) in palette.people.enumerated() {
                let offset = (CGFloat(i) - CGFloat(palette.people.count - 1) / 2) * unit * 0.30
                let x = size.width / 2 + offset
                let head = unit * 0.17
                let top = size.height * 0.42 - (i % 2 == 0 ? unit * 0.03 : 0)
                color.setFill()
                let body = CGRect(x: x - unit * 0.17, y: top + head * 0.95, width: unit * 0.34, height: size.height)
                context.cgContext.addPath(CGPath.rounded(body, radius: unit * 0.15))
                context.cgContext.fillPath()
                skin.setFill()
                context.cgContext.fillEllipse(in: CGRect(x: x - head / 2, y: top, width: head, height: head * 1.15))
            }
            if let label {
                let font = UIFont.systemFont(ofSize: unit * 0.045, weight: .medium)
                let text = label as NSString, attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: palette.ground]
                // Di tengah atas, supaya nama tetap utuh saat foto dipotong oleh frame.
                text.draw(at: CGPoint(x: (size.width - text.size(withAttributes: attributes).width) / 2, y: size.height * 0.12), withAttributes: attributes)
            }
        }
    }
}
