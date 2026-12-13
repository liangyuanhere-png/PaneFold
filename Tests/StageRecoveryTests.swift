@main
enum StageRecoveryTests {
    typealias IDs = Set<UInt32>

    // Window 1 is in front. Window 2 and an unrelated window 99 are in
    // the recent strip. Windows 3 and 4 have fallen out of that list.
    static let initial = StageSnapshot(visible: [1], groups: [[2], [99]])

    static func main() {
        preflight()
        recoverAndJoin()
        let recovered = simulate(.normal)
        precondition(recovered.success && recovered.calls == [3, 1])

        let multiple = simulate(.normal, selected: [1, 2, 3, 4])
        let overflow = multiple.calls.filter { $0 != 1 }
        precondition(multiple.success && multiple.calls.last == 1)
        precondition(overflow.count == 2 && Set(overflow) == [3, 4])

        let missing = simulate(.notIndexed)
        precondition(!missing.success && missing.calls == [3, 1])
        for mode in [Mode.cancelWhileWaiting, .timeout, .refused] {
            let interrupted = simulate(mode)
            precondition(!interrupted.success && interrupted.calls.first == 3)
        }
        print("StageRecoveryTests passed")
    }

    static func recoverAndJoin() {
        let selected: IDs = [1, 2, 3]
        var stage = initial
        var visits = [UInt32]()
        let failure = StageRecovery.retrieve(
            selected: selected, current: [1], anchor: 1, initial: stage,
            read: { stage }, canFocus: { [1, 3].contains($0) },
            focus: { id in
                visits.append(id)
                stage = id == 3 ? StageSnapshot(visible: [3], groups: [[1], [2], [99]]) :
                                  StageSnapshot(visible: [1], groups: [[3], [2], [99]])
                return true
            }, wait: {}, cancelled: { false })
        precondition(failure == nil && visits == [3, 1])
        var additions = [IDs]()
        let result = StageGrouping.join(
            selected: selected, initial: stage, retaining: [1], read: { stage },
            add: { group in
                additions.append(group)
                stage = StageSnapshot(visible: stage.visible.union(group), groups: stage.groups.filter { $0 != group })
                return true
            }, shiftClick: { _ in preconditionFailure("Unexpected Shift click") }, wait: {}, cancelled: { false })
        precondition(result == nil && stage.visible == selected && stage.groups == [[99]])
        precondition(additions == [[3], [2]])
    }

    static func preflight() {
        func untouched(_ snapshot: StageSnapshot = initial, selected: IDs = [1, 2, 3],
                       current: IDs = [1], anchor: UInt32? = 1, sameSpace: IDs = [1, 3],
                       cancelled: Bool = false) -> Bool {
            StageRecovery.retrieve(
                selected: selected, current: current, anchor: anchor, initial: snapshot,
                read: { snapshot }, canFocus: { sameSpace.contains($0) },
                focus: { _ in preconditionFailure("Unexpected focus during preflight") },
                wait: {}, cancelled: { cancelled }
            ) == nil
        }

        // All targets can already be accounted for without activating anything.
        precondition(untouched(selected: [1, 2]))
        precondition(untouched(StageSnapshot(visible: [1], groups: [[3], [2], [99]])))
        precondition(untouched(StageSnapshot(visible: [1, 3], groups: [[2], [99]]), current: [1, 3]))

        // Both the return window and *every* missing target need positive Space evidence.
        precondition(!untouched(sameSpace: [1]))
        precondition(!untouched(sameSpace: [3]))
        precondition(!untouched(selected: [1, 2, 3, 4], sameSpace: [1, 3]))
        precondition(!untouched(anchor: nil))
        precondition(!untouched(StageSnapshot(visible: [99], groups: [[2]]),
                                selected: [2, 3], current: [], anchor: 99, sameSpace: [3, 99]))
        precondition(!untouched(StageSnapshot(visible: [1], groups: [[2, 99]])))
        precondition(!untouched(cancelled: true))
    }

    enum Mode { case normal, notIndexed, cancelWhileWaiting, timeout, refused }

    static func simulate(_ mode: Mode, selected: IDs = [1, 2, 3]) -> (success: Bool, calls: [UInt32]) {
        var snapshot = initial
        var pending: StageSnapshot?
        var stale = false
        var cancelled = false
        var calls = [UInt32]()
        let focusable = selected.subtracting([2])
        let result = StageRecovery.retrieve(
            selected: selected, current: [1], anchor: 1, initial: initial,
            read: {
                // The first read after a focus request still describes the old stage.
                if stale {
                    stale = false
                } else if let next = pending {
                    snapshot = next
                    pending = nil
                }
                return snapshot
            },
            canFocus: { focusable.contains($0) },
            focus: { id in
                precondition(focusable.contains(id))
                if mode == .normal { precondition(pending == nil) }
                calls.append(id)
                if mode == .refused { return false }
                if mode != .timeout {
                    var groups = snapshot.groups.filter { !$0.contains(id) }
                    if mode != .notIndexed || !snapshot.visible.contains(3) {
                        groups.insert(snapshot.visible, at: 0)
                    }
                    pending = StageSnapshot(visible: [id], groups: groups)
                    stale = true
                }
                return true
            },
            wait: {
                if mode == .cancelWhileWaiting && !calls.isEmpty { cancelled = true }
            },
            cancelled: { cancelled }
        )
        if result == nil {
            precondition(snapshot.visible == [1] && pending == nil)
            let known = snapshot.visible.union(snapshot.groups.flatMap { $0 })
            precondition(selected.isSubset(of: known))
        }
        return (result == nil, calls)
    }
}
