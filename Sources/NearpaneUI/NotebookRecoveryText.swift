import AppKit
import UniformTypeIdentifiers
import SwiftUI

/// Use the validated read-only projection. Never instantiate a second writer,
/// compact a live journal or copy a partial replay into the history.
public enum NotebookRecoveryText {
    public static func read(in root: URL) throws -> String {
        let contents = try SidebarNotebook.retainedContents(in: root)
        return try render(contents)
    }

    /// The user-facing startup rescue may recover an independently verified
    /// collection from a damaged document. Daily history and ordinary reads
    /// deliberately continue using the strict, complete-document entry above.
    public enum RescueScope: Sendable, Equatable {
        case complete, notesOnly, tasksOnly, independentlyVerified

        public var description: String {
            switch self {
            case .complete: "记事本与待办文字"
            case .notesOnly: "仅已核验的记事本文字；待办未能完整核验，未包含在内。"
            case .tasksOnly: "仅已核验的待办文字；记事本未能完整核验，未包含在内。"
            case .independentlyVerified: "记事本与待办分别通过核验，但完整资料校验未通过。"
            }
        }
    }

    public struct Rescue: Sendable {
        public let text: String
        public let scope: RescueScope
    }

    public static func readForExplicitRescue(in root: URL) throws -> Rescue {
        do {
            return Rescue(text: try read(in: root), scope: .complete)
        } catch {
            let originalError = error
            guard let isolated = try NotebookExport.isolated(
                from: root.appendingPathComponent("sidebar-notebook.json"),
                journals: ["sidebar-notebook.journal-v1.jsonl", "sidebar-notebook.journal-v2.jsonl"]
                    .map { root.appendingPathComponent($0) }) else { throw originalError }
            let scope: RescueScope
            switch (isolated.notesVerified, isolated.tasksVerified) {
            case (true, true):
                // A transient compaction must not be mistaken for corruption.
                if let complete = try? read(in: root) {
                    return Rescue(text: complete, scope: .complete)
                }
                scope = .independentlyVerified
            case (true, false): scope = .notesOnly
            case (false, true): scope = .tasksOnly
            case (false, false): throw originalError
            }
            let notes = isolated.notesVerified ? isolated.notes?.plainText : nil
            let tasks = isolated.tasksVerified ? isolated.tasks?.plainText : nil
            var sections: [String] = []
            if let notes, !notes.isEmpty { sections.append("记事本\n" + notes) }
            if let tasks, !tasks.isEmpty { sections.append("待办\n" + tasks) }
            guard !sections.isEmpty else { throw originalError }
            return Rescue(text: "Nearpane 局部文字救援\n" + scope.description + "\n\n" +
                          sections.joined(separator: "\n\n") + "\n", scope: scope)
        }
    }

    // A checkbox at column zero always starts a new task. Prefix each
    // continuation, including blank and already-indented lines, exactly once.
    static func taskText(_ record: SidebarNotebook.Record) -> String {
        taskText(record, marker: record.isCompleted ? "[x] " : "[ ] ")
    }

    static func taskText(_ record: SidebarNotebook.Record, marker: String) -> String {
        var line = marker
        for character in record.body {
            line.append(character)
            if character.isNewline { line += "    " }
        }
        return line
    }

    static func render(_ contents: SidebarNotebook.Contents) throws -> String {
        guard !contents.partialJournalRecovery else { throw CocoaError(.fileReadCorruptFile) }
        return visibleCopy(contents)
    }

    // Only the explicit live-document export may include a partial recovery.
    // Never turn a subset into a verified startup or history read.
    static func visibleCopy(_ contents: SidebarNotebook.Contents) -> String {
        var output = ""
        // Preserve joined spans and literal line endings exactly as the
        // ordinary export does, even when a removed day remains for undo.
        let notes = contents.records.filter { $0.kind == .note }
        if notes.contains(where: { !$0.body.isEmpty }), let snapshot = NotebookExport.noteSnapshot(notes) {
            output += snapshot.plainText + "\n"
        }
        if !contents.taskRecords.isEmpty {
            output += "\n待办\n"
            for entry in contents.taskRecords {
                output += taskText(entry) + "\n"
            }
        }
        if contents.partialJournalRecovery, !output.isEmpty {
            return "Nearpane 当前文字副本（不完整）\n部分增量记录无法读取。以下仅包含当前可见的记事本与待办，包括尚未保存的修改。\n\n" + output
        }
        return output
    }
}

extension EmbeddedModules {
    // Use the live document even when both boards are disabled. Writing a
    // rescue copy never clears the pending save or grants permission to quit.
    func exportPendingWriting(to url: URL, onFailure: @escaping @MainActor (Error) -> Void) throws {
        guard notebook.readable else { throw NotebookStorageError.invalidContents }
        try notebook.contents.validate()
        let text = NotebookRecoveryText.visibleCopy(notebook.contents)
        guard !text.isEmpty else { throw CocoaError(.fileReadUnknown) }
        notebook.exportWriter.enqueue(.init(body: text, dateMarkers: []), to: url,
                                      newFileOnly: true, onFailure: onFailure)
    }

    public var writingCopyButton: some View {
        NativeActionButton(title: "另存文字副本…", label: "另存记事本与待办文字副本",
            identifier: "np.update.writing-copy", windowAction: { [weak self] window in
                guard let self, let window, window.attachedSheet == nil else { return false }
                offerWritingCopy(in: window)
                return true
            }).frame(width: 124, height: 28)
    }

    public var hasPendingVoiceDrafts: Bool {
        #if canImport(NearpaneVoice)
        return voice.pendingDraftCopy != nil
        #else
        return false
        #endif
    }

    public var voiceCopyButton: some View {
        NativeActionButton(title: "另存语音草稿…", label: "另存未保存的语音草稿",
            identifier: "np.update.voice-copy", windowAction: { [weak self] window in
                guard let self, let window, window.attachedSheet == nil else { return false }
                offerWritingCopy(in: window, voiceDrafts: true)
                return true
            }).frame(width: 124, height: 28)
    }

    func exportVoiceDrafts(to url: URL, onFailure: @escaping @MainActor (Error) -> Void) throws {
        #if canImport(NearpaneVoice)
        guard let text = voice.pendingDraftCopy else { throw CocoaError(.fileReadUnknown) }
        notebook.exportWriter.enqueue(.init(body: text, dateMarkers: []), to: url,
                                      newFileOnly: true, onFailure: onFailure)
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }

    public func offerWritingCopy(in window: NSWindow, voiceDrafts: Bool = false) {
        guard window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = voiceDrafts ? "Nearpane 语音草稿.txt" : "Nearpane 记事本与待办.txt"
        panel.message = voiceDrafts
            ? "另存未保存的语音草稿和仓库修改，不含原音。请选新文件。另存后仍需核对或重试保存。"
            : "另存当前记事本和待办的文字，包括尚未保存的修改。请选择新文件。另存后仍需重试保存。"
        if !voiceDrafts, notebook.hasPartialJournalRecovery {
            panel.nameFieldStringValue = "Nearpane 记事本与待办（不完整）.txt"
            panel.message = "部分增量记录无法读取。仅另存当前可见的文字，包括未保存的修改。请选择新文件。另存后仍需重试保存。"
        }
        panel.beginSheetModal(for: window) { [weak self, weak window] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let failed: @MainActor (Error) -> Void = { [weak window] error in
                if let window, window.isVisible { NSAlert(error: error).beginSheetModal(for: window) }
                else { NSApp.presentError(error) }
            }
            do {
                if voiceDrafts { try self.exportVoiceDrafts(to: url, onFailure: failed) }
                else { try self.exportPendingWriting(to: url, onFailure: failed) }
            } catch { failed(error) }
        }
    }
}
