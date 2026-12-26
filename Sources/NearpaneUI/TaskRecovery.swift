import AppKit
import Observation
import SwiftUI

/// The task collection owns undo across pages and filters. A row may leave
/// the current view immediately when completed, reopened or removed.
@MainActor @Observable final class TaskRecovery {
    enum Action: String {
        case delete = "删除待办"
        case complete = "完成待办"
        case reopen = "取消完成"

        var message: String {
            switch self {
            case .delete: "已删除待办"
            case .complete: "已完成待办"
            case .reopen: "已取消完成"
            }
        }
    }
    private struct DeletedTask {
        let record: SidebarNotebook.Record
        let index: Int
        let precedingID: UUID?
        let followingID: UUID?
    }
    @ObservationIgnored private weak var notebook: SidebarNotebook?
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private var contexts: [WeakContext] = []
    @ObservationIgnored private var noticeExpiry: Task<Void, Never>?
    private(set) var notice: String?
    private var revision: UInt64 = 0

    init(notebook: SidebarNotebook) {
        self.notebook = notebook
        undoManager.groupsByEvent = false
        undoManager.levelsOfUndo = 100
    }

    var canUndo: Bool { _ = revision; return undoManager.canUndo }
    var canRedo: Bool { _ = revision; return undoManager.canRedo }
    struct Target {
        let token = UUID()
        let action: Action
        let id: UUID
        let title: String
    }
    private var currentTarget: Target?
    var undoTarget: Target? { canUndo ? currentTarget : nil }
    var undoAction: Action? { undoTarget?.action }

    private static func title(_ record: SidebarNotebook.Record) -> String {
        let prefix = record.body.drop(while: { $0.isWhitespace }).prefix(49)
        let preview = prefix.prefix(while: { !$0.isNewline })
        return String(preview.prefix(48)) + (preview.count > 48 ? "…" : "")
    }

    func title(for target: Target) -> String {
        if target.action != .delete, let row = notebook?.record(target.id), !row.isEmpty {
            return Self.title(row)
        }
        return target.title
    }

    @discardableResult func toggleCompletion(_ id: UUID) -> Bool {
        guard let row = notebook?.record(id), row.kind == .task else { return false }
        let now = Date()
        return changeCompletion(id, completedAt: row.isCompleted ? nil : now,
            updatedAt: now, action: row.isCompleted ? .reopen : .complete)
    }

    private func changeCompletion(_ id: UUID, completedAt: Date?, updatedAt: Date, action: Action) -> Bool {
        guard let notebook, let row = notebook.record(id), row.kind == .task,
              row.isCompleted != (completedAt != nil) else { return false }
        let previousCompletion = row.completedAt, previousUpdate = row.updatedAt
        _ = notebook.setTaskCompletion(id, completedAt: completedAt, updatedAt: updatedAt, asynchronously: true)
        guard let changed = notebook.record(id), changed.completedAt == completedAt else { return false }
        register(action, record: row) { history in
            guard let current = history.notebook?.record(id), current.completedAt == completedAt else { return }
            // A subsequent text edit owns its new modification date. Only the
            // original transition may move that date back along with its flag.
            _ = history.changeCompletion(id, completedAt: previousCompletion,
                updatedAt: current.updatedAt == updatedAt ? previousUpdate : current.updatedAt, action: action)
        }
        return true
    }

    @discardableResult func delete(_ id: UUID) -> Bool {
        guard let notebook, let index = notebook.taskRecords.firstIndex(where: { $0.id == id }) else { return false }
        let records = notebook.taskRecords
        let removed = DeletedTask(record: records[index], index: index,
            precedingID: index > 0 ? records[index - 1].id : nil,
            followingID: index + 1 < records.count ? records[index + 1].id : nil)
        _ = notebook.deleteRecord(id, asynchronously: true)
        guard notebook.record(id) == nil else { return false }
        register(.delete, record: removed.record) { $0.restore(removed) }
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
        // Text edits use a different undo manager. Redo is authorized only
        // for the exact revision restored here, including after focus moves.
        let restored = deleted.record
        register(.delete, record: restored) { history in
            guard history.notebook?.record(restored.id) == restored else { return }
            _ = history.delete(restored.id)
        }
    }

    private func register(_ operation: Action, record: SidebarNotebook.Record,
                          _ action: @escaping @MainActor (TaskRecovery) -> Void) {
        // Capture the previous target on the real undo item. This survives
        // direct menu undo/redo, branch replacement and the history limit.
        // Keep the task text out of the application's global Edit menu.
        let previous = undoTarget
        if !undoManager.isUndoing {
            currentTarget = Target(action: operation, id: record.id, title: Self.title(record))
        }
        let needsGroup = !undoManager.isUndoing && !undoManager.isRedoing
        if needsGroup { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                if target.undoManager.isUndoing {
                    target.currentTarget = previous
                    target.noticeExpiry?.cancel()
                    target.notice = nil
                }
                action(target)
                target.revision &+= 1
            }
        }
        undoManager.setActionName(operation.rawValue)
        if needsGroup { undoManager.endUndoGrouping() }
        revision &+= 1
        noticeExpiry?.cancel()
        notice = undoManager.isUndoing ? nil : operation.message
        if notice != nil {
            noticeExpiry = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.notice = nil
            }
        }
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
    var dedicatedRow = false
    var compact = false

    var body: some View {
        let history = notebook.taskRecovery
        if let target = history.undoTarget {
            let title = history.title(for: target)
            let label = "撤销" + target.action.rawValue + "「" + title + "」"
            HStack(spacing: 4) {
                if dedicatedRow {
                    Text((history.notice ?? target.action.message) + " · " + title)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                } else if !compact, let notice = history.notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                NativeActionButton(symbol: compact ? "arrow.uturn.backward" : nil,
                    title: compact ? "" : "撤销", label: label,
                    identifier: target.action == .delete ? "tasks-undo-delete" : "tasks-undo-completion",
                    windowAction: { window in
                    guard history.undoTarget?.token == target.token else { return false }
                    history.takeFocus(in: window)
                    guard history.undoTarget?.token == target.token else { return false }
                    history.undo()
                    return true
                })
                .frame(width: compact ? 24 : 36, height: 28)
                .help(label)
            }
        }
    }
}
