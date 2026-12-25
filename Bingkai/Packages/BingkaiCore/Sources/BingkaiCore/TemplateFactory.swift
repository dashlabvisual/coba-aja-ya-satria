import Foundation

/// Frame bawaan. Tiap tata letak dihitung dalam milimeter lalu dinormalkan,
/// sehingga margin tetap sama tebal di kertas apa pun yang dipilih.
public enum TemplateLayout: String, CaseIterable, Codable, Sendable, Identifiable {
    case plain, classic, polaroid, duo, grid, feature, strip3, strip4

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .plain: return "Tanpa frame"
        case .classic: return "Klasik"
        case .polaroid: return "Polaroid"
        case .duo: return "Dua foto"
        case .grid: return "Empat foto"
        case .feature: return "Satu besar, tiga kecil"
        case .strip3: return "Strip tiga foto"
        case .strip4: return "Strip empat foto"
        }
    }

    public var prefersStrip: Bool { self == .strip3 || self == .strip4 }
}

public enum TemplateFactory {
    public static func make(
        _ layout: TemplateLayout, paper requested: PaperSize = .r4, orientation: Orientation = .portrait,
        background: RGBColor = .white
    ) -> FrameTemplate {
        let paper = layout.prefersStrip && requested.id == PaperSize.r4.id ? PaperSize.strip : requested
        let orient: Orientation = layout.prefersStrip || layout == .polaroid ? .portrait : orientation
        let w = orient == .portrait ? paper.shortMM : paper.longMM
        let h = orient == .portrait ? paper.longMM : paper.shortMM
        let short = min(w, h)
        let ink = background.readableInk
        let m = short * 0.05

        func unit(_ x: Double, _ y: Double, _ ww: Double, _ hh: Double) -> UnitRect {
            UnitRect(x: x / w, y: y / h, width: ww / w, height: hh / h)
        }
        func caption(top: Double, height: Double) -> [TextLayer] {
            [
                TextLayer(text: "{acara}", rect: unit(m, top, w - 2 * m, height * 0.62),
                          size: height * 0.40 / h, color: ink, font: .serif),
                TextLayer(text: "{tanggal}", rect: unit(m, top + height * 0.60, w - 2 * m, height * 0.32),
                          size: height * 0.19 / h, color: ink, font: .sans),
            ]
        }
        func gridSlots(columns: Int, rows: Int, area: (x: Double, y: Double, w: Double, h: Double), gap: Double, start: Int = 0) -> [PhotoSlot] {
            let cw = (area.w - gap * Double(columns - 1)) / Double(columns)
            let ch = (area.h - gap * Double(rows - 1)) / Double(rows)
            return (0..<(rows * columns)).map { i in
                PhotoSlot(
                    rect: unit(area.x + Double(i % columns) * (cw + gap), area.y + Double(i / columns) * (ch + gap), cw, ch),
                    shotIndex: start + i
                )
            }
        }

        var slots: [PhotoSlot]
        var texts: [TextLayer] = []

        switch layout {
        case .plain:
            slots = [PhotoSlot(rect: .full, shotIndex: 0)]
        case .classic:
            let foot = short * 0.17
            slots = [PhotoSlot(rect: unit(m, m, w - 2 * m, h - m - foot), shotIndex: 0)]
            texts = caption(top: h - foot, height: foot)
        case .polaroid:
            let side = w - 2 * m * 1.4
            let foot = max(h - m * 1.4 - side, h * 0.16)
            let photoH = h - m * 1.4 - foot
            slots = [PhotoSlot(rect: unit(m * 1.4, m * 1.4, side, photoH), shotIndex: 0)]
            let block = min(foot, short * 0.30)
            texts = caption(top: h - foot + (foot - block) / 2, height: block)
        case .duo:
            let foot = short * 0.17
            let area = (x: m, y: m, w: w - 2 * m, h: h - m - foot)
            slots = orient == .portrait
                ? gridSlots(columns: 1, rows: 2, area: area, gap: m * 0.7)
                : gridSlots(columns: 2, rows: 1, area: area, gap: m * 0.7)
            texts = caption(top: h - foot, height: foot)
        case .grid:
            let foot = short * 0.17
            slots = gridSlots(columns: 2, rows: 2, area: (m, m, w - 2 * m, h - m - foot), gap: m * 0.7)
            texts = caption(top: h - foot, height: foot)
        case .feature:
            let foot = short * 0.17
            let gap = m * 0.7
            if orient == .portrait {
                let inner = h - m - foot
                let small = inner * 0.26
                slots = [PhotoSlot(rect: unit(m, m, w - 2 * m, inner - small - gap), shotIndex: 0)]
                slots += gridSlots(columns: 3, rows: 1, area: (m, m + inner - small, w - 2 * m, small), gap: gap, start: 1)
            } else {
                let inner = w - 2 * m
                let small = inner * 0.26
                slots = [PhotoSlot(rect: unit(m, m, inner - small - gap, h - m - foot), shotIndex: 0)]
                slots += gridSlots(columns: 1, rows: 3, area: (m + inner - small, m, small, h - m - foot), gap: gap, start: 1)
            }
            texts = caption(top: h - foot, height: foot)
        case .strip3, .strip4:
            let rows = layout == .strip3 ? 3 : 4
            let foot = h * (layout == .strip3 ? 0.16 : 0.13)
            slots = gridSlots(columns: 1, rows: rows, area: (m, m, w - 2 * m, h - m - foot), gap: m * 0.8)
            texts = caption(top: h - foot, height: min(foot, w * 0.36))
        }

        let suffix = layout == .plain || layout.prefersStrip || layout == .polaroid ? "" : " \(orient.label.lowercased())"
        return FrameTemplate(
            name: layout.name + suffix, paper: paper, orientation: orient,
            background: background, slots: slots, texts: texts, isPlain: layout == .plain
        )
    }

    /// Pustaka awal saat aplikasi pertama kali dibuka.
    public static func starterLibrary() -> [FrameTemplate] {
        [
            make(.plain),
            make(.classic, orientation: .landscape),
            make(.classic, orientation: .portrait),
            make(.polaroid),
            make(.strip3),
            make(.strip4, background: .black),
            make(.grid, orientation: .portrait),
            make(.feature, orientation: .landscape),
        ]
    }

    /// Template kosong dari PNG milik pengguna.
    public static func custom(name: String, paper: PaperSize, orientation: Orientation, overlayFile: String, slots: [UnitRect]) -> FrameTemplate {
        FrameTemplate(
            name: name, paper: paper, orientation: orientation,
            slots: slots.enumerated().map { PhotoSlot(rect: $1, shotIndex: $0) },
            overlayFile: overlayFile
        )
    }
}

public enum TemplateMatcher {
    /// Memilih frame untuk foto yang masuk di mode Live: utamakan frame satu foto
    /// dengan orientasi yang cocok, lalu yang rasio slotnya paling dekat.
    public static func best(forPhotoAspect aspect: Double, among templates: [FrameTemplate]) -> FrameTemplate? {
        let singles = templates.filter { $0.shotCount == 1 }
        guard !singles.isEmpty else { return templates.first }
        let wanted = Orientation(aspect: aspect)
        let framed = singles.filter { !$0.isPlain && $0.orientation == wanted }
        if let match = framed.min(by: { distance($0, aspect) < distance($1, aspect) }) { return match }
        return singles.first(where: \.isPlain) ?? singles.first
    }

    private static func distance(_ template: FrameTemplate, _ aspect: Double) -> Double {
        abs(log((template.slotAspect(at: 0) ?? 1) / aspect))
    }
}
