#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// Persegi ternormalisasi (0...1) relatif terhadap kanvas, titik asal kiri atas.
public struct UnitRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = UnitRect(x: 0, y: 0, width: 1, height: 1)

    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public func scaled(to size: PixelSize) -> CGRect {
        CGRect(
            x: x * Double(size.width),
            y: y * Double(size.height),
            width: width * Double(size.width),
            height: height * Double(size.height)
        )
    }

    /// Menjaga slot tetap di dalam kanvas dan tidak lebih kecil dari `minimum`.
    public func clamped(minimum: Double = 0.05) -> UnitRect {
        let w = min(max(width, minimum), 1)
        let h = min(max(height, minimum), 1)
        return UnitRect(
            x: min(max(x, 0), 1 - w),
            y: min(max(y, 0), 1 - h),
            width: w,
            height: h
        )
    }
}

public struct PixelSize: Codable, Hashable, Sendable {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var aspect: Double { height == 0 ? 1 : Double(width) / Double(height) }
    public var cgSize: CGSize { CGSize(width: width, height: height) }
}

public enum Orientation: String, Codable, CaseIterable, Sendable {
    case portrait
    case landscape

    public init(aspect: Double) {
        self = aspect >= 1 ? .landscape : .portrait
    }

    public var label: String { self == .portrait ? "Potret" : "Lanskap" }
}

public enum Fitting {
    /// Persegi tujuan agar `content` menutupi seluruh `bounds` (sisi berlebih terpotong).
    /// `focus` 0...1 menentukan bagian mana yang dipertahankan; 0.5 berarti tengah.
    public static func fill(
        content: CGSize, in bounds: CGRect,
        zoom: Double = 1, focusX: Double = 0.5, focusY: Double = 0.5
    ) -> CGRect {
        guard content.width > 0, content.height > 0 else { return bounds }
        let scale = max(bounds.width / content.width, bounds.height / content.height) * max(zoom, 1)
        let w = content.width * scale
        let h = content.height * scale
        let fx = min(max(focusX, 0), 1)
        let fy = min(max(focusY, 0), 1)
        return CGRect(
            x: bounds.minX - (w - bounds.width) * fx,
            y: bounds.minY - (h - bounds.height) * fy,
            width: w, height: h
        )
    }

    /// Persegi tujuan agar seluruh `content` terlihat di dalam `bounds`.
    public static func fit(content: CGSize, in bounds: CGRect) -> CGRect {
        guard content.width > 0, content.height > 0 else { return bounds }
        let scale = min(bounds.width / content.width, bounds.height / content.height)
        let w = content.width * scale
        let h = content.height * scale
        return CGRect(
            x: bounds.minX + (bounds.width - w) / 2,
            y: bounds.minY + (bounds.height - h) / 2,
            width: w, height: h
        )
    }
}
