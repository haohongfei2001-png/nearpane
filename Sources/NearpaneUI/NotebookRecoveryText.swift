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

    static func render(_ contents: SidebarNotebook.Contents) throws -> String {
        guard !contents.partialJournalRecovery else { throw CocoaError(.fileReadCorruptFile) }
        var output = ""
        var lastDate: String?
        for entry in contents.records where entry.kind == .note && !entry.body.isEmpty {
            let date = entry.localDayKey ?? "日期不详"
            if lastDate != date {
                if !output.isEmpty { output += "\n" }
                output += "[\(date)]\n"
                lastDate = date
            }
            output += entry.body + "\n"
        }
        if !contents.taskRecords.isEmpty {
            output += "\n待办\n"
            for entry in contents.taskRecords {
                output += (entry.isCompleted ? "[x] " : "[ ] ") + entry.body + "\n"
            }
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
        let text = try NotebookRecoveryText.render(notebook.contents)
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

    public func offerWritingCopy(in window: NSWindow) {
        guard window.attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Nearpane 记事本与待办.txt"
        panel.message = "另存当前记事本和待办的文字，包括尚未保存的修改。请选择新文件。另存后仍需重试保存。"
        panel.beginSheetModal(for: window) { [weak self, weak window] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let failed: @MainActor (Error) -> Void = { [weak window] error in
                if let window, window.isVisible { NSAlert(error: error).beginSheetModal(for: window) }
                else { NSApp.presentError(error) }
            }
            do { try self.exportPendingWriting(to: url, onFailure: failed) }
            catch { failed(error) }
        }
    }
}
