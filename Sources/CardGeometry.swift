import CoreGraphics

enum CardGeometry {
    // All rectangles are in AppKit screen coordinates (origin at bottom left).
    static func fit(_ frame: CGRect, in area: CGRect) -> CGRect {
        guard usable(area) else { return .zero }
        let proposed = usable(frame) ? frame : CGRect(
            x: area.midX - 365 / 2, y: area.midY - 320 / 2, width: 365, height: 320
        )
        let width = min(area.width, max(290, proposed.width))
        let height = min(area.height, max(215, proposed.height))
        return CGRect(x: min(max(proposed.minX, area.minX), area.maxX - width),
                      y: min(max(proposed.minY, area.minY), area.maxY - height),
                      width: width, height: height)
    }

    static func dockEdge(for frame: CGRect, in area: CGRect) -> String? {
        guard usable(frame), usable(area), frame.maxY > area.minY, frame.minY < area.maxY
        else { return nil }
        let left = abs(frame.minX - area.minX)
        let right = abs(frame.maxX - area.maxX)
        guard min(left, right) <= 12 else { return nil }
        return left <= right ? "left" : "right"
    }

    static func tab(for frame: CGRect, edge: String, in area: CGRect, occupied: [CGRect]) -> CGRect {
        guard usable(area) else { return .zero }
        let width = min(area.width, 26)
        let height = min(area.height, 68)
        let inset = min(3, (area.width - width) / 2)
        let x = edge == "right" ? area.maxX - inset - width : area.minX + inset
        let preferred = (usable(frame) ? frame.midY : area.midY) - height / 2
        let neighbors = occupied.filter {
            usable($0) && $0.maxX > x && $0.minX < x + width &&
                $0.maxY > area.minY && $0.minY < area.maxY
        }

        // Check each free interval's endpoints. Prefer a small gap, then allow
        // touching edges before resorting to overlap on a completely full edge.
        let gap: CGFloat = 4
        let bottom = area.minY, top = area.maxY - height
        var candidates = [min(max(preferred, bottom), top), bottom, top]
        for other in neighbors {
            candidates += [other.minY - height - gap, other.maxY + gap,
                           other.minY - height, other.maxY, other.midY, other.midY - height]
        }
        func score(_ y: CGFloat) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            var overlap: CGFloat = 0, worst: CGFloat = 0, crowding: CGFloat = 0
            for other in neighbors {
                let shared = min(y + height, other.maxY) - max(y, other.minY)
                overlap += max(0, shared)
                worst = max(worst, shared)
                crowding += max(0, shared + gap)
            }
            return (overlap, worst, crowding, abs(y - preferred))
        }
        var best = candidates[0]
        var bestScore = score(best)
        for y in candidates.dropFirst() where y >= bottom && y <= top {
            let next = score(y)
            if next < bestScore {
                best = y
                bestScore = next
            }
        }
        return CGRect(x: x, y: best, width: width, height: height)
    }

    private static func usable(_ rect: CGRect) -> Bool {
        !rect.isEmpty && !rect.isInfinite && rect.minX.isFinite && rect.minY.isFinite &&
            rect.maxX.isFinite && rect.maxY.isFinite
    }
}
