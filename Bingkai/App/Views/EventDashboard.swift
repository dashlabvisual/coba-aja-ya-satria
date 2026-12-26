import BingkaiCore
import SwiftUI

/// Layar persiapan operator. Pertanyaan yang dijawab: apakah semuanya siap untuk mulai?
struct EventDashboard: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var account: GoogleAccount
    @EnvironmentObject private var uploads: UploadManager
    @EnvironmentObject private var printer: PrintService
    @Environment(\.openURL) private var openURL
    @StateObject private var studio: Studio
    @State private var running: FlowMode?
    @State private var sheet: Sheet?
    @State private var confirmDelete = false
    @State private var folderLink: URL?
    private let onDelete: () -> Void

    enum Sheet: Identifiable {
        case edit, uploads, settings, camera
        case session(BoothSession)
        var id: String {
            switch self {
            case .edit: return "edit"
            case .uploads: return "uploads"
            case .settings: return "settings"
            case .camera: return "camera"
            case .session(let session): return session.id.uuidString
            }
        }
    }

    init(app: AppModel, event: BoothEvent, onDelete: @escaping () -> Void) {
        self.onDelete = onDelete
        _studio = StateObject(wrappedValue: Studio(app: app, event: event))
    }

    private var event: BoothEvent { studio.event }

    var body: some View {
        let _ = Trace.note("gambar dasbor, sheet \(sheet?.id ?? "-")")
        GeometryReader { proxy in
            let _ = Trace.note("lebar \(proxy.size.width)")
            if proxy.size.width >= 640 {
                HStack(spacing: 0) {
                    List { start; readiness }.frame(width: 360)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(resultsTitle).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            gallery
                        }
                        .padding(.vertical, 20)
                        .padding(.trailing, 20)
                    }
                }
            } else {
                List {
                    start
                    readiness
                    Section(title: resultsTitle) { gallery }
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(event.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button("Ubah acara") { sheet = .edit }
                    if let folderLink {
                        Button("Buka folder di Google Drive") { openURL(folderLink) }
                        ShareLink("Bagikan tautan folder", item: folderLink)
                    }
                    Button("Hapus acara", role: .destructive) { confirmDelete = true }
                } label: { Label("Lainnya", systemImage: "ellipsis.circle") }
            }
        }
        .task(id: uploads.status) { folderLink = await uploads.eventLink(event) }
        .safeAreaInset(edge: .bottom) { NoticeBanner(text: $studio.notice).padding(.bottom, 8) }
        .fullScreenCover(item: $running) { mode in
            switch mode {
            case .live: LiveView(studio: studio)
            case .booth: BoothView(studio: studio)
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .edit: EventEditor(event: event, isNew: false) { _ in }
            case .uploads: UploadsView()
            case .settings: SettingsView()
            case .camera: CameraCheck()
            case .session(let session): SessionDetail(studio: studio, session: session)
            }
        }
        .confirmationDialog("Hapus \(event.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Hapus acara dan semua fotonya", role: .destructive) {
                uploads.removeJobs { $0.eventID == event.id }
                let target = event
                onDelete()
                library.delete(target)
            }
        } message: {
            Text(pendingForEvent > 0
                 ? "\(pendingForEvent) berkas belum terunggah dan akan hilang. Berkas yang sudah ada di Google Drive tidak ikut dihapus."
                 : "Foto di iPhone dihapus permanen. Berkas di Google Drive tidak ikut dihapus.")
        }
        #if DEBUG
        .onAppear(perform: openDemo)
        #endif
    }

    private var resultsTitle: String { studio.sessions.isEmpty ? "Hasil" : "Hasil (\(studio.sessions.count))" }

    /// Mode utama acara menjadi satu-satunya tombol menonjol; mode lainnya tetap satu ketukan.
    private var start: some View {
        let main = event.mode, other: FlowMode = main == .live ? .booth : .live
        return Section {
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    if let frame = studio.templates.first(where: { !$0.isPlain }) ?? studio.templates.first {
                        TemplateThumbnail(template: frame, height: 110, showsName: false, eventName: event.name, date: event.date)
                            .frame(maxWidth: 130)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(main.label).font(.title3.weight(.semibold))
                        Text(main == .live ? "Foto dari kamera langsung muncul dengan frame." : "Tamu mulai sendiri dengan hitung mundur.")
                            .font(.subheadline).foregroundStyle(Theme.note)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Mulai \(main.label)") { running = main }.buttonStyle(PrimaryButtonStyle())
                Button("Mulai \(other.label)") { running = other }.buttonStyle(QuietButtonStyle())
            }
            .padding(.vertical, 8)
        }
    }

    private var readiness: some View {
        Section(title: "Kesiapan") {
            Picker("Sumber foto", selection: $settings.cameraSource) {
                ForEach(CameraSource.allCases) { Text($0.label).tag($0) }
            }
            Button { Trace.note("aksi kamera, sheet \(sheet?.id ?? "-")"); sheet = .camera } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cek kamera")
                    Text("Sambungkan dan coba satu foto sebelum tamu datang.").font(.footnote).foregroundStyle(Theme.note)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.primary)
            driveRow
            if event.print.enabled { printerRow }
        }
    }

    private var pendingForEvent: Int { uploads.jobs.filter { $0.eventID == event.id && $0.state != .done }.count }

    @ViewBuilder private var driveRow: some View {
        if !event.drive.enabled {
            LabeledContent("Google Drive", value: "Dimatikan untuk acara ini")
        } else if !account.isSignedIn {
            Button { Trace.note("aksi drive, sheet \(sheet?.id ?? "-")"); sheet = .settings } label: {
                LabeledContent("Google Drive") { Text("Masuk") }
            }
            .foregroundStyle(.primary)
        } else {
            Button { sheet = .uploads } label: {
                VStack(alignment: .leading, spacing: 3) {
                    LabeledContent("Google Drive") { Text(uploads.waitingCount > 0 ? "\(uploads.waitingCount) menunggu" : "Siap") }
                    Text(uploads.status == .idle ? (account.email ?? "Tersambung") : uploads.status.text)
                        .font(.footnote).foregroundStyle(uploads.status.needsAttention ? Theme.alert : Theme.note)
                }
            }
            .foregroundStyle(.primary)
        }
    }

    private var printerRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { Task { await printer.choosePrinter() } } label: {
                LabeledContent("Printer") { Text(settings.printerName ?? "Pilih printer") }
            }
            .foregroundStyle(.primary)
            Text(printerDetail).font(.footnote).foregroundStyle(Theme.note)
        }
    }

    private var printerDetail: String {
        var parts = ["Kertas \(event.print.sheet?.name ?? "mengikuti frame")"]
        if let left = event.print.sheetsRemaining { parts.append("sisa \(left) lembar") }
        if event.print.autoPrint { parts.append("cetak otomatis \(event.print.defaultCopies) lembar") }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var gallery: some View {
        if studio.sessions.isEmpty {
            EmptyState(title: "Belum ada hasil", message: "Hasil muncul di sini begitu foto pertama masuk dari kamera.") { EmptyView() }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(studio.sessions) { session in
                    Button { sheet = .session(session) } label: { SessionTile(studio: studio, session: session) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
        }
    }

    #if DEBUG
    private func openDemo() {
        guard let demo = Demo.requested, running == nil, studio.sessions.isEmpty else { return }
        switch demo.screen {
        case .live: running = .live
        case .booth, .choose, .result: running = .booth
        case .dashboard, .print:
            studio.enterLive()
            Task {
                for _ in 0..<5 {
                    studio.triggerShutter()
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
                studio.leave()
                if demo.screen == .print, let session = studio.sessions.last { sheet = .session(session) }
            }
        default: break
        }
    }
    #endif
}

struct SessionTile: View {
    @EnvironmentObject private var uploads: UploadManager
    @ObservedObject var studio: Studio
    let session: BoothSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.gray.opacity(0.12)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let file = session.resultFile {
                        FileImage(url: studio.app.library.url(studio.event, result: file), maxPixel: 400).padding(4)
                    } else {
                        Text("Gagal disusun").font(.caption).multilineTextAlignment(.center)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(String(format: "%03d", session.number) + " " + label).font(.caption2).foregroundStyle(Theme.note).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sesi \(session.number), \(label)")
        .accessibilityAddTraits(.isButton)
    }

    private var label: String {
        switch uploads.status(of: session) {
        case .none: return "di iPhone"
        case .waiting: return "menunggu"
        case .done: return "di Drive"
        case .failed: return "gagal upload"
        }
    }
}
