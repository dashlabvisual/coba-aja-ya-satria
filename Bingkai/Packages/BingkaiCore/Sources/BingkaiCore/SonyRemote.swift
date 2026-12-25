import Foundation

/// Jawaban satu transaksi PTP. `data` sudah tanpa header kontainer.
public struct PTPReply: Sendable {
    public var response: PTPResponse?
    public var data: Data
    /// Pesan dari sistem bila transaksi gagal sebelum kamera menjawab.
    public var problem: String?

    public init(response: PTPResponse?, data: Data = Data(), problem: String? = nil) {
        self.response = response
        self.data = data
        self.problem = problem
    }

    /// Bila sistem tidak meneruskan kode jawaban, tidak adanya kesalahan dianggap berhasil.
    public var isOK: Bool { response?.isOK ?? (problem == nil) }

    var reason: String { response.map { PTPCode.describe($0.code) } ?? problem ?? "Kamera tidak menjawab" }

    /// Membuang header kontainer data 12 byte bila ada.
    public static func payload(_ raw: Data, of code: UInt16) -> Data {
        var r = ByteReader(raw)
        guard let length = r.u32(), Int(length) == raw.count, r.u16() == 2, r.u16() == code else { return raw }
        return Data(raw.dropFirst(12))
    }
}

/// Properti kamera Sony dari `SDIO_GetAllExtDevicePropInfo`. Hanya nilai angka yang disimpan.
public struct SonyProperties: Sendable, Equatable {
    public struct Value: Sendable, Equatable {
        public var current: UInt64
        public var writable: Bool
    }

    public static let driveMode: UInt16 = 0x5013
    public static let imageSize: UInt16 = 0xD203
    public static let focus: UInt16 = 0xD213
    public static let objectsInMemory: UInt16 = 0xD215
    public static let battery: UInt16 = 0xD218
    public static let destination: UInt16 = 0xD222
    public static let priority: UInt16 = 0xD25A
    public static let transferSize: UInt16 = 0xD268
    public static let transferFormat: UInt16 = 0xD269

    public private(set) var values: [UInt16: Value] = [:]

    public subscript(_ code: UInt16) -> UInt64? { values[code]?.current }

    /// `nil` bila data terpotong sebelum properti pertama terbaca.
    public init?(_ data: Data) {
        var r = ByteReader(data)
        guard let count = r.u32(), r.u32() != nil else { return nil }
        for _ in 0..<min(count, 2000) {
            guard let code = r.u16(), let type = r.u16(), let access = r.u8(), let enabled = r.u8(),
                  r.skipValue(type), let current = r.value(type), let form = r.u8() else { break }
            values[code] = Value(current: current, writable: enabled == 1 && access != 0)
            if form == 1 {
                guard r.skipValue(type), r.skipValue(type), r.skipValue(type) else { break }
            } else if form == 2 {
                guard r.skipList(type) else { break }
                // Model baru menyertakan daftar kedua. Bila tidak ada, dua byte berikutnya
                // adalah kode properti (0x5xxx atau 0xDxxx).
                if let next = r.peek16(), next < 0x200, !r.skipList(type) { break }
            }
        }
        if values.isEmpty { return nil }
    }
}

/// Sony Alpha dalam mode USB "Remote Shooting" (dulu "PC Remote").
///
/// Berbeda dari kamera lain, foto tidak muncul sebagai berkas di kartu: kamera menaruhnya
/// di memori internal dan menunggu aplikasi mengambilnya. Urutan perintah mengikuti
/// libgphoto2, yang mencatat ILCE-7M4 (a7 IV) sebagai kamera yang didukung.
@MainActor
public final class SonyRemote {
    public typealias Link = (_ command: PTPCommand, _ outData: Data?) async -> PTPReply

    public struct Failure: Error, Equatable { public var message: String }

    enum Op {
        static let getObjectInfo: UInt16 = 0x1008
        static let getObject: UInt16 = 0x1009
        static let getPartialObject: UInt16 = 0x101B
        static let connect: UInt16 = 0x9201
        static let extDeviceInfo: UInt16 = 0x9202
        static let setProperty: UInt16 = 0x9205
        static let control: UInt16 = 0x9207
        static let allProperties: UInt16 = 0x9209
    }

    static let halfPress: UInt32 = 0xD2C1
    static let fullPress: UInt32 = 0xD2C2
    static let memoryHandle: UInt32 = 0xFFFF_C001
    static let chunk = 1 << 20

    public var onPhoto: ((_ name: String, _ data: Data) -> Void)?
    public var onTransfer: ((String?) -> Void)?
    public private(set) var properties: SonyProperties?

    private let link: Link
    private let pause: (Double) async -> Void
    private let now: () -> Date
    private var readyAt = Date.distantPast
    private var isBusy = false
    private var framesOutData = false
    private var heldRaw: [(name: String, data: Data)] = []
    private var deliveredStems: Set<String> = []
    private var counter = 0

    public init(
        link: @escaping Link,
        pause: @escaping (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
        now: @escaping () -> Date = Date.init
    ) {
        self.link = link
        self.pause = pause
        self.now = now
    }

    public static func isSony(_ info: PTPDeviceInfo) -> Bool { info.manufacturer.lowercased().contains("sony") }
    /// Operasi ini hanya diumumkan bila mode USB kamera adalah Remote Shooting.
    public static func isRemoteMode(_ info: PTPDeviceInfo) -> Bool {
        isSony(info) && info.operations.isSuperset(of: [Op.connect, Op.extDeviceInfo])
    }

    // MARK: Sambungan

    public func connect() async throws {
        await acquire()
        defer { isBusy = false }
        heldRaw = []
        deliveredStems = []
        try await require(PTPCommand(Op.connect, [1, 0, 0]))
        try await require(PTPCommand(Op.connect, [2, 0, 0]))
        // Kamera kadang menjawab kosong beberapa kali sebelum siap.
        for attempt in 0..<20 {
            let info = try await require(PTPCommand(Op.extDeviceInfo, [0x12C, 1]))
            if info.data.count > 6 { break }
            guard attempt < 19 else { throw Failure(message: "Kamera belum siap menerima kendali") }
            await pause(0.2)
        }
        try await require(PTPCommand(Op.connect, [3, 0, 0]))
        // Penolakan di sini tidak fatal: foto dari tombol kamera tetap bisa diambil.
        await set(SonyProperties.priority, bytes: Data([1]), learnsFraming: true)
        readyAt = now().addingTimeInterval(3)

        let current = try await refresh()
        if current[SonyProperties.destination] == 0x10 { // hanya kartu kamera
            await set(SonyProperties.destination, bytes: Data([0x11, 0]))
        }
        if current[SonyProperties.transferSize] == 2 { // versi kecil 2M
            await set(SonyProperties.transferSize, bytes: Data([1]))
        }
        switch current[SonyProperties.transferFormat] {
        case 1: await set(SonyProperties.transferFormat, bytes: Data([2])) // RAW+JPEG menjadi JPEG
        case 4: await set(SonyProperties.transferFormat, bytes: Data([5])) // RAW+HEIF menjadi HEIF
        default: break
        }
    }

    /// Dipanggil berulang. Mengambil semua foto yang sedang menunggu di memori kamera.
    public func poll() async throws {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        try await collect()
    }

    private func collect() async throws {
        while true {
            let waiting = try await refresh()[SonyProperties.objectsInMemory] ?? 0
            // 0x0001 sampai 0x7FFF: foto masih ditulis kamera, belum boleh dibaca.
            guard waiting >= 0x8000 else {
                if waiting == 0 { releaseRaw() }
                return
            }
            try await fetch()
        }
    }

    /// Mengambil sisa foto, termasuk yang masih ditulis kamera.
    private func drain() async throws {
        let started = now()
        try await collect()
        while (properties?[SonyProperties.objectsInMemory] ?? 0) != 0, now().timeIntervalSince(started) < 10 {
            await pause(0.1)
            try await collect()
        }
    }

    private func fetch() async throws {
        let info = try await require(PTPCommand(Op.getObjectInfo, [Self.memoryHandle]))
        let object = PTPObjectInfo(info.data)
        counter += 1
        let name = object?.fileName(fallback: counter) ?? String(format: "SONY_%04d.JPG", counter)
        onTransfer?(name)
        defer { onTransfer?(nil) }
        let expected = object?.size ?? 0

        var data = Data()
        let whole = await link(PTPCommand(Op.getObject, [Self.memoryHandle]), nil)
        if whole.isOK, !whole.data.isEmpty, expected == 0 || whole.data.count >= expected {
            data = whole.data
        } else if expected > 0 {
            data = try await readInChunks(expected, name: name)
        } else {
            throw Failure(message: "\(name) gagal diambil. \(whole.reason)")
        }

        if PhotoFormat.isRaw(name) {
            heldRaw.append((name, data))
        } else {
            deliveredStems.insert(Self.stem(name))
            onPhoto?(name, data)
        }
    }

    private func readInChunks(_ size: Int, name: String) async throws -> Data {
        var data = Data(capacity: size)
        while data.count < size {
            let length = min(Self.chunk, size - data.count)
            let part = await link(PTPCommand(Op.getPartialObject, [Self.memoryHandle, UInt32(data.count), UInt32(length)]), nil)
            guard part.isOK, !part.data.isEmpty else {
                throw Failure(message: "\(name) gagal diambil. Setel JPEG Image Size ke M di kamera, lalu cabut dan pasang lagi kabelnya")
            }
            data.append(part.data)
        }
        return data
    }

    /// RAW hanya dipakai bila JPEG atau HEIF pasangannya tidak ada di kiriman yang sama.
    private func releaseRaw() {
        let raw = heldRaw.filter { !deliveredStems.contains(Self.stem($0.name)) }
        heldRaw = []
        deliveredStems = []
        for item in raw { onPhoto?(item.name, item.data) }
    }

    private static func stem(_ name: String) -> String { (name as NSString).deletingPathExtension.lowercased() }

    // MARK: Shutter

    /// Menekan shutter. Mengembalikan pesan bila kamera tidak memotret.
    public func capture() async -> String? {
        await acquire()
        defer { isBusy = false }
        // Bodi generasi ini butuh sekitar tiga detik setelah tersambung sebelum mau memotret.
        let wait = readyAt.timeIntervalSince(now())
        if wait > 0 { await pause(wait) }

        do {
            // Sisa foto sebelumnya diambil dulu agar tidak tertukar dengan jepretan ini.
            try await drain()
            guard await press(Self.halfPress, down: true) else { return await release("Kamera menolak perintah fokus") }
            guard await press(Self.fullPress, down: true) else { return await release("Kamera menolak perintah shutter") }

            var focusFailed = false
            var isShot = false
            let started = now()
            while now().timeIntervalSince(started) < 1 {
                let current = try await refresh()
                isShot = isShot || (current[SonyProperties.objectsInMemory] ?? 0) != 0
                let focus = current[SonyProperties.focus] ?? 0
                focusFailed = focus == 3 || focus == 7
                if isShot || focusFailed || focus == 2 || focus == 6 { break }
                await pause(0.05)
            }
            _ = await release(nil)

            while !isShot, now().timeIntervalSince(started) < (focusFailed ? 3 : 8) {
                isShot = (try await refresh()[SonyProperties.objectsInMemory] ?? 0) != 0
                if !isShot { await pause(0.1) }
            }
            if isShot { return nil }
            return focusFailed
                ? "Kamera gagal fokus. Tambah cahaya, atau pakai fokus manual."
                : "Kamera belum memotret. Cek kartu memori, tutup lensa, dan layar kamera."
        } catch {
            _ = await release(nil)
            return "\((error as? Failure)?.message ?? "Kamera tidak menjawab")."
        }
    }

    private func press(_ button: UInt32, down: Bool) async -> Bool {
        for _ in 0..<10 {
            let reply = await send(Op.control, button, Data([down ? 2 : 1, 0]))
            if reply.isOK { return true }
            guard reply.response?.code == PTPCode.deviceBusy else { return false }
            await pause(0.2)
        }
        return false
    }

    /// Selalu melepas kedua tombol, supaya tombol di bodi kamera tidak tertinggal terkunci.
    private func release(_ message: String?) async -> String? {
        _ = await press(Self.fullPress, down: false)
        _ = await press(Self.halfPress, down: false)
        return message.map { "\($0). Tekan shutter di kamera." }
    }

    // MARK: Saran setelan

    /// Setelan kamera yang berisiko mengganggu acara, dalam kalimat siap tampil.
    public var advice: [String] {
        guard let p = properties else { return [] }
        var lines: [String] = []
        if p[SonyProperties.imageSize] == 1 {
            lines.append("JPEG Image Size masih L (33 MP). Pakai M: transfer lebih cepat dan masih cukup tajam untuk cetak 4R sampai 6R.")
        }
        if let drive = p[SonyProperties.driveMode], drive != 1 {
            lines.append("Drive Mode bukan Single Shooting. Ubah ke Single agar satu hitungan menghasilkan satu foto.")
        }
        if let battery = p[SonyProperties.battery], battery <= 20 {
            lines.append("Baterai kamera tinggal \(battery)%.")
        }
        if p[SonyProperties.destination] == 1 {
            lines.append("Foto hanya disimpan di iPhone. Ubah Still Img. Save Dest. ke Dest.+Camera supaya ada cadangan di kartu.")
        }
        return lines
    }

    // MARK: Transaksi

    private func acquire() async {
        while isBusy { await pause(0.05) }
        isBusy = true
    }

    @discardableResult
    private func refresh() async throws -> SonyProperties {
        let reply = try await require(PTPCommand(Op.allProperties))
        guard let parsed = SonyProperties(reply.data) else { throw Failure(message: "Kamera tidak mengirim status") }
        properties = parsed
        return parsed
    }

    @discardableResult
    private func require(_ command: PTPCommand) async throws -> PTPReply {
        var tries = 0
        while true {
            let reply = await link(command, nil)
            if reply.isOK { return reply }
            guard reply.response?.code == PTPCode.deviceBusy, tries < 10 else { throw Failure(message: reply.reason) }
            tries += 1
            await pause(0.2)
        }
    }

    private func set(_ property: UInt16, bytes: Data, learnsFraming: Bool = false) async {
        let reply = await send(Op.setProperty, UInt32(property), bytes)
        guard learnsFraming, !reply.isOK else { return }
        // Dokumentasi Apple tidak menyebut apakah data keluar perlu header kontainer.
        // Bila bentuk polos ditolak, bentuk berheader dicoba dan dipakai seterusnya bila diterima.
        framesOutData = true
        if await !send(Op.setProperty, UInt32(property), bytes).isOK { framesOutData = false }
    }

    private func send(_ code: UInt16, _ parameter: UInt32, _ bytes: Data) async -> PTPReply {
        guard framesOutData else { return await link(PTPCommand(code, [parameter]), bytes) }
        var framed = Data()
        framed.appendLE(UInt32(12 + bytes.count))
        framed.appendLE(UInt16(2))
        framed.appendLE(code)
        framed.appendLE(UInt32(0))
        framed.append(bytes)
        return await link(PTPCommand(code, [parameter]), framed)
    }
}

struct PTPObjectInfo {
    var format: UInt16
    var size: Int
    var name: String

    init?(_ data: Data) {
        var r = ByteReader(data)
        guard r.u32() != nil, let format = r.u16(), r.u16() != nil, let size = r.u32(), r.skip(40) else { return nil }
        self.format = format
        self.size = Int(size)
        name = r.string() ?? ""
    }

    /// Nama dari kamera, atau nama bernomor dengan ekstensi sesuai jenis berkas.
    func fileName(fallback number: Int) -> String {
        let clean = (name as NSString).lastPathComponent
        if PhotoFormat.isPhoto(clean) { return clean }
        let ext = format == 0xB101 ? "ARW" : format == 0xB110 ? "HIF" : "JPG"
        return String(format: "SONY_%04d.", number) + ext
    }
}

extension ByteReader {
    mutating func skip(_ count: Int) -> Bool {
        for _ in 0..<count where u8() == nil { return false }
        return true
    }

    func peek16() -> UInt16? {
        var copy = self
        return copy.u16()
    }

    /// Nilai angka. Teks dan larik dilewati dan dibaca sebagai 0.
    mutating func value(_ type: UInt16) -> UInt64? {
        switch type {
        case 1, 2: return u8().map(UInt64.init)
        case 3, 4: return u16().map(UInt64.init)
        case 5, 6: return u32().map(UInt64.init)
        case 7, 8:
            guard let low = u32(), let high = u32() else { return nil }
            return UInt64(low) | UInt64(high) << 32
        case 9, 10: return skip(16) ? 0 : nil
        case 0xFFFF: return string() == nil ? nil : 0
        case 0x4001...0x400A:
            guard let count = u32(), count < 65_536 else { return nil }
            for _ in 0..<count where value(type & 0x000F) == nil { return nil }
            return 0
        default: return nil
        }
    }

    mutating func skipValue(_ type: UInt16) -> Bool { value(type) != nil }

    mutating func skipList(_ type: UInt16) -> Bool {
        guard let count = u16() else { return false }
        for _ in 0..<count where !skipValue(type) { return false }
        return true
    }
}
