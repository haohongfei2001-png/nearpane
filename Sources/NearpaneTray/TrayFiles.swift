import AppKit
import Darwin
import Foundation

struct SavedTrayFile: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let savedAt: Date
    /// Historical import location, never an authority for opening, renaming or
    /// deleting the saved copy. Older records have no recoverable origin.
    let importedFrom: URL?

    init(id: UUID, url: URL, savedAt: Date, importedFrom: URL? = nil) {
        self.id = id; self.url = url; self.savedAt = savedAt
        self.importedFrom = importedFrom
    }

    var originDescription: String? {
        importedFrom.map { ($0.path as NSString).abbreviatingWithTildeInPath }
    }

    /// Show the shortest useful directory suffix when current names collide.
    /// Expanding common leaf folders (A/Downloads, B/Downloads) keeps the
    /// distinguishing part visible instead of truncating it in a full path.
    static func originHints(in files: [Self]) -> [UUID: String] {
        var hints: [UUID: String] = [:]
        for group in Dictionary(grouping: files, by: { $0.url.lastPathComponent }).values where group.count > 1 {
            let directories = Set(group.compactMap { $0.importedFrom?.deletingLastPathComponent().pathComponents })
            var suffixCounts: [[String]: Int] = [:]
            for directory in directories {
                for start in directory.indices { suffixCounts[Array(directory[start...]), default: 0] += 1 }
            }
            for file in group {
                guard let origin = file.importedFrom else { hints[file.id] = "来源未记录"; continue }
                let components = origin.deletingLastPathComponent().pathComponents
                var count = 1
                while count < components.count && suffixCounts[Array(components.suffix(count)), default: 0] > 1 { count += 1 }
                let directory = NSString.path(withComponents: Array(components.suffix(count)))
                hints[file.id] = origin.lastPathComponent == file.url.lastPathComponent
                    ? directory : directory + "/" + origin.lastPathComponent
            }
        }
        return hints
    }
}

struct TrayFileInventory: Sendable {
    let files: [SavedTrayFile]
    let incomplete: Bool
}

/// A completed import is one uniquely named directory. Hiding a tile never removes its file.
protocol TrayFileStorage: Sendable {
    var root: URL { get }
    func save(_ source: URL) async throws -> SavedTrayFile
    func saveDownload(_ source: URL, matching expected: TrayFileFingerprint) async throws -> SavedTrayFile
    func recent(now: Date) async throws -> [SavedTrayFile]
    func inventory(now: Date) async throws -> TrayFileInventory
    func retainedInventory() async throws -> TrayFileInventory
    func trash(_ file: SavedTrayFile, using move: @Sendable (URL) throws -> Void) async throws
    func rename(_ file: SavedTrayFile, to name: String) async throws -> SavedTrayFile
}

extension TrayFileStorage {
    /// Both drag targets can receive the URLs exported by this very archive.
    /// Suppress only an existing payload in our own UUID directory. Names,
    /// import origins and content hashes do not identify a self-drop.
    func saveDroppedCopy(_ source: URL) async throws -> SavedTrayFile? {
        guard source.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let parent = source.deletingLastPathComponent()
        let resolved = parent.resolvingSymlinksInPath()
        let directRecord = UUID(uuidString: parent.lastPathComponent) != nil
        let resolvedRecord = UUID(uuidString: resolved.lastPathComponent) != nil
        if directRecord || resolvedRecord {
            let archive = root.resolvingSymlinksInPath().path
            if directRecord, parent.deletingLastPathComponent().resolvingSymlinksInPath().path == archive {
                // A replaced record directory must not redirect an old URL to
                // an unrelated external file, even if the leaf is regular.
                var info = stat()
                guard lstat(parent.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
                    throw CocoaError(.fileReadNoPermission)
                }
            }
            if resolvedRecord, resolved.deletingLastPathComponent().path == archive {
                _ = try TrayFileFingerprint.read(source)
                return nil
            }
        }
        return try await save(source)
    }

    func retainedInventory() async throws -> TrayFileInventory {
        try await inventory(now: .now)
    }
    func saveDownload(_ source: URL, matching expected: TrayFileFingerprint) async throws -> SavedTrayFile {
        throw CocoaError(.featureUnsupported)
    }
    func inventory(now: Date) async throws -> TrayFileInventory {
        .init(files: try await recent(now: now), incomplete: false)
    }
    func trash(_ file: SavedTrayFile, using move: @Sendable (URL) throws -> Void) async throws {
        throw CocoaError(.featureUnsupported)
    }
    func rename(_ file: SavedTrayFile, to name: String) async throws -> SavedTrayFile {
        throw CocoaError(.featureUnsupported)
    }
}

actor TrayFileStore: TrayFileStorage {
    nonisolated let root: URL
    private let copy: @Sendable (URL, URL) throws -> Void
    init(root: URL, copy: @escaping @Sendable (URL, URL) throws -> Void = {
        try FileManager.default.copyItem(at: $0, to: $1)
    }) { self.root = root; self.copy = copy }

    // Metadata lives next to, not inside, the UUID directory. Older builds
    // still see the same single-payload format, and even a user file named
    // ".DS_Store" or another dotfile remains a valid original.
    private struct RecordMetadata: Codable {
        let name: String
        let savedAt: Date
        let importedFrom: URL?
        let trashed: Bool?

        init(name: String, savedAt: Date, importedFrom: URL?, trashed: Bool? = nil) {
            self.name = name; self.savedAt = savedAt; self.importedFrom = importedFrom
            self.trashed = trashed
        }
    }
    private func metadataURL(_ id: UUID) -> URL {
        root.appendingPathComponent(".nearpane-record-" + id.uuidString + ".json")
    }

    // Match the asynchronous requirements explicitly. A synchronous actor
    // overload otherwise loses to the protocol extension at concrete call
    // sites, even though existential dispatch finds the actor's witness.
    func save(_ source: URL) async throws -> SavedTrayFile {
        try save(source, expected: nil)
    }

    func saveDownload(_ source: URL, matching expected: TrayFileFingerprint) async throws -> SavedTrayFile {
        try save(source, expected: expected)
    }

    private func save(_ source: URL, expected: TrayFileFingerprint?) throws -> SavedTrayFile {
        guard source.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let before = try TrayFileFingerprint.read(source)
        guard expected == nil || expected == before else { throw TrayFileSourceChanged() }
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let id = UUID()
        let stage = root.appendingPathComponent("." + id.uuidString, isDirectory: true)
        let final = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { if fm.fileExists(atPath: stage.path) { try? fm.removeItem(at: stage) } }
        var failure: NSError?
        var copied: Result<Void, Error>?
        let copy = copy
        let payload = stage.appendingPathComponent(source.lastPathComponent)
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &failure) { url in
            copied = Result {
                guard try TrayFileFingerprint.read(url) == before else { throw TrayFileSourceChanged() }
                try copy(url, payload)
                guard try TrayFileFingerprint.read(url) == before,
                      try TrayFileFingerprint.read(payload).size == before.size else { throw TrayFileSourceChanged() }
            }
        }
        if let failure { throw failure }
        guard let copied else { throw CocoaError(.fileReadUnknown) }
        try copied.get()
        guard try TrayFileFingerprint.read(source) == before else { throw TrayFileSourceChanged() }
        let now = Date()
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: stage.path)
        let metadata = metadataURL(id)
        let importedFrom = source.standardizedFileURL
        try JSONEncoder().encode(RecordMetadata(name: source.lastPathComponent, savedAt: now, importedFrom: importedFrom))
            .write(to: metadata, options: .atomic)
        // The visible UUID directory is the commit point. A failed move
        // cleans only this import's metadata; a crash beforehand leaves an
        // ignored sidecar, never an apparent completed import.
        do { try fm.moveItem(at: stage, to: final) }
        catch { try? fm.removeItem(at: metadata); throw error }
        return .init(id: id, url: final.appendingPathComponent(source.lastPathComponent), savedAt: now, importedFrom: importedFrom)
    }

    func recent(now: Date = .now) async throws -> [SavedTrayFile] {
        try await inventory(now: now).files
    }

    /// User actions operate only on this record's owned directory. Never use a
    /// source path remembered by an importer, and never follow a replaced link.
    private func ownedDirectory(for file: SavedTrayFile) throws -> URL {
        let directory = root.appendingPathComponent(file.id.uuidString, isDirectory: true)
        guard file.url.isFileURL,
              file.url.deletingLastPathComponent().resolvingSymlinksInPath() == directory.resolvingSymlinksInPath(),
              !file.url.lastPathComponent.isEmpty else { throw CocoaError(.fileReadNoPermission) }
        for location in [root, directory] {
            // URL resource values can retain the pre-replacement type. Mutation
            // admission must inspect the current directory without following a
            // link, not reuse the inventory's cached Foundation attributes.
            var current = stat()
            guard lstat(location.path, &current) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            guard current.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileReadNoPermission) }
        }
        _ = try TrayFileFingerprint.read(file.url)
        return directory
    }

    func trash(_ file: SavedTrayFile, using move: @Sendable (URL) throws -> Void) async throws {
        _ = try ownedDirectory(for: file)
        let metadata = metadataURL(file.id)
        let previous = try? Data(contentsOf: metadata)
        // Finder must show the actual file name and retain its original path
        // for Put Back. Keep the owned parent and identity/date metadata; an
        // intentionally empty container is dormant until that file returns.
        try JSONEncoder().encode(RecordMetadata(name: file.url.lastPathComponent,
            savedAt: file.savedAt, importedFrom: file.importedFrom, trashed: true))
            .write(to: metadata, options: .atomic)
        do { try move(file.url) }
        catch {
            if let previous { try? previous.write(to: metadata, options: .atomic) }
            else { try? FileManager.default.removeItem(at: metadata) }
            throw error
        }
    }

    func rename(_ file: SavedTrayFile, to proposedName: String) async throws -> SavedTrayFile {
        let name = proposedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
              !name.contains(":"), !name.utf8.contains(0) else { throw CocoaError(.fileWriteInvalidFileName) }
        let directory = try ownedDirectory(for: file)
        let target = directory.appendingPathComponent(name)
        guard target != file.url else { return file }
        let fm = FileManager.default
        try fm.moveItem(at: file.url, to: target)
        do {
            try JSONEncoder().encode(RecordMetadata(name: name, savedAt: file.savedAt, importedFrom: file.importedFrom))
                .write(to: metadataURL(file.id), options: .atomic)
        } catch {
            // A failed metadata write must not report a successful rename. The
            // inventory also recognizes a sole renamed payload after a crash.
            try? fm.moveItem(at: target, to: file.url)
            throw error
        }
        return .init(id: file.id, url: target, savedAt: file.savedAt, importedFrom: file.importedFrom)
    }

    func inventory(now: Date = .now) async throws -> TrayFileInventory {
        try scan(repairRestoredFiles: true)
    }

    func retainedInventory() async throws -> TrayFileInventory {
        try scan(repairRestoredFiles: false)
    }

    private func scan(repairRestoredFiles: Bool) throws -> TrayFileInventory {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .creationDateKey, .contentModificationDateKey]
        let folders: [URL]
        do {
            // A UUID folder's Finder hidden flag is not a staging marker.
            // Only the UUID name determines whether an import was committed.
            folders = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys))
        } catch let error as NSError where error.domain == NSCocoaErrorDomain &&
            [CocoaError.Code.fileReadNoSuchFile.rawValue, CocoaError.Code.fileNoSuchFile.rawValue].contains(error.code) {
            return .init(files: [], incomplete: false)
        }
        let names = Set(folders.map(\.lastPathComponent))
        var incomplete = false
        var result: [SavedTrayFile] = []
        for dir in folders {
            guard let id = UUID(uuidString: dir.lastPathComponent) else { continue }
            do {
                let attrs = try dir.resourceValues(forKeys: keys)
                guard attrs.isDirectory == true, attrs.isSymbolicLink != true else {
                    incomplete = true; continue
                }
                let children = try fm.contentsOfDirectory(at: dir,
                    includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                let metadata = metadataURL(id)
                var record: RecordMetadata?
                if names.contains(metadata.lastPathComponent) {
                    do {
                        let decoded = try JSONDecoder().decode(RecordMetadata.self, from: Data(contentsOf: metadata))
                        guard decoded.savedAt.timeIntervalSinceReferenceDate.isFinite,
                              !decoded.name.isEmpty, decoded.name != ".", decoded.name != "..",
                              !decoded.name.contains("/") else { throw CocoaError(.fileReadCorruptFile) }
                        record = decoded
                    } catch {
                        // Preserve an unambiguous payload even when its sidecar
                        // was damaged. Report the partial inventory, not success.
                        incomplete = true
                    }
                }
                func isPayload(_ child: URL) throws -> Bool {
                    let values = try child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    return values.isRegularFile == true && values.isSymbolicLink != true
                }
                let named = record.flatMap { value in children.first { $0.lastPathComponent == value.name } }
                let payload: URL?
                if let named {
                    // An authoritative name does not depend on unrelated
                    // sibling metadata being readable. Never substitute for
                    // a replaced named payload or follow its symlink.
                    payload = try isPayload(named) ? named : nil
                } else {
                    let candidates = try children.filter(isPayload)
                    if record == nil && candidates.count == 1 {
                        payload = candidates.first
                    } else {
                        // Finder may append .DS_Store. If the original was renamed,
                        // accept the single remaining non-metadata regular file.
                        let originals = candidates.filter { $0.lastPathComponent != ".DS_Store" }
                        payload = originals.count == 1 ? originals.first : nil
                    }
                }
                if payload == nil, named == nil, record?.trashed == true,
                   try children.allSatisfy({ child in
                       guard child.lastPathComponent == ".DS_Store" else { return false }
                       return try isPayload(child)
                   }) {
                    // A successful file-level trash leaves this destination
                    // available to Finder. Do not turn it into a read failure.
                    continue
                }
                // Legacy records predate the explicit timestamp. Creation time
                // is the best available stable approximation; directory mtime
                // is not a reliable import timestamp after Finder changes.
                guard let payload, let date = record?.savedAt ?? attrs.creationDate ?? attrs.contentModificationDate else {
                    incomplete = true; continue
                }
                if repairRestoredFiles, record?.trashed == true {
                    // Finder Put Back reactivates this record. Consume the
                    // marker so a later missing active file is not mistaken
                    // for another successful trash operation. A failed repair
                    // must not hide the healthy restored payload.
                    do {
                        try JSONEncoder().encode(RecordMetadata(name: payload.lastPathComponent,
                            savedAt: date, importedFrom: record?.importedFrom))
                            .write(to: metadata, options: .atomic)
                    } catch { incomplete = true }
                }
                // This optional display detail must not invent a source for old
                // records or let malformed provenance invalidate healthy bytes.
                let origin = (record?.importedFrom).flatMap { $0.isFileURL ? $0 : nil }
                result.append(.init(id: id, url: payload, savedAt: date, importedFrom: origin))
            } catch {
                // One inaccessible, missing or malformed UUID directory must
                // never erase otherwise healthy records from the warehouse.
                incomplete = true
            }
        }
        return .init(files: result.sorted {
            $0.savedAt == $1.savedAt ? $0.id.uuidString < $1.id.uuidString : $0.savedAt > $1.savedAt
        }, incomplete: incomplete)
    }
}

enum TrayContentSlot: Equatable, Hashable {
    case shot(UUID), camera, file(UUID), spacer

    static func visible(shots: [UUID], files: [UUID], camera: Bool, capacity: Int = 4) -> [Self] {
        let limit = min(4, max(2, capacity))
        let images = shots.map(Self.shot), docs = files.map(Self.file)
        let entry: [Self] = camera ? [.camera] : []
        if images.isEmpty {
            return entry + Array(docs.prefix(limit - entry.count))
        }
        if docs.isEmpty {
            return Array(images.prefix(limit - entry.count)) + entry
        }
        // The one-row layout must retain the real camera/cancel cell. Extra
        // files remain in the same continuous warehouse below the latest row.
        if limit == 2 { return camera ? [images[0], .camera] : [images[0], docs[0]] }
        let count = min(images.count, limit - entry.count - 1)
        let remaining = limit - count - entry.count
        let tail = Array(docs.prefix(remaining))
        return Array(images.prefix(count)) + entry + tail
    }
}
