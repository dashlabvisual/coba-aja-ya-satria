import BingkaiCore
import Combine
import Foundation
import Network
import UIKit

/// Antrean upload ke Google Drive. Bertahan saat aplikasi ditutup atau sinyal hilang,
/// dan berjalan sendiri begitu koneksi kembali.
@MainActor
final class UploadManager: ObservableObject {
    enum Status: Equatable {
        case idle
        case uploading(name: String, progress: Double)
        case offline
        case signedOut
        case paused(String)
        case retrying(String)
    }

    @Published private(set) var jobs: [UploadJob] = []
    @Published private(set) var status: Status = .idle
    @Published private(set) var lateLinks: [UUID: URL] = [:]

    private let store: FileStore<UploadJob>
    private let mapStore: URL
    private let account: GoogleAccount
    private let settings: AppSettings
    private weak var library: Library?
    private var sync: DriveSync?
    private var syncAccount: String?
    private var pump: Task<Void, Never>?
    private var wake: Task<Void, Never>?
    private var pausedReason: String?
    private var isOnline = true
    private var isCellular = false
    private let monitor = NWPathMonitor()

    init(directory: URL, account: GoogleAccount, settings: AppSettings, library: Library) throws {
        store = try FileStore(directory: directory.appendingPathComponent("uploads", isDirectory: true))
        mapStore = directory.appendingPathComponent("drive-folders.json")
        self.account = account
        self.settings = settings
        self.library = library
        jobs = store.loadAll().values.sorted { $0.createdAt < $1.createdAt }
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied, cellular = path.usesInterfaceType(.cellular)
            Task { @MainActor in self?.networkChanged(online: online, cellular: cellular) }
        }
        monitor.start(queue: DispatchQueue(label: "bingkai.network"))
    }

    deinit { monitor.cancel() }

    var waitingCount: Int { jobs.lazy.filter { $0.state == .waiting }.count }
    var failedJobs: [UploadJob] { jobs.filter { $0.state == .failed } }

    enum SessionStatus { case none, waiting, done, failed }

    func status(of session: BoothSession) -> SessionStatus {
        let own = jobs.filter { $0.sessionID == session.id }
        if own.isEmpty { return .none }
        if own.contains(where: { $0.state == .failed }) { return .failed }
        return own.allSatisfy { $0.state == .done } ? .done : .waiting
    }

    /// QR baru bisa dibuka tamu setelah hasil berframe terunggah.
    func isGuestReady(_ session: BoothSession) -> Bool {
        jobs.contains { $0.sessionID == session.id && $0.kind == .result && $0.state == .done }
    }

    // MARK: Antrean

    /// Mendaftarkan berkas satu sesi dan mengembalikan tautan QR tamu.
    func enqueue(_ session: BoothSession, event: BoothEvent) async -> URL? {
        guard event.drive.enabled else { return nil }
        let target = await makeSync()?.reserveGuestTarget(event: event, sessionID: session.id)
        var new: [UploadJob] = []
        if let result = session.resultFile {
            new.append(UploadJob(eventID: event.id, sessionID: session.id, kind: .result, path: "hasil/\(result)",
                                 remoteName: Naming.result(session), driveID: target?.resultFileID))
        }
        if let gif = session.gifFile {
            new.append(UploadJob(eventID: event.id, sessionID: session.id, kind: .gif, path: "hasil/\(gif)", remoteName: Naming.result(session, ext: "gif")))
        }
        if event.drive.uploadOriginals {
            new += session.shots.enumerated().map { index, shot in
                UploadJob(eventID: event.id, sessionID: session.id, kind: .original, path: "asli/\(shot.file)",
                          remoteName: Naming.original(session, index: index, shot: shot))
            }
        }
        new.forEach(persist)
        start()
        return target?.link
    }

    func retryAll() {
        pausedReason = nil
        for var job in jobs where job.state != .done {
            job.requeue()
            persist(job)
        }
        start()
    }

    func removeJobs(where predicate: (UploadJob) -> Bool) {
        for job in jobs where predicate(job) { try? store.delete(job.id) }
        jobs.removeAll(where: predicate)
    }

    func accountChanged() {
        sync = nil
        syncAccount = nil
        pausedReason = nil
        start()
    }

    func eventLink(_ event: BoothEvent) async -> URL? { await makeSync()?.eventFolderLink(event) }

    func start() {
        wake?.cancel()
        guard pump == nil else { return }
        pump = Task { [weak self] in
            await self?.run()
            self?.pump = nil
            self?.scheduleWake()
        }
    }

    private func run() async {
        while !Task.isCancelled {
            if let pausedReason { status = .paused(pausedReason); return }
            guard isOnline, !(isCellular && !settings.allowCellular) else {
                status = waitingCount > 0 ? .offline : .idle
                return
            }
            guard let sync = await makeSync() else {
                status = waitingCount > 0 ? .signedOut : .idle
                return
            }
            guard let job = UploadPlanner.next(jobs, now: Date()) else {
                let blocked = jobs.first { $0.state == .waiting }
                status = blocked.map { .retrying($0.lastError ?? "Menunggu giliran") } ?? .idle
                if blocked == nil { try? await sync.refillReserveIfNeeded() }
                return
            }
            await perform(job, sync: sync)
        }
    }

    private func perform(_ job: UploadJob, sync: DriveSync) async {
        guard let library, let event = library.event(job.eventID),
              let session = library.session(job.sessionID, in: job.eventID) else {
            removeJobs { $0.id == job.id }
            return
        }
        status = .uploading(name: job.remoteName, progress: 0)
        let file = library.folder(event).appendingPathComponent(job.path)
        let background = UIApplication.shared.beginBackgroundTask(withName: "upload")
        defer { UIApplication.shared.endBackgroundTask(background) }
        do {
            try await sync.run(
                job, event: event, session: session, fileURL: file,
                update: { [weak self] changed in await self?.persist(changed) },
                progress: { [weak self] value in await self?.setProgress(job, value) }
            )
            modify(job.id) { $0.succeed() }
            if job.kind == .result, session.guestLink == nil { await linkLate(session, event: event, jobID: job.id, sync: sync) }
        } catch let error as DriveError {
            modify(job.id) { $0.fail(error, now: Date()) }
            if error == .signedOut {
                await account.refreshState()
                self.sync = nil
            } else if error.disposition == .pause {
                pausedReason = error.message
            }
        } catch {
            modify(job.id) { $0.fail(.busy(error.localizedDescription), now: Date()) }
        }
    }

    /// Sesi yang dibuat sebelum pernah online belum punya QR; tautannya menyusul di sini.
    private func linkLate(_ session: BoothSession, event: BoothEvent, jobID: UUID, sync: DriveSync) async {
        guard event.drive.guestLinks else { return }
        let link: URL?
        switch event.drive.layout {
        case .perSession: link = await sync.reserveGuestTarget(event: event, sessionID: session.id)?.link
        case .flat: link = jobs.first { $0.id == jobID }?.driveID.map(DriveClient.fileLink)
        }
        guard let link, var stored = library?.session(session.id, in: event.id) else { return }
        stored.guestLink = link
        library?.save(stored)
        lateLinks[session.id] = link
    }

    private func setProgress(_ job: UploadJob, _ value: Double) {
        status = .uploading(name: job.remoteName, progress: value)
    }

    private func modify(_ id: UUID, _ change: (inout UploadJob) -> Void) {
        guard var job = jobs.first(where: { $0.id == id }) else { return }
        change(&job)
        persist(job)
    }

    private func persist(_ job: UploadJob) {
        if let index = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[index] = job
        } else {
            jobs.append(job)
        }
        try? store.save(job)
    }

    private func scheduleWake() {
        guard pausedReason == nil, isOnline, account.isSignedIn, !(isCellular && !settings.allowCellular),
              let delay = UploadPlanner.nextWake(jobs, now: Date()) else { return }
        wake = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0.5) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    private func networkChanged(online: Bool, cellular: Bool) {
        let returned = online && !isOnline
        isOnline = online
        isCellular = cellular
        if returned {
            // Jeda mundur yang terkumpul selama offline tidak berlaku lagi.
            for var job in jobs where job.state == .waiting && job.notBefore != nil {
                job.notBefore = nil
                persist(job)
            }
        }
        start()
    }

    // MARK: Koneksi Drive

    private func makeSync() async -> DriveSync? {
        guard let tokens = await account.vault.current else { return nil }
        let name = tokens.email ?? "akun"
        let key = "\(name)|\(settings.allowCellular)"
        if let sync, syncAccount == key { return sync }
        let url = mapStore
        let saved = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(DriveFolderMap.self, from: $0) }
        let map: DriveFolderMap
        if let saved, saved.account == name {
            map = saved
        } else {
            // ID Drive terikat ke akun; berpindah akun berarti mulai dari peta kosong.
            map = DriveFolderMap(account: name)
            for var job in jobs where job.state == .waiting && (job.driveID != nil || job.sessionURI != nil) {
                job.driveID = nil
                job.sessionURI = nil
                persist(job)
            }
        }
        let client = DriveClient(transport: URLSessionTransport(allowsCellular: settings.allowCellular), tokens: account.vault)
        let created = DriveSync(client: client, map: map) { map in
            if let data = try? JSONEncoder().encode(map) { try? data.write(to: url, options: .atomic) }
        }
        sync = created
        syncAccount = key
        return created
    }
}
