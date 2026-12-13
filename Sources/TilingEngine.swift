import AppKit

struct TilingRequest {
    struct Pick {
        let windows: Set<AXWindow>
        let current: Set<AXWindow>
        let staged: Bool
        let anchor: AXWindow?
        let names: [AXWindow: String]

        init(_ choices: [WindowChoice], front: pid_t? = nil) {
            windows = Set(choices.map(\.id))
            current = Set(choices.filter(\.isOnScreen).map(\.id))
            staged = choices.contains(where: \.isStaged)
            let foreground = choices.filter(\.isOnScreen)
            anchor = (foreground.first { $0.id.pid == front } ?? foreground.first)?.id
            // Keep titles scoped to the picker. An app name plus the position
            // in the selection is sufficient for an actionable failure.
            let counts = Dictionary(grouping: choices, by: \.appName)
            names = Dictionary(uniqueKeysWithValues: choices.enumerated().map { index, choice in
                let name = (counts[choice.appName]?.count ?? 0) > 1
                    ? "\(choice.appName)（第 \(index + 1) 项）" : choice.appName
                return (choice.id, name)
            })
        }
    }

    enum Action {
        case reconcile
        case arrange
        case restoreSelected(Pick)
        case swap(pid_t, Direction)
    }

    let pids: Set<pid_t>
    let selection: WindowSelection<AXWindow>
    let displays: [DisplayArea]
    let settings: Arrangement
    let automatic: Bool
    let action: Action
}

struct TilingReport: Error {
    let status: String
    var detail = ""
    var requiresRetry = false

    static var stale: Self {
        Self(status: "所选窗口已变化", detail: "请刷新窗口列表并核对勾选后重试。", requiresRetry: true)
    }

    static func stageFailure(_ error: StageFailure, name: String? = nil) -> Self {
        let subject = name.map { "「\($0)」" } ?? ""
        return Self(status: "台前调度未完成排列", detail: subject + error.detail, requiresRetry: true)
    }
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

    private typealias Candidates = [(AXWindow, CGRect)]

    // Never apply a one-window layout just because the other requested
    // windows are still animating, unavailable or beyond the recent strip.
    private func restore(_ pick: TilingRequest.Pick, for request: TilingRequest,
                         cancelled: () -> Bool) -> Result<Candidates, TilingReport> {
        let picked = pick.windows
        guard !picked.isEmpty, picked == request.selection.allowed,
              picked.allSatisfy({ request.pids.contains($0.pid) }) else { return .failure(.stale) }

        let waiting = WindowRestoration.request(
            picked, selection: request.selection, eligible: request.pids,
            hidden: { NSRunningApplication(processIdentifier: $0)?.isHidden == true },
            unhide: { NSRunningApplication(processIdentifier: $0)?.unhide() == true },
            cancelled: cancelled
        )
        // Dock animation, app unhiding and the return of editable AX frames
        // are asynchronous. Poll only on this serial worker.
        func visible(waitFor expected: Set<AXWindow>) -> Candidates {
            let deadline = ProcessInfo.processInfo.systemUptime + 1.6
            var result = Candidates()
            repeat {
                guard !cancelled() else { return [] }
                if let windows = AXWindow.visibleWindows(pids: request.pids, cancelled: cancelled) {
                    result = windows.filter { picked.contains($0.0) }
                    if expected.isSubset(of: result.map(\.0)) { break }
                }
                Thread.sleep(forTimeInterval: 0.08)
            } while ProcessInfo.processInfo.systemUptime < deadline
            return result
        }

        var candidates = visible(waitFor: waiting)
        let missing = picked.subtracting(candidates.map(\.0))
        guard !cancelled() else { return .failure(.stale) }
        let hasStrip = !missing.isEmpty && StageStrip.read(cancelled: cancelled)?.buttons.isEmpty == false
        if pick.staged || hasStrip {
            if let (failure, window) = StageStrip.join(pick, pids: request.pids,
                                                       screens: request.displays.map(\.bounds), cancelled: cancelled) {
                return .failure(.stageFailure(failure, name: window.flatMap { pick.names[$0] }))
            }
            candidates = visible(waitFor: picked)
        }
        let unavailable = picked.subtracting(candidates.map(\.0))
        guard unavailable.isEmpty else {
            let detail = unavailable.contains(where: { !$0.tileable })
                ? "请检查窗口是否已展开并允许移动和缩放，再点排列。"
                : "请将窗口放在同一桌面。使用台前调度时，请先让目标缩略图出现在侧边栏。"
            let names = unavailable.compactMap { pick.names[$0] }.sorted().joined(separator: "、")
            return .failure(TilingReport(status: "\(unavailable.count) 个窗口尚未就绪",
                                         detail: "「\(names)」" + detail, requiresRetry: true))
        }
        // Joining a stage often changes focus. Preserve the original main
        // window on the first arrangement, and prior tiling order thereafter.
        return .success(candidates.filter { pick.current.contains($0.0) } +
                        candidates.filter { !pick.current.contains($0.0) })
    }

    private func perform(_ request: TilingRequest, cancelled: () -> Bool) -> TilingReport? {
        guard AXIsProcessTrusted() else { return TilingReport(status: "等待辅助功能授权", requiresRetry: true) }
        let candidates: Candidates
        if case .restoreSelected(let pick) = request.action {
            switch restore(pick, for: request, cancelled: cancelled) {
            case .success(let windows): candidates = windows
            case .failure(let report): return report
            }
        } else {
            guard let visible = AXWindow.visibleWindows(pids: request.pids, cancelled: cancelled) else {
                return TilingReport(status: "暂时无法获取窗口", detail: "请稍后再试")
            }
            candidates = request.selection.filter(visible)
        }
        guard !cancelled() else { return nil }
        let old = plan.groups
        var next = plan
        next.update(candidates, displays: request.displays, settings: request.settings)
        if case .restoreSelected(let pick) = request.action, Set(next.groups.flatMap(\.keys)) != pick.windows {
            return .stale
        }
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
        var detail = ""
        if skipped > 0 {
            detail = "\(skipped) 个窗口无法调整到目标尺寸。"
            if request.settings.layout == .leftMain || request.settings.layout == .rightMain {
                detail += "可调整主窗比例或试试网格布局。"
            }
        }
        let status = total > 0 ? "已排列 \(total - skipped) 个窗口 · \(next.groups.count) 块屏幕"
            : (request.selection.specific ? "当前没有可排列的已选窗口" : "暂无可排列的窗口")
        return TilingReport(status: status, detail: detail)
    }
}
