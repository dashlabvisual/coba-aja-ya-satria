import Foundation

public enum UploadKind: String, Codable, Sendable {
    case result, gif, original

    /// Hasil berframe selalu didahulukan karena itulah yang ditunggu tamu.
    var priority: Int {
        switch self {
        case .result: return 0
        case .gif: return 1
        case .original: return 2
        }
    }

    public var label: String {
        switch self {
        case .result: return "Hasil"
        case .gif: return "GIF"
        case .original: return "Foto asli"
        }
    }
}

public struct UploadJob: Codable, Hashable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case waiting, done, failed }

    public var id: UUID
    public var eventID: UUID
    public var sessionID: UUID
    public var kind: UploadKind
    /// Relatif terhadap folder acara di iPhone.
    public var path: String
    public var remoteName: String
    public var createdAt: Date
    public var state: State
    public var attempts: Int
    public var notBefore: Date?
    public var lastError: String?
    public var driveID: String?
    public var sessionURI: URL?

    public init(id: UUID = UUID(), eventID: UUID, sessionID: UUID, kind: UploadKind, path: String, remoteName: String, createdAt: Date = Date(), driveID: String? = nil) {
        self.id = id
        self.eventID = eventID
        self.sessionID = sessionID
        self.kind = kind
        self.path = path
        self.remoteName = remoteName
        self.createdAt = createdAt
        self.state = .waiting
        self.attempts = 0
        self.driveID = driveID
    }

    public mutating func succeed() {
        state = .done
        lastError = nil
        sessionURI = nil
        notBefore = nil
    }

    public mutating func fail(_ error: DriveError, now: Date) {
        lastError = error.message
        switch error.disposition {
        case .retry:
            attempts += 1
            notBefore = now.addingTimeInterval(UploadPlanner.backoff(attempts))
        case .rebuildFolders:
            attempts += 1
            sessionURI = nil
            notBefore = now.addingTimeInterval(1)
        case .pause:
            break
        case .fail:
            state = .failed
        }
    }

    public mutating func requeue() {
        state = .waiting
        attempts = 0
        notBefore = nil
        lastError = nil
    }
}

public enum UploadPlanner {
    /// 2, 4, 8 ... detik, paling lama 5 menit.
    public static func backoff(_ attempts: Int) -> TimeInterval {
        min(pow(2, Double(min(max(attempts, 1), 10))), 300)
    }

    public static func next(_ jobs: [UploadJob], now: Date) -> UploadJob? {
        jobs.filter { $0.state == .waiting && ($0.notBefore ?? .distantPast) <= now }
            .min { ($0.kind.priority, $0.createdAt) < ($1.kind.priority, $1.createdAt) }
    }

    public static func nextWake(_ jobs: [UploadJob], now: Date) -> TimeInterval? {
        jobs.filter { $0.state == .waiting }.map { max(($0.notBefore ?? now).timeIntervalSince(now), 0) }.min()
    }
}

/// Peta folder Drive milik satu akun Google, disimpan di iPhone.
public struct DriveFolderMap: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var id: String
        public var created: Bool
        public var shared: Bool
    }

    public var account: String
    public var entries: [String: Entry]
    /// ID siap pakai untuk membuat tautan QR walau sedang offline.
    public var reservedIDs: [String]

    public init(account: String) {
        self.account = account
        entries = [:]
        reservedIDs = []
    }

    public mutating func reserve() -> String? { reservedIDs.isEmpty ? nil : reservedIDs.removeFirst() }

    public static func eventKey(_ id: UUID) -> String { "event/\(id.uuidString)" }
    public static func sessionKey(_ id: UUID) -> String { "session/\(id.uuidString)" }
    public static func bucketKey(_ event: UUID, _ kind: UploadKind) -> String {
        "event/\(event.uuidString)/\(kind == .original ? "originals" : "results")"
    }
}

/// Menjalankan satu tugas upload dari awal sampai akhir, termasuk membuat dan
/// membagikan folder. Status folder disimpan lewat `save` setiap kali berubah.
public actor DriveSync {
    public static let reserveTarget = 120
    static let reserveFloor = 40
    static let rootKey = "root"
    static let rootName = "Bingkai Photobooth"

    private let client: DriveClient
    private let save: @Sendable (DriveFolderMap) -> Void
    private var map: DriveFolderMap

    public init(client: DriveClient, map: DriveFolderMap, save: @escaping @Sendable (DriveFolderMap) -> Void) {
        self.client = client
        self.map = map
        self.save = save
    }

    // MARK: Tautan tamu

    public func refillReserveIfNeeded() async throws {
        guard map.reservedIDs.count < Self.reserveFloor else { return }
        let ids = try await client.generateIDs(count: Self.reserveTarget - map.reservedIDs.count)
        mutate { $0.reservedIDs += ids }
    }

    public struct GuestTarget: Equatable, Sendable {
        public var link: URL
        /// Untuk tata letak satu folder: ID yang wajib dipakai berkas hasil.
        public var resultFileID: String?
    }

    /// Tautan untuk QR. `nil` bila belum ada ID cadangan (belum pernah online).
    public func reserveGuestTarget(event: BoothEvent, sessionID: UUID) -> GuestTarget? {
        guard event.drive.enabled, event.drive.guestLinks else { return nil }
        switch event.drive.layout {
        case .perSession:
            let key = DriveFolderMap.sessionKey(sessionID)
            if let entry = map.entries[key] { return GuestTarget(link: DriveClient.folderLink(entry.id)) }
            guard let id = take() else { return nil }
            mutate { $0.entries[key] = .init(id: id, created: false, shared: false) }
            return GuestTarget(link: DriveClient.folderLink(id))
        case .flat:
            guard let id = take() else { return nil }
            return GuestTarget(link: DriveClient.fileLink(id), resultFileID: id)
        }
    }

    private func take() -> String? {
        var id: String?
        mutate { id = $0.reserve() }
        return id
    }

    // MARK: Folder

    public func eventFolderLink(_ event: BoothEvent) -> URL? {
        guard let entry = map.entries[DriveFolderMap.eventKey(event.id)], entry.created else { return nil }
        return DriveClient.folderLink(entry.id)
    }

    private func newID() async throws -> String {
        if let id = take() { return id }
        try await refillReserveIfNeeded()
        guard let id = take() else { throw DriveError.busy("Drive tidak memberi ID") }
        return id
    }

    private func ensure(_ key: String, name: String, parent: String?, tag: String? = nil) async throws -> String {
        if let entry = map.entries[key], entry.created { return entry.id }
        if map.entries[key] == nil {
            if let tag, let existing = try await client.findRoot(tag: tag) {
                mutate { $0.entries[key] = .init(id: existing, created: true, shared: false) }
                return existing
            }
            let id = try await newID()
            mutate { $0.entries[key] = .init(id: id, created: false, shared: false) }
        }
        let id = map.entries[key]!.id
        try await client.createFolder(id: id, name: name, parent: parent, tag: tag)
        mutate { $0.entries[key]?.created = true }
        return id
    }

    private func destination(event: BoothEvent, session: BoothSession, kind: UploadKind) async throws -> String {
        let root = try await ensure(Self.rootKey, name: Self.rootName, parent: nil, tag: "root")
        let folder = try await ensure(DriveFolderMap.eventKey(event.id), name: Naming.eventFolder(event), parent: root)
        switch event.drive.layout {
        case .perSession:
            let key = DriveFolderMap.sessionKey(session.id)
            let id = try await ensure(key, name: Naming.sessionFolder(session), parent: folder)
            if event.drive.guestLinks, map.entries[key]?.shared == false {
                try await client.shareWithLink(id)
                mutate { $0.entries[key]?.shared = true }
            }
            return id
        case .flat:
            return try await ensure(
                DriveFolderMap.bucketKey(event.id, kind),
                name: kind == .original ? "Foto asli" : "Hasil", parent: folder
            )
        }
    }

    // MARK: Tugas

    /// - Parameter update: dipanggil saat tugas mendapat ID atau alamat sesi baru, untuk disimpan.
    public func run(
        _ job: UploadJob, event: BoothEvent, session: BoothSession, fileURL: URL,
        update: @escaping @Sendable (UploadJob) async -> Void,
        progress: @escaping @Sendable (Double) async -> Void = { _ in }
    ) async throws {
        var job = job
        do {
            let parent = try await destination(event: event, session: session, kind: job.kind)
            if job.driveID == nil {
                job.driveID = try await newID()
                await update(job)
            }
            let snapshot = job
            try await client.upload(
                DriveUploadRequest(
                    fileURL: fileURL, name: job.remoteName, mime: PhotoFormat.mime(job.path),
                    parentID: parent, fileID: job.driveID, sessionURI: job.sessionURI
                ),
                onSession: { uri in
                    var changed = snapshot
                    changed.sessionURI = uri
                    await update(changed)
                },
                onProgress: { sent, total in await progress(Double(sent) / Double(max(total, 1))) }
            )
            if event.drive.layout == .flat, event.drive.guestLinks, job.kind == .result, let id = job.driveID {
                try await client.shareWithLink(id)
            }
        } catch DriveError.parentMissing {
            forgetFolders(event: event, session: session)
            throw DriveError.parentMissing
        }
        // Mengisi cadangan selagi online, tanpa menggagalkan tugas yang sudah selesai.
        try? await refillReserveIfNeeded()
    }

    /// Folder yang dihapus dari Drive harus dibuat ulang dengan ID baru, karena ID lama
    /// sudah terpakai. QR sesi yang sudah telanjur dibagikan tidak bisa diselamatkan.
    private func forgetFolders(event: BoothEvent, session: BoothSession) {
        let eventKey = DriveFolderMap.eventKey(event.id)
        mutate { map in
            map.entries[Self.rootKey] = nil
            map.entries = map.entries.filter { !$0.key.hasPrefix(eventKey) }
            if map.entries[DriveFolderMap.sessionKey(session.id)]?.created == true {
                map.entries[DriveFolderMap.sessionKey(session.id)] = nil
            }
        }
    }

    private func mutate(_ change: (inout DriveFolderMap) -> Void) {
        let before = map
        change(&map)
        if map != before { save(map) }
    }
}
