import AppKit
import SwiftUI
import NearpaneCore

private enum QuickNotesMetrics {
    static let inset = 14.0
    static let bodySize: CGFloat = 15
    static let bodySpacing: CGFloat = 3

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

/// Panel placement, overflow checks and SwiftUI often ask for the same
/// measurement. Keep only heights, never another copy of the notebook.
struct NotebookHeightMeasurements {
    private var revision: UInt64?
    private var heights: [Double: Double] = [:]

    mutating func height(revision: UInt64, width: Double, measure: () -> Double) -> Double {
        if self.revision != revision {
            heights.removeAll(keepingCapacity: true)
            self.revision = revision
        }
        if let height = heights[width] { return height }
        let value = measure()
        // A live resize can visit many fractional widths. A handful covers
        // simultaneous vertical, horizontal and full-screen presentations.
        if heights.count >= 4 { heights.removeAll(keepingCapacity: true) }
        heights[width] = value
        return value
    }
}

extension SidebarNotebook {
    var sidebarMinimumHeight: Double { readable ? 88 : 128 }

    func sidebarHeight(width: Double) -> Double {
        guard readable else { return 128 }
        let availableTextWidth = max(100, width - 2 * QuickNotesMetrics.inset)
        return noteHeightMeasurements.height(revision: textRevision, width: availableTextWidth) {
            let bodyHeight = Self.editorHeight(String(continuousText.suffix(2_000)), width: availableTextWidth)
            return min(280, max(112, bodyHeight + 24))
        }
    }

    static func editorHeight(_ body: String, width: Double) -> Double {
        min(360, max(34, QuickNotesMetrics.textHeight(body, width: width,
            size: QuickNotesMetrics.bodySize, spacing: QuickNotesMetrics.bodySpacing)))
    }

    static func taskRowHeight(_ body: String, width: Double, isSidebar: Bool = true) -> Double {
        let height = max(28, QuickNotesMetrics.textHeight(body, width: width, size: 13, spacing: 1))
        return isSidebar ? min(80, height) : height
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
                    .padding(.vertical, 9)
                    .accessibilityIdentifier("quick-notes-timeline")
                    .onAppear {
                        _ = notebook.activate(asynchronously: true)
                    }
            } else {
                ScrollView { NotebookSaveStatus(notebook: notebook).padding(QuickNotesMetrics.inset) }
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
            if notebook.isolatedNotes != nil {
                Text("待办完成状态异常，记事本已单独核验。").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                NativeActionButton(title: "导出记事本", label: "只读导出已核验的记事本",
                    identifier: "notebook-export-isolated-notes", windowAction: { owner in
                        guard let owner, owner.attachedSheet == nil, notebook.isolatedNotes != nil else { return false }
                        NotebookExport.export(notebook: notebook, window: owner)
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
            if allowsRecoveryReview, notebook.readable, notebook.hasPartialJournalRecovery {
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
