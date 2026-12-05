import AppKit
import SwiftUI
import NearpaneCore

private typealias TaskBoardState<Value> = State<Value>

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
                                    TaskBoardRow(notebook: notebook, task: task, width: geometry.size.width, focusRequest: addedTaskID == task.id ? 1 : 0)
                                        .id(task.id)
                                }
                            }
                        }
                        .overlayScrollbars()
                        .onChange(of: notebook.taskRecords.last?.id) { _, id in
                            guard let id else { return }
                            reader.scrollTo(id, anchor: .bottom)
                        }
                    }
                }
                HStack {
                    Spacer()
                    Button {
                        NotebookTextEditor.finishMarkedText()
                        notebook.markTasksBoardInUse()
                        addedTaskID = notebook.appendTaskBlock()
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
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { notebook.markTasksBoardInUse() })
        .onAppear { _ = notebook.activate() }
    }
}

struct TaskBoardRow: View {
    let notebook: SidebarNotebook
    let task: SidebarNotebook.Record
    let width: Double
    var focusRequest = 0

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button {
                NotebookTextEditor.finishMarkedText()
                notebook.markTasksBoardInUse()
                _ = notebook.setCompleted(task.id, completed: !task.isCompleted)
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle" : "circle")
                    .font(.system(size: 15)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isCompleted ? "取消完成" : "完成待办")
            .accessibilityIdentifier("task-board-toggle-" + task.id.uuidString)
            NotebookTextEditor(
                text: Binding(get: { notebook.record(task.id)?.body ?? "" },
                              set: {
                                  notebook.markTasksBoardInUse()
                                  _ = notebook.updateRecord(task.id, body: $0)
                              }),
                identifier: "task-board-editor-" + task.id.uuidString,
                fontSize: 13, foreground: SidebarTextColor.primary, focusRequest: focusRequest)
                .frame(height: SidebarNotebook.taskRowHeight(task.body, width: max(80, width - 30)))
                .opacity(task.isCompleted ? 0.5 : 1)
        }
    }
}
