import BingkaiCore
import SwiftUI

/// Layar mandiri untuk tamu. Satu keputusan per layar, tombol besar, teks singkat.
struct BoothView: View {
    @EnvironmentObject private var camera: CameraHub
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var printer: PrintService
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var studio: Studio
    @State private var asksExit = false
    @State private var pin = ""
    @State private var wrongPIN = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: UUID?
    @State private var copies = 1

    var body: some View {
        ZStack {
            Theme.room.ignoresSafeArea()
            content
        }
        // Papan ketik PIN tidak boleh mengubah susunan layar.
        .ignoresSafeArea(.keyboard)
        .foregroundStyle(Theme.paper)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .overlay(alignment: .topTrailing) { exitButton }
        .overlay(alignment: .bottom) { NoticeBanner(text: $studio.notice).padding(.bottom, 24) }
        .onAppear {
            studio.enterBooth()
            #if DEBUG
            runDemo()
            #endif
        }
        .onDisappear { studio.leave() }
        .alert(settings.hasPIN ? "Masukkan PIN operator" : "Keluar dari mode Booth?", isPresented: $asksExit) {
            if settings.hasPIN { SecureField("PIN", text: $pin).keyboardType(.numberPad) }
            Button("Keluar", role: .destructive, action: tryExit)
            Button("Batal", role: .cancel) { pin = "" }
        } message: { if wrongPIN { Text("PIN salah. Coba lagi.") } }
    }

    @ViewBuilder private var content: some View {
        switch studio.machine.phase {
        case .attract: attract
        case .choosingTemplate: chooser
        case .countdown(let shot, let remaining): countdown(shot: shot, remaining: remaining)
        case .waiting(let shot):
            progress(studio.hint == nil ? "Mengambil foto" : "Menunggu foto dari kamera", studio.hint, current: shot)
        case .review(let shot, let remaining): review(shot: shot, remaining: remaining)
        case .composing: progress("Menyusun hasil", nil, current: nil)
        case .result: result
        case .failed(let text): failed(text)
        }
    }

    private var exitButton: some View {
        Button { asksExit = true } label: {
            Image(systemName: "lock").font(.body).foregroundStyle(Theme.dim).frame(width: 52, height: 52)
        }
        .accessibilityLabel("Keluar dari mode Booth")
    }

    private func tryExit() {
        if !settings.hasPIN || settings.checkPIN(pin) {
            wrongPIN = false
            dismiss()
        } else {
            wrongPIN = true
            // Alert perlu tertutup dulu sebelum bisa dibuka lagi.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { asksExit = true }
        }
        pin = ""
    }

    // MARK: Awal

    private var attract: some View {
        Button { studio.startGuestSession() } label: {
            Stage { _ in
                PrintStack(templates: studio.templates, eventName: studio.event.name, date: studio.event.date)
            } panel: { layout in
                VStack(spacing: layout.gap) {
                    GuestText(studio.event.name, size: 38, serif: true).lineLimit(3)
                    if camera.status.isReady {
                        GuestText("Sentuh layar untuk berfoto", size: 20, color: Theme.safelight)
                    } else {
                        GuestText(camera.status.title, size: 20, color: Theme.dim)
                    }
                }
                .padding(.bottom, layout.isWide ? 0 : layout.margin)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!camera.status.isReady)
    }

    // MARK: Pilih frame

    /// Frame acara didahulukan; hasil tanpa frame tetap ada di urutan terakhir.
    private var choices: [FrameTemplate] { studio.templates.filter { !$0.isPlain } + studio.templates.filter(\.isPlain) }

    private var chooser: some View {
        let templates = choices
        let current = templates.first { $0.id == selection } ?? templates[0]
        return Stage { layout in
            VStack(spacing: layout.gap) {
                if !layout.isWide { chooserTitle(templates.count) }
                if layout.isRoomy {
                    frameGrid(templates, current: current)
                } else {
                    frameCarousel(templates, current: current, layout: layout)
                }
            }
        } panel: { layout in
            VStack(spacing: layout.gap) {
                if layout.isWide { chooserTitle(templates.count) }
                if studio.event.capture.offerFilters { filters(layout) }
            }
        } actions: { layout in
            ButtonPair(layout: layout) {
                Button("Batal") { studio.send(.finish) }.buttonStyle(BenchButtonStyle())
                Button("Mulai foto") { studio.choose(current) }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private func chooserTitle(_ count: Int) -> some View {
        GuestText(count > 1 ? "Pilih frame" : "Pilih warna", size: 30, serif: true).accessibilityAddTraits(.isHeader)
    }

    private func frameCarousel(_ templates: [FrameTemplate], current: FrameTemplate, layout: StageLayout) -> some View {
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: 20) {
                        ForEach(templates) { template in
                            // Selalu menyisakan tepi frame berikutnya, supaya jelas bisa digeser.
                            let aspect = CGFloat(template.paper.aspect(template.orientation))
                            frameButton(template, height: max(min(proxy.size.height - 48, proxy.size.width * 0.72 / aspect), 60),
                                        isOn: template.id == current.id)
                                .id(template.id)
                        }
                    }
                    .padding(.horizontal, layout.margin)
                    .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                }
                // Frame terpilih selalu utuh di tengah, sisanya terlihat separuh di tepi.
                .onAppear { scroller.scrollTo(current.id, anchor: .center) }
                .onChange(of: current.id) { id in withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { scroller.scrollTo(id, anchor: .center) } }
            }
        }
        // Korsel sampai ke tepi layar, bukan terpotong di garis margin.
        .padding(.leading, -layout.margin)
        .padding(.trailing, layout.isWide ? 0 : -layout.margin)
    }

    private func frameGrid(_ templates: [FrameTemplate], current: FrameTemplate) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 24)], spacing: 32) {
                ForEach(templates) { template in
                    frameButton(template, height: 230, isOn: template.id == current.id)
                        .frame(height: 280, alignment: .bottom)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func frameButton(_ template: FrameTemplate, height: CGFloat, isOn: Bool) -> some View {
        Button { selection = template.id } label: {
            VStack(spacing: 8) {
                TemplateThumbnail(template: template, height: height.rounded(), showsName: false,
                                  filter: studio.filter, eventName: studio.event.name, date: studio.event.date)
                    .padding(5)
                    .overlay { if isOn { Rectangle().strokeBorder(Theme.safelight, lineWidth: 3) } }
                Text("\(template.name), \(template.shotCount) foto").font(.subheadline.weight(isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? Theme.paper : Theme.dim).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(template.name), \(template.shotCount) foto")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private func filters(_ layout: StageLayout) -> some View {
        if layout.isWide {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 8)], spacing: 8) { filterButtons }
        } else {
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { filterButtons } }
        }
    }

    private var filterButtons: some View {
        ForEach(PhotoFilter.allCases) { filter in
            let isOn = filter == studio.filter
            Button { studio.filter = filter } label: {
                Text(filter.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(isOn ? Theme.ink : Theme.paper)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(isOn ? Theme.paper : Theme.bench, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }

    // MARK: Memotret

    private func countdown(shot: Int, remaining: Int) -> some View {
        GeometryReader { proxy in
            let layout = StageLayout(proxy.size)
            let isMirror = camera.source == .builtIn
            ZStack {
                if isMirror {
                    CameraPreview(session: camera.phone.session).ignoresSafeArea()
                    if let aspect = studio.boothTemplateAspect {
                        // Area di luar garis akan terpotong oleh frame.
                        Rectangle().strokeBorder(Theme.paper.opacity(0.8), lineWidth: 2).aspectRatio(aspect, contentMode: .fit).padding(24)
                    }
                }
                VStack(spacing: 0) {
                    Text("\(remaining)")
                        .font(.system(size: min(proxy.size.width, proxy.size.height) * (layout.isShort ? 0.5 : 0.6), weight: .light, design: .serif))
                        .monospacedDigit()
                        .shadow(color: .black.opacity(isMirror ? 0.5 : 0), radius: 10)
                        .accessibilityLabel("\(remaining) detik lagi")
                        .frame(maxHeight: .infinity)
                    shotFooter(layout, title: isMirror ? "Siap berpose" : "Lihat ke arah kamera", current: shot)
                }
                .padding(layout.margin)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .environment(\.stageScale, CGFloat(layout.scale))
        }
    }

    private func shotFooter(_ layout: StageLayout, title: String, current: Int?) -> some View {
        VStack(spacing: 14) {
            GuestText(title, size: 20)
            ContactStrip(studio: studio, current: current, height: layout.isShort ? 52 : 72 * layout.scale)
        }
    }

    private func progress(_ title: String, _ detail: String?, current: Int?) -> some View {
        Stage { layout in
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(Theme.paper).padding(.bottom, 6)
                GuestText(title, size: 30, serif: true)
                if let detail { GuestText(detail, color: Theme.dim) }
            }
            .padding(.horizontal, layout.margin)
        } panel: { layout in
            ContactStrip(studio: studio, current: current, height: layout.isShort ? 52 : 72 * layout.scale)
        }
    }

    private func review(shot: Int, remaining: Int) -> some View {
        Stage { _ in
            if let url = studio.shotURL(at: shot) { FileImage(url: url).id(url).accessibilityLabel("Foto \(shot + 1)") }
        } panel: { layout in
            VStack(spacing: layout.gap) {
                ContactStrip(studio: studio, current: shot, height: layout.isShort ? 44 : 64 * layout.scale)
                GuestText("Lanjut dalam \(remaining)", color: Theme.dim).monospacedDigit()
            }
        } actions: { layout in
            ButtonPair(layout: layout) {
                if studio.machine.config.allowRetake {
                    Button("Ulangi") { studio.send(.retake) }.buttonStyle(BenchButtonStyle())
                }
                Button("Pakai foto ini") { studio.send(.accept) }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    // MARK: Hasil

    @ViewBuilder private var result: some View {
        if let session = studio.latest, let file = session.resultFile {
            let url = library.url(studio.event, result: file)
            Stage { _ in
                FileImage(url: url).shadow(color: .black.opacity(0.45), radius: 10, y: 4).accessibilityLabel("Hasil foto")
            } panel: { layout in
                VStack(spacing: layout.isShort ? 12 : 16) {
                    GuestQR(session: session, side: qrSide(layout), sideBySide: !layout.isWide)
                }
            } actions: { _ in
                VStack(spacing: 12) {
                    if studio.event.print.enabled { printControls(session) }
                    HStack(spacing: 12) {
                        ShareLink(item: url) { Text("Bagikan") }
                        Button("Selesai") { studio.send(.finish) }
                    }
                    .buttonStyle(BenchButtonStyle())
                }
            }
            .simultaneousGesture(TapGesture().onEnded { studio.send(.interact) })
            .onAppear { copies = studio.event.print.defaultCopies }
        }
    }

    private func qrSide(_ layout: StageLayout) -> CGFloat {
        layout.isWide ? min(layout.panelWidth * 0.6, layout.height * 0.34) : 104 * layout.scale
    }

    @ViewBuilder private func printControls(_ session: BoothSession) -> some View {
        let left = studio.remainingCopies(for: session)
        if left > 0 {
            let amount = min(copies, left)
            HStack(spacing: 12) {
                Button { copies = max(amount - 1, 1) } label: { Image(systemName: "minus") }
                    .buttonStyle(BenchButtonStyle(wide: false)).disabled(amount <= 1).accessibilityLabel("Kurangi lembar")
                Button(printer.isPrinting ? "Mencetak" : "Cetak \(amount)") {
                    Task { await studio.print(session, copies: amount, silent: settings.printerURL != nil) }
                }
                .buttonStyle(PrimaryButtonStyle()).disabled(printer.isPrinting)
                Button { copies = min(amount + 1, left) } label: { Image(systemName: "plus") }
                    .buttonStyle(BenchButtonStyle(wide: false)).disabled(amount >= left).accessibilityLabel("Tambah lembar")
            }
        } else {
            GuestText("Batas cetak untuk sesi ini sudah tercapai.", size: 15, color: Theme.dim)
        }
    }

    private func failed(_ text: String) -> some View {
        Stage { layout in
            VStack(spacing: 14) {
                GuestText("Foto belum berhasil", size: 30, serif: true)
                GuestText(text, color: Theme.dim)
            }
            .padding(.horizontal, layout.margin)
        } panel: { layout in
            ButtonPair(layout: layout) {
                Button("Batal") { studio.send(.finish) }.buttonStyle(BenchButtonStyle())
                Button("Coba lagi") { studio.send(.retry) }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    #if DEBUG
    private func runDemo() {
        guard let screen = Demo.requested?.screen, screen == .choose || screen == .result else { return }
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            studio.startGuestSession()
            guard screen == .result, let strip = studio.templates.first(where: { $0.shotCount == 3 }) else { return }
            studio.choose(strip)
        }
    }
    #endif
}
