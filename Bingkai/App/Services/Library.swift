import BingkaiCore
import Combine
import Foundation
import UIKit

/// Semua data acara di iPhone. Berkas foto berada di Documents sehingga tetap bisa
/// disalin lewat aplikasi Berkas atau Finder walau Drive bermasalah.
@MainActor
final class Library: ObservableObject {
    @Published private(set) var events: [BoothEvent] = []
    @Published private(set) var templates: [FrameTemplate] = []
    @Published var problem: String?

    let assetsURL: URL
    private let mediaRoot: URL
    private let eventStore: FileStore<BoothEvent>
    private let templateStore: FileStore<FrameTemplate>
    private let sessionRoot: URL

    init(root: URL? = nil) throws {
        let manager = FileManager.default
        let support = try root ?? manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Bingkai", isDirectory: true)
        mediaRoot = try (root ?? manager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            .appendingPathComponent("Acara", isDirectory: true)
        assetsURL = support.appendingPathComponent("frame-assets", isDirectory: true)
        sessionRoot = support.appendingPathComponent("sessions", isDirectory: true)
        try manager.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        eventStore = try FileStore(directory: support.appendingPathComponent("events", isDirectory: true))
        templateStore = try FileStore(directory: support.appendingPathComponent("templates", isDirectory: true))

        let loadedEvents = eventStore.loadAll(), loadedTemplates = templateStore.loadAll()
        events = loadedEvents.values.sorted { $0.date > $1.date }
        templates = loadedTemplates.values
        if templates.isEmpty {
            templates = TemplateFactory.starterLibrary()
            templates.forEach { try? templateStore.save($0) }
        }
        sortTemplates()
        let broken = loadedEvents.unreadable.count + loadedTemplates.unreadable.count
        if broken > 0 { problem = "\(broken) data tidak terbaca dan dilewati. Foto di folder acara tetap aman." }
    }

    // MARK: Acara

    func event(_ id: UUID) -> BoothEvent? { events.first { $0.id == id } }

    func save(_ event: BoothEvent) {
        report { try eventStore.save(event) }
        if let index = events.firstIndex(where: { $0.id == event.id }) {
            events[index] = event
        } else {
            events.append(event)
        }
        events.sort { $0.date > $1.date }
    }

    func update(_ id: UUID, _ change: (inout BoothEvent) -> Void) {
        guard var event = event(id) else { return }
        change(&event)
        save(event)
    }

    func delete(_ event: BoothEvent) {
        report {
            for folder in [folder(event), sessionRoot.appendingPathComponent(event.id.uuidString)]
            where FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
            try eventStore.delete(event.id)
        }
        events.removeAll { $0.id == event.id }
    }

    func templates(for event: BoothEvent) -> [FrameTemplate] {
        event.templateIDs.compactMap { id in templates.first { $0.id == id } }
    }

    // MARK: Berkas

    func folder(_ event: BoothEvent) -> URL { mediaRoot.appendingPathComponent(event.folder, isDirectory: true) }

    func url(_ event: BoothEvent, original: String) -> URL { folder(event).appendingPathComponent("asli/\(original)") }
    func url(_ event: BoothEvent, result: String) -> URL { folder(event).appendingPathComponent("hasil/\(result)") }

    func prepareFolders(_ event: BoothEvent) throws {
        for name in ["asli", "hasil"] {
            try FileManager.default.createDirectory(at: folder(event).appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    /// Memindahkan foto yang baru diterima ke folder acara tanpa menimpa nama yang sama.
    func adopt(_ photo: IncomingPhoto, into event: BoothEvent) throws -> Shot {
        try prepareFolders(event)
        let name = Naming.sanitize(photo.originalName, fallback: "foto.jpg")
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = name, counter = 2
        while FileManager.default.fileExists(atPath: url(event, original: candidate).path) {
            candidate = "\(stem)-\(counter)" + (ext.isEmpty ? "" : ".\(ext)")
            counter += 1
        }
        try FileManager.default.moveItem(at: photo.fileURL, to: url(event, original: candidate))
        return Shot(file: candidate, originalName: photo.originalName)
    }

    // MARK: Sesi

    private func sessionStore(_ eventID: UUID) throws -> FileStore<BoothSession> {
        try FileStore(directory: sessionRoot.appendingPathComponent(eventID.uuidString, isDirectory: true))
    }

    func sessions(for eventID: UUID) -> [BoothSession] {
        ((try? sessionStore(eventID))?.loadAll().values ?? []).sorted { $0.number > $1.number }
    }

    func session(_ id: UUID, in eventID: UUID) -> BoothSession? { (try? sessionStore(eventID))?.load(id) }

    func save(_ session: BoothSession) {
        report { try sessionStore(session.eventID).save(session) }
    }

    func delete(_ session: BoothSession, in event: BoothEvent) {
        report {
            // Cetak ulang dengan frame lain memakai foto asli yang sama, jadi berkasnya
            // hanya dihapus bila tidak ada sesi lain yang membutuhkannya.
            let stillUsed = Set(sessions(for: event.id).filter { $0.id != session.id }.flatMap { $0.shots.map(\.file) })
            let files = session.shots.map(\.file).filter { !stillUsed.contains($0) }.map { url(event, original: $0) }
                + [session.resultFile, session.gifFile].compactMap { $0 }.map { url(event, result: $0) }
            for file in files where FileManager.default.fileExists(atPath: file.path) {
                try FileManager.default.removeItem(at: file)
            }
            try sessionStore(event.id).delete(session.id)
        }
    }

    // MARK: Frame

    func save(_ template: FrameTemplate) {
        report { try templateStore.save(template) }
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            templates[index] = template
        } else {
            templates.append(template)
        }
        sortTemplates()
    }

    func delete(_ template: FrameTemplate) {
        report { try templateStore.delete(template.id) }
        templates.removeAll { $0.id == template.id }
        for event in events where event.templateIDs.contains(template.id) {
            update(event.id) { $0.templateIDs.removeAll { $0 == template.id } }
        }
        let used = Set(templates.flatMap { [$0.overlayFile, $0.backgroundFile].compactMap { $0 } })
        for file in [template.overlayFile, template.backgroundFile].compactMap({ $0 }) where !used.contains(file) {
            try? FileManager.default.removeItem(at: assetsURL.appendingPathComponent(file))
        }
    }

    /// Menyimpan PNG/JPG frame ke folder aset dengan nama unik.
    func importAsset(_ data: Data, ext: String) throws -> String {
        let name = "\(UUID().uuidString).\(ext)"
        try data.write(to: assetsURL.appendingPathComponent(name), options: .atomic)
        return name
    }

    private func sortTemplates() {
        templates.sort { ($0.isPlain ? 0 : 1, $0.shotCount, $0.name) < ($1.isPlain ? 0 : 1, $1.shotCount, $1.name) }
    }

    private func report(_ work: () throws -> Void) {
        do { try work() } catch { problem = "Gagal menyimpan: \(error.localizedDescription)" }
    }
}
