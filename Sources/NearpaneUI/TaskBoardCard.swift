import AppKit
import SwiftUI
import NearpaneCore

private typealias TaskBoardState<Value> = State<Value>

/// An independent board backed by the task domain, never by notebook paragraphs.
struct TaskBoardCard: View {
    let notebook: SidebarNotebook
    @TaskBoardState private var addedTaskID: UUID?
    @TaskBoardState private var showsCompleted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if notebook.readable {
                GeometryReader { geometry in
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(notebook.currentTasks) { task in
                                    TaskBoardRow(notebook: notebook, task: task, width: geometry.size.width,
                                        focusRequest: addedTaskID == task.id ? 1 : 0,
                                        onFocusAcquired: { if addedTaskID == task.id { addedTaskID = nil } })
                                        .id(task.id)
                                }
                                if !notebook.completedTasks.isEmpty {
                                    Button { showsCompleted.toggle() } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: showsCompleted ? "chevron.down" : "chevron.right")
                                            Text("已完成 \(notebook.completedTasks.count)")
                                            Spacer(minLength: 0)
                                        }.font(.caption).foregroundStyle(.secondary).frame(minHeight: 28)
                                            .contentShape(Rectangle())
                                    }.buttonStyle(.plain).accessibilityIdentifier("task-board-completed")
                                    if showsCompleted {
                                        ForEach(notebook.completedTasks) { task in
                                            TaskBoardRow(notebook: notebook, task: task, width: geometry.size.width)
                                                .id(task.id)
                                        }
                                    }
                                }
                            }
                        }
                        .scrollIndicators(.never)
                        .onChange(of: addedTaskID) { _, id in
                            guard let id else { return }
                            reader.scrollTo(id, anchor: .top)
                        }
                    }
                }
                HStack {
                    Spacer(minLength: 0)
                    TaskRecoveryNotice(notebook: notebook)
                    Button {
                        NotebookTextEditor.finishMarkedText()
                        addedTaskID = notebook.appendTaskBlock(asynchronously: true)
                    } label: {
                        Image(systemName: "plus").font(.system(size: 13))
                            .frame(width: 28, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加待办")
                    .accessibilityIdentifier("task-board-add")
                }
            }
            if notebook.issue != nil || !notebook.readable { NotebookSaveStatus(notebook: notebook) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-board")
        .background(TaskUndoContext(history: notebook.taskRecovery))
        .onAppear { _ = notebook.activate(asynchronously: true) }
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
    @TaskBoardState private var editorSession = NotebookTextEditor.Session()

    var body: some View {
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
                .frame(height: SidebarNotebook.taskRowHeight(task.body, width: max(80, width - 60), isSidebar: isSidebar))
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
    }

    private func toggleCompletion(in window: NSWindow?) -> Bool {
        NotebookTextEditor.finishMarkedText(matching: { $0 == "task-board-editor-" + task.id.uuidString })
        notebook.taskRecovery.takeFocus(in: window)
        return notebook.taskRecovery.toggleCompletion(task.id)
    }
}
