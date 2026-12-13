@main
enum StageGroupingTests {
    typealias IDs = Set<UInt32>

    static func main() {
        preflight()
        preserveCurrentStage()
        sequentialJoins()
        fallback()
        interruptedJoins()
        print("StageGroupingTests passed")
    }

    static func preflight() {
        let selected: IDs = [1, 2, 3]
        func reject(_ groups: [IDs], _ failure: StageFailure) {
            let initial = StageSnapshot(visible: [1], groups: groups)
            let result = StageGrouping.join(
                selected: selected, initial: initial, read: { initial },
                add: { _ in preconditionFailure("Unsafe group was added") },
                shiftClick: { _ in preconditionFailure("Unsafe group was clicked") },
                wait: {}, cancelled: { false }
            )
            precondition(result == failure)
        }
        // Even a valid first group must stay untouched if another target is unsafe.
        reject([[2]], .unavailable)
        reject([[2], [2, 3]], .unavailable)
        reject([[2], [3, 99]], .mixedGroup)

        let initial = StageSnapshot(visible: [1], groups: [[2], [3]])
        let drifted = StageSnapshot(visible: [1], groups: [[2, 99], [3, 98]])
        let changed = StageGrouping.join(
            selected: selected, initial: initial, read: { drifted },
            add: { _ in preconditionFailure("Stale group was added") },
            shiftClick: { _ in preconditionFailure("Stale group was clicked") },
            wait: {}, cancelled: { false }
        )
        precondition(changed == .changed)
    }

    static func preserveCurrentStage() {
        // Both chosen windows are in the strip. Losing the unselected current
        // window is a stage switch, even if one requested window appeared.
        let initial = StageSnapshot(visible: [8], groups: [[2], [3]])
        var state = initial
        var attempts = 0
        let failure = StageGrouping.join(
            selected: [2, 3], initial: initial, retaining: [8], read: { state },
            add: { group in
                attempts += 1
                state = StageSnapshot(visible: group, groups: [[8]] + initial.groups.filter { $0 != group })
                return true
            },
            shiftClick: { _ in preconditionFailure("Stage changed") }, wait: {}, cancelled: { false }
        )
        precondition(attempts == 1 && failure != nil)
        let stale = StageGrouping.join(
            selected: [2, 3], initial: initial, retaining: [2], read: { initial },
            add: { _ in preconditionFailure("Current stage already changed") },
            shiftClick: { _ in preconditionFailure("Current stage already changed") }, wait: {}, cancelled: { false }
        )
        precondition(stale == .changed)
    }

    static func sequentialJoins() {
        // Both a single window and a group of two should join the existing stage.
        // The order in which independent groups are processed is immaterial.
        let selected: IDs = [1, 2, 3, 4, 5]
        let initial = StageSnapshot(visible: [1, 5], groups: [[2], [3, 4]])
        var current = initial
        var animation: [StageSnapshot?] = []
        var additions: [IDs] = []
        var stable = 0
        let result = StageGrouping.join(
            selected: selected, initial: initial,
            read: {
                let sample = animation.isEmpty ? current : animation.removeFirst()
                if sample?.visible == current.visible { stable += 1 } else { stable = 0 }
                return sample
            },
            add: { group in
                precondition(current.groups.contains(group))
                if !additions.isEmpty { precondition(stable >= 2) }
                additions.append(group)
                current = StageSnapshot(visible: current.visible.union(group),
                                        groups: current.groups.filter { $0 != group })
                stable = 0
                // A single apparently complete frame followed by a missing
                // snapshot must not suffice to move on to the next group.
                animation = [current, nil, StageSnapshot(visible: [], groups: [])]
                return true
            },
            shiftClick: { _ in preconditionFailure("Successful add must not trigger a click") },
            wait: {}, cancelled: { false }
        )
        precondition(result == nil && stable >= 2)
        precondition(current.visible == selected && current.groups.isEmpty)
        precondition(additions.count == 2 && Set(additions) == Set(initial.groups))
    }

    static func fallback() {
        let initial = StageSnapshot(visible: [1], groups: [[2]])
        let joined = StageSnapshot(visible: [1, 2], groups: [])
        func attempt(accepted: Bool, clickAllowed: Bool, takesEffect: Bool) -> StageFailure? {
            var current = initial
            var attempted = false
            var waited = false
            var clicked = false
            let result = StageGrouping.join(
                selected: [1, 2], initial: initial, read: { current },
                add: { group in
                    precondition(group == [2] && !attempted)
                    attempted = true
                    return accepted
                },
                shiftClick: { group in
                    precondition(group == [2] && attempted && !clicked)
                    if accepted { precondition(waited) }
                    clicked = true
                    if clickAllowed && takesEffect { current = joined }
                    return clickAllowed
                },
                wait: { if attempted { waited = true } }, cancelled: { false }
            )
            precondition(attempted && clicked)
            return result
        }
        precondition(attempt(accepted: false, clickAllowed: true, takesEffect: true) == nil)
        precondition(attempt(accepted: true, clickAllowed: true, takesEffect: true) == nil)
        precondition(attempt(accepted: false, clickAllowed: false, takesEffect: false) == .blocked)
        precondition(attempt(accepted: true, clickAllowed: true, takesEffect: false) == .timeout)

        // A refused add can still coincide with the sidebar being rearranged.
        var current = initial
        let drift = StageGrouping.join(
            selected: [1, 2], initial: initial, read: { current },
            add: { _ in
                current = StageSnapshot(visible: [1], groups: [[2, 99]])
                return false
            },
            shiftClick: { _ in preconditionFailure("Fallback did not revalidate the group") },
            wait: {}, cancelled: { false }
        )
        precondition(drift == .changed)
    }

    static func interruptedJoins() {
        let initial = StageSnapshot(visible: [1], groups: [[2], [3]])
        enum Interruption { case cancelledBefore, cancelledWhileWaiting, switchedStage, mixedGroup }
        for reason in [Interruption.cancelledBefore, .cancelledWhileWaiting, .switchedStage, .mixedGroup] {
            var current = initial
            var attempted = false
            var cancelled = reason == .cancelledBefore
            let result = StageGrouping.join(
                selected: [1, 2, 3], initial: initial, read: { current },
                add: { group in
                    precondition(!cancelled && !attempted && initial.groups.contains(group))
                    attempted = true
                    let others = initial.groups.filter { $0 != group }
                    switch reason {
                    case .switchedStage:
                        // The target became visible by itself, replacing the original window.
                        current = StageSnapshot(visible: group, groups: others + [[1]])
                    case .mixedGroup:
                        // The pending target picked up an unselected window during the wait.
                        current = StageSnapshot(visible: [1], groups: others + [group.union([99])])
                    case .cancelledBefore, .cancelledWhileWaiting:
                        break
                    }
                    return true
                },
                shiftClick: { _ in preconditionFailure("Interrupted join must not fall back to a click") },
                wait: { if attempted && reason == .cancelledWhileWaiting { cancelled = true } },
                cancelled: { cancelled }
            )
            precondition(attempted == (reason != .cancelledBefore))
            precondition(result == (cancelled ? .cancelled : .changed))
        }
    }
}
