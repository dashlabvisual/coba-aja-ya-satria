#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Ukuran kertas cetak. Disimpan dalam milimeter, sisi pendek selalu `shortMM`.
public struct PaperSize: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var shortMM: Double
    public var longMM: Double

    public init(id: String, name: String, shortMM: Double, longMM: Double) {
        self.id = id
        self.name = name
        self.shortMM = min(shortMM, longMM)
        self.longMM = max(shortMM, longMM)
    }

    private init(_ id: String, _ name: String, inches a: Double, _ b: Double) {
        self.init(id: id, name: name, shortMM: a * 25.4, longMM: b * 25.4)
    }

    // Ukuran R mengikuti standar inci lab foto (4R = 4 x 6 inci).
    public static let r2 = PaperSize("2R", "2R", inches: 2.5, 3.5)
    public static let r3 = PaperSize("3R", "3R", inches: 3.5, 5)
    public static let r4 = PaperSize("4R", "4R", inches: 4, 6)
    public static let r5 = PaperSize("5R", "5R", inches: 5, 7)
    public static let r6 = PaperSize("6R", "6R", inches: 6, 8)
    public static let r8 = PaperSize("8R", "8R", inches: 8, 10)
    public static let r10 = PaperSize("10R", "10R", inches: 10, 12)
    public static let strip = PaperSize("strip2x6", "Strip 2x6", inches: 2, 6)
    public static let square4 = PaperSize("sq4", "Kotak 4x4", inches: 4, 4)
    public static let postcard = PaperSize(id: "postcard", name: "Kartu pos (Selphy)", shortMM: 100, longMM: 148)
    public static let wallet = PaperSize(id: "card54", name: "Kartu 54x86", shortMM: 54, longMM: 86)
    public static let a6 = PaperSize(id: "A6", name: "A6", shortMM: 105, longMM: 148)
    public static let a5 = PaperSize(id: "A5", name: "A5", shortMM: 148, longMM: 210)
    public static let a4 = PaperSize(id: "A4", name: "A4", shortMM: 210, longMM: 297)
    public static let letter = PaperSize("letter", "Letter", inches: 8.5, 11)

    public static let catalog: [PaperSize] = [
        .r4, .strip, .r2, .r3, .r5, .r6, .r8, .r10, .square4, .postcard, .wallet, .a6, .a5, .a4, .letter,
    ]

    public static func custom(widthMM: Double, heightMM: Double) -> PaperSize {
        let s = min(widthMM, heightMM), l = max(widthMM, heightMM)
        return PaperSize(
            id: "custom-\(Self.trim(s))x\(Self.trim(l))",
            name: "Kustom \(Self.trim(s))x\(Self.trim(l)) mm",
            shortMM: s, longMM: l
        )
    }

    public var dimensionLabel: String {
        "\(Int(shortMM.rounded())) x \(Int(longMM.rounded())) mm"
    }

    public func pixels(dpi: Int, orientation: Orientation) -> PixelSize {
        let s = Int((shortMM / 25.4 * Double(dpi)).rounded())
        let l = Int((longMM / 25.4 * Double(dpi)).rounded())
        return orientation == .portrait
            ? PixelSize(width: s, height: l)
            : PixelSize(width: l, height: s)
    }

    /// Ukuran dalam point (1/72 inci), satuan yang dipakai UIKit untuk mencetak.
    public func points(orientation: Orientation) -> CGSize {
        let s = shortMM / 25.4 * 72, l = longMM / 25.4 * 72
        return orientation == .portrait ? CGSize(width: s, height: l) : CGSize(width: l, height: s)
    }

    public func aspect(_ orientation: Orientation) -> Double {
        orientation == .portrait ? shortMM / longMM : longMM / shortMM
    }

    private static func trim(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }
}

public enum PrintScaling: String, Codable, CaseIterable, Sendable {
    /// Penuh sampai tepi, sisi berlebih terpotong.
    case fill
    /// Seluruh gambar terlihat, sisanya putih.
    case fit

    public var label: String { self == .fill ? "Penuh (potong tepi)" : "Utuh (tepi putih)" }
}

/// Penempatan hasil di lembar kertas fisik. Strip 2x6 dicetak dua buah
/// berdampingan di kertas 4R lalu dipotong, seperti alur photobooth umumnya.
public struct PrintSheet: Sendable {
    public var paper: PaperSize
    public var orientation: Orientation
    public var placements: [CGRect]

    /// - Parameters:
    ///   - artwork: ukuran piksel hasil.
    ///   - artworkPaper: kertas rancangan hasil.
    ///   - sheet: kertas yang terpasang di printer.
    ///   - overscanMM: perbesaran tiap sisi untuk menutup garis putih pada printer
    ///     tanpa tepi. Nilai negatif mengecilkan gambar.
    public static func make(
        artwork: PixelSize,
        artworkPaper: PaperSize,
        sheet: PaperSize? = nil,
        scaling: PrintScaling = .fill,
        overscanMM: Double = 0
    ) -> PrintSheet {
        let isStrip = artworkPaper.id == PaperSize.strip.id
        let target = sheet ?? (isStrip ? .r4 : artworkPaper)
        let artAspect = artwork.aspect
        let inset = -overscanMM / 25.4 * 72

        func place(_ cell: CGRect) -> CGRect {
            let bounds = cell.insetBy(dx: inset, dy: inset)
            return scaling == .fill
                ? Fitting.fill(content: artwork.cgSize, in: bounds)
                : Fitting.fit(content: artwork.cgSize, in: bounds)
        }

        if isStrip, abs(target.shortMM - PaperSize.strip.shortMM * 2) < 5,
           abs(target.longMM - PaperSize.strip.longMM) < 6 {
            let orientation = Orientation(aspect: artAspect)
            let size = target.points(orientation: orientation)
            let cells: [CGRect] = orientation == .portrait
                ? [CGRect(x: 0, y: 0, width: size.width / 2, height: size.height),
                   CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height)]
                : [CGRect(x: 0, y: 0, width: size.width, height: size.height / 2),
                   CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2)]
            // Overscan strip hanya boleh ke tepi luar, supaya dua strip tidak saling menimpa.
            return PrintSheet(paper: target, orientation: orientation, placements: cells.map {
                scaling == .fill
                    ? Fitting.fill(content: artwork.cgSize, in: $0)
                    : Fitting.fit(content: artwork.cgSize, in: $0)
            })
        }

        let orientation: Orientation = target.shortMM == target.longMM
            ? .portrait : Orientation(aspect: artAspect)
        let size = target.points(orientation: orientation)
        return PrintSheet(
            paper: target, orientation: orientation,
            placements: [place(CGRect(origin: .zero, size: size))]
        )
    }
}
