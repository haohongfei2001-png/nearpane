import AppKit
import Observation
import SwiftUI

/// Structural task undo is owned by the task collection, not by a row that
/// disappears on deletion. Restoring one record never rewinds other edits.
@MainActor @Observable final class TaskRecovery {
    private struct DeletedTask {
        let record: SidebarNotebook.Record
        let index: Int
        let precedingID: UUID?
        let followingID: UUID?
    }
    @ObservationIgnored private weak var notebook: SidebarNotebook?
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private var contexts: [WeakContext] = []
    private var revision: UInt64 = 0

    init(notebook: SidebarNotebook) {
        self.notebook = notebook
        undoManager.groupsByEvent = false
        undoManager.levelsOfUndo = 100
    }

    var canUndo: Bool { _ = revision; return undoManager.canUndo }
    var canRedo: Bool { _ = revision; return undoManager.canRedo }

    @discardableResult func delete(_ id: UUID) -> Bool {
        guard let notebook, let index = notebook.taskRecords.firstIndex(where: { $0.id == id }) else { return false }
        let records = notebook.taskRecords
        let removed = DeletedTask(record: records[index], index: index,
            precedingID: index > 0 ? records[index - 1].id : nil,
            followingID: index + 1 < records.count ? records[index + 1].id : nil)
        _ = notebook.deleteRecord(id, asynchronously: true)
        guard notebook.record(id) == nil else { return false }
        register { $0.restore(removed) }
        revision &+= 1
        return true
    }

    private func restore(_ deleted: DeletedTask) {
        guard let notebook, notebook.record(deleted.record.id) == nil else { return }
        _ = notebook.edit(asynchronously: true) { contents in
            let before = deleted.followingID.flatMap { id in contents.taskRecords.firstIndex { $0.id == id } }
            let after = deleted.precedingID.flatMap { id in contents.taskRecords.firstIndex { $0.id == id } }.map { $0 + 1 }
            contents.taskRecords.insert(deleted.record, at: before ?? after ?? min(deleted.index, contents.taskRecords.count))
        }
        guard notebook.record(deleted.record.id) != nil else { return }
        register { _ = $0.delete(deleted.record.id) }
        revision &+= 1
    }

    private func register(_ action: @escaping @MainActor (TaskRecovery) -> Void) {
        let needsGroup = !undoManager.isUndoing && !undoManager.isRedoing
        if needsGroup { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { action(target) }
        }
        undoManager.setActionName("删除待办")
        if needsGroup { undoManager.endUndoGrouping() }
    }

    func undo() { if canUndo { undoManager.undo(); revision &+= 1 } }
    func redo() { if canRedo { undoManager.redo(); revision &+= 1 } }

    func takeFocus(in window: NSWindow?) {
        contexts.removeAll { $0.view == nil }
        guard let window, let view = contexts.compactMap(\.view).first(where: {
            $0.window === window && $0.history === self
        }) else { return }
        window.focusForEditing(view)
    }

    fileprivate func attach(_ view: TaskUndoContext.View) {
        contexts.removeAll { $0.view == nil }
        contexts.append(WeakContext(view: view))
    }
    private struct WeakContext { weak var view: TaskUndoContext.View? }
}

/// After an explicit structural action, the persistent collection is the edit
/// responder. Typing in a row still uses that text editor's native undo history.
struct TaskUndoContext: NSViewRepresentable {
    let history: TaskRecovery
    func makeNSView(context: Context) -> View {
        let view = View()
        view.history = history
        history.attach(view)
        return view
    }
    func updateNSView(_ view: View, context: Context) {
        guard view.history !== history else { return }
        view.history = history
        history.attach(view)
    }
    final class View: NSView, NSUserInterfaceValidations {
        weak var history: TaskRecovery?
        override var acceptsFirstResponder: Bool { true }
        override var undoManager: UndoManager? { history?.undoManager }
        @objc func undo(_ sender: Any?) { history?.undo() }
        @objc func redo(_ sender: Any?) { history?.redo() }
        func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            if item.action == Selector(("undo:")) { return history?.canUndo == true }
            if item.action == Selector(("redo:")) { return history?.canRedo == true }
            return false
        }
    }
}

struct TaskRecoveryNotice: View {
    let notebook: SidebarNotebook
    var body: some View {
        if notebook.taskRecovery.canUndo {
            HStack(spacing: 8) {
                Text("已删除待办").foregroundStyle(.secondary)
                NativeActionButton(title: "撤销", label: "撤销", identifier: "tasks-undo-delete", windowAction: { window in
                    guard notebook.taskRecovery.canUndo else { return false }
                    notebook.taskRecovery.takeFocus(in: window)
                    notebook.taskRecovery.undo()
                    return true
                }).fixedSize()
                Spacer(minLength: 0)
            }.font(.caption)
        }
    }
}
