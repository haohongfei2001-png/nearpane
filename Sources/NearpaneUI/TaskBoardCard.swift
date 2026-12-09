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
            TaskCompletionButton(isCompleted: task.isCompleted,
                identifier: "task-board-toggle-" + task.id.uuidString,
                action: toggleCompletion)
                .frame(width: 24, height: 28)
            NotebookTextEditor(
                text: Binding(get: { [notebook, id = task.id] in notebook.record(id)?.body ?? "" },
                              set: { [notebook, id = task.id] in _ = notebook.updateRecord(id, body: $0, asynchronously: true) }),
                identifier: "task-board-editor-" + task.id.uuidString,
                isSidebarEditor: isSidebar,
                fontSize: 13, foreground: SidebarTextColor.primary, focusRequest: focusRequest,
                onFocusChanged: { [onFocusAcquired, onFocusChanged] editing in
                    if editing { onFocusAcquired() }
                    onFocusChanged(editing)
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
    }

    private func toggleCompletion() {
        NotebookTextEditor.finishMarkedText()
        guard let current = notebook.record(task.id) else { return }
        _ = notebook.setCompleted(task.id, completed: !current.isCompleted, asynchronously: true)
    }
}

/// Use the native button action contract for the completion control. A SwiftUI
/// action can complete the model mutation while returning failure to AX clients.
@MainActor
private struct TaskCompletionButton: NSViewRepresentable {
    let isCompleted: Bool
    let identifier: String
    let action: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NativeButton(frame: .zero)
        button.title = ""
        button.setButtonType(.momentaryChange)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.target = context.coordinator
        button.action = #selector(Coordinator.performAction(_:))
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        NativeButton.record("update.begin", button, ["completed": isCompleted, "nextIdentifier": identifier])
        context.coordinator.action = action
        button.image = NSImage(systemSymbolName: isCompleted ? "checkmark.circle" : "circle",
            accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        button.setAccessibilityLabel(isCompleted ? "取消完成" : "完成待办")
        button.setAccessibilityIdentifier(identifier)
        NativeButton.record("update.end", button, ["completed": isCompleted])
    }

    static func dismantleNSView(_ button: NSButton, coordinator: Coordinator) {
        NativeButton.record("dismantle", button)
    }

    @MainActor
    final class NativeButton: NSButton {
        private static var sequence = 0

        static func identity(_ object: AnyObject?) -> String {
            object.map { String(reflecting: type(of: $0)) + ":" + String(describing: ObjectIdentifier($0)) } ?? "nil"
        }

        static func record(_ event: String, _ button: NSButton, _ extra: [String: Any] = [:]) {
            sequence += 1
            var row: [String: Any] = [
                "trace": "native-task-ax", "event": event, "sequence": sequence,
                "uptimeNS": DispatchTime.now().uptimeNanoseconds,
                "button": identity(button), "window": identity(button.window),
                "superview": identity(button.superview), "cell": identity(button.cell),
                "identifier": button.accessibilityIdentifier() ?? "",
                "keyWindow": identity(NSApp.keyWindow), "mainWindow": identity(NSApp.mainWindow),
                "firstResponder": identity(button.window?.firstResponder),
                "appActive": NSApp.isActive, "windowKey": button.window?.isKeyWindow ?? false,
                "enabled": button.isEnabled, "hidden": button.isHiddenOrHasHiddenAncestor,
                "action": button.action.map { NSStringFromSelector($0) } ?? "",
                "target": identity(button.target as AnyObject?),
                "axParent": identity(button.accessibilityParent() as AnyObject?)
            ]
            for (key, value) in extra { row[key] = value }
            guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }
            FileHandle.standardError.write(data + Data([10]))
        }

        override func accessibilityPerformPress() -> Bool {
            Self.record("ax.press.begin", self)
            let result = super.accessibilityPerformPress()
            Self.record("ax.press.end", self, ["superReturned": result])
            return result
        }

        override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
            Self.record("sendAction.begin", self, ["sendTarget": Self.identity(target as AnyObject?)])
            let result = super.sendAction(action, to: target)
            Self.record("sendAction.end", self, ["superReturned": result])
            return result
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            Self.record("view.willMoveWindow", self, ["nextWindow": Self.identity(newWindow)])
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            Self.record("view.didMoveWindow", self)
        }

        override func viewWillMove(toSuperview newSuperview: NSView?) {
            Self.record("view.willMoveSuperview", self, ["nextSuperview": Self.identity(newSuperview)])
            super.viewWillMove(toSuperview: newSuperview)
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            Self.record("view.didMoveSuperview", self)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func performAction(_ sender: NSButton) {
            NativeButton.record("target.begin", sender)
            action()
            NativeButton.record("target.end", sender)
        }
    }
}
