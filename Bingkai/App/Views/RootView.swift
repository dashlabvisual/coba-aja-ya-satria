import BingkaiCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var uploads: UploadManager
    @State private var path: [UUID] = []
    @State private var sheet: Sheet?

    enum Sheet: Identifiable {
        case newEvent, settings, frames
        var id: Int { hashValue }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if library.events.isEmpty {
                    EmptyState(title: "Belum ada acara", message: "Buat acara untuk mengatur frame, ukuran kertas, dan folder Google Drive sekaligus.") {
                        Button("Buat acara") { sheet = .newEvent }.buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(library.events) { event in
                        NavigationLink(value: event.id) { EventRow(event: event) }
                    }
                }
            }
            .navigationTitle("Acara")
            .navigationDestination(for: UUID.self) { id in
                if let event = library.event(id) {
                    EventDashboard(app: app, event: event)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Pengaturan") { sheet = .settings }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button("Frame") { sheet = .frames }
                    Button { sheet = .newEvent } label: { Label("Acara baru", systemImage: "plus") }
                }
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .newEvent:
                EventEditor(event: newEvent(), isNew: true) { path = [$0.id] }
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
        guard let demo = Demo.requested, path.isEmpty else { return }
        switch demo.screen {
        case .events: break
        case .frames, .editor: sheet = .frames
        case .eventForm: sheet = .newEvent
        default: path = [library.events[0].id]
        }
    }
    #endif
}

private struct EventRow: View {
    @EnvironmentObject private var uploads: UploadManager
    let event: BoothEvent

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(event.name).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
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
