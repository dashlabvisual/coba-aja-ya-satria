import Foundation

/// Potongan protokol PTP (ISO 15740) yang dibutuhkan untuk menekan shutter dari
/// iPhone. iOS tidak menyediakan `requestTakePicture()`, hanya jalur PTP mentah.
public struct PTPCommand: Hashable, Sendable {
    public var code: UInt16
    public var parameters: [UInt32]

    public init(_ code: UInt16, _ parameters: [UInt32] = []) {
        self.code = code
        self.parameters = parameters
    }

    /// Kontainer perintah: panjang, tipe (1), kode, nomor transaksi, parameter. Little-endian.
    public func encoded(transaction: UInt32) -> Data {
        var data = Data()
        data.appendLE(UInt32(12 + parameters.count * 4))
        data.appendLE(UInt16(1))
        data.appendLE(code)
        data.appendLE(transaction)
        parameters.forEach { data.appendLE($0) }
        return data
    }
}

public enum PTPCode {
    public static let getDeviceInfo: UInt16 = 0x1001
    public static let initiateCapture: UInt16 = 0x100E

    public static let nikonCaptureToMedia: UInt16 = 0x9207
    public static let canonRemoteRelease: UInt16 = 0x910F
    public static let canonSetRemoteMode: UInt16 = 0x9114
    public static let canonSetEventMode: UInt16 = 0x9115
    public static let canonReleaseOn: UInt16 = 0x9128
    public static let canonReleaseOff: UInt16 = 0x9129

    public static let responseOK: UInt16 = 0x2001
    public static let deviceBusy: UInt16 = 0x2019

    public static func describe(_ response: UInt16) -> String {
        switch response {
        case responseOK: return "OK"
        case 0x2002: return "Kamera menolak perintah"
        case 0x2005: return "Kamera tidak mendukung perintah ini"
        case 0x200C: return "Kartu memori penuh"
        case 0x200F: return "Akses ditolak kamera"
        case deviceBusy: return "Kamera sedang sibuk"
        case 0xA002: return "Fokus gagal"
        default: return String(format: "Kode kamera 0x%04X", response)
        }
    }
}

public struct PTPResponse: Hashable, Sendable {
    public var code: UInt16
    public var isOK: Bool { code == PTPCode.responseOK }

    /// Menerima kontainer respons (tipe 3). `nil` bila data bukan respons PTP.
    public init?(_ data: Data) {
        var reader = ByteReader(data)
        guard let length = reader.u32(), length >= 12, Int(length) <= data.count,
              reader.u16() == 3, let code = reader.u16() else { return nil }
        self.code = code
    }
}

public struct PTPDeviceInfo: Hashable, Sendable {
    public var vendorExtension: UInt32
    public var operations: Set<UInt16>
    public var manufacturer: String
    public var model: String

    /// Membaca dataset DeviceInfo, dengan atau tanpa header kontainer data 12 byte.
    public init?(_ raw: Data) {
        var data = raw
        var header = ByteReader(raw)
        if let length = header.u32(), Int(length) == raw.count, header.u16() == 2,
           header.u16() == PTPCode.getDeviceInfo {
            data = raw.dropFirst(12)
        }
        var r = ByteReader(data)
        guard r.u16() != nil, let vendor = r.u32(), r.u16() != nil, r.string() != nil,
              r.u16() != nil, let ops = r.u16Array(),
              r.u16Array() != nil, r.u16Array() != nil, r.u16Array() != nil, r.u16Array() != nil,
              let manufacturer = r.string(), let model = r.string() else { return nil }
        self.vendorExtension = vendor
        self.operations = Set(ops)
        self.manufacturer = manufacturer
        self.model = model
    }

    public init(vendorExtension: UInt32, operations: Set<UInt16>, manufacturer: String, model: String) {
        self.vendorExtension = vendorExtension
        self.operations = operations
        self.manufacturer = manufacturer
        self.model = model
    }
}

/// Urutan perintah untuk satu jepretan. `cleanup` selalu dikirim, juga setelah
/// gagal, supaya tombol shutter di bodi kamera tidak tertinggal terkunci.
public struct ShutterPlan: Hashable, Sendable {
    public var name: String
    public var commands: [PTPCommand]
    public var cleanup: [PTPCommand]

    public static func choose(for info: PTPDeviceInfo) -> ShutterPlan? {
        let ops = info.operations
        if ops.isSuperset(of: [PTPCode.canonSetRemoteMode, PTPCode.canonReleaseOn, PTPCode.canonReleaseOff]) {
            let modeOn = [PTPCommand(PTPCode.canonSetRemoteMode, [1])]
                + (ops.contains(PTPCode.canonSetEventMode) ? [PTPCommand(PTPCode.canonSetEventMode, [1])] : [])
            return ShutterPlan(
                name: "Canon EOS",
                commands: modeOn + [
                    PTPCommand(PTPCode.canonReleaseOn, [1, 0]),
                    PTPCommand(PTPCode.canonReleaseOn, [2, 0]),
                ],
                cleanup: [
                    PTPCommand(PTPCode.canonReleaseOff, [2]),
                    PTPCommand(PTPCode.canonReleaseOff, [1]),
                    PTPCommand(PTPCode.canonSetRemoteMode, [0]),
                ]
            )
        }
        if ops.isSuperset(of: [PTPCode.canonSetRemoteMode, PTPCode.canonRemoteRelease]) {
            return ShutterPlan(
                name: "Canon EOS lama",
                commands: [PTPCommand(PTPCode.canonSetRemoteMode, [1]), PTPCommand(PTPCode.canonRemoteRelease)],
                cleanup: [PTPCommand(PTPCode.canonSetRemoteMode, [0])]
            )
        }
        if ops.contains(PTPCode.nikonCaptureToMedia), info.manufacturer.lowercased().contains("nikon") {
            // 0xFFFFFFFE: fokus dulu; 0: simpan ke kartu, bukan ke RAM kamera.
            return ShutterPlan(name: "Nikon", commands: [PTPCommand(PTPCode.nikonCaptureToMedia, [0xFFFF_FFFE, 0])], cleanup: [])
        }
        if ops.contains(PTPCode.initiateCapture) {
            return ShutterPlan(name: "PTP standar", commands: [PTPCommand(PTPCode.initiateCapture, [0, 0])], cleanup: [])
        }
        return nil
    }
}

struct ByteReader {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    mutating func u8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func u16() -> UInt16? {
        guard offset + 2 <= bytes.count else { return nil }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    mutating func u32() -> UInt32? {
        guard let low = u16(), let high = u16() else { return nil }
        return UInt32(low) | UInt32(high) << 16
    }

    mutating func u16Array() -> [UInt16]? {
        guard let count = u32(), Int(count) * 2 <= bytes.count - offset else { return nil }
        return (0..<count).compactMap { _ in u16() }
    }

    /// String PTP: jumlah karakter (termasuk nol penutup) lalu UTF-16LE.
    mutating func string() -> String? {
        guard let count = u8() else { return nil }
        guard Int(count) * 2 <= bytes.count - offset else { return nil }
        let units = (0..<Int(count)).compactMap { _ in u16() }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
