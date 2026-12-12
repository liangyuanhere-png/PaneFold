import CoreGraphics
import Foundation

enum TileLayout: String, CaseIterable, Codable, Sendable {
    case grid, columns, rows, leftMain, rightMain
}

enum TileGeometry {
    /// Uses the top-left coordinate system of Accessibility, including negative display origins.
    static func frames(in area: CGRect, count: Int, layout: TileLayout,
                       gap: CGFloat, mainRatio: CGFloat) -> [CGRect] {
        guard count > 0, area.size.width > 0, area.size.height > 0, !area.isInfinite,
              area.minX.isFinite, area.minY.isFinite, area.maxX.isFinite, area.maxY.isFinite
        else { return [] }

        // Round inward so a fractional menu bar or Dock edge is never covered.
        let inset = CGRect(x: ceil(area.minX), y: ceil(area.minY),
                           width: floor(area.maxX) - ceil(area.minX),
                           height: floor(area.maxY) - ceil(area.minY))
        let bounds = inset.size.width > 0 && inset.size.height > 0 ? inset : area
        let landscape = bounds.width >= bounds.height

        // Each band is a row or a column. The last bands may contain fewer
        // windows, but always use their full length.
        let vertical: Bool
        let bands: [Int]
        var split: CGFloat?
        switch layout {
        case .columns, .rows:
            vertical = layout == .rows
            bands = [count]
        case .leftMain, .rightMain:
            vertical = true
            bands = count == 1 ? [1] : [1, count - 1]
            split = mainRatio.isFinite ? min(0.9, max(0.1, mainRatio)) : 0.6
        case .grid where count == 3:
            vertical = landscape
            bands = [1, 2]
        case .grid:
            vertical = !landscape
            let lines = Int(sqrt(Double(count)).rounded())
            bands = (0..<lines).map { count / lines + ($0 < count % lines ? 1 : 0) }
        }

        let across = vertical ? bounds.width : bounds.height
        let along = vertical ? bounds.height : bounds.width
        let bandCount = CGFloat(bands.count)
        let longest = CGFloat(bands.max() ?? 1)
        // Reduce all gaps together if necessary to leave at least one point per cell.
        let spacing = max(0, min(gap.isFinite ? gap.rounded() : 0,
                                floor((across - bandCount) / (bandCount + 1)),
                                floor((along - longest) / (longest + 1))))

        // Round shared boundaries, not widths, to distribute the remainder without drift.
        func segment(_ index: Int, of total: Int, length: CGFloat,
                     split: CGFloat? = nil) -> (start: CGFloat, size: CGFloat) {
            let n = CGFloat(total)
            let available = length - (n + 1) * spacing
            func edge(_ i: Int) -> CGFloat {
                if i == 0 { return 0 }
                if i == total { return available }
                let fraction = split ?? (CGFloat(i) / n)
                let point = available * fraction
                if available < n { return point }
                return min(available - 1, max(1, point.rounded()))
            }
            let first = edge(index)
            return (first + (CGFloat(index) + 1) * spacing, edge(index + 1) - first)
        }

        var result = [CGRect]()
        result.reserveCapacity(count)
        for (band, cells) in bands.enumerated() {
            let outer = segment(band, of: bands.count, length: across, split: split)
            for cell in 0..<cells {
                let inner = segment(cell, of: cells, length: along)
                let x = vertical ? outer : inner
                let y = vertical ? inner : outer
                let left = layout == .rightMain
                    ? bounds.maxX - x.start - x.size
                    : bounds.minX + x.start
                result.append(CGRect(x: left, y: bounds.minY + y.start,
                                     width: x.size, height: y.size))
            }
        }
        return result
    }
}
