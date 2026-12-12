import AppKit

// Nothing is ordered on-screen. Run separately from tests that need no AppKit session.
@main
struct CardIntegrationTests {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = CardStore(directory: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = CardShelf(store: store)
        let png = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII="
        )!
        let initial = CGRect(x: 150, y: 150, width: 360, height: 300)
        let probe = CardModel(record: CardRecord(frame: initial, hasImage: true), png: png, isNew: true)
        probe.shelf = shelf
        probe.present(visible: false, focus: false)
        probe.flush()
        let loaded = try store.load()
        let attached = try store.image(for: probe.record.id)
        precondition(loaded.count == 1 && loaded[0].hasImage && attached == png)
        probe.text = "示例文字"
        probe.zoom(1.2)
        let expanded = probe.record.frame
        probe.toggleDock()
        probe.flush()
        let tab = try store.load()[0]
        precondition(tab.text == "示例文字" && tab.dockEdge != nil && probe.tabFrame?.width == 26)
        probe.toggleDock()
        probe.flush()
        let normal = try store.load()[0]
        precondition(normal.dockEdge == nil && normal.frame == expanded)
        try shelf.remove(probe)
        let remaining = try store.load()
        precondition(remaining.isEmpty)
        print("CardIntegrationTests passed")
    }
}
