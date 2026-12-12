import Foundation

protocol MovableWindow {
    var currentFrame: CGRect? { get }
    func setOrigin(_ point: CGPoint) -> Bool
    func setSize(_ size: CGSize) -> Bool
}

extension CGRect {
    func matches(_ other: CGRect, tolerance: CGFloat = 1) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance &&
        abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}

extension MovableWindow {
    // Some applications enforce a minimum size or a fixed aspect ratio even when
    // AXSize is settable. Never keep issuing the same resize request in a loop.
    func place(in target: CGRect) -> Bool {
        guard let original = currentFrame else { return false }
        if original.matches(target) { return true }
        if original.size != target.size && !setSize(target.size) { return false }
        // Setting size before moving helps when moving a large window near the edge.
        if setOrigin(target.origin) {
            if let result = currentFrame, result.matches(target) { return true }
            // macOS may have constrained the first resize to the previous location.
            if setSize(target.size), let result = currentFrame, result.matches(target) { return true }
        }
        // Best effort rollback when an application refused the requested frame.
        _ = setOrigin(original.origin)
        _ = setSize(original.size)
        _ = setOrigin(original.origin)
        return false
    }
}

// A failed swap must not leave the first window covering its neighbor.
func placePair<Window: MovableWindow>(_ first: Window, in a: CGRect, _ second: Window, in b: CGRect,
                                      cancelled: () -> Bool) -> Bool {
    guard !cancelled(), let original = first.currentFrame, second.currentFrame != nil,
          first.place(in: a) else { return false }
    guard !cancelled(), second.place(in: b) else {
        _ = first.place(in: original)
        return false
    }
    return true
}
