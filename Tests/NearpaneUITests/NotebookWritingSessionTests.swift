import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookWritingSessionTests {
    private func instant(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private var utc: TimeZone { TimeZone(secondsFromGMT: 0)! }
    private func directory() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    @Test func continuousWritingAcrossMidnightKeepsSessionDateThroughMorning() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let start = instant("2026-12-06T23:30:00Z")
        #expect(notebook.updateContinuousText("第一段", at: start, timeZone: utc))
        let firstID = try #require(notebook.notebookRecords.first?.id)
        for step in 1...17 {
            #expect(notebook.updateContinuousText(notebook.continuousText + "继续", at: start.addingTimeInterval(Double(step) * 1_200), timeZone: utc))
        }
        #expect(notebook.days.map(\.dateKey) == ["2026-12-06"])
        #expect(notebook.notebookRecords.map(\.id) == [firstID])
        #expect(notebook.contents.writingSession?.startedAt == start)
        #expect(notebook.contents.writingSession?.lastEditedAt == start.addingTimeInterval(20_400))
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.contents.writingSession == notebook.contents.writingSession)
        #expect(reopened.continuousText == notebook.continuousText)
    }

    @Test func inactivitySurvivesRelaunchAndOnlyActualTextStartsTheNextSession() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let start = instant("2026-12-06T23:40:00Z")
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("昨日", at: start, timeZone: utc))
        #expect(notebook.updateContinuousText("昨日续写", at: start.addingTimeInterval(600), timeZone: utc))
        let reopened = SidebarNotebook(directory: root)
        let previousSession = reopened.contents.writingSession
        #expect(reopened.activate())
        #expect(reopened.updateContinuousText(reopened.continuousText, at: start.addingTimeInterval(10_000), timeZone: utc))
        #expect(reopened.contents.writingSession == previousSession)
        #expect(reopened.updateContinuousText("昨日续写新会话", at: start.addingTimeInterval(2_400), timeZone: utc))
        #expect(reopened.days.map(\.dateKey) == ["2026-12-06", "2026-12-07"])
        #expect(reopened.days[0].blocks[0].body == "昨日续写")
        #expect(reopened.days[1].blocks[0].body == "新会话")
        #expect(reopened.continuousText == "昨日续写新会话")
        #expect(reopened.contents.writingSession?.startedAt == start.addingTimeInterval(2_400))
    }

    @Test func sameDaySessionDoesNotDuplicateDateAndHistoryKeepsItsDate() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let start = instant("2026-12-06T10:00:00Z")
        #expect(notebook.updateContinuousText("旧段落", at: start, timeZone: utc))
        #expect(notebook.updateContinuousText("旧段落继续", at: start.addingTimeInterval(3_600), timeZone: utc))
        #expect(notebook.days.count == 1 && notebook.notebookRecords.count == 1)
        #expect(notebook.contents.writingSession?.startedAt == start.addingTimeInterval(3_600))
        let nextDay = start.addingTimeInterval(86_400)
        #expect(notebook.updateContinuousText("旧段落继续新段落", at: nextDay, timeZone: utc))
        let first = try #require(notebook.notebookRecords.first)
        #expect(notebook.updateContinuousText("改段落继续新段落", at: nextDay.addingTimeInterval(3_600), timeZone: utc))
        #expect(notebook.record(first.id)?.localDayKey == "2026-12-06")
        #expect(notebook.record(first.id)?.createdAt == first.createdAt)
        #expect(notebook.days.map(\.dateKey) == ["2026-12-06", "2026-12-07"])
    }

    @Test func deltaReplayCarriesSessionAndTaskEditsCannotKeepWritingSessionAlive() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let start = instant("2026-12-06T23:30:00Z")
        #expect(notebook.updateContinuousText("原文", at: start, timeZone: utc))
        let snapshot = try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.json"))
        #expect(notebook.updateContinuousText("原文续写", at: start.addingTimeInterval(1_200), timeZone: utc))
        #expect(try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.json")) == snapshot)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.contents.writingSession?.lastEditedAt == start.addingTimeInterval(1_200))
        let session = reopened.contents.writingSession
        let task = try #require(reopened.appendTaskBlock(body: "任务"))
        #expect(reopened.updateRecord(task, body: "任务变化"))
        #expect(reopened.contents.writingSession == session)
        #expect(reopened.updateContinuousText("原文续写清晨", at: start.addingTimeInterval(3_000), timeZone: utc))
        #expect(reopened.days.map(\.dateKey) == ["2026-12-06", "2026-12-07"])
    }
    @Test func sessionKeepsItsCapturedZoneAndTravelNeverInsertsNewTextIntoEarlierDays() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let east = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let start = instant("2026-12-06T10:30:00Z")
        #expect(notebook.updateContinuousText("甲", at: start, timeZone: east))
        #expect(notebook.days.map(\.dateKey) == ["2026-12-07"])
        #expect(notebook.days[0].timeZoneIdentifier == east.identifier)
        #expect(notebook.updateContinuousText("甲续", at: start.addingTimeInterval(1_200), timeZone: west))
        #expect(notebook.days.count == 1 && notebook.days[0].dateKey == "2026-12-07")
        #expect(notebook.contents.writingSession?.timeZoneIdentifier == east.identifier)
        #expect(notebook.updateContinuousText("甲续乙", at: start.addingTimeInterval(3_900), timeZone: west))
        #expect(notebook.updateContinuousText("甲续乙丙", at: start.addingTimeInterval(6_600), timeZone: east))
        #expect(notebook.continuousText == "甲续乙丙")
        #expect(notebook.days.map(\.dateKey) == ["2026-12-07", "2026-12-06", "2026-12-07"])
        #expect(notebook.notebookRecords.map(\.body) == ["甲续", "乙", "丙"])
        #expect(Set(notebook.days.map(\.id)).count == 3)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.readable && reopened.continuousText == "甲续乙丙")
        #expect(reopened.days.map(\.dateKey) == notebook.days.map(\.dateKey))
    }

}
