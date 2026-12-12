import Foundation

protocol RestorableWindow: Hashable {
    var pid: pid_t { get }
    var isOrdinary: Bool { get }
    var isMinimized: Bool { get }
    func unminimize() -> Bool
}

enum WindowRestoration {
    // Only an explicit picker submission may reveal a hidden app or restore a
    // minimized window. Recheck identity and eligibility at the time of action.
    static func request<W: RestorableWindow>(
        _ requested: Set<W>, selection: WindowSelection<W>, eligible: Set<pid_t>,
        hidden: (pid_t) -> Bool, unhide: (pid_t) -> Bool, cancelled: () -> Bool
    ) -> Set<W> {
        guard let allowed = selection.allowed else { return [] }
        var revealed = [pid_t: Bool]()
        var waiting = Set<W>()
        for window in requested.intersection(allowed) {
            if cancelled() { break }
            let pid = window.pid
            guard eligible.contains(pid), window.isOrdinary, !cancelled() else { continue }
            if revealed[pid] == nil && hidden(pid) {
                guard !cancelled() else { break }
                revealed[pid] = unhide(pid)
            }
            if let success = revealed[pid] {
                guard success else { continue }
                waiting.insert(window)
            }
            if window.isMinimized && !cancelled() && window.unminimize() {
                waiting.insert(window)
            }
        }
        return waiting
    }
}
