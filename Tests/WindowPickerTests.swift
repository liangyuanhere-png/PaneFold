import AppKit
import SwiftUI

@main
struct WindowPickerTests {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        // Inert handles supply identity only. No AX reads, observers or writes.
        let ids = (0..<10).map { AXWindow(item: AXUIElementCreateApplication(pid_t(980000 + $0))) }
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let left = primary.offsetBy(dx: -1440, dy: 0)
        let screens = [DisplayArea(id: 17, bounds: primary, usable: primary),
                       DisplayArea(id: 32, bounds: left, usable: left)]
        let browser = WindowInventory.Application(name: "Browser", icon: nil)
        let editor = WindowInventory.Application(name: "Editor", icon: nil)
        let apps: [pid_t: WindowInventory.Application] = [21: browser, 31: editor]
        typealias Entry = WindowInventory.Entry
        let rows = [
            Entry(id: ids[0], pid: 21, frame: primary, title: "Example"),
            Entry(id: ids[1], pid: 21, frame: left, title: "Example"),
            Entry(id: ids[2], pid: 31, frame: primary, title: ""),
            Entry(id: ids[3], pid: 31, frame: primary, title: "Editor"),
            Entry(id: ids[4], pid: 45, frame: primary, title: "Excluded")
        ]
        let list = WindowInventory(entries: rows, closed: []).choices(apps: apps, displays: screens, previous: [])
        precondition(list.map(\.title) == ["1 · Example", "2 · Example", "窗口 1", "窗口 2"])
        precondition(list.map(\.display) == ["屏幕 1", "屏幕 2", "屏幕 1", "屏幕 1"])
        let reordered = WindowInventory(entries: rows.reversed(), closed: [])
            .choices(apps: apps, displays: screens, previous: list)
        precondition(reordered.map(\.id) == list.map(\.id))

        let suite = "PaneFold.picker-tests." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        let model = AppModel(defaults: prefs)
        model.trusted = true
        model.specificWindows = true
        model.choices = list
        model.toggleWindow(ids[1])
        precondition(!model.isChosen(ids[0]) && model.isChosen(ids[1]) && model.selectionPending)
        model.toggleWindow(ids[4])
        precondition(!model.isChosen(ids[4]))
        model.panelClosed()
        precondition(model.choices.isEmpty && model.isChosen(ids[1]))
        model.choices = reordered
        model.toggleAllWindows()
        precondition(list.allSatisfy { model.isChosen($0.id) })
        model.toggleAllWindows()
        precondition(list.allSatisfy { !model.isChosen($0.id) })
        model.toggleWindow(ids[0])
        model.specificWindows = false
        precondition(model.choices.isEmpty && !model.selectionPending)
        model.specificWindows = true
        precondition(model.isChosen(ids[0]) && model.selectionPending)

        // Exercise the populated, scrolling, denied, loading, failure and empty states.
        model.choices = ids.map { WindowChoice(id: $0, appName: "Browser", title: "Example", icon: nil, display: "") }
        @MainActor func checkSize() {
            let size = NSHostingView(rootView: PanelView(model: model)).fittingSize
            precondition(size.width == 384 && size.height > 100 && size.height <= 620)
        }
        checkSize()
        model.windowsLoading = true
        model.choices = []
        checkSize()
        model.windowsLoading = false
        model.windowError = "无法获取窗口"
        checkSize()
        model.windowError = ""
        checkSize()
        model.trusted = false
        checkSize()
        let fresh = AppModel(defaults: prefs)
        precondition(!fresh.specificWindows && !fresh.isChosen(ids[0]) && fresh.choices.isEmpty)
        precondition((prefs.persistentDomain(forName: suite) ?? [:]).isEmpty)
        print("WindowPickerTests passed")
    }
}
