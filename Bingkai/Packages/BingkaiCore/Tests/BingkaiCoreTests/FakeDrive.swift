import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BingkaiCore

/// Tiruan Google Drive di memori yang menegakkan aturan server sebenarnya:
/// ID unik, induk harus ada, potongan 256 KiB, dan sesi upload berurutan.
final class FakeDrive: HTTPTransport, @unchecked Sendable {
    struct Item { var name: String; var parent: String?; var isFolder: Bool; var data: Data; var tag: String? }
    struct Session { var id: String; var name: String; var parent: String; var total: Int; var data: Data }

    private let lock = NSLock()
    private(set) var items: [String: Item] = [:]
    private(set) var shared: Set<String> = []
    private(set) var log: [String] = []
    private var sessions: [String: Session] = [:]
    private var counter = 0
    /// Diperiksa sebelum tiap permintaan; mengembalikan jawaban atau kesalahan pengganti.
    var intercept: ((URLRequest, Int) throws -> HTTPResult?)?
    private var requests = 0

    func remove(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        items[id] = nil
        for (key, item) in items where item.parent == id { items[key] = nil }
    }
    func expireSessions() { lock.lock(); sessions = [:]; lock.unlock() }

    func path(_ id: String) -> String {
        guard let item = items[id] else { return "?" }
        return (item.parent.map { path($0) + "/" } ?? "") + item.name
    }
    var filePaths: [String] { items.filter { !$0.value.isFolder }.keys.map(path).sorted() }

    func send(_ request: URLRequest, body: Data?) async throws -> HTTPResult {
        try handle(request, body: body)
    }

    private func handle(_ request: URLRequest, body: Data?) throws -> HTTPResult {
        lock.lock(); defer { lock.unlock() }
        requests += 1
        let url = request.url!
        log.append("\(request.httpMethod!) \(url.path)")
        if let replacement = try intercept?(request, requests) { return replacement }

        if url.host == "upload.fake" { return put(request, url.lastPathComponent, body ?? Data()) }
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer good" else { return error(401, "authError") }

        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        switch (request.httpMethod!, url.path) {
        case ("GET", "/drive/v3/files/generateIds"):
            let count = Int(query.first { $0.name == "count" }!.value!)!
            let ids = (0..<count).map { _ -> String in counter += 1; return "id\(counter)" }
            return reply(200, ["ids": ids])
        case ("GET", "/drive/v3/files"):
            return reply(200, ["files": items.filter { $0.value.tag == "root" }.map { ["id": $0.key] }])
        case ("POST", "/drive/v3/files"):
            let id = json["id"] as! String
            if items[id] != nil { return error(409, "fileIdInUse") }
            let parent = (json["parents"] as? [String])?.first
            if let parent, items[parent] == nil { return error(404, "notFound") }
            items[id] = Item(name: json["name"] as! String, parent: parent, isFolder: true, data: Data(),
                             tag: (json["appProperties"] as? [String: String])?["bingkai"])
            return reply(200, ["id": id])
        case ("POST", "/upload/drive/v3/files"):
            let id = json["id"] as! String, parent = (json["parents"] as! [String])[0]
            if items[id] != nil { return error(409, "fileIdInUse") }
            if items[parent] == nil { return error(404, "notFound") }
            counter += 1
            let key = "s\(counter)"
            sessions[key] = Session(id: id, name: json["name"] as! String, parent: parent,
                                    total: Int(request.value(forHTTPHeaderField: "X-Upload-Content-Length")!)!, data: Data())
            return HTTPResult(status: 200, headers: ["Location": "https://upload.fake/\(key)"])
        case ("POST", let path) where path.hasSuffix("/permissions"):
            let id = url.pathComponents[4]
            guard items[id] != nil else { return error(404, "notFound") }
            shared.insert(id)
            return reply(200, ["id": "anyoneWithLink"])
        default:
            return error(400, "badRequest")
        }
    }

    private func put(_ request: URLRequest, _ key: String, _ body: Data) -> HTTPResult {
        guard var session = sessions[key] else { return error(404, "notFound") }
        let range = request.value(forHTTPHeaderField: "Content-Range")!.dropFirst(6)
        if !range.hasPrefix("*") {
            let start = Int(range.split(separator: "-")[0])!
            guard start == session.data.count else { return error(400, "invalidOffset") }
            session.data += body
            let finished = session.data.count == session.total
            guard finished || body.count % (256 * 1024) == 0 else { return error(400, "invalidChunk") }
            sessions[key] = session
            if finished {
                items[session.id] = Item(name: session.name, parent: session.parent, isFolder: false, data: session.data, tag: nil)
                return reply(200, ["id": session.id])
            }
        } else if session.data.count == session.total {
            return reply(200, ["id": session.id])
        }
        return HTTPResult(status: 308, headers: session.data.isEmpty ? [:] : ["Range": "bytes=0-\(session.data.count - 1)"])
    }

    private func reply(_ status: Int, _ json: [String: Any]) -> HTTPResult {
        HTTPResult(status: status, data: try! JSONSerialization.data(withJSONObject: json))
    }
    func error(_ status: Int, _ reason: String) -> HTTPResult {
        reply(status, ["error": ["message": reason, "errors": [["reason": reason]]]])
    }
}

final class FakeTokens: AccessTokenProviding, @unchecked Sendable {
    var current = "good"
    private(set) var refreshes = 0
    func accessToken(forceRefresh: Bool) async throws -> String {
        if forceRefresh { refreshes += 1; current = "good" }
        return current
    }
}

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
