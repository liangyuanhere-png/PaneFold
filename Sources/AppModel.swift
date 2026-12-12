import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: NSObject, ObservableObject {
    @Published var enabled: Bool {
        didSet {
            guard started, enabled != oldValue else { return }
            defaults.set(enabled, forKey: "enabled")
            configureAutomatic()
        }
    }
    @Published var layout: TileLayout { didSet { configurationChanged() } }
    @Published var gap: Double { didSet { configurationChanged() } }
    @Published var mainRatio: Double { didSet { configurationChanged() } }
    @Published var excluded: [String: String] {
        didSet {
            guard started else { return }
            defaults.set(excluded, forKey: "excluded")
            refreshFront()
            cancelPasses()
            if enabled { schedule(force: true) }
        }
    }
    @Published var trusted = false
    @Published var loginEnabled = false
    @Published var status = "等待辅助功能授权"
    @Published var detail = ""
    @Published var frontAppName = ""
    @Published var canExclude = false
    @Published var frontExcluded = false

    @Published var cardCount = 0
    @Published var cardsHidden = false
    @Published var capturing = false
    @Published var cardNotice = ""
    private let cards = CardShelf()
    private let capture = CaptureService()
    var showPanel: (() -> Void)?
    var showSettings: (() -> Void)?
    var dismissPanel: (() -> Void)?
    var updateIcon: (() -> Void)?

    private let defaults: UserDefaults
    private let engine = TilingEngine()
    private let shortcuts = ShortcutManager()
    private var shortcutWarning = ""
    private var lastApp: NSRunningApplication?
    private var started = false
    private var timer: Timer?
    private var scheduled: DispatchWorkItem?
    private var pendingForce = false
    private var outstanding = 0
    private var pendingChange = false
    private var workspace: NSWorkspace { .shared }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "enabled") as? Bool ?? true
        layout = TileLayout(rawValue: defaults.string(forKey: "layout") ?? "") ?? .grid
        gap = min(32, max(0, defaults.object(forKey: "gap") as? Double ?? 8))
        mainRatio = min(0.75, max(0.4, defaults.object(forKey: "ratio") as? Double ?? 0.6))
        excluded = defaults.dictionary(forKey: "excluded") as? [String: String] ?? [:]
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        cards.changed = { [weak self] count, hidden in
            self?.cardCount = count
            self?.cardsHidden = hidden
        }
        cards.notify = { [weak self] message in self?.cardNotice = message }
        cards.restore()
        let events = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                      NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                      NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                      NSWorkspace.didWakeNotification]
        for name in events {
            workspace.notificationCenter.addObserver(self, selector: #selector(workspaceChanged(_:)),
                                                      name: name, object: nil)
        }
        for name in [NSApplication.didChangeScreenParametersNotification, Notification.Name.paneFoldWindowsChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowsChanged(_:)), name: name, object: nil)
        }
        refreshFront()
        refreshLogin()
        updateAccess(force: true)
    }

    func stop() {
        started = false
        cards.flush()
        scheduled?.cancel()
        timer?.invalidate()
        shortcuts.unregister()
        engine.stop()
        NotificationCenter.default.removeObserver(self)
        workspace.notificationCenter.removeObserver(self)
    }

    private func configurationChanged() {
        guard started else { return }
        defaults.set(layout.rawValue, forKey: "layout")
        defaults.set(gap, forKey: "gap")
        defaults.set(mainRatio, forKey: "ratio")
        if enabled { schedule(force: true) }
    }

    private func cancelPasses() {
        engine.stop()
        scheduled?.cancel()
        outstanding = 0
        pendingChange = false
        pendingForce = false
    }

    private func configureAutomatic() {
        cancelPasses()
        detail = shortcutWarning
        timer?.invalidate()
        updateIcon?()
        if !trusted {
            status = "等待辅助功能授权"
        } else if enabled {
            status = "正在获取窗口…"
            schedule(force: true)
        } else {
            status = "已暂停自动排列"
        }
        let interval: TimeInterval = trusted ? 6 : 2
        let timer = Timer(timeInterval: interval, target: self, selector: #selector(reconcile),
                          userInfo: nil, repeats: true)
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refreshPanel() {
        refreshFront()
        refreshLogin()
        updateAccess()
    }

    private func updateAccess(force: Bool = false) {
        let current = AXIsProcessTrusted()
        guard current != trusted || force else { return }
        trusted = current
        shortcuts.unregister()
        shortcutWarning = ""
        let failed = shortcuts.register(tiling: current) { [weak self] action in self?.handle(action) }
        if !failed.isEmpty { shortcutWarning = "快捷键不可用 " + failed.joined(separator: "、") }
        configureAutomatic()
    }

    func requestAccess() {
        dismissPanel?()
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            workspace.open(url)
        }
        updateAccess()
    }

    @objc private func reconcile() {
        updateAccess()
        if trusted && enabled { schedule() }
    }

    @objc private func windowsChanged(_ event: Notification) {
        if event.name == NSApplication.didChangeScreenParametersNotification { cards.reposition() }
        if enabled && trusted { schedule() }
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        refreshFront()
        if notification.name == NSWorkspace.didActivateApplicationNotification { updateAccess() }
        if enabled && trusted { schedule() }
    }

    private func refreshFront() {
        if let front = workspace.frontmostApplication, front.processIdentifier != getpid(),
           front.activationPolicy == .regular { lastApp = front }
        if lastApp?.isTerminated == true { lastApp = nil }
        let id = lastApp?.bundleIdentifier
        frontAppName = lastApp?.localizedName ?? ""
        canExclude = id != nil
        frontExcluded = id.map { excluded[$0] != nil } ?? false
    }

    func toggleFrontExclusion() {
        guard let app = lastApp, !app.isTerminated, let id = app.bundleIdentifier else { return }
        if excluded[id] != nil { removeExclusion(id) }
        else { excluded[id] = app.localizedName ?? id }
    }

    func removeExclusion(_ id: String) {
        excluded.removeValue(forKey: id)
    }

    private func schedule(force: Bool = false) {
        guard started, enabled, trusted else { return }
        pendingForce = pendingForce || force
        if outstanding > 0 { pendingChange = true; return }
        scheduled?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.enabled, self.trusted else { return }
            // Never interrupt a drag while the primary mouse button is down.
            if NSEvent.pressedMouseButtons & 1 != 0 { self.schedule(); return }
            let action: TilingRequest.Action = self.pendingForce ? .arrange : .reconcile
            self.pendingForce = false
            self.submit(action)
        }
        scheduled = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.23, execute: item)
    }

    func tileNow() {
        guard started else { return }
        updateAccess()
        guard trusted else { requestAccess(); return }
        scheduled?.cancel()
        pendingForce = false
        status = "正在排列…"
        submit(.arrange)
    }

    private func submit(_ action: TilingRequest.Action) {
        guard let first = NSScreen.screens.first else { return }
        let displays: [DisplayArea] = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            else { return nil }
            return DisplayArea(id: number.uint32Value,
                bounds: DisplayArea.topLeft(screen.frame, primaryTop: first.frame.maxY),
                usable: DisplayArea.topLeft(screen.visibleFrame, primaryTop: first.frame.maxY))
        }
        let apps = workspace.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() &&
            !$0.isHidden && !$0.isTerminated && excluded[$0.bundleIdentifier ?? ""] == nil
        }
        let request = TilingRequest(pids: Set(apps.map(\.processIdentifier)), displays: displays,
            settings: Arrangement(layout: layout, gap: gap, mainRatio: mainRatio), automatic: enabled, action: action)
        outstanding += 1
        engine.run(request) { [weak self] report in
            guard let self else { return }
            self.outstanding -= 1
            if let report {
                self.status = report.status
                self.detail = [report.detail, self.shortcutWarning].filter { !$0.isEmpty }.joined(separator: " · ")
            }
            if self.pendingChange {
                self.pendingChange = false
                self.schedule()
            }
        }
    }

    private func handle(_ action: ShortcutAction) {
        func swap(_ direction: Direction) {
            refreshFront()
            guard let pid = lastApp?.processIdentifier else { return }
            submit(.swap(pid, direction))
        }
        switch action {
        case .screenshot: captureCard(ocr: false); return
        case .ocr: captureCard(ocr: true); return
        case .note: newCard(); return
        case .toggleCards: toggleCards(); return
        case .toggle: enabled.toggle(); return
        case .swapLeft: return swap(.left)
        case .swapRight: return swap(.right)
        case .swapUp: return swap(.up)
        case .swapDown: return swap(.down)
        case .grid: layout = .grid
        case .columns: layout = .columns
        case .rows: layout = .rows
        case .leftMain: layout = .leftMain
        case .rightMain: layout = .rightMain
        }
        tileNow()
    }

    func captureCard(ocr: Bool) {
        guard !capturing else { return }
        dismissPanel?()
        capturing = true
        cardNotice = "请框选区域，按 Esc 取消"
        Task {
            defer { capturing = false }
            // Allow the menu bar popover to finish closing before selection begins.
            try? await Task.sleep(nanoseconds: 240_000_000)
            do {
                let data = try await capture.capture()
                cardNotice = ""
                if let data { cards.create(png: data, ocr: ocr) }
            } catch {
                cardNotice = error.localizedDescription
                showPanel?()
            }
        }
    }

    func newCard() {
        dismissPanel?()
        cardNotice = ""
        cards.create()
    }

    func toggleCards() { cards.toggle() }

    private func refreshLogin() {
        loginEnabled = SMAppService.mainApp.status == .enabled
    }

    func setLogin(_ value: Bool) {
        do {
            if value {
                if SMAppService.mainApp.status != .requiresApproval {
                    try SMAppService.mainApp.register()
                }
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            } else {
                try SMAppService.mainApp.unregister()
            }
            detail = shortcutWarning
        } catch {
            detail = "未能修改登录项，请检查系统设置中的登录项。"
        }
        refreshLogin()
    }

    func openSettings() { refreshLogin(); showSettings?() }
    func quit() { NSApp.terminate(nil) }
}
