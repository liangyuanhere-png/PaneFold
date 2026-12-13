import AppKit

struct WindowChoice: Identifiable {
    let id: AXWindow
    let appName: String
    let title: String
    let icon: NSImage?
    let display: String
    var isMinimized = false
    var isHidden = false
    var isOnScreen = true
    var isStaged = false
    var isCurrentDesktop: Bool? = nil
    var hasRecentGroups = false

    var canRecover: Bool {
        !isMinimized && !isHidden && !isOnScreen && !isStaged &&
            isCurrentDesktop == true && hasRecentGroups
    }

    var status: String {
        if isHidden && isMinimized { return "隐藏 · 最小化" }
        if isMinimized { return "已最小化" }
        if isHidden { return "已隐藏" }
        if isStaged { return "台前调度" }
        if isOnScreen { return "" }
        if canRecover { return "可找回" }
        return isCurrentDesktop == false ? "其他桌面" : "位置待确认"
    }
}

struct WindowInventory: Sendable {
    struct Entry: Sendable {
        let id: AXWindow
        let pid: pid_t
        let frame: CGRect
        let title: String
        var isMinimized = false
        var isHidden = false
        var isOnScreen = true
        var isStaged = false
        var isCurrentDesktop: Bool? = nil
        var hasRecentGroups = false
    }

    let entries: [Entry]
    let closed: Set<AXWindow>

    static func read(pids: Set<pid_t>, hidden: Set<pid_t>, selected: Set<AXWindow>,
                     cancelled: () -> Bool) -> Self? {
        guard AXIsProcessTrusted() else { return nil }
        // AX also exposes minimized and hidden windows with no usable frame.
        // A failed WindowServer read cannot establish that a window is offstage.
        let visible = AXWindow.onScreenFrames(pids: pids)
        let strip = StageStrip.read(cancelled: cancelled)
        let staged = strip?.numbers ?? []
        var numbers = [AXWindow: CGWindowID]()
        var entries = [Entry]()
        var seen = Set<AXWindow>()
        for pid in pids.sorted() {
            if cancelled() { return nil }
            for window in AXWindow.windows(for: pid) {
                if cancelled() { return nil }
                guard seen.insert(window).inserted, window.isOrdinary else { continue }
                numbers[window] = window.number
                entries.append(Entry(id: window, pid: pid, frame: window.currentFrame ?? .null,
                                     title: window.pickerTitle, isMinimized: window.isMinimized,
                                     isHidden: hidden.contains(pid), isOnScreen: false,
                                     isStaged: numbers[window].map(staged.contains) ?? false))
            }
        }
        var ordered = [Entry]()
        for screen in visible ?? [] where !staged.contains(screen.number) {
            guard let i = entries.firstIndex(where: {
                guard $0.pid == screen.pid, !$0.isHidden, !$0.isMinimized, !$0.isStaged else { return false }
                if let id = numbers[$0.id] {
                    return id == screen.number && (strip != nil || $0.frame.matches(screen.frame, tolerance: 2))
                }
                return $0.frame.matches(screen.frame, tolerance: 2)
            }) else { continue }
            var item = entries.remove(at: i)
            item.isOnScreen = true
            ordered.append(item)
        }
        // Only unmatched windows need Space membership. Do not infer a desktop
        // from the window's frame or from the absence of a recent group.
        if !entries.isEmpty {
            let spaces = DesktopSpaces.current()
            let visibleIDs = Set((visible ?? []).map(\.number))
            for index in entries.indices {
                if cancelled() { return nil }
                let item = entries[index]
                guard !item.isStaged, !item.isMinimized, !item.isHidden,
                      let number = numbers[item.id], !visibleIDs.contains(number) else { continue }
                entries[index].isCurrentDesktop = spaces?.isCurrent(number)
                entries[index].hasRecentGroups = visible != nil && strip?.buttons.isEmpty == false
            }
        }
        entries = ordered + entries
        var closed = Set<AXWindow>()
        for missing in selected.subtracting(entries.map(\.id)) {
            if cancelled() { return nil }
            if missing.isClosed { closed.insert(missing) }
        }
        return Self(entries: entries, closed: closed)
    }

    struct Application {
        let name: String
        let icon: NSImage?

        static func bundledIcon(at url: URL?) -> NSImage? {
            guard let url, let bundle = Bundle(url: url),
                  let name = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
                  let resource = bundle.url(forResource: (name as NSString).deletingPathExtension,
                                            withExtension: "icns") else { return nil }
            return NSImage(contentsOf: resource)
        }
    }

    @MainActor func choices(apps: [pid_t: Application], displays: [DisplayArea],
                            previous: [WindowChoice]) -> [WindowChoice] {
        // Keep controls under the pointer stable across focus changes and refreshes.
        let order = Dictionary(uniqueKeysWithValues: previous.enumerated().map { ($1.id, $0) })
        let ordered = entries.sorted {
            order[$0.id, default: Int.max] < order[$1.id, default: Int.max]
        }
        struct Label: Hashable {
            let pid: pid_t
            let title: String
        }
        func label(for entry: Entry) -> Label {
            let pid = entry.pid
            return Label(pid: pid, title: entry.title == apps[pid]?.name ? "" : entry.title)
        }
        let counts = Dictionary(grouping: ordered, by: label)
        var seen = [Label: Int]()
        return ordered.compactMap { entry in
            let key = label(for: entry)
            guard let app = apps[key.pid] else { return nil }
            var display = ""
            if displays.count > 1, !entry.frame.isEmpty, !entry.frame.isInfinite,
               let screen = DisplayArea.owner(of: entry.frame, on: displays),
               let index = displays.firstIndex(of: screen) {
                display = "屏幕 \(index + 1)"
            }
            seen[key, default: 0] += 1
            let number = seen[key, default: 1]
            let title: String
            if key.title.isEmpty {
                title = "窗口 \(number)"
            } else if (counts[key]?.count ?? 0) > 1 {
                title = "\(number) · \(key.title)"
            } else {
                title = key.title
            }
            return WindowChoice(id: entry.id, appName: app.name, title: title, icon: app.icon,
                                display: display, isMinimized: entry.isMinimized,
                                isHidden: entry.isHidden, isOnScreen: entry.isOnScreen, isStaged: entry.isStaged,
                                isCurrentDesktop: entry.isCurrentDesktop, hasRecentGroups: entry.hasRecentGroups)
        }
    }
}
