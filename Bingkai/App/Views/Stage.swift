import BingkaiCore
import SwiftUI

private struct StageScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    /// Pembesaran huruf dan tombol di layar tamu.
    var stageScale: CGFloat {
        get { self[StageScaleKey.self] }
        set { self[StageScaleKey.self] = newValue }
    }
}

extension StageLayout {
    init(_ size: CGSize) { self.init(width: Double(size.width), height: Double(size.height)) }
}

/// Dasar semua layar tamu: foto sebagai isi utama, tombol di panel bawah atau kanan.
struct Stage<Main: View, Panel: View, Actions: View>: View {
    @ViewBuilder var main: (StageLayout) -> Main
    @ViewBuilder var panel: (StageLayout) -> Panel
    /// Tombol utama. Selalu terlihat, juga saat isi panel harus digulir.
    @ViewBuilder var actions: (StageLayout) -> Actions
    @ScaledMetric(relativeTo: .title2) private var textSize: CGFloat = 1

    /// Ruang untuk tombol gembok di sudut kanan atas.
    private let lockInset: CGFloat = 36

    var body: some View {
        GeometryReader { proxy in
            let layout = StageLayout(proxy.size)
            Group {
                if layout.isWide {
                    HStack(spacing: layout.gap) {
                        main(layout).frame(maxWidth: .infinity, maxHeight: .infinity)
                        VStack(spacing: layout.gap) {
                            fitted(panel(layout))
                            actions(layout)
                        }
                        .padding(.top, lockInset)
                        .frame(width: layout.panelWidth)
                        .frame(maxHeight: .infinity)
                    }
                } else {
                    VStack(spacing: layout.gap) {
                        main(layout).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, lockInset)
                        VStack(spacing: layout.gap) {
                            panel(layout)
                            actions(layout)
                        }
                        .frame(maxWidth: 620)
                    }
                }
            }
            .padding(layout.margin)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .environment(\.stageScale, CGFloat(layout.scale) * min(textSize, 1.3))
        }
    }

    /// Panel hanya bisa digulir bila isinya memang tidak muat.
    private func fitted(_ content: Panel) -> some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView(showsIndicators: false) { content }
        }
    }
}

extension Stage where Actions == EmptyView {
    init(@ViewBuilder main: @escaping (StageLayout) -> Main, @ViewBuilder panel: @escaping (StageLayout) -> Panel) {
        self.init(main: main, panel: panel, actions: { _ in EmptyView() })
    }
}

/// Teks layar tamu yang ukurannya mengikuti layar.
struct GuestText: View {
    @Environment(\.stageScale) private var scale
    let text: String
    var size: CGFloat = 17
    var serif = false
    var color = Theme.paper

    init(_ text: String, size: CGFloat = 17, serif: Bool = false, color: Color = Theme.paper) {
        self.text = text
        self.size = size
        self.serif = serif
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: size * scale, weight: .regular, design: serif ? .serif : .default))
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
    }
}

/// Dua tombol berdampingan, atau bertumpuk di panel samping yang cukup tinggi.
struct ButtonPair<Content: View>: View {
    let layout: StageLayout
    @ViewBuilder var content: Content

    var body: some View {
        let arrangement = layout.isWide && !layout.isShort ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        arrangement { content }
    }
}

/// Lembar kontak: satu kotak per foto, terisi begitu fotonya masuk.
struct ContactStrip: View {
    @ObservedObject var studio: Studio
    var current: Int?
    var height: CGFloat = 64

    var body: some View {
        let count = studio.machine.shotCount
        if count > 1 {
            HStack(spacing: 6) {
                ForEach(0..<count, id: \.self) { index in
                    Theme.bench
                        .aspectRatio(studio.slotAspect(at: index), contentMode: .fit)
                        .overlay {
                            if let url = studio.shotURL(at: index) {
                                FileImage(url: url, maxPixel: 400, fill: true).id(url)
                            } else {
                                Text("\(index + 1)").font(.headline).foregroundStyle(Theme.dim)
                            }
                        }
                        .clipped()
                        .overlay { if index == current { Rectangle().strokeBorder(Theme.safelight, lineWidth: 3) } }
                }
            }
            .frame(maxHeight: height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(current.map { "Foto \($0 + 1) dari \(count)" } ?? "\(count) foto")
        }
    }
}

/// Tumpukan cetakan dari frame acara ini. Bayangan menandai kertas yang bertumpuk.
struct PrintStack: View {
    let templates: [FrameTemplate]
    let eventName: String
    let date: Date

    private var shown: [FrameTemplate] {
        let framed = templates.filter { !$0.isPlain }
        guard let front = framed.first ?? templates.first else { return [] }
        // Frame dengan jumlah foto berbeda di belakang, supaya pilihannya terlihat.
        let others = framed.filter { $0.id != front.id && $0.shotCount != front.shotCount }
        return [front] + others.prefix(2)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, height = proxy.size.height
            ZStack {
                ForEach(Array(shown.enumerated().reversed()), id: \.element.id) { index, template in
                    let side: CGFloat = index == 0 ? 0 : (index == 1 ? 1 : -1)
                    let size: CGFloat = index == 0 ? 1 : 0.85
                    TemplateThumbnail(template: template, height: (height * 0.8 * size).rounded(), showsName: false,
                                      eventName: eventName, date: date)
                        .frame(maxWidth: width * 0.82 * size)
                        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                        .rotationEffect(.degrees(Double(side) * 8))
                        .offset(x: side * min(width * 0.14, 130), y: side == 0 ? height * 0.03 : -height * 0.05)
                }
            }
            .frame(width: width, height: height)
        }
        .accessibilityHidden(true)
    }
}
