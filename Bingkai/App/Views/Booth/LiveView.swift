import BingkaiCore
import PhotosUI
import SwiftUI

/// Layar fotografer: foto terakhir selalu tampil besar, sisanya tinggal digeser.
struct LiveView: View {
    @EnvironmentObject private var camera: CameraHub
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var uploads: UploadManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var studio: Studio
    @State private var selectedID: UUID?
    @State private var printing: BoothSession?
    @State private var showsQR = false
    @State private var picked: [PhotosPickerItem] = []

    /// Mengikuti hasil terbaru kecuali operator sedang melihat hasil lama.
    private var shown: BoothSession? {
        studio.sessions.first { $0.id == selectedID } ?? studio.sessions.first
    }

    var body: some View {
        GeometryReader { proxy in
            let layout = StageLayout(proxy.size)
            VStack(spacing: 0) {
                header
                if layout.isWide {
                    HStack(spacing: layout.gap) {
                        stage
                        VStack(spacing: 10) {
                            if layout.isShort { filmstrip(height: 52); Spacer(minLength: 0) } else { contactSheet }
                            framePicker
                            secondaryActions
                            shutter
                        }
                        .frame(width: layout.panelWidth)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                } else {
                    stage.padding(.horizontal)
                    filmstrip(height: layout.isRoomy ? 110 : 64).padding(.vertical, 10)
                    if layout.isRoomy {
                        HStack(spacing: 12) { framePicker; secondaryActions }.padding(.horizontal)
                    } else {
                        VStack(spacing: 10) { framePicker; secondaryActions }.padding(.horizontal)
                    }
                    shutter.padding(.horizontal).padding(.vertical, 10)
                }
            }
        }
        .ignoresSafeArea(.keyboard)
        .background(Theme.room.ignoresSafeArea())
        .foregroundStyle(Theme.paper)
        .preferredColorScheme(.dark)
        .overlay(alignment: .bottom) { NoticeBanner(text: $studio.notice).padding(.bottom, 90) }
        .onAppear {
            studio.enterLive()
            #if DEBUG
            if Demo.requested?.screen == .live {
                Task {
                    for _ in 0..<4 { studio.triggerShutter(); try? await Task.sleep(nanoseconds: 1_500_000_000) }
                }
            }
            #endif
        }
        .onDisappear { studio.leave() }
        .onChange(of: studio.latest?.id) { _ in selectedID = nil }
        .onChange(of: picked) { items in importPicked(items) }
        .sheet(item: $printing) { PrintPanel(studio: studio, session: $0) }
        .sheet(isPresented: $showsQR) {
            if let shown {
                VStack(spacing: 16) {
                    Text("Sesi \(shown.number)").font(.title2.weight(.semibold))
                    GuestQR(session: shown, side: 260)
                }
                .padding(28)
                .presentationDetents([.medium, .large])
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44) }
                .accessibilityLabel("Tutup mode Live")
            VStack(alignment: .leading, spacing: 2) {
                Text(camera.status.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(camera.transfer ?? (studio.event.drive.enabled ? uploads.status.text : "Tersimpan di iPhone"))
                    .font(.footnote).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            PhotosPicker(selection: $picked, maxSelectionCount: 30, matching: .images) {
                Image(systemName: "photo.on.rectangle").font(.headline).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Impor dari galeri iPhone")
        }
        .padding(.horizontal, 8)
        .tint(Theme.paper)
    }

    private var stage: some View {
        ZStack {
            if let shown, let file = shown.resultFile {
                FileImage(url: library.url(studio.event, result: file), maxPixel: 2000)
                    .id(shown.id)
                    .accessibilityLabel("Hasil sesi \(shown.number)")
            } else if shown == nil || studio.isRendering {
                waiting
            } else {
                Text("Hasil sesi ini gagal disusun. Buka dari daftar hasil untuk mencoba frame lain.")
                    .multilineTextAlignment(.center).padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let progress = progressText {
                Text(progress).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Theme.room.opacity(0.85), in: RoundedRectangle(cornerRadius: 8)).padding(.bottom, 10)
            }
        }
    }

    private var progressText: String? {
        if studio.isRendering { return "Menyusun hasil" }
        guard !studio.pending.isEmpty else { return nil }
        let need = studio.liveTemplate?.shotCount ?? studio.pending.count
        return "Foto \(studio.pending.count) dari \(need) masuk"
    }

    private var waiting: some View {
        VStack(spacing: 10) {
            Text(camera.status.isReady ? "Siap. Ambil foto di kamera." : camera.status.title)
                .font(.system(.title2, design: .serif)).multilineTextAlignment(.center)
            Text(waitingDetail).font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
        }
        .frame(maxWidth: 380)
    }

    private var waitingDetail: String {
        switch camera.status {
        case .searching: return "Sambungkan kamera ke iPhone, nyalakan, lalu pilih mode USB PTP bila kamera bertanya."
        case .denied: return "Buka Pengaturan iOS, pilih Bingkai, lalu izinkan Kamera."
        case .reading: return "Kartu yang penuh perlu waktu lebih lama. Foto lama tidak akan diimpor."
        case .ready: return "Hasil dengan frame muncul di sini beberapa detik setelah shutter ditekan."
        default: return "Cabut lalu pasang lagi kabelnya bila pesan ini tidak hilang."
        }
    }

    private func filmstrip(height: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(studio.sessions.prefix(60)) { session in thumbnail(session).frame(height: height) }
            }
            .padding(.horizontal)
        }
        .frame(height: studio.sessions.isEmpty ? 0 : height)
    }

    /// Lembar kontak di iPad: semua hasil terlihat sambil foto terbaru tetap besar.
    private var contactSheet: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                ForEach(studio.sessions.prefix(120)) { session in thumbnail(session).frame(height: 84) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func thumbnail(_ session: BoothSession) -> some View {
        if let file = session.resultFile {
            Button { selectedID = session.id } label: {
                FileImage(url: library.url(studio.event, result: file), maxPixel: 400)
                    .overlay { if session.id == shown?.id { Rectangle().strokeBorder(Theme.safelight, lineWidth: 3) } }
            }
            .accessibilityLabel("Tampilkan sesi \(session.number)")
            .accessibilityAddTraits(session.id == shown?.id ? .isSelected : [])
        }
    }

    private var framePicker: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Frame", selection: $studio.liveTemplateID) {
                    Text("Otomatis").tag(UUID?.none)
                    ForEach(studio.templates) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            } label: { menuLabel("Frame", studio.liveTemplate?.name ?? "Otomatis") }
                .onChange(of: studio.liveTemplateID) { _ in studio.liveTemplateChanged() }
            Menu {
                Picker("Filter", selection: $studio.filter) { ForEach(PhotoFilter.allCases) { Text($0.label).tag($0) } }
            } label: { menuLabel("Filter", studio.filter.label) }
            if !studio.pending.isEmpty {
                Button("Buang") { studio.clearPending() }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityLabel("Buang foto yang belum lengkap")
            }
        }
    }

    private func menuLabel(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(Theme.dim)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paper).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .padding(.horizontal, 14)
        .background(Theme.bench, in: RoundedRectangle(cornerRadius: 12))
    }

    private var secondaryActions: some View {
        HStack(spacing: 10) {
            if studio.event.print.enabled {
                Button("Cetak") { printing = shown }.disabled(shown?.resultFile == nil)
            }
            if studio.event.drive.enabled, studio.event.drive.guestLinks {
                Button("QR") { showsQR = true }.disabled(!hasQR)
            }
            if let file = shown?.resultFile {
                ShareLink(item: library.url(studio.event, result: file)) { Text("Bagikan") }
            }
        }
        .buttonStyle(BenchButtonStyle())
    }

    @ViewBuilder private var shutter: some View {
        if camera.canTrigger {
            Button("Ambil foto") { studio.triggerShutter() }.buttonStyle(PrimaryButtonStyle())
        }
    }

    private var hasQR: Bool { shown.map { $0.guestLink != nil || uploads.lateLinks[$0.id] != nil } ?? false }

    private func importPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        picked = []
        Task {
            for (index, item) in items.enumerated() {
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                if let data = try? await item.loadTransferable(type: Data.self) {
                    studio.importPhoto(data, name: "Galeri-\(index + 1).\(ext)")
                } else {
                    studio.notice = "Satu foto dari galeri tidak bisa dibuka."
                }
            }
        }
    }
}
