import AppKit
import Darwin
import NearpaneCore
import SwiftUI

/// The registry controls visibility. Private text stays inside the profile and never enters the Host bus.
@MainActor final class NotebookModule: HostModule {
    func start() throws {}
    func stop() {}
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
    @ObservationIgnored private let persistence: NotebookPersistence
    @ObservationIgnored let exportWriter = NotebookExport.Writer()
    @ObservationIgnored private var saveSequence: UInt64 = 0
    @ObservationIgnored private var completedSaveSequence: UInt64 = 0
    @ObservationIgnored private var snapshotQueued = false
    @ObservationIgnored private var needsSnapshotAfterFailure = false
    private(set) var textRevision: UInt64 = 0
    private(set) var taskRevision: UInt64 = 0
    // A new blank row is transient. A cleared row overlays the last saved
    // body only while editing. Only an explicit deletion removes the record.
    private(set) var taskDrafts: [Record] = []
    private var pendingLegacyBackup: Data?
    private var pendingDamagedJournals: [Data] = []
    private var journalNeedsCheckpoint = false
    private var pendingLegacyVersion = 1
    private var hasUnpersistedBlocks = false
    private struct RecoveryInputs: Equatable {
        let primary: Data?
        let backup: Data
        let journals: [URL: Data]
    }
    private var recovery: (contents: Contents, inputs: RecoveryInputs)?
    private var blockLocations: [UUID: (day: Int, block: Int)] = [:]
    private var undatedBlockLocations: [UUID: Int] = [:]
    private var taskLocations: [UUID: Int] = [:]
    private var noteRecords: [UUID: Record] = [:]
    private var taskRecordsByID: [UUID: Record] = [:]
    @ObservationIgnored var continuousProjectionCache: NotebookTextProjection?
    @ObservationIgnored let editingPosition = NotebookTextEditor.Position()
    @ObservationIgnored lazy var taskRecovery = TaskRecovery(notebook: self)
    @ObservationIgnored let taskEditors = NSHashTable<NotebookTextEditor.TextView>.weakObjects()
    @ObservationIgnored let documentHistory = NotebookDocumentHistory()
    @ObservationIgnored var lastStructuralEdit: NotebookStructuralEdit?
    private(set) var contents = Contents()
    private var storageIssue: String?
    var hasPreservedExternalEdit: Bool { contents.preservedExternalEdit }
    var hasPartialJournalRecovery: Bool { contents.partialJournalRecovery }
    var issue: String? {
        let recovery = hasPartialJournalRecovery
            ? "增量记录受损，正文可能不完整。原始记录已保留。" : nil
        let conflict = hasPreservedExternalEdit ? "另有一份外部编辑记录已单独保留，未自动合并。" : nil
        let messages = [storageIssue, recovery, conflict].compactMap { $0 }
        return messages.isEmpty ? nil : messages.joined(separator: "\n")
    }
    private(set) var readable = true
    private(set) var hasUnsavedChanges = false
    private(set) var recoveryAvailable = false
    private var isolated: NotebookExport.Isolated?
    var isolatedNotes: NotebookExport.Snapshot? { isolated?.notes }
    var isolatedTasks: NotebookExport.Snapshot? { isolated?.tasks }
    var retainedIsolatedWriting: NotebookExport.Isolated? { isolated }
    var recoveryScope: String? {
        guard recoveryAvailable, let saved = recovery?.contents else { return nil }
        let noteCount = saved.days.reduce(saved.undatedBlocks.count) { $0 + $1.blocks.count }
        return "恢复将一起替换记事本（\(noteCount) 段）、待办（\(saved.taskRecords.count) 项）、生词本（\(saved.words.count) 条）和计算草稿。"
    }
    init(directory: URL, migrateOnLoad: Bool = true) {
        self.migrateOnLoad = migrateOnLoad
        persistence = NotebookPersistence(directory: directory)
        file = directory.appendingPathComponent("sidebar-notebook.json")
        recoveryFile = directory.appendingPathComponent("sidebar-notebook.recovery.json")
        legacyFile = directory.appendingPathComponent("sidebar-notebook.v1-backup.json")
        journalFile = directory.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        legacyJournalFile = directory.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        documentHistory.notebook = self
        do {
            let data = try persistence.readPrimary()
            contents = try Self.decodePrimary(data, file: file, legacyFile: legacyFile)
            if contents.migratedFromLegacy {
                pendingLegacyBackup = data
                pendingLegacyVersion = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["schemaVersion"] as? Int ?? 1
                hasUnsavedChanges = migrateOnLoad
            }
            replayJournalIfNeeded()
            if migrateOnLoad, pendingLegacyBackup != nil { _ = retrySave() }
        } catch let error as NotebookStorageError {
            readable = false
            storageIssue = error.errorDescription
            if case .unsupportedVersion = error { return }
            isolated = try? NotebookExport.isolated(from: file, journals: [legacyJournalFile, journalFile])
            findRecoveryCopy()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A missing primary beside an existing recovery copy is not a new notebook.
            if !Self.isNewProfile(directory) {
                readable = false
                storageIssue = "记录文件暂时不可用。恢复副本和增量写入记录均已保留。"
                findRecoveryCopy()
            }
        } catch {
            readable = false
            storageIssue = "暂时无法打开已保存的工具资料。原文件已保留。"
            isolated = try? NotebookExport.isolated(from: file, journals: [legacyJournalFile, journalFile])
            findRecoveryCopy()
        }
        rebuildBlockIndex()
    }

    private nonisolated static func decodePrimary(_ data: Data, file: URL, legacyFile: URL) throws -> Contents {
        let decoder = JSONDecoder()
        decoder.userInfo[.notebookMigrationDate] =
            (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date ?? Date()
        // A v1 backup carries the only trustworthy signal that some v2 timestamps
        // were generated from a file-level migration date rather than item history.
        decoder.userInfo[.notebookLegacyBackup] = legacyFile
        decoder.userInfo[.notebookMigrationSource] = data
        let contents = try decoder.decode(Contents.self, from: data)
        try contents.validate()
        return contents
    }

    // Only a proven absence is empty. A dangling link, denied access or a surviving
    // recovery file must never let either the reader or writer assume a fresh profile.
    private nonisolated static func definitelyAbsent(_ url: URL) -> Bool {
        var info = stat()
        return url.path.withCString { Darwin.lstat($0, &info) != 0 && errno == ENOENT }
    }

    private nonisolated static func isNewProfile(_ directory: URL) -> Bool {
        ["sidebar-notebook.json", "sidebar-notebook.v1-backup.json", "sidebar-notebook.recovery.json",
         "sidebar-notebook.journal-v1.jsonl", "sidebar-notebook.journal-v2.jsonl"].allSatisfy {
            definitelyAbsent(directory.appendingPathComponent($0))
        }
    }

    /// A cold history lookup must not instantiate a writer, migrate a file or
    /// create recovery sidecars. Replay only in memory, in normal storage order.
    nonisolated static func retainedContents(in directory: URL) throws -> Contents {
        let file = directory.appendingPathComponent("sidebar-notebook.json")
        let legacy = directory.appendingPathComponent("sidebar-notebook.v1-backup.json")
        let journals = ["sidebar-notebook.journal-v1.jsonl", "sidebar-notebook.journal-v2.jsonl"]
            .map { directory.appendingPathComponent($0) }
        return try NotebookPersistence.withUnchangedFiles([file] + journals) {
            if isNewProfile(directory) { return Contents() }
            var contents = try decodePrimary(NotebookPersistence.read(file), file: file, legacyFile: legacy)
            for url in journals {
                guard try NotebookPersistence.regularFileExists(url) else { continue }
                let result = NotebookPersistence.replay(try NotebookPersistence.read(url), into: &contents)
                if result.invalid { contents.partialJournalRecovery = true }
            }
            try contents.validate()
            return contents
        }
    }

    func cachedRecord(_ id: UUID) -> Record? {
        if let draft = taskDrafts.first(where: { $0.id == id }) {
            return taskRecordsByID[id].map { $0.presentingTaskDraft(draft) } ?? draft
        }
        return noteRecords[id] ?? taskRecordsByID[id]
    }

    // A cleared saved row is still an edit, never a reusable empty task.
    var unstartedTaskID: UUID? {
        taskDrafts.first { $0.isEmpty && taskRecordsByID[$0.id] == nil }?.id
    }

    func stageTask(_ item: Record) {
        taskDrafts.removeAll { $0.id == item.id }
        taskDrafts.append(item)
        taskRevision &+= 1
    }

    func discardTaskDraft(_ id: UUID) {
        guard let index = taskDrafts.firstIndex(where: { $0.id == id }) else { return }
        taskDrafts.remove(at: index)
        taskRevision &+= 1
    }

    func endTaskEditing(_ id: UUID) {
        discardTaskDraft(id)
    }

    private func finishClearedTasks() {
        for draft in taskDrafts where taskRecordsByID[draft.id] != nil { endTaskEditing(draft.id) }
    }

    /// Acknowledgement changes only the notice, never the retained journal.
    @discardableResult func acknowledgePartialJournalRecovery() -> Bool {
        guard readable, hasPartialJournalRecovery || hasPreservedExternalEdit, !hasUnsavedChanges else { return false }
        if hasPreservedExternalEdit { persistence.acknowledgeExternalEdit() }
        return edit(asynchronously: true) {
            $0.preservedExternalEdit = false
            $0.partialJournalRecovery = false
        }
    }

    func revealPreservedJournalRecords() {
        let directory = journalFile.deletingLastPathComponent()
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        if files.isEmpty { NSWorkspace.shared.open(directory) }
        else { NSWorkspace.shared.activateFileViewerSelecting(files) }
    }

    @discardableResult func ensureWritingPlaceholder() -> UUID? {
        guard readable else { return nil }
        let now = Date()
        let today = Self.localDayKey(for: now)
        if let day = contents.days.last, day.dateKey == today,
           day.timeZoneIdentifier == TimeZone.current.identifier,
           let last = day.blocks.last, last.kind == .note { return last.id }
        let item = Record(body: "", createdAt: now, updatedAt: now, joinsPrevious: true)
        contents.appendForSidebar(item, at: now)
        rebuildBlockIndex(tasksChanged: false)
        // An empty placeholder is editor state, not user content. Do not write
        // it or migrate a legacy file merely because the panel calculated layout.
        hasUnpersistedBlocks = true
        return item.id
    }

    /// Panel geometry may instantiate the lazy notebook while the module is
    /// disabled. Commit migration and replayed journal changes only when opened.
    @discardableResult func activate(asynchronously: Bool = false) -> Bool {
        guard readable else { return false }
        guard contents.migratedFromLegacy || pendingLegacyBackup != nil || hasUnsavedChanges else { return true }
        // A newly mounted surface must not drain the shared writer or enqueue
        // another full checkpoint just because accepted input is still saving.
        if asynchronously, saveSequence > completedSaveSequence, !needsSnapshotAfterFailure { return true }
        hasUnsavedChanges = true
        return retrySave(asynchronously: asynchronously)
    }

    func rebuildBlockIndex(notesChanged: Bool = true, tasksChanged: Bool = true) {
        // Structural work in one board must not traverse or invalidate the
        // other board’s history. Both domains still share the same saved snapshot.
        if notesChanged {
            textRevision &+= 1
            continuousProjectionCache = nil
            blockLocations.removeAll(keepingCapacity: true)
            undatedBlockLocations.removeAll(keepingCapacity: true)
            noteRecords.removeAll(keepingCapacity: true)
            for (dayIndex, day) in contents.days.enumerated() {
                for (blockIndex, block) in day.blocks.enumerated() {
                    blockLocations[block.id] = (dayIndex, blockIndex)
                    noteRecords[block.id] = block
                }
            }
            for (index, block) in contents.undatedBlocks.enumerated() {
                undatedBlockLocations[block.id] = index
                noteRecords[block.id] = block
            }
        }
        if tasksChanged {
            taskRevision &+= 1
            taskLocations.removeAll(keepingCapacity: true)
            taskRecordsByID.removeAll(keepingCapacity: true)
            for (index, block) in contents.taskRecords.enumerated() {
                taskLocations[block.id] = index
                taskRecordsByID[block.id] = block
            }
        }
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
            return try JSONDecoder().decode(Contents.self, from: NotebookPersistence.read(file)).words.first { $0.requestID == request }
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
        catch { storageIssue = "无法保存这次更改：" + error.localizedDescription; return false }
        // Keep the user's text visible if a disk write fails; retry never needs retyping.
        let notesChanged = next.notebookID != contents.notebookID ||
            next.days != contents.days || next.undatedBlocks != contents.undatedBlocks
        let tasksChanged = next.taskRecords != contents.taskRecords
        contents = next
        rebuildBlockIndex(notesChanged: notesChanged, tasksChanged: tasksChanged)
        hasUnsavedChanges = true
        return asynchronously ? enqueueSnapshot() : retrySave()
    }

    /// A native edit supplies its UTF-16 range, so ordinary typing neither scans
    /// the full document nor serializes the complete daily block. The synchronous
    /// path remains available for explicit data operations and older callers.
    @discardableResult func journalUpdateRecord(_ id: UUID, body: String,
        change: NotebookTextChange? = nil, asynchronously: Bool = false,
        at now: Date = Date(), timeZone: TimeZone = .current) -> Bool {
        guard readable, var current = noteRecords[id] ?? taskRecordsByID[id] else { return false }
        if change == nil, current.body.utf16.elementsEqual(body.utf16) { return asynchronously || finishSavingSynchronously() }
        let edit = change ?? NotebookTextProjection.difference(from: current.body, to: body)
        guard edit.isValid(in: current.body) else { return false }
        if edit.range.length == 0, edit.replacement.isEmpty { return true }
        if current.kind == .note { contents.writingSession = writingSessionForEdit(at: now, timeZone: timeZone) }
        let previousUpdatedAt = current.updatedAt
        let previousLength = (current.body as NSString).length
        let updatedAt = Date(timeIntervalSinceReferenceDate:
            max(now.timeIntervalSinceReferenceDate, previousUpdatedAt.timeIntervalSinceReferenceDate.nextUp))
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
        if current.kind == .note {
            noteRecords[id] = current
            continuousProjectionCache = nil
            textRevision &+= 1
        } else {
            taskRecordsByID[id] = current
            taskRevision &+= 1
        }
        hasUnsavedChanges = true

        if hasUnpersistedBlocks || needsSnapshotAfterFailure ||
            (pendingLegacyBackup != nil && !snapshotQueued) {
            return asynchronously ? enqueueSnapshot() : retrySave()
        }
        saveSequence &+= 1
        let sequence = saveSequence
        let entry = NotebookJournalEntry(blockID: id, change: edit,
            previousUpdatedAt: previousUpdatedAt, previousLength: previousLength, updatedAt: updatedAt,
            writingSession: current.kind == .note ? contents.writingSession : nil)
        if asynchronously {
            persistence.enqueue(entry, sequence: sequence) { [weak self] result in self?.completeSave(result) }
            return true
        }
        let result = persistence.append(entry, sequence: sequence)
        completeSave(result)
        return result.error == nil
    }

    /// Called by the native undo group's companion action after AppKit has
    /// finished all character edits. Its final text may include ordinary edits
    /// made before/after the structural change within the same undo group.
    func restoreContinuousUndo(_ records: [Record], text: String) {
        guard readable else { return }
        contents.records = records + contents.taskRecords
        rebuildBlockIndex()
        hasUnpersistedBlocks = true
        hasUnsavedChanges = true
        let projection = continuousProjection
        if projection.text.utf16.elementsEqual(text.utf16) {
            let session = writingSessionForEdit(at: Date(), timeZone: .current)
            _ = edit(asynchronously: true) { $0.writingSession = session }
        } else {
            var change = projection.difference(from: text)
            change.isUndoRedo = true
            _ = applyContinuousEdit(change, text: text, asynchronously: true)
        }
    }

    /// Save completion is tied to the queued operation, not to a delay or a UI
    /// callback. A late successful write cannot mark newer text as saved.
    private func completeSave(_ result: NotebookPersistence.Result) {
        guard result.sequence >= completedSaveSequence else { return }
        let newCompletion = result.sequence > completedSaveSequence
        completedSaveSequence = result.sequence
        if newCompletion && result.preservedExternalEdit { contents.preservedExternalEdit = true }
        if let error = result.error {
            needsSnapshotAfterFailure = true
            hasUnsavedChanges = true
            storageIssue = "保存失败：" + error
            if result.requiresAuthoritativeCheckpoint, result.sequence == saveSequence {
                // Queue exactly the latest full document after a corrupted
                // compaction. A subsequent failed snapshot stays retryable;
                // do not loop on a broken disk or discard accepted input.
                _ = enqueueSnapshot()
            }
        } else {
            if result.sequence == saveSequence {
                hasUnsavedChanges = false
                needsSnapshotAfterFailure = false
            }
            if result.didWriteSnapshot {
                pendingLegacyBackup = nil
                pendingDamagedJournals = []
                journalNeedsCheckpoint = false
                contents.clearJournalExclusions()
                contents.migratedFromLegacy = false
            }
            storageIssue = result.warning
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

    @discardableResult func retrySave(asynchronously: Bool = false) -> Bool {
        guard readable else { return false }
        if asynchronously { return enqueueSnapshot() }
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
        finishClearedTasks()
        var retriedFailure = false
        while true {
            let result = await persistence.flush()
            if let result { completeSave(result) }
            guard hasUnsavedChanges else { return true }
            guard readable else { return false }
            if let result, result.sequence < saveSequence { continue }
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
        finishClearedTasks()
        if let result = persistence.flushSynchronously() { completeSave(result) }
        return !hasUnsavedChanges || retrySave()
    }

    /// Recovery is explicit, so an unreadable or newer primary is never silently overwritten.
    @discardableResult func recoverLastSavedCopy() -> Bool {
        guard !readable, recoveryAvailable, let recovery else { return false }
        let recovered = recovery.contents
        do {
            // A recovery prompt can stay open while the original is repaired,
            // the backup advances, or another editor appends a journal entry.
            // Never replace files that were not part of the offered recovery.
            guard try recoveryInputs() == recovery.inputs else {
                storageIssue = "资料已更新，未覆盖现有记录。请重新打开 Nearpane 读取最新内容。"
                recoveryAvailable = false
                self.recovery = nil
                isolated = nil
                return false
            }
            if let original = recovery.inputs.primary {
                let preserved = file.deletingLastPathComponent()
                    .appendingPathComponent("sidebar-notebook.unreadable-" + UUID().uuidString + ".json")
                try original.write(to: preserved, options: .withoutOverwriting)
                try NotebookPersistence.synchronizeFile(preserved)
            }
            saveSequence &+= 1
            let result = persistence.save(recovered, original: nil, legacyVersion: 1,
                damagedJournals: pendingDamagedJournals, sequence: saveSequence)
            guard result.error == nil else {
                storageIssue = "暂时无法恢复记录：" + (result.error ?? "")
                return false
            }
            contents = recovered
            completeSave(result)
            rebuildBlockIndex()
            readable = true
            hasUnsavedChanges = false
            recoveryAvailable = false
            self.recovery = nil
            isolated = nil
            storageIssue = result.warning
            return true
        } catch { storageIssue = "暂时无法恢复记录：" + error.localizedDescription; return false }
    }

    private func recoveryInputs() throws -> RecoveryInputs {
        let primary = try NotebookPersistence.regularFileExists(file) ? NotebookPersistence.read(file) : nil
        guard try NotebookPersistence.regularFileExists(recoveryFile) else { throw NotebookStorageError.invalidContents }
        var journals = [URL: Data]()
        for url in [legacyJournalFile, journalFile] where try NotebookPersistence.regularFileExists(url) {
            journals[url] = try NotebookPersistence.read(url)
        }
        return try RecoveryInputs(primary: primary, backup: NotebookPersistence.read(recoveryFile), journals: journals)
    }

    private func findRecoveryCopy() {
        guard let inputs = try? recoveryInputs(),
              var recovered = try? JSONDecoder().decode(Contents.self, from: inputs.backup) else { return }
        NotebookPersistence.retainExclusions(from: inputs.primary, journals: inputs.journals, in: &recovered)
        guard applyJournal(to: &recovered, snapshots: inputs.journals) != nil,
              (try? recovered.validate()) != nil else { return }
        if !pendingDamagedJournals.isEmpty {
            storageIssue = "恢复副本只能还原部分记录。恢复时将保留原始增量记录。"
        }
        recovery = (recovered, inputs)
        recoveryAvailable = true
    }

    @discardableResult private func applyJournal(to target: inout Contents, snapshots: [URL: Data]? = nil) -> Bool? {
        var applied = false
        // Replay the former full-body journal first. A v5 snapshot already
        // contains those entries; timestamps make interrupted upgrades idempotent.
        for source in [legacyJournalFile, journalFile] {
            let data: Data
            do {
                if let snapshots {
                    guard let saved = snapshots[source] else { continue }
                    data = saved
                } else {
                    guard try NotebookPersistence.regularFileExists(source) else { continue }
                    data = try NotebookPersistence.read(source)
                }
            }
            catch {
                // An unreadable log may contain newer text than the checkpoint.
                // Never treat a read error as an empty log and then clear it.
                readable = false
                storageIssue = "暂时无法读取增量保存的正文，原文件和恢复副本均已保留。"
                return nil
            }
            guard !data.isEmpty else { continue }
            let result = NotebookPersistence.replay(data, into: &target)
            if result.excluded {
                // The last primary survived an interrupted mirror repair.
                // Retry that checkpoint before admitting any new deltas.
                journalNeedsCheckpoint = true
                needsSnapshotAfterFailure = true
            }
            applied = applied || result.applied
            if result.invalid || (snapshots != nil && result.missingRecord) {
                target.partialJournalRecovery = true
                if snapshots != nil {
                    // This is only the recovery offer. Preserve the exact log
                    // through the writer after the user chooses recovery and
                    // all input bytes are rechecked, before retiring either log.
                    pendingDamagedJournals.append(data)
                    continue
                }
                let preserved = source.deletingLastPathComponent()
                    .appendingPathComponent("sidebar-notebook.journal-preserved-" + UUID().uuidString + ".jsonl")
                journalNeedsCheckpoint = true
                needsSnapshotAfterFailure = true
                do {
                    try data.write(to: preserved, options: .withoutOverwriting)
                    try NotebookPersistence.synchronizeFile(preserved)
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
        guard let applied = applyJournal(to: &replayed) else { return }
        guard applied || journalNeedsCheckpoint else {
            contents.clearJournalExclusions()
            return
        }
        do {
            try replayed.validate()
            contents = replayed
            rebuildBlockIndex()
            hasUnsavedChanges = true
            if migrateOnLoad { _ = retrySave() }
        } catch {
            storageIssue = "增量写入记录无法合并：" + error.localizedDescription
            hasUnsavedChanges = true
        }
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
