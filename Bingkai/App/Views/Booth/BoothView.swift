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
    @State private var selection: UUID?
    @State private var copies = 1

    var body: some View {
        ZStack {
            Theme.room.ignoresSafeArea()
            content
        }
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
        case .waiting(let shot): waiting(shot: shot)
        case .review(let shot, let remaining): review(shot: shot, remaining: remaining)
        case .composing: message("Menyusun hasil", nil)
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
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 48) { attractPreview.frame(maxHeight: 560); attractText.frame(minWidth: 300) }
                VStack(spacing: 32) { attractPreview.frame(maxHeight: 420); attractText }
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!camera.status.isReady)
    }

    private var attractPreview: some View {
        TemplateThumbnail(template: studio.templates.first { !$0.isPlain } ?? studio.templates[0], height: 420, showsName: false,
                          eventName: studio.event.name, date: studio.event.date)
    }

    private var attractText: some View {
        VStack(spacing: 16) {
            Text(studio.event.name)
                .font(.system(size: 40, weight: .regular, design: .serif))
                .multilineTextAlignment(.center).minimumScaleFactor(0.6)
            Text(camera.status.isReady ? "Sentuh layar untuk berfoto" : camera.status.title)
                .font(.title3).foregroundStyle(camera.status.isReady ? Theme.safelight : Theme.dim)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: Pilih frame

    private var chooser: some View {
        let templates = studio.templates
        let current = templates.first { $0.id == selection } ?? templates[0]
        return VStack(spacing: 20) {
            Text(templates.count > 1 ? "Pilih frame" : "Pilih warna").font(.system(.largeTitle, design: .serif))
            GeometryReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: 24) {
                        ForEach(templates) { template in
                            Button { selection = template.id } label: {
                                VStack(spacing: 10) {
                                    TemplateThumbnail(template: template, height: max(proxy.size.height - 70, 80), showsName: false,
                                                      filter: studio.filter, eventName: studio.event.name, date: studio.event.date)
                                        .padding(5)
                                        .overlay { if template.id == current.id { Rectangle().strokeBorder(Theme.safelight, lineWidth: 3) } }
                                    Text("\(template.name), \(template.shotCount) foto").font(.subheadline)
                                        .foregroundStyle(template.id == current.id ? Theme.paper : Theme.dim)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(template.id == current.id ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 24)
                    .frame(minWidth: proxy.size.width)
                }
            }
            if studio.event.capture.offerFilters {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(PhotoFilter.allCases) { filter in
                            Button(filter.label) { studio.filter = filter }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(filter == studio.filter ? Theme.ink : Theme.paper)
                                .padding(.horizontal, 16).frame(minHeight: 44)
                                .background(filter == studio.filter ? Theme.paper : Theme.bench, in: RoundedRectangle(cornerRadius: 10))
                                .accessibilityAddTraits(filter == studio.filter ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
            HStack(spacing: 12) {
                Button("Batal") { studio.send(.finish) }.buttonStyle(BenchButtonStyle())
                Button("Mulai foto") { studio.choose(current) }.buttonStyle(PrimaryButtonStyle())
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
        }
        .padding(.vertical, 24)
    }

    // MARK: Memotret

    private func countdown(shot: Int, remaining: Int) -> some View {
        ZStack {
            if camera.source == .builtIn {
                CameraPreview(session: camera.phone.session).ignoresSafeArea()
                if let aspect = studio.boothTemplateAspect {
                    // Area di luar garis akan terpotong oleh frame.
                    Rectangle().strokeBorder(Theme.paper.opacity(0.8), lineWidth: 2).aspectRatio(aspect, contentMode: .fit).padding(24)
                }
            }
            VStack(spacing: 8) {
                Text("\(remaining)")
                    .font(.system(size: 220, weight: .light, design: .serif)).monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .shadow(color: .black.opacity(camera.source == .builtIn ? 0.5 : 0), radius: 10)
                    .accessibilityLabel("\(remaining) detik lagi")
                Text(camera.source == .builtIn ? shotLabel(shot) : "Lihat ke arah kamera. \(shotLabel(shot))")
                    .font(.title3).multilineTextAlignment(.center)
            }
            .padding()
        }
    }

    private func shotLabel(_ shot: Int) -> String {
        studio.machine.shotCount > 1 ? "Foto \(shot + 1) dari \(studio.machine.shotCount)" : "Siap berpose"
    }

    private func waiting(shot: Int) -> some View {
        message(studio.hint == nil ? "Mengambil foto" : "Menunggu foto dari kamera", studio.hint)
    }

    private func review(shot: Int, remaining: Int) -> some View {
        VStack(spacing: 20) {
            if let url = studio.shotURL(at: shot) { FileImage(url: url).id(url).frame(maxWidth: .infinity, maxHeight: .infinity) }
            Text(studio.machine.shotCount > 1 ? "Foto \(shot + 1) dari \(studio.machine.shotCount), lanjut dalam \(remaining)" : "Lanjut dalam \(remaining)")
                .font(.subheadline).foregroundStyle(Theme.dim).monospacedDigit()
            HStack(spacing: 12) {
                if studio.machine.config.allowRetake {
                    Button("Ulangi") { studio.send(.retake) }.buttonStyle(BenchButtonStyle())
                }
                Button("Pakai foto ini") { studio.send(.accept) }.buttonStyle(PrimaryButtonStyle())
            }
            .frame(maxWidth: 520)
        }
        .padding(24)
    }

    // MARK: Hasil

    @ViewBuilder private var result: some View {
        if let session = studio.latest, let file = session.resultFile {
            let url = library.url(studio.event, result: file)
            GeometryReader { proxy in
                if proxy.size.width > proxy.size.height {
                    HStack(spacing: 36) {
                        FileImage(url: url).frame(maxWidth: .infinity, maxHeight: .infinity)
                        ScrollView { resultActions(session, url: url, qrSide: 170) }.frame(width: 320)
                    }
                } else {
                    VStack(spacing: 20) {
                        FileImage(url: url).frame(maxWidth: .infinity, maxHeight: .infinity)
                        resultActions(session, url: url, qrSide: min(proxy.size.height * 0.17, 200))
                    }
                }
            }
            .padding(24)
            .simultaneousGesture(TapGesture().onEnded { studio.send(.interact) })
            .onAppear { copies = studio.event.print.defaultCopies }
        }
    }

    private func resultActions(_ session: BoothSession, url: URL, qrSide: CGFloat) -> some View {
        VStack(spacing: 14) {
            GuestQR(session: session, side: qrSide)
            if studio.event.print.enabled { printControls(session) }
            HStack(spacing: 12) {
                ShareLink(item: url) { Text("Bagikan") }
                Button("Selesai") { studio.send(.finish) }
            }
            .buttonStyle(BenchButtonStyle())
        }
        .frame(maxWidth: 520)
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
            Text("Batas cetak untuk sesi ini sudah tercapai.").font(.subheadline).foregroundStyle(Theme.dim)
        }
    }

    // MARK: Pesan

    private func message(_ title: String, _ detail: String?) -> some View {
        VStack(spacing: 12) {
            Text(title).font(.system(.largeTitle, design: .serif))
            if let detail { Text(detail).font(.title3).foregroundStyle(Theme.dim) }
        }
        .multilineTextAlignment(.center)
        .padding(32)
    }

    private func failed(_ text: String) -> some View {
        VStack(spacing: 24) {
            message("Foto belum berhasil", text)
            HStack(spacing: 12) {
                Button("Batal") { studio.send(.finish) }.buttonStyle(BenchButtonStyle())
                Button("Coba lagi") { studio.send(.retry) }.buttonStyle(PrimaryButtonStyle())
            }
            .frame(maxWidth: 520)
        }
        .padding(24)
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
