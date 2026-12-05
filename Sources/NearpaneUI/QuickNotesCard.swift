import AppKit
import SwiftUI
import NearpaneCore

private typealias ViewState<Value> = State<Value>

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

extension SidebarNotebook {
    var sidebarMinimumHeight: Double { readable ? 88 : 128 }

    func sidebarHeight(width: Double) -> Double {
        guard readable else { return 128 }
        let availableTextWidth = max(100, width - 2 * QuickNotesMetrics.inset)
        let bodyHeight = notebookRecords.suffix(8).reduce(0.0) {
            $0 + Self.editorHeight($1.body, width: availableTextWidth)
        }
        return min(280, max(112, bodyHeight + 24))
    }

    static func editorHeight(_ body: String, width: Double) -> Double {
        min(360, max(34, QuickNotesMetrics.textHeight(body, width: width,
            size: QuickNotesMetrics.bodySize, spacing: QuickNotesMetrics.bodySpacing)))
    }

    static func taskRowHeight(_ body: String, width: Double) -> Double {
        min(80, max(28, QuickNotesMetrics.textHeight(body, width: width, size: 13, spacing: 1)))
    }
}

/// Dates and storage blocks are invisible on the writing surface. Their stable
/// identities still preserve native composition and durable edit metadata.
struct QuickNotesCard: View {
    let notebook: SidebarNotebook
    let openLibrary: (UUID?) -> Void
    @ViewState private var nextEditorFocus = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if notebook.readable {
                ScrollViewReader { proxy in
                    GeometryReader { geometry in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(notebook.notebookRecords) { block in
                                    blockEditor(block, width: geometry.size.width, minimumHeight: notebook.notebookRecords.count == 1 ? max(34, geometry.size.height - 24) : 34)
                                        .id(block.id)
                                }
                            }
                            .padding(.horizontal, QuickNotesMetrics.inset)
                            .padding(.vertical, 12)
                        }
                        .scrollIndicators(.automatic)
                        .overlayScrollbars()
                        .accessibilityIdentifier("quick-notes-timeline")
                        .onAppear {
                            _ = notebook.activate()
                            _ = notebook.ensureCurrentWritingBlock()
                            scrollToLatest(proxy)
                        }
                        .onChange(of: notebook.activeRecordID) { old, _ in
                            if old != nil { nextEditorFocus &+= 1 }
                            scrollToLatest(proxy)
                        }
                    }
                }
            } else {
                ScrollView { NotebookSaveStatus(notebook: notebook).padding(QuickNotesMetrics.inset) }
            }
            if notebook.readable, notebook.issue != nil {
                NotebookSaveStatus(notebook: notebook).padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        guard let id = notebook.activeRecordID else { return }
        DispatchQueue.main.async { proxy.scrollTo(id, anchor: .bottom) }
    }

    private func blockEditor(_ block: SidebarNotebook.Record, width: Double, minimumHeight: Double) -> some View {
        NotebookTextEditor(
            text: Binding(get: { notebook.record(block.id)?.body ?? "" },
                          set: {
                              if block.id == notebook.activeRecordID { _ = notebook.updateSidebarBody(block.id, body: $0) }
                              else { _ = notebook.updateRecord(block.id, body: $0) }
                          }),
            identifier: block.id == notebook.activeRecordID ? "quick-notes-editor" : "quick-notes-editor-" + block.id.uuidString,
            fontSize: QuickNotesMetrics.bodySize, lineSpacing: QuickNotesMetrics.bodySpacing,
            foreground: SidebarTextColor.primary, focusRequest: block.id == notebook.activeRecordID ? nextEditorFocus : 0)
            .frame(height: max(minimumHeight, SidebarNotebook.editorHeight(block.body, width: max(100, width - 2 * QuickNotesMetrics.inset))))
            .accessibilityIdentifier("quick-notes-text-block-" + block.id.uuidString)
    }
}

struct NotebookSaveStatus: View {
    let notebook: SidebarNotebook
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let issue = notebook.issue {
                Text(issue).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if notebook.hasUnsavedChanges {
                Button("重试保存") { _ = notebook.retrySave() }
                    .font(.caption).buttonStyle(.borderless)
            } else if notebook.recoveryAvailable {
                Button("恢复最近保存的副本") { _ = notebook.recoverLastSavedCopy() }
                    .font(.caption).buttonStyle(.borderless)
            }
        }
    }
}
