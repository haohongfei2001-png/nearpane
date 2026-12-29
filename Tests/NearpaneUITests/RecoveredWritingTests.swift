import AppKit
import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct RecoveredWritingTests {
    @Test func reopeningTheSameUnmigratedBackupDoesNotImportGeneratedIDsTwice() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("old"), live = root.appendingPathComponent("live")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        let file = old.appendingPathComponent("sidebar-notebook.json")
        let id = UUID()
        let source: [String: Any] = ["memo": "旧笔记", "calculation": "", "words": [],
            "tasks": [["id": id.uuidString, "title": "第一项", "done": true],
                      ["id": id.uuidString, "title": "第二项", "done": false]]]
        let bytes = try JSONSerialization.data(withJSONObject: source)
        try bytes.write(to: file)
        let target = SidebarNotebook(directory: live)
        let initial = try await target.reviewWriting(RecoveredWriting(directory: old))
        try #require(initial.notes == 1 && initial.tasks == 2)
        try await target.addWriting(initial)
        let reopened = SidebarNotebook(directory: live)
        let retry = try await reopened.reviewWriting(RecoveredWriting(directory: old))
        #expect(!retry.canAdd && retry.duplicates == 3)
        #expect(reopened.taskRecords.map(\.body) == ["第一项", "第二项"])
        #expect(reopened.record(id)?.isCompleted == true)
        #expect(try Data(contentsOf: file) == bytes)
        let migrated = SidebarNotebook(directory: old)
        #expect(migrated.contents.records.map(\.id) == reopened.contents.records.map(\.id))
        #expect(try Data(contentsOf: old.appendingPathComponent("sidebar-notebook.v1-backup.json")) == bytes)
    }

    @Test(arguments: [false, true])
    func importIsAdditiveEditableAndIdempotent(existing: Bool) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("old"), live = root.appendingPathComponent("new")
        let source = SidebarNotebook(directory: old)
        try #require(source.updateContinuousText("过去🧪"))
        let task = try #require(source.appendTaskBlock(body: "带回的待办"))
        try #require(source.updateContinuousText("过去🧪增量"))
        let target = SidebarNotebook(directory: live)
        if existing { try #require(target.updateContinuousText("本机")) }
        let foreign = try RecoveredWriting(directory: old)
        let plan = try await target.reviewWriting(foreign)
        #expect(plan.notes == 1 && plan.tasks == 1 && plan.conflicts == 0)
        #expect(target.continuousText == (existing ? "本机" : ""))
        try await target.addWriting(plan)
        let text = existing ? "过去🧪增量\n本机" : "过去🧪增量"
        #expect(target.continuousText == text)
        #expect(target.record(task)?.body == "带回的待办")
        let again = try await target.reviewWriting(foreign)
        #expect(!again.canAdd && again.duplicates == 2)
        try #require(target.updateContinuousText(text + "续写"))
        try #require(target.updateRecord(task, body: "已在本机修改"))
        try #require(await target.finishSaving())
        let reopened = SidebarNotebook(directory: live)
        #expect(reopened.continuousText == text + "续写")
        #expect(reopened.record(task)?.body == "已在本机修改")
        let conflict = try await reopened.reviewWriting(foreign)
        #expect(!conflict.canAdd && conflict.conflicts > 0)
        #expect(conflict.previousText.contains("带回的待办"))
        #expect(!conflict.previousText.contains("已在本机修改"))
        #expect(SidebarNotebook(directory: old).record(task)?.body == "带回的待办")
    }

    @Test func importedTasksRetireStaleUndoButNotesAloneLeaveTaskUndoIntact() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = SidebarNotebook(directory: root.appendingPathComponent("source"))
        let live = SidebarNotebook(directory: root.appendingPathComponent("live"))
        let old = try #require(live.appendTaskBlock(body: "保留撤销"))
        try #require(live.taskRecovery.delete(old))
        try #require(await live.finishSaving())
        try #require(source.updateContinuousText("只补笔记"))
        let archive = try RecoveredWriting(directory: root.appendingPathComponent("source"))
        let notes = try await live.reviewWriting(archive)
        try await live.addWriting(notes)
        #expect(live.taskRecovery.canUndo)
        let task = try #require(source.appendTaskBlock(body: "取回这条"))
        let backup = try RecoveredWriting(directory: root.appendingPathComponent("source"))
        let original = try await live.reviewWriting(backup)
        try await live.addWriting(original)
        try #require(live.taskRecovery.delete(task))
        try #require(await live.finishSaving())
        try #require(live.taskRecovery.canUndo)
        let restore = try await live.reviewWriting(backup)
        try await live.addWriting(restore)
        #expect(live.taskRecovery.undoTarget?.id == old && live.record(old) == nil)
        #expect(live.record(task)?.body == "取回这条")
        live.taskRecovery.undoManager.undo()
        #expect(live.record(old)?.body == "保留撤销" && !live.taskRecovery.canUndo)
        try #require(await live.finishSaving())
        let reopened = SidebarNotebook(directory: root.appendingPathComponent("live"))
        #expect(reopened.record(old)?.body == "保留撤销" && reopened.record(task)?.body == "取回这条")
    }

    @Test func conflictsKeepJoinedTextTogetherAndRespectAnOpenTaskDraft() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("old"), live = root.appendingPathComponent("live")
        let source = SidebarNotebook(directory: old)
        let first = SidebarNotebook.Record(body: "上半", dateOrigin: .unknownLegacyDate)
        let last = SidebarNotebook.Record(body: "下半", dateOrigin: .unknownLegacyDate, joinsPrevious: true)
        let whole = SidebarNotebook.Record(body: "另一段", dateOrigin: .unknownLegacyDate)
        try #require(source.edit { $0.undatedBlocks = [first, last, whole] })
        let current = SidebarNotebook(directory: live)
        try #require(current.edit { $0.undatedBlocks = [first] })
        let recovered = try RecoveredWriting(directory: old)
        let plan = try await current.reviewWriting(recovered)
        #expect(plan.notes == 1 && plan.conflicts == 2)
        let draft = SidebarNotebook.Record(body: "还没写完", kind: .task)
        current.stageTask(draft)
        await #expect(throws: RecoveredWriting.Failure.editing) { try await current.addWriting(plan) }
        #expect(current.cachedRecord(draft.id)?.body == "还没写完")
        current.discardTaskDraft(draft.id)
        try await current.addWriting(plan)
        #expect(SidebarNotebook(directory: live).continuousText == "另一段\n上半")
    }

    @Test func lateInputAndFailedWritesDoNotDiscardTheLiveText() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("old"), live = root.appendingPathComponent("new")
        try #require(SidebarNotebook(directory: old).updateContinuousText("旧稿"))
        let source = try RecoveredWriting(directory: old)
        let target = SidebarNotebook(directory: live)
        let preview = try await target.reviewWriting(source)
        try #require(target.updateContinuousText("新增"))
        await #expect(throws: RecoveredWriting.Failure.changed) { try await target.addWriting(preview) }
        #expect(target.continuousText == "新增")
        let next = try await target.reviewWriting(source)
        let block = live.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        try fm.createDirectory(at: block, withIntermediateDirectories: false)
        await #expect(throws: RecoveredWriting.Failure.pending) { try await target.addWriting(next) }
        #expect(target.hasUnsavedChanges && target.continuousText == "旧稿\n新增")
        try fm.removeItem(at: block)
        #expect(await target.finishSaving())
        #expect(SidebarNotebook(directory: live).continuousText == "旧稿\n新增")
    }
}
