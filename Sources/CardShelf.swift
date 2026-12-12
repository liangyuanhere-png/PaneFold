import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CardShelf {
    private let store: CardStore
    init(store: CardStore = CardStore()) { self.store = store }
    private var cards: [UUID: CardModel] = [:]
    private(set) var hidden = false
    var changed: ((Int, Bool) -> Void)?
    var notify: ((String) -> Void)?

    func restore() {
        hidden = UserDefaults.standard.bool(forKey: "cardsHidden")
        do {
            for record in try store.load() {
                let data = record.hasImage ? try? store.image(for: record.id) : nil
                let card = CardModel(record: record, png: data)
                add(card, focus: false)
                if record.hasImage && data == nil { card.show("原图无法读取，仍可编辑文字。", error: true) }
            }
        } catch {
            notify?("无法打开本地浮笺目录，请检查文件权限。")
        }
        changed?(cards.count, hidden)
    }

    func create(png: Data? = nil, ocr: Bool = false) {
        guard let area = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.visibleFrame
                ?? NSScreen.main?.visibleFrame else { return }
        if hidden { toggle() }
        var frame = CardGeometry.fit(.zero, in: area)
        if let png, let image = NSImage(data: png), image.size.width > 0 {
            let w = min(area.width * 0.55, max(365, min(620, image.size.width)))
            let h = min(area.height * 0.72, max(305, 138 + w * image.size.height / image.size.width))
            frame = CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
        }
        let offset = CGFloat(cards.count % 8) * 22
        let record = CardRecord(frame: CardGeometry.fit(frame.offsetBy(dx: offset, dy: -offset), in: area),
                                hasImage: png != nil)
        let card = CardModel(record: record, png: png, isNew: true)
        add(card, focus: true)
        card.flush()
        if ocr { card.recognize() }
        changed?(cards.count, hidden)
    }

    private func add(_ card: CardModel, focus: Bool) {
        cards[card.record.id] = card
        card.shelf = self
        card.present(visible: !hidden, focus: focus)
    }

    func save(_ record: CardRecord, png: Data?) throws { try store.save(record, png: png) }

    func remove(_ card: CardModel) throws {
        try store.delete(card.record.id)
        cards.removeValue(forKey: card.record.id)
        card.close()
        changed?(cards.count, hidden)
    }

    func toggle() {
        guard !cards.isEmpty || hidden else { return }
        hidden.toggle()
        UserDefaults.standard.set(hidden, forKey: "cardsHidden")
        for card in cards.values { card.setVisible(!hidden) }
        changed?(cards.count, hidden)
    }

    func reposition() {
        for card in cards.values { card.fitToScreen() }
    }

    func occupied(except id: UUID) -> [CGRect] {
        cards.values.compactMap { $0.record.id == id ? nil : $0.tabFrame }
    }

    func flush() { for card in cards.values { card.flush() } }
}

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Accessory apps have no standard Edit menu to route native editor shortcuts.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command || mods == [.command, .shift] {
            let actions = ["a": "selectAll:", "c": "copy:", "x": "cut:", "v": "paste:",
                           "z": mods.contains(.shift) ? "redo:" : "undo:"]
            if let name = actions[event.charactersIgnoringModifiers?.lowercased() ?? ""],
               NSApp.sendAction(NSSelectorFromString(name), to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct EdgeTab: View {
    @ObservedObject var card: CardModel

    var body: some View {
        Button(action: card.toggleDock) {
            VStack(spacing: 9) {
                Capsule().fill(PaneTheme.accent).frame(width: 11, height: 2)
                Image(systemName: card.image == nil ? "note.text" : "viewfinder")
                    .font(.system(size: 13, weight: .semibold))
                Image(systemName: card.record.dockEdge == "left" ? "chevron.right" : "chevron.left")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(PaneTheme.accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PaneTheme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(PaneTheme.accent.opacity(0.45)) }
        }
        .buttonStyle(.plain)
        .onHover { card.hover($0) }
        .accessibilityLabel("展开浮笺")
    }
}

@MainActor
final class CardModel: NSObject, ObservableObject, NSWindowDelegate {
    @Published var text: String { didSet { scheduleSave() } }
    @Published var image: NSImage?
    @Published var recognizing = false
    @Published var message = ""
    @Published var isError = false
    @Published var docked = false
    private(set) var record: CardRecord
    weak var shelf: CardShelf?
    private var panel: FloatingPanel?
    private let png: Data?
    private var needsAttachment: Bool
    private var saving: DispatchWorkItem?
    private var feedback: DispatchWorkItem?
    private var dragCheck: DispatchWorkItem?
    private var hoverCheck: DispatchWorkItem?
    private var updating = false
    private var dirty = false
    var tabFrame: CGRect? { docked ? panel?.frame : nil }

    init(record: CardRecord, png: Data?, isNew: Bool = false) {
        self.record = record
        self.png = png
        self.needsAttachment = isNew && png != nil
        self.dirty = isNew
        self.text = record.text
        self.image = png.flatMap(NSImage.init(data:))
        super.init()
        docked = ["left", "right"].contains(record.dockEdge)
    }

    private var area: CGRect {
        let rect = record.frame
        func overlap(_ screen: NSScreen) -> CGFloat {
            let common = screen.frame.intersection(rect)
            return common.isEmpty ? 0 : common.width * common.height
        }
        return NSScreen.screens.max { overlap($0) < overlap($1) }?.visibleFrame ?? rect
    }

    func present(visible: Bool, focus: Bool) {
        let window = FloatingPanel(contentRect: record.frame, styleMask: [.borderless, .resizable, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isFloatingPanel = true
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isRestorable = false
        panel = window
        window.delegate = self
        setContent()
        if visible {
            if focus { window.makeKeyAndOrderFront(nil) } else { window.orderFrontRegardless() }
        }
    }

    func setVisible(_ visible: Bool) {
        if visible { panel?.orderFrontRegardless() } else { panel?.orderOut(nil) }
    }

    private func setContent() {
        guard let panel else { return }
        updating = true
        panel.contentView = nil
        panel.minSize = NSSize(width: 1, height: 1)
        panel.maxSize = NSSize(width: 50000, height: 50000)
        let view = NSHostingView(rootView: docked ? AnyView(EdgeTab(card: self)) : AnyView(CardView(card: self)))
        view.sizingOptions = []
        panel.contentView = view
        updating = false
        fitToScreen()
    }

    func fitToScreen() {
        guard let panel else { return }
        updating = true
        defer { updating = false }
        let visible = area
        record.frame = CardGeometry.fit(record.frame, in: visible)
        if docked {
            let tab = CardGeometry.tab(for: record.frame, edge: record.dockEdge ?? "right",
                                       in: visible, occupied: shelf?.occupied(except: record.id) ?? [])
            panel.minSize = tab.size
            panel.maxSize = tab.size
            panel.setFrame(tab, display: true)
        } else {
            panel.minSize = NSSize(width: 290, height: 215)
            panel.setFrame(record.frame, display: true)
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard let panel, !updating, !docked else { return }
        record.frame = panel.frame
        scheduleSave()
        if NSEvent.pressedMouseButtons & 1 != 0 && !panel.inLiveResize { endedDrag() }
    }

    func windowDidResize(_ notification: Notification) {
        guard let panel, !updating, !docked else { return }
        record.frame = panel.frame
        scheduleSave()
    }

    func endedDrag() {
        dragCheck?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel, !self.docked, !panel.inLiveResize else { return }
            if NSEvent.pressedMouseButtons & 1 != 0 { self.endedDrag(); return }
            self.record.frame = CardGeometry.fit(panel.frame, in: self.area)
            if let edge = CardGeometry.dockEdge(for: self.record.frame, in: self.area) {
                self.dock(edge)
            } else {
                self.fitToScreen()
                self.scheduleSave()
            }
        }
        dragCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    func hover(_ inside: Bool) {
        hoverCheck?.cancel()
        guard inside, docked else { return }
        let item = DispatchWorkItem { [weak self] in
            if self?.docked == true { self?.toggleDock() }
        }
        hoverCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    private func dock(_ edge: String) {
        record.dockEdge = edge
        docked = true
        setContent()
        scheduleSave()
    }

    func toggleDock() {
        if docked {
            record.dockEdge = nil
            docked = false
            setContent()
            scheduleSave()
        } else {
            dock(record.frame.midX < area.midX ? "left" : "right")
        }
    }

    func zoom(_ factor: CGFloat) {
        let f = record.frame
        record.frame = f.insetBy(dx: f.width * (1 - factor) / 2, dy: f.height * (1 - factor) / 2)
        fitToScreen()
        scheduleSave()
    }

    func show(_ text: String, error: Bool = false) {
        feedback?.cancel()
        isError = error
        message = text
        let item = DispatchWorkItem { [weak self] in self?.message = "" }
        feedback = item
        DispatchQueue.main.asyncAfter(deadline: .now() + (error ? 6 : 1.8), execute: item)
    }

    func recognize() {
        guard let png, !recognizing else { return }
        recognizing = true
        message = ""
        Task { [weak self] in
            defer { self?.recognizing = false }
            do {
                let result = try await TextRecognition.recognize(png)
                guard let self, self.shelf != nil else { return }
                if !self.text.hasSuffix(result) {
                    self.text += self.text.isEmpty ? result : "\n" + result
                }
                self.show("已识别文字")
            } catch { self?.show(error.localizedDescription, error: true) }
        }
    }

    func copyImage() {
        guard let png else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let ok = pasteboard.setData(png, forType: .png)
        show(ok ? "已复制图片" : "复制失败", error: !ok)
    }

    func copyText() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let ok = pasteboard.setString(text, forType: .string)
        show(ok ? "已复制文字" : "复制失败", error: !ok)
    }

    func exportImage() { if let png { saveAs(png, type: .png, name: "PaneFold 截图.png") } }
    func exportText() { saveAs(Data(text.utf8), type: .plainText, name: "PaneFold 浮笺.txt") }

    private func saveAs(_ data: Data, type: UTType, name: String) {
        let picker = NSSavePanel()
        picker.allowedContentTypes = [type]
        picker.nameFieldStringValue = name
        picker.level = .modalPanel
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do { try data.write(to: url, options: .atomic); show("导出成功") }
        catch { show("无法导出，请检查保存位置。", error: true) }
    }

    func delete() {
        let alert = NSAlert()
        alert.messageText = "删除这张浮笺？"
        alert.informativeText = "本机保存的内容将一并删除，无法撤销。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "删除").hasDestructiveAction = true
        alert.window.level = .modalPanel
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do { try shelf?.remove(self) }
        catch { show("未能完整删除，请重试。", error: true) }
    }

    private func scheduleSave() {
        dirty = true
        saving?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.flush() }
        saving = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    func flush() {
        guard let shelf, dirty || needsAttachment else { return }
        saving?.cancel()
        record.text = text
        do {
            try shelf.save(record, png: needsAttachment ? png : nil)
            dirty = false
            needsAttachment = false
        } catch { show("本次修改未保存，请检查本机存储空间。", error: true) }
    }

    func close() {
        for item in [saving, feedback, dragCheck, hoverCheck] { item?.cancel() }
        shelf = nil
        panel?.delegate = nil
        panel?.contentView = nil
        panel?.close()
        panel = nil
    }
}
