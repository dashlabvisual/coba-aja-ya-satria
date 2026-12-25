import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPResult: Sendable {
    public var status: Int
    /// Kunci huruf kecil.
    public var headers: [String: String]
    public var data: Data

    public init(status: Int, headers: [String: String] = [:], data: Data = Data()) {
        self.status = status
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { $1 })
        self.data = data
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest, body: Data?) async throws -> HTTPResult
}

public protocol AccessTokenProviding: Sendable {
    func accessToken(forceRefresh: Bool) async throws -> String
}

public enum DriveError: Error, Equatable, Sendable {
    case signedOut
    case offline(String)
    case busy(String)
    case storageFull
    case parentMissing
    case localFileMissing
    case rejected(Int, String)

    public enum Disposition: Equatable, Sendable {
        /// Coba lagi nanti dengan jeda yang makin panjang.
        case retry
        /// Hentikan seluruh antrean sampai pengguna bertindak.
        case pause
        /// Folder tujuan hilang; buat ulang lalu coba lagi.
        case rebuildFolders
        /// Tidak ada gunanya diulang.
        case fail
    }

    public var disposition: Disposition {
        switch self {
        case .offline, .busy: return .retry
        case .signedOut, .storageFull: return .pause
        case .parentMissing: return .rebuildFolders
        case .localFileMissing, .rejected: return .fail
        }
    }

    public var message: String {
        switch self {
        case .signedOut: return "Sesi Google berakhir. Masuk lagi di Pengaturan."
        case .offline: return "Tidak ada koneksi. Dilanjutkan otomatis saat online."
        case .busy: return "Google Drive sedang sibuk. Dicoba lagi otomatis."
        case .storageFull: return "Penyimpanan Google Drive penuh. Kosongkan ruang lalu lanjutkan antrean."
        case .parentMissing: return "Folder acara dihapus dari Drive. Folder dibuat ulang."
        case .localFileMissing: return "Berkas tidak ada lagi di iPhone."
        case .rejected(let status, let detail): return "Ditolak Google Drive (\(status)): \(detail)"
        }
    }
}

public struct DriveUploadRequest: Sendable {
    public var fileURL: URL
    public var name: String
    public var mime: String
    public var parentID: String
    /// ID yang dipesan lebih dulu; membuat pengulangan aman dari duplikat.
    public var fileID: String?
    /// Sesi upload yang tersisa dari percobaan sebelumnya.
    public var sessionURI: URL?

    public init(fileURL: URL, name: String, mime: String, parentID: String, fileID: String?, sessionURI: URL? = nil) {
        self.fileURL = fileURL
        self.name = name
        self.mime = mime
        self.parentID = parentID
        self.fileID = fileID
        self.sessionURI = sessionURI
    }
}

public struct DriveClient: Sendable {
    public static let folderMIME = "application/vnd.google-apps.folder"
    /// Google mewajibkan kelipatan 256 KiB.
    public static let defaultChunk = 8 * 1024 * 1024

    let transport: HTTPTransport
    let tokens: AccessTokenProviding
    let chunkSize: Int

    public init(transport: HTTPTransport, tokens: AccessTokenProviding, chunkSize: Int = DriveClient.defaultChunk) {
        precondition(chunkSize > 0 && chunkSize % (256 * 1024) == 0, "chunkSize harus kelipatan 256 KiB")
        self.transport = transport
        self.tokens = tokens
        self.chunkSize = chunkSize
    }

    // MARK: Tautan

    public static func folderLink(_ id: String) -> URL { URL(string: "https://drive.google.com/drive/folders/\(id)")! }
    public static func fileLink(_ id: String) -> URL { URL(string: "https://drive.google.com/file/d/\(id)/view")! }

    // MARK: Metadata

    public func generateIDs(count: Int) async throws -> [String] {
        struct Body: Decodable { var ids: [String] }
        let result = try await call("GET", "files/generateIds", query: ["count": String(min(max(count, 1), 1000)), "space": "drive"])
        return try decode(Body.self, result).ids
    }

    /// Folder akar milik aplikasi, bila sudah pernah dibuat (misalnya sebelum pasang ulang).
    public func findRoot(tag: String) async throws -> String? {
        struct Body: Decodable { struct File: Decodable { var id: String }; var files: [File] }
        let q = "mimeType='\(Self.folderMIME)' and trashed=false and appProperties has { key='bingkai' and value='\(tag)' }"
        let result = try await call("GET", "files", query: ["q": q, "orderBy": "createdTime", "pageSize": "1", "fields": "files(id)"])
        return try decode(Body.self, result).files.first?.id
    }

    /// Aman diulang: bila folder dengan ID yang sama sudah ada, Drive menjawab 409.
    public func createFolder(id: String, name: String, parent: String?, tag: String? = nil) async throws {
        var body: [String: Any] = ["id": id, "name": name, "mimeType": Self.folderMIME]
        if let parent { body["parents"] = [parent] }
        if let tag { body["appProperties"] = ["bingkai": tag] }
        _ = try await call("POST", "files", query: ["fields": "id"], json: body, accept: [409])
    }

    public func shareWithLink(_ id: String) async throws {
        _ = try await call("POST", "files/\(id)/permissions", query: ["fields": "id"], json: ["role": "reader", "type": "anyone"])
    }

    // MARK: Upload

    /// Upload bertahap yang bisa dilanjutkan. `onSession` dipanggil begitu sesi dibuat
    /// agar alamatnya bisa disimpan dan dipakai lagi setelah aplikasi ditutup.
    public func upload(
        _ upload: DriveUploadRequest,
        onSession: @Sendable (URL) async -> Void = { _ in },
        onProgress: @Sendable (Int64, Int64) async -> Void = { _, _ in }
    ) async throws {
        guard let handle = try? FileHandle(forReadingFrom: upload.fileURL) else { throw DriveError.localFileMissing }
        defer { try? handle.close() }
        let total = Int64(try handle.seekToEnd())
        guard total > 0 else { throw DriveError.localFileMissing }

        var session = upload.sessionURI
        var offset: Int64 = 0

        if let existing = session {
            switch try await status(of: existing, total: total) {
            case .finished: return
            case .resume(let next): offset = next
            case .expired: session = nil
            }
        }

        var restarted = false
        while true {
            let uri: URL
            if let session {
                uri = session
            } else {
                guard let created = try await openSession(upload, total: total) else { return }
                await onSession(created)
                session = created
                uri = created
                offset = 0
            }

            try handle.seek(toOffset: UInt64(offset))
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { throw DriveError.localFileMissing }
            var request = URLRequest(url: uri)
            request.httpMethod = "PUT"
            request.setValue("bytes \(offset)-\(offset + Int64(chunk.count) - 1)/\(total)", forHTTPHeaderField: "Content-Range")
            let result = try await raw(request, body: chunk)

            switch result.status {
            case 200, 201:
                await onProgress(total, total)
                return
            case 308:
                let next = Self.nextOffset(result)
                // Server yang tidak mencatat kemajuan akan berputar tanpa akhir.
                guard next > offset else { throw DriveError.busy("Upload tidak bergerak") }
                offset = next
                await onProgress(offset, total)
            case 404, 410:
                guard !restarted else { throw DriveError.busy("Sesi upload kedaluwarsa") }
                restarted = true
                session = nil
            default:
                throw Self.error(from: result)
            }
        }
    }

    enum SessionStatus { case finished, resume(Int64), expired }

    private func status(of session: URL, total: Int64) async throws -> SessionStatus {
        var request = URLRequest(url: session)
        request.httpMethod = "PUT"
        request.setValue("bytes */\(total)", forHTTPHeaderField: "Content-Range")
        let result = try await raw(request, body: Data())
        switch result.status {
        case 200, 201: return .finished
        case 308: return .resume(Self.nextOffset(result))
        case 400, 404, 410: return .expired
        default: throw Self.error(from: result)
        }
    }

    /// `nil` bila berkas dengan ID ini ternyata sudah selesai terunggah.
    private func openSession(_ upload: DriveUploadRequest, total: Int64) async throws -> URL? {
        var body: [String: Any] = ["name": upload.name, "parents": [upload.parentID]]
        if let id = upload.fileID { body["id"] = id }
        let result = try await call(
            "POST", "files", base: "https://www.googleapis.com/upload/drive/v3/",
            query: ["uploadType": "resumable", "fields": "id"], json: body,
            headers: ["X-Upload-Content-Type": upload.mime, "X-Upload-Content-Length": String(total)],
            accept: [409]
        )
        if result.status == 409 { return nil }
        guard let location = result.headers["location"], let url = URL(string: location) else {
            throw DriveError.busy("Drive tidak memberi alamat upload")
        }
        return url
    }

    static func nextOffset(_ result: HTTPResult) -> Int64 {
        guard let range = result.headers["range"], let last = range.split(separator: "-").last,
              let value = Int64(last) else { return 0 }
        return value + 1
    }

    // MARK: Dasar

    private func call(
        _ method: String, _ path: String, base: String = "https://www.googleapis.com/drive/v3/",
        query: [String: String] = [:], json: [String: Any]? = nil,
        headers: [String: String] = [:], accept: Set<Int> = []
    ) async throws -> HTTPResult {
        var parts = URLComponents(string: base + path)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        var body: Data?
        if let json {
            body = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
            request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        }

        var result = try await authorized(request, body: body, forceRefresh: false)
        if result.status == 401 { result = try await authorized(request, body: body, forceRefresh: true) }
        if (200..<300).contains(result.status) || accept.contains(result.status) { return result }
        if result.status == 404, json?["parents"] != nil { throw DriveError.parentMissing }
        throw Self.error(from: result)
    }

    private func authorized(_ request: URLRequest, body: Data?, forceRefresh: Bool) async throws -> HTTPResult {
        var request = request
        let token = try await tokens.accessToken(forceRefresh: forceRefresh)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await raw(request, body: body)
    }

    private func raw(_ request: URLRequest, body: Data?) async throws -> HTTPResult {
        do {
            return try await transport.send(request, body: body)
        } catch let error as DriveError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DriveError.offline(error.localizedDescription)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ result: HTTPResult) throws -> T {
        do { return try JSONDecoder().decode(type, from: result.data) } catch {
            throw DriveError.busy("Jawaban Drive tidak terbaca")
        }
    }

    static func error(from result: HTTPResult) -> DriveError {
        struct Body: Decodable {
            struct Detail: Decodable { var reason: String? }
            struct Inner: Decodable { var message: String?; var errors: [Detail]? }
            var error: Inner
        }
        let inner = (try? JSONDecoder().decode(Body.self, from: result.data))?.error
        let reason = inner?.errors?.first?.reason ?? ""
        let message = inner?.message ?? "tanpa keterangan"
        switch (result.status, reason) {
        case (401, _): return .signedOut
        case (403, "storageQuotaExceeded"): return .storageFull
        case (403, "rateLimitExceeded"), (403, "userRateLimitExceeded"), (403, "sharingRateLimitExceeded"),
             (403, "dailyLimitExceeded"), (408, _), (429, _): return .busy(message)
        case (500..., _): return .busy(message)
        default: return .rejected(result.status, message)
        }
    }
}
