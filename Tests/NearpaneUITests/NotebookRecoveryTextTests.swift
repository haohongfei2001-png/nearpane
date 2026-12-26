import Foundation
import Testing
@testable import NearpaneUI

@MainActor
struct NotebookRecoveryTextTests {
    @Test func continuationLinesCannotImpersonateAnotherTaskInEitherExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        let single = SidebarNotebook.Record(body: "买米\n[x] 交费", kind: .task)
        let first = SidebarNotebook.Record(body: "买米", kind: .task)
        let next = SidebarNotebook.Record(body: "交费", kind: .task, isCompleted: true, completedAt: Date())
        let last = SidebarNotebook.Record(body: "多行\r\n\n  [ ] 缩进\u{2028}☑ 完成\n", kind: .task)
        try #require(book.edit { $0.taskRecords = [single, first, next, last] })
        let expected = "[ ] 买米\n    [x] 交费\n[ ] 买米\n[x] 交费\n[ ] 多行\r\n    \n      [ ] 缩进\u{2028}    ☑ 完成\n    "
        #expect(try NotebookRecoveryText.read(in: root) == "\n待办\n" + expected + "\n")
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let copy = try #require(try NotebookExport.isolated(from: primary, journals: []))
        #expect(copy.tasks?.plainText == expected)
        #expect(copy.taskRecords == [single, first, next, last])
    }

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

    @Test(arguments: [false, true])
    func liveWritingCopyIncludesPendingTasksWithoutClearingPartialRecovery(_ damaged: Bool) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let seed = SidebarNotebook(directory: root)
        try #require(seed.updateContinuousText("可见笔记"))
        _ = try #require(seed.appendTaskBlock(body: "已保存待办"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let tail = Data("{\"blockID\":\"".utf8)
        if damaged { try tail.write(to: journal) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let book = modules.notebook
        try #require(book.readable && book.hasPartialJournalRecovery == damaged)
        if damaged {
            #expect(throws: (any Error).self) { try NotebookRecoveryText.read(in: root) }
            #expect(throws: (any Error).self) { try NotebookRecoveryText.readForExplicitRescue(in: root) }
        }
        let saved = root.appendingPathComponent("saved.json")
        try fm.moveItem(at: primary, to: saved)
        try fm.createDirectory(at: primary, withIntermediateDirectories: false)
        let previous = try Data(contentsOf: saved)
        _ = book.appendTaskBlock(body: "尚未写入的新稿")
        try #require(modules.hasPendingWriting && !modules.prepareNotebookShutdown())
        #expect(!book.acknowledgePartialJournalRecovery())
        let destination = root.appendingPathComponent("rescue.txt")
        try modules.exportPendingWriting(to: destination) { _ in Issue.record("Cannot export visible writing") }
        await book.exportWriter.finish()
        let text = try String(contentsOf: destination, encoding: .utf8)
        #expect(text.hasPrefix("Nearpane 当前文字副本（不完整）") == damaged)
        #expect(text.contains("可见笔记") && text.contains("已保存待办") && text.contains("尚未写入的新稿"))
        #expect(book.hasPartialJournalRecovery == damaged && modules.hasPendingWriting)
        #expect(!modules.prepareNotebookShutdown())
        #expect(await modules.updateRelaunchBlock()?.contains("待办") == true)
        #expect(try Data(contentsOf: saved) == previous)
        if damaged {
            let originals = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
            #expect(try originals.contains { try Data(contentsOf: $0) == tail })
        }
        try fm.removeItem(at: primary)
        try fm.moveItem(at: saved, to: primary)
        #expect(await modules.finishNotebookSaving())
        #expect(SidebarNotebook(directory: root).taskRecords.count == 2)
        await modules.finishStopping()
    }
}
