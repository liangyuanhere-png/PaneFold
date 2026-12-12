import Foundation

@main
enum WindowPlanTests {
    static let primary = DisplayArea(
        id: 1, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900),
        usable: CGRect(x: 0, y: 24, width: 1440, height: 816)
    )
    static let left = DisplayArea(
        id: 2, bounds: CGRect(x: -1600, y: -100, width: 1600, height: 1000),
        usable: CGRect(x: -1600, y: -76, width: 1600, height: 976)
    )
    static let settings = Arrangement(layout: .grid, gap: 8, mainRatio: 0.6)

    static func main() {
        displays()
        reflow()
        swaps()
        placement()
        print("WindowPlanTests passed")
    }

    static func displays() {
        func convert(_ rect: CGRect) -> CGRect {
            DisplayArea.topLeft(rect, primaryTop: primary.bounds.height)
        }
        precondition(convert(CGRect(x: 0, y: 60, width: 1440, height: 816)) == primary.usable)
        precondition(convert(CGRect(x: -1600, y: 0, width: 1600, height: 976)) == left.usable)
        precondition(convert(CGRect(x: 50, y: 900, width: 900, height: 1600)) ==
                     CGRect(x: 50, y: -1600, width: 900, height: 1600))
        precondition(convert(CGRect(x: 0, y: -720, width: 1280, height: 720)).minY == 900)

        let displays = [primary, left]
        let crossing = CGRect(x: -300, y: 100, width: 400, height: 300)
        precondition(DisplayArea.owner(of: crossing, on: displays) == left)
        precondition(DisplayArea.owner(of: crossing.offsetBy(dx: 200, dy: 0), on: displays) == primary)
        precondition(DisplayArea.owner(of: crossing.offsetBy(dx: 100, dy: 0), on: displays) == primary)
        precondition(DisplayArea.owner(of: crossing.offsetBy(dx: 0, dy: 800), on: displays) == nil)
        precondition(DisplayArea.owner(of: crossing, on: []) == nil)
    }

    static func reflow() {
        var plan = TilingPlan<String>()
        let a = ("A", primary.usable), b = ("B", primary.usable), c = ("C", primary.usable)
        let d = ("D", left.usable), e = ("E", primary.usable)
        let offscreen = ("hidden", CGRect(x: 2000, y: 0, width: 500, height: 500))
        plan.update([a, d, b, offscreen, c], displays: [primary, left], settings: settings)
        precondition(plan.groups.map(\.keys) == [["A", "B", "C"], ["D"]])
        precondition(plan.groups[1].frames == [left.usable.insetBy(dx: 8, dy: 8)])
        let initial = plan.groups
        plan.update([c, b, d, a], displays: [primary, left], settings: settings)
        precondition(plan.groups == initial)

        // Remove the middle window, then open a new frontmost one.
        plan.update([c, a, d], displays: [primary, left], settings: settings)
        precondition(plan.groups[0].keys == ["A", "C"])
        precondition(plan.groups[0].frames.count == 2)
        precondition(plan.groups[0].frames.allSatisfy { $0.height == primary.usable.height - 16 })
        plan.update([e, d, c, a], displays: [left, primary], settings: settings)
        precondition(plan.groups.map(\.keys) == [["D"], ["A", "C", "E"]])

        // Moving to the other display appends there and frees the old slot.
        let rows = Arrangement(layout: .rows, gap: 0, mainRatio: 0.5)
        plan.update([("C", left.usable), e, d, a], displays: [primary, left], settings: rows)
        precondition(plan.groups.map(\.keys) == [["A", "E"], ["D", "C"]])
        for group in plan.groups {
            precondition(group.frames.allSatisfy { $0.width == group.display.usable.width })
        }
        plan.update([a, d], displays: [primary], settings: rows)
        precondition(plan.groups.map(\.keys) == [["A"]])
        precondition(plan.groups[0].frames == [primary.usable])
        plan.update([], displays: [primary], settings: rows)
        precondition(plan.groups.isEmpty)
    }

    static func swaps() {
        var plan = TilingPlan<Int>()
        let windows = (1...4).map { ($0, primary.usable) } + [(5, left.usable)]
        plan.update(windows, displays: [primary, left], settings: settings)
        let before = plan.groups
        precondition(!plan.swap(1, toward: .left))
        precondition(!plan.swap(1, toward: .up))
        precondition(!plan.swap(5, toward: .right))
        precondition(!plan.swap(99, toward: .down))
        precondition(plan.groups == before)

        for (direction, expected) in [(Direction.right, [2, 1, 3, 4]), (.down, [2, 4, 3, 1]),
                                      (.left, [2, 4, 1, 3]), (.up, [1, 4, 2, 3])] {
            precondition(plan.swap(1, toward: direction))
            plan.update(windows, displays: [primary, left], settings: settings)
            precondition(plan.groups[0].keys == expected)
            precondition(plan.groups[1] == before[1])
        }
        let side = Arrangement(layout: .rightMain, gap: 8, mainRatio: 0.6)
        plan.update(windows, displays: [primary], settings: side)
        precondition(plan.swap(1, toward: .left))
        precondition(plan.groups[0].keys == [2, 4, 1, 3])
        precondition(plan.swap(1, toward: .right))
        precondition(plan.groups[0].keys == [1, 4, 2, 3])
    }

    static func placement() {
        let original = CGRect(x: 80, y: 40, width: 900, height: 670)
        let target = CGRect(x: -1592, y: -68, width: 480, height: 720)
        let window = MockWindow(original)
        precondition(window.place(in: target))
        precondition(window.currentFrame == target && window.resizes == 1 && window.moves == 1)
        precondition(window.place(in: target.offsetBy(dx: 1, dy: -1)))
        precondition(window.resizes == 1 && window.moves == 1)
        precondition(window.place(in: target.offsetBy(dx: 10, dy: 10)))
        precondition(window.resizes == 1 && window.moves == 2)

        let constrained = MockWindow(original, .constrainedUntilMoved)
        precondition(constrained.place(in: target))
        precondition(constrained.currentFrame == target && constrained.resizes == 2)
        for behavior in [MockWindow.Behavior.minimumWidth, .refuseMove, .refuseResize] {
            let blocked = MockWindow(original, behavior)
            precondition(!blocked.place(in: target))
            precondition(blocked.currentFrame == original)
            precondition(blocked.resizes <= 3 && blocked.moves <= 3)
        }
        let first = MockWindow(target)
        let second = MockWindow(original, .minimumWidth)
        precondition(!placePair(first, in: original, second, in: target, cancelled: { false }))
        precondition(first.currentFrame == target && second.currentFrame == original)
        let regular = MockWindow(original)
        precondition(!placePair(first, in: original, regular, in: target, cancelled: { first.currentFrame == original }))
        precondition(first.currentFrame == target && regular.currentFrame == original)
        precondition(placePair(first, in: original, regular, in: target, cancelled: { false }))
        precondition(first.currentFrame == original && regular.currentFrame == target)

        let gone = MockWindow(nil)
        precondition(!gone.place(in: target))
        precondition(gone.resizes == 0 && gone.moves == 0)
    }
}

private final class MockWindow: MovableWindow {
    enum Behavior { case normal, constrainedUntilMoved, minimumWidth, refuseMove, refuseResize }
    private let behavior: Behavior
    var currentFrame: CGRect?
    var resizes = 0
    var moves = 0

    init(_ frame: CGRect?, _ behavior: Behavior = .normal) {
        currentFrame = frame
        self.behavior = behavior
    }

    func setOrigin(_ point: CGPoint) -> Bool {
        moves += 1
        guard behavior != .refuseMove else { return false }
        currentFrame?.origin = point
        return true
    }

    func setSize(_ size: CGSize) -> Bool {
        resizes += 1
        guard behavior != .refuseResize else { return false }
        currentFrame?.size = size
        if behavior == .minimumWidth || (behavior == .constrainedUntilMoved && moves == 0) {
            currentFrame?.size.width = max(600, size.width)
        }
        return true
    }
}
