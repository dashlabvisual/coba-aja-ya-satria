import Foundation

public enum FlowMode: String, Codable, CaseIterable, Sendable, Identifiable {
    public var id: String { rawValue }
    /// Fotografer berkeliling: tiap foto dari kamera langsung diberi frame.
    case live
    /// Tamu melayani diri sendiri: mulai, hitung mundur, tinjau, hasil.
    case booth

    public var label: String { self == .live ? "Live fotografer" : "Booth tamu" }
}

public enum PhotoFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case original, mono, noir, warm, cool, faded, vivid

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .original: return "Asli"
        case .mono: return "Hitam putih"
        case .noir: return "Noir"
        case .warm: return "Hangat"
        case .cool: return "Sejuk"
        case .faded: return "Pudar"
        case .vivid: return "Cerah"
        }
    }
}

public struct CaptureSettings: Codable, Hashable, Sendable {
    public var countdownSeconds = 5
    /// 0 berarti foto langsung diterima tanpa layar tinjau.
    public var reviewSeconds = 4
    public var allowRetake = true
    public var resultTimeoutSeconds = 45
    public var offerFilters = true
    public var defaultFilter: PhotoFilter = .original
    public var makeGIF = true
    public init() {}
}

public struct PrintSettings: Codable, Hashable, Sendable {
    public var enabled = true
    public var autoPrint = false
    public var defaultCopies = 1
    public var maxCopiesPerSession = 4
    /// Kertas yang terpasang di printer. `nil` berarti ikut ukuran frame.
    public var sheet: PaperSize?
    public var scaling: PrintScaling = .fill
    public var overscanMM: Double = 0
    /// Sisa lembar yang dicatat operator; `nil` berarti tidak dihitung.
    public var sheetsRemaining: Int?
    public init() {}
}

public enum DriveLayout: String, Codable, CaseIterable, Sendable {
    /// Satu folder per sesi; QR tamu membuka folder sesi itu.
    case perSession
    /// Folder "Hasil" dan "Foto asli"; QR tamu membuka berkas hasil.
    case flat

    public var label: String { self == .perSession ? "Folder per sesi" : "Satu folder hasil" }
}

public struct DriveSettings: Codable, Hashable, Sendable {
    public var enabled = true
    public var layout: DriveLayout = .perSession
    public var uploadOriginals = true
    /// Tamu dapat membuka hasilnya lewat QR (siapa pun yang punya tautan bisa melihat).
    public var guestLinks = true
    public init() {}
}

public struct BoothEvent: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var date: Date
    public var createdAt: Date
    /// Nama folder di iPhone. Tetap walau acara diganti namanya, supaya berkas tidak yatim.
    public let folder: String
    public var mode: FlowMode
    public var templateIDs: [UUID]
    public var capture: CaptureSettings
    public var print: PrintSettings
    public var drive: DriveSettings
    public var nextSessionNumber: Int

    public init(id: UUID = UUID(), name: String, date: Date, mode: FlowMode = .live, templateIDs: [UUID] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.date = date
        self.createdAt = createdAt
        self.folder = "\(IndonesianDate.iso(date)) \(Naming.sanitize(name)) \(id.uuidString.prefix(4))"
        self.mode = mode
        self.templateIDs = templateIDs
        self.capture = CaptureSettings()
        self.print = PrintSettings()
        self.drive = DriveSettings()
        self.nextSessionNumber = 1
    }
}

public struct Shot: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// Nama berkas di folder `originals` milik acara.
    public var file: String
    public var originalName: String
    public var capturedAt: Date

    public init(id: UUID = UUID(), file: String, originalName: String, capturedAt: Date = Date()) {
        self.id = id
        self.file = file
        self.originalName = originalName
        self.capturedAt = capturedAt
    }
}

public struct BoothSession: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var eventID: UUID
    public var number: Int
    public var createdAt: Date
    public var templateID: UUID?
    public var filter: PhotoFilter
    public var shots: [Shot]
    public var resultFile: String?
    public var gifFile: String?
    public var printedCopies: Int
    /// Tautan yang dipasang di QR tamu. Sudah pasti sejak sesi dibuat karena
    /// ID Drive-nya dipesan lebih dulu.
    public var guestLink: URL?
    /// Artwork yang benar-benar dipakai, untuk mencetak ulang dengan ukuran sama.
    public var artworkPaper: PaperSize?

    public init(id: UUID = UUID(), eventID: UUID, number: Int, createdAt: Date = Date(), templateID: UUID? = nil, filter: PhotoFilter = .original, shots: [Shot] = []) {
        self.id = id
        self.eventID = eventID
        self.number = number
        self.createdAt = createdAt
        self.templateID = templateID
        self.filter = filter
        self.shots = shots
        self.printedCopies = 0
    }
}

public enum Naming {
    /// Nama aman untuk berkas lokal maupun Drive.
    public static func sanitize(_ raw: String, fallback: String = "Tanpa nama") -> String {
        let banned = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        let cleaned = raw.components(separatedBy: banned).joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return cleaned.isEmpty ? fallback : String(cleaned.prefix(80))
    }

    public static func eventFolder(_ event: BoothEvent, timeZone: TimeZone = .current) -> String {
        "\(IndonesianDate.iso(event.date, timeZone: timeZone)) \(sanitize(event.name))"
    }

    public static func sessionFolder(_ session: BoothSession, timeZone: TimeZone = .current) -> String {
        String(format: "Sesi %03d - ", session.number) + IndonesianDate.time(session.createdAt, timeZone: timeZone)
    }

    public static func result(_ session: BoothSession, ext: String = "jpg") -> String {
        String(format: "sesi-%03d-hasil.", session.number) + ext
    }

    public static func original(_ session: BoothSession, index: Int, shot: Shot) -> String {
        let ext = (shot.file as NSString).pathExtension.lowercased()
        return String(format: "sesi-%03d-foto-%d.", session.number, index + 1) + (ext.isEmpty ? "jpg" : ext)
    }
}

/// Jenis berkas gambar yang dikenali dari kamera.
public enum PhotoFormat {
    static let rendered: Set<String> = ["jpg", "jpeg", "heic", "heif", "hif", "png", "tif", "tiff"]
    static let raw: Set<String> = [
        "cr2", "cr3", "crw", "nef", "nrw", "arw", "sr2", "srf", "raf", "orf", "rw2", "dng", "pef", "srw", "3fr", "iiq", "x3f", "raw",
    ]

    public static func isRaw(_ name: String) -> Bool { raw.contains(ext(name)) }
    public static func isRendered(_ name: String) -> Bool { rendered.contains(ext(name)) }
    public static func isPhoto(_ name: String) -> Bool { isRaw(name) || isRendered(name) }

    public static func mime(_ name: String) -> String {
        switch ext(name) {
        case "jpg", "jpeg": return "image/jpeg"
        case "heic", "heif", "hif": return "image/heic"
        case "png": return "image/png"
        case "tif", "tiff": return "image/tiff"
        case "gif": return "image/gif"
        case "dng": return "image/x-adobe-dng"
        default: return "application/octet-stream"
        }
    }

    static func ext(_ name: String) -> String { (name as NSString).pathExtension.lowercased() }
}
