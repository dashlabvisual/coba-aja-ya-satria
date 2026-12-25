import Foundation

public struct RGBColor: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public init(hex: UInt32) {
        self.init(
            Double((hex >> 16) & 0xFF) / 255,
            Double((hex >> 8) & 0xFF) / 255,
            Double(hex & 0xFF) / 255
        )
    }

    public static let white = RGBColor(1, 1, 1)
    public static let black = RGBColor(hex: 0x141414)

    /// Luminans relatif WCAG, dipakai memilih warna teks yang terbaca di atas latar.
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(red) + 0.7152 * lin(green) + 0.0722 * lin(blue)
    }

    public var readableInk: RGBColor { luminance > 0.35 ? .black : .white }
}

/// Lubang tempat foto diletakkan di dalam frame.
public struct PhotoSlot: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var rect: UnitRect
    /// Rotasi searah jarum jam, dalam derajat.
    public var rotation: Double
    /// Radius sudut relatif terhadap sisi pendek slot (0...0.5).
    public var cornerRadius: Double
    /// Urutan foto yang mengisi slot ini (mulai 0). Dua slot boleh memakai foto yang sama.
    public var shotIndex: Int

    public init(id: UUID = UUID(), rect: UnitRect, rotation: Double = 0, cornerRadius: Double = 0, shotIndex: Int) {
        self.id = id
        self.rect = rect
        self.rotation = rotation
        self.cornerRadius = cornerRadius
        self.shotIndex = shotIndex
    }
}

public enum FrameFont: String, Codable, CaseIterable, Sendable {
    case serif, sans, rounded, script

    public var label: String {
        switch self {
        case .serif: return "Serif"
        case .sans: return "Sans"
        case .rounded: return "Bulat"
        case .script: return "Tulisan tangan"
        }
    }
}

public struct TextLayer: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// Boleh berisi token `{acara}`, `{tanggal}`, `{jam}`, `{sesi}`.
    public var text: String
    public var rect: UnitRect
    /// Tinggi huruf relatif terhadap tinggi kanvas.
    public var size: Double
    public var color: RGBColor
    public var font: FrameFont
    public var bold: Bool

    public init(id: UUID = UUID(), text: String, rect: UnitRect, size: Double, color: RGBColor, font: FrameFont = .serif, bold: Bool = false) {
        self.id = id
        self.text = text
        self.rect = rect
        self.size = size
        self.color = color
        self.font = font
        self.bold = bold
    }
}

public struct FrameTemplate: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var paper: PaperSize
    public var orientation: Orientation
    public var background: RGBColor
    public var slots: [PhotoSlot]
    public var texts: [TextLayer]
    /// Nama berkas PNG transparan di folder aset template, ditumpuk di atas foto.
    public var overlayFile: String?
    /// Nama berkas gambar latar, digambar di bawah foto.
    public var backgroundFile: String?
    /// `true` untuk "Tanpa frame": orientasi kanvas mengikuti foto.
    public var isPlain: Bool

    public init(
        id: UUID = UUID(), name: String, paper: PaperSize, orientation: Orientation,
        background: RGBColor = .white, slots: [PhotoSlot], texts: [TextLayer] = [],
        overlayFile: String? = nil, backgroundFile: String? = nil, isPlain: Bool = false
    ) {
        self.id = id
        self.name = name
        self.paper = paper
        self.orientation = orientation
        self.background = background
        self.slots = slots
        self.texts = texts
        self.overlayFile = overlayFile
        self.backgroundFile = backgroundFile
        self.isPlain = isPlain
    }

    /// Jumlah jepretan yang dibutuhkan untuk mengisi semua slot.
    public var shotCount: Int { max((slots.map(\.shotIndex).max() ?? 0) + 1, 1) }

    public func pixelSize(dpi: Int, photoAspect: Double? = nil) -> PixelSize {
        paper.pixels(dpi: dpi, orientation: resolvedOrientation(photoAspect: photoAspect))
    }

    public func resolvedOrientation(photoAspect: Double?) -> Orientation {
        guard isPlain, let photoAspect else { return orientation }
        return Orientation(aspect: photoAspect)
    }

    /// Rasio lebar/tinggi slot yang sebenarnya di kertas, untuk panduan bidik.
    public func slotAspect(at index: Int) -> Double? {
        guard let slot = slots.first(where: { $0.shotIndex == index }) else { return nil }
        return slot.rect.width / slot.rect.height * paper.aspect(orientation)
    }
}

public struct TextTokens: Sendable {
    public var eventName: String
    public var date: Date
    public var sessionNumber: Int
    public var timeZone: TimeZone

    public init(eventName: String, date: Date, sessionNumber: Int, timeZone: TimeZone = .current) {
        self.eventName = eventName
        self.date = date
        self.sessionNumber = sessionNumber
        self.timeZone = timeZone
    }

    public func resolve(_ text: String) -> String {
        text.replacingOccurrences(of: "{acara}", with: eventName)
            .replacingOccurrences(of: "{tanggal}", with: IndonesianDate.long(date, timeZone: timeZone))
            .replacingOccurrences(of: "{jam}", with: IndonesianDate.time(date, timeZone: timeZone))
            .replacingOccurrences(of: "{sesi}", with: String(format: "%03d", sessionNumber))
    }
}

/// Format tanggal eksplisit agar hasil cetak tidak bergantung pada bahasa perangkat.
public enum IndonesianDate {
    private static let months = [
        "Januari", "Februari", "Maret", "April", "Mei", "Juni",
        "Juli", "Agustus", "September", "Oktober", "November", "Desember",
    ]

    private static func parts(_ date: Date, _ timeZone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    }

    public static func long(_ date: Date, timeZone: TimeZone = .current) -> String {
        let c = parts(date, timeZone)
        return "\(c.day!) \(months[c.month! - 1]) \(c.year!)"
    }

    public static func time(_ date: Date, timeZone: TimeZone = .current) -> String {
        let c = parts(date, timeZone)
        return String(format: "%02d.%02d", c.hour!, c.minute!)
    }

    public static func iso(_ date: Date, timeZone: TimeZone = .current) -> String {
        let c = parts(date, timeZone)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}
