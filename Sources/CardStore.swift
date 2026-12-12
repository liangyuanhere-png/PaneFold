import Foundation
import ImageIO
import os

struct CardRecord: Codable, Equatable {
    var id: UUID = UUID()
    var text: String = ""
    var frame: CGRect = .zero
    var dockEdge: String? = nil
    var hasImage: Bool = false
}

struct CardStore {
    private let directory: URL
    // Copies used by delayed saves share this lock and the deleted IDs. No
    // card contents or deletion history need to survive deletion on disk.
    private let deleted = OSAllocatedUnfairLock(initialState: Set<UUID>())

    init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory
            .appendingPathComponent("PaneFold/Cards", isDirectory: true)
    }

    func load() throws -> [CardRecord] {
        try deleted.withLock { retired in
            try prepareDirectory()
            let files = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                options: .skipsHiddenFiles
            )
            let decoder = JSONDecoder()
            return files.compactMap { file -> CardRecord? in
                guard file.pathExtension == "json", isRegular(file),
                      let data = try? Data(contentsOf: file),
                      var card = try? decoder.decode(CardRecord.self, from: data),
                      file.lastPathComponent == card.id.uuidString + ".json",
                      !retired.contains(card.id), valid(card.frame) else { return nil }
                // Missing attachments must not make the user's notes inaccessible.
                if card.hasImage { card.hasImage = isRegular(url(card.id, "png")) }
                return card
            }.sorted { $0.id.uuidString < $1.id.uuidString }
        }
    }

    func save(_ record: CardRecord, png: Data? = nil) throws {
        try deleted.withLock { retired in
            guard !retired.contains(record.id) else { return }
            guard valid(record.frame) else {
                throw EncodingError.invalidValue(record.frame, .init(
                    codingPath: [], debugDescription: "Invalid card frame"
                ))
            }
            if let png { try validatePNG(png) }
            try prepareDirectory()
            let attachment = url(record.id, "png")
            let hadImage = isRegular(attachment)
            var card = record
            card.hasImage = png != nil || hadImage
            let metadata = try JSONEncoder().encode(card)
            do {
                if let png { try write(png, to: attachment) }
                try write(metadata, to: url(record.id, "json"))
            } catch {
                // Do not leave a new screenshot behind when its card cannot be saved.
                if png != nil && !hadImage { try? remove(attachment) }
                throw error
            }
        }
    }

    func image(for id: UUID) throws -> Data {
        try deleted.withLock { retired in
            let file = url(id, "png")
            guard !retired.contains(id), isRegular(file) else { throw CocoaError(.fileReadNoSuchFile) }
            let png = try Data(contentsOf: file)
            try validatePNG(png)
            return png
        }
    }

    func delete(_ id: UUID) throws {
        try deleted.withLock { retired in
            try prepareDirectory()
            // Removing metadata first prevents an interrupted deletion from
            // putting the card back in the next session.
            try remove(url(id, "json"))
            retired.insert(id)
            try remove(url(id, "png"))
        }
    }

    private func url(_ id: UUID, _ ext: String) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension(ext)
    }

    private func prepareDirectory() throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let attributes = try files.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            throw CocoaError(.fileWriteNoPermission)
        }
        if attributes[.posixPermissions] as? Int != 0o700 {
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
    }

    private func isRegular(_ file: URL) -> Bool {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    private func valid(_ frame: CGRect) -> Bool {
        frame == .zero || (!frame.isEmpty && !frame.isInfinite &&
                           frame.minX.isFinite && frame.minY.isFinite &&
                           frame.maxX.isFinite && frame.maxY.isFinite)
    }

    private func validatePNG(_ png: Data) throws {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0 else { throw CocoaError(.fileReadCorruptFile) }
    }

    private func write(_ data: Data, to file: URL) throws {
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func remove(_ file: URL) throws {
        // unlink is intentionally non-recursive, even for an unexpected directory.
        guard unlink(file.path) != 0 else { return }
        let code = errno
        if code != ENOENT { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
    }
}
