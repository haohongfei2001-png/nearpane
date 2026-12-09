import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookIncrementalPersistenceTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("notebook-incremental-" + UUID().uuidString)
    }

    @Test func existingSchema5AndV2JournalAreRecoveredBeforeTheSessionFormatUpgrade() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let instant = Date()
        let item = SidebarNotebook.Record(body: "006 已存正文", createdAt: instant,
            localDayKey: SidebarNotebook.localDayKey(for: instant), timeZoneIdentifier: TimeZone.current.identifier)
        var contents = SidebarNotebook.Contents()
        contents.records = [item]
        var snapshot = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(contents)) as? [String: Any])
        snapshot["schemaVersion"] = 5
        let bytes = try JSONSerialization.data(withJSONObject: snapshot)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        try bytes.write(to: primary)
        try bytes.write(to: root.appendingPathComponent("sidebar-notebook.recovery.json"))
        let entry = NotebookJournalEntry(blockID: item.id,
            change: .init(range: NSRange(location: (item.body as NSString).length, length: 0), replacement: "增量"),
            previousUpdatedAt: item.updatedAt, previousLength: (item.body as NSString).length,
            updatedAt: instant.addingTimeInterval(1))
        var journal = try JSONEncoder().encode(entry)
        journal.append(0x0A)
        try journal.write(to: root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl"))
        let notebook = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(notebook.readable && notebook.continuousText == "006 已存正文增量")
        #expect(try Data(contentsOf: primary) == bytes)
        #expect(notebook.activate())
        #expect(try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.v5-backup.json")) == bytes)
        #expect(notebook.updateContinuousText(notebook.continuousText + " Beta 继续"))
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == "006 已存正文增量 Beta 继续")
        #expect(reopened.notebookRecords.first?.id == item.id)
        #expect(reopened.contents.writingSession != nil)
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
            // Returning to either surface while a write is pending must not
            // turn small ordered edits into synchronous full-document saves.
            #expect(notebook.activate(asynchronously: true))
        }
        let inputDuration = inputStarted.duration(to: .now)
        #expect(await notebook.finishSaving())
        #expect(!notebook.hasUnsavedChanges)
        #expect(try Data(contentsOf: file) == before)
        let journal = try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl"))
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

    @Test func taskInputAndManagementDrainInOrderBesideQueuedNotebookEdits() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let original = String(repeating: "已经保存的记事🧪。", count: 20_000)
        #expect(notebook.updateContinuousText(original))
        let removed = try #require(notebook.appendTaskBlock(body: "即将删除的待办"))
        #expect(notebook.updateContinuousText(original + "继续", asynchronously: true))
        let id = try #require(notebook.appendTaskBlock(asynchronously: true))
        var taskText = ""
        for insertion in ["中", "文", "🧪", "输入", "与保存"] {
            let change = NotebookTextChange(range: NSRange(location: (taskText as NSString).length, length: 0),
                replacement: insertion)
            taskText += insertion
            #expect(notebook.acceptRecordEdit(id, change: change, body: taskText) != nil)
        }
        #expect(notebook.setCompleted(id, completed: true, asynchronously: true))
        #expect(notebook.deleteRecord(removed, asynchronously: true))
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == original + "继续")
        #expect(reopened.taskRecords.map(\.id) == [id])
        #expect(reopened.record(id)?.body == taskText && reopened.record(id)?.isCompleted == true)
    }

    @Test func failedQueuedEditsStayInMemoryUntilAnOrderedSnapshotRetrySucceeds() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("原文"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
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
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let lines = try Data(contentsOf: journal).split(separator: 0x0A)
        try #require(lines.count == 2)
        var broken = Data("{ truncated predecessor\n".utf8)
        broken.append(contentsOf: lines[1])
        broken.append(0x0A)
        try broken.write(to: journal)
        let reopened = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(reopened.continuousText == "原文")
        #expect(reopened.hasPartialJournalRecovery && reopened.issue?.contains("正文可能不完整") == true)
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try preserved.contains { try Data(contentsOf: $0) == broken })
        #expect(reopened.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "新"),
                                              text: "原文新") != nil)
        #expect(await reopened.finishSaving())
        let recovered = SidebarNotebook(directory: root)
        #expect(recovered.continuousText == "原文新")
        #expect(recovered.hasPartialJournalRecovery && recovered.issue?.contains("正文可能不完整") == true)
        #expect(recovered.acknowledgePartialJournalRecovery())
        #expect(await recovered.finishSaving())
        let acknowledged = SidebarNotebook(directory: root)
        #expect(acknowledged.continuousText == "原文新")
        #expect(!acknowledged.hasPartialJournalRecovery && acknowledged.issue == nil)
        #expect(try preserved.contains { try Data(contentsOf: $0) == broken })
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

    @Test func corruptedLiveJournalCannotReplaceCompleteNotebookDuringCompaction() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("起点"))
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "甲"),
                                              text: "起点甲") != nil)
        #expect(await notebook.finishSaving())
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let invalid = Data("{ damaged live predecessor\n".utf8)
        try invalid.write(to: journal)
        let addition = String(repeating: "a", count: 1_048_576)
        let expected = "起点甲" + addition
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 3, length: 0), replacement: addition),
                                              text: expected) != nil)
        // Do not type another character or manually retry. The compaction
        // failure must trigger an authoritative checkpoint automatically.
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while notebook.hasUnsavedChanges, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!notebook.hasUnsavedChanges && notebook.issue == nil)
        #expect(notebook.continuousText == expected)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        #expect(try Data(contentsOf: primary) == Data(contentsOf: recovery))
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try preserved.contains { try Data(contentsOf: $0).starts(with: invalid) })
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == expected)
        #expect(!reopened.hasPartialJournalRecovery)
        #expect(reopened.updateContinuousText(expected + "乙"))
        #expect(SidebarNotebook(directory: root).continuousText == expected + "乙")
    }

    @Test func editsAfterAPartialJournalAndFailedRecoveryMirrorRemainReplayable() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(SidebarNotebook(directory: root).updateContinuousText("原文"))
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let interrupted = Data("{\"schemaVersion\":2,\"blockID\":\"".utf8)
        try interrupted.write(to: journal)
        try FileManager.default.removeItem(at: recovery)
        try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: false)

        let notebook = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(notebook.readable && notebook.continuousText == "原文")
        // The primary checkpoint succeeds; the unreadable mirror means the old
        // partial log must remain available instead of being cleared.
        #expect(notebook.updateContinuousText("原文甲", asynchronously: true))
        #expect(await notebook.finishSaving())
        #expect(notebook.issue?.contains("恢复副本") == true)
        #expect(notebook.issue?.contains("正文可能不完整") == true)
        #expect(try Data(contentsOf: journal) == interrupted)
        for suffix in ["乙", "丙"] {
            let before = notebook.continuousText
            let edit = NotebookTextChange(range: NSRange(location: (before as NSString).length, length: 0),
                replacement: suffix)
            #expect(notebook.acceptContinuousEdit(edit, text: before + suffix) != nil)
        }
        #expect(await notebook.finishSaving())
        #expect(!notebook.hasUnsavedChanges && notebook.continuousText == "原文甲乙丙")

        let reopened = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(reopened.continuousText == "原文甲乙丙")
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try preserved.contains { try Data(contentsOf: $0) == interrupted })
        try FileManager.default.removeItem(at: recovery)
        #expect(await reopened.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "原文甲乙丙")
    }

    @Test(arguments: [false, true])
    func v1JournalUpgradeEstablishesCurrentSnapshotBeforeDeltaAndReplaysInterruptedMirrorsOnce(blockRecovery: Bool) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let now = Date()
        let record = SidebarNotebook.Record(body: "旧正文", createdAt: now,
            localDayKey: SidebarNotebook.localDayKey(for: now), timeZoneIdentifier: TimeZone.current.identifier)
        var old = SidebarNotebook.Contents()
        old.records = [record]
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        object["schemaVersion"] = 4 // Actual Stable 0.0.5 checkpoint format.
        let original = try JSONSerialization.data(withJSONObject: object)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let v1 = root.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        let v2 = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        try original.write(to: primary)
        if blockRecovery { try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: false) }
        else { try original.write(to: recovery) }
        let legacyEntry: [String: Any] = ["blockID": record.id.uuidString, "body": "旧正文已恢复",
            "updatedAt": now.addingTimeInterval(1).timeIntervalSinceReferenceDate]
        var oldLog = try JSONSerialization.data(withJSONObject: legacyEntry)
        oldLog.append(0x0A)
        try oldLog.write(to: v1)
        let notebook = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(notebook.continuousText == "旧正文已恢复")
        #expect(try Data(contentsOf: primary) == original)
        var text = notebook.continuousText
        for suffix in ["甲", "乙"] {
            let change = NotebookTextChange(range: NSRange(location: (text as NSString).length, length: 0), replacement: suffix)
            text += suffix
            #expect(notebook.acceptContinuousEdit(change, text: text) != nil)
        }
        #expect(await notebook.finishSaving())
        let current = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: primary)) as? [String: Any])
        // The old reader's existing 1...4 gate refuses this rather than silently
        // ignoring v2 edits and later overwriting their checkpoint.
        #expect(current["schemaVersion"] as? Int == 6)
        #expect(try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.v4-backup.json")) == original)
        let lines = try Data(contentsOf: v2).split(separator: 0x0A)
        try #require(lines.count == 1)
        let delta = try #require(JSONSerialization.jsonObject(with: Data(lines[0])) as? [String: Any])
        #expect(delta["schemaVersion"] as? Int == 2 && delta["body"] == nil)
        if blockRecovery {
            #expect(try Data(contentsOf: v1) == oldLog)
            #expect(notebook.issue?.contains("恢复副本") == true)
            try FileManager.default.removeItem(at: recovery)
        } else { #expect(!FileManager.default.fileExists(atPath: v1.path)) }
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == "旧正文已恢复甲乙")
        #expect(!reopened.hasUnsavedChanges)
        #expect(!FileManager.default.fileExists(atPath: v1.path))
        #expect(!FileManager.default.fileExists(atPath: v2.path))
        #expect(try Data(contentsOf: primary) == Data(contentsOf: recovery))
        #expect(SidebarNotebook(directory: root).continuousText == "旧正文已恢复甲乙")
    }

}
