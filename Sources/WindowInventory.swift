import AppKit

struct WindowChoice: Identifiable {
    let id: AXWindow
    let appName: String
    let title: String
    let icon: NSImage?
    let display: String
}

struct WindowInventory: Sendable {
    struct Entry: Sendable {
        let id: AXWindow
        let pid: pid_t
        let frame: CGRect
        let title: String
    }

    let entries: [Entry]
    let closed: Set<AXWindow>

    static func read(pids: Set<pid_t>, selected: Set<AXWindow>, cancelled: () -> Bool) -> Self? {
        guard AXIsProcessTrusted(),
              let visible = AXWindow.visibleWindows(pids: pids, cancelled: cancelled) else { return nil }
        var entries = [Entry]()
        for (window, frame) in visible {
            if cancelled() { return nil }
            entries.append(Entry(id: window, pid: window.pid, frame: frame, title: window.pickerTitle))
        }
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
            guard let app = apps[key.pid],
                  let screen = DisplayArea.owner(of: entry.frame, on: displays),
                  let index = displays.firstIndex(of: screen) else { return nil }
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
                                display: displays.count > 1 ? "屏幕 \(index + 1)" : "")
        }
    }
}
