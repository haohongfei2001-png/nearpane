import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookExportTests {
    @Test func confirmedExportsKeepTheirOrderAndFinishBeforeShutdown() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let notebook = modules.notebook
        let destination = root.appendingPathComponent("confirmed.txt")
        let old = NotebookExport.Snapshot(body: String(repeating: "旧稿", count: 150_000), dateMarkers: [])
        try #require(notebook.updateContinuousText("确认时的内容🧪"))
        let confirmed = NotebookExport.Snapshot(notebook: notebook)
        var failures = 0
        notebook.exportWriter.enqueue(old, to: destination) { _ in failures += 1 }
        notebook.exportWriter.enqueue(confirmed, to: destination) { _ in failures += 1 }
        // No actor suspension yet. The synchronous commit must not discard
        // an accepted write, even when no autosave is outstanding.
        #expect(!modules.prepareNotebookShutdown())
        #expect(notebook.updateContinuousText("确认后继续编辑", asynchronously: true))
        #expect(await modules.finishNotebookSaving())
        #expect(!notebook.exportWriter.isWriting && failures == 0)
        #expect(try Data(contentsOf: destination) == Data(confirmed.plainText.utf8))
        #expect(SidebarNotebook(directory: root).continuousText == "确认后继续编辑")
        #expect(modules.prepareNotebookShutdown())
        await modules.finishStopping()
    }

    @Test func failedExportReportsOnceAndDoesNotBlockRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = NotebookExport.Writer()
        let snapshot = NotebookExport.Snapshot(body: "重试", dateMarkers: [])
        let target = root.appendingPathComponent("saved.txt")
        var failures = 0
        writer.enqueue(snapshot, to: root.appendingPathComponent("missing/out.txt")) { _ in failures += 1 }
        writer.enqueue(snapshot, to: target) { _ in failures += 1 }
        await writer.finish()
        #expect(failures == 1 && !writer.isWriting)
        #expect(try Data(contentsOf: target) == Data(snapshot.plainText.utf8))
    }

    @Test func portableTaskSnapshotKeepsCompletedRowsAndMultilineTextWithoutDraftsOrNotes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("这段记事本不属于待办"))
        let first = try #require(notebook.appendTaskBlock(body: "完成实验🧪\n[ ] 第二行"))
        let done = try #require(notebook.appendTaskBlock(body: "已完成的任务"))
        #expect(notebook.setCompleted(done, completed: true))
        _ = try #require(notebook.appendTaskBlock())
        let before = notebook.contents
        let revision = notebook.taskRevision
        let snapshot = NotebookExport.taskSnapshot(notebook: notebook)
        #expect(snapshot.plainText == "[ ] 完成实验🧪\n    [ ] 第二行\n[x] 已完成的任务")
        #expect(notebook.contents == before && notebook.taskRevision == revision)
        #expect(notebook.taskRecords.map(\.id) == [first, done])
        #expect(notebook.updateSidebarBody(first, body: "后来修改"))
        // Copy reflects the instant the save panel was confirmed, not a later edit.
        #expect(snapshot.plainText.contains("完成实验"))
        #expect(NotebookExport.taskSnapshot(notebook: notebook).plainText == "[ ] 后来修改\n[x] 已完成的任务")
    }

    @Test func largeTaskExportDoesNotFollowLaterEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let rows = (0..<5000).map { SidebarNotebook.Record(body: "实验🧪 \($0)", kind: .task) }
        try #require(notebook.edit { $0.taskRecords = rows })
        let snapshot = NotebookExport.taskSnapshot(notebook: notebook)
        let file = root.appendingPathComponent("tasks.txt")
        notebook.exportWriter.enqueue(snapshot, to: file) { error in Issue.record("Export failed: \(error)") }
        try #require(notebook.updateSidebarBody(rows[0].id, body: "导出后修改"))
        await notebook.exportWriter.finish()
        let expected = (0..<5000).map { "[ ] 实验🧪 \($0)" }.joined(separator: "\n")
        #expect(try Data(contentsOf: file) == Data(expected.utf8))
        try #require(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.taskRecords.count == 5000)
        #expect(reopened.taskRecords.first?.body == "导出后修改")
    }

    @Test func portableTaskSnapshotMarksPartialRecovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        _ = try #require(notebook.appendTaskBlock(body: "已核验的文字"))
        try #require(notebook.updateContinuousText("正文🧪"))
        let good = NotebookExport.Snapshot(notebook: notebook).plainText
        try #require(notebook.edit { $0.partialJournalRecovery = true })
        let notes = NotebookExport.Snapshot(notebook: notebook).plainText
        #expect(notes.hasPrefix("Nearpane 当前记事本文字副本（不完整）"))
        #expect(notes.hasSuffix(good) && good.contains("正文🧪"))
        #expect(notebook.hasPartialJournalRecovery)
        let snapshot = NotebookExport.taskSnapshot(notebook: notebook)
        #expect(snapshot.plainText.hasPrefix("Nearpane 当前待办文字副本（不完整）"))
        #expect(snapshot.plainText.hasSuffix("[ ] 已核验的文字"))
    }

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
