import Foundation

// A missing thumbnail may be outside Stage Manager's limited list of recent
// groups. Visit that exact window, then return to the original selected window.
// No thumbnail is clicked here. Normal group validation runs again afterwards.
enum StageRecovery {
    typealias ID = UInt32

    struct Failure: Error {
        let reason: StageFailure
        let number: ID?
        init(_ reason: StageFailure, _ number: ID? = nil) {
            self.reason = reason
            self.number = number
        }
    }

    static func retrieve(selected: Set<ID>, current: Set<ID>, anchor: ID?, initial: StageSnapshot,
                         read: () -> StageSnapshot?, canFocus: (ID) -> Bool, focus: (ID) -> Bool,
                         wait: () -> Void, cancelled: () -> Bool) -> Failure? {
        func missing(_ snapshot: StageSnapshot) -> Set<ID> {
            selected.subtracting(snapshot.visible).subtracting(snapshot.groups.flatMap { $0 })
        }
        func unsafeGroup(_ snapshot: StageSnapshot) -> Failure? {
            var known = snapshot.visible.intersection(selected)
            for group in snapshot.groups where !group.isDisjoint(with: selected) {
                let id = group.intersection(selected).min()
                if !group.isSubset(of: selected) { return Failure(.mixedGroup, id) }
                if !known.isDisjoint(with: group) { return Failure(.changed, id) }
                known.formUnion(group)
            }
            return nil
        }
        let absent = missing(initial)
        guard let first = absent.min() else { return nil }
        guard !cancelled() else { return Failure(.cancelled) }
        guard !initial.groups.isEmpty else { return Failure(.notRecent, first) }
        guard let anchor, current.contains(anchor), selected.contains(anchor),
              current.isSubset(of: initial.visible) else { return Failure(.noAnchor, first) }
        if let problem = unsafeGroup(initial) { return problem }
        for number in absent.union([anchor]).sorted() {
            guard !cancelled() else { return Failure(.cancelled) }
            guard canFocus(number) else { return Failure(.unverifiedSpace, number) }
        }

        func settle(_ id: ID, retaining: Set<ID>) -> StageSnapshot? {
            let required = retaining.union([id])
            var previous: StageSnapshot?
            for _ in 0..<22 {
                guard !cancelled() else { return nil }
                wait()
                guard !cancelled() else { return nil }
                guard let snapshot = read(), required.isSubset(of: snapshot.visible),
                      snapshot.groups.allSatisfy({ $0.isDisjoint(with: required) }) else {
                    previous = nil
                    continue
                }
                if previous?.groups == snapshot.groups { return snapshot }
                previous = snapshot
            }
            return nil
        }

        var visited = Set<ID>()
        while !cancelled() {
            guard let before = read(), current.isSubset(of: before.visible) else { return Failure(.changed) }
            if let problem = unsafeGroup(before) { return problem }
            guard let target = missing(before).min() else { return nil }
            // A new recent group can evict another selected one. Try each
            // checked window at most once and never cycle through the strip.
            guard visited.insert(target).inserted else { return Failure(.notRecent, target) }
            guard !before.groups.isEmpty, canFocus(anchor), canFocus(target) else {
                return Failure(.unverifiedSpace, target)
            }
            guard !cancelled(), focus(target) else { return Failure(.focusFailed, target) }
            let found = settle(target, retaining: []) != nil
            guard !cancelled() else { return Failure(.cancelled) }
            if !found, read()?.visible.contains(anchor) == true { return Failure(.focusFailed, target) }
            guard canFocus(anchor), !cancelled(), focus(anchor),
                  let returned = settle(anchor, retaining: current) else {
                return Failure(.returnFailed, anchor)
            }
            guard found else { return Failure(.focusFailed, target) }
            guard !missing(returned).contains(target) else { return Failure(.notRecent, target) }
        }
        return Failure(.cancelled)
    }
}
