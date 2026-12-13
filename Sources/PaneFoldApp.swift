import AppKit
import SwiftUI

@MainActor
@main
final class PaneFoldApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = AppModel()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?

    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--check-stage") {
            StageStrip.check()
            return
        }
        let delegate = PaneFoldApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        let host = NSHostingController(rootView: PanelView(model: model))
        host.sizingOptions = [.preferredContentSize]
        popover.delegate = self
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true
        model.updateIcon = { [weak self] in self?.updateIcon() }
        model.showSettings = { [weak self] in self?.openSettings() }
        model.dismissPanel = { [weak self] in self?.popover.performClose(nil) }
        model.showPanel = { [weak self] in self?.showPanel() }
        model.start(inPicker: CommandLine.arguments.contains("--resume-picker"))
        if !model.trusted {
            DispatchQueue.main.async { [weak self] in self?.showPanel() }
        }
    }

    private func updateIcon() {
        let symbol = !model.trusted ? "rectangle.badge.exclamationmark" :
                     model.enabled ? "rectangle.split.2x1" : "pause.rectangle"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "PaneFold")
            ?? NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "PaneFold")
        image?.isTemplate = true
        statusItem.button?.image = image
        let state = !model.trusted ? "等待授权" : model.enabled ? "自动排列" : "已暂停"
        statusItem.button?.toolTip = "PaneFold · " + state
    }

    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil) } else { showPanel() }
    }

    private func showPanel() {
        guard let button = statusItem.button, button.window != nil else { return }
        model.refreshPanel()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) { model.panelClosed() }

    private func openSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(model: model))
            let window = NSWindow(contentViewController: host)
            window.title = "PaneFold 设置"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }
}
