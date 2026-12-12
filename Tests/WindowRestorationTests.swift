import Foundation

private final class SampleWindow: RestorableWindow {
    static func == (lhs: SampleWindow, rhs: SampleWindow) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    let pid: pid_t
    var isMinimized: Bool
    var isOrdinary = true
    var acceptsRestore = true
    var attempts = 0

    init(_ pid: pid_t, minimized: Bool = true) {
        self.pid = pid
        isMinimized = minimized
    }

    func unminimize() -> Bool {
        attempts += 1
        if acceptsRestore { isMinimized = false }
        return acceptsRestore
    }
}

@main
enum WindowRestorationTests {
    static func main() {
        let one = SampleWindow(10), untouched = SampleWindow(10)
        let hidden = SampleWindow(20, minimized: false), both = SampleWindow(20)
        let fullscreen = SampleWindow(30), excluded = SampleWindow(40), refused = SampleWindow(50)
        fullscreen.isOrdinary = false
        refused.acceptsRestore = false
        let hiddenFailure = SampleWindow(60), stale = SampleWindow(70)
        let requested: Set = [one, untouched, hidden, both, fullscreen, excluded, refused, hiddenFailure]
        var selection = WindowSelection<SampleWindow>()
        var revealed = [pid_t: Int]()
        func restore(cancelled: Bool = false) -> Set<SampleWindow> {
            WindowRestoration.request(requested, selection: selection, eligible: [10, 20, 30, 50, 60, 70],
                hidden: { [20, 30, 40, 60].contains($0) },
                unhide: { revealed[$0, default: 0] += 1; return $0 != 60 },
                cancelled: { cancelled })
        }

        // All mode, an unconfirmed change and a cancelled request never reveal anything.
        precondition(restore().isEmpty)
        selection.specific = true
        selection.toggleAll([one, hidden, both, fullscreen, excluded, refused, hiddenFailure, stale])
        precondition(restore().isEmpty)
        precondition(selection.apply())
        precondition(restore(cancelled: true).isEmpty && revealed.isEmpty)
        precondition(requested.allSatisfy { $0.attempts == 0 })

        precondition(restore() == [one, hidden, both])
        precondition(revealed == [20: 1, 60: 1])
        precondition(one.attempts == 1 && both.attempts == 1 && hidden.attempts == 0)
        precondition(!one.isMinimized && !both.isMinimized)
        precondition(refused.isMinimized && refused.attempts == 1)
        for ignored in [untouched, excluded, fullscreen, hiddenFailure, stale] {
            precondition(ignored.attempts == 0 && ignored.isMinimized)
        }
        print("WindowRestorationTests passed")
    }
}
