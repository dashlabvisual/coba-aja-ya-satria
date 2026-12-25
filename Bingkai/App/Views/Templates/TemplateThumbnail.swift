import BingkaiCore
import SwiftUI

/// Pratinjau frame memakai mesin yang sama dengan hasil akhir, diisi foto contoh.
struct TemplateThumbnail: View {
    @EnvironmentObject private var library: Library
    let template: FrameTemplate
    var height: CGFloat = 140
    var showsName = true
    var filter: PhotoFilter = .original
    var eventName = "Nama acara"
    var date = Date()
    @State private var image: UIImage?

    private static let cache = NSCache<NSString, UIImage>()
    private var aspect: Double { template.paper.aspect(template.orientation) }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let image { Image(uiImage: image).resizable() } else { Color.gray.opacity(0.2) }
            }
            .aspectRatio(aspect, contentMode: .fit)
            .frame(maxHeight: height)
            if showsName { Text(template.name).font(.caption).lineLimit(1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(template.name)
        .task(id: key) { await load() }
    }

    private var key: String { "\(template.hashValue)|\(filter.rawValue)|\(eventName)|\(Int(date.timeIntervalSince1970))|\(Int(height))" }

    private func load() async {
        let key = self.key as NSString
        if let hit = Self.cache.object(forKey: key) {
            image = hit
            return
        }
        let template = self.template, filter = self.filter, height = self.height, aspect = self.aspect
        let tokens = TextTokens(eventName: eventName, date: date, sessionNumber: 1)
        let assets = library.assetsURL
        let rendered = await Task.detached(priority: .userInitiated) {
            Self.render(template, filter: filter, tokens: tokens, assets: assets, longest: max(height, height * aspect) * 2)
        }.value
        guard !Task.isCancelled else { return }
        Self.cache.setObject(rendered, forKey: key)
        image = rendered
    }

    // Dipanggil dari latar belakang, jadi tidak ikut isolasi main actor milik View.
    nonisolated static func render(_ template: FrameTemplate, filter: PhotoFilter, tokens: TextTokens, assets: URL, longest: CGFloat) -> UIImage {
        let aspect = template.paper.aspect(template.orientation)
        let width = aspect >= 1 ? longest : longest * aspect
        let size = PixelSize(width: max(Int(width), 40), height: max(Int(width / aspect), 40))
        let photos = (0..<template.shotCount).compactMap { index -> CGImage? in
            let slot = template.slotAspect(at: index) ?? 1.5
            let photo = SamplePhoto.make(index: index, size: slot >= 1 ? CGSize(width: 600, height: 400) : CGSize(width: 400, height: 600))
            return photo.cgImage.map { FilterEngine.apply(filter, to: $0) }
        }
        return UIImage(cgImage: Compositor.render(template: template, photos: photos, tokens: tokens, assets: .init(directory: assets), size: size))
    }
}
