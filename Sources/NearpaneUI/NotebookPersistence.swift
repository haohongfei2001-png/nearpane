import CryptoKit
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
        try FileStamp.at(url) != nil
    }

    // Check the opened object too. A cloud sync or restore can change a
    // previously inspected path before the writer or a cold reader opens it.
    private static func openFile(_ url: URL, flags: Int32) throws -> FileHandle {
        let fd = open(url.path, flags | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            let code = errno
            if code == ENOENT && flags == O_RDONLY { throw CocoaError(.fileReadNoSuchFile) }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
            Darwin.close(fd)
            throw CocoaError(.fileReadCorruptFile)
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    static func read(_ url: URL, maximumBytes: Int? = nil) throws -> Data {
        let handle = try openFile(url, flags: O_RDONLY)
        defer { try? handle.close() }
        let before = try FileStamp.opened(handle)
        let data: Data
        if let maximumBytes {
            guard before.size <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
            data = try handle.read(upToCount: maximumBytes) ?? Data()
        } else {
            data = try handle.readToEnd() ?? Data()
        }
        guard data.count == before.size, try FileStamp.opened(handle) == before,
              try FileStamp.at(url) == before else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    /// A primary and its two journals form one document. A cold read that
    /// overlaps compaction must not pair the pre-checkpoint primary with the
    /// post-checkpoint missing logs and publish stale history as complete.
    static func withUnchangedFiles<T>(_ urls: [URL], read: () throws -> T) throws -> T {
        let before = try urls.map { try FileStamp.at($0) }
        let value = try read()
        guard try urls.map({ try FileStamp.at($0) }) == before else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return value
    }

    static func synchronizeFile(_ url: URL) throws {
        let handle = try openFile(url, flags: O_WRONLY)
        defer { try? handle.close() }
        guard fchmod(handle.fileDescriptor, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try handle.synchronize()
    }

    struct Result: Sendable {
        var sequence: UInt64
        var error: String?
        var warning: String?
        var didWriteSnapshot = false
        var preservedExternalEdit = false
        var requiresAuthoritativeCheckpoint = false
    }
    struct ReplayResult {
        var applied = false
        var invalid = false
        var missingRecord = false
        var excluded = false
    }

    private let queue = DispatchQueue(label: "com.nearpane.notebook.persistence", qos: .utility)
    private let file: URL
    private let recoveryFile: URL
    private let journalFile: URL
    private let legacyJournalFile: URL
    // Each range edit depends on all preceding edits. Even a valid, same-size
    // replacement log can replay different text. Compare metadata in constant
    // time instead of decoding the entire journal on every keystroke.
    private struct FileStamp: Equatable {
        let device: dev_t
        let inode: UInt64
        let size: Int64
        let seconds: Int
        let nanos: Int
        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_ctimespec.tv_sec
            nanos = info.st_ctimespec.tv_nsec
        }

        static func at(_ url: URL) throws -> Self? {
            var info = stat()
            if lstat(url.path, &info) != 0 {
                if errno == ENOENT { return nil }
                throw CocoaError(.fileReadNoPermission)
            }
            guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw CocoaError(.fileReadCorruptFile) }
            return Self(info)
        }

        static func opened(_ handle: FileHandle) throws -> Self {
            var info = stat()
            guard fstat(handle.fileDescriptor, &info) == 0, info.st_nlink == 1 else { throw CheckpointError.incompleteJournal }
            return Self(info)
        }
    }
    // A second reader can legitimately replay and retire the synchronized
    // journal. Keep the original inode (not a copy of a large notebook) and
    // at most one normal compaction interval of our own edits as proof.
    private struct ReplayBasis {
        let base: FileHandle
        var edits = Data()
    }
    private var basis: ReplayBasis?
    private var primaryStamp: FileStamp?
    private var primaryDigest: SHA256.Digest?
    private var journalStamp: FileStamp?
    private var legacyJournalStamp: FileStamp?
    private struct JournalStamps: Equatable {
        let legacy: FileStamp?
        let delta: FileStamp?
    }
    private var expectedJournals: JournalStamps { .init(legacy: legacyJournalStamp, delta: journalStamp) }
    private func currentJournals() throws -> JournalStamps {
        try .init(legacy: FileStamp.at(legacyJournalFile), delta: FileStamp.at(journalFile))
    }
    private var journalBytes: Int?
    private var nextCompactionBytes = 1_048_576
    private var lastResult: Result?
    private var failure: String?
    private var requiresAuthoritativeCheckpoint = false
    private enum CheckpointError: LocalizedError {
        case incompleteJournal, changedPrimary
        var errorDescription: String? {
            switch self {
            case .changedPrimary: "记事本原件已被替换。未覆盖磁盘文件，请先导出当前内容，恢复原件后重试。"
            case .incompleteJournal: "增量记录已变化，需要重新保存当前正文。"
            }
        }
    }
    private var recoveryWarning: String?
    // Keep the notice on the same queue as the saves. A synchronous retry can
    // finish on the main actor before an earlier completion has been delivered.
    private var pendingExternalEdit = false
    func acknowledgeExternalEdit() {
        queue.async { self.pendingExternalEdit = false }
    }

    init(directory: URL) {
        file = directory.appendingPathComponent("sidebar-notebook.json")
        recoveryFile = directory.appendingPathComponent("sidebar-notebook.recovery.json")
        journalFile = directory.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        legacyJournalFile = directory.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        primaryStamp = try? FileStamp.at(file)
        journalStamp = try? FileStamp.at(journalFile)
        legacyJournalStamp = try? FileStamp.at(legacyJournalFile)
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
            queue.async { continuation.resume(returning: self.drainResult()) }
        }
    }

    func flushSynchronously() -> Result? { queue.sync { drainResult() } }

    func readPrimary() throws -> Data {
        try queue.sync {
            let bytes = try Self.read(file)
            guard try FileStamp.at(file) == primaryStamp else { throw CheckpointError.changedPrimary }
            primaryDigest = SHA256.hash(data: bytes)
            return bytes
        }
    }

    // Every range is relative to this exact snapshot. Only hash on a full
    // read/write or if a sync provider changed the metadata. A missing base
    // can be rebuilt from memory, a different one must never be overwritten.
    private func requireBase(forSnapshot: Bool = false) throws {
        guard let current = try FileStamp.at(file) else {
            if forSnapshot { return }
            throw CheckpointError.incompleteJournal
        }
        guard current != primaryStamp else { return }
        guard let primaryStamp, let primaryDigest else { throw CheckpointError.changedPrimary }
        if current.size == primaryStamp.size, SHA256.hash(data: try Self.read(file)) == primaryDigest,
           try FileStamp.at(file) == current {
            self.primaryStamp = current
            return
        }
        guard let basis, let journalStamp, !basis.edits.isEmpty,
              basis.edits.count == journalStamp.size, try FileStamp.at(journalFile) == nil,
              try FileStamp.at(legacyJournalFile) == nil else { throw CheckpointError.changedPrimary }
        try basis.base.seek(toOffset: 0)
        guard let original = try basis.base.read(upToCount: Int(primaryStamp.size)),
              SHA256.hash(data: original) == primaryDigest else { throw CheckpointError.changedPrimary }
        let decoder = JSONDecoder()
        var expected = try decoder.decode(SidebarNotebook.Contents.self, from: original)
        let replay = Self.replay(basis.edits, into: &expected)
        let replacement = try Self.read(file)
        let actual = try decoder.decode(SidebarNotebook.Contents.self, from: replacement)
        // A reader can retire an old replay exclusion while checkpointing
        // the exact subsequent edits. It cannot introduce new exclusions.
        if actual.excludedJournalDigests.isEmpty { expected.clearJournalExclusions() }
        // Swift string equality permits different UTF-16 offsets for canonically
        // equivalent text. Every subsequent range is in the original code units.
        guard replay.applied, !replay.invalid, !replay.missingRecord, actual == expected,
              zip(actual.records, expected.records).allSatisfy({ $0.body.utf16.elementsEqual($1.body.utf16) }),
              try FileStamp.at(file) == current, try FileStamp.at(journalFile) == nil,
              try FileStamp.at(legacyJournalFile) == nil
        else { throw CheckpointError.changedPrimary }
        self.primaryStamp = current
        self.primaryDigest = SHA256.hash(data: replacement)
        self.journalStamp = nil
        self.legacyJournalStamp = nil
        journalBytes = 0
        self.basis = nil
    }

    private func writePrimary(_ bytes: Data) throws {
        let temporary = file.deletingLastPathComponent().appendingPathComponent(".notebook-" + UUID().uuidString)
        let handle = try Self.openFile(temporary, flags: O_CREAT | O_EXCL | O_WRONLY)
        defer { try? handle.close(); _ = Darwin.unlink(temporary.path) }
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        let digest = SHA256.hash(data: bytes)
        let staged = try FileStamp.opened(handle)
        guard staged.size == Int64(bytes.count), try FileStamp.at(temporary) == staged else {
            throw CocoaError(.fileWriteUnknown)
        }
        // Verify immediately before the atomic handoff, after slow I/O.
        let exists = try Self.regularFileExists(file)
        try requireBase(forSnapshot: true)
        guard renameatx_np(AT_FDCWD, temporary.path, AT_FDCWD, file.path, exists ? 0 : UInt32(RENAME_EXCL)) == 0
        else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        basis = nil
        primaryDigest = digest
        primaryStamp = staged
        let published = try FileStamp.opened(handle)
        guard try FileStamp.at(file) == published else { throw CheckpointError.changedPrimary }
        primaryStamp = published
    }

    private func drainResult() -> Result? {
        guard var result = lastResult, result.error == nil else { return lastResult }
        do {
            try requireBase()
            // A newly restored v1 log can overwrite the latest checkpoint on
            // reopen just as a changed v2 log can. Observe both on shutdown,
            // including after a successful structural save.
            if try currentJournals() == expectedJournals { return result }
            invalidateJournal(&result)
        } catch CheckpointError.incompleteJournal {
            invalidateJournal(&result)
        } catch {
            result.error = error.localizedDescription
            failure = result.error
        }
        lastResult = result
        return result
    }

    private func invalidateJournal(_ result: inout Result) {
        let message = "增量记录已变化，需要重新保存当前正文。"
        failure = message
        result.error = message
        requiresAuthoritativeCheckpoint = true
        result.requiresAuthoritativeCheckpoint = true
    }

    private func appendOnQueue(_ entry: NotebookJournalEntry, sequence: UInt64) -> Result {
        var result = Result(sequence: sequence, warning: recoveryWarning)
        result.preservedExternalEdit = pendingExternalEdit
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
            try requireBase()
            guard try currentJournals() == expectedJournals else { throw CheckpointError.incompleteJournal }
            let exists = journalStamp != nil
            if !exists, let base = try? Self.openFile(file, flags: O_RDONLY) {
                basis = ReplayBasis(base: base)
            }
            var bytes = try JSONEncoder().encode(entry)
            bytes.append(0x0A)
            let handle = try Self.openFile(journalFile, flags: exists ? O_RDWR : O_RDWR | O_CREAT | O_EXCL)
            if let journalStamp {
                guard try FileStamp.opened(handle) == journalStamp else { throw CheckpointError.incompleteJournal }
            } else { journalBytes = 0 }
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
            let written = try FileStamp.opened(handle)
            guard written.size == Int64(end) + Int64(bytes.count),
                  try currentJournals() == JournalStamps(legacy: legacyJournalStamp, delta: written)
            else { throw CheckpointError.incompleteJournal }
            try requireBase()
            journalStamp = written
            if written.size <= 1_048_576 { basis?.edits.append(bytes) }
            else { basis = nil }
            journalBytes = Int(written.size)
            if (journalBytes ?? 0) >= nextCompactionBytes {
                // This disk-only pass runs on the writer, after the synchronized
                // edit. No full Contents copy or encoding runs on the input path.
                do {
                    try compactOnQueue()
                    recoveryWarning = nil
                    result.warning = nil
                } catch CheckpointError.changedPrimary {
                    throw CheckpointError.changedPrimary
                } catch CheckpointError.incompleteJournal {
                    // The live model still owns every accepted edit. Never
                    // replace it on disk with a partial replay, even if the
                    // remaining journal entries were individually valid.
                    invalidateJournal(&result)
                } catch {
                    recoveryWarning = "记录已保存，但恢复副本暂时无法更新。"
                    result.warning = recoveryWarning
                    nextCompactionBytes = (journalBytes ?? 0) + 1_048_576
                }
            }
        } catch CheckpointError.incompleteJournal {
            invalidateJournal(&result)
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
            try requireBase(forSnapshot: true)
            let current = try currentJournals()
            let previous = expectedJournals
            let externalLegacy = current.legacy != previous.legacy && current.legacy != nil
            let externalDelta = current.delta != previous.delta && current.delta != nil
            if let original { try preserveLegacy(original, version: legacyVersion) }
            for damaged in damagedJournals { try preserveJournal(damaged) }
            var checkpoint = contents
            checkpoint.clearJournalExclusions()
            var preservedExternalEdit = pendingExternalEdit || contents.preservedExternalEdit
            // A structural undo can restore an older block timestamp. Even
            // a matching, locally written journal can then apply an undone
            // deletion to this exact checkpoint. Check both logs on the
            // snapshot queue, never on the normal incremental input path.
            for (source, stamp) in [(legacyJournalFile, current.legacy), (journalFile, current.delta)] {
                guard stamp != nil else { continue }
                let data = try NotebookPersistence.read(source)
                let digest = Data(SHA256.hash(data: data))
                let excluded = Self.isExcluded(data, from: contents, digest: digest)
                // A writer may have completed a quarantined partial line
                // while the app was closed. On restart the file stamp is
                // already current. An unchanged local undo is still ours.
                let changedExclusion = excluded && !contents.excludedJournalDigests.contains(digest)
                let foreign = changedExclusion || (source == legacyJournalFile ? externalLegacy : externalDelta)
                var candidate = checkpoint
                candidate.clearJournalExclusions()
                let wouldReplay = Self.replay(data, into: &candidate).applied
                if foreign || failure != nil || current != previous || (excluded && preservedExternalEdit) {
                    try preserveJournal(data, digest: digest)
                }
                // Preserve an external truncation byte for byte above,
                // but never exclude an empty prefix from future journals.
                guard !data.isEmpty, foreign || excluded || wouldReplay else { continue }
                if foreign && wouldReplay { preservedExternalEdit = true }
                checkpoint.excludedJournalDigests.append(digest)
                checkpoint.excludedJournalLengths.append(data.count)
            }
            // Commit the replay exclusion together with the authoritative
            // bytes. A crash before mirror repair leaves the original logs in
            // place without letting them edit the new primary on next launch.
            checkpoint.preservedExternalEdit = preservedExternalEdit
            let bytes = try JSONEncoder().encode(checkpoint)
            guard try currentJournals() == current else { throw CheckpointError.incompleteJournal }
            try writePrimary(bytes)
            failure = nil
            result.didWriteSnapshot = true
            pendingExternalEdit = preservedExternalEdit
            result.preservedExternalEdit = preservedExternalEdit
            // A structural save can leave an unchanged block eligible for
            // replay of a foreign delta, even after the primary was replaced.
            // Neither log becomes our baseline merely because we preserved it.
            // Keep the mismatch across retries until both copies are durable
            // and the inspected logs are retired.
            if !externalLegacy { legacyJournalStamp = current.legacy }
            if !externalDelta {
                if journalStamp != current.delta { journalBytes = nil }
                journalStamp = current.delta
            }
            do {
                try write(bytes, to: recoveryFile)
                try clearJournal(expected: current)
                recoveryWarning = nil
                result.warning = nil
            } catch {
                // Later deltas must never append to an excluded prefix:
                // reopening would skip those edits along with the old log.
                if !checkpoint.excludedJournalDigests.isEmpty {
                    result.error = preservedExternalEdit
                        ? "外部增量记录已保留，但恢复副本尚未更新，当前内容需要重试保存。"
                        : "旧增量记录已隔离，但恢复副本尚未更新，当前内容需要重试保存。"
                    failure = result.error
                }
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
        try requireBase()
        let expected = expectedJournals
        guard try currentJournals() == expected else { throw CheckpointError.incompleteJournal }
        var contents = try JSONDecoder().decode(SidebarNotebook.Contents.self, from: NotebookPersistence.read(file))
        try requireBase()
        for (source, stamp) in [(legacyJournalFile, expected.legacy), (journalFile, expected.delta)] {
            guard stamp != nil else { continue }
            let bytes = try NotebookPersistence.read(source)
            let replay = Self.replay(bytes, into: &contents)
            // Leave both snapshots and all log bytes intact until the live
            // model supplies a complete checkpoint. The writer's normal failed
            // write recovery preserves the log before replacing the snapshot.
            if replay.invalid || replay.missingRecord || replay.excluded { throw CheckpointError.incompleteJournal }
        }
        guard try currentJournals() == expected else { throw CheckpointError.incompleteJournal }
        // Only a subsequent, clean checkpoint returns to v6. Do not rewrite
        // the primary a second time after unlinking the quarantined logs.
        contents.clearJournalExclusions()
        try contents.validate()
        let snapshot = try JSONEncoder().encode(contents)
        try writePrimary(snapshot)
        try write(snapshot, to: recoveryFile)
        try clearJournal(expected: expected)
    }

    private func clearJournal(expected: JournalStamps) throws {
        // Never retire either generation if an unobserved log arrived after
        // the snapshot was assembled. Recheck each path before unlinking too.
        guard try currentJournals() == expected else { throw CheckpointError.incompleteJournal }
        if let legacy = expected.legacy {
            guard try FileStamp.at(legacyJournalFile) == legacy else { throw CheckpointError.incompleteJournal }
            if Darwin.unlink(legacyJournalFile.path) != 0 && errno != ENOENT { throw CocoaError(.fileWriteUnknown) }
        }
        legacyJournalStamp = nil
        if let delta = expected.delta {
            guard try FileStamp.at(journalFile) == delta else { throw CheckpointError.incompleteJournal }
            if Darwin.unlink(journalFile.path) != 0 && errno != ENOENT { throw CocoaError(.fileWriteUnknown) }
        }
        journalStamp = nil
        journalBytes = 0
        nextCompactionBytes = 1_048_576
    }

    private func preserveLegacy(_ bytes: Data, version: Int) throws {
        let base = file.deletingLastPathComponent().appendingPathComponent("sidebar-notebook.v\(version)-backup.json")
        let destination: URL
        if FileManager.default.fileExists(atPath: base.path), try NotebookPersistence.read(base) != bytes {
            destination = file.deletingLastPathComponent()
                .appendingPathComponent("sidebar-notebook.v\(version)-backup-" + UUID().uuidString + ".json")
        } else { destination = base }
        if !FileManager.default.fileExists(atPath: destination.path) {
            try bytes.write(to: destination, options: .withoutOverwriting)
            try NotebookPersistence.synchronizeFile(destination)
        }
    }

    private func preserveJournal(_ bytes: Data, digest known: Data? = nil) throws {
        // Reuse only a verified copy across failed retries and restarts.
        let digest = known ?? Data(SHA256.hash(data: bytes))
        let suffix = digest.map { String(format: "%02x", $0) }.joined()
        let folder = file.deletingLastPathComponent()
        var destination = folder.appendingPathComponent("sidebar-notebook.journal-preserved-" + suffix + ".jsonl")
        if FileManager.default.fileExists(atPath: destination.path) {
            if (try? Self.read(destination)) == bytes {
                try Self.synchronizeFile(destination)
                return
            }
            destination = folder.appendingPathComponent("sidebar-notebook.journal-preserved-" + UUID().uuidString + ".jsonl")
        }
        try bytes.write(to: destination, options: .withoutOverwriting)
        try Self.synchronizeFile(destination)
        guard try Self.read(destination) == bytes else { throw CocoaError(.fileWriteUnknown) }
    }

    private func write(_ bytes: Data, to destination: URL) throws {
        _ = try Self.regularFileExists(destination)
        try bytes.write(to: destination, options: .atomic)
        try NotebookPersistence.synchronizeFile(destination)
    }

    // An appended entry depends on the excluded base. Quarantine the whole
    // chain, including its new tail, for both cold reads and the next save.
    private static func isExcluded(_ data: Data, from snapshot: SidebarNotebook.Contents,
                                   digest: Data? = nil) -> Bool {
        matchingExclusion(data, from: snapshot, digest: digest) != nil
    }

    // Keep the original boundary in the recovery offer. Substituting the
    // current digest here would disguise a newly completed external edit as
    // an unchanged local journal before the writer can preserve its bytes.
    private static func matchingExclusion(_ data: Data, from snapshot: SidebarNotebook.Contents,
                                          digest: Data? = nil) -> (digest: Data, length: Int)? {
        let originals = snapshot.excludedJournalDigests
        guard !originals.isEmpty else { return nil }
        let whole = digest ?? Data(SHA256.hash(data: data))
        if originals.contains(whole) { return (whole, data.count) }
        let lengths = snapshot.excludedJournalLengths
        // Keep the exact prefix check even when the old log stopped mid-line.
        for (length, original) in zip(lengths, originals) where length > 0 && length < data.count {
            if Data(SHA256.hash(data: data.prefix(length))) == original { return (original, length) }
        }
        // JSONL permits a final record with LF, CRLF or no terminator. A sync
        // editor can change just that ending before the mirror is repaired.
        // Match only at a real record boundary, without changing any JSON bytes.
        // A digest-only v6 checkpoint also needs every complete prefix checked.
        var hash = SHA256()
        var cursor = data.startIndex
        func matchesBoundary(_ end: Data.Index) -> (digest: Data, length: Int)? {
            guard end > data.startIndex else { return nil }
            let count = end - data.startIndex
            guard lengths.isEmpty || lengths.contains(count + 1) || lengths.contains(count + 2)
            else { return nil }
            hash.update(data: data[cursor..<end])
            cursor = end
            if lengths.isEmpty {
                let raw = Data(hash.finalize())
                if originals.contains(raw) { return (raw, count) }
            }
            for ending in [Data([0x0A]), Data([0x0D]), Data([0x0D, 0x0A])] {
                var candidate = hash
                candidate.update(data: ending)
                let value = Data(candidate.finalize())
                if originals.contains(value) { return (value, count + ending.count) }
            }
            return nil
        }
        for newline in data.indices where data[newline] == 0x0A {
            let hasCR = newline > data.startIndex && data[newline - 1] == 0x0D
            if let match = matchesBoundary(hasCR ? newline - 1 : newline) { return match }
        }
        if let match = matchesBoundary(data.endIndex) { return match }

        // A sync editor can convert every separator, not just the last.
        // Reconstruct the two possible byte streams only for matching. Never
        // rewrite the journal or decode and re-encode its JSON payloads.
        let limit = lengths.max() ?? Int.max
        for separator in [Data([0x0A]), Data([0x0D, 0x0A])] {
            var normalized = SHA256()
            var count = 0
            var start = data.startIndex
            func match() -> (digest: Data, length: Int)? {
                guard count > 0, lengths.isEmpty || lengths.contains(count) else { return nil }
                let value = Data(normalized.finalize())
                return originals.contains(value) ? (value, count) : nil
            }
            while start < data.endIndex {
                let lf = data[start...].firstIndex(of: 0x0A) ?? data.endIndex
                let crlf = lf < data.endIndex && lf > start && data[lf - 1] == 0x0D
                let end = crlf ? lf - 1 : lf
                // A partially written record may have been completed too.
                for length in lengths where length > count && length - count < end - start {
                    var partial = normalized
                    partial.update(data: data[start..<(start + (length - count))])
                    let value = Data(partial.finalize())
                    if originals.contains(value) { return (value, length) }
                }
                normalized.update(data: data[start..<end])
                count += end - start
                if let hit = match() { return hit }
                normalized.update(data: separator)
                count += separator.count
                if let hit = match() { return hit }
                if lf == data.endIndex || count >= limit { break }
                start = lf + 1
            }
        }
        return nil
    }

    // A recovery mirror can predate the primary's quarantine. Read only the
    // independently valid replay rules, never any payload from the damaged file.
    private struct JournalHeader: Decodable {
        private enum Key: CodingKey { case schemaVersion, preservedExternalEdit }
        var rules = SidebarNotebook.Contents()
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            let version = try fields.decode(Int.self, forKey: .schemaVersion)
            guard version == 6 || version == 7 else { throw NotebookStorageError.unsupportedVersion(version) }
            try rules.decodeJournalExclusions(from: decoder, version: version)
            rules.preservedExternalEdit = (try? fields.decode(Bool.self, forKey: .preservedExternalEdit)) == true
            try rules.validate()
        }
    }

    static func retainExclusions(from primary: Data?, journals: [URL: Data],
                                 in mirror: inout SidebarNotebook.Contents) {
        guard !journals.isEmpty, let primary,
              let header = try? JSONDecoder().decode(JournalHeader.self, from: primary),
              !header.rules.excludedJournalDigests.isEmpty else { return }
        // Restrict the union to the exact files in the recovery offer. There
        // are at most two, and both are checked again before committing it.
        let excluded = journals.values.filter { !$0.isEmpty }.compactMap {
            matchingExclusion($0, from: header.rules) ?? matchingExclusion($0, from: mirror)
        }
        guard !excluded.isEmpty else { return }
        mirror.excludedJournalDigests = excluded.map { $0.digest }
        mirror.excludedJournalLengths = excluded.map { $0.length }
        mirror.preservedExternalEdit = mirror.preservedExternalEdit || header.rules.preservedExternalEdit
    }

    static func replay(_ bytes: Data, into contents: inout SidebarNotebook.Contents) -> ReplayResult {
        var result = ReplayResult()
        if isExcluded(bytes, from: contents) {
            result.excluded = true
            return result
        }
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
                    if start == previousLength && length == 0 {
                        block.body.append(contentsOf: replacement)
                    } else {
                        block.body = (block.body as NSString).replacingCharacters(in: edit.range, with: replacement)
                    }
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
