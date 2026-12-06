import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct ContinuousNotebookEditingTests {
    @Test func crossDateSelectionKeepsSurvivingTextIdentityAndIndependentTasks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let first = SidebarNotebook.Record(body: "甲🧪", createdAt: now.addingTimeInterval(-172_800))
        let middle = SidebarNotebook.Record(body: "丙丁", createdAt: now.addingTimeInterval(-86_400))
        let last = SidebarNotebook.Record(body: "戊己", createdAt: now)
        let task = SidebarNotebook.Record(body: "待办保持独立", kind: .task, createdAt: now)
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.edit { $0.records = [first, middle, last, task] })
        #expect(notebook.continuousText == "甲🧪\n丙丁\n戊己")

        // A real selection can replace a surrogate pair and two date boundaries.
        #expect(notebook.updateContinuousText("甲🧬戊己"))
        #expect(notebook.continuousText == "甲🧬戊己")
        #expect(notebook.notebookRecords.map(\.id) == [first.id, last.id])
        #expect(notebook.record(first.id)?.body == "甲🧬")
        #expect(notebook.record(last.id)?.body == "戊己")
        #expect(notebook.record(first.id)?.createdAt == first.createdAt)
        #expect(notebook.record(last.id)?.createdAt == last.createdAt)
        #expect(notebook.record(first.id)?.localDayKey == SidebarNotebook.localDayKey(for: first.createdAt))
        #expect(notebook.record(last.id)?.localDayKey == SidebarNotebook.localDayKey(for: last.createdAt))
        #expect(notebook.taskRecords.map(\.id) == [task.id])
        #expect(notebook.record(task.id)?.body == task.body)
        #expect(Set(notebook.search("🧬戊").map { $0.block.id }) == Set([first.id, last.id]))

        // Ordinary typing through the unified editor still leaves the snapshot
        // alone and writes the existing durable journal.
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let before = try Data(contentsOf: primary)
        #expect(notebook.updateContinuousText("甲🧬戊己\n继续写"))
        #expect(try Data(contentsOf: primary) == before)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == "甲🧬戊己\n继续写")
        #expect(reopened.notebookRecords.map(\.id) == [first.id, last.id])
        #expect(reopened.taskRecords.map(\.id) == [task.id])
    }

    @Test func openingAnEmptyNotebookDoesNotCreateADatedWritingSession() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("empty-notebook-open-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.activate())
        #expect(notebook.continuousText.isEmpty)
        #expect(notebook.days.isEmpty)
        #expect(notebook.notebookRecords.isEmpty)
    }

    @Test func midnightAddsMetadataWithoutChangingVisibleTextOrPreviousDate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let previous = SidebarNotebook.Record(body: "昨天写下🧪", createdAt: yesterday)
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.edit { $0.records = [previous] })
        #expect(notebook.updateContinuousText("昨天写下🧪今天接着写"))
        #expect(notebook.continuousText == "昨天写下🧪今天接着写")
        #expect(notebook.record(previous.id)?.body == previous.body)
        #expect(notebook.record(previous.id)?.createdAt == yesterday)
        let today = try #require(notebook.notebookRecords.last)
        #expect(today.id != previous.id && today.body == "今天接着写")
        #expect(today.localDayKey == SidebarNotebook.localDayKey(for: Date()))
        #expect(today.joinsPrevious)
        #expect(SidebarNotebook(directory: root).continuousText == notebook.continuousText)
    }
}
