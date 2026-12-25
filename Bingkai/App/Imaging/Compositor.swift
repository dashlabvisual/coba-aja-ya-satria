import BingkaiCore
import UIKit

extension RGBColor {
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func clamp(_ v: CGFloat) -> Double { Double(min(max(v, 0), 1)) }
        self.init(clamp(r), clamp(g), clamp(b))
    }
}

extension CGPath {
    /// CoreGraphics berhenti paksa bila radius melebihi setengah sisi, jadi dibatasi di sini.
    static func rounded(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let safe = min(max(radius, 0), min(rect.width, rect.height) * 0.499)
        return CGPath(roundedRect: rect, cornerWidth: safe, cornerHeight: safe, transform: nil)
    }
}

/// Menyatukan foto dan frame menjadi satu gambar siap cetak.
/// Urutan dari bawah: warna latar, gambar latar, foto, PNG frame, teks.
enum Compositor {
    struct Assets {
        var directory: URL
        func image(_ name: String?) -> UIImage? {
            name.flatMap { UIImage(contentsOfFile: directory.appendingPathComponent($0).path) }
        }
    }

    static func render(
        template: FrameTemplate, photos: [CGImage], tokens: TextTokens, assets: Assets, size: PixelSize
    ) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size.cgSize, format: format)
        let image = renderer.image { context in
            let bounds = CGRect(origin: .zero, size: size.cgSize)
            template.background.uiColor.setFill()
            context.fill(bounds)
            if let background = assets.image(template.backgroundFile) {
                background.draw(in: Fitting.fill(content: background.size, in: bounds))
            }
            for slot in template.slots {
                guard photos.indices.contains(slot.shotIndex) else { continue }
                draw(photos[slot.shotIndex], in: slot, canvas: size, context: context.cgContext)
            }
            // Frame digambar persis seukuran kanvas agar lubangnya tetap sejajar dengan slot.
            assets.image(template.overlayFile)?.draw(in: bounds)
            for layer in template.texts {
                draw(layer, tokens: tokens, canvas: size)
            }
        }
        return image.cgImage!
    }

    private static func draw(_ photo: CGImage, in slot: PhotoSlot, canvas: PixelSize, context: CGContext) {
        let rect = slot.rect.scaled(to: canvas)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: slot.rotation * .pi / 180)
        let local = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
        let radius = min(rect.width, rect.height) * min(max(slot.cornerRadius, 0), 0.5)
        context.addPath(CGPath.rounded(local, radius: radius))
        context.clip()
        context.interpolationQuality = .high
        UIImage(cgImage: photo).draw(in: Fitting.fill(content: CGSize(width: photo.width, height: photo.height), in: local))
    }

    private static func draw(_ layer: TextLayer, tokens: TextTokens, canvas: PixelSize) {
        let text = tokens.resolve(layer.text)
        guard !text.isEmpty else { return }
        let rect = layer.rect.scaled(to: canvas)
        var pointSize = layer.size * Double(canvas.height)
        func attributed() -> NSAttributedString {
            NSAttributedString(string: text, attributes: [
                .font: font(layer.font, size: pointSize, bold: layer.bold),
                .foregroundColor: layer.color.uiColor,
            ])
        }
        // Nama acara yang panjang dikecilkan sampai muat, tidak dipotong.
        // Lebar huruf serif iOS tidak sebanding dengan ukurannya, jadi perlu diukur ulang.
        for _ in 0..<5 {
            let natural = attributed().size()
            let shrink = min(rect.width / max(natural.width, 1), rect.height / max(natural.height, 1))
            if shrink >= 1 { break }
            pointSize *= shrink * 0.995
        }
        let string = attributed()
        let measured = string.size()
        string.draw(at: CGPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2))
    }

    static func font(_ font: FrameFont, size: Double, bold: Bool) -> UIFont {
        let weight: UIFont.Weight = bold ? .semibold : .regular
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        func design(_ design: UIFontDescriptor.SystemDesign) -> UIFont {
            base.fontDescriptor.withDesign(design).map { UIFont(descriptor: $0, size: size) } ?? base
        }
        switch font {
        case .serif: return design(.serif)
        case .sans: return base
        case .rounded: return design(.rounded)
        case .script: return UIFont(name: bold ? "SnellRoundhand-Bold" : "SnellRoundhand", size: size) ?? design(.serif)
        }
    }
}

/// Pekerjaan gambar berat, dijalankan satu per satu di luar main thread
/// supaya beberapa foto beruntun tidak menghabiskan memori sekaligus.
actor RenderWorker {
    struct Job {
        var template: FrameTemplate
        var shots: [URL]
        var filter: PhotoFilter
        var tokens: TextTokens
        var assets: URL
        var dpi: Int
        var quality: Double
        var resultURL: URL
        var gifURL: URL?
    }

    func run(_ job: Job) throws {
        let aspect = job.shots.first.flatMap(ImageDecoder.aspect)
        let size = job.template.pixelSize(dpi: job.dpi, photoAspect: aspect)
        let photos = try autoreleasepool {
            try job.shots.enumerated().map { index, url in
                FilterEngine.apply(job.filter, to: try ImageDecoder.load(url, maxPixel: neededPixels(job.template, index: index, canvas: size)))
            }
        }
        let image = Compositor.render(
            template: job.template, photos: photos, tokens: job.tokens, assets: .init(directory: job.assets), size: size
        )
        try ImageWriter.jpeg(image, to: job.resultURL, dpi: job.dpi, quality: job.quality)
        if let gifURL = job.gifURL, job.shots.count > 1 {
            try ImageWriter.gif(try gifFrames(job), to: gifURL)
        }
    }

    /// Sisi terpanjang yang cukup untuk mengisi slot walau rasionya sangat berbeda.
    private func neededPixels(_ template: FrameTemplate, index: Int, canvas: PixelSize) -> Int {
        let longest = template.slots.filter { $0.shotIndex == index }
            .map { $0.rect.scaled(to: canvas) }
            .map { max($0.width, $0.height) }
            .max() ?? CGFloat(max(canvas.width, canvas.height))
        return min(max(Int(longest * 1.6), 800), 8000)
    }

    private func gifFrames(_ job: Job) throws -> [CGImage] {
        let sources = try job.shots.map { FilterEngine.apply(job.filter, to: try ImageDecoder.load($0, maxPixel: 720)) }
        guard let first = sources.first else { return [] }
        let size = CGSize(width: first.width, height: first.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return sources.map { source in
            UIGraphicsImageRenderer(size: size, format: format).image { _ in
                UIImage(cgImage: source).draw(in: Fitting.fill(
                    content: CGSize(width: source.width, height: source.height), in: CGRect(origin: .zero, size: size)
                ))
            }.cgImage!
        }
    }
}

/// Thumbnail untuk daftar dan galeri, disimpan di memori.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()

    init() { cache.totalCostLimit = 80 * 1024 * 1024 }

    func image(for url: URL, maxPixel: Int) async -> UIImage? {
        let stamp = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
        let key = "\(url.path)#\(maxPixel)#\(stamp)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        return await Task.detached(priority: .userInitiated) { [cache] in
            guard let image = try? ImageDecoder.load(url, maxPixel: maxPixel) else { return nil }
            let result = UIImage(cgImage: image)
            cache.setObject(result, forKey: key, cost: image.bytesPerRow * image.height)
            return result
        }.value
    }
}
