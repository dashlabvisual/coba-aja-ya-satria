import BingkaiCore
import SwiftUI

/// Kode QR tamu beserta status apakah isinya sudah bisa dibuka.
struct GuestQR: View {
    @EnvironmentObject private var uploads: UploadManager
    let session: BoothSession
    var side: CGFloat = 200
    /// QR di kiri dan keterangan di kanan, supaya foto mendapat lebih banyak tinggi layar.
    var sideBySide = false

    private var link: URL? { session.guestLink ?? uploads.lateLinks[session.id] }

    var body: some View {
        if let link, let code = QRCode.image(link.absoluteString) {
            let arrangement = sideBySide ? AnyLayout(HStackLayout(spacing: 18)) : AnyLayout(VStackLayout(spacing: 10))
            arrangement {
                Image(uiImage: code).interpolation(.none).resizable().scaledToFit()
                    .frame(width: side, height: side)
                    .padding(12)
                    .background(.white, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel("Kode QR untuk membuka hasil di Google Drive")
                Text(uploads.isGuestReady(session) ? "Pindai untuk mengunduh" : "Sedang diunggah. QR aktif begitu selesai.")
                    .font(.subheadline).multilineTextAlignment(sideBySide ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SessionDetail: View {
    @EnvironmentObject private var uploads: UploadManager
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var studio: Studio
    @State var session: BoothSession
    @State private var showsPrint = false
    @State private var confirmDelete = false
    @State private var isRemaking = false

    private var live: BoothSession { studio.current(session) }
    private var resultURL: URL? { live.resultFile.map { library.url(studio.event, result: $0) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let resultURL {
                        FileImage(url: resultURL).frame(maxHeight: 460).shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                        actions(resultURL)
                    } else {
                        EmptyState(title: "Hasil gagal disusun", message: "Foto aslinya aman. Pilih frame untuk mencoba lagi.") { EmptyView() }
                    }
                    if live.guestLink != nil || uploads.lateLinks[live.id] != nil { GuestQR(session: live) }
                    remake
                    originals
                }
                .padding()
            }
            .navigationTitle("Sesi \(live.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Selesai") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) { Button("Hapus", role: .destructive) { confirmDelete = true } }
            }
            .safeAreaInset(edge: .bottom) { NoticeBanner(text: $studio.notice).padding(.bottom, 8) }
            .sheet(isPresented: $showsPrint) { PrintPanel(studio: studio, session: live) }
            .confirmationDialog("Hapus sesi \(live.number)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Hapus dari iPhone", role: .destructive) {
                    let target = live
                    dismiss()
                    studio.delete(target)
                }
            } message: { Text("Berkas yang sudah ada di Google Drive tidak ikut dihapus.") }
            #if DEBUG
            .onAppear { if Demo.requested?.screen == .print { showsPrint = true } }
            #endif
        }
    }

    private func actions(_ url: URL) -> some View {
        HStack(spacing: 12) {
            if studio.event.print.enabled {
                Button { showsPrint = true } label: { Text("Cetak").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
            ShareLink(item: url) { Text("Bagikan").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
        }
        .controlSize(.large)
    }

    private var remake: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Buat lagi dengan frame lain").font(.headline)
            Text("Menjadi sesi baru; hasil ini tetap ada.").font(.subheadline).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(library.templates.filter { $0.shotCount <= live.shots.count }) { template in
                        Button {
                            isRemaking = true
                            Task {
                                if let made = await studio.remake(live, template: template, filter: live.filter) { session = made }
                                isRemaking = false
                            }
                        } label: { TemplateThumbnail(template: template, height: 110) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Buat lagi dengan \(template.name)")
                    }
                }
            }
            .disabled(isRemaking)
            .opacity(isRemaking ? 0.5 : 1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var originals: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Foto asli").font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(live.shots) { shot in
                        VStack(alignment: .leading, spacing: 4) {
                            FileImage(url: library.url(studio.event, original: shot.file), maxPixel: 400).frame(height: 90)
                            Text(shot.originalName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Pilihan cetak dengan pratinjau posisi gambar di kertas sebenarnya.
struct PrintPanel: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var printer: PrintService
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var studio: Studio
    let session: BoothSession
    @State private var copies = 1
    @State private var paper: PaperSize?
    @State private var scaling: PrintScaling = .fill
    @State private var loaded = false

    private var sheet: PrintSheet { studio.sheet(for: session, paper: paper, scaling: scaling) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SheetPreview(sheet: sheet, url: session.resultFile.map { library.url(studio.event, result: $0) })
                        .frame(height: 220).frame(maxWidth: .infinity)
                } footer: {
                    Text(sheet.placements.count > 1
                         ? "Dua strip per lembar \(sheet.paper.name). Potong di garis tengah."
                         : "Kertas \(sheet.paper.name), \(sheet.paper.dimensionLabel)")
                }
                Section {
                    NavigationLink { PaperPicker(paper: $paper) } label: {
                        LabeledContent("Ukuran kertas", value: paper?.name ?? "Mengikuti frame")
                    }
                    Picker("Skala", selection: $scaling) {
                        ForEach(PrintScaling.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Stepper("Jumlah: \(copies) lembar", value: $copies, in: 1...30)
                }
                Section {
                    Button { Task { await printer.choosePrinter() } } label: {
                        LabeledContent("Printer") { Text(settings.printerName ?? "Pilih saat mencetak") }
                    }
                    .foregroundStyle(.primary)
                    Button("Cetak \(copies) lembar") { send(silent: settings.printerURL != nil) }
                        .font(.headline)
                    if settings.printerURL != nil {
                        Button("Buka dialog cetak iOS") { send(silent: false) }
                    }
                }
                .disabled(printer.isPrinting)
            }
            .navigationTitle("Cetak sesi \(session.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Batal") { dismiss() } } }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                copies = studio.event.print.defaultCopies
                paper = studio.event.print.sheet
                scaling = studio.event.print.scaling
            }
        }
    }

    private func send(silent: Bool) {
        let sheet = self.sheet
        Task {
            await studio.print(session, copies: copies, sheet: sheet, silent: silent)
            dismiss()
        }
    }
}

struct SheetPreview: View {
    let sheet: PrintSheet
    let url: URL?

    var body: some View {
        GeometryReader { proxy in
            let size = sheet.paper.points(orientation: sheet.orientation)
            let scale = min(proxy.size.width / size.width, proxy.size.height / size.height)
            ZStack(alignment: .topLeading) {
                Color.white
                if let url {
                    ForEach(sheet.placements.indices, id: \.self) { index in
                        let rect = sheet.placements[index]
                        FileImage(url: url, maxPixel: 700, fill: true)
                            .frame(width: rect.width * scale, height: rect.height * scale)
                            .offset(x: rect.minX * scale, y: rect.minY * scale)
                    }
                }
                if sheet.placements.count > 1 {
                    Path { path in
                        if sheet.orientation == .portrait {
                            path.move(to: CGPoint(x: size.width * scale / 2, y: 0))
                            path.addLine(to: CGPoint(x: size.width * scale / 2, y: size.height * scale))
                        } else {
                            path.move(to: CGPoint(x: 0, y: size.height * scale / 2))
                            path.addLine(to: CGPoint(x: size.width * scale, y: size.height * scale / 2))
                        }
                    }
                    .stroke(Color.gray, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .frame(width: size.width * scale, height: size.height * scale)
            .clipped()
            .border(Color.gray.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel("Pratinjau kertas \(sheet.paper.name)")
    }
}
