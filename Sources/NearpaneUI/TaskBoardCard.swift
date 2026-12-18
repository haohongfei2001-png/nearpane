import AppKit
import SwiftUI
import NearpaneCore

private typealias TaskBoardState<Value> = State<Value>

/// Only keep editors the user actually worked in. An independent, small
/// per-surface history lets a group of tasks survive a trip to another board
/// without retaining an editor for every item in a long list.
@MainActor final class TaskBoardSession {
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
    @TaskBoardState private var addedTaskID: UUID?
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
            board.padding(.horizontal, 12)
                .padding(.vertical, max(0, min(12, (bounds.size.height - 60) / 2)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-board")
        .background(TaskUndoContext(history: notebook.taskRecovery))
        .onAppear { _ = notebook.activate(asynchronously: true) }
        .onDisappear {
            session.showsCompleted = showsCompleted
            session.scrollID = scrollID
            session.discardMissing(in: notebook)
        }
    }

    // Read once per render so the empty cue, scroll region and action label
    // agree when the first draft is added or the last one disappears.
    private var board: some View {
        let current = notebook.currentTasks
        let completed = notebook.completedTasks
        let isEmpty = current.isEmpty && completed.isEmpty
        return VStack(alignment: .leading, spacing: 4) {
            if notebook.readable {
                GeometryReader { geometry in
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(current) { task in
                                    TaskBoardRow(notebook: notebook, task: task, width: geometry.size.width,
                                        focusRequest: addedTaskID == task.id ? 1 : 0,
                                        onFocusAcquired: { if addedTaskID == task.id { addedTaskID = nil } },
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
                                                editorSession: session.editor(for: task.id))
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
                                guard addedTaskID == nil else { return }
                                reader.scrollTo(id, anchor: .top)
                            }
                        }
                        .onChange(of: addedTaskID) { _, id in
                            guard let id else { return }
                            reader.scrollTo(id, anchor: .top)
                        }
                    }
                }
                .overlay(alignment: .center) {
                    if isEmpty {
                        Text("还没有待办")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .accessibilityIdentifier("task-board-empty")
                            .allowsHitTesting(false)
                    }
                }
                HStack {
                    Spacer(minLength: 0)
                    TaskRecoveryNotice(notebook: notebook)
                    Button {
                        NotebookTextEditor.finishMarkedText()
                        addedTaskID = notebook.appendTaskBlock(asynchronously: true)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus").font(.system(size: 13, weight: .medium))
                            if isEmpty {
                                Text("添加待办").font(.callout.weight(.medium)).lineLimit(1)
                            }
                        }
                        .padding(.horizontal, isEmpty ? 9 : 0)
                        .frame(minWidth: 28, minHeight: 28)
                        .background {
                            if isEmpty { Capsule().fill(.primary.opacity(0.08)) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加待办")
                    .accessibilityIdentifier("task-board-add")
                }
                if notebook.issue != nil { NotebookSaveStatus(notebook: notebook) }
            } else {
                ScrollView { NotebookSaveStatus(notebook: notebook) }
            }
        }
    }
}

struct TaskBoardRow: View {
    let notebook: SidebarNotebook
    let task: SidebarNotebook.Record
    let width: Double
    var isSidebar = true
    var completedOnly = false
    var focusRequest = 0
    var onFocusAcquired: () -> Void = {}
    var onFocusChanged: (Bool) -> Void = { _ in }
    @TaskBoardState var editorSession = NotebookTextEditor.Session()

    var body: some View {
        let editorWidth = max(1, width - 60)
        let shownHeight = SidebarNotebook.taskRowHeight(task.body, width: editorWidth, isSidebar: isSidebar)
        let hasMoreText = isSidebar && !task.isEmpty
            && SidebarNotebook.taskRowHeight(task.body, width: editorWidth, isSidebar: false) > shownHeight
        HStack(alignment: .top, spacing: 6) {
            NativeActionButton(symbol: task.isCompleted ? "checkmark.circle" : "circle",
                label: task.isCompleted ? "取消完成" : "完成待办",
                identifier: "task-board-toggle-" + task.id.uuidString,
                windowAction: toggleCompletion)
                .frame(width: 24, height: 28)
                .disabled(task.isEmpty)
            NotebookTextEditor(
                text: Binding(get: { [notebook, id = task.id] in notebook.record(id)?.body ?? "" },
                              set: { [notebook, id = task.id] in _ = notebook.updateRecord(id, body: $0, asynchronously: true) }),
                identifier: "task-board-editor-" + task.id.uuidString,
                accessibilityHelp: isSidebar ? nil : (task.localDayKey ?? "日期不详"),
                isSidebarEditor: isSidebar,
                fontSize: 13, foreground: SidebarTextColor.primary, focusRequest: focusRequest,
                onFocusChanged: { [onFocusAcquired, onFocusChanged] editing in
                    if editing { onFocusAcquired() }
                    onFocusChanged(editing)
                },
                onEndTaskEditing: { [notebook, id = task.id, onFocusChanged] in
                    notebook.endTaskEditing(id)
                    onFocusChanged(false)
                },
                revision: notebook.taskRevision, session: editorSession,
                onTextEdit: { [notebook, id = task.id] in notebook.acceptRecordEdit(id, change: $0, body: $1) })
                .frame(height: shownHeight)
                .opacity(task.isCompleted && !completedOnly ? 0.5 : 1)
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
        }
        .overlay(alignment: .bottomTrailing) {
            if hasMoreText {
                // Use the existing action gutter so the cue neither covers
                // the editable text nor changes the compact row height.
                TaskBoardOverflowCue(taskID: task.id)
                    .frame(width: 24, height: 12)
                    .allowsHitTesting(false)
            }
        }
    }

    private func toggleCompletion(in window: NSWindow?) -> Bool {
        NotebookTextEditor.finishMarkedText(matching: { $0 == "task-board-editor-" + task.id.uuidString })
        notebook.taskRecovery.takeFocus(in: window)
        return notebook.taskRecovery.toggleCompletion(task.id)
    }
}

private struct TaskBoardOverflowCue: NSViewRepresentable {
    let taskID: UUID

    func makeNSView(context: Context) -> NSTextField {
        let label = NSTextField(labelWithString: "…")
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        label.setAccessibilityElement(true)
        label.setAccessibilityLabel("还有内容，可在待办内滚动查看")
        return label
    }

    func updateNSView(_ label: NSTextField, context: Context) {
        label.setAccessibilityIdentifier("task-board-text-overflow-" + taskID.uuidString)
    }
}
