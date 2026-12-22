import Foundation
import Testing
@testable import NearpaneUI

@MainActor
struct NotebookRecoveryTextTests {
    @Test func readsCommittedEditsAndTasksWithoutRewritingTheJournal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        try #require(notebook.updateContinuousText("原文"))
        _ = try #require(notebook.appendTaskBlock(body: "核对资料"))
        try #require(notebook.retrySave())
        let edit = NotebookTextChange(range: NSRange(location: 2, length: 0), replacement: "后续")
        try #require(notebook.acceptContinuousEdit(edit, text: "原文后续") != nil)
        try #require(await notebook.finishSaving())
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let original = try Data(contentsOf: journal)
        let text = try NotebookRecoveryText.read(in: root)
        #expect(text.contains("原文后续"))
        #expect(text.contains("[ ] 核对资料"))
        #expect(try Data(contentsOf: journal) == original)
        try Data("broken\n".utf8).write(to: journal)
        #expect(throws: (any Error).self) { try NotebookRecoveryText.read(in: root) }
    }
}
