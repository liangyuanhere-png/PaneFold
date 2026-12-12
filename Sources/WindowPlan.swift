import Foundation

struct DisplayArea: Equatable {
    let id: UInt32
    let bounds: CGRect
    let usable: CGRect

    // AppKit puts (0,0) at the lower left of the primary screen. AX uses its upper left.
    static func topLeft(_ rect: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static func owner(of rect: CGRect, on displays: [Self]) -> Self? {
        var largest: CGFloat = 0
        var best: Self?
        for display in displays {
            let intersection = display.bounds.intersection(rect)
            guard !intersection.isEmpty else { continue }
            let area = intersection.width * intersection.height
            if area > largest {
                largest = area
                best = display
            }
        }
        return best
    }
}

struct Arrangement: Equatable {
    var layout: TileLayout
    var gap: CGFloat
    var mainRatio: CGFloat
}

enum Direction: CaseIterable {
    case left, right, up, down

    func neighbor(of index: Int, in rects: [CGRect]) -> Int? {
        guard rects.indices.contains(index) else { return nil }
        let horizontal = self == .left || self == .right
        let positive = self == .right || self == .down
        let from = rects[index]
        var best: (index: Int, distance: CGFloat)?
        for (i, to) in rects.enumerated() where i != index {
            let dx = to.midX - from.midX
            let dy = to.midY - from.midY
            let forward = (horizontal ? dx : dy) * (positive ? 1 : -1)
            let cross = abs(horizontal ? dy : dx)
            let reach = horizontal ? from.height + to.height : from.width + to.width
            // A perpendicular line through the shared edge must intersect both tiles.
            guard forward > 0, cross < reach / 2 else { continue }
            let score = forward + cross * 0.5
            if best == nil || score < best!.distance { best = (i, score) }
        }
        return best?.index
    }
}

struct TilingPlan<Key: Hashable> {
    struct Group: Equatable {
        let display: DisplayArea
        var keys: [Key]
        let settings: Arrangement

        var frames: [CGRect] {
            TileGeometry.frames(in: display.usable, count: keys.count, layout: settings.layout,
                                gap: settings.gap, mainRatio: settings.mainRatio)
        }
    }

    private(set) var groups: [Group] = []

    // Keep the occupant of each slot stable when the system changes focus / z-order.
    // New windows are appended, disappeared windows leave no holes.
    mutating func update(_ candidates: [(Key, CGRect)], displays: [DisplayArea], settings: Arrangement) {
        var byDisplay: [UInt32: [Key]] = [:]
        for (key, frame) in candidates {
            if let owner = DisplayArea.owner(of: frame, on: displays) {
                byDisplay[owner.id, default: []].append(key)
            }
        }
        groups = displays.compactMap { display in
            guard let keys = byDisplay[display.id] else { return nil }
            let previous = groups.first { $0.display.id == display.id }?.keys ?? []
            let stable = previous.filter(keys.contains) + keys.filter { !previous.contains($0) }
            return Group(display: display, keys: stable, settings: settings)
        }
    }

    mutating func swap(_ key: Key, toward direction: Direction) -> Bool {
        for i in groups.indices {
            guard let src = groups[i].keys.firstIndex(of: key),
                  let dst = direction.neighbor(of: src, in: groups[i].frames) else { continue }
            groups[i].keys.swapAt(src, dst)
            return true
        }
        return false
    }
}
