import BingkaiCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct TemplateLibraryView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var editing: FrameTemplate?
    @State private var showsNew = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16)], spacing: 24) {
                    ForEach(library.templates) { template in
                        Button { editing = template } label: {
                            VStack(spacing: 8) {
                                TemplateThumbnail(template: template, height: 170, showsName: false).frame(height: 170)
                                Text(template.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text("\(template.paper.name), \(template.shotCount) foto").font(.caption).foregroundStyle(Theme.note)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Frame")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Selesai") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("Frame baru") { showsNew = true } }
            }
            .sheet(isPresented: $showsNew) { NewTemplateView { editing = $0 } }
            .fullScreenCover(item: $editing) { TemplateEditor(template: $0) }
            #if DEBUG
            .onAppear {
                if Demo.requested?.screen == .editor, editing == nil { editing = library.templates.first { $0.shotCount == 4 } }
            }
            #endif
        }
    }
}

/// Memilih frame mana saja yang dipakai di sebuah acara.
struct TemplatePicker: View {
    @EnvironmentObject private var library: Library
    @Binding var selection: [UUID]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16)], spacing: 24) {
                ForEach(library.templates) { template in
                    let isOn = selection.contains(template.id)
                    Button {
                        if isOn { selection.removeAll { $0 == template.id } } else { selection.append(template.id) }
                    } label: {
                        VStack(spacing: 8) {
                            TemplateThumbnail(template: template, height: 160, showsName: false).frame(height: 160).opacity(isOn ? 1 : 0.45)
                            Label(template.name, systemImage: isOn ? "checkmark.circle.fill" : "circle").font(.subheadline).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding()
        }
        .navigationTitle("Frame acara")
    }
}

/// Frame baru dari tata letak bawaan atau dari PNG rancangan sendiri.
struct NewTemplateView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    var onCreate: (FrameTemplate) -> Void
    @State private var paper: PaperSize? = .r4
    @State private var orientation: Orientation = .portrait
    @State private var layout: TemplateLayout = .classic
    @State private var picked: PhotosPickerItem?
    @State private var importsFile = false
    @State private var problem: String?

    private var chosenPaper: PaperSize { paper ?? .r4 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { PaperPicker(paper: $paper, allowsAutomatic: false) } label: {
                        LabeledContent("Ukuran", value: chosenPaper.name)
                    }
                    Picker("Orientasi", selection: $orientation) {
                        ForEach(Orientation.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    PhotosPicker("Pilih PNG dari Foto", selection: $picked, matching: .images)
                    Button("Pilih PNG dari Berkas") { importsFile = true }
                    if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.alert) }
                } header: { SectionTitle("Rancangan sendiri") } footer: {
                    Text("Ekspor PNG transparan berukuran \(pixelHint) dari Canva atau Photoshop. Lubang transparan dikenali otomatis sebagai tempat foto.")
                        .foregroundStyle(Theme.note)
                }
                Section(title: "Mulai dari tata letak") {
                    Picker("Tata letak", selection: $layout) { ForEach(TemplateLayout.allCases) { Text($0.name).tag($0) } }
                    TemplateThumbnail(template: draft, height: 200, showsName: false).frame(maxWidth: .infinity)
                    Button("Buat frame ini") { finish(draft) }
                }
            }
            .navigationTitle("Frame baru")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Batal") { dismiss() } } }
            .onChange(of: picked) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { importDesign(data, name: "Frame kustom") }
                    else { problem = "Gambar tidak bisa dibuka dari Foto." }
                    picked = nil
                }
            }
            .fileImporter(isPresented: $importsFile, allowedContentTypes: [.png]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) { importDesign(data, name: url.deletingPathExtension().lastPathComponent) }
                else { problem = "Berkas tidak bisa dibuka." }
            }
        }
    }

    private var draft: FrameTemplate { TemplateFactory.make(layout, paper: chosenPaper, orientation: orientation) }
    private var pixelHint: String {
        let size = chosenPaper.pixels(dpi: 300, orientation: orientation)
        return "\(size.width) x \(size.height) piksel"
    }

    private func importDesign(_ data: Data, name: String) {
        do { finish(try FrameImporter.makeTemplate(data, name: name, paper: chosenPaper, orientation: orientation, library: library)) }
        catch { problem = error.localizedDescription }
    }

    private func finish(_ template: FrameTemplate) {
        library.save(template)
        dismiss()
        // Editor dibuka setelah lembar ini benar-benar tertutup.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { onCreate(template) }
    }
}

enum FrameImporter {
    enum Problem: LocalizedError {
        case unreadable, opaque
        case aspect(String)
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Berkas ini bukan gambar yang bisa dibaca."
            case .opaque: return "Gambar tidak punya lubang transparan. Ekspor ulang sebagai PNG dengan latar transparan."
            case .aspect(let detail): return detail
            }
        }
    }

    @MainActor
    static func makeTemplate(_ data: Data, name: String, paper: PaperSize, orientation: Orientation, library: Library) throws -> FrameTemplate {
        guard let image = UIImage(data: data)?.cgImage else { throw Problem.unreadable }
        let aspect = Double(image.width) / Double(image.height), wanted = paper.aspect(orientation)
        guard abs(aspect / wanted - 1) < 0.04 else {
            let size = paper.pixels(dpi: 300, orientation: orientation)
            throw Problem.aspect("Perbandingan sisi gambar (\(image.width) x \(image.height)) tidak cocok dengan \(paper.name) \(orientation.label.lowercased()). Pakai \(size.width) x \(size.height) piksel atau ganti ukuran di atas.")
        }
        let slots = detectSlots(image)
        guard !slots.isEmpty else { throw Problem.opaque }
        let file = try library.importAsset(data, ext: "png")
        return TemplateFactory.custom(name: Naming.sanitize(name, fallback: "Frame kustom"), paper: paper, orientation: orientation, overlayFile: file, slots: slots)
    }

    static func detectSlots(_ image: CGImage) -> [UnitRect] {
        let scale = min(1, 700 / Double(max(image.width, image.height)))
        let width = max(Int(Double(image.width) * scale), 1), height = max(Int(Double(image.height) * scale), 1)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return [] }
        let alpha = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
        return SlotDetector.detect(alpha: alpha, width: width, height: height)
    }
}
