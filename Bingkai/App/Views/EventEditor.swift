import BingkaiCore
import SwiftUI

struct EventEditor: View {
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State var event: BoothEvent
    let isNew: Bool
    var onSave: (BoothEvent) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledField(title: "Nama acara") { TextField("Nama pasangan atau acara", text: $event.name) }
                    DatePicker("Tanggal", selection: $event.date, displayedComponents: .date)
                    Picker("Mode utama", selection: $event.mode) {
                        ForEach(FlowMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } footer: { Text("Nama dan tanggal tercetak di frame bawaan dan menjadi nama folder Google Drive.").foregroundStyle(Theme.note) }

                Section {
                    NavigationLink {
                        TemplatePicker(selection: $event.templateIDs)
                    } label: {
                        LabeledContent("Frame", value: event.templateIDs.isEmpty ? "Tanpa frame" : "\(event.templateIDs.count) dipilih")
                    }
                } footer: { Text("Di mode Live, frame dipilih otomatis sesuai foto lanskap atau potret. Di mode Booth, tamu memilih sendiri.").foregroundStyle(Theme.note) }

                printSection
                driveSection
                captureSection
            }
            .navigationTitle(isNew ? "Acara baru" : "Ubah acara")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Batal") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan", action: save).disabled(trimmedName.isEmpty)
                }
            }
        }
    }

    private var trimmedName: String { event.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        // Nomor sesi dan sisa kertas bisa berubah selama formulir terbuka.
        var final = isNew
            ? BoothEvent(id: event.id, name: trimmedName, date: event.date, mode: event.mode, templateIDs: event.templateIDs)
            : event
        final.name = trimmedName
        final.capture = event.capture
        final.print = event.print
        final.drive = event.drive
        if let current = library.event(event.id) { final.nextSessionNumber = current.nextSessionNumber }
        library.save(final)
        dismiss()
        onSave(final)
    }

    private var printSection: some View {
        Section(title: "Cetak") {
            Toggle("Izinkan cetak", isOn: $event.print.enabled)
            if event.print.enabled {
                NavigationLink {
                    PaperPicker(paper: $event.print.sheet)
                } label: {
                    LabeledContent("Kertas di printer", value: event.print.sheet?.name ?? "Mengikuti frame")
                }
                Picker("Skala", selection: $event.print.scaling) {
                    ForEach(PrintScaling.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Cetak otomatis tiap hasil", isOn: $event.print.autoPrint)
                Stepper("Lembar per hasil: \(event.print.defaultCopies)", value: $event.print.defaultCopies, in: 1...10)
                Stepper("Batas per sesi: \(event.print.maxCopiesPerSession)", value: $event.print.maxCopiesPerSession, in: 1...30)
                Toggle("Hitung sisa kertas", isOn: .init(
                    get: { event.print.sheetsRemaining != nil },
                    set: { event.print.sheetsRemaining = $0 ? 100 : nil }
                ))
                if event.print.sheetsRemaining != nil {
                    LabeledContent("Sisa kertas") {
                        TextField("Jumlah", value: $event.print.sheetsRemaining, format: .number)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                }
                VStack(alignment: .leading) {
                    Text("Koreksi tepi: \(event.print.overscanMM, specifier: "%.1f") mm")
                    Slider(value: $event.print.overscanMM, in: -5...5, step: 0.5)
                        .accessibilityLabel("Koreksi tepi dalam milimeter")
                    Text("Naikkan bila hasil cetak punya garis putih di tepi, turunkan bila teks frame terpotong.")
                        .font(.footnote).foregroundStyle(Theme.note)
                }
            }
        }
    }

    private var driveSection: some View {
        Section {
            Toggle("Upload otomatis", isOn: $event.drive.enabled)
            if event.drive.enabled {
                Picker("Susunan folder", selection: $event.drive.layout) {
                    ForEach(DriveLayout.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Sertakan foto asli", isOn: $event.drive.uploadOriginals)
                Toggle("QR untuk tamu", isOn: $event.drive.guestLinks)
            }
        } header: { SectionTitle("Google Drive") } footer: {
            if event.drive.enabled, event.drive.guestLinks {
                Text(event.drive.layout == .perSession
                     ? "Siapa pun yang punya tautan QR bisa melihat folder sesi itu. Folder sesi lain tetap tertutup."
                     : "Siapa pun yang punya tautan QR bisa melihat berkas hasil itu. Berkas lain tetap tertutup.")
                    .foregroundStyle(Theme.note)
            }
        }
    }

    private var captureSection: some View {
        Section(title: "Booth tamu") {
            Stepper("Hitung mundur: \(event.capture.countdownSeconds) detik", value: $event.capture.countdownSeconds, in: 1...15)
            Stepper(event.capture.reviewSeconds == 0 ? "Tinjau foto: dilewati" : "Tinjau foto: \(event.capture.reviewSeconds) detik",
                    value: $event.capture.reviewSeconds, in: 0...20)
            Toggle("Tamu boleh mengulang", isOn: $event.capture.allowRetake)
            Toggle("Tamu boleh memilih filter", isOn: $event.capture.offerFilters)
            Picker("Filter awal", selection: $event.capture.defaultFilter) {
                ForEach(PhotoFilter.allCases) { Text($0.label).tag($0) }
            }
            Toggle("Buat GIF bila lebih dari satu foto", isOn: $event.capture.makeGIF)
            Stepper("Tutup layar hasil: \(event.capture.resultTimeoutSeconds) detik", value: $event.capture.resultTimeoutSeconds, in: 10...180, step: 5)
        }
    }
}

struct PaperPicker: View {
    @Binding var paper: PaperSize?
    var allowsAutomatic = true
    @Environment(\.dismiss) private var dismiss
    @State private var width = 100.0
    @State private var height = 150.0

    var body: some View {
        Form {
            Section {
                if allowsAutomatic { row("Mengikuti ukuran frame", detail: "Strip 2x6 dicetak dua di kertas 4R", isOn: paper == nil) { paper = nil } }
                ForEach(PaperSize.catalog) { size in
                    row(size.name, detail: size.dimensionLabel, isOn: paper == size) { paper = size }
                }
                if let paper, paper.id.hasPrefix("custom") {
                    row(paper.name, detail: paper.dimensionLabel, isOn: true) {}
                }
            }
            Section(title: "Ukuran kustom") {
                LabeledContent("Lebar (mm)") { number($width) }
                LabeledContent("Tinggi (mm)") { number($height) }
                Button("Pakai ukuran ini") { choose { paper = .custom(widthMM: width, heightMM: height) } }
                    .disabled(!(30...500).contains(width) || !(30...500).contains(height))
            }
        }
        .navigationTitle("Ukuran kertas")
    }

    private func number(_ value: Binding<Double>) -> some View {
        TextField("mm", value: value, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
    }

    private func choose(_ change: () -> Void) {
        change()
        dismiss()
    }

    private func row(_ title: String, detail: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button { choose(action) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.footnote).foregroundStyle(Theme.note)
                }
                Spacer()
                if isOn { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
