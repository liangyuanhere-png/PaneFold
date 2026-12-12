import AppKit

struct TilingRequest {
    enum Action {
        case reconcile
        case arrange
        case restoreSelected(Set<AXWindow>)
        case swap(pid_t, Direction)
    }

    let pids: Set<pid_t>
    let selection: WindowSelection<AXWindow>
    let displays: [DisplayArea]
    let settings: Arrangement
    let automatic: Bool
    let action: Action
}

struct TilingReport {
    let status: String
    var detail = ""
}

// All accessibility traffic is serialized off the main thread. A pause cancels
// queued passes and prevents a running pass from starting another window move.
final class TilingEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "PaneFold.tiling", qos: .userInitiated)
    private let observers = WindowObservers()
    private var plan = TilingPlan<AXWindow>()
    private var previousFailures: [UInt32: Int] = [:]
    private var generation = Operation()

    @MainActor func stop() {
        generation.cancel()
        generation = Operation()
        queue.async { [self] in observers.watch([]) }
    }

    // This read-only pass is independent of automatic tiling. It also runs when
    // the user has paused tiling or is still editing an unconfirmed selection.
    @MainActor func inspect(pids: Set<pid_t>, hidden: Set<pid_t>, selected: Set<AXWindow>, ticket: Operation,
                            completion: @escaping @MainActor (WindowInventory?) -> Void) {
        queue.async {
            guard !ticket.isCancelled else { return }
            let inventory = WindowInventory.read(pids: pids, hidden: hidden, selected: selected, cancelled: { ticket.isCancelled })
            DispatchQueue.main.async {
                if !ticket.isCancelled { completion(inventory) }
            }
        }
    }

    @MainActor func run(_ request: TilingRequest, completion: @escaping @MainActor (TilingReport?) -> Void) {
        let ticket = generation
        queue.async { [self] in
            guard !ticket.isCancelled else { return }
            let result = perform(request, cancelled: { ticket.isCancelled })
            DispatchQueue.main.async {
                if !ticket.isCancelled { completion(result) }
            }
            if !ticket.isCancelled { observers.watch(request.automatic ? request.pids : []) }
        }
    }

    private func perform(_ request: TilingRequest, cancelled: () -> Bool) -> TilingReport? {
        guard AXIsProcessTrusted() else { return TilingReport(status: "等待辅助功能授权") }
        var requested: Set<AXWindow>?
        var waiting = Set<AXWindow>()
        if case .restoreSelected(let picked) = request.action {
            requested = picked
            waiting = WindowRestoration.request(
                picked, selection: request.selection, eligible: request.pids,
                hidden: { NSRunningApplication(processIdentifier: $0)?.isHidden == true },
                unhide: { NSRunningApplication(processIdentifier: $0)?.unhide() == true },
                cancelled: cancelled
            )
        }

        // Dock animation and app unhiding are asynchronous. Wait on this worker
        // only, never the main thread. Read fresh positions after restoration.
        let deadline = ProcessInfo.processInfo.systemUptime + 1.6
        var candidates: [(AXWindow, CGRect)] = []
        repeat {
            guard !cancelled() else { return nil }
            guard let visible = AXWindow.visibleWindows(pids: request.pids, cancelled: cancelled) else {
                return TilingReport(status: "暂时无法获取窗口", detail: "请稍后再试")
            }
            candidates = request.selection.filter(visible)
            if let requested { candidates.removeAll { !requested.contains($0.0) } }
            if waiting.isSubset(of: candidates.map(\.0)) { break }
            Thread.sleep(forTimeInterval: 0.08)
        } while ProcessInfo.processInfo.systemUptime < deadline
        guard !cancelled() else { return nil }
        let old = plan.groups
        var next = plan
        next.update(candidates, displays: request.displays, settings: request.settings)
        var force = false
        var swapped: Set<AXWindow> = []
        switch request.action {
        case .arrange, .restoreSelected:
            force = true
        case .swap(let pid, let direction):
            guard let key = AXWindow.focused(pid: pid),
                  next.groups.contains(where: { $0.keys.contains(key) }) else {
                return TilingReport(status: "当前窗口未参与排列")
            }
            let before = next.groups
            guard next.swap(key, toward: direction),
                  let i = next.groups.firstIndex(where: { $0.keys.contains(key) }) else {
                return TilingReport(status: "该方向没有相邻窗口")
            }
            let group = next.groups[i]
            let changed = group.keys.indices.filter { group.keys[$0] != before[i].keys[$0] }
            guard changed.count == 2 else { return nil }
            let a = changed[0], b = changed[1]
            let frames = group.frames
            guard placePair(group.keys[a], in: frames[a], group.keys[b], in: frames[b],
                            cancelled: cancelled) else {
                return TilingReport(status: "未能交换窗口", detail: "请检查窗口是否允许调整到目标尺寸。")
            }
            swapped = [group.keys[a], group.keys[b]]
        case .reconcile:
            if old == next.groups { return nil }
        }

        var failures: [UInt32: Int] = [:]
        var total = 0
        for group in next.groups {
            total += group.keys.count
            if !force, old.contains(group) {
                failures[group.display.id] = previousFailures[group.display.id]
                continue
            }
            var skipped = 0
            for (window, target) in zip(group.keys, group.frames) where !swapped.contains(window) {
                guard !cancelled() else { return nil }
                if !window.place(in: target) { skipped += 1 }
            }
            failures[group.display.id] = skipped
        }
        guard !cancelled() else { return nil }
        plan = next
        previousFailures = failures
        let skipped = failures.values.reduce(0, +)
        let missing = max(0, (requested?.count ?? total) - total)
        var notes = [String]()
        if missing > 0 { notes.append("\(missing) 个窗口未能恢复或排列，请检查所在桌面及窗口限制。") }
        if skipped > 0 { notes.append("\(skipped) 个窗口无法调整到目标尺寸。") }
        let status = total > 0 ? "已排列 \(total - skipped) 个窗口 · \(next.groups.count) 块屏幕"
            : (request.selection.specific ? "当前没有可排列的已选窗口" : "暂无可排列的窗口")
        return TilingReport(status: status, detail: notes.joined())
    }
}
