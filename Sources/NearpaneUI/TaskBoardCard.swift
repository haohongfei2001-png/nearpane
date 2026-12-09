import AppKit
import SwiftUI
import NearpaneCore

private typealias TaskBoardState<Value> = State<Value>

// Isolated diagnostic commit only. Preserve the original action and focus path.
// Records identities, lengths and lifecycle order; never records editor text.
private enum TaskBoardAXTrace {
    @MainActor private static var sequence: UInt64 = 0
    @MainActor static func record(_ event: String, notebook: SidebarNotebook,
        id: UUID, sidebar: Bool, detail: [String: Any] = [:]) {
        sequence &+= 1
        let window = NSApp?.keyWindow
        let responder = window?.firstResponder
        let editor = responder as? NSTextView
        var row: [String: Any] = [
            "trace": "task-board-ax", "sequence": sequence,
            "uptimeNS": DispatchTime.now().uptimeNanoseconds, "event": event,
            "id": id.uuidString, "sidebar": sidebar,
            "textRevision": notebook.textRevision,
            "keyWindow": window?.windowNumber ?? -1,
            "firstResponderClass": responder.map { String(describing: type(of: $0)) } ?? "",
            "firstResponderID": editor?.accessibilityIdentifier() ?? "",
            "marked": editor?.hasMarkedText() ?? false,
            "eventType": NSApp?.currentEvent?.type.rawValue ?? 0
        ]
        if let current = notebook.record(id) {
            row["completed"] = current.isCompleted
            row["bodyUTF16Count"] = current.body.utf16.count
        }
        for (key, value) in detail { row[key] = value }
        guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
        FileHandle.standardError.write(data)
        FileHandle.standardError.write(Data([10]))
    }
}

/// An independent board backed by the task domain, never by notebook paragraphs.
struct TaskBoardCard: View {
    let notebook: SidebarNotebook
    @TaskBoardState private var addedTaskID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if notebook.readable {
                GeometryReader { geometry in
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(notebook.taskRecords) { task in
                                    TaskBoardRow(notebook: notebook, task: task, width: geometry.size.width,
                                        focusRequest: addedTaskID == task.id ? 1 : 0,
                                        onFocusAcquired: { if addedTaskID == task.id { addedTaskID = nil } })
                                        .id(task.id)
                                }
                            }
                        }
                        .scrollIndicators(.never)
                        .onChange(of: addedTaskID) { _, id in
                            guard let id else { return }
                            reader.scrollTo(id, anchor: .bottom)
                        }
                    }
                }
                HStack {
                    Spacer()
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
        .onAppear { _ = notebook.activate(asynchronously: true) }
    }
}

struct TaskBoardRow: View {
    let notebook: SidebarNotebook
    let task: SidebarNotebook.Record
    let width: Double
    var isSidebar = true
    var focusRequest = 0
    var onFocusAcquired: () -> Void = {}
    var onFocusChanged: (Bool) -> Void = { _ in }
    @TaskBoardState private var editorSession = NotebookTextEditor.Session()

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button {
                TaskBoardAXTrace.record("toggle.begin", notebook: notebook, id: task.id, sidebar: isSidebar)
                defer { TaskBoardAXTrace.record("toggle.end", notebook: notebook, id: task.id, sidebar: isSidebar) }
                NotebookTextEditor.finishMarkedText()
                TaskBoardAXTrace.record("toggle.after-finish-marked", notebook: notebook, id: task.id, sidebar: isSidebar)
                guard let current = notebook.record(task.id) else { return }
                let accepted = notebook.setCompleted(task.id, completed: !current.isCompleted, asynchronously: true)
                TaskBoardAXTrace.record("toggle.after-model", notebook: notebook, id: task.id, sidebar: isSidebar,
                    detail: ["accepted": accepted])
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle" : "circle")
                    .font(.system(size: 15)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isCompleted ? "取消完成" : "完成待办")
            .accessibilityIdentifier("task-board-toggle-" + task.id.uuidString)
            NotebookTextEditor(
                text: Binding(get: { [notebook, id = task.id] in notebook.record(id)?.body ?? "" },
                              set: { [notebook, id = task.id] in _ = notebook.updateRecord(id, body: $0, asynchronously: true) }),
                identifier: "task-board-editor-" + task.id.uuidString,
                isSidebarEditor: isSidebar,
                fontSize: 13, foreground: SidebarTextColor.primary, focusRequest: focusRequest,
                onFocusChanged: { [onFocusAcquired, onFocusChanged, notebook, id = task.id, isSidebar] editing in
                    TaskBoardAXTrace.record("focus.begin", notebook: notebook, id: id, sidebar: isSidebar,
                        detail: ["editing": editing])
                    if editing { onFocusAcquired() }
                    onFocusChanged(editing)
                    TaskBoardAXTrace.record("focus.end", notebook: notebook, id: id, sidebar: isSidebar,
                        detail: ["editing": editing])
                },
                revision: notebook.textRevision, session: editorSession,
                onTextEdit: { [notebook, id = task.id] in notebook.acceptRecordEdit(id, change: $0, body: $1) })
                .frame(height: SidebarNotebook.taskRowHeight(task.body, width: max(80, width - 60)))
                .opacity(task.isCompleted ? 0.5 : 1)
            Button {
                NotebookTextEditor.finishMarkedText()
                _ = notebook.deleteRecord(task.id, asynchronously: true)
            } label: {
                Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除待办")
            .accessibilityIdentifier("task-board-delete-" + task.id.uuidString)
        }
        .onAppear { TaskBoardAXTrace.record("row.appear", notebook: notebook, id: task.id, sidebar: isSidebar) }
        .onDisappear { TaskBoardAXTrace.record("row.disappear", notebook: notebook, id: task.id, sidebar: isSidebar) }
        .onChange(of: task.isCompleted) { old, new in
            TaskBoardAXTrace.record("row.completed-published", notebook: notebook, id: task.id, sidebar: isSidebar,
                detail: ["old": old, "new": new])
        }
        .onChange(of: notebook.textRevision) { old, new in
            TaskBoardAXTrace.record("row.revision-published", notebook: notebook, id: task.id, sidebar: isSidebar,
                detail: ["old": old, "new": new])
        }
    }
}
