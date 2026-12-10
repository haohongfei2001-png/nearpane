import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookExportTests {
    @Test func plainTextPreservesUnicodeWhitespaceAndUndatedContent() {
        let body = "  旧正文🧑🏽‍🔬\t\ne\u{301}，第二行\n\n"
        let withoutDates = NotebookExport.Snapshot(body: body, dateMarkers: [])
        #expect(withoutDates.plainText == body)
        let undated = NotebookExport.Snapshot(body: body, dateMarkers: [.init(offset: 0, title: "日期不详")])
        #expect(undated.plainText == "[日期不详]\n" + body)
        #expect(String(data: Data(undated.plainText.utf8), encoding: .utf8) == undated.plainText)
        #expect(NotebookExport.Snapshot(body: "", dateMarkers: []).plainText.isEmpty)
    }

    @Test func datesStayInDocumentOrderEvenWhenTravelMovesCalendarDaysBackward() {
        let first = "甲🧑🏽‍🔬\n", second = "乙", third = "丙\n"
        let snapshot = NotebookExport.Snapshot(body: first + second + third, dateMarkers: [
            .init(offset: 0, title: "2026-12-09"),
            .init(offset: (first as NSString).length, title: "2026-12-08"),
            .init(offset: ((first + second) as NSString).length, title: "2026-12-09")
        ])
        #expect(snapshot.plainText == "[2026-12-09]\n甲🧑🏽‍🔬\n\n[2026-12-08]\n乙\n\n[2026-12-09]\n丙\n")
    }

    @Test func legacyUndatedTextUsesTheRepositoryMarkerWithoutInventingADate() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let payload = """
        {"schemaVersion":1,"memo":"旧资料\\n保留完整正文","tasks":[],"calculation":"","words":[]}
        """
        try Data(payload.utf8).write(to: directory.appendingPathComponent("sidebar-notebook.json"))
        let notebook = SidebarNotebook(directory: directory)
        let before = notebook.contents
        let snapshot = NotebookExport.Snapshot(notebook: notebook)
        #expect(snapshot.plainText == "[日期不详]\n旧资料\n保留完整正文")
        #expect(notebook.contents == before)
        #expect(notebook.contents.writingSession == nil)
    }

    @Test func exportKeepsMidnightSessionDatesAndNeverChangesTheDocumentOrEditingSession() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let utc = try #require(TimeZone(secondsFromGMT: 0))
        let start = try #require(ISO8601DateFormatter().date(from: "2026-12-08T23:50:00Z"))
        #expect(notebook.updateContinuousText("深夜", at: start, timeZone: utc))
        #expect(notebook.updateContinuousText("深夜继续", at: start.addingTimeInterval(1_200), timeZone: utc))
        let duringSession = NotebookExport.Snapshot(notebook: notebook)
        #expect(duringSession.plainText == "[2026-12-08]\n深夜继续")
        #expect(notebook.updateContinuousText("深夜继续新会话", at: start.addingTimeInterval(3_600), timeZone: utc))
        let before = notebook.contents
        let revision = notebook.textRevision
        let text = notebook.continuousText
        let exported = NotebookExport.Snapshot(notebook: notebook)
        #expect(exported.plainText == "[2026-12-08]\n深夜继续\n\n[2026-12-09]\n新会话")
        #expect(NotebookExport.Snapshot(notebook: notebook).plainText == exported.plainText)
        #expect(notebook.contents == before)
        #expect(notebook.textRevision == revision && notebook.continuousText == text)
        #expect(notebook.updateContinuousText(text + "同日继续", at: start.addingTimeInterval(7_200), timeZone: utc))
        #expect(NotebookExport.Snapshot(notebook: notebook).plainText ==
            "[2026-12-08]\n深夜继续\n\n[2026-12-09]\n新会话同日继续")
    }
}
