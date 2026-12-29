import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized) struct TaskRecoveryTests {
    @Test func narrowBoardKeepsInputWidthAndTracksSuccessiveUndoTargets() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let first = try #require(notebook.appendTaskBlock(body: "取快递"))
        let second = try #require(notebook.appendTaskBlock(body: "交材料"))
        let session = TaskBoardSession()
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook, session: session)
            .frame(width: 240, height: 144).environment(\.accessibilityEnabled, true))
        let panel = TaskRecoveryReferencePanel(contentRect: NSRect(x: 10000, y: 10000, width: 240, height: 144),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        defer { panel.close() }
        try await settle([host], "composer mounted") { (session.composer.field?.frame.width ?? 0) > 100 }
        let width = try #require(session.composer.field?.frame.width)
        let history = notebook.taskRecovery
        try #require(history.delete(first))
        let prior = try #require(history.undoTarget?.token)
        try #require(history.delete(second))
        let latest = try #require(history.undoTarget?.token)
        #expect(prior != latest)
        let id = "tasks-undo-delete"
        try await settle([host], "latest undo action identifies the second task") {
            self.button(in: host, id: id)?.accessibilityLabel()?.contains("交材料") == true
        }
        #expect(session.composer.field?.frame.width == width)
        history.undoManager.undo()
        try await settle([host], "direct menu undo shows the previous task") {
            self.button(in: host, id: id)?.accessibilityLabel()?.contains("取快递") == true
        }
        #expect(history.undoTarget?.token == prior)
        history.redo()
        #expect(history.undoTarget?.id == second)
        #expect(await notebook.finishSaving())
    }

    @Test func redoDeletionChecksOnlyItsOwnRestoredVersion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let first = try #require(notebook.appendTaskBlock(body: "one"))
        let second = try #require(notebook.appendTaskBlock(body: "two"))
        let history = notebook.taskRecovery
        try #require(history.delete(first))
        history.undo()
        try #require(notebook.updateRecord(second, body: "other"))
        history.redo()
        #expect(notebook.record(first) == nil)
        history.undo()
        try #require(notebook.updateRecord(first, body: "edited"))
        #expect(await notebook.finishSaving())
        // Direct AppKit redo also passes through the version check.
        history.undoManager.redo()
        #expect(!history.canRedo)
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.record(first)?.body == "edited")
        #expect(reopened.record(second)?.body == "other")
    }

    @Test func emptyDraftIsTransientAndOnlyExplicitDeletionRemovesASavedTask() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        try #require(notebook.updateContinuousText("春风 夏风 秋风"))
        let revision = notebook.textRevision
        let abandoned = try #require(notebook.appendTaskBlock(asynchronously: true))
        #expect(notebook.appendTaskBlock(asynchronously: true) == abandoned)
        #expect(notebook.appendTaskBlock() == abandoned)
        #expect(notebook.taskDrafts.map(\.id) == [abandoned])
        try #require(notebook.updateRecord(abandoned, body: "  ", asynchronously: true))
        #expect(notebook.taskRecords.isEmpty && !notebook.hasUnsavedChanges)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).taskRecords.isEmpty)
        notebook.endTaskEditing(abandoned)
        #expect(notebook.visibleTaskRecords.isEmpty)

        let id = try #require(notebook.appendTaskBlock())
        try #require(notebook.updateRecord(id, body: "第一项", asynchronously: true))
        try #require(notebook.updateRecord(id, body: "", asynchronously: true))
        #expect(notebook.record(id)?.body == "")
        let fresh = try #require(notebook.appendTaskBlock())
        #expect(fresh != id)
        notebook.endTaskEditing(fresh)
        notebook.endTaskEditing(id)
        #expect(notebook.record(id)?.body == "第一项")
        #expect(!notebook.taskRecovery.canUndo)
        try #require(notebook.taskRecovery.delete(id))
        #expect(notebook.record(id) == nil)
        notebook.taskRecovery.undo()
        #expect(notebook.record(id)?.body == "第一项")
        try #require(notebook.taskRecovery.toggleCompletion(id))
        notebook.taskRecovery.undo()
        #expect(notebook.textRevision == revision && notebook.continuousText == "春风 夏风 秋风")
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.taskRecords.map(\.id) == [id])
        #expect(reopened.record(id)?.body == "第一项")
        try #require(notebook.updateContinuousText("春风 秋风"))
        #expect(notebook.textRevision != revision)
    }

    @Test func shutdownDuringClearKeepsOrderIdentityAndCompletion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: "周五交材料"))
        _ = try #require(notebook.appendTaskBlock(body: "打印回执"))
        try #require(notebook.taskRecovery.toggleCompletion(id))
        let original = notebook.taskRecords
        try #require(notebook.updateRecord(id, body: "  ", asynchronously: true))
        #expect(notebook.record(id)?.isEmpty == true)
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.taskRecords == original)
        #expect(reopened.record(id)?.isCompleted == true)
        #expect(reopened.taskDrafts.isEmpty)
    }

    @Test func completionHistoryCoexistsWithNewerTextAndDeletion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let first = try #require(notebook.appendTaskBlock(body: "first"))
        let second = try #require(notebook.appendTaskBlock(body: "second"))
        let history = notebook.taskRecovery
        try #require(history.toggleCompletion(first))
        let completed = try #require(notebook.record(first)?.completedAt)
        #expect(history.undoAction == .complete)
        try #require(history.toggleCompletion(first))
        #expect(history.undoAction == .reopen)
        #expect(notebook.record(first)?.completedAt == nil)
        try #require(notebook.updateRecord(first, body: "new body", asynchronously: true))
        try #require(notebook.updateRecord(second, body: "other edit", asynchronously: true))
        let edited = try #require(notebook.record(first))
        try #require(history.delete(first))
        #expect(history.undoAction == .delete)
        history.undo()
        #expect(notebook.record(first) == edited)
        #expect(history.undoTarget?.id == first && history.undoAction == .reopen)
        history.undo()
        #expect(notebook.record(first)?.completedAt == completed)
        #expect(notebook.record(first)?.updatedAt == edited.updatedAt)
        #expect(notebook.record(first)?.body == "new body")
        history.undo()
        #expect(notebook.record(first) == edited)
        #expect(!history.canUndo)
        history.redo()
        #expect(notebook.record(first)?.completedAt == completed)
        history.redo()
        #expect(notebook.record(first) == edited)
        history.redo()
        #expect(notebook.record(first) == nil)
        history.undo()
        #expect(notebook.taskRecords.map(\.id) == [first, second])
        #expect(notebook.record(second)?.body == "other edit")
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).taskRecords == notebook.taskRecords)
    }

    @Test func filteredCompletionKeepsTheSameUndoTargetAcrossSurfaceChanges() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let old = SidebarNotebook.Record(body: "review older draft", kind: .task)
        let newer = (1...20).map { SidebarNotebook.Record(body: "review \($0)", kind: .task,
            isCompleted: true, completedAt: Date()) }
        let other = SidebarNotebook.Record(body: "another activity", kind: .task)
        try #require(notebook.edit { $0.records = [old] + newer + [other] })
        let original = try #require(notebook.record(old.id))
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        navigation.rememberNotebookBookmark(.init(query: "review", selectedDate: nil, targetBlockID: nil,
            handledLinkRevision: nil, taskFilter: "unfinished"), for: .tasksArchive)
        let host = NSHostingView(rootView: AnyView(NotebookLibraryView(notebook: notebook, kind: .tasks,
            navigation: navigation).environment(\.accessibilityEnabled, true)))
        let panel = TaskRecoveryReferencePanel(contentRect: NSRect(x: 10000, y: 10000, width: 600, height: 420),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        defer { panel.close() }
        let control = "task-board-toggle-" + old.id.uuidString
        try await settle([host], "query and unfinished filter show the original task") {
            self.button(in: host, id: control) != nil &&
                self.editor(in: host, id: "task-board-editor-" + other.id.uuidString) == nil
        }
        let toggle = try #require(button(in: host, id: control))
        #expect(toggle.accessibilityPerformPress())
        #expect(notebook.record(old.id)?.isCompleted == true)
        let token = try #require(notebook.taskRecovery.undoTarget?.token)
        try await settle([host], "task leaves the filtered library with immediate undo") {
            self.button(in: host, id: control) == nil &&
                self.button(in: host, id: "tasks-undo-completion") != nil
        }
        host.rootView = AnyView(TaskBoardCard(notebook: notebook).environment(\.accessibilityEnabled, true))
        try #require(notebook.updateRecord(other.id, body: "keep this edit", asynchronously: true))
        try await settle([host], "same undo target survives remount") {
            notebook.taskRecovery.undoTarget?.token == token && self.button(in: host, id: "tasks-undo-completion") != nil
        }
        #expect(button(in: host, id: control) == nil)
        let undo = try #require(button(in: host, id: "tasks-undo-completion"))
        #expect(undo.accessibilityLabel()?.contains("review older draft") == true)
        undo.performClick(nil)
        try await settle([host], "restored task is visible without expanding completed history") {
            self.button(in: host, id: control) != nil
        }
        #expect(notebook.record(old.id) == original)
        #expect(notebook.currentTasks.map(\.id) == [other.id, old.id])
        #expect(notebook.record(other.id)?.body == "keep this edit")
        #expect(await notebook.finishSaving())
    }

    @Test func filteredLibraryDeleteAndUndoPreserveBothMatchesOnReopen() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let first = try #require(notebook.appendTaskBlock(body: "检查第一份稿"))
        let hidden = try #require(notebook.appendTaskBlock(body: "另一个项目"))
        let last = try #require(notebook.appendTaskBlock(body: "检查第二份稿"))
        let completed = try #require(notebook.appendTaskBlock(body: "检查已定稿"))
        try #require(notebook.setCompleted(completed, completed: true))
        let original = notebook.taskRecords
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        navigation.rememberNotebookBookmark(.init(query: "检查", selectedDate: nil, targetBlockID: nil,
            handledLinkRevision: nil, taskFilter: "unfinished"), for: .tasksArchive)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks,
            navigation: navigation).environment(\.accessibilityEnabled, true))
        let panel = TaskRecoveryReferencePanel(contentRect: NSRect(x: 10000, y: 10000, width: 640, height: 500),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = host
        panel.orderFront(nil)
        defer { panel.close() }
        func deleteButton(_ id: UUID) -> NativeActionButton.Button? {
            button(in: host, id: "task-board-delete-" + id.uuidString)
        }
        func onlyMatchesVisible() -> Bool {
            deleteButton(first) != nil && deleteButton(last) != nil &&
                deleteButton(hidden) == nil && deleteButton(completed) == nil
        }
        try await settle([host], "two unfinished search results") { onlyMatchesVisible() }
        let remove = try #require(deleteButton(last))
        remove.performClick(nil)
        try await settle([host], "only the selected match leaves the filtered list") {
            deleteButton(first) != nil && deleteButton(last) == nil &&
                self.button(in: host, id: "tasks-undo-delete") != nil
        }
        #expect(notebook.record(last) == nil)
        let undo = try #require(button(in: host, id: "tasks-undo-delete"))
        undo.performClick(nil)
        try await settle([host], "undo restores the filtered list") { onlyMatchesVisible() }
        #expect(notebook.taskRecords == original)
        try #require(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).taskRecords == original)
    }

    @Test func undoRestoresOnlyTheDeletedRecordAndPersistsItsIdentityOrderAndCompletion() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let a = try #require(notebook.appendTaskBlock(body: "first"))
        let b = try #require(notebook.appendTaskBlock(body: "completed middle"))
        let c = try #require(notebook.appendTaskBlock(body: "last"))
        #expect(notebook.setCompleted(b, completed: true))
        let original = try #require(notebook.record(b))
        #expect(notebook.taskRecovery.delete(b))
        #expect(notebook.record(b) == nil)
        #expect(notebook.updateRecord(a, body: "edited after deletion"))
        let d = try #require(notebook.appendTaskBlock(body: "new after deletion"))
        notebook.taskRecovery.undo()
        #expect(notebook.record(b) == original)
        #expect(notebook.record(a)?.body == "edited after deletion")
        #expect(notebook.taskRecords.map(\.id) == [a, b, c, d])
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.taskRecords.map(\.id) == [a, b, c, d])
        #expect(reopened.record(b) == original)
        notebook.taskRecovery.redo()
        #expect(notebook.record(b) == nil)
        notebook.taskRecovery.undo()
        #expect(notebook.record(b) == original)
        #expect(await notebook.finishSaving())
    }

    @Test func consecutiveDeletesRestoreRelativeOrderEvenWhenBothNeighboursAreGone() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let ids = try (0..<4).map { try #require(notebook.appendTaskBlock(body: "task \($0)")) }
        for id in ids { #expect(notebook.taskRecovery.delete(id)) }
        #expect(notebook.taskRecords.isEmpty)
        for _ in ids { notebook.taskRecovery.undo() }
        #expect(notebook.taskRecords.map(\.id) == ids)
        #expect(!notebook.taskRecovery.canUndo)
        #expect(notebook.finishSavingSynchronously())
    }

    @Test(arguments: [false, true])
    func productionDeleteAndMouseUndoFocusTheirOwnPanel(fullscreen: Bool) async throws {
        let application = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let first = try #require(notebook.appendTaskBlock(body: "first recoverable task"))
        let second = try #require(notebook.appendTaskBlock(body: "second recoverable task"))
        try #require(notebook.updateContinuousText("other-window writing"))
        let firstRecord = try #require(notebook.record(first))
        let secondRecord = try #require(notebook.record(second))
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let bounds = CGRect(origin: origin, size: CGSize(width: 360, height: 420))
        let panel: NSPanel
        if fullscreen {
            let tools = ToolPanel(contentRect: bounds,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            tools.permitInteraction = { true }
            panel = tools
        } else {
            panel = EdgePanel(contentRect: bounds,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        }
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let tasks = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .environment(\.accessibilityEnabled, true))
        tasks.frame = CGRect(origin: .zero, size: bounds.size)
        panel.contentView = tasks
        panel.orderFront(nil)

        // A real different key window has undoable text. Using NSApp.keyWindow
        // or currentEvent instead of the clicked control's window is observable.
        let other = TaskRecoveryReferencePanel(contentRect: bounds.offsetBy(dx: 400, dy: 0),
            styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.hidesOnDeactivate = false
        defer { other.close() }
        let notes = NSHostingView(rootView: QuickNotesCard(notebook: notebook))
        notes.frame = CGRect(origin: .zero, size: bounds.size)
        other.contentView = notes
        other.makeKeyAndOrderFront(nil)
        try await settle([tasks, notes], "reference notebook editor is mounted") { self.editor(in: notes) != nil }
        let paper = try #require(editor(in: notes))
        try #require(other.makeFirstResponder(paper))
        paper.insertText(" kept", replacementRange: NSRange(location: (paper.string as NSString).length, length: 0))
        let noteText = notebook.continuousText
        try #require(paper.commandUndoManager?.canUndo == true && application.keyWindow === other)
        try await settle([tasks], "first task delete control is mounted") {
            self.button(in: tasks, id: "task-board-delete-" + first.uuidString) != nil
        }
        let firstDelete = try #require(button(in: tasks, id: "task-board-delete-" + first.uuidString))
        firstDelete.performClick(nil)
        try #require(notebook.record(first) == nil)
        try await settle([tasks], "deleted first task editor leaves the board") {
            self.editor(in: tasks, id: "task-board-editor-" + first.uuidString) == nil
        }
        let context = try #require(panel.firstResponder as? TaskUndoContext.View)
        #expect(context.window === panel && application.keyWindow === panel)
        #expect(notebook.continuousText == noteText)

        try await settle([tasks], "mouse undo identifies the first deletion") {
            self.button(in: tasks, id: "tasks-undo-delete")?.accessibilityLabel() ==
                "撤销删除待办「first recoverable task」"
        }
        let priorAction = try #require(button(in: tasks, id: "tasks-undo-delete")?.operation)
        let undo = NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        #expect(context.validateUserInterfaceItem(undo))
        #expect(application.sendAction(undo.action!, to: nil, from: undo))
        #expect(notebook.record(first) == firstRecord)
        #expect(context.validateUserInterfaceItem(redo))
        #expect(application.sendAction(redo.action!, to: nil, from: redo))
        #expect(notebook.record(first) == nil)

        // AXPress has no originating mouse event, but must target the same
        // actual panel. Delete a second row so mouse Undo leaves another undo.
        other.makeKey()
        if let tools = panel as? ToolPanel { tools.withdrawEditing() }
        try await settle([tasks], "second task delete control is mounted") {
            self.button(in: tasks, id: "task-board-delete-" + second.uuidString) != nil
        }
        let secondDelete = try #require(button(in: tasks, id: "task-board-delete-" + second.uuidString))
        #expect(secondDelete.accessibilityPerformPress())
        #expect(notebook.taskRecords.isEmpty && application.keyWindow === panel)
        #expect(!priorAction(panel))
        #expect(notebook.taskRecords.isEmpty && notebook.taskRecovery.undoTarget?.id == second)
        // SwiftUI can still present the first deletion under the same AX id.
        // An old action must never consume the next undo item.
        try await settle([tasks], "mouse undo identifies the second deletion") {
            self.button(in: tasks, id: "tasks-undo-delete")?.accessibilityLabel() ==
                "撤销删除待办「second recoverable task」"
        }
        let mouseUndo = try #require(button(in: tasks, id: "tasks-undo-delete"))
        other.makeKey()
        if let tools = panel as? ToolPanel { tools.withdrawEditing() }
        try #require(application.keyWindow === other)
        mouseUndo.performClick(nil)
        #expect(notebook.record(second) == secondRecord)
        #expect(application.keyWindow === panel && panel.firstResponder === context)
        #expect(context.validateUserInterfaceItem(undo))
        #expect(application.sendAction(undo.action!, to: nil, from: undo))
        #expect(notebook.taskRecords.map(\.id) == [first, second])
        #expect(notebook.record(first) == firstRecord && notebook.record(second) == secondRecord)
        #expect(notebook.continuousText == noteText)
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.taskRecords.map(\.id) == [first, second])
        #expect(reopened.continuousText == noteText)

        // Edit the restored row through its text view, then route Redo
        // through the board after leaving that editor.
        let editorID = "task-board-editor-" + first.uuidString
        try await settle([tasks], "restored editor is present") { self.editor(in: tasks, id: editorID) != nil }
        let restored = try #require(editor(in: tasks, id: editorID))
        try #require(panel.makeFirstResponder(restored))
        restored.insertText(" edited", replacementRange: NSRange(location: (restored.string as NSString).length, length: 0))
        notebook.taskRecovery.takeFocus(in: panel)
        try #require(panel.firstResponder === context)
        let edited = try #require(notebook.record(first))
        try #require(edited.body.hasSuffix(" edited"))
        #expect(application.sendAction(redo.action!, to: nil, from: redo))
        #expect(notebook.record(first) == edited)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).record(first) == edited)
    }

    private func button(in view: NSView, id: String) -> NativeActionButton.Button? {
        presentedViews(in: view).compactMap { $0 as? NativeActionButton.Button }
            .first { $0.accessibilityIdentifier() == id }
    }
    private func editor(in view: NSView, id: String? = nil) -> NotebookTextEditor.TextView? {
        presentedViews(in: view).compactMap { $0 as? NotebookTextEditor.TextView }
            .first { id == nil || $0.accessibilityIdentifier() == id }
    }
    private func nativeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nativeViews) }
    private func presentedViews(in host: NSView) -> [NSView] {
        guard let window = host.window else { return [] }
        // A deleted row may remain in SwiftUI's hidden native cache. Only its
        // presented editor/control participates in the user's current board.
        return nativeViews(host).filter { $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
    }
    private func settle(_ hosts: [NSView], _ stage: String, timeout: Duration = .seconds(3),
                        until condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(), ContinuousClock.now < deadline {
            hosts.forEach { $0.layoutSubtreeIfNeeded() }
            try await Task.sleep(for: .milliseconds(20))
        }
        if !condition() {
            print("TASK_RECOVERY_TIMEOUT \(stage)")
            for host in hosts {
                print("TASK_RECOVERY_HOST frame=\(host.frame) window=\(String(describing: host.window?.windowNumber)) " +
                      "responder=\(String(describing: host.window?.firstResponder))")
                for view in nativeViews(host) where view is NSTextView || view is NativeActionButton.Button {
                    print("TASK_RECOVERY_NATIVE type=\(type(of: view)) id=\(view.accessibilityIdentifier() ?? "nil") " +
                          "hidden=\(view.isHiddenOrHasHiddenAncestor) frame=\(view.frame) window=\(String(describing: view.window?.windowNumber))")
                    if let paper = view as? NSTextView { print("TASK_RECOVERY_DELEGATE \(String(describing: paper.delegate))") }
                }
            }
        }
        try #require(condition(), "Timed out: \(stage)")
    }
}

/// The CLI test runner need not activate the application just to establish the
/// other editor's keyboard ownership. This is a separate real key window, with
/// no changes to the tested EdgePanel/ToolPanel or their production focus path.
@MainActor private final class TaskRecoveryReferencePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
