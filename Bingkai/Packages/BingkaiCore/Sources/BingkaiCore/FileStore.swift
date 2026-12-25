import Foundation

/// Penyimpanan satu berkas JSON per entitas. Tulisan atomik dan terpisah, jadi
/// aplikasi yang mati mendadak paling banyak kehilangan satu perubahan terakhir.
public struct FileStore<Value: Codable & Identifiable>: Sendable where Value.ID == UUID {
    public let directory: URL

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func url(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    public func save(_ value: Value) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(value).write(to: url(value.id), options: .atomic)
    }

    public func delete(_ id: UUID) throws {
        let target = url(id)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
    }

    public func load(_ id: UUID) -> Value? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return (try? Data(contentsOf: url(id))).flatMap { try? decoder.decode(Value.self, from: $0) }
    }

    /// Berkas rusak dilewati dan dilaporkan, bukan membuat seluruh daftar gagal dimuat.
    public func loadAll() -> (values: [Value], unreadable: [String]) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var values: [Value] = [], unreadable: [String] = []
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file), let value = try? decoder.decode(Value.self, from: data) {
                values.append(value)
            } else {
                unreadable.append(file.lastPathComponent)
            }
        }
        return (values, unreadable)
    }
}
