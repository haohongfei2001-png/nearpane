import Foundation
import Testing
@testable import NearpaneUI

@MainActor @Suite struct TaskCompletionDraftRegressionTests {
    @Test func completionUndoAndRedoKeepAnInProgressBlankEdit() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: "原待办"))
        let history = notebook.taskRecovery
        try #require(history.toggleCompletion(id))
        let completion = try #require(notebook.record(id)?.completedAt)
        try #require(notebook.updateRecord(id, body: "  ", asynchronously: true))
        try #require(notebook.record(id)?.isEmpty == true)

        history.undo()
        #expect(notebook.taskRecords.first?.isCompleted == false)
        #expect(notebook.currentTasks.first?.id == id)
        #expect(notebook.record(id)?.body == "  ")
        #expect(history.canRedo)

        history.redo()
        #expect(notebook.record(id)?.completedAt == completion)
        #expect(notebook.taskRecords.first?.completedAt == completion)
        #expect(notebook.record(id)?.body == "  ")
        #expect(history.canUndo)

        try #require(notebook.updateRecord(id, body: "改写后的待办", asynchronously: true))
        try #require(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.record(id)?.body == "改写后的待办")
        #expect(reopened.record(id)?.completedAt == completion)
    }
}
