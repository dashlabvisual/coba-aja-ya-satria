import BingkaiCore
import PhotosUI
import SwiftUI

struct TemplateEditor: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State var template: FrameTemplate
    @State private var original: FrameTemplate
    @State private var selected: UUID?
    @State private var picked: PhotosPickerItem?
    @State private var pickedBackground: PhotosPickerItem?
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var problem: String?

    init(template: FrameTemplate) {
        _template = State(initialValue: template)
        _original = State(initialValue: template)
    }

    var body: some View {
        NavigationStack {
            Group {
                // Memakai size class, bukan ukuran: papan ketik mengubah ukuran dan akan menukar susunan saat mengetik.
                if horizontalSize == .regular || verticalSize == .compact {
                    HStack(spacing: 0) { canvas; form.frame(width: verticalSize == .compact ? 330 : 380) }
                } else {
                    VStack(spacing: 0) { canvas.frame(height: 320); form }
                }
            }
            .navigationTitle(template.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { if template == original { dismiss() } else { confirmDiscard = true } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") {
                        library.save(template)
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Buang perubahan?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Buang", role: .destructive) { dismiss() }
            }
            .confirmationDialog("Hapus frame \(template.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Hapus", role: .destructive) {
                    library.delete(original)
                    dismiss()
                }
            } message: { Text("Hasil yang sudah jadi tidak berubah.") }
            .onChange(of: picked) { load($0, into: \.overlayFile) }
            .onChange(of: pickedBackground) { load($0, into: \.backgroundFile) }
        }
    }

    private var canvas: some View {
        TemplateCanvas(template: $template, selected: $selected)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.secondarySystemBackground))
    }

    private var form: some View {
        Form {
            if let index = template.slots.firstIndex(where: { $0.id == selected }) {
                slotSection(index)
            } else if let index = template.texts.firstIndex(where: { $0.id == selected }) {
                textSection(index)
            } else {
                Section { Text("Ketuk foto atau teks di pratinjau untuk mengubahnya. Geser untuk memindahkan, tarik sudut kanan bawah untuk mengubah ukuran.").font(.subheadline).foregroundStyle(Theme.note) }
            }
            Section(title: "Frame") {
                LabeledField(title: "Nama frame") { TextField("Nama frame", text: $template.name) }
                LabeledContent("Ukuran", value: "\(template.paper.name) \(template.orientation.label.lowercased())")
                ColorPicker("Warna latar", selection: color($template.background), supportsOpacity: false)
                PhotosPicker(template.overlayFile == nil ? "Tambah PNG di atas foto" : "Ganti PNG di atas foto", selection: $picked, matching: .images)
                if template.overlayFile != nil { Button("Lepas PNG", role: .destructive) { template.overlayFile = nil } }
                PhotosPicker(template.backgroundFile == nil ? "Tambah gambar latar" : "Ganti gambar latar", selection: $pickedBackground, matching: .images)
                if template.backgroundFile != nil { Button("Lepas gambar latar", role: .destructive) { template.backgroundFile = nil } }
                if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.alert) }
            }
            Section {
                Button("Tambah tempat foto", action: addSlot)
                Button("Tambah teks", action: addText)
            }
            Section {
                Button("Gandakan frame") {
                    var copy = template
                    copy.id = UUID()
                    copy.name += " (salinan)"
                    library.save(copy)
                    dismiss()
                }
                Button("Hapus frame", role: .destructive) { confirmDelete = true }
            }
        }
    }

    private func slotSection(_ index: Int) -> some View {
        Section(title: "Tempat foto") {
            Stepper("Diisi foto ke-\(template.slots[index].shotIndex + 1)", value: $template.slots[index].shotIndex, in: 0...max(template.slots.count - 1, 0))
            LabeledContent("Rotasi \(Int(template.slots[index].rotation))°") {
                Slider(value: $template.slots[index].rotation, in: -30...30, step: 1).accessibilityLabel("Rotasi")
            }
            LabeledContent("Sudut bulat") {
                Slider(value: $template.slots[index].cornerRadius, in: 0...0.5).accessibilityLabel("Sudut bulat")
            }
            Button("Hapus tempat foto", role: .destructive) {
                selected = nil
                template.slots.remove(at: index)
                compactShots()
            }
            .disabled(template.slots.count == 1)
        }
    }

    private func textSection(_ index: Int) -> some View {
        Section {
            LabeledField(title: "Teks") { TextField("Tulis teks", text: $template.texts[index].text, axis: .vertical) }
            Picker("Huruf", selection: $template.texts[index].font) { ForEach(FrameFont.allCases, id: \.self) { Text($0.label).tag($0) } }
            LabeledContent("Ukuran") {
                Slider(value: $template.texts[index].size, in: 0.01...0.2).accessibilityLabel("Ukuran huruf")
            }
            Toggle("Tebal", isOn: $template.texts[index].bold)
            ColorPicker("Warna", selection: color($template.texts[index].color), supportsOpacity: false)
            Button("Hapus teks", role: .destructive) {
                selected = nil
                template.texts.remove(at: index)
            }
        } header: { SectionTitle("Teks") } footer: { Text("Kode {acara}, {tanggal}, {jam}, dan {sesi} diganti otomatis di setiap hasil.").foregroundStyle(Theme.note) }
    }

    private func color(_ value: Binding<RGBColor>) -> Binding<Color> {
        Binding(get: { Color(uiColor: value.wrappedValue.uiColor) }, set: { value.wrappedValue = RGBColor(UIColor($0)) })
    }

    private func addSlot() {
        let slot = PhotoSlot(rect: UnitRect(x: 0.3, y: 0.35, width: 0.4, height: 0.3), shotIndex: template.shotCount)
        template.slots.append(slot)
        template.isPlain = false
        selected = slot.id
    }

    private func addText() {
        let layer = TextLayer(text: "{acara}", rect: UnitRect(x: 0.1, y: 0.44, width: 0.8, height: 0.12), size: 0.05, color: template.background.readableInk)
        template.texts.append(layer)
        template.isPlain = false
        selected = layer.id
    }

    /// Urutan foto harus rapat, supaya aplikasi tidak menunggu jepretan yang tidak dipakai.
    private func compactShots() {
        let order = Array(Set(template.slots.map(\.shotIndex))).sorted()
        for index in template.slots.indices {
            template.slots[index].shotIndex = order.firstIndex(of: template.slots[index].shotIndex) ?? 0
        }
    }

    private func load(_ item: PhotosPickerItem?, into field: WritableKeyPath<FrameTemplate, String?>) {
        guard let item else { return }
        Task {
            defer { picked = nil; pickedBackground = nil }
            guard let data = try? await item.loadTransferable(type: Data.self), UIImage(data: data) != nil else {
                problem = "Gambar tidak bisa dibuka."
                return
            }
            do {
                let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "png"
                template[keyPath: field] = try library.importAsset(data, ext: ext)
                template.isPlain = false
                problem = nil
            } catch { problem = "Gambar gagal disimpan: \(error.localizedDescription)" }
        }
    }
}

/// Pratinjau yang bisa disentuh. Gambar dirender ulang setelah gerakan selesai.
private struct TemplateCanvas: View {
    @EnvironmentObject private var library: Library
    @Binding var template: FrameTemplate
    @Binding var selected: UUID?
    @State private var image: UIImage?
    @State private var dragStart: UnitRect?

    var body: some View {
        GeometryReader { proxy in
            let aspect = template.paper.aspect(template.orientation)
            let width = min(proxy.size.width, proxy.size.height * aspect)
            let size = CGSize(width: width, height: width / aspect)
            ZStack(alignment: .topLeading) {
                Group {
                    if let image { Image(uiImage: image).resizable() } else { Color.white }
                }
                .onTapGesture { selected = nil }
                ForEach($template.slots) { $slot in
                    handle(id: slot.id, rect: $slot.rect, rotation: slot.rotation, label: "Foto \(slot.shotIndex + 1)", canvas: size)
                }
                ForEach($template.texts) { $layer in
                    handle(id: layer.id, rect: $layer.rect, rotation: 0, label: "Teks \(layer.text)", canvas: size)
                }
            }
            .frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: renderKey) {
            guard dragStart == nil else { return }
            let template = self.template, assets = library.assetsURL
            let tokens = TextTokens(eventName: "Nama acara", date: Date(), sessionNumber: 1)
            let result = await Task.detached(priority: .userInitiated) {
                TemplateThumbnail.render(template, filter: .original, tokens: tokens, assets: assets, longest: 1100)
            }.value
            if !Task.isCancelled { image = result }
        }
    }

    private var renderKey: Int {
        var hasher = Hasher()
        hasher.combine(template)
        hasher.combine(dragStart == nil)
        return hasher.finalize()
    }

    private func handle(id: UUID, rect: Binding<UnitRect>, rotation: Double, label: String, canvas: CGSize) -> some View {
        let isSelected = selected == id
        let r = rect.wrappedValue
        return Rectangle()
            .strokeBorder(isSelected ? Color.accentColor : Color.gray.opacity(0.55), style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isSelected ? [] : [4, 4]))
            // Baris teks yang tipis tetap mudah diketuk.
            .contentShape(Rectangle().inset(by: -max((44 - r.height * canvas.height) / 2, 0)))
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Circle().fill(Color.accentColor).frame(width: 18, height: 18)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .offset(x: 22, y: 22)
                        .highPriorityGesture(drag(rect, canvas: canvas) { start, dx, dy in
                            UnitRect(x: start.x, y: start.y, width: min(max(start.width + dx, 0.05), 1 - start.x), height: min(max(start.height + dy, 0.03), 1 - start.y))
                        })
                        .accessibilityLabel("Ubah ukuran")
                }
            }
            .frame(width: r.width * canvas.width, height: r.height * canvas.height)
            .rotationEffect(.degrees(rotation))
            .offset(x: r.x * canvas.width, y: r.y * canvas.height)
            .onTapGesture { selected = id }
            .gesture(drag(rect, canvas: canvas, selecting: id) { start, dx, dy in
                UnitRect(x: start.x + dx, y: start.y + dy, width: start.width, height: start.height).clamped(minimum: 0.02)
            })
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func drag(_ rect: Binding<UnitRect>, canvas: CGSize, selecting id: UUID? = nil, change: @escaping (UnitRect, Double, Double) -> UnitRect) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStart ?? rect.wrappedValue
                dragStart = start
                if let id { selected = id }
                rect.wrappedValue = change(start, value.translation.width / canvas.width, value.translation.height / canvas.height)
            }
            .onEnded { _ in dragStart = nil }
    }
}
