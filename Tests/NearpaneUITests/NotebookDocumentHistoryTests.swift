import AppKit
import Testing
@testable import NearpaneUI

@MainActor struct NotebookDocumentHistoryTests {
    @Test(arguments: [0, 1])
    func deletingAWholeDayOrItsLastCharacterRestoresTheOriginalDate(start: Int) async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let first = SidebarNotebook.Record(body: "甲乙", localDayKey: "2026-12-07", joinsPrevious: true)
        let second = SidebarNotebook.Record(body: "丙丁", localDayKey: "2026-12-08", joinsPrevious: true)
        let notebook = fixture.notebook
        try #require(notebook.edit { $0.records = [first, second] })
        let original = NotebookExport.Snapshot(notebook: notebook).plainText
        let remaining = start == 0 ? "丙丁" : "甲丙丁"
        try fixture.replace(with: remaining, source: UUID())
        fixture.history.undo()
        #expect(notebook.notebookRecords.map(\.body) == ["甲乙", "丙丁"])
        #expect(NotebookExport.Snapshot(notebook: notebook).plainText == original)
        fixture.history.redo()
        #expect(notebook.continuousText == remaining)
        fixture.history.undo()
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: fixture.directory)
        #expect(reopened.notebookRecords.map(\.id) == [first.id, second.id])
        #expect(reopened.notebookRecords.map(\.localDayKey) == ["2026-12-07", "2026-12-08"])
        #expect(NotebookExport.Snapshot(notebook: reopened).plainText == original)
    }

    @Test func identicalNativeReplacementKeepsDatesSessionAndUndoUntouched() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let notebook = fixture.notebook
        let first = SidebarNotebook.Record(body: "第🧪一", localDayKey: "2026-12-07", joinsPrevious: true)
        let second = SidebarNotebook.Record(body: "二天", localDayKey: "2026-12-08", joinsPrevious: true)
        try #require(notebook.edit { $0.records = [first, second] })
        let original = notebook.contents
        let revision = notebook.textRevision
        let change = NotebookTextChange(range: NSRange(location: 1, length: 4),
                                        replacement: "🧪一二", undoSource: UUID())
        let result = try #require(notebook.acceptContinuousEdit(change, text: "第🧪一二天"))
        #expect(result.revision == revision)
        #expect(notebook.contents == original)
        #expect(!fixture.history.canUndo)
        #expect(!notebook.hasUnsavedChanges)
        try #require(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).contents == original)
    }

    @Test func crossDateUndoRestoresStructureWithoutRevertingIndependentTasks() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let now = Date()
        let first = SidebarNotebook.Record(body: "甲🧪", createdAt: now.addingTimeInterval(-172_800))
        let middle = SidebarNotebook.Record(body: "丙丁", createdAt: now.addingTimeInterval(-86_400))
        let last = SidebarNotebook.Record(body: "戊己", createdAt: now)
        let task = SidebarNotebook.Record(body: "独立待办", kind: .task, createdAt: now)
        try #require(fixture.notebook.edit { $0.records = [first, middle, last, task] })
        let original = fixture.notebook.continuousText
        try fixture.replace(with: "甲🧬戊己", source: UUID())
        try fixture.replace(with: "甲🧬戊己继续", source: UUID())
        try #require(fixture.notebook.updateRecord(task.id, body: "独立待办已修改"))

        fixture.history.undo()
        #expect(fixture.notebook.continuousText == "甲🧬戊己")
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == original)
        #expect(fixture.notebook.notebookRecords.map(\.id) == [first.id, middle.id, last.id])
        #expect(fixture.notebook.notebookRecords.map(\.createdAt) == [first.createdAt, middle.createdAt, last.createdAt])
        #expect(fixture.notebook.record(task.id)?.body == "独立待办已修改")
        fixture.history.redo()
        fixture.history.redo()
        #expect(fixture.notebook.continuousText == "甲🧬戊己继续")
        #expect(fixture.notebook.notebookRecords.map(\.id) == [first.id, last.id])
        #expect(fixture.notebook.record(task.id)?.body == "独立待办已修改")
        #expect(await fixture.notebook.finishSaving())
        let reopened = SidebarNotebook(directory: fixture.directory)
        #expect(reopened.continuousText == "甲🧬戊己继续")
        #expect(reopened.notebookRecords.map(\.id) == [first.id, last.id])
        #expect(reopened.record(task.id)?.body == "独立待办已修改")
    }

    @Test func rebasedCompositionUndoesOnlyItsAcceptedDeltaAndNewInputReplacesRedo() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try #require(fixture.notebook.updateContinuousText("AB"))
        try fixture.replace(with: "乙AB", source: UUID())
        let composition = NotebookTextChange(range: NSRange(location: 2, length: 0), replacement: "甲🧪",
                                             baseText: "AB", undoSource: UUID())
        try #require(fixture.notebook.acceptContinuousEdit(composition, text: "AB甲🧪") != nil)
        #expect(fixture.notebook.continuousText == "乙AB甲🧪")
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == "乙AB")
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == "AB")
        fixture.history.redo()
        #expect(fixture.notebook.continuousText == "乙AB")
        try fixture.replace(with: "乙AB新输入", source: UUID())
        #expect(!fixture.history.canRedo)
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == "乙AB")
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == "AB")
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "AB")
    }

    @Test func unrelatedReplacementCannotReplayStaleRanges() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try #require(fixture.notebook.updateContinuousText("AB"))
        try fixture.replace(with: "AB旧输入", source: UUID())
        try #require(fixture.notebook.updateContinuousText("另一份恢复正文"))
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == "另一份恢复正文")
        #expect(!fixture.history.canRedo)
        try fixture.replace(with: "另一份恢复正文继续", source: UUID())
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == "另一份恢复正文")
        #expect(await fixture.notebook.finishSaving())
    }

    @Test(arguments: [false, true], ["ABX", ""])
    func staleGroupedUndoAndRedoPreserveReplacementOrClearedText(redo: Bool, restored: String) async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try #require(fixture.notebook.updateContinuousText("A"))
        fixture.history.beginUndoGrouping()
        try fixture.replace(with: "AB", source: UUID())
        try fixture.replace(with: "ABC", source: UUID())
        fixture.history.endUndoGrouping()
        if redo {
            fixture.history.undo()
            try #require(fixture.notebook.continuousText == "A" && fixture.history.canRedo)
        }
        try #require(fixture.notebook.updateContinuousText(restored))
        let before = fixture.notebook.contents
        // In ABX the older B range still matches. Once the newest action detects
        // a replacement, no other handler from its group may edit that new body.
        if redo { fixture.history.redo() } else { fixture.history.undo() }
        #expect(fixture.notebook.contents == before)
        #expect(!fixture.history.canUndo && !fixture.history.canRedo)
        #expect(fixture.history.groupingLevel == 0 && !fixture.history.isUndoing && !fixture.history.isRedoing)
        try fixture.replace(with: restored + "新输入", source: UUID())
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == restored)
        fixture.history.redo()
        #expect(fixture.notebook.continuousText == restored + "新输入")
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == restored + "新输入")
    }

    @Test func newInputAfterExternalReplacementPreservesTheCallersOpenGroups() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try #require(fixture.notebook.updateContinuousText("A"))
        try fixture.replace(with: "AB", source: UUID())
        try #require(fixture.notebook.updateContinuousText("恢复正文"))
        fixture.history.beginUndoGrouping()
        fixture.history.beginUndoGrouping()
        try fixture.replace(with: "恢复正文甲", source: UUID())
        #expect(fixture.history.groupingLevel == 2)
        try fixture.replace(with: "恢复正文甲乙", source: UUID())
        fixture.history.endUndoGrouping()
        fixture.history.endUndoGrouping()
        #expect(fixture.history.groupingLevel == 0)
        fixture.history.undo()
        #expect(fixture.notebook.continuousText == "恢复正文")
        #expect(!fixture.history.canUndo && fixture.history.canRedo)
        fixture.history.redo()
        #expect(fixture.notebook.continuousText == "恢复正文甲乙")
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "恢复正文甲乙")
    }

    @MainActor private final class Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-document-history-" + UUID().uuidString)
        let notebook: SidebarNotebook
        var history: UndoManager { notebook.documentHistory.manager }

        init() { notebook = SidebarNotebook(directory: directory) }

        func replace(with text: String, source: UUID) throws {
            var change = NotebookTextProjection.difference(from: notebook.continuousText, to: text)
            change.undoSource = source
            try #require(notebook.acceptContinuousEdit(change, text: text) != nil)
        }

        func close() { try? FileManager.default.removeItem(at: directory) }
    }
}
