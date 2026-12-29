import AppKit
import SwiftUI
import NearpaneCore

private typealias TaskBoardState<Value> = State<Value>

/// Only keep editors the user actually worked in. An independent, small
/// per-surface history lets a group of tasks survive a trip to another board
/// without retaining an editor for every item in a long list.
@MainActor final class TaskBoardSession {
    // Drafts are private to this display, never written into the notebook until submission.
    var draft = ""
    let composer = LibrarySearchField.Reference()
    var isComposing: Bool { (composer.field?.currentEditor() as? NSTextView)?.hasMarkedText() == true }
    var showsCompleted = false
    var scrollID: UUID?
    private var recent: [(id: UUID, session: NotebookTextEditor.Session)] = []
    private static let limit = 4

    func editor(for id: UUID) -> NotebookTextEditor.Session {
        if let existing = recent.first(where: { $0.id == id }) { return existing.session }
        let session = NotebookTextEditor.Session()
        session.onTaskFocus = { [weak self, weak session] in
            guard let self, let session else { return }
            recent.removeAll { $0.id == id }
            recent.append((id, session))
            if recent.count > Self.limit { recent.removeFirst() }
        }
        return session
    }

    func discardMissing(in notebook: SidebarNotebook) {
        recent.removeAll { notebook.record($0.id) == nil }
    }
}

/// An independent board backed by the task domain, never by notebook paragraphs.
struct TaskBoardCard: View {
    let notebook: SidebarNotebook
    @TaskBoardState private var session: TaskBoardSession
    @TaskBoardState private var showsCompleted: Bool
    @TaskBoardState private var scrollID: UUID?

    init(notebook: SidebarNotebook, session: TaskBoardSession = TaskBoardSession()) {
        self.notebook = notebook
        _session = State(initialValue: session)
        _showsCompleted = State(initialValue: session.showsCompleted)
    }

    var body: some View {
        GeometryReader { bounds in
            // Preserve a complete 28 pt task and the add/undo controls even
            // in the smallest work area. Trim empty paper before content.
            let margin = max(0, (bounds.size.height - 70) / 2)
            board().padding(.horizontal, 13)
                .padding(.top, min(8, margin))
                .padding(.bottom, min(10, margin))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-board")
        .background(TaskUndoContext(history: notebook.taskRecovery))
        .onAppear {
            _ = notebook.activate(asynchronously: true)
        }
        .onDisappear {
            // The native field owns the transient draft up to teardown. Its
            // visible marked text can be newer than this committed binding.
            session.showsCompleted = showsCompleted
            session.scrollID = scrollID
            session.discardMissing(in: notebook)
        }
    }

    private func board() -> some View {
        let current = notebook.currentTasks
        let completed = notebook.completedTasks
        return VStack(alignment: .leading, spacing: 2) {
            if notebook.readable {
                GeometryReader { geometry in
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(current) { task in
                                    TaskBoardRow(notebook: notebook, task: task, width: geometry.size.width,
                                        availableHeight: geometry.size.height,
                                        editorSession: session.editor(for: task.id))
                                        .id(task.id)
                                }
                                if !completed.isEmpty {
                                    Button { showsCompleted.toggle() } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: showsCompleted ? "chevron.down" : "chevron.right")
                                            Text("已完成 \(completed.count)")
                                            Spacer(minLength: 0)
                                        }.font(.caption).foregroundStyle(.secondary).frame(minHeight: 28)
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityIdentifier("task-board-completed")
                                    if showsCompleted {
                                        ForEach(completed) { task in
                                            TaskBoardRow(notebook: notebook, task: task, width: geometry.size.width,
                                                availableHeight: geometry.size.height, editorSession: session.editor(for: task.id))
                                                .id(task.id)
                                        }
                                    }
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollIndicators(.never)
                        .scrollPosition(id: $scrollID, anchor: .top)
                        .onAppear {
                            // Before the first layout the completed rows do
                            // not yet exist as scroll targets. Issue the jump
                            // after this stack has mounted, only on entry.
                            guard let id = session.scrollID, let row = notebook.record(id),
                                  !row.isCompleted || showsCompleted else { return }
                            DispatchQueue.main.async {
                                guard session.scrollID == id else { return }
                                reader.scrollTo(id, anchor: .top)
                            }
                        }
                    }
                }
                TaskComposer(notebook: notebook, session: session, sidebar: true) { id in
                    session.scrollID = id
                    scrollID = id
                    showsCompleted = false
                }
                if notebook.issue != nil { NotebookSaveStatus(notebook: notebook) }
            } else {
                ScrollView { NotebookSaveStatus(notebook: notebook) }
                    .scrollIndicators(.never)
            }
        }
    }
}

/// Both surfaces submit directly from one fixed editor. Only the editor
/// session survives a remount, and only accepted text reaches the task store.
struct TaskComposer: View {
    let notebook: SidebarNotebook
    let session: TaskBoardSession
    let sidebar: Bool
    let accepted: (UUID) -> Void
    @TaskBoardState private var draft: String

    init(notebook: SidebarNotebook, session: TaskBoardSession, sidebar: Bool,
         accepted: @escaping (UUID) -> Void) {
        self.notebook = notebook
        self.session = session
        self.sidebar = sidebar
        self.accepted = accepted
        _draft = State(initialValue: session.draft)
    }

    private func submit() {
        guard notebook.readable, let field = session.composer.field, field.isEnabled,
              let window = field.window, window.attachedSheet == nil, !session.isComposing else { return }
        // Do not queue focus on a lazy row or act on the last SwiftUI snapshot.
        if field.currentEditor() == nil {
            if let prior = window.firstResponder as? NSTextView, prior.hasMarkedText() { return }
            guard window.takeEditingKey(), window.makeFirstResponder(nil),
                  window.makeFirstResponder(field) else { return }
        }
        guard let editor = field.currentEditor() as? NSTextView, window.firstResponder === editor,
              !editor.hasMarkedText() else { return }
        let body = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, let id = notebook.appendTaskBlock(body: body, asynchronously: true) else { return }
        // Clear synchronously. No later save callback may consume the next draft.
        editor.string = ""
        field.stringValue = ""
        session.draft = ""
        draft = ""
        accepted(id)
    }

    var body: some View {
        let empty = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 6) {
            Button(action: submit) {
                Image(systemName: empty ? "plus" : "arrow.up.circle.fill")
                    .font(.system(size: empty ? 14 : 18, weight: .medium))
                    .foregroundStyle(BoardSymbolStyle(accent: .accentColor, fallback: .primary))
                    .frame(width: 24, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(empty ? "输入待办" : "添加此待办")
            .accessibilityLabel("添加待办")
            .accessibilityIdentifier(sidebar ? "task-board-add" : "tasks-add")
            NativeSearchField(text: Binding(get: { draft }, set: { value in
                draft = value
                session.draft = value
            }), prompt: "添加待办", identifier: sidebar ? "task-board-draft" : "tasks-draft",
                reference: session.composer, retainVisibleDraft: { session.draft = $0 }, onSubmit: submit)
                .frame(maxWidth: .infinity).frame(height: sidebar ? 28 : 34)
            ZStack {
                TaskRecoveryNotice(notebook: notebook)
            }.frame(width: 24, height: 28)
        }
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(empty ? 0.018 : 0.045))
                .padding(.horizontal, -3)
                .padding(.vertical, -2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onAppear { draft = session.draft }
    }
}

struct TaskBoardRow: View {
    let notebook: SidebarNotebook
    let task: SidebarNotebook.Record
    let width: Double
    var availableHeight: CGFloat = .greatestFiniteMagnitude
    var isSidebar = true
    var compact = false
    var completedOnly = false
    var focusRequest = 0
    var onFocusRequestFinished: () -> Void = {}
    var onFocusChanged: (Bool) -> Void = { _ in }
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.paneAppearance) private var appearance
    @Environment(\.accessibilityEnabled) private var accessibilityEnabled
    @TaskBoardState private var hover = false
    var searchHighlights: [NSRange] = []
    var activeHighlight: NSRange?
    var findRequest: NotebookTextEditor.TaskFindRequest?
    @TaskBoardState var editorSession = NotebookTextEditor.Session()

    var body: some View {
        let strong = contrast == .increased || appearance.highContrast
        let showsDelete = hover || accessibilityEnabled || strong
        let editorWidth = max(1, width - 60)
        let verticalPadding: CGFloat = isSidebar ? 7 : (compact ? 6 : 12)
        let layout = SidebarNotebook.taskRowLayout(task.body, width: editorWidth, isSidebar: isSidebar,
            compact: compact, availableHeight: availableHeight - 2 * verticalPadding)
        let scrollHelp: String? = layout.overflows && !task.isEmpty ? "还有内容，可在待办内滚动查看" : nil
        HStack(alignment: .top, spacing: 6) {
            NativeActionButton(symbol: task.isCompleted ? "checkmark.circle.fill" : "circle",
                label: task.isCompleted ? "取消完成" : "完成待办",
                identifier: "task-board-toggle-" + task.id.uuidString, symbolSize: isSidebar ? 17 : 18,
                windowAction: toggleCompletion)
                .frame(width: 24, height: 28)
                .disabled(task.isEmpty)
            NotebookTextEditor(
                text: Binding(get: { [notebook, id = task.id] in notebook.record(id)?.body ?? "" },
                              set: { [notebook, id = task.id] in _ = notebook.updateRecord(id, body: $0, asynchronously: true) }),
                identifier: "task-board-editor-" + task.id.uuidString,
                accessibilityHelp: isSidebar ? scrollHelp : (task.localDayKey ?? "日期不详"),
                isSidebarEditor: isSidebar,
                fontSize: SidebarNotebook.taskFontSize(isSidebar: isSidebar, compact: compact), lineSpacing: NotebookTextEditor.taskLineSpacing,
                foreground: task.isCompleted && !completedOnly ? SidebarTextColor.secondary : SidebarTextColor.primary,
                focusRequest: focusRequest,
                onFocusRequestFinished: onFocusRequestFinished,
                onFocusChanged: onFocusChanged,
                onEndTaskEditing: { [notebook, id = task.id, onFocusChanged] in
                    notebook.endTaskEditing(id)
                    onFocusChanged(false)
                },
                revision: notebook.taskRevision, liveTaskRevision: { [notebook] in notebook.taskRevision },
                taskPeer: (task.id, notebook),
                session: editorSession, taskHighlights: searchHighlights,
                activeTaskHighlight: activeHighlight, taskFindRequest: findRequest,
                onTextEdit: { [notebook, id = task.id] in notebook.acceptRecordEdit(id, change: $0, body: $1) })
                .frame(height: layout.height, alignment: .top)
                .offset(y: isSidebar ? 2 : 0)
            NativeActionButton(symbol: "trash", label: "删除待办",
                identifier: "task-board-delete-" + task.id.uuidString, symbolSize: 12,
                windowAction: { window in
                    let wasDraft = notebook.taskDrafts.contains { $0.id == task.id }
                    NotebookTextEditor.finishMarkedText(matching: { $0 == "task-board-editor-" + task.id.uuidString })
                    notebook.taskRecovery.takeFocus(in: window)
                    if wasDraft {
                        notebook.endTaskEditing(task.id)
                        if notebook.record(task.id) == nil { return true }
                    }
                    return notebook.taskRecovery.delete(task.id)
                })
                .frame(width: 24, height: 28)
                .opacity(showsDelete ? 1 : 0)
                .allowsHitTesting(showsDelete)
        }
        .padding(.vertical, verticalPadding)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .overlay(alignment: .bottom) {
            Divider().opacity(strong ? 1 : (isSidebar ? 0.30 : 0.38)).padding(.leading, isSidebar ? 30 : 0)
                .allowsHitTesting(false)
        }
    }

    private func toggleCompletion(in window: NSWindow?) -> Bool {
        NotebookTextEditor.finishMarkedText(matching: { $0 == "task-board-editor-" + task.id.uuidString })
        notebook.taskRecovery.takeFocus(in: window)
        return notebook.taskRecovery.toggleCompletion(task.id)
    }
}
