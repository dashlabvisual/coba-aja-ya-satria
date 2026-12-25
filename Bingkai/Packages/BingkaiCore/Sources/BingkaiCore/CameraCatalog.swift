import Foundation

public struct CameraItem: Hashable, Sendable {
    public var name: String
    public var size: Int64
    public var folder: String
    /// Waktu dari kamera, hanya sebagai pembeda; jam kamera sering salah.
    public var createdAt: Date?

    public init(name: String, size: Int64, folder: String = "", createdAt: Date? = nil) {
        self.name = name
        self.size = size
        self.folder = folder
        self.createdAt = createdAt
    }
}

/// Membedakan foto baru dari isi lama kartu memori.
///
/// Saat pertama tersambung, semua isi kartu menjadi titik awal dan tidak diimpor.
/// Jika kabel terlepas lalu tersambung lagi, foto yang diambil selama terputus
/// dikenali sebagai baru karena tidak ada di titik awal sebelumnya.
public struct CatalogTracker: Sendable {
    private var known: [String: Set<String>] = [:]
    private var pending: [CameraItem] = []
    private var current: String?
    private var isReady = false

    public init() {}

    /// - Parameter deviceID: penanda yang tetap sama saat kabel dipasang ulang, misalnya nama model.
    public mutating func connect(deviceID: String) {
        current = deviceID
        isReady = false
        pending = []
    }

    public mutating func disconnect() {
        current = nil
        isReady = false
        pending = []
    }

    /// Dipanggil saat kamera melaporkan item. Mengembalikan foto yang perlu diimpor.
    public mutating func added(_ items: [CameraItem]) -> [CameraItem] {
        guard let current else { return [] }
        guard isReady else {
            pending += items
            return []
        }
        return absorb(items, device: current)
    }

    /// Dipanggil setelah kamera selesai membaca daftar isi kartu.
    public mutating func catalogReady() -> [CameraItem] {
        guard let current, !isReady else { return [] }
        isReady = true
        defer { pending = [] }
        let catalog = Set(pending.map(Self.key)), before = known[current]
        // iOS tidak memberi nomor seri, jadi ID-nya hanya nama model. Kartu yang sama sekali
        // tidak berisi foto yang dikenal berarti kartu atau kamera lain: isinya tidak diimpor.
        let isOtherCard = before.map { !$0.isEmpty && !catalog.isEmpty && $0.isDisjoint(with: catalog) } ?? true
        if isOtherCard {
            known[current] = catalog
            return []
        }
        return absorb(pending, device: current)
    }

    private mutating func absorb(_ items: [CameraItem], device: String) -> [CameraItem] {
        items.filter { known[device, default: []].insert(Self.key($0)).inserted && PhotoFormat.isPhoto($0.name) }
    }

    private static func key(_ item: CameraItem) -> String {
        "\(item.folder)/\(item.name)#\(item.createdAt.map { String(Int($0.timeIntervalSince1970)) } ?? "")"
    }
}

/// Menggabungkan pasangan RAW+JPEG menjadi satu jepretan. JPEG/HEIF diutamakan
/// karena transfernya jauh lebih cepat; RAW hanya dipakai bila berdiri sendiri.
public struct RawPairFilter: Sendable {
    private var delivered: Set<String> = []
    private var heldRaw: [String: (item: CameraItem, since: Date)] = [:]
    public var holdSeconds: TimeInterval

    public init(holdSeconds: TimeInterval = 1.5) { self.holdSeconds = holdSeconds }

    public var isHolding: Bool { !heldRaw.isEmpty }

    /// Item yang siap diunduh sekarang.
    public mutating func push(_ items: [CameraItem], now: Date) -> [CameraItem] {
        var ready: [CameraItem] = []
        for item in items where PhotoFormat.isPhoto(item.name) {
            let stem = Self.stem(item)
            if PhotoFormat.isRaw(item.name) {
                if !delivered.contains(stem) { heldRaw[stem] = (item, now) }
            } else {
                heldRaw[stem] = nil
                delivered.insert(stem)
                ready.append(item)
            }
        }
        return ready
    }

    /// RAW yang pasangannya tidak kunjung datang.
    public mutating func flush(now: Date) -> [CameraItem] {
        let due = heldRaw.filter { now.timeIntervalSince($0.value.since) >= holdSeconds }
        for key in due.keys {
            heldRaw[key] = nil
            delivered.insert(key)
        }
        return due.values.map(\.item).sorted { $0.name < $1.name }
    }

    private static func stem(_ item: CameraItem) -> String {
        "\(item.folder)/\((item.name as NSString).deletingPathExtension)"
    }
}
