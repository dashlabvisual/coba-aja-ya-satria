import Foundation

/// Menemukan lubang transparan di PNG frame, supaya desainer cukup mengekspor
/// PNG berlubang dari Canva/Photoshop dan slot foto terisi otomatis.
public enum SlotDetector {
    /// - Parameters:
    ///   - alpha: nilai alfa per piksel, baris demi baris dari atas.
    ///   - threshold: alfa di bawah nilai ini dianggap transparan.
    ///   - minimumArea: luas minimum lubang relatif terhadap kanvas.
    /// - Returns: slot terurut dari atas ke bawah, lalu kiri ke kanan.
    public static func detect(
        alpha: [UInt8], width: Int, height: Int,
        threshold: UInt8 = 40, minimumArea: Double = 0.01
    ) -> [UnitRect] {
        guard width > 0, height > 0, alpha.count == width * height else { return [] }
        var visited = [Bool](repeating: false, count: alpha.count)
        var stack: [Int] = []
        var found: [(rect: UnitRect, area: Int)] = []
        let minimum = Int(Double(width * height) * minimumArea)

        for start in alpha.indices where !visited[start] && alpha[start] < threshold {
            var minX = width, maxX = 0, minY = height, maxY = 0, area = 0
            visited[start] = true
            stack.append(start)
            while let index = stack.popLast() {
                let x = index % width, y = index / width
                area += 1
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                if x > 0 { visit(index - 1) }
                if x < width - 1 { visit(index + 1) }
                if y > 0 { visit(index - width) }
                if y < height - 1 { visit(index + width) }
            }
            guard area >= minimum else { continue }
            // Dilebarkan satu piksel agar tepi anti-alias tidak menyisakan garis latar.
            let x0 = max(minX - 1, 0), y0 = max(minY - 1, 0)
            let x1 = min(maxX + 2, width), y1 = min(maxY + 2, height)
            found.append((
                UnitRect(
                    x: Double(x0) / Double(width), y: Double(y0) / Double(height),
                    width: Double(x1 - x0) / Double(width), height: Double(y1 - y0) / Double(height)
                ),
                area
            ))
        }

        func visit(_ index: Int) {
            guard !visited[index], alpha[index] < threshold else { return }
            visited[index] = true
            stack.append(index)
        }

        return readingOrder(found.map(\.rect))
    }

    /// Slot yang barisnya tumpang tindih dianggap sebaris.
    static func readingOrder(_ rects: [UnitRect]) -> [UnitRect] {
        var rows: [[UnitRect]] = []
        for rect in rects.sorted(by: { $0.midY < $1.midY }) {
            if let last = rows.last?.first, rect.midY < last.y + last.height, last.midY > rect.y {
                rows[rows.count - 1].append(rect)
            } else {
                rows.append([rect])
            }
        }
        return rows.flatMap { $0.sorted { $0.midX < $1.midX } }
    }
}
