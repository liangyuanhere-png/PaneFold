import AppKit

struct TilingRequest {
    enum Action {
        case reconcile
        case arrange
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
    @MainActor func inspect(pids: Set<pid_t>, selected: Set<AXWindow>, ticket: Operation,
                            completion: @escaping @MainActor (WindowInventory?) -> Void) {
        queue.async {
            guard !ticket.isCancelled else { return }
            let inventory = WindowInventory.read(pids: pids, selected: selected, cancelled: { ticket.isCancelled })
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
            if !ticket.isCancelled { observers.watch(request.automatic ? request.pids : []) }
            DispatchQueue.main.async {
                if !ticket.isCancelled { completion(result) }
            }
        }
    }

    private func perform(_ request: TilingRequest, cancelled: () -> Bool) -> TilingReport? {
        guard AXIsProcessTrusted() else { return TilingReport(status: "等待辅助功能授权") }
        guard let candidates = AXWindow.visibleWindows(pids: request.pids, cancelled: cancelled) else {
            return TilingReport(status: "暂时无法获取窗口", detail: "请稍后再试")
        }
        let old = plan.groups
        var next = plan
        next.update(request.selection.filter(candidates), displays: request.displays, settings: request.settings)
        var force = false
        var swapped: Set<AXWindow> = []
        switch request.action {
        case .arrange:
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
        if total == 0 {
            return TilingReport(status: request.selection.specific ? "当前没有可排列的已选窗口" : "暂无可排列的窗口")
        }
        return TilingReport(status: "已排列 \(total - skipped) 个窗口 · \(next.groups.count) 块屏幕",
                            detail: skipped == 0 ? "" : "\(skipped) 个窗口未能按指定尺寸排列")
    }
}
