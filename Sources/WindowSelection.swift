import CoreGraphics

// Session-only membership follows individual windows, even if a window changes
// its title or another window from the same application becomes frontmost.
struct WindowSelection<Key: Hashable> {
    var specific = false
    private(set) var selected = Set<Key>()
    private(set) var pending = false

    // nil means unrestricted. An empty set must never fall back to all windows.
    var allowed: Set<Key>? {
        guard specific else { return nil }
        return pending ? [] : selected
    }

    var canArrange: Bool { allowed?.isEmpty != true }

    mutating func toggle(_ key: Key) {
        if !selected.insert(key).inserted { selected.remove(key) }
        pending = true
    }

    mutating func toggleAll(_ visible: [Key]) {
        guard !visible.isEmpty else { return }
        if visible.allSatisfy(selected.contains) {
            selected.subtract(visible)
        } else {
            selected.formUnion(visible)
        }
        pending = true
    }

    mutating func apply() -> Bool {
        guard specific else { return true }
        guard !selected.isEmpty else { return false }
        pending = false
        return true
    }

    // A failed stage join must not be followed by an automatic pass that
    // expands just the visible subset. Preserve the checks for a manual retry.
    mutating func requireRetry() {
        if specific && !selected.isEmpty { pending = true }
    }

    mutating func forget(_ removed: Set<Key>) {
        selected.subtract(removed)
        if selected.isEmpty { pending = false }
    }

    func filter(_ windows: [(Key, CGRect)]) -> [(Key, CGRect)] {
        guard let allowed else { return windows }
        return windows.filter { allowed.contains($0.0) }
    }
}

extension WindowSelection: Sendable where Key: Sendable {}
