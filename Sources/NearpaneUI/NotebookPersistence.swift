import Darwin
import Foundation

struct NotebookTextUndo: Sendable {
    var undo: @MainActor @Sendable (String) -> Void
    var redo: @MainActor @Sendable (String) -> Void
}

struct NotebookTextAcceptance: Sendable {
    /// Nil means the model differs from the native display (for example, a
    /// date boundary or concurrent edit); refresh it on the next view update.
    var revision: UInt64?
    var undo: NotebookTextUndo? = nil
}

/// Native text edits use UTF-16, the same coordinates as NSTextView. Keeping the
/// replaced span avoids a whole-document comparison for every character.
struct NotebookTextChange: Sendable {
    var range: NSRange
    var replacement: String
    var isUndoRedo = false
    /// Native composition can outlive its view. This transient base identifies
    /// its own edit without replacing newer input from the other surface.
    var baseText: String? = nil
    /// Transient identity for grouping committed input from one native surface.
    /// This is never part of the persisted text journal.
    var undoSource: UUID? = nil

    func isValid(in text: String) -> Bool {
        let value = text as NSString
        guard range.location >= 0, range.length >= 0, range.location <= value.length,
              range.length <= value.length - range.location else { return false }
        func splitsPair(_ index: Int) -> Bool {
            index > 0 && index < value.length &&
                (0xD800...0xDBFF).contains(value.character(at: index - 1)) &&
                (0xDC00...0xDFFF).contains(value.character(at: index))
        }
        return !splitsPair(range.location) && !splitsPair(NSMaxRange(range))
    }
}

/// Version 1 entries contain `body`; explicit version 2 entries contain only
/// the replacement and are stored separately in journal-v2.jsonl.
/// The base timestamp and UTF-16 length prevent replaying a delta after a missing
/// or truncated predecessor. Already checkpointed entries are harmless.
struct NotebookJournalEntry: Codable, Sendable {
    let schemaVersion: Int?
    let blockID: UUID
    let body: String?
    let updatedAt: Date
    let previousUpdatedAt: Date?
    let previousLength: Int?
    let location: Int?
    let length: Int?
    let replacement: String?
    let writingSession: SidebarNotebook.WritingSession?

    init(blockID: UUID, change: NotebookTextChange, previousUpdatedAt: Date,
         previousLength: Int, updatedAt: Date, writingSession: SidebarNotebook.WritingSession? = nil) {
        schemaVersion = 2
        self.blockID = blockID
        self.body = nil
        self.updatedAt = updatedAt
        self.writingSession = writingSession
        self.previousUpdatedAt = previousUpdatedAt
        self.previousLength = previousLength
        location = change.range.location
        length = change.range.length
        replacement = change.replacement
    }
}

/// All mutable fields and disk operations below belong to `queue`. UI callbacks
/// return to MainActor only after the journal has been synchronized. This queue
/// accepts every edit immediately, without a debounce window or a text limit.
final class NotebookPersistence: @unchecked Sendable {
    /// A missing journal and an inaccessible journal have different meanings.
    /// Use the same rule for the live editor, read-only history and checkpoint.
    static func regularFileExists(_ url: URL) throws -> Bool {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return false }
            throw CocoaError(.fileReadNoPermission)
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadCorruptFile) }
        return true
    }

    struct Result: Sendable {
        var sequence: UInt64
        var error: String?
        var warning: String?
        var didWriteSnapshot = false
        var requiresAuthoritativeCheckpoint = false
    }
    struct ReplayResult {
        var applied = false
        var invalid = false
        var missingRecord = false
    }

    private let queue = DispatchQueue(label: "com.nearpane.notebook.persistence", qos: .utility)
    private let file: URL
    private let recoveryFile: URL
    private let journalFile: URL
    private let legacyJournalFile: URL
    private var journalBytes: Int?
    private var nextCompactionBytes = 1_048_576
    private var lastResult: Result?
    private var failure: String?
    private var requiresAuthoritativeCheckpoint = false
    private enum CheckpointError: Error { case incompleteJournal }
    private var recoveryWarning: String?

    init(directory: URL) {
        file = directory.appendingPathComponent("sidebar-notebook.json")
        recoveryFile = directory.appendingPathComponent("sidebar-notebook.recovery.json")
        journalFile = directory.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        legacyJournalFile = directory.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
    }

    func enqueue(_ entry: NotebookJournalEntry, sequence: UInt64,
                 completion: @escaping @MainActor @Sendable (Result) -> Void) {
        queue.async {
            let result = self.appendOnQueue(entry, sequence: sequence)
            Task { @MainActor in completion(result) }
        }
    }

    func append(_ entry: NotebookJournalEntry, sequence: UInt64) -> Result {
        queue.sync { appendOnQueue(entry, sequence: sequence) }
    }

    func enqueueSnapshot(_ contents: SidebarNotebook.Contents, original: Data?, legacyVersion: Int, damagedJournals: [Data] = [],
                         sequence: UInt64, completion: @escaping @MainActor @Sendable (Result) -> Void) {
        queue.async {
            let result = self.saveOnQueue(contents, original: original, legacyVersion: legacyVersion, damagedJournals: damagedJournals, sequence: sequence)
            Task { @MainActor in completion(result) }
        }
    }

    func save(_ contents: SidebarNotebook.Contents, original: Data?, legacyVersion: Int, damagedJournals: [Data] = [], sequence: UInt64) -> Result {
        queue.sync { saveOnQueue(contents, original: original, legacyVersion: legacyVersion, damagedJournals: damagedJournals, sequence: sequence) }
    }

    func flush() async -> Result? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.lastResult) }
        }
    }

    func flushSynchronously() -> Result? { queue.sync { lastResult } }

    private func appendOnQueue(_ entry: NotebookJournalEntry, sequence: UInt64) -> Result {
        var result = Result(sequence: sequence, warning: recoveryWarning)
        if let failure {
            // Later ranges depend on the failed edit. Keep memory authoritative
            // until a complete snapshot can restore the durable sequence.
            result.error = failure
            result.requiresAuthoritativeCheckpoint = requiresAuthoritativeCheckpoint
            lastResult = result
            return result
        }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if try !Self.regularFileExists(journalFile) {
                guard FileManager.default.createFile(atPath: journalFile.path, contents: nil,
                    attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
                journalBytes = 0
            }
            var bytes = try JSONEncoder().encode(entry)
            bytes.append(0x0A)
            let handle = try FileHandle(forUpdating: journalFile)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            if journalBytes == nil {
                journalBytes = Int(end)
                if end > 0 {
                    try handle.seek(toOffset: end - 1)
                    let last = try handle.read(upToCount: 1)?.last
                    try handle.seek(toOffset: end)
                    // A recovered primary can coexist with an interrupted log
                    // while its backup is unavailable. Keep those bytes, but
                    // never concatenate the next accepted edit onto a half line.
                    if last != 0x0A { bytes.insert(0x0A, at: 0) }
                }
            }
            try handle.write(contentsOf: bytes)
            try handle.synchronize()
            journalBytes = (journalBytes ?? 0) + bytes.count
            if (journalBytes ?? 0) >= nextCompactionBytes {
                // This disk-only pass runs on the writer, after the synchronized
                // edit. No full Contents copy or encoding runs on the input path.
                do {
                    try compactOnQueue()
                    recoveryWarning = nil
                    result.warning = nil
                } catch CheckpointError.incompleteJournal {
                    // The live model still owns every accepted edit. Never
                    // replace it on disk with a partial replay, even if the
                    // remaining journal entries were individually valid.
                    let message = "增量记录受损，需要重新保存当前正文。"
                    failure = message
                    result.error = message
                    requiresAuthoritativeCheckpoint = true
                    result.requiresAuthoritativeCheckpoint = true
                } catch {
                    recoveryWarning = "记录已保存，但恢复副本暂时无法更新。"
                    result.warning = recoveryWarning
                    nextCompactionBytes = (journalBytes ?? 0) + 1_048_576
                }
            }
        } catch {
            journalBytes = nil // A failed write may have appended only part of a line.
            result.error = error.localizedDescription
            failure = result.error
        }
        lastResult = result
        return result
    }

    private func saveOnQueue(_ contents: SidebarNotebook.Contents, original: Data?, legacyVersion: Int,
                             damagedJournals: [Data], sequence: UInt64) -> Result {
        var result = Result(sequence: sequence, warning: recoveryWarning)
        // This is the one authoritative retry, not a recurring auto-retry if
        // the disk is actually unwritable.
        requiresAuthoritativeCheckpoint = false
        do {
            try contents.validate()
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for source in [legacyJournalFile, journalFile] { _ = try Self.regularFileExists(source) }
            if let original { try preserveLegacy(original, version: legacyVersion) }
            for damaged in damagedJournals { try preserveJournal(damaged) }
            if damagedJournals.isEmpty, failure != nil {
                // A failed write may have left only part of a JSON line. Keep
                // its bytes before the complete in-memory retry retires the log.
                for source in [legacyJournalFile, journalFile] where try Self.regularFileExists(source) {
                    try preserveJournal(Data(contentsOf: source))
                }
            }
            let bytes = try JSONEncoder().encode(contents)
            try write(bytes, to: file)
            failure = nil
            result.didWriteSnapshot = true
            do {
                try write(bytes, to: recoveryFile)
                try clearJournal()
                recoveryWarning = nil
                result.warning = nil
            } catch {
                // The primary is durable. Keep all journal bytes until both
                // copies are durable so recovery cannot regress after a crash.
                recoveryWarning = "记录已保存，但恢复副本暂时无法更新。"
                result.warning = recoveryWarning
                nextCompactionBytes = (journalBytes ?? 0) + 1_048_576
            }
        } catch {
            result.error = error.localizedDescription
            failure = result.error
        }
        lastResult = result
        return result
    }

    private func compactOnQueue() throws {
        var contents = try JSONDecoder().decode(SidebarNotebook.Contents.self, from: Data(contentsOf: file))
        for source in [legacyJournalFile, journalFile] where try Self.regularFileExists(source) {
            let bytes = try Data(contentsOf: source)
            let replay = Self.replay(bytes, into: &contents)
            // Leave both snapshots and all log bytes intact until the live
            // model supplies a complete checkpoint. The writer's normal failed
            // write recovery preserves the log before replacing the snapshot.
            if replay.invalid { throw CheckpointError.incompleteJournal }
        }
        try contents.validate()
        let snapshot = try JSONEncoder().encode(contents)
        try write(snapshot, to: file)
        try write(snapshot, to: recoveryFile)
        try clearJournal()
    }

    private func clearJournal() throws {
        for source in [legacyJournalFile, journalFile] where try Self.regularFileExists(source) {
            // Only retire a single file, never a folder at a reused path.
            if Darwin.unlink(source.path) != 0 && errno != ENOENT { throw CocoaError(.fileWriteUnknown) }
        }
        journalBytes = 0
        nextCompactionBytes = 1_048_576
    }

    private func preserveLegacy(_ bytes: Data, version: Int) throws {
        let base = file.deletingLastPathComponent().appendingPathComponent("sidebar-notebook.v\(version)-backup.json")
        let destination: URL
        if FileManager.default.fileExists(atPath: base.path), try Data(contentsOf: base) != bytes {
            destination = file.deletingLastPathComponent()
                .appendingPathComponent("sidebar-notebook.v\(version)-backup-" + UUID().uuidString + ".json")
        } else { destination = base }
        if !FileManager.default.fileExists(atPath: destination.path) {
            try bytes.write(to: destination, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            try synchronize(destination)
        }
    }

    private func preserveJournal(_ bytes: Data) throws {
        let destination = file.deletingLastPathComponent()
            .appendingPathComponent("sidebar-notebook.journal-preserved-" + UUID().uuidString + ".jsonl")
        try bytes.write(to: destination, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        try synchronize(destination)
    }

    private func write(_ bytes: Data, to destination: URL) throws {
        try bytes.write(to: destination, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        try synchronize(destination)
    }

    private func synchronize(_ destination: URL) throws {
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    static func replay(_ bytes: Data, into contents: inout SidebarNotebook.Contents) -> ReplayResult {
        var result = ReplayResult()
        for line in bytes.split(separator: 0x0A) where !line.isEmpty {
            guard let entry = try? JSONDecoder().decode(NotebookJournalEntry.self, from: Data(line)),
                  entry.updatedAt.timeIntervalSinceReferenceDate.isFinite,
                  entry.writingSession?.isValid != false else {
                result.invalid = true
                continue
            }
            let version = entry.schemaVersion ?? 1
            guard (version == 1 && entry.body != nil) || (version == 2 && entry.body == nil) else {
                result.invalid = true
                continue
            }
            guard let location = contents.locationForSidebar(entry.blockID) else {
                // A current snapshot can already include an explicit deletion.
                // An older fallback copy may instead predate this entire block.
                result.missingRecord = true
                continue
            }
            var appliedEntry = false
            contents.mutateForSidebar(location) { block in
                guard entry.updatedAt > block.updatedAt else { return }
                if let body = entry.body {
                    block.body = body
                } else if let previous = entry.previousUpdatedAt, let previousLength = entry.previousLength,
                          let start = entry.location, let length = entry.length, let replacement = entry.replacement {
                    let edit = NotebookTextChange(range: NSRange(location: start, length: length), replacement: replacement)
                    guard previous == block.updatedAt, previousLength == (block.body as NSString).length,
                          edit.isValid(in: block.body) else { result.invalid = true; return }
                    block.body = (block.body as NSString).replacingCharacters(in: edit.range, with: replacement)
                } else { result.invalid = true; return }
                block.updatedAt = entry.updatedAt
                result.applied = true
                appliedEntry = true
            }
            if appliedEntry, let session = entry.writingSession { contents.writingSession = session }
        }
        return result
    }
}
