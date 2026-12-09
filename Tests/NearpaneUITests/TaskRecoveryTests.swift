import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor struct TaskRecoveryTests {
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

    @Test func standardEditingMenuTargetsTheSurvivingCollectionAfterDeletingItsEditor() throws {
        let application = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: "recover with native Undo"))
        let panel = NSPanel(contentRect: CGRect(x: -1200, y: -1200, width: 400, height: 240),
            styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let context = TaskUndoContext.View()
        context.history = notebook.taskRecovery
        panel.contentView = context
        panel.makeKeyAndOrderFront(nil)
        #expect(panel.makeFirstResponder(context))
        #expect(notebook.taskRecovery.delete(id))
        let menu = NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        #expect(context.validateUserInterfaceItem(menu))
        #expect(application.sendAction(menu.action!, to: nil, from: menu))
        #expect(notebook.record(id)?.body == "recover with native Undo")
        #expect(!context.validateUserInterfaceItem(menu))
        #expect(notebook.finishSavingSynchronously())
    }
}
