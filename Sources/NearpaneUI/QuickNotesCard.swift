import AppKit
import SwiftUI
import NearpaneCore

private enum QuickNotesMetrics {
    static let inset = WorkbenchVisualPolicy.readingInset
    static let bodySize: CGFloat = 14
    static let bodySpacing: CGFloat = 7

    static func textHeight(_ body: String, width: Double, size: CGFloat, spacing: CGFloat) -> Double {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = spacing
        let measured = body.isEmpty ? " " : (body.hasSuffix("\n") ? body + " " : body)
        let rect = (measured as NSString).boundingRect(
            with: NSSize(width: max(1, width), height: 10_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: size), .paragraphStyle: paragraph])
        return ceil(rect.height) + 8
    }
}

extension SidebarNotebook {
    static func editorHeight(_ body: String, width: Double) -> Double {
        min(360, max(34, QuickNotesMetrics.textHeight(body, width: width,
            size: QuickNotesMetrics.bodySize, spacing: QuickNotesMetrics.bodySpacing)))
    }

    /// Resize by wrapping at the new width. The editor and its TextKit
    /// measurement must keep the same font while the pointer is moving.
    static func taskFontSize(isSidebar: Bool, compact: Bool) -> CGFloat {
        if isSidebar { return QuickNotesMetrics.bodySize }
        return compact ? 13 : 15
    }

    static func taskRowLayout(_ body: String, width: Double, isSidebar: Bool, compact: Bool = false,
                              availableHeight: CGFloat = .greatestFiniteMagnitude) -> (height: Double, overflows: Bool) {
        let font = taskFontSize(isSidebar: isSidebar, compact: compact)
        guard !body.isEmpty else { return (28, false) }
        // NSString.boundingRect and a hard 80 pt height do not describe the
        // actual editable TextKit line breaks or fallback-font line heights.
        // Measure the same native text system, and end the compact viewport at
        // a complete line. The document itself retains all its text and scrolls.
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = NotebookTextEditor.taskLineSpacing
        let storage = NSTextStorage(string: body, attributes: [
            .font: NSFont.systemFont(ofSize: font), .paragraphStyle: paragraph
        ])
        let manager = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: max(1, width),
            height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)
        let inset = NotebookTextEditor.textVerticalInset
        // A two-key board, or a visible undo row, leaves less than 80 pt
        // for the editor. Fit complete lines inside the outer viewport too.
        let limit: CGFloat = isSidebar ? min(80, max(28, availableHeight)) : .greatestFiniteMagnitude
        var completeHeight: CGFloat = 0
        var overflows = false
        func include(_ line: NSRect) {
            let height = line.maxY + inset
            if height <= limit { completeHeight = max(completeHeight, height) }
            else { overflows = true }
        }
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) {
            rect, _, _, _, stop in
            include(rect)
            if overflows { stop.pointee = true }
        }
        if !overflows, manager.extraLineFragmentTextContainer === container {
            include(manager.extraLineFragmentRect)
        }
        // In a scrolling row the next fragment starts immediately after the
        // last visible one; adding a bottom inset there reveals a sliver of it.
        // Only the actual document end needs the editor's second inset.
        // The two action targets retain their 28 pt height even if the text
        // viewport can hold only one whole line beside them.
        if overflows { return (completeHeight > 0 ? completeHeight : 28, true) }
        return (max(28, min(limit, ceil(completeHeight + inset))), false)
    }
}

/// Dates and storage blocks are invisible on the writing surface. Their stable
/// identities still preserve native composition and durable edit metadata.
struct QuickNotesCard: View {
    let notebook: SidebarNotebook
    var editorSession: NotebookTextEditor.Session? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if notebook.readable {
                NotebookTextEditor(
                    text: Binding(get: { [notebook] in notebook.continuousText },
                                  set: { [notebook] in _ = notebook.updateContinuousText($0, asynchronously: true) }),
                    identifier: "quick-notes-editor",
                    isSidebarEditor: true,
                    fontSize: QuickNotesMetrics.bodySize, lineSpacing: QuickNotesMetrics.bodySpacing,
                    foreground: SidebarTextColor.primary, startsAtEnd: true,
                    revision: notebook.textRevision, position: notebook.editingPosition, session: editorSession,
                    documentHistory: notebook.documentHistory,
                    onTextEdit: { [notebook] in notebook.acceptContinuousEdit($0, text: $1) })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, QuickNotesMetrics.inset)
                    .padding(.vertical, 15)
                    .accessibilityIdentifier("quick-notes-timeline")
                    .onAppear {
                        _ = notebook.activate(asynchronously: true)
                    }
            } else {
                ScrollView { NotebookSaveStatus(notebook: notebook).padding(QuickNotesMetrics.inset) }
                    .scrollIndicators(.never)
            }
            if notebook.readable, notebook.issue != nil {
                NotebookSaveStatus(notebook: notebook, allowsRecoveryReview: false).padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

}

struct NotebookSaveStatus: View {
    let notebook: SidebarNotebook
    var allowsRecoveryReview = true
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let issue = notebook.issue {
                Text(issue).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if notebook.isolatedNotes != nil || notebook.isolatedTasks != nil {
                Text("只可导出下方已核验的内容。未列出的资料不包含在导出中。").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if notebook.isolatedNotes != nil {
                NativeActionButton(title: "导出记事本", label: "只读导出已核验的记事本",
                    identifier: "notebook-export-isolated-notes", windowAction: { owner in
                        guard let owner, owner.attachedSheet == nil, notebook.isolatedNotes != nil else { return false }
                        NotebookExport.export(notebook: notebook, window: owner)
                        return true
                    })
                    .frame(width: 88, height: 28)
            }
            if notebook.isolatedTasks != nil {
                NativeActionButton(title: "导出待办", label: "只读导出已核验的待办",
                    identifier: "notebook-export-isolated-tasks", windowAction: { owner in
                        guard let owner, owner.attachedSheet == nil, notebook.isolatedTasks != nil else { return false }
                        NotebookExport.export(notebook: notebook, window: owner, tasks: true)
                        return true
                    })
                    .frame(width: 88, height: 28)
            }
            if notebook.hasUnsavedChanges {
                Button("重试保存") { _ = notebook.retrySave(asynchronously: true) }
                    .font(.caption).buttonStyle(.borderless)
                    .accessibilityIdentifier("notebook-retry-save")
            } else if notebook.recoveryAvailable {
                if let scope = notebook.recoveryScope {
                    Text(scope).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("恢复最近保存的副本") { _ = notebook.recoverLastSavedCopy() }
                    .font(.caption).buttonStyle(.borderless)
                    .accessibilityIdentifier("notebook-recover-saved-copy")
            }
            if allowsRecoveryReview, notebook.readable, notebook.hasPartialJournalRecovery || notebook.hasPreservedExternalEdit {
                HStack(spacing: 12) {
                    Button("查看保留记录") { notebook.revealPreservedJournalRecords() }
                        .accessibilityIdentifier("notebook-reveal-preserved-journal")
                    Button("已知晓") { _ = notebook.acknowledgePartialJournalRecovery() }
                        .disabled(notebook.hasUnsavedChanges)
                        .accessibilityIdentifier("notebook-acknowledge-partial-recovery")
                }
                .font(.caption).buttonStyle(.borderless)
            }
        }
    }
}
