import BingkaiCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var uploads: UploadManager
    @State private var selection: UUID?
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var sheet: Sheet?

    enum Sheet: Identifiable {
        case newEvent, settings, frames
        var id: Int { hashValue }
    }

    var body: some View {
        let _ = Trace.note("gambar akar, pilihan \(selection == nil ? "-" : "ada"), kolom \(columns)")
        // Dua kolom di iPad; di iPhone otomatis menjadi satu tumpukan layar.
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: $selection) {
                if library.events.isEmpty {
                    EmptyState(title: "Belum ada acara", message: "Buat acara untuk mengatur frame, ukuran kertas, dan folder Google Drive sekaligus.") {
                        Button("Buat acara") { sheet = .newEvent }.buttonStyle(PrimaryButtonStyle())
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(library.events) { event in
                        NavigationLink(value: event.id) { EventRow(event: event) }
                    }
                }
                // Baris biasa, bukan bilah bawah: bilah bawah hilang di iPhone besar yang direbahkan.
                Section {
                    Button("Frame") { sheet = .frames }
                    Button("Pengaturan") { sheet = .settings }
                }
                .foregroundStyle(.primary)
            }
            .navigationTitle("Acara")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { sheet = .newEvent } label: { Label("Acara baru", systemImage: "plus") }
                }
            }
        } detail: {
            if let id = selection, let event = library.event(id) {
                EventDashboard(app: app, event: event) { selection = nil }.id(id)
            } else if !library.events.isEmpty {
                EmptyState(title: "Pilih acara", message: "Tombol mulai, kesiapan alat, dan hasil foto muncul di sini.") { EmptyView() }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(item: $sheet) { item in
            switch item {
            case .newEvent:
                EventEditor(event: newEvent(), isNew: true) { selection = $0.id }
            case .settings: SettingsView()
            case .frames: TemplateLibraryView()
            }
        }
        .alert("Perlu perhatian", isPresented: .init(get: { library.problem != nil }, set: { if !$0 { library.problem = nil } })) {
            Button("Mengerti", role: .cancel) {}
        } message: { Text(library.problem ?? "") }
        #if DEBUG
        .onAppear(perform: openDemo)
        #endif
    }

    private func newEvent() -> BoothEvent {
        var event = BoothEvent(name: "", date: Date())
        event.templateIDs = library.templates.filter { $0.shotCount == 1 }.map(\.id)
        event.print.sheet = .r4
        return event
    }

    #if DEBUG
    private func openDemo() {
        guard let demo = Demo.requested, selection == nil else { return }
        switch demo.screen {
        case .events: break
        case .frames, .editor: sheet = .frames
        case .eventForm: sheet = .newEvent
        default: selection = library.events[0].id
        }
    }
    #endif
}

private struct EventRow: View {
    @EnvironmentObject private var uploads: UploadManager
    let event: BoothEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(event.name).font(.headline).foregroundStyle(Color.primary)
            Text(detail).font(.subheadline).foregroundStyle(Theme.note)
        }
        .padding(.vertical, 4)
    }

    private var detail: String {
        var parts = [IndonesianDate.long(event.date)]
        let count = event.nextSessionNumber - 1
        if count > 0 { parts.append("\(count) sesi") }
        let waiting = uploads.jobs.lazy.filter { $0.eventID == event.id && $0.state == .waiting }.count
        if waiting > 0 { parts.append("\(waiting) menunggu upload") }
        return parts.joined(separator: ", ")
    }
}
