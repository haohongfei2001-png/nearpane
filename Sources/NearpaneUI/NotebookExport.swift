import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum NotebookExport {
    // Read only on a failed v6/v7 integrity check. Never loosen Contents'
    // decoder or admit a partial document to the normal editing/saving path.
    struct Isolated: Sendable {
        let notes: Snapshot?
        let tasks: Snapshot?
        // An empty but valid collection differs from a collection that could
        // not be decoded. Retained history must never claim the latter is empty.
        let notesVerified: Bool
        let tasksVerified: Bool
        let taskRecords: [SidebarNotebook.Record]
    }

    private struct FailedCheckpoint: Decodable {
        private enum Keys: CodingKey {
            case schemaVersion, notebookID, partialJournalRecovery, days, undatedBlocks, writingSession, taskRecords
        }
        var checked = SidebarNotebook.Contents()
        var notesVerified = false
        var tasksVerified = false
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            let version = try fields.decode(Int.self, forKey: .schemaVersion)
            guard (6...7).contains(version),
                  try fields.decodeIfPresent(Bool.self, forKey: .partialJournalRecovery) != true
            else { throw NotebookStorageError.invalidContents }
            checked.notebookID = try fields.decode(UUID.self, forKey: .notebookID)
            try checked.decodeJournalExclusions(from: decoder, version: version)
            // Validate each entire collection. Never drop individual bad rows
            // to create a plausible-looking but incomplete export.
            do {
                var notes = checked
                notes.days = try fields.decode([SidebarNotebook.Day].self, forKey: .days)
                notes.undatedBlocks = try fields.decode([SidebarNotebook.Record].self, forKey: .undatedBlocks)
                notes.writingSession = try fields.decodeIfPresent(SidebarNotebook.WritingSession.self, forKey: .writingSession)
                try notes.validate()
                checked = notes
                notesVerified = true
            } catch { /* Only independently valid tasks may be offered. */ }
            if let tasks = try? fields.decode([SidebarNotebook.Record].self, forKey: .taskRecords) {
                let noteIDs = Set(checked.records.map(\.id))
                guard !tasks.contains(where: { noteIDs.contains($0.id) }) else { throw NotebookStorageError.invalidContents }
                var group = SidebarNotebook.Contents()
                group.taskRecords = tasks
                if (try? group.validate()) != nil {
                    checked.taskRecords = tasks
                    tasksVerified = true
                }
            }
        }
    }

    static func isolated(from primary: URL, journals: [URL]) throws -> Isolated? {
        try NotebookPersistence.withUnchangedFiles([primary] + journals) {
            guard try NotebookPersistence.regularFileExists(primary) else { return nil }
            let decoded = try JSONDecoder().decode(FailedCheckpoint.self, from: NotebookPersistence.read(primary))
            var checked = decoded.checked
            // Reject ambiguous journal ownership and incomplete edit chains, even
            // when the base text was valid. Nothing here enters the live notebook.
            for url in journals where try NotebookPersistence.regularFileExists(url) {
                let result = NotebookPersistence.replay(try NotebookPersistence.read(url), into: &checked)
                guard !result.invalid, !result.missingRecord else { return nil }
            }
            try checked.validate()
            let taskRecords = checked.taskRecords
            let tasks = taskRecords.map(NotebookRecoveryText.taskText)
            checked.taskRecords.removeAll()
            return Isolated(notes: noteSnapshot(checked.records),
                            tasks: tasks.isEmpty ? nil : Snapshot(body: tasks.joined(separator: "\n"), dateMarkers: []),
                            notesVerified: decoded.notesVerified, tasksVerified: decoded.tasksVerified,
                            taskRecords: taskRecords)
        }
    }

    static func noteSnapshot(_ records: [SidebarNotebook.Record]) -> Snapshot? {
        let projection = NotebookTextProjection(records)
        guard !projection.text.isEmpty else { return nil }
        var markers: [Snapshot.DateMarker] = []
        for (record, section) in zip(records, projection.sections) where !record.body.isEmpty {
            let title = record.localDayKey ?? "日期不详"
            if title != markers.last?.title {
                markers.append(.init(offset: section.bodyRange.location, title: title))
            }
        }
        return Snapshot(body: projection.text, dateMarkers: markers)
    }

    /// The complete accepted task collection, independent of the archive's
    /// search/filter. A temporary blank row or cleared editing overlay is not
    /// a created/deleted task. Keep the actual persistent order and checkbox
    /// semantics used by the portable recovery text.
    @MainActor static func taskSnapshot(notebook: SidebarNotebook) -> Snapshot {
        Snapshot(body: "", dateMarkers: [], tasks: notebook.taskRecords, partial: notebook.hasPartialJournalRecovery)
    }

    /// Immutable content from the same projection the repository displays. Dates
    /// are stored writing-session dates, never recalculated from export time.
    struct Snapshot: Sendable {
        struct DateMarker: Sendable {
            let offset: Int
            let title: String
        }

        let body: String
        let dateMarkers: [DateMarker]

        // Capture value-semantic records at confirmation. The writer formats
        // long task collections away from the UI thread.
        private var tasks: [SidebarNotebook.Record]?
        private let partial: Bool

        init(body: String, dateMarkers: [DateMarker], tasks: [SidebarNotebook.Record]? = nil, partial: Bool = false) {
            self.partial = partial
            self.tasks = tasks
            self.body = body
            self.dateMarkers = dateMarkers
        }

        @MainActor init(notebook: SidebarNotebook) {
            partial = notebook.hasPartialJournalRecovery
            body = notebook.continuousText
            dateMarkers = notebook.documentDateMarkers.map { .init(offset: $0.offset, title: $0.title) }
        }

        var plainText: String {
            guard partial else { return formattedText }
            let name = tasks == nil ? "记事本" : "待办"
            return "Nearpane 当前\(name)文字副本（不完整）\n部分增量记录无法读取。以下仅包含当前可读取的\(name)。\n\n" + formattedText
        }

        private var formattedText: String {
            if let tasks {
                var output = body
                for (index, task) in tasks.enumerated() {
                    if index > 0 { output.append("\n") }
                    output.append(NotebookRecoveryText.taskText(task))
                }
                return output
            }
            guard !body.isEmpty else { return "" }
            let source = body as NSString
            var output = ""
            output.reserveCapacity(body.utf8.count + dateMarkers.count * 18)
            var cursor = 0
            for marker in dateMarkers {
                guard marker.offset >= cursor, marker.offset <= source.length else { continue }
                output.append(source.substring(with: NSRange(location: cursor, length: marker.offset - cursor)))
                if !output.isEmpty {
                    if !output.hasSuffix("\n") { output.append("\n") }
                    output.append("\n")
                }
                output.append("[" + marker.title + "]\n")
                cursor = marker.offset
            }
            output.append(source.substring(from: cursor))
            return output
        }
    }

    /// Confirmed exports belong to the document, not the sheet. Atomic writes
    /// protect one file, but without ordering an older slow save could replace
    /// the user's newer export. Keep this work off the autosave queue.
    @MainActor final class Writer {
        private var last: Task<Void, Never>?
        private var sequence: UInt64 = 0
        var isWriting: Bool { last != nil }

        func enqueue(_ snapshot: Snapshot, to url: URL, newFileOnly: Bool = false,
                     onFailure: @escaping @MainActor (Error) -> Void) {
            sequence &+= 1
            let ticket = sequence, previous = last
            last = Task { @MainActor in
                await previous?.value
                defer { if ticket == self.sequence { self.last = nil } }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try Data(snapshot.plainText.utf8).write(to: url, options: newFileOnly ? .withoutOverwriting : .atomic)
                    }.value
                } catch { onFailure(error) }
            }
        }

        func finish() async {
            while let pending = last { await pending.value }
        }
    }

    @MainActor static func export(notebook: SidebarNotebook, window: NSWindow?, tasks: Bool = false) {
        let isolated = tasks ? notebook.isolatedTasks : notebook.isolatedNotes
        guard isolated != nil || notebook.readable else { return }
        let name = tasks ? "待办" : "记事本"
        if isolated == nil { NotebookTextEditor.finishMarkedText() }
        let panel = NSSavePanel()
        panel.title = "导出" + name
        panel.prompt = "导出"
        panel.allowedContentTypes = [.plainText]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "Nearpane " + name + ".txt"
        if isolated != nil {
            panel.message = "仅导出本次打开时已核验的\(name)，不含其他资料。请选择新文件名，不会覆盖已有文件。"
        } else if tasks {
            panel.message = "导出全部已建立的待办（包括已完成项），不受当前搜索和筛选影响。"
        }
        if isolated == nil, notebook.hasPartialJournalRecovery {
            panel.message += " 当前资料可能不完整，副本会标明。"
        }

        let completion: @MainActor @Sendable (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url,
                  isolated != nil || (notebook.readable && (!tasks || !notebook.taskRecords.isEmpty))
            else { return }
            // Capture the latest accepted text when the user confirms the file.
            // Export never submits an edit, changes dates or restarts a session.
            let snapshot = isolated ?? (tasks ? taskSnapshot(notebook: notebook) : Snapshot(notebook: notebook))
            notebook.exportWriter.enqueue(snapshot, to: url, newFileOnly: isolated != nil) { [weak window] error in
                if let window, window.isVisible {
                    NSAlert(error: error).beginSheetModal(for: window) { _ in }
                } else {
                    NSApp.presentError(error)
                }
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
}

/// The repository owns this entry; it is never mounted in the sidebar.
struct NotebookExportButton: View {
    let notebook: SidebarNotebook
    var tasks = false

    private var name: String { tasks ? "待办" : "记事本" }
    private var available: Bool {
        notebook.readable && (!tasks || !notebook.taskRecords.isEmpty)
    }

    var body: some View {
        // The sidebar can still be key when the library is invoked via AX.
        // Always present the document sheet on the window owning this control.
        NativeActionButton(symbol: "square.and.arrow.up", label: "导出" + name,
                           identifier: tasks ? "tasks-export" : "notebook-export", symbolSize: 13, windowAction: { owner in
            guard let owner, owner.attachedSheet == nil, available else { return false }
            NotebookExport.export(notebook: notebook, window: owner, tasks: tasks)
            return true
        })
        .frame(width: 28, height: 28)
        .help("导出" + name + "…")
        .disabled(!available)
    }
}
