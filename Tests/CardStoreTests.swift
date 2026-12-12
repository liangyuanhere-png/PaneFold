import Foundation

@main
enum CardStoreTests {
    static func main() throws {
        let files = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("PaneFold-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let directory = root.appendingPathComponent("Cards", isDirectory: true)
        let store = CardStore(directory: directory)
        func file(_ id: UUID, _ ext: String) -> URL {
            directory.appendingPathComponent(id.uuidString + "." + ext)
        }
        func permissions(_ url: URL) throws -> Int? {
            try files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        }
        func checkContents(_ expected: [CardRecord]) throws {
            // Always reopen on disk to catch stale data hidden by in-memory state.
            let records = try CardStore(directory: directory).load()
            precondition(records.count == expected.count && expected.allSatisfy(records.contains))
        }
        try checkContents([])
        let folderMode = try permissions(directory)
        precondition(folderMode == 0o700)

        let note = CardRecord(text: "甲乙\n文字 ✍️")
        var clipped = CardRecord(text: "识别结果", frame: CGRect(x: -1280, y: 33, width: 320, height: 240),
                                 dockEdge: "left", hasImage: true)
        // A single transparent pixel keeps this test independent of screen permissions.
        let png = Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII="
        )!
        try store.save(note)
        try store.save(clipped, png: png)
        try checkContents([note, clipped])
        for ext in ["json", "png"] {
            let mode = try permissions(file(clipped.id, ext))
            precondition(mode == 0o600)
        }
        clipped.text = "修改后\n\n🍃"
        clipped.dockEdge = nil
        clipped.frame.origin.y = -450
        try store.save(clipped)
        let persisted = try CardStore(directory: directory).image(for: clipped.id)
        precondition(persisted == png)
        try checkContents([note, clipped])
        var invalid = clipped
        invalid.frame.origin.x = .infinity
        expectFailure { try store.save(invalid) }
        expectFailure { try store.save(clipped, png: Data("not a PNG".utf8)) }
        let unchanged = try store.image(for: clipped.id)
        precondition(unchanged == png)
        try checkContents([note, clipped])

        // A truncated record, a mismatched UUID and a symbolic link must not
        // shadow valid cards or import a record from outside the cards folder.
        try Data("{".utf8).write(to: file(UUID(), "json"))
        try JSONEncoder().encode(note).write(to: file(UUID(), "json"))
        let other = CardRecord(text: "outside")
        let outside = root.appendingPathComponent("other.json")
        try JSONEncoder().encode(other).write(to: outside)
        try files.createSymbolicLink(at: file(other.id, "json"), withDestinationURL: outside)
        try checkContents([note, clipped])

        let blocked = CardRecord(hasImage: true)
        try files.createDirectory(at: file(blocked.id, "json"), withIntermediateDirectories: false)
        expectFailure { try store.save(blocked, png: png) }
        precondition(!files.fileExists(atPath: file(blocked.id, "png").path))

        let delayed = store
        try store.delete(clipped.id)
        try delayed.save(clipped, png: png)
        try checkContents([note])
        precondition(!files.fileExists(atPath: file(clipped.id, "json").path))
        precondition(!files.fileExists(atPath: file(clipped.id, "png").path))
        expectFailure { _ = try store.image(for: clipped.id) }
        try store.delete(clipped.id)

        // Even a damaged or missing image should leave the note recoverable.
        var recoverable = CardRecord(text: "keep", hasImage: true)
        try store.save(recoverable, png: png)
        let attachment = file(recoverable.id, "png")
        try Data("bad".utf8).write(to: attachment)
        expectFailure { _ = try store.image(for: recoverable.id) }
        try files.removeItem(at: attachment)
        recoverable.hasImage = false
        try checkContents([note, recoverable])
        try store.delete(note.id)
        try store.delete(recoverable.id)
        try checkContents([])
        print("CardStoreTests passed")
    }

    static func expectFailure(_ operation: () throws -> Void) {
        do {
            try operation()
            preconditionFailure("Expected an error")
        } catch {}
    }
}
