import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookIncrementalPersistenceTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("notebook-incremental-" + UUID().uuidString)
    }

    @Test func longTextWritesOnlyReplacementBytesAndDrainsBeforeRelease() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.ensureCurrentWritingBlock())
        var text = String(repeating: "一段已有正文🧪。", count: 30_000)
        #expect(notebook.updateRecord(id, body: text))
        // Establish the checkpoint so the measured log is only new edits.
        #expect(notebook.retrySave())
        let file = root.appendingPathComponent("sidebar-notebook.json")
        let before = try Data(contentsOf: file)
        let inputStarted = ContinuousClock.now
        for index in 0..<120 {
            let insertion = "\(index)继续"
            let change = NotebookTextChange(range: NSRange(location: (text as NSString).length, length: 0),
                                            replacement: insertion)
            text += insertion
            #expect(notebook.acceptContinuousEdit(change, text: text) != nil)
        }
        let inputDuration = inputStarted.duration(to: .now)
        #expect(await notebook.finishSaving())
        #expect(!notebook.hasUnsavedChanges)
        #expect(try Data(contentsOf: file) == before)
        let journal = try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.journal-v1.jsonl"))
        #expect(journal.count < 100_000)
        #expect(journal.split(separator: 0x0A).count == 120)
        print("Notebook native-range submission: 120 edits, \(inputDuration), journal \(journal.count) bytes, checkpoint \(before.count) bytes")
        #expect(SidebarNotebook(directory: root).continuousText == text)
    }

    @Test func queuedRangeEditsKeepOrderAcrossUnicodeUndoAndStructuralSave() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("甲🧪乙"))
        let changes: [(NotebookTextChange, String)] = [
            (.init(range: NSRange(location: 1, length: 2), replacement: "🧬"), "甲🧬乙"),
            (.init(range: NSRange(location: 3, length: 0), replacement: "中文"), "甲🧬中文乙"),
            (.init(range: NSRange(location: 3, length: 2), replacement: ""), "甲🧬乙"),
            (.init(range: NSRange(location: 1, length: 2), replacement: "🧪"), "甲🧪乙")
        ]
        for (change, text) in changes { #expect(notebook.acceptContinuousEdit(change, text: text) != nil) }
        let task = try #require(notebook.appendTaskBlock(body: "独立待办"))
        #expect(notebook.setCompleted(task, completed: true))
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == "甲🧪乙")
        #expect(reopened.record(task)?.isCompleted == true)
    }

    @Test func failedQueuedEditsStayInMemoryUntilAnOrderedSnapshotRetrySucceeds() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("原文"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "甲"),
                                              text: "原文甲") != nil)
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 3, length: 0), replacement: "乙"),
                                              text: "原文甲乙") != nil)
        #expect(!(await notebook.finishSaving()))
        #expect(notebook.hasUnsavedChanges && notebook.issue != nil)
        #expect(notebook.continuousText == "原文甲乙")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.removeItem(at: journal)
        #expect(await notebook.finishSaving())
        #expect(!notebook.hasUnsavedChanges)
        #expect(SidebarNotebook(directory: root).continuousText == "原文甲乙")
    }

    @Test func truncatedDeltaCannotApplyItsDependentSuccessorAndOriginalBytesArePreserved() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("原文"))
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "甲"),
                                              text: "原文甲") != nil)
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 3, length: 0), replacement: "乙"),
                                              text: "原文甲乙") != nil)
        #expect(await notebook.finishSaving())
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        let lines = try Data(contentsOf: journal).split(separator: 0x0A)
        try #require(lines.count == 2)
        var broken = Data("{ truncated predecessor\n".utf8)
        broken.append(contentsOf: lines[1])
        broken.append(0x0A)
        try broken.write(to: journal)
        let reopened = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(reopened.continuousText == "原文")
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try preserved.contains { try Data(contentsOf: $0) == broken })
        #expect(reopened.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "新"),
                                              text: "原文新") != nil)
        #expect(await reopened.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "原文新")
    }

    @Test func backgroundCompactionKeepsBothSnapshotsAndFollowingDeltasRecoverable() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("起点"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let before = try Data(contentsOf: primary)
        var text = "起点"
        let insertion = String(repeating: "a", count: 16_384)
        for _ in 0..<70 {
            let change = NotebookTextChange(range: NSRange(location: (text as NSString).length, length: 0),
                                            replacement: insertion)
            text += insertion
            #expect(notebook.acceptContinuousEdit(change, text: text) != nil)
        }
        #expect(await notebook.finishSaving())
        #expect(try Data(contentsOf: primary) != before)
        #expect(try Data(contentsOf: primary) == Data(contentsOf: root.appendingPathComponent("sidebar-notebook.recovery.json")))
        #expect(SidebarNotebook(directory: root).continuousText == text)
    }
}
