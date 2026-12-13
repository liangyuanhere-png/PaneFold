import AppKit
import SwiftUI

@main
struct WindowPickerTests {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        // Inert handles supply identity only. No AX reads, observers or writes.
        let ids = (0..<16).map { AXWindow(item: AXUIElementCreateApplication(pid_t(980000 + $0))) }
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
        precondition(list.allSatisfy { $0.status.isEmpty && !$0.isHidden && !$0.isMinimized && !$0.isStaged })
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

        // A missing frame or a window on another desktop cannot identify a
        // display, but neither condition makes the window ineligible for picking.
        let outside = primary.offsetBy(dx: 3000, dy: 0)
        let mixed = [
            Entry(id: ids[0], pid: 21, frame: primary, title: "Browser"),
            Entry(id: ids[1], pid: 21, frame: .zero, title: "Browser", isMinimized: true, isOnScreen: false),
            Entry(id: ids[2], pid: 31, frame: .null, title: "Notes", isHidden: true, isOnScreen: false),
            Entry(id: ids[3], pid: 31, frame: left, title: "Draft", isMinimized: true,
                  isHidden: true, isOnScreen: false),
            Entry(id: ids[4], pid: 45, frame: .zero, title: "Excluded", isHidden: true, isOnScreen: false),
            Entry(id: ids[5], pid: 21, frame: outside, title: "Other", isOnScreen: false,
                  isCurrentDesktop: false, hasRecentGroups: true),
            Entry(id: ids[6], pid: 21, frame: .zero, title: "Unknown", isOnScreen: false,
                  hasRecentGroups: true),
            Entry(id: ids[7], pid: 21, frame: outside, title: "Tab", isMinimized: true, isOnScreen: false),
            Entry(id: ids[8], pid: 31, frame: outside, title: "Hidden", isHidden: true, isOnScreen: false),
            Entry(id: ids[9], pid: 21, frame: left, title: "Visible"),
            Entry(id: ids[10], pid: 31, frame: left, title: "Stage", isOnScreen: false, isStaged: true),
            Entry(id: ids[11], pid: 31, frame: left, title: "Stage hidden",
                  isHidden: true, isOnScreen: false, isStaged: true),
            Entry(id: ids[12], pid: 21, frame: primary, title: "Stage minimized",
                  isMinimized: true, isOnScreen: false, isStaged: true),
            Entry(id: ids[13], pid: 21, frame: primary, title: "Stage both",
                  isMinimized: true, isHidden: true, isOnScreen: false, isStaged: true),
            Entry(id: ids[14], pid: 31, frame: primary, title: "Beyond recent groups",
                  isOnScreen: false, isCurrentDesktop: true, hasRecentGroups: true),
            Entry(id: ids[15], pid: 31, frame: primary, title: "No recent groups",
                  isOnScreen: false, isCurrentDesktop: true)
        ]
        let inventory = WindowInventory(entries: mixed, closed: [])
        let choices = inventory.choices(apps: apps, displays: screens, previous: [])
        let byID = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
        precondition(Set(byID.keys) == Set(ids).subtracting([ids[4]]))
        for index in [1, 7] {
            let item = byID[ids[index]]!
            precondition(item.isMinimized && !item.isHidden && item.status.contains("最小化"))
        }
        for index in [2, 8] {
            let item = byID[ids[index]]!
            precondition(item.isHidden && !item.isMinimized && item.status.contains("隐藏"))
        }
        precondition(byID[ids[5]]?.status == "其他桌面")
        precondition(byID[ids[6]]?.status == "位置待确认")
        precondition(byID[ids[15]]?.status == "位置待确认")
        let recoverable = byID[ids[14]]!
        precondition(recoverable.status == "可找回" && recoverable.display == "屏幕 1")
        precondition(choices.filter(\.canRecover).map(\.id) == [recoverable.id])
        // A desktop match alone never overrides visible, hidden, minimized or strip states.
        let blockers: [WritableKeyPath<WindowChoice, Bool>] = [\.isOnScreen, \.isHidden, \.isMinimized, \.isStaged]
        for flag in blockers {
            var changed = recoverable
            changed[keyPath: flag] = true
            precondition(!changed.canRecover && changed.status != "可找回")
        }
        let both = byID[ids[3]]!
        precondition(both.isHidden && both.isMinimized && !both.status.isEmpty)
        let staged = byID[ids[10]]!
        precondition(staged.isStaged && staged.status == "台前调度" && staged.display == "屏幕 2")
        // Hidden/minimized labels take precedence if multiple states overlap.
        precondition(byID[ids[11]]?.status == "已隐藏")
        precondition(byID[ids[12]]?.status == "已最小化")
        precondition(byID[ids[13]]?.status == "隐藏 · 最小化")
        precondition(byID[ids[0]]?.display == "屏幕 1" && byID[ids[9]]?.display == "屏幕 2")
        for index in [1, 2, 5, 6, 7, 8] { precondition(byID[ids[index]]?.display == "") }
        let single = inventory.choices(apps: apps, displays: [screens[0]], previous: choices)
        precondition(single.count == choices.count && single.allSatisfy { $0.display.isEmpty })

        model.choices = choices
        model.toggleWindow(ids[0])
        for index in [1, 2, 5, 10, 14] {
            model.toggleWindow(ids[index])
            precondition(model.isChosen(ids[index]))
        }
        precondition([0, 3, 4, 6, 7, 8, 9].allSatisfy { !model.isChosen(ids[$0]) })
        model.toggleWindow(ids[4])
        precondition(!model.isChosen(ids[4]))

        // Restoring, unhiding or moving a window changes its label, not its identity.
        var restored = mixed
        restored[1] = Entry(id: ids[1], pid: 21, frame: left, title: "Restored")
        restored[2] = Entry(id: ids[2], pid: 31, frame: primary, title: "Notes")
        restored[5] = Entry(id: ids[5], pid: 21, frame: primary, title: "Other")
        restored[10] = Entry(id: ids[10], pid: 31, frame: primary, title: "Stage")
        restored[14] = Entry(id: ids[14], pid: 31, frame: primary, title: "Recovered")
        model.choices = WindowInventory(entries: restored.reversed(), closed: [])
            .choices(apps: apps, displays: screens, previous: choices)
        precondition(model.choices.map(\.id) == choices.map(\.id))
        for index in [1, 2, 5, 10, 14] {
            let updated = model.choices.first { $0.id == ids[index] }!
            precondition(updated.status.isEmpty && !updated.isMinimized && !updated.isHidden && !updated.isStaged)
            precondition(updated.display == (index == 1 ? "屏幕 2" : "屏幕 1"))
            precondition(model.isChosen(updated.id))
        }
        model.toggleAllWindows()
        precondition(choices.allSatisfy { model.isChosen($0.id) } && !model.isChosen(ids[4]))
        model.toggleAllWindows()
        precondition(ids.allSatisfy { !model.isChosen($0) })

        // Restoration keeps the original front window separate from the
        // requested strip item. A refresh must not approve a partial pick.
        let pick = TilingRequest.Pick([byID[ids[0]]!, staged])
        precondition(pick.staged && pick.current == [ids[0]] && pick.windows == [ids[0], ids[10]])
        precondition(TilingReport.stageFailure(.mixedGroup).requiresRetry && TilingReport.stale.requiresRetry)
        model.toggleAllWindows()
        model.choices = choices.filter { $0.id != ids[10] }
        model.toggleAllWindows()
        precondition(ids.allSatisfy { !model.isChosen($0) })

        // Exercise the populated, scrolling, denied, loading, failure and empty states.
        model.choices = choices
        @MainActor func checkSize() {
            let size = NSHostingView(rootView: PanelView(model: model)).fittingSize
            precondition(size.width == 384 && size.height > 100 && size.height <= 620)
        }
        checkSize()
        model.toggleWindow(ids[10])
        model.toggleWindow(ids[2])
        checkSize()
        model.toggleWindow(ids[14])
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
