import AppKit
import ApplicationServices
import Carbon.HIToolbox

// WindowManager exposes each Stage Manager thumbnail as a button. These
// attributes/actions are not a stable macOS API. Missing data is never a
// reason to infer a target from an application name, title or screen edge.
struct StageStrip {
    typealias Group = Set<CGWindowID>

    struct Button {
        let item: AXUIElement
        let numbers: Group

        static func ids(_ item: AXUIElement) -> Group? {
            guard attribute(item, kAXRoleAttribute) as? String == kAXButtonRole,
                  let values = attribute(item, "AXWindowsIDs") as? [NSNumber], !values.isEmpty else { return nil }
            let ids = Group(values.compactMap { UInt32(exactly: $0) })
            guard ids.count == values.count, !ids.contains(kCGNullWindowID) else { return nil }
            return ids
        }

        var supportsAdd: Bool {
            var result: CFArray?
            return AXUIElementCopyActionNames(item, &result) == .success &&
                (result as? [String])?.contains("AXAddToStage") == true
        }

        var frame: CGRect? {
            var rect = CGRect.zero
            if let value = attribute(item, "AXFrame"), unpack(value, type: .cgRect, into: &rect) { return rect }
            return AXWindow(item: item).currentFrame
        }

        // The strip can be hidden, sliding, behind the popover or on another
        // display. A frame by itself is never sufficient permission to click.
        func verifiedPoint(on screens: [CGRect]) -> CGPoint? {
            guard let frame, frame.width > 4, frame.height > 4,
                  screens.contains(where: { $0.contains(frame) }) else { return nil }
            let point = CGPoint(x: frame.midX, y: frame.midY)
            let system = AXUIElementCreateSystemWide()
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success
            else { return nil }
            for _ in 0..<4 {
                guard let element = hit else { break }
                if CFEqual(element, item), Self.ids(element) == numbers { return point }
                guard let parent = attribute(element, kAXParentAttribute),
                      CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
                hit = (parent as! AXUIElement)
            }
            return nil
        }
    }

    let buttons: [Button]
    var numbers: Group { Group(buttons.flatMap(\.numbers)) }

    static func read(cancelled: () -> Bool) -> Self? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager")
        guard let app = apps.first else { return Self(buttons: []) }
        guard apps.count == 1 else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.55
        var seen = Set<AXWindow>()
        var buttons = [Button]()
        var queue = [(root, 0)]
        while let (item, depth) = queue.popLast() {
            guard !cancelled(), ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            guard seen.insert(AXWindow(item: item)).inserted else { continue }
            guard seen.count <= 192, depth <= 10 else { return nil }
            AXUIElementSetMessagingTimeout(item, 0.12)
            guard let role = attribute(item, kAXRoleAttribute) as? String else { return nil }
            if role == kAXButtonRole, let ids = Button.ids(item) {
                buttons.append(Button(item: item, numbers: ids))
                continue
            }
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(item, kAXChildrenAttribute as CFString, &value)
            if result == .attributeUnsupported || result == .noValue { continue }
            guard result == .success, let children = value as? [AXUIElement] else { return nil }
            queue.append(contentsOf: children.reversed().map { ($0, depth + 1) })
        }
        return Self(buttons: buttons)
    }

    private func unique(_ group: Group) -> Button? {
        let matches = buttons.filter { !$0.numbers.isDisjoint(with: group) }
        guard matches.count == 1, let button = matches.first, button.numbers == group else { return nil }
        return button
    }

    // An explicit user submission is the only caller. Never send AXPress:
    // that switches stages instead of joining the current one.
    static func join(_ pick: TilingRequest.Pick, pids: Set<pid_t>, screens: [CGRect],
                     cancelled: () -> Bool) -> (StageFailure, AXWindow?)? {
        let picked = pick.windows
        let current = pick.current
        var ids = [AXWindow: CGWindowID]()
        for window in picked {
            guard !cancelled() else { return (.cancelled, nil) }
            guard pids.contains(window.pid), window.isOrdinary, !window.isMinimized,
                  let number = window.number else { return (.unavailable, window) }
            ids[window] = number
        }
        let selected = Group(ids.values)
        guard !selected.isEmpty, selected.count == picked.count else { return (.unavailable, nil) }

        // When every checked window was in the strip, also observe the
        // foremost ordinary app window. A switch must not count as a join.
        var observed = pids
        if current.isEmpty {
            observed.formUnion(NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular
            }.map(\.processIdentifier))
        }
        var anchor: CGWindowID?
        var strip: StageStrip?
        func snapshot() -> StageSnapshot? {
            guard !cancelled(), let fresh = read(cancelled: cancelled),
                  let screen = AXWindow.onScreenFrames(pids: observed) else { return nil }
            let numbers = fresh.numbers
            if strip == nil && current.isEmpty {
                anchor = screen.first {
                    !selected.contains($0.number) && !numbers.contains($0.number) &&
                    $0.frame.width > 64 && $0.frame.height > 64
                }?.number
            }
            strip = fresh
            return StageSnapshot(visible: Group(screen.map(\.number)).subtracting(numbers),
                                 groups: fresh.buttons.map(\.numbers))
        }
        func stillValid() -> Bool {
            !cancelled() && ids.allSatisfy { window, id in
                !cancelled() && window.number == id && window.isOrdinary && !window.isMinimized
            }
        }
        guard var first = snapshot(), current.isSubset(of: picked) else { return (.unavailable, nil) }
        let windows = Dictionary(uniqueKeysWithValues: ids.map { ($1, $0) })
        let absent = selected.subtracting(first.visible).subtracting(first.groups.flatMap { $0 })
        if !absent.isEmpty {
            let original = pick.anchor.flatMap { ids[$0] }
            let spaces = DesktopSpaces.current()
            let desktop = original.flatMap { spaces?.uniqueSpace($0) }
            func canFocus(_ number: CGWindowID) -> Bool {
                guard !cancelled(), let desktop, let window = windows[number],
                      window.number == number, window.isOrdinary, !window.isMinimized,
                      let now = DesktopSpaces.current(), let original,
                      now.matches(original, desktop: desktop) else { return false }
                return now.matches(number, desktop: desktop)
            }
            let failure = StageRecovery.retrieve(
                selected: selected, current: Set(current.compactMap { ids[$0] }), anchor: original,
                initial: first, read: snapshot, canFocus: canFocus,
                focus: { number in
                    guard let desktop, let window = windows[number], canFocus(number) else { return false }
                    return window.bringForward(number: number, desktop: desktop, cancelled: cancelled)
                },
                wait: { Thread.sleep(forTimeInterval: 0.09) }, cancelled: cancelled
            )
            if let failure {
                let target = failure.number.flatMap { windows[$0] }
                if failure.reason == .unverifiedSpace, let id = failure.number, let desktop,
                   let actual = DesktopSpaces.current()?.uniqueSpace(id), actual != desktop {
                    return (.otherSpace, target)
                }
                return (failure.reason, target)
            }
            guard let refreshed = snapshot() else { return (.unavailable, nil) }
            first = refreshed
        }
        var retained = Group(current.compactMap { ids[$0] })
        if let anchor { retained.insert(anchor) }
        var target = first.groups.first(where: {
            !$0.isDisjoint(with: selected) && !$0.isSubset(of: selected)
        })?.intersection(selected).min()
        let failure = StageGrouping.join(selected: selected, initial: first, retaining: retained, read: snapshot, add: { group in
            target = group.min()
            guard let button = strip?.unique(group), button.supportsAdd, stillValid(),
                  Button.ids(button.item) == group, !cancelled() else { return false }
            return AXUIElementPerformAction(button.item, "AXAddToStage" as CFString) == .success
        }, shiftClick: { group in
            guard let button = strip?.unique(group), stillValid(),
                  let point = button.verifiedPoint(on: screens), !cancelled() else { return false }
            Thread.sleep(forTimeInterval: 0.10)
            guard !cancelled(), stillValid(), button.verifiedPoint(on: screens) == point else { return false }
            return shiftClick(at: point) {
                !cancelled() && button.verifiedPoint(on: screens) == point && !cancelled()
            }
        }, wait: { Thread.sleep(forTimeInterval: 0.085) }, cancelled: cancelled)
        return failure.map { ($0, target.flatMap { windows[$0] }) }
    }

    private static func shiftClick(at point: CGPoint, verified: () -> Bool) -> Bool {
        // Never move the pointer to reveal a hidden strip. Do not interfere
        // with an active drag or a user's modifier chord. WindowManager can
        // treat a mouse flag alone as a plain click, switching the whole stage.
        let state = CGEventSourceStateID.combinedSessionState
        func idle(_ expected: CGEventFlags) -> Bool {
            let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
            return !CGEventSource.buttonState(state, button: .left) &&
                   !CGEventSource.buttonState(state, button: .right) &&
                   !CGEventSource.buttonState(state, button: .center) &&
                   CGEventSource.flagsState(state).intersection(modifiers) == expected
        }
        guard CGPreflightPostEventAccess(), idle([]),
              let press = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Shift), keyDown: true),
              let release = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Shift), keyDown: false),
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point,
                                 mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point,
                               mouseButton: .left) else { return false }
        guard verified(), idle([]) else { return false }
        press.flags = .maskShift
        release.flags = []
        press.post(tap: .cghidEventTap)
        defer { release.post(tap: .cghidEventTap) }
        Thread.sleep(forTimeInterval: 0.025)
        guard idle(.maskShift), verified(), idle(.maskShift) else { return false }
        down.flags = .maskShift
        up.flags = .maskShift
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    // Opt-in local diagnostic. No text, identifiers, frames, actions or events
    // leave this function, just aggregate capability counts on stdout.
    @MainActor static func check() {
        guard AXIsProcessTrusted() else { print("Accessibility unavailable"); return }
        guard let strip = read(cancelled: { false }) else { print("Stage strip unavailable"); return }
        let screens = NSScreen.screens
        let top = screens.first?.frame.maxY ?? 0
        let bounds = screens.map { DisplayArea.topLeft($0.frame, primaryTop: top) }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let windows = apps.flatMap { AXWindow.windows(for: $0.processIdentifier) }.filter(\.isOrdinary)
        let ids = Set(windows.compactMap(\.number))
        let onScreen = strip.buttons.compactMap(\.frame).filter { frame in
            bounds.contains(where: { $0.contains(frame) })
        }
        print("AX ready, ordinary", windows.count, "identified", ids.count,
              "groups", strip.buttons.count, "strip IDs", strip.numbers.count,
              "matched", strip.numbers.intersection(ids).count,
              "add actions", strip.buttons.filter(\.supportsAdd).count,
              "onscreen frames", onScreen.count,
              "verified hit targets", strip.buttons.filter { $0.verifiedPoint(on: bounds) != nil }.count)

        // Optional app filters are provided by the caller. Only report
        // anonymous counts in argument order. Never raise or activate a window.
        guard let flag = CommandLine.arguments.firstIndex(of: "--check-stage"),
              let spaces = DesktopSpaces.current(),
              let screen = AXWindow.onScreenFrames(pids: Set(apps.map(\.processIdentifier))) else { return }
        let visible = Set(screen.map(\.number)).subtracting(strip.numbers)
        for (index, name) in CommandLine.arguments.dropFirst(flag + 1).enumerated() {
            let owners = Set(apps.filter {
                $0.localizedName == name || $0.bundleURL?.deletingPathExtension().lastPathComponent == name
            }.map(\.processIdentifier))
            let items = windows.filter { owners.contains($0.pid) && !$0.isMinimized }
            let numbers = Set(items.compactMap(\.number))
            let local = numbers.filter { spaces.isCurrent($0) == true }
            print("filter", index + 1, "windows", items.count, "on active desktops", local.count,
                  "visible", numbers.intersection(visible).count,
                  "strip", numbers.intersection(strip.numbers).count,
                  "outside recent groups", local.subtracting(visible).subtracting(strip.numbers).count,
                  "focused in owner", items.filter { AXWindow.focused(pid: $0.pid) == $0 }.count)
        }
    }
}
