import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum NotebookExport {
    // Read only on a failed v6 integrity check. Never loosen Contents'
    // decoder or admit a partial document to the normal editing/saving path.
    private struct FailedCheckpoint: Decodable {
        let schemaVersion: Int
        let notebookID: UUID
        let days: [SidebarNotebook.Day]
        let undatedBlocks: [SidebarNotebook.Record]
        let taskRecords: [SidebarNotebook.Record]
        let writingSession: SidebarNotebook.WritingSession?
        let partialJournalRecovery: Bool?
    }

    static func isolatedNotes(from primary: URL, journals: [URL]) throws -> Snapshot? {
        guard try NotebookPersistence.regularFileExists(primary) else { return nil }
        let source = try JSONDecoder().decode(FailedCheckpoint.self, from: Data(contentsOf: primary))
        guard source.schemaVersion == 6, source.partialJournalRecovery != true,
              source.taskRecords.allSatisfy({ $0.kind == .task }),
              source.taskRecords.contains(where: { $0.isCompleted != ($0.completedAt != nil) }) else { return nil }

        var checked = SidebarNotebook.Contents()
        checked.notebookID = source.notebookID
        checked.days = source.days
        checked.undatedBlocks = source.undatedBlocks
        checked.writingSession = source.writingSession
        try checked.validate()
        // Keep task records only long enough to check journal ownership.
        // No skipped entry may hide a newer version of the exported text.
        checked.taskRecords = source.taskRecords
        let identifiers = checked.records.map(\.id)
        guard Set(identifiers).count == identifiers.count else { return nil }
        for url in journals where try NotebookPersistence.regularFileExists(url) {
            let result = NotebookPersistence.replay(try Data(contentsOf: url), into: &checked)
            guard !result.invalid, !result.missingRecord else { return nil }
        }
        checked.taskRecords.removeAll()
        try checked.validate()
        let records = checked.records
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

    /// Immutable content from the same projection the repository displays. Dates
    /// are stored writing-session dates, never recalculated from export time.
    struct Snapshot: Sendable {
        struct DateMarker: Sendable {
            let offset: Int
            let title: String
        }

        let body: String
        let dateMarkers: [DateMarker]

        init(body: String, dateMarkers: [DateMarker]) {
            self.body = body
            self.dateMarkers = dateMarkers
        }

        @MainActor init(notebook: SidebarNotebook) {
            body = notebook.continuousText
            dateMarkers = notebook.documentDateMarkers.map { .init(offset: $0.offset, title: $0.title) }
        }

        var plainText: String {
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

    @MainActor static func export(notebook: SidebarNotebook, window: NSWindow?) {
        let isolated = notebook.isolatedNotes
        guard notebook.readable || isolated != nil else { return }
        if isolated == nil { NotebookTextEditor.finishMarkedText() }
        let panel = NSSavePanel()
        panel.title = "导出记事本"
        panel.prompt = "导出"
        panel.allowedContentTypes = [.plainText]
        panel.allowsOtherFileTypes = false
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "Nearpane 记事本.txt"
        if isolated != nil {
            panel.message = "仅导出本次打开时已核验的记事本正文。请选择新文件名，不会覆盖已有文件。"
        }

        let completion: @MainActor @Sendable (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            // Capture the latest accepted text when the user confirms the file.
            // Export never submits an edit, changes dates or restarts a session.
            let snapshot = isolated ?? Snapshot(notebook: notebook)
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

    var body: some View {
        // The sidebar can still be key when the library is invoked via AX.
        // Always present the document sheet on the window owning this control.
        NativeActionButton(symbol: "square.and.arrow.up", label: "导出记事本",
                           identifier: "notebook-export", symbolSize: 13, windowAction: { owner in
            guard let owner, owner.attachedSheet == nil, notebook.readable else { return false }
            NotebookExport.export(notebook: notebook, window: owner)
            return true
        })
        .frame(width: 28, height: 28)
        .help("导出记事本…")
        .disabled(!notebook.readable)
    }
}
