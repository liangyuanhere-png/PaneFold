import AppKit
import ApplicationServices

private func attribute(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success else { return nil }
    return value
}

private func editable(_ item: AXUIElement, _ name: String) -> Bool {
    var result = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(item, name as CFString, &result) == .success && result.boolValue
}

private func unpack<T>(_ value: AnyObject, type: AXValueType, into output: inout T) -> Bool {
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return false }
    return withUnsafeMutablePointer(to: &output) { AXValueGetValue(value as! AXValue, type, $0) }
}

// Identity and hashing use the immutable AX handle. Attribute reads/writes are
// confined to the tiling queue, including the optional picker title lookup.
struct AXWindow: MovableWindow, RestorableWindow, @unchecked Sendable {
    let item: AXUIElement

    static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.item, rhs.item) }
    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(item)) }

    var pid: pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(item, &pid)
        return pid
    }

    var pickerTitle: String {
        let title = attribute(item, kAXTitleAttribute) as? String ?? ""
        return String(title.prefix(512)).split(whereSeparator: { $0.isNewline })
            .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // A minimized window or a window on a different Space may not be listed,
    // but its handle is still valid. A timeout isn't evidence of closure either.
    var isClosed: Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    var currentFrame: CGRect? {
        var point = CGPoint.zero
        var size = CGSize.zero
        let names = [kAXPositionAttribute, kAXSizeAttribute] as CFArray
        var values: CFArray?
        if AXUIElementCopyMultipleAttributeValues(item, names, [], &values) == .success,
           let parts = values as? [AnyObject], parts.count == 2,
           unpack(parts[0], type: .cgPoint, into: &point),
           unpack(parts[1], type: .cgSize, into: &size), size.width > 0, size.height > 0 {
            return CGRect(origin: point, size: size)
        }
        // Some AX providers only support individual attribute reads.
        guard let position = attribute(item, kAXPositionAttribute),
              let dimensions = attribute(item, kAXSizeAttribute),
              unpack(position, type: .cgPoint, into: &point),
              unpack(dimensions, type: .cgSize, into: &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }

    var isOrdinary: Bool {
        guard attribute(item, "AXFullScreen") as? Bool != true,
              attribute(item, kAXModalAttribute) as? Bool != true else { return false }
        let subrole = attribute(item, kAXSubroleAttribute) as? String
        if subrole == kAXStandardWindowSubrole { return true }
        // Some applications omit a subrole on their normal document windows.
        guard subrole == nil || subrole == kAXUnknownSubrole else { return false }
        return attribute(item, kAXRoleAttribute) as? String == kAXWindowRole &&
               attribute(item, kAXMinimizeButtonAttribute) != nil
    }

    var isMinimized: Bool { attribute(item, kAXMinimizedAttribute) as? Bool == true }

    func unminimize() -> Bool {
        AXUIElementSetAttributeValue(item, kAXMinimizedAttribute as CFString, kCFBooleanFalse) == .success
    }

    var tileable: Bool {
        isOrdinary && !isMinimized && editable(item, kAXSizeAttribute) && editable(item, kAXPositionAttribute)
    }

    static func windows(for pid: pid_t) -> [Self] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let items = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return items.map { item in
            AXUIElementSetMessagingTimeout(item, 0.25)
            return Self(item: item)
        }
    }

    func setOrigin(_ point: CGPoint) -> Bool {
        var p = point
        guard let value = AXValueCreate(.cgPoint, &p) else { return false }
        return AXUIElementSetAttributeValue(item, kAXPositionAttribute as CFString, value) == .success
    }

    func setSize(_ size: CGSize) -> Bool {
        var s = size
        guard let value = AXValueCreate(.cgSize, &s) else { return false }
        return AXUIElementSetAttributeValue(item, kAXSizeAttribute as CFString, value) == .success
    }

    static func focused(pid: pid_t) -> Self? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let value = attribute(app, kAXFocusedWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return Self(item: value as! AXUIElement)
    }

    // Use only the owner, level and rectangle of on-screen windows. No images or titles.
    static func onScreenFrames(pids: Set<pid_t>) -> [(pid_t, CGRect)]? {
        guard let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return nil }
        var visible: [(pid_t, CGRect)] = []
        for entry in entries {
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  entry[kCGWindowLayer as String] as? Int == 0,
                  let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), !rect.isEmpty else { continue }
            visible.append((pid, rect))
        }

        return visible
    }

    static func visibleWindows(pids: Set<pid_t>, cancelled: () -> Bool) -> [(Self, CGRect)]? {
        guard let visible = onScreenFrames(pids: pids) else { return nil }
        var pool: [pid_t: [(Self, CGRect)]] = [:]
        for pid in Set(visible.map(\.0)) {
            if cancelled() { return nil }
            for window in windows(for: pid) {
                if cancelled() { return nil }
                if window.tileable, let rect = window.currentFrame {
                    pool[pid, default: []].append((window, rect))
                }
            }
        }

        // WindowServer lists front to back. Match each visible frame at most once,
        // even if the same app has similarly positioned windows on another Space.
        var result: [(Self, CGRect)] = []
        for (offset, entry) in visible.enumerated() {
            let (pid, frame) = entry
            guard let windows = pool[pid] else { continue }
            let matching = windows.indices.filter { windows[$0].1.matches(frame, tolerance: 2) }
            guard let index = matching.first else { continue }
            if matching.count > 1 {
                let onScreen = visible[offset...].filter { $0.0 == pid && $0.1.matches(frame, tolerance: 2) }
                if matching.count > onScreen.count { continue }
            }
            if let candidate = pool[pid]?.remove(at: index) { result.append(candidate) }
        }
        return result
    }
}

extension Notification.Name {
    static let paneFoldWindowsChanged = Notification.Name("PaneFold.windowsChanged")
}

// A few apps don't implement all AX notifications. A slow reconciliation pass
// supplements these events. AX queries and registrations run on a serial worker.
final class WindowObservers {
    private var observers: [pid_t: AXObserver] = [:]

    func watch(_ pids: Set<pid_t>) {
        for pid in Set(observers.keys).subtracting(pids) {
            if let observer = observers.removeValue(forKey: pid) {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
        }
        for pid in pids.subtracting(observers.keys) {
            var result: AXObserver?
            let error = AXObserverCreate(pid, { _, element, event, _ in
                let closed = event as String == kAXUIElementDestroyedNotification ? AXWindow(item: element) : nil
                NotificationCenter.default.post(name: .paneFoldWindowsChanged, object: closed)
            }, &result)
            guard error == .success, let observer = result else { continue }
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.2)
            let events = [kAXWindowCreatedNotification, kAXUIElementDestroyedNotification,
                          kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
                          kAXWindowMovedNotification, kAXWindowResizedNotification]
            for event in events {
                AXObserverAddNotification(observer, app, event as CFString, nil)
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            observers[pid] = observer
        }
    }

    deinit { watch([]) }
}
