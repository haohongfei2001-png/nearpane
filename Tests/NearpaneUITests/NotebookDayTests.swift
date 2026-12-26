import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookDayTests {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private func instant(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    @Test func blankIsReadyAtTheLaterOfMidnightAndIdleWithoutStartingASession() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let start = instant("2026-12-06T23:50:00Z")
        let due = instant("2026-12-07T00:20:00Z")
        let body = "昨天🧪"
        #expect(notebook.updateContinuousText(body, at: start, timeZone: utc))
        let snapshot = directory.appendingPathComponent("sidebar-notebook.json")
        let bytes = try Data(contentsOf: snapshot)
        let old = notebook.contents
        let revision = notebook.textRevision
        #expect(notebook.writingPage(at: start, timeZone: utc).refreshAt == due)
        let before = notebook.writingPage(at: due.addingTimeInterval(-1), timeZone: utc)
        #expect(!before.isBlank && before.refreshAt == due)
        let ready = notebook.writingPage(at: due, timeZone: utc)
        #expect(ready.isBlank && ready.start == body.utf16.count && ready.refreshAt == nil)
        #expect(ready.lineBreaks == [body.utf16.count])
        #expect(notebook.contents == old && notebook.textRevision == revision)
        #expect(notebook.continuousText == body && !notebook.hasUnsavedChanges)
        #expect(try Data(contentsOf: snapshot) == bytes)

        let restored = SidebarNotebook(directory: directory)
        let later = due.addingTimeInterval(2 * 86_400)
        #expect(restored.writingPage(at: later, timeZone: utc) == ready)
        #expect(restored.updateContinuousText(body + "今天", at: later, timeZone: utc))
        let written = restored.writingPage(at: later, timeZone: utc)
        #expect(!written.isBlank && written.start == ready.start && written.lineBreaks == ready.lineBreaks)
        #expect(restored.days.map(\.dateKey) == ["2026-12-06", "2026-12-09"])
        #expect(restored.documentDateMarkers.map(\.offset) == [0, body.utf16.count])
        #expect(restored.continuousText == body + "今天")
    }

    @Test func continuousWritingDefersTheBlankAndSameDayIdlenessDoesNotBlank() {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let start = instant("2026-12-06T23:50:00Z")
        let next = start.addingTimeInterval(1_200)
        #expect(notebook.updateContinuousText("昨天", at: start, timeZone: utc))
        #expect(notebook.updateContinuousText("昨天续", at: next, timeZone: utc))
        let page = notebook.writingPage(at: next.addingTimeInterval(600), timeZone: utc)
        #expect(!page.isBlank && page.start == 0 && page.refreshAt == next.addingTimeInterval(1_800))
        #expect(notebook.writingPage(at: next.addingTimeInterval(1_800), timeZone: utc).isBlank)
        let morning = instant("2026-12-07T09:30:00Z")
        #expect(notebook.updateContinuousText("昨天续今天", at: morning, timeZone: utc))
        let evening = notebook.writingPage(at: morning.addingTimeInterval(32_400), timeZone: utc)
        #expect(!evening.isBlank && evening.refreshAt == instant("2026-12-08T00:00:00Z"))
    }

    @Test func historicalEditsMoveTheViewportByUTF16UnitsAndKeepDates() {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let start = instant("2026-12-06T06:00:00Z")
        let today = start.addingTimeInterval(2 * 86_400)
        #expect(notebook.updateContinuousText("甲乙", at: start, timeZone: utc))
        #expect(notebook.updateContinuousText("甲乙丙", at: start.addingTimeInterval(86_400), timeZone: utc))
        #expect(notebook.updateContinuousText("甲乙丙丁", at: today, timeZone: utc))
        let original = notebook.days.map(\.dateKey)
        #expect(notebook.updateContinuousText("甲🧪乙丙丁", at: today, timeZone: utc))
        #expect(notebook.writingPage(at: today, timeZone: utc).lineBreaks == [4, 5])
        #expect(notebook.days.map(\.dateKey) == original)
        #expect(notebook.notebookRecords.map(\.body) == ["甲🧪乙", "丙", "丁"])
    }

    @Test func calendarIgnoresErasedDaysAndTargetsTheVisibleLineAfterReturn() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let start = instant("2026-12-06T06:00:00Z")
        let today = start.addingTimeInterval(2 * 86_400)
        try #require(notebook.updateContinuousText("甲🧪", at: start, timeZone: utc))
        try #require(notebook.updateContinuousText("甲🧪乙", at: start.addingTimeInterval(86_400), timeZone: utc))
        try #require(notebook.updateContinuousText("甲🧪乙\r\n丙", at: today, timeZone: utc))
        try #require(notebook.updateContinuousText("甲🧪\r\n丙", at: today, timeZone: utc))
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.documentDateMarkers.map(\.title) == ["2026-12-06", "2026-12-08"])
        #expect(reopened.documentDateRange(for: "2026-12-07") == nil)
        #expect(reopened.documentDateRange(for: "2026-12-06") == NSRange(location: 0, length: 0))
        #expect(reopened.documentDateRange(for: "2026-12-08") == NSRange(location: 5, length: 0))
        #expect(reopened.continuousText == "甲🧪\r\n丙")
    }

    @Test func notebookRolloverAndRestartDoNotPartitionReorderOrCompleteTasks() throws {
        let directory = directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let now = Date()
        #expect(notebook.updateContinuousText("此前", at: now))
        let first = try #require(notebook.appendTaskBlock(body: "留到明天"))
        let done = try #require(notebook.appendTaskBlock(body: "已完成"))
        #expect(notebook.setCompleted(done, completed: true))
        let last = try #require(notebook.appendTaskBlock(body: "继续处理"))
        let original = notebook.taskRecords
        let tomorrow = now.addingTimeInterval(36 * 3_600)
        #expect(notebook.writingPage(at: tomorrow).isBlank)
        #expect(notebook.updateContinuousText("此前今天", at: tomorrow))
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.taskRecords == original && reopened.visibleTaskRecords == original)
        #expect(reopened.currentTasks.map(\.id) == [last, first])
        #expect(reopened.completedTasks.map(\.id) == [done])
    }
}
