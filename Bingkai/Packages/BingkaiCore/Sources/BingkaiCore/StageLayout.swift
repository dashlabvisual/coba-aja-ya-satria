/// Susunan layar dari ruang yang tersedia, bukan dari jenis perangkat.
public struct StageLayout: Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = max(width, 1)
        self.height = max(height, 1)
    }

    /// Foto di kiri dan panel tombol di kanan.
    public var isWide: Bool { width > height && width >= 560 }
    /// iPhone rebah: tinggi terlalu sedikit untuk menumpuk daftar dan tombol.
    public var isShort: Bool { height < 500 }
    /// Setara iPad: cukup untuk kisi dan huruf besar.
    public var isRoomy: Bool { min(width, height) >= 600 }

    public var margin: Double { isRoomy ? 40 : isShort ? 16 : 24 }
    public var gap: Double { isRoomy ? 32 : isShort ? 16 : 20 }
    public var panelWidth: Double { min(max(width * 0.34, 280), 420) }
    /// Pembesaran huruf dan tombol; tamu berdiri lebih jauh dari iPad daripada dari iPhone.
    public var scale: Double { min(max(min(width, height) / 390, 0.9), 1.6) }
}
