import CoreGraphics

@main
enum WindowSelectionTests {
    static func main() {
        confirmationAndModeSwitches()
        visibleWindowsOnly()
        selectedTiling()
        print("WindowSelectionTests passed")
    }

    static func confirmationAndModeSwitches() {
        let a = CGRect(x: 0, y: 20, width: 320, height: 450)
        let b = CGRect(x: -800, y: -20, width: 720, height: 800)
        let windows = [(2, b), (3, a), (1, a)]
        var selection = WindowSelection<Int>()
        precondition(!selection.specific && !selection.pending && selection.selected.isEmpty)
        precondition(selection.allowed == nil && selection.canArrange)
        precondition(selection.filter(windows).map(\.0) == [2, 3, 1])

        selection.specific = true
        precondition(!selection.apply())
        precondition(selection.allowed == [] && !selection.canArrange)
        precondition(selection.filter(windows).isEmpty)
        selection.toggle(1)
        selection.toggle(2)
        precondition(selection.pending && selection.selected == [1, 2])
        precondition(selection.allowed == [] && !selection.canArrange)
        precondition(selection.filter(windows).isEmpty)

        // The all-windows mode bypasses pending edits without approving them.
        selection.specific = false
        precondition(selection.apply())
        precondition(selection.pending && selection.selected == [1, 2])
        precondition(selection.allowed == nil && selection.canArrange)
        precondition(selection.filter(windows).map(\.0) == [2, 3, 1])
        selection.specific = true
        precondition(selection.pending && !selection.canArrange)
        precondition(selection.apply())
        precondition(!selection.pending && selection.allowed == [1, 2] && selection.canArrange)
        // A partial stage join must keep the user's selection without
        // allowing an automatic pass until they explicitly retry.
        selection.requireRetry()
        precondition(selection.pending && selection.selected == [1, 2])
        precondition(!selection.canArrange && selection.filter(windows).isEmpty)
        precondition(selection.apply())
        let result = selection.filter(windows)
        precondition(result.map(\.0) == [2, 1] && result.map(\.1) == [b, a])

        selection.specific = false
        selection.specific = true
        precondition(!selection.pending && selection.allowed == [1, 2])
        selection.toggle(1)
        precondition(selection.pending && selection.allowed == [] && !selection.canArrange)
        precondition(selection.filter(windows).isEmpty)
        selection.toggle(2)
        precondition(selection.selected.isEmpty && !selection.apply() && !selection.canArrange)
    }

    static func visibleWindowsOnly() {
        var selection = WindowSelection<Int>()
        selection.specific = true
        selection.toggle(9) // Selected on a different Space, currently absent from the list.
        selection.toggle(1)
        precondition(selection.apply())
        selection.toggleAll([])
        precondition(!selection.pending && selection.allowed == [1, 9])
        selection.toggleAll([1, 2, 3])
        precondition(selection.pending && selection.selected == [1, 2, 3, 9])
        precondition(!selection.canArrange && selection.allowed == [])
        precondition(selection.apply())
        selection.toggleAll([3, 2, 1])
        precondition(selection.pending && selection.selected == [9])
        precondition(selection.apply() && selection.allowed == [9])
        selection.forget([1, 2])
        precondition(!selection.pending && selection.allowed == [9])
        selection.toggleAll([4, 5])
        selection.forget([4])
        precondition(selection.pending && selection.selected == [5, 9] && !selection.canArrange)
        precondition(selection.apply())
        selection.specific = false
        selection.forget([9])
        precondition(selection.allowed == nil && selection.canArrange)
        selection.specific = true
        precondition(!selection.pending && selection.allowed == [5])
        selection.forget([5])
        precondition(!selection.pending && selection.allowed == [] && !selection.canArrange)
    }

    static func selectedTiling() {
        struct ID: Hashable {
            let process: Int
            let window: Int
        }
        let editor = ID(process: 10, window: 1), sibling = ID(process: 10, window: 2)
        let browser = ID(process: 20, window: 1), notes = ID(process: 30, window: 1)
        let newEditor = ID(process: 10, window: 3)
        let main = CGRect(x: 0, y: 24, width: 1440, height: 852)
        let side = CGRect(x: -1200, y: -40, width: 1200, height: 900)
        let displays = [DisplayArea(id: 1, bounds: main, usable: main),
                        DisplayArea(id: 2, bounds: side, usable: side)]
        let settings = Arrangement(layout: .columns, gap: 8, mainRatio: 0.6)
        var windows = [(editor, main), (sibling, main), (browser, main), (notes, side)]
        var selection = WindowSelection<ID>()
        var plan = TilingPlan<ID>()
        func refresh() {
            plan.update(selection.filter(windows), displays: displays, settings: settings)
        }
        refresh()
        precondition(plan.groups.map(\.keys) == [[editor, sibling, browser], [notes]])
        selection.specific = true
        selection.toggleAll([editor, browser, notes])
        precondition(selection.apply())
        refresh()
        precondition(plan.groups.map(\.keys) == [[editor, browser], [notes]])
        precondition(!plan.swap(sibling, toward: .left))
        precondition(plan.swap(editor, toward: .right))
        let swapped = plan.groups
        precondition(swapped.map(\.keys) == [[browser, editor], [notes]])

        // A new window from an already selected application must stay out.
        windows.insert((newEditor, main), at: 0)
        refresh()
        precondition(plan.groups == swapped)
        windows.removeAll { $0.0 == editor }
        selection.forget([editor])
        precondition(selection.canArrange && !selection.pending)
        refresh()
        precondition(plan.groups.map(\.keys) == [[browser], [notes]])
        precondition(plan.groups[0].frames == [main.insetBy(dx: 8, dy: 8)])
        precondition(plan.groups[1] == swapped[1])
        selection.specific = false
        refresh()
        precondition(plan.groups.map(\.keys) == [[browser, newEditor, sibling], [notes]])
        selection.specific = true
        refresh()
        precondition(plan.groups.map(\.keys) == [[browser], [notes]])
    }
}
