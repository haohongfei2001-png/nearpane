import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct ContinuousNotebookEditingTests {
    private final class Clock {
        var instant: Date
        var zone = TimeZone(identifier: "Asia/Shanghai")!
        init(_ value: String) { instant = ISO8601DateFormatter().date(from: value)! }
        @MainActor func notebook(at root: URL) -> SidebarNotebook {
            SidebarNotebook(directory: root)
        }
        @MainActor func write(_ text: String, to notebook: SidebarNotebook) -> Bool {
            notebook.updateContinuousText(text, at: instant, timeZone: zone)
        }
    }

    @Test func openingSelectionAndBoardActivityDoNotCreateADateOrStartWriting() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = Clock("2026-12-06T15:30:00Z")
        let notebook = clock.notebook(at: root)
        #expect(notebook.activate())
        notebook.markBoardInUse()
        notebook.finishBoardUse()
        #expect(clock.write("", to: notebook))
        #expect(notebook.contents.writingSession == nil && notebook.days.isEmpty)
        #expect(notebook.documentDateMarkers.isEmpty && notebook.continuousText.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("sidebar-notebook.json").path))
    }

    @Test func continuousWritingAcrossMidnightKeepsItsStartDateUntilActualEditingIsIdle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = Clock("2026-12-06T15:30:00Z") // 23:30 locally.
        let notebook = clock.notebook(at: root)
        #expect(clock.write("开始🧪", to: notebook))
        let original = try #require(notebook.notebookRecords.first)
        #expect(original.timeZoneIdentifier == clock.zone.identifier)
        let started = try #require(notebook.contents.writingSession?.startedAt)
        var body = notebook.continuousText
        for _ in 0..<17 {
            clock.instant.addTimeInterval(20 * 60)
            body += "继续"
            #expect(clock.write(body, to: notebook))
        }
        #expect(notebook.notebookRecords.map(\.id) == [original.id])
        #expect(notebook.documentDateMarkers.map(\.title) == ["2026-12-06"])
        #expect(notebook.contents.writingSession?.startedAt == started)
        #expect(notebook.contents.writingSession?.timeZoneIdentifier == "Asia/Shanghai")
        let beforeIdle = notebook.contents.writingSession
        clock.instant.addTimeInterval(30 * 60)
        notebook.markBoardInUse() // Focus/scrolling cannot extend a text session.
        #expect(clock.write(body, to: notebook))
        #expect(notebook.contents.writingSession == beforeIdle)
        body += "隔天恢复"
        #expect(clock.write(body, to: notebook))
        #expect(notebook.notebookRecords.count == 2)
        #expect(notebook.documentDateMarkers.map(\.title) == ["2026-12-06", "2026-12-07"])
        #expect(notebook.record(original.id)?.createdAt == original.createdAt)
        #expect(notebook.continuousText == body) // No inserted date or separator characters.
        #expect(clock.notebook(at: root).contents.writingSession == notebook.contents.writingSession)
    }

    @Test func journaledEditingTimeSurvivesRelaunchAndSameDaySessionsDoNotDuplicateDividers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = Clock("2026-12-06T15:50:00Z")
        let first = clock.notebook(at: root)
        #expect(clock.write("午夜前", to: first))
        clock.instant.addTimeInterval(5 * 60)
        #expect(clock.write("午夜前还在写", to: first))
        let durable = try #require(first.contents.writingSession)
        clock.instant.addTimeInterval(29 * 60)
        let reopened = clock.notebook(at: root)
        #expect(reopened.contents.writingSession == durable)
        #expect(clock.write("午夜前还在写重启继续", to: reopened))
        #expect(reopened.documentDateMarkers.map(\.title) == ["2026-12-06"])
        clock.instant.addTimeInterval(30 * 60)
        #expect(clock.write(reopened.continuousText + "次日会话", to: reopened))
        let secondID = try #require(reopened.notebookRecords.last?.id)
        clock.instant.addTimeInterval(60 * 60)
        #expect(clock.write(reopened.continuousText + "同日新会话", to: reopened))
        #expect(reopened.notebookRecords.last?.id == secondID)
        #expect(reopened.documentDateMarkers.map(\.title) == ["2026-12-06", "2026-12-07"])
        #expect(reopened.contents.writingSession?.startedAt == clock.instant)
    }

    @Test func historicalEditsKeepTheirDatesAndTaskEditsDoNotAdvanceTheNotebookClock() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = Clock("2026-12-06T15:30:00Z")
        let notebook = clock.notebook(at: root)
        #expect(clock.write("历史段落", to: notebook))
        let old = try #require(notebook.notebookRecords.first)
        let task = try #require(notebook.appendTaskBlock(body: "独立待办"))
        let beforeTask = notebook.contents.writingSession
        clock.instant.addTimeInterval(48 * 60 * 60)
        #expect(notebook.updateRecord(task, body: "待办变更"))
        #expect(notebook.contents.writingSession == beforeTask)
        #expect(notebook.journalUpdateRecord(old.id, body: "改过的历史段落", at: clock.instant, timeZone: clock.zone))
        #expect(notebook.record(old.id)?.createdAt == old.createdAt)
        #expect(notebook.record(old.id)?.localDayKey == "2026-12-06")
        #expect(notebook.contents.writingSession?.localDayKey == "2026-12-08")
        #expect(clock.write(notebook.continuousText + "现在追加", to: notebook))
        #expect(notebook.documentDateMarkers.map(\.title) == ["2026-12-06", "2026-12-08"])
        #expect(notebook.taskRecords.map(\.id) == [task])
    }

    @Test func returningToAnEarlierLocalDateAppendsWithoutMovingTextIntoHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = Clock("2026-12-06T15:30:00Z")
        let notebook = clock.notebook(at: root)
        #expect(clock.write("甲", to: notebook))
        clock.instant.addTimeInterval(24 * 60 * 60)
        #expect(clock.write("甲乙", to: notebook))
        clock.instant.addTimeInterval(-24 * 60 * 60)
        #expect(clock.write("甲乙丙", to: notebook))
        #expect(notebook.notebookRecords.map(\.body) == ["甲", "乙", "丙"])
        #expect(notebook.documentDateMarkers.map(\.title) == ["2026-12-06", "2026-12-07", "2026-12-06"])
        #expect(clock.notebook(at: root).continuousText == "甲乙丙")
    }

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
