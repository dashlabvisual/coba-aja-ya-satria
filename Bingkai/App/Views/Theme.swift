import AudioToolbox
import BingkaiCore
import os
import SwiftUI

/// Sementara: jejak untuk menyelidiki ketukan yang tidak membuka layar. Diam di versi rilis.
enum Trace {
    #if DEBUG
    private static let logger = Logger(subsystem: "bingkai.jejak", category: "layar")
    #endif
    static func note(_ text: @autoclosure () -> String) {
        #if DEBUG
        let line = text()
        logger.notice("\(line, privacy: .public)")
        #endif
    }
}

/// Identitas visual: kamar gelap. Layar tamu hampir hitam agar foto menjadi satu-satunya
/// yang terang, dengan satu aksen merah lampu pengaman yang hanya dipakai untuk aksi utama.
enum Theme {
    static let room = Color(red: 0.075, green: 0.068, blue: 0.066)
    static let bench = Color(red: 0.135, green: 0.124, blue: 0.120)
    static let paper = Color(red: 0.965, green: 0.955, blue: 0.940)
    static let dim = Color(red: 0.700, green: 0.675, blue: 0.655)
    static let safelight = Color(red: 1.0, green: 0.427, blue: 0.318)
    /// Teks pendamping di layar kru. Abu bawaan iOS (.secondary) tidak mencapai kontras 4,5:1.
    static let note = Color.primary.opacity(0.72)
    static let alert = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 0.55, blue: 0.50, alpha: 1) : UIColor(red: 0.72, green: 0.10, blue: 0.08, alpha: 1) })
    static let ink = Color(red: 0.075, green: 0.068, blue: 0.066)
}

struct PrimaryButtonStyle: ButtonStyle {
    var wide = true
    @Environment(\.stageScale) private var scale
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(scale == 1 ? .headline : .system(size: 17 * scale, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, wide ? 10 : 18)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 52 * max(scale, 1))
            .background(Theme.safelight.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Tombol sekunder untuk layar gelap.
struct BenchButtonStyle: ButtonStyle {
    var wide = true
    @Environment(\.stageScale) private var scale
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(scale == 1 ? .headline : .system(size: 17 * scale, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(Theme.paper.opacity(isEnabled ? 1 : 0.4))
            .padding(.horizontal, wide ? 10 : 18)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 52 * max(scale, 1))
            .background(Theme.bench.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Tombol sekunder untuk layar kru, terbaca di tema terang dan gelap.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color(.tertiarySystemFill).opacity(configuration.isPressed ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 12))
    }
}

extension Section where Parent == SectionTitle, Footer == EmptyView, Content: View {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { SectionTitle(title) })
    }
}

/// Judul bagian dengan kontras yang cukup.
struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).foregroundStyle(Theme.note).textCase(nil) }
}

/// Kolom isian dengan nama yang tetap terlihat setelah diisi.
struct LabeledField<Field: View>: View {
    let title: String
    @ViewBuilder var field: Field
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(Theme.note).accessibilityHidden(true)
            field.accessibilityLabel(title).focused($isFocused).frame(minHeight: 28)
        }
        // Nama kolom ikut bisa diketuk; kolomnya sendiri terlalu pendek untuk jari.
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }
}

struct EmptyState<Actions: View>: View {
    var title: String
    var message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.title3.weight(.semibold))
            Text(message).foregroundStyle(Theme.note).multilineTextAlignment(.center)
            actions.padding(.top, 8)
        }
        .frame(maxWidth: 420)
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

/// Gambar dari berkas, dibuka di latar belakang.
struct FileImage: View {
    let url: URL
    var maxPixel = 1600
    var fill = false
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else if failed {
                Text("Gambar tidak ditemukan").font(.footnote).foregroundStyle(Theme.note)
            } else {
                Color.gray.opacity(0.15)
            }
        }
        .task(id: url) {
            image = await ThumbnailCache.shared.image(for: url, maxPixel: maxPixel)
            failed = image == nil
        }
    }
}

struct NoticeBanner: View {
    @Binding var text: String?

    var body: some View {
        if let text {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                Button("Tutup") { self.text = nil }.font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Theme.ink)
            .padding(14)
            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 12))
            .frame(maxWidth: 560)
            .padding(.horizontal)
            .task(id: text) {
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                if !Task.isCancelled { self.text = nil }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

@MainActor
enum Feedback {
    static func tick() {
        AudioServicesPlaySystemSound(1103)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func shutter() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }
}

extension UploadManager.Status {
    var text: String {
        switch self {
        case .idle: return "Semua terunggah"
        case .uploading(let name, let progress): return "Mengunggah \(name), \(Int(progress * 100))%"
        case .offline: return "Menunggu koneksi internet"
        case .signedOut: return "Belum masuk Google Drive"
        case .paused(let reason): return reason
        case .retrying(let reason): return reason
        }
    }

    var needsAttention: Bool {
        switch self {
        case .paused, .signedOut: return true
        default: return false
        }
    }
}
