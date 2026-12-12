import CoreGraphics

@main
enum CardGeometryTests {
    static func main() {
        let area = CGRect(x: -1600, y: -900, width: 1440, height: 800)
        let centered = CardGeometry.fit(.zero, in: area)
        precondition(centered.size == CGSize(width: 365, height: 320))
        precondition(centered.midX == area.midX && centered.midY == area.midY)
        precondition(CardGeometry.fit(centered, in: area) == centered)
        precondition(CardGeometry.fit(.null, in: area) == centered)
        let small = CGRect(x: -2000, y: 200, width: 140, height: 80)
        precondition(CardGeometry.fit(small, in: area) ==
                     CGRect(x: -1600, y: -315, width: 290, height: 215))
        let large = CGRect(x: -100, y: -950, width: 2400, height: 920)
        precondition(CardGeometry.fit(large, in: area) == area)
        let tiny = CGRect(x: 20, y: -10, width: 24, height: 50)
        precondition(CardGeometry.fit(.zero, in: tiny) == tiny)
        precondition(CardGeometry.fit(centered, in: .zero) == .zero)

        func edge(_ x: CGFloat) -> String? {
            let frame = CGRect(x: x, y: centered.minY, width: 320, height: 215)
            return CardGeometry.dockEdge(for: frame, in: area)
        }
        precondition(edge(area.minX + 12) == "left")
        precondition(edge(area.minX - 12) == "left")
        precondition(edge(area.minX + 12.5) == nil)
        precondition(edge(area.maxX - 320 - 12) == "right")
        precondition(edge(area.maxX - 320 + 12) == "right")
        precondition(edge(area.maxX - 320 - 13) == nil)
        precondition(CardGeometry.dockEdge(for: centered, in: area) == nil)
        precondition(CardGeometry.dockEdge(for: .zero, in: area) == nil)
        precondition(CardGeometry.dockEdge(for: area.offsetBy(dx: 0, dy: 1000), in: area) == nil)

        let left = CardGeometry.tab(for: centered, edge: "left", in: area, occupied: [])
        let right = CardGeometry.tab(for: centered, edge: "right", in: area, occupied: [left])
        precondition(left.size == CGSize(width: 26, height: 68) && right.size == left.size)
        precondition(left.minX == area.minX + 3 && right.maxX == area.maxX - 3)
        precondition(left.midY == centered.midY && right.midY == centered.midY)
        precondition(CardGeometry.tab(for: small, edge: "right", in: area, occupied: []).maxY == area.maxY)
        precondition(CardGeometry.tab(for: centered, edge: "left", in: tiny, occupied: []) == tiny)

        // Ten cards dropped at the same height must fan out on the chosen edge.
        var occupied = [right, left]
        for _ in 1..<10 {
            let tab = CardGeometry.tab(for: centered, edge: "left", in: area, occupied: occupied)
            precondition(area.contains(tab) && tab.minX == left.minX)
            precondition(occupied.allSatisfy { $0.intersection(tab).isEmpty })
            occupied.append(tab)
        }
        // Two slots fit exactly when the gap is removed. A third must stay visible.
        let narrow = CGRect(x: -700, y: 16, width: 400, height: 136)
        let first = CardGeometry.tab(for: centered, edge: "left", in: narrow, occupied: [])
        let second = CardGeometry.tab(for: centered, edge: "left", in: narrow, occupied: [first])
        precondition(first.intersection(second).isEmpty)
        let third = CardGeometry.tab(for: centered, edge: "left", in: narrow, occupied: [first, second])
        precondition(narrow.contains(third) && third.size == first.size)
        precondition(third != first && third != second)
        print("CardGeometryTests passed")
    }
}
