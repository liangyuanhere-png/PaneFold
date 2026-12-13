import Foundation

struct StageSnapshot {
    // The current stage is the on-screen set minus the strip, even while a
    // thumbnail is animating and WindowServer still lists the underlying window.
    let visible: Set<UInt32>
    let groups: [Set<UInt32>]
}

enum StageFailure: Error {
    case unavailable, mixedGroup, changed, blocked, timeout, cancelled

    case noAnchor, unverifiedSpace, otherSpace, focusFailed, returnFailed, notRecent

    var detail: String {
        switch self {
        case .noAnchor: return "请把要作主窗的已选窗口切到前台，再点排列。"
        case .unverifiedSpace: return "无法核实同一桌面。请先切到此窗口，再切回主窗并刷新。"
        case .otherSpace: return "窗口位于其他桌面。请手动移到主窗所在的桌面，再点排列。"
        case .focusFailed: return "未能调出这个窗口。请先打开它，再切回主窗并刷新。"
        case .returnFailed: return "未能确认原窗口组。请切回主窗并刷新后重试。"
        case .notRecent: return "侧边栏未列出此窗口。请先打开它，再切回主窗并刷新。"
        case .unavailable: return "无法确认全部窗口。请把目标缩略图拖到当前桌面后重试。"
        case .mixedGroup: return "缩略图中有未选窗口。请先单独拖出要排列的窗口。"
        case .changed: return "窗口组发生变化，已停止。请刷新列表后重试。"
        case .blocked: return "请露出台前调度侧边栏，或把目标缩略图拖入当前组后重试。"
        case .timeout: return "窗口未能同时展开。请将剩余缩略图拖入当前组后重试。"
        case .cancelled: return "已取消排列"
        }
    }
}

enum StageGrouping {
    typealias Group = Set<UInt32>

    // Only the explicit picker action may reach this routine. Preflight the
    // entire selection before touching even the first thumbnail. Each action
    // operates on a whole group, never a single window inside a mixed group.
    static func join(selected: Group, initial: StageSnapshot, retaining: Group = [],
                     read: () -> StageSnapshot?,
                     add: (Group) -> Bool, shiftClick: (Group) -> Bool, wait: () -> Void,
                     cancelled: () -> Bool) -> StageFailure? {
        guard !selected.isEmpty, retaining.isSubset(of: initial.visible) else { return .changed }
        var current = selected.intersection(initial.visible)
        let targets = initial.groups.filter { !$0.isDisjoint(with: selected) }
        var known = current
        for group in targets {
            guard group.isSubset(of: selected) else { return .mixedGroup }
            guard known.isDisjoint(with: group) else { return .unavailable }
            known.formUnion(group)
        }
        guard known == selected else { return .unavailable }

        // Re-read after every animation. A stale AX handle or strip position
        // cannot identify a thumbnail once the preceding item has disappeared.
        func unchanged(_ pending: ArraySlice<Group>) -> Bool {
            guard !cancelled(), let snapshot = read(), retaining.isSubset(of: snapshot.visible),
                  snapshot.visible.intersection(selected) == current else { return false }
            let groups = snapshot.groups.filter { !$0.isDisjoint(with: selected) }
            return pending.count == groups.count && Set(pending) == Set(groups)
        }

        func joined(_ group: Group) -> Bool {
            let expected = current.union(group).union(retaining)
            var stable = false
            for _ in 0..<16 {
                guard !cancelled() else { return false }
                wait()
                guard !cancelled() else { return false }
                guard let next = read(), expected.isSubset(of: next.visible),
                      next.groups.allSatisfy({ $0.isDisjoint(with: expected) }) else {
                    stable = false
                    continue
                }
                if stable { return true }
                stable = true
            }
            return false
        }

        for (index, target) in targets.enumerated() {
            let pending = targets[index...]
            guard unchanged(pending), !cancelled() else { return cancelled() ? .cancelled : .changed }
            // AX may return success without changing the group. A fallback is
            // safe only while *all* pending IDs still match the same groups.
            if !add(target) || !joined(target) {
                guard unchanged(pending), !cancelled() else { return cancelled() ? .cancelled : .changed }
                guard shiftClick(target) else { return .blocked }
                guard joined(target) else { return cancelled() ? .cancelled : .timeout }
            }
            current.formUnion(target)
        }
        return cancelled() ? .cancelled : nil
    }
}
