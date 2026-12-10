import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized) struct TaskRecoveryTests {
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
        let notes = NSHostingView(rootView: QuickNotesCard(notebook: notebook, openLibrary: { _ in }))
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
        try await settle([tasks], "mouse undo is visible after deleting both tasks") {
            self.button(in: tasks, id: "tasks-undo-delete") != nil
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
    private func settle(_ hosts: [NSView], _ stage: String, until condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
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
