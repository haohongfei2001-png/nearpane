import AppKit
import NearpaneCore
import SwiftUI

/// The registry controls visibility. Private text stays inside the profile and never enters the Host bus.
@MainActor final class NotebookModule: HostModule {
    private let finished: () -> Void
    init(finished: @escaping () -> Void = {}) { self.finished = finished }
    func start() throws {}
    func stop() { finished() }
    func suspend() {}
    func resume() throws {}
    func perform(_ action: ModuleAction) throws {}
    func snapshot() throws -> ModuleProjection { .init(message: "") }
}

/// The active profile owns one continuous notebook, its calculation draft and vocabulary.
@MainActor @Observable final class SidebarNotebook {
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        var title: String
        var done = false
    }
    struct Word: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        let source: String
        let translation: String
        let language: String
        var sourceLanguage: String?
        var providerVersion: String?
        var committedAt: Date?
        var requestID: UUID?
        var sourceSHA256: String?

        var normalizedSource: String {
            source.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
        }
    }
    private let file: URL
    private let recoveryFile: URL
    private let legacyFile: URL
    private let journalFile: URL
    private let legacyJournalFile: URL
    private let migrateOnLoad: Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let timeZone: () -> TimeZone
    @ObservationIgnored private let persistence: NotebookPersistence
    @ObservationIgnored private var saveSequence: UInt64 = 0
    @ObservationIgnored private var completedSaveSequence: UInt64 = 0
    @ObservationIgnored private var snapshotQueued = false
    @ObservationIgnored private var needsSnapshotAfterFailure = false
    private(set) var textRevision: UInt64 = 0
    private var pendingLegacyBackup: Data?
    private var pendingDamagedJournals: [Data] = []
    private var journalNeedsCheckpoint = false
    private var pendingLegacyVersion = 1
    private var hasUnpersistedBlocks = false
    private var recoverableContents: Contents?
    private var blockLocations: [UUID: (day: Int, block: Int)] = [:]
    private var undatedBlockLocations: [UUID: Int] = [:]
    private var taskLocations: [UUID: Int] = [:]
    private var blockRecords: [UUID: Record] = [:]
    @ObservationIgnored var continuousProjectionCache: NotebookTextProjection?
    private(set) var contents = Contents()
    private(set) var issue: String?
    private(set) var readable = true
    private(set) var hasUnsavedChanges = false
    private(set) var recoveryAvailable = false
    // Actual interaction starts the current board session. Merely loading the
    // continuous notebook, its always-present writing block, hover or focus
    // does not. Presentation changes do not terminate an ongoing read/edit.
    private(set) var isUsingBoard = false
    func markBoardInUse() {
        guard readable else { return }
        isUsingBoard = true
    }
    func finishBoardUse() { isUsingBoard = false }
    // A task's live native editor owns this short interaction. Completing a
    // checkbox is not an editing session, and an old editor cannot end a new one.
    private var taskEditorID: ObjectIdentifier?
    var isUsingTasksBoard: Bool { taskEditorID != nil }
    func markTasksBoardInUse(_ editor: NSTextView) {
        guard readable, let window = editor.window, window.isKeyWindow,
              window.firstResponder === editor else { return }
        let identity = ObjectIdentifier(editor)
        if taskEditorID != identity { taskEditorID = identity }
    }
    func finishTasksBoardUse(_ editor: NSTextView) {
        guard taskEditorID == ObjectIdentifier(editor) else { return }
        taskEditorID = nil
    }
    func finishTasksBoardUse() { taskEditorID = nil }
    init(directory: URL, migrateOnLoad: Bool = true,
         now: @escaping () -> Date = Date.init, timeZone: @escaping () -> TimeZone = { .current }) {
        self.migrateOnLoad = migrateOnLoad
        self.now = now
        self.timeZone = timeZone
        persistence = NotebookPersistence(directory: directory)
        file = directory.appendingPathComponent("sidebar-notebook.json")
        recoveryFile = directory.appendingPathComponent("sidebar-notebook.recovery.json")
        legacyFile = directory.appendingPathComponent("sidebar-notebook.v1-backup.json")
        journalFile = directory.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        legacyJournalFile = directory.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        do {
            let data = try Data(contentsOf: file)
            let decoder = JSONDecoder()
            decoder.userInfo[.notebookMigrationDate] =
                (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date ?? Date()
            // A v1 backup carries the only trustworthy signal that some v2 timestamps
            // were generated from a file-level migration date rather than item history.
            decoder.userInfo[.notebookLegacyBackup] = try? Data(contentsOf: legacyFile)
            contents = try decoder.decode(Contents.self, from: data)
            try contents.validate()
            if contents.migratedFromLegacy {
                pendingLegacyBackup = data
                pendingLegacyVersion = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["schemaVersion"] as? Int ?? 1
                hasUnsavedChanges = migrateOnLoad
            }
            replayJournalIfNeeded()
            if migrateOnLoad, pendingLegacyBackup != nil { _ = retrySave() }
        } catch let error as NotebookStorageError {
            readable = false
            issue = error.errorDescription
            if case .unsupportedVersion = error { return }
            findRecoveryCopy()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A missing primary beside an existing recovery copy is not a new notebook.
            if FileManager.default.fileExists(atPath: recoveryFile.path) ||
                FileManager.default.fileExists(atPath: journalFile.path) ||
                FileManager.default.fileExists(atPath: legacyJournalFile.path) {
                readable = false
                issue = "记录文件暂时不可用。恢复副本和增量写入记录均已保留。"
                findRecoveryCopy()
            }
        } catch {
            readable = false
            issue = "暂时无法打开已保存的工具资料。原文件已保留。"
            findRecoveryCopy()
        }
        rebuildBlockIndex()
    }

    func cachedRecord(_ id: UUID) -> Record? { blockRecords[id] }

    func sessionForTextEdit(at instant: Date? = nil) -> WritingSession {
        let instant = instant ?? now()
        if var session = contents.writingSession,
           instant >= session.lastEditedAt,
           instant.timeIntervalSince(session.lastEditedAt) < 30 * 60 {
            session.lastEditedAt = instant
            return session
        }
        let zone = timeZone()
        return WritingSession(startedAt: instant, lastEditedAt: instant,
            localDayKey: Self.localDayKey(for: instant, timeZone: zone), timeZoneIdentifier: zone.identifier)
    }

    @discardableResult func ensureWritingPlaceholder() -> UUID? {
        guard readable else { return nil }
        if let last = notebookRecords.last { return last.id }
        let instant = now(), zone = timeZone()
        let item = Record(body: "", createdAt: instant, updatedAt: instant,
            localDayKey: Self.localDayKey(for: instant, timeZone: zone),
            timeZoneIdentifier: zone.identifier, joinsPrevious: true)
        contents.appendForSidebar(item, at: instant)
        rebuildBlockIndex()
        // An empty placeholder is editor state, not user content. Do not write
        // it or migrate a legacy file merely because the panel calculated layout.
        hasUnpersistedBlocks = true
        return item.id
    }

    /// Panel geometry may instantiate the lazy notebook while the module is
    /// disabled. Commit migration and replayed journal changes only when opened.
    @discardableResult func activate() -> Bool {
        guard readable else { return false }
        guard contents.migratedFromLegacy || pendingLegacyBackup != nil || hasUnsavedChanges else { return true }
        hasUnsavedChanges = true
        return retrySave()
    }

    func rebuildBlockIndex() {
        textRevision &+= 1
        continuousProjectionCache = nil
        var locations: [UUID: (day: Int, block: Int)] = [:]
        var undatedLocations: [UUID: Int] = [:]
        var records: [UUID: Record] = [:]
        var tasks: [UUID: Int] = [:]
        for (dayIndex, day) in contents.days.enumerated() {
            for (blockIndex, block) in day.blocks.enumerated() {
                locations[block.id] = (dayIndex, blockIndex)
                records[block.id] = block
            }
        }
        for (index, block) in contents.undatedBlocks.enumerated() {
            undatedLocations[block.id] = index
            records[block.id] = block
        }
        for (index, block) in contents.taskRecords.enumerated() {
            tasks[block.id] = index
            records[block.id] = block
        }
        taskLocations = tasks
        blockLocations = locations
        undatedBlockLocations = undatedLocations
        blockRecords = records
    }

    func words(matching query: String) -> [Word] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return contents.words }
        return contents.words.filter { $0.source.localizedStandardContains(term) || $0.translation.localizedStandardContains(term) }
    }

    /// A saved answer can stand on its own only for the same text and known translation direction.
    func savedTranslation(for source: String, from: String, to: String) -> String? {
        guard readable else { return nil }
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let answers = Set(contents.words.compactMap { word -> String? in
            guard word.sourceLanguage == from, word.language == to,
                  word.source.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return nil }
            let answer = word.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            return answer.isEmpty ? nil : answer
        })
        return answers.count == 1 ? answers.first : nil
    }

    func diskWord(for request: UUID) throws -> Word? {
        do {
            return try JSONDecoder().decode(Contents.self, from: Data(contentsOf: file)).words.first { $0.requestID == request }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    func commit(_ request: TranslationRequest, answer: String, from: String, to: String, provider: String) throws -> Word {
        if let saved = try diskWord(for: request.id) { return saved }
        let word = Word(source: request.source, translation: answer, language: to, sourceLanguage: from,
                        providerVersion: provider, committedAt: Date(), requestID: request.id, sourceSHA256: request.hash)
        guard edit({ data in
            data.words.removeAll { $0.normalizedSource == word.normalizedSource && $0.language == to &&
                $0.sourceLanguage == from && $0.providerVersion == provider }
            data.words.insert(word, at: 0)
        }), let readback = try diskWord(for: request.id), readback == word else { throw CocoaError(.fileWriteUnknown) }
        return readback
    }

    @discardableResult func edit(asynchronously: Bool = false, _ body: (inout Contents) -> Void) -> Bool {
        guard readable else { return false }
        var next = contents
        body(&next)
        guard next != contents || hasUnsavedChanges else { return true }
        do { try next.validate() }
        catch { issue = "无法保存这次更改：" + error.localizedDescription; return false }
        // Keep the user's text visible if a disk write fails; retry never needs retyping.
        contents = next
        rebuildBlockIndex()
        hasUnsavedChanges = true
        return asynchronously ? enqueueSnapshot() : retrySave()
    }

    /// A native edit supplies its UTF-16 range, so ordinary typing neither scans
    /// the full document nor serializes the complete daily block. The synchronous
    /// path remains available for explicit data operations and older callers.
    @discardableResult func journalUpdateRecord(_ id: UUID, body: String,
        change: NotebookTextChange? = nil, asynchronously: Bool = false) -> Bool {
        guard readable, var current = blockRecords[id] else { return false }
        if change == nil, current.body == body { return asynchronously || finishSavingSynchronously() }
        let edit = change ?? NotebookTextProjection.difference(from: current.body, to: body)
        guard edit.isValid(in: current.body) else { return false }
        let previousUpdatedAt = current.updatedAt
        let previousLength = (current.body as NSString).length
        let instant = now()
        let session = current.kind == .note ? sessionForTextEdit(at: instant) : nil
        let updatedAt = Date(timeIntervalSinceReferenceDate:
            max(instant.timeIntervalSinceReferenceDate, previousUpdatedAt.timeIntervalSinceReferenceDate.nextUp))
        if let location = blockLocations[id] {
            contents.days[location.day].blocks[location.block].body = body
            contents.days[location.day].blocks[location.block].updatedAt = updatedAt
        } else if let index = undatedBlockLocations[id] {
            contents.undatedBlocks[index].body = body
            contents.undatedBlocks[index].updatedAt = updatedAt
        } else if let index = taskLocations[id] {
            contents.taskRecords[index].body = body
            contents.taskRecords[index].updatedAt = updatedAt
        } else { return false }
        current.body = body
        current.updatedAt = updatedAt
        blockRecords[id] = current
        if let session { contents.writingSession = session }
        continuousProjectionCache = nil
        textRevision &+= 1
        hasUnsavedChanges = true

        if hasUnpersistedBlocks || needsSnapshotAfterFailure ||
            (pendingLegacyBackup != nil && !snapshotQueued) {
            return asynchronously ? enqueueSnapshot() : retrySave()
        }
        saveSequence &+= 1
        let sequence = saveSequence
        let entry = NotebookJournalEntry(blockID: id, change: edit,
            previousUpdatedAt: previousUpdatedAt, previousLength: previousLength, updatedAt: updatedAt,
            writingSession: session)
        if asynchronously {
            persistence.enqueue(entry, sequence: sequence) { [weak self] result in self?.completeSave(result) }
            return true
        }
        let result = persistence.append(entry, sequence: sequence)
        completeSave(result)
        return result.error == nil
    }

    /// Save completion is tied to the queued operation, not to a delay or a UI
    /// callback. A late successful write cannot mark newer text as saved.
    private func completeSave(_ result: NotebookPersistence.Result) {
        guard result.sequence >= completedSaveSequence else { return }
        completedSaveSequence = result.sequence
        if let error = result.error {
            needsSnapshotAfterFailure = true
            hasUnsavedChanges = true
            issue = "保存失败：" + error
        } else {
            if result.sequence == saveSequence {
                hasUnsavedChanges = false
                needsSnapshotAfterFailure = false
            }
            if result.didWriteSnapshot {
                pendingLegacyBackup = nil
                pendingDamagedJournals = []
                journalNeedsCheckpoint = false
                contents.migratedFromLegacy = false
            }
            issue = result.warning
        }
    }

    @discardableResult private func enqueueSnapshot() -> Bool {
        saveSequence &+= 1
        snapshotQueued = true
        hasUnpersistedBlocks = false
        needsSnapshotAfterFailure = false
        hasUnsavedChanges = true
        persistence.enqueueSnapshot(contents, original: pendingLegacyBackup, legacyVersion: pendingLegacyVersion,
            damagedJournals: pendingDamagedJournals, sequence: saveSequence) { [weak self] result in self?.completeSave(result) }
        return true
    }

    @discardableResult func retrySave() -> Bool {
        guard readable else { return false }
        saveSequence &+= 1
        let result = persistence.save(contents, original: pendingLegacyBackup,
            legacyVersion: pendingLegacyVersion, damagedJournals: pendingDamagedJournals, sequence: saveSequence)
        if result.error == nil {
            hasUnpersistedBlocks = false
            contents.migratedFromLegacy = false
        }
        completeSave(result)
        return result.error == nil
    }

    /// Used at shutdown/profile release. The queue is drained before deciding
    /// whether a failed write needs one complete retry; no edit is abandoned.
    @discardableResult func finishSaving() async -> Bool {
        var retriedFailure = false
        while true {
            let result = await persistence.flush()
            if let result { completeSave(result) }
            guard hasUnsavedChanges else { return true }
            guard readable else { return false }
            if needsSnapshotAfterFailure || result?.error != nil {
                guard !retriedFailure else { return false }
                retriedFailure = true
                _ = enqueueSnapshot()
            } else if result == nil || result!.sequence == saveSequence {
                // A migrated/structurally changed document can be dirty without
                // an outstanding journal request yet.
                _ = enqueueSnapshot()
            }
            // New typing may have arrived while the previous barrier was in
            // flight. Drain those accepted edits instead of treating them as a
            // disk failure or unnecessarily encoding another full snapshot.
        }
    }

    @discardableResult func finishSavingSynchronously() -> Bool {
        if let result = persistence.flushSynchronously() { completeSave(result) }
        return !hasUnsavedChanges || retrySave()
    }

    /// Recovery is explicit, so an unreadable or newer primary is never silently overwritten.
    @discardableResult func recoverLastSavedCopy() -> Bool {
        guard !readable, recoveryAvailable, let recovered = recoverableContents else { return false }
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                let preserved = file.deletingLastPathComponent()
                    .appendingPathComponent("sidebar-notebook.unreadable-" + UUID().uuidString + ".json")
                try FileManager.default.copyItem(at: file, to: preserved)
            }
            saveSequence &+= 1
            let result = persistence.save(recovered, original: nil, legacyVersion: 1,
                damagedJournals: pendingDamagedJournals, sequence: saveSequence)
            guard result.error == nil else {
                issue = "暂时无法恢复记录：" + (result.error ?? "")
                return false
            }
            completeSave(result)
            contents = recovered
            rebuildBlockIndex()
            readable = true
            hasUnsavedChanges = false
            recoveryAvailable = false
            recoverableContents = nil
            issue = nil
            return true
        } catch { issue = "暂时无法恢复记录：" + error.localizedDescription; return false }
    }

    private func findRecoveryCopy() {
        guard let data = try? Data(contentsOf: recoveryFile),
              var recovered = try? JSONDecoder().decode(Contents.self, from: data) else { return }
        guard applyJournal(to: &recovered) != nil,
              (try? recovered.validate()) != nil else { return }
        recoverableContents = recovered
        recoveryAvailable = true
    }

    @discardableResult private func applyJournal(to target: inout Contents) -> Bool? {
        var applied = false
        // Replay the former full-body journal first. A v5 snapshot already
        // contains those entries; timestamps make interrupted upgrades idempotent.
        for source in [legacyJournalFile, journalFile] {
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            let data: Data
            do { data = try Data(contentsOf: source) }
            catch {
                // An unreadable log may contain newer text than the checkpoint.
                // Never treat a read error as an empty log and then clear it.
                readable = false
                issue = "暂时无法读取增量保存的正文，原文件和恢复副本均已保留。"
                return nil
            }
            guard !data.isEmpty else { continue }
            let result = NotebookPersistence.replay(data, into: &target)
            applied = applied || result.applied
            if result.invalid {
                let preserved = source.deletingLastPathComponent()
                    .appendingPathComponent("sidebar-notebook.journal-preserved-" + UUID().uuidString + ".jsonl")
                journalNeedsCheckpoint = true
                needsSnapshotAfterFailure = true
                do {
                    try data.write(to: preserved, options: .withoutOverwriting)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: preserved.path)
                    try synchronizeFile(preserved)
                } catch {
                    // Neither journal may be cleared until the original bytes
                    // have been preserved. The writer retries these copies first.
                    pendingDamagedJournals.append(data)
                }
            }
        }
        return applied
    }

    private func replayJournalIfNeeded() {
        var replayed = contents
        guard let applied = applyJournal(to: &replayed), applied || journalNeedsCheckpoint else { return }
        do {
            try replayed.validate()
            contents = replayed
            rebuildBlockIndex()
            hasUnsavedChanges = true
            if migrateOnLoad { _ = retrySave() }
        } catch {
            issue = "增量写入记录无法合并：" + error.localizedDescription
            hasUnsavedChanges = true
        }
    }

    private func synchronizeFile(_ destination: URL) throws {
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        try handle.synchronize()
    }
}

/// A numeric expression in the note never executes code or resolves variable names.
enum NoteArithmetic {
    private enum ParseError: Error { case invalid }
    static func result(_ text: String) -> String? {
        var parser = Parser(input: Array(text.replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-")))
        guard let number = try? parser.expression(), parser.next == nil, !number.isNaN else { return nil }
        return NSDecimalNumber(decimal: number).stringValue
    }
    private struct Parser {
        let input: [Character]
        var position = 0
        var depth = 0
        var next: Character? {
            mutating get {
                while position < input.count && input[position].isWhitespace { position += 1 }
                return position < input.count ? input[position] : nil
            }
        }
        mutating func expression() throws -> Decimal {
            var value = try term()
            while let op = next, op == "+" || op == "-" {
                position += 1
                let other = try term()
                value = op == "+" ? value + other : value - other
            }
            return value
        }
        mutating func term() throws -> Decimal {
            var value = try factor()
            while let op = next, op == "*" || op == "/" {
                position += 1
                let other = try factor()
                guard op != "/" || other != 0 else { throw ParseError.invalid }
                value = op == "*" ? value * other : value / other
            }
            return value
        }
        mutating func factor() throws -> Decimal {
            var negative = false
            while let op = next, op == "-" || op == "+" {
                if op == "-" { negative.toggle() }
                position += 1
            }
            let value: Decimal
            if next == "(" {
                guard depth < 64 else { throw ParseError.invalid }
                position += 1
                depth += 1
                value = try expression()
                guard next == ")" else { throw ParseError.invalid }
                position += 1
                depth -= 1
            } else {
                let start = position
                while position < input.count && ("0123456789.".contains(input[position])) { position += 1 }
                let token = String(input[start..<position])
                guard token.contains(where: { $0.isNumber }), token.filter({ $0 == "." }).count <= 1,
                      let parsed = Decimal(string: token, locale: Locale(identifier: "en_US_POSIX")) else { throw ParseError.invalid }
                value = parsed
            }
            return negative ? -value : value
        }
    }
}

private typealias NotebookState<T> = State<T>

struct WordbookSection: View {
    let notebook: SidebarNotebook
    @NotebookState private var query = ""

    var body: some View {
        DisclosureGroup("单词本") {
            if !notebook.readable {
                Text(notebook.issue ?? "暂时无法打开单词本。").font(.caption)
            } else if notebook.contents.words.isEmpty {
                Text("尚无查询记录").font(.caption)
            } else {
                HStack {
                    TextField("查找原文或译文", text: $query)
                        .accessibilityIdentifier("wordbook-search")
                    if !query.isEmpty {
                        Button("清除搜索") { query = "" }.buttonStyle(.borderless)
                    }
                }
                let matches = notebook.words(matching: query)
                if matches.isEmpty { Text("没有匹配的词条").font(.caption) }
                ForEach(matches) { word in
                    LabeledContent(word.source, value: word.translation).textSelection(.enabled)
                }
            }
        }
    }
}
