import AppKit
import CoreTransferable
import UniformTypeIdentifiers
import Darwin
import Foundation

struct SavedTrayFile: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let savedAt: Date
    /// Historical import location, never an authority for opening, renaming or
    /// deleting the saved copy. Older records have no recoverable origin.
    let importedFrom: URL?

    /// A visible row and its delayed operations belong to this particular copy.
    /// The UUID survives a rename, but a new occupant of the path is not the
    /// item the user selected. Use the existing sidecar identity, never a hash
    /// of the original import or a second persistent index.
    let identity: TrayFileFingerprint.Identity?

    init(id: UUID, url: URL, savedAt: Date, importedFrom: URL? = nil,
         identity: TrayFileFingerprint.Identity? = nil) {
        self.id = id; self.url = url; self.savedAt = savedAt
        self.importedFrom = importedFrom
        self.identity = identity
    }

    func ownedFingerprint(in root: URL, livePreview: Bool = false) throws -> TrayFileFingerprint {
        let directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        guard root.isFileURL, url.isFileURL, !url.lastPathComponent.isEmpty,
              url.deletingLastPathComponent().resolvingSymlinksInPath() == directory.resolvingSymlinksInPath()
        else { throw CocoaError(.fileReadNoPermission) }
        for location in [root, directory] {
            var info = stat()
            guard lstat(location.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
                throw CocoaError(.fileReadNoSuchFile)
            }
        }
        let snapshot = try TrayFileFingerprint.read(url)
        if let identity, identity != snapshot.identity {
            // An open preview observes atomic editor saves. A surviving copy
            // under another name means Finder moved it, not an editor save.
            // Never relax identity for a queued mutation or a delayed transfer.
            guard livePreview, try Self.isAtomicReplacement(of: identity, in: directory)
            else { throw TrayFileSourceChanged() }
        }
        return snapshot
    }

    /// The active record's name may be reused by an editor doing an atomic
    /// save. Apply the inventory's same-name rule before the next full scan.
    /// An unrelated sibling must remain a legitimate independent import.
    fileprivate static func isAtomicReplacement(of identity: TrayFileFingerprint.Identity, in directory: URL) throws -> Bool {
        let children = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return !children.contains { (try? TrayFileFingerprint.read($0).identity) == identity }
    }

    private var shortRecordCode: String {
        let key = id.uuidString
        return String(key.prefix(3)) + String(key.suffix(3))
    }

    /// Search only the version code actually displayed for this record.
    /// A source folder that happens to begin with "#" is not a record code.
    func visibleRecordCode(in hint: String?) -> String? {
        guard let hint else { return nil }
        for code in [shortRecordCode, id.uuidString] where hint.hasPrefix("#" + code + " · ") {
            return code
        }
        return nil
    }

    /// Keep the actual record identifier separate from expendable directory
    /// text. A directory beginning with # is not an identifier.
    func boardOrigin(in hint: String) -> FileBoardOrigin {
        guard let code = visibleRecordCode(in: hint) else {
            return .init(code: nil, source: hint)
        }
        let prefix = "#" + code + " · "
        return .init(code: "#" + code, source: String(hint.dropFirst(prefix.count)))
    }

    var originDescription: String? {
        importedFrom.map { ($0.path as NSString).abbreviatingWithTildeInPath }
    }

    var collectionDescription: String {
        "收录时间：" + savedAt.formatted(.dateTime.year().month().day().hour().minute().second())
    }

    func boardImportTime(precise: Bool) -> String {
        precise ? savedAt.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits).hour().minute().second())
            : savedAt.formatted(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits).hour().minute())
    }

    func accessibleOrigin(_ hint: String) -> String {
        let version = hint.hasPrefix("#") ? String(hint.prefix { $0 != " " }) + "，" : ""
        guard let originDescription else { return hint }
        return version + "收录来源：" + originDescription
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
            // A pathname identifies the source, not a particular import of it.
            // Lead with a short, stable record code when the directory hint
            // alone would still produce indistinguishable rows or tiles.
            for collision in Dictionary(grouping: group, by: { hints[$0.id] }).values where collision.count > 1 {
                // Changing one colliding prefix used to renumber every
                // unrelated row. Derive a short code independently and only
                // disambiguate the exact records whose codes still collide.
                let codes = Dictionary(grouping: collision, by: \.shortRecordCode)
                for (code, sameCode) in codes {
                    for file in sameCode {
                        let tag = sameCode.count == 1 ? code : file.id.uuidString
                        hints[file.id] = "#" + tag + " · " + (hints[file.id] ?? "")
                    }
                }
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
    func save(_ source: URL, admittedAt: Date, matching expected: TrayFileFingerprint?) async throws -> SavedTrayFile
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
    func saveDroppedCopy(_ source: URL, admittedAt: Date = .now, matching expected: TrayFileFingerprint? = nil) async throws -> SavedTrayFile? {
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
                let actual = try TrayFileFingerprint.read(source)
                guard expected == nil || expected == actual else { throw TrayFileSourceChanged() }
                if try TrayFileStore.isStoredCopy(source, identity: actual.identity, directory: resolved) { return nil }
            }
        }
        return try await save(source, admittedAt: admittedAt, matching: expected)
    }

    func save(_ source: URL, admittedAt: Date, matching expected: TrayFileFingerprint?) async throws -> SavedTrayFile {
        if let expected, try TrayFileFingerprint.read(source) != expected { throw TrayFileSourceChanged() }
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
        let identity: TrayFileFingerprint.Identity?

        init(name: String, savedAt: Date, importedFrom: URL?, identity: TrayFileFingerprint.Identity, trashed: Bool? = nil) {
            self.name = name; self.savedAt = savedAt; self.importedFrom = importedFrom
            self.trashed = trashed
            self.identity = identity
        }
    }

    // A neighbour in the same UUID directory is an independent drop. Check
    // this one record only, including Finder renames and paths via an alias.
    fileprivate static func isStoredCopy(_ source: URL, identity: TrayFileFingerprint.Identity, directory: URL) throws -> Bool {
        guard let id = UUID(uuidString: directory.lastPathComponent) else { return false }
        let metadata = directory.deletingLastPathComponent().appendingPathComponent(".nearpane-record-" + id.uuidString + ".json")
        if let data = try? Data(contentsOf: metadata),
           let record = try? JSONDecoder().decode(RecordMetadata.self, from: data) {
            if record.trashed == true && record.name != source.lastPathComponent { return false }
            if let expected = record.identity {
                if expected == identity { return true }
                guard record.trashed != true, record.name == source.lastPathComponent else { return false }
                return try SavedTrayFile.isAtomicReplacement(of: expected, in: directory)
            }
            return record.name == source.lastPathComponent
        }
        let candidates = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { (try? TrayFileFingerprint.read($0)) != nil }
        let originals = candidates.count == 1 ? candidates : candidates.filter { $0.lastPathComponent != ".DS_Store" }
        return originals.count == 1 && originals.first?.lastPathComponent == source.lastPathComponent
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

    func save(_ source: URL, admittedAt: Date, matching expected: TrayFileFingerprint?) async throws -> SavedTrayFile {
        try save(source, expected: expected, admittedAt: admittedAt)
    }

    func saveDownload(_ source: URL, matching expected: TrayFileFingerprint) async throws -> SavedTrayFile {
        try save(source, expected: expected, automatic: true)
    }

    private func save(_ source: URL, expected: TrayFileFingerprint?, admittedAt: Date? = nil,
                      automatic: Bool = false) throws -> SavedTrayFile {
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
        // A writer can reopen the destination while another ready download
        // is being saved, without changing any timestamps until its next
        // write. Withhold this automatic snapshot and let the watcher retry.
        if automatic, DownloadFileCollection.hasOpenWriter(.init(url: source, fingerprint: before)) {
            throw TrayFileSourceChanged()
        }
        guard try TrayFileFingerprint.read(source) == before else { throw TrayFileSourceChanged() }
        let now = admittedAt ?? Date()
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: stage.path)
        let metadata = metadataURL(id)
        let importedFrom = source.standardizedFileURL
        let identity = try TrayFileFingerprint.read(payload).identity
        try JSONEncoder().encode(RecordMetadata(name: source.lastPathComponent, savedAt: now, importedFrom: importedFrom,
            identity: identity))
            .write(to: metadata, options: .atomic)
        // The visible UUID directory is the commit point. A failed move
        // cleans only this import's metadata; a crash beforehand leaves an
        // ignored sidecar, never an apparent completed import.
        do { try fm.moveItem(at: stage, to: final) }
        catch { try? fm.removeItem(at: metadata); throw error }
        return .init(id: id, url: final.appendingPathComponent(source.lastPathComponent), savedAt: now,
                     importedFrom: importedFrom, identity: identity)
    }

    func recent(now: Date = .now) async throws -> [SavedTrayFile] {
        try await inventory(now: now).files
    }

    func trash(_ file: SavedTrayFile, using move: @Sendable (URL) throws -> Void) async throws {
        let identity = try file.ownedFingerprint(in: root).identity
        let metadata = metadataURL(file.id)
        let previous = try? Data(contentsOf: metadata)
        // Finder must show the actual file name and retain its original path
        // for Put Back. Keep the owned parent and identity/date metadata; an
        // intentionally empty container is dormant until that file returns.
        try JSONEncoder().encode(RecordMetadata(name: file.url.lastPathComponent,
            savedAt: file.savedAt, importedFrom: file.importedFrom, identity: identity, trashed: true))
            .write(to: metadata, options: .atomic)
        do {
            guard try file.ownedFingerprint(in: root).identity == identity else { throw TrayFileSourceChanged() }
            try move(file.url)
        }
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
        let identity = try file.ownedFingerprint(in: root).identity
        let directory = root.appendingPathComponent(file.id.uuidString, isDirectory: true)
        let target = directory.appendingPathComponent(name)
        guard target != file.url else { return file }
        let fm = FileManager.default
        try fm.moveItem(at: file.url, to: target)
        guard try TrayFileFingerprint.read(target).identity == identity else { throw TrayFileSourceChanged() }
        do {
            try JSONEncoder().encode(RecordMetadata(name: name, savedAt: file.savedAt, importedFrom: file.importedFrom,
                identity: identity))
                .write(to: metadataURL(file.id), options: .atomic)
        } catch {
            // A failed metadata write must not report a successful rename. The
            // inventory also recognizes a sole renamed payload after a crash.
            if (try? TrayFileFingerprint.read(target).identity) == identity {
                try? fm.moveItem(at: target, to: file.url)
            }
            throw error
        }
        return .init(id: file.id, url: target, savedAt: file.savedAt, importedFrom: file.importedFrom, identity: identity)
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
                if let record {
                    if record.trashed == true {
                        // Put Back must return the original leaf and, for new
                        // records, the original node. A copied file, even with
                        // identical bytes, cannot resurrect this record.
                        guard let named, try isPayload(named) else { continue }
                        let actual = try TrayFileFingerprint.read(named).identity
                        guard record.identity == nil || record.identity == actual else { continue }
                        payload = named
                    } else if let named, (try? isPayload(named)) == true {
                        // Editors may save the active document atomically.
                        // Prefer the original if Finder renamed it and another
                        // item has since occupied its former name.
                        if let identity = record.identity, children.count > 1,
                           try TrayFileFingerprint.read(named).identity != identity {
                            payload = children.first { (try? TrayFileFingerprint.read($0).identity) == identity } ?? named
                        } else {
                            payload = named
                        }
                    } else if let identity = record.identity {
                        // Finder may reuse the old name for a folder or link.
                        // Match only the surviving regular file by identity.
                        payload = children.first { (try? TrayFileFingerprint.read($0).identity) == identity }
                    } else {
                        // A pre-upgrade name alone cannot prove an external rename.
                        payload = nil
                    }
                } else {
                    let candidates = try children.filter(isPayload)
                    let originals = candidates.count == 1 ? candidates : candidates.filter { $0.lastPathComponent != ".DS_Store" }
                    payload = originals.count == 1 ? originals.first : nil
                }
                // Legacy records predate the explicit timestamp. Creation time
                // is the best available stable approximation; directory mtime
                // is not a reliable import timestamp after Finder changes.
                guard let payload, let date = record?.savedAt ?? attrs.creationDate ?? attrs.contentModificationDate else {
                    incomplete = true; continue
                }
                let identity = try TrayFileFingerprint.read(payload).identity
                if repairRestoredFiles, let record {
                    // Upgrade named legacy copies while they still have an
                    // authoritative name. Stopped history reads never write.
                    do {
                        if record.trashed == true || record.name != payload.lastPathComponent || record.identity != identity {
                            try JSONEncoder().encode(RecordMetadata(name: payload.lastPathComponent,
                                savedAt: date, importedFrom: record.importedFrom, identity: identity))
                                .write(to: metadata, options: .atomic)
                        }
                    } catch { incomplete = true }
                }
                // This optional display detail must not invent a source for old
                // records or let malformed provenance invalidate healthy bytes.
                let origin = (record?.importedFrom).flatMap { $0.isFileURL ? $0 : nil }
                // Directory enumeration can return URLs relative to a base URL.
                // Rebuild the same absolute record path used by save/rename so
                // a passive refresh cannot invalidate a visible file's identity.
                let location = root.appendingPathComponent(dir.lastPathComponent, isDirectory: true)
                    .appendingPathComponent(payload.lastPathComponent, isDirectory: false)
                result.append(.init(id: id, url: location, savedAt: date, importedFrom: origin, identity: identity))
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

struct ArchiveFileExport: Identifiable, Transferable {
    let file: SavedTrayFile
    let root: URL
    var id: UUID { file.id }

    func provider() -> NSItemProvider {
        let provider = NSItemProvider()
        provider.register(self)
        return provider
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .fileURL) { (item: Self) in
            // Keep the saved copy's native file URL, including its UUID parent
            // for duplicate names. Never substitute the original import path.
            try FileQuickLookSession.ownedURL(item.file, root: item.root).dataRepresentation
        }
        .suggestedFileName { $0.file.url.lastPathComponent }
    }
}

extension TrayFileFingerprint {
    static func read(_ url: URL) throws -> Self {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return .init(identity: .init(device: info.st_dev, inode: info.st_ino,
            birthSeconds: info.st_birthtimespec.tv_sec, birthNanoseconds: info.st_birthtimespec.tv_nsec),
            size: info.st_size, modifiedSeconds: info.st_mtimespec.tv_sec,
            modifiedNanoseconds: info.st_mtimespec.tv_nsec, changedSeconds: info.st_ctimespec.tv_sec,
            changedNanoseconds: info.st_ctimespec.tv_nsec)
    }
}

struct TrayFileSourceChanged: Error {}
