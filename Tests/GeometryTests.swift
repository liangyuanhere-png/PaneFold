import CoreGraphics
import Foundation

@main
enum GeometryTests {
    static func main() {
        let screen = CGRect(x: -1600, y: 23, width: 1600, height: 900)
        let portrait = CGRect(x: 120, y: -1600, width: 900, height: 1600)
        func frames(_ layout: TileLayout, _ count: Int, in area: CGRect = screen,
                    gap: CGFloat = 10, ratio: CGFloat = 0.6) -> [CGRect] {
            TileGeometry.frames(in: area, count: count, layout: layout, gap: gap, mainRatio: ratio)
        }

        for layout in TileLayout.allCases {
            precondition(frames(layout, 0).isEmpty)
            precondition(frames(layout, -1).isEmpty)
            precondition(frames(layout, 1) == [screen.insetBy(dx: 10, dy: 10)])
            precondition(frames(layout, 2, in: .null).isEmpty)
            precondition(frames(layout, 2, in: .zero).isEmpty)
            precondition(frames(layout, 2, in: .infinite).isEmpty)
        }

        precondition(frames(.leftMain, 3) == [
            CGRect(x: -1590, y: 33, width: 942, height: 880),
            CGRect(x: -638, y: 33, width: 628, height: 435),
            CGRect(x: -638, y: 478, width: 628, height: 435)
        ])
        precondition(frames(.rightMain, 3) == [
            CGRect(x: -952, y: 33, width: 942, height: 880),
            CGRect(x: -1590, y: 33, width: 628, height: 435),
            CGRect(x: -1590, y: 478, width: 628, height: 435)
        ])
        precondition(frames(.grid, 2) == frames(.columns, 2))
        precondition(frames(.grid, 2, in: portrait) == frames(.rows, 2, in: portrait))
        precondition(frames(.grid, 3) == frames(.leftMain, 3, ratio: 0.5))
        precondition(frames(.grid, 3, in: portrait) == [
            CGRect(x: 130, y: -1590, width: 880, height: 785),
            CGRect(x: 130, y: -795, width: 435, height: 785),
            CGRect(x: 575, y: -795, width: 435, height: 785)
        ])
        precondition(frames(.grid, 4).allSatisfy { $0.size == CGSize(width: 785, height: 435) })
        precondition(frames(.grid, 6).allSatisfy { $0.size == CGSize(width: 520, height: 435) })
        precondition(frames(.leftMain, 2, ratio: 0.7)[0].width == 1099)
        precondition(frames(.leftMain, 2, ratio: .nan) == frames(.leftMain, 2))
        precondition(frames(.rows, 2, gap: -1) == frames(.rows, 2, gap: 0))
        precondition(frames(.columns, 3, gap: .infinity) == frames(.columns, 3, gap: 0))

        let fractional = CGRect(x: -52.25, y: 2.5, width: 1440.5, height: 812.25)
        let odd = CGRect(x: -52, y: 3, width: 1440, height: 811)
        let areaSet = [screen, portrait, odd, CGRect(x: 0, y: 0, width: 3441, height: 1441)]
        let gaps: [CGFloat] = [0, 1, 8, 16]
        for layout in TileLayout.allCases {
            precondition(frames(layout, 7, in: fractional) == frames(layout, 7, in: odd))
            for area in areaSet {
                for gap in gaps {
                    for count in 1...36 {
                        let tiles = frames(layout, count, in: area, gap: gap)
                        precondition(tiles.count == count)
                        checkCoverage(tiles, in: area, gap: gap)
                    }
                }
            }

            // Degenerate previews and extreme preferences must not create empty rectangles.
            let tiny = CGRect(x: 0, y: 0, width: 9, height: 6)
            for count in [1, 2, 5, 64] {
                let tiles = frames(layout, count, in: tiny, gap: 9999, ratio: -1)
                precondition(tiles.count == count)
                precondition(tiles.allSatisfy { !$0.isEmpty && tiny.contains($0) })
            }
        }
        print("GeometryTests passed")
    }

    static func checkCoverage(_ tiles: [CGRect], in area: CGRect, gap: CGFloat) {
        // Expand each window by half a gap on all sides. Together these rectangles
        // must exactly cover the area inside the remaining half-gap perimeter.
        let interior = area.insetBy(dx: gap / 2, dy: gap / 2)
        var covered: CGFloat = 0
        var expanded: [CGRect] = []
        for tile in tiles {
            precondition(!tile.isEmpty && tile.integral == tile)
            let cell = tile.insetBy(dx: -gap / 2, dy: -gap / 2)
            precondition(interior.contains(cell))
            precondition(expanded.allSatisfy { $0.intersection(cell).isEmpty })
            expanded.append(cell)
            covered += cell.width * cell.height
        }
        precondition(covered == interior.width * interior.height)
    }
}
