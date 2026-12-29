import AppKit
import Foundation

/// Import from a verified independent copy. Retain original IDs, not a text
/// paste: retrying the same import must never add the same block twice.
public struct RecoveredWriting: Sendable {
    enum Failure: String, LocalizedError {
        case unsafe = "记录不完整，已保留独立副本，未加入当前资料。"
        case changed = "当前记录已变化，请重新核对要加入的笔记和待办。"
        case editing = "请先完成当前输入并保存，再加入取回的记录。"
        case pending = "记录已保留在当前会话中，但未能保存到磁盘。请保留取回的副本并重试保存。"
        var errorDescription: String? { rawValue }
    }

    let source: SidebarNotebook.Contents
    public init(directory: URL) throws {
        let loaded = try SidebarNotebook.retainedContents(in: directory)
        guard !loaded.partialJournalRecovery else { throw Failure.unsafe }
        source = loaded
    }

    public enum Health: String, Sendable {
        case ready, empty, partial, newer, unreadable
    }

    // The health check uses exactly the admission path and never starts a
    // writer, repairs a mirror or migrates a store in place.
    public static func health(in directory: URL) -> Health {
        do {
            let records = try Self(directory: directory).source.records
            return records.contains(where: { !$0.body.isEmpty }) ? .ready : .empty
        } catch NotebookStorageError.unsupportedVersion(_) { return .newer }
        catch Failure.unsafe { return .partial }
        catch { return .unreadable }
    }

    // Build an allow-listed snapshot after replay. Copying a whole notebook
    // would also export the calculator, vocabulary, session and old revisions.
    public func writingSnapshot() throws -> Data {
        var copy = SidebarNotebook.Contents()
        copy.days = source.days
        copy.undatedBlocks = source.undatedBlocks
        copy.taskRecords = source.taskRecords
        try copy.validate()
        return try JSONEncoder().encode(copy)
    }

    public struct Plan: Sendable {
        let before, after: SidebarNotebook.Contents
        public let notes, tasks, duplicates, conflicts: Int
        public let previousText: String
        public enum Scope: Sendable, Hashable { case all, notes, tasks }

        /// Restrict the already-reviewed delta, keeping live sessions, dates
        /// and unrelated collections exactly as they were at review time.
        public func selecting(_ scope: Scope) -> Self {
            guard scope != .all else { return self }
            var selected = before
            if scope == .notes {
                selected.days = after.days
                selected.undatedBlocks = after.undatedBlocks
            } else {
                selected.taskRecords = after.taskRecords
            }
            return Self(before: before, after: selected,
                        notes: scope == .notes ? notes : 0, tasks: scope == .tasks ? tasks : 0,
                        duplicates: duplicates, conflicts: conflicts, previousText: previousText)
        }

        public var canAdd: Bool { notes + tasks > 0 }
        public var summary: String {
            var text = "可加入 \(notes) 段笔记、\(tasks) 项待办"
            if duplicates > 0 { text += "。已有 \(duplicates) 条相同记录" }
            if conflicts > 0 { text += "。\(conflicts) 条与当前版本冲突或与其相连，将保留在独立副本中" }
            return text
        }
    }

    func plan(for current: SidebarNotebook.Contents) throws -> Plan {
        guard !current.partialJournalRecovery else { throw Failure.unsafe }
        try current.validate()
        var merged = current
        let local = Dictionary(uniqueKeysWithValues: current.records.map { ($0.id, $0) })
        var duplicates = 0, conflicts = 0, tasks = 0
        var keep = Set<UUID>()
        var previous: [String] = []
        // Joined blocks can represent a single sentence across midnight. A
        // conflict anywhere in that chain must not splice two authors' text.
        var run: [SidebarNotebook.Record] = []
        func finishRun() {
            defer { run.removeAll(keepingCapacity: true) }
            guard run.contains(where: { !$0.body.isEmpty }) else { return }
            let matches = run.filter { local[$0.id] == $0 }.count
            // Dated records follow the entire undated prefix on disk. Inserting
            // a day here must not split a legacy sentence across that boundary.
            let insertingDate = run.last?.dateOrigin != .unknownLegacyDate
            let splitsJoinedText = insertingDate && !current.undatedBlocks.isEmpty &&
                (run.first?.dateOrigin == .unknownLegacyDate || current.days.first?.blocks.first?.joinsPrevious == true)
            if matches == run.count { duplicates += matches }
            else if splitsJoinedText || run.contains(where: { local[$0.id] != nil }) {
                conflicts += run.count
                if let snapshot = NotebookExport.noteSnapshot(run) {
                    previous.append(snapshot.plainText)
                }
            }
            else { keep.formUnion(run.map(\.id)) }
        }
        for entry in source.records where entry.kind == .note {
            if !entry.joinsPrevious { finishRun() }
            run.append(entry)
        }
        finishRun()
        for task in source.taskRecords where !task.body.isEmpty {
            if let other = local[task.id] {
                if other == task { duplicates += 1 }
                else {
                    conflicts += 1
                    previous.append(NotebookRecoveryText.taskText(task))
                }
            } else {
                merged.taskRecords.append(task)
                tasks += 1
            }
        }
        if !keep.isEmpty {
            var earlier = source.days.compactMap { day -> SidebarNotebook.Day? in
                var copy = day
                copy.blocks = day.blocks.filter { keep.contains($0.id) }
                guard let first = copy.blocks.first else { return nil }
                if first.id != day.blocks.first?.id { copy.firstEntryAt = first.createdAt }
                return copy
            }
            let undated = source.undatedBlocks.filter { keep.contains($0.id) }
            // An imported notebook precedes the live one. Keep the active
            // writing session and its most recent paragraph at the end.
            if !undated.isEmpty || !earlier.isEmpty {
                if !merged.undatedBlocks.isEmpty {
                    if !undated.isEmpty { merged.undatedBlocks[0].joinsPrevious = false }
                    if !earlier.isEmpty { earlier[0].blocks[0].joinsPrevious = false }
                }
                if !merged.days.isEmpty && (!earlier.isEmpty || merged.undatedBlocks.isEmpty) {
                    merged.days[0].blocks[0].joinsPrevious = false
                }
            }
            merged.undatedBlocks.insert(contentsOf: undated, at: 0)
            merged.days.insert(contentsOf: earlier, at: 0)
        }
        try merged.validate()
        return Plan(before: current, after: merged, notes: keep.count, tasks: tasks,
                    duplicates: duplicates, conflicts: conflicts,
                    previousText: previous.joined(separator: "\n\n"))
    }
}

extension SidebarNotebook {
    func reviewWriting(_ source: RecoveredWriting) async throws -> RecoveredWriting.Plan {
        guard readable, taskDrafts.isEmpty else { throw RecoveredWriting.Failure.editing }
        let snapshot = contents
        let plan = try await Task.detached(priority: .userInitiated) { try source.plan(for: snapshot) }.value
        try Task.checkCancellation()
        guard contents == snapshot else { throw RecoveredWriting.Failure.changed }
        return plan
    }

    func addWriting(_ plan: RecoveredWriting.Plan) async throws {
        if readable, taskDrafts.isEmpty, hasUnsavedChanges {
            guard await finishSaving() else { throw RecoveredWriting.Failure.editing }
        }
        guard readable, taskDrafts.isEmpty, !hasUnsavedChanges,
              !documentHistory.manager.isUndoing, !documentHistory.manager.isRedoing,
              !taskRecovery.undoManager.isUndoing, !taskRecovery.undoManager.isRedoing,
              (NSApp?.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true
        else { throw RecoveredWriting.Failure.editing }
        try Task.checkCancellation()
        guard plan.before == contents else { throw RecoveredWriting.Failure.changed }
        guard plan.canAdd else { return }
        // No suspension between comparing the reviewed state and admitting
        // the ordered snapshot. A failed write remains visibly retryable.
        guard edit(asynchronously: true, { $0 = plan.after }) else { throw RecoveredWriting.Failure.unsafe }
        if plan.notes > 0 { documentHistory.discardHistory() }
        if plan.tasks > 0 {
            let previous = Set(plan.before.taskRecords.map(\.id))
            taskRecovery.retireImportedRecords(Set(plan.after.taskRecords.map(\.id)).subtracting(previous))
        }
        guard await finishSaving() else { throw RecoveredWriting.Failure.pending }
    }
}

extension EmbeddedModules {
    public func reviewWriting(_ source: RecoveredWriting) async throws -> RecoveredWriting.Plan {
        try await notebook.reviewWriting(source)
    }
    public func addWriting(_ plan: RecoveredWriting.Plan) async throws {
        try await notebook.addWriting(plan)
    }
}
