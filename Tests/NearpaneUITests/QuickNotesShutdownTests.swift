import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

#if canImport(NearpaneVoice)
@testable import NearpaneVoice
import SaytileKit
#endif

@MainActor struct QuickNotesShutdownTests {
    #if canImport(NearpaneVoice)
    @Test func finalWritingReleaseRejectsAnEditAdmittedAfterDrain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let voice = modules.voice
        try voice.start()
        await voice.waitForTransition()
        let id = try await voice.withPanelRead { store in
            let recording = try await store.createRecording()
            try await store.finishRecording(id: recording.id)
            _ = try await store.saveEdit(recordingID: recording.id, text: "原文")
            return recording.id
        }
        #expect(await modules.finishVoiceDraftSaving())
        #expect(modules.voiceDraftsReadyForRelease)
        voice.stageDraft(id, text: "新接收的草稿")
        // The old successful drain is not a license to release this writer.
        #expect(!modules.voiceDraftsReadyForRelease)
        #expect(await modules.finishVoiceDraftSaving())
        #expect(modules.voiceDraftsReadyForRelease)
        #expect(try await voice.archiveVersions(of: id).draft == "新接收的草稿")
        voice.stop()
        await modules.finishStopping()
    }

    @Test func updateCannotIgnoreLateNotebookFailureDuringVoiceDrain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let voice = modules.voice
        try voice.start()
        await voice.waitForTransition()
        let id = try #require(modules.notebook.beginNote())
        #expect(modules.notebook.updateRecord(id, body: "第一版"))
        #expect(await modules.finishNotebookSaving())
        let paths = ["sidebar-notebook.json", "sidebar-notebook.journal-v2.jsonl"].map {
            root.appendingPathComponent($0)
        }
        let lateEdit = try #require(voice.queueEdit(failure: nil) { _ in
            // Hold the voice writer open across the first healthy notebook flush.
            try await Task.sleep(for: .milliseconds(100))
            for url in paths {
                if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
                try fm.createDirectory(at: url, withIntermediateDirectories: false)
            }
            #expect(!modules.notebook.updateRecord(id, body: "等待期间的新输入"))
        })
        let block = await modules.updateRelaunchBlock()
        #expect(await lateEdit.value)
        #expect(block?.contains("随手记") == true)
        #expect(modules.hasPendingWriting)
        for url in paths { try fm.removeItem(at: url) }
        #expect(await modules.updateRelaunchBlock() == nil)
        #expect(SidebarNotebook(directory: root).record(id)?.body == "等待期间的新输入")
        voice.stop()
        await modules.finishStopping()
    }

    @Test func archiveConflictSurvivesQuitRetryAndExportsTheUnsavedCorrection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let voice = modules.voice
        try voice.start()
        await voice.waitForTransition()
        let id = try await voice.withPanelRead { store in
            let recording = try await store.createRecording()
            try await store.finishRecording(id: recording.id)
            _ = try await store.saveEdit(recordingID: recording.id, text: "原文")
            return recording.id
        }
        let row = try #require(try await voice.archivePage(.latest, query: "").rows.first)
        let buffer = VoiceArchiveBuffer(row)
        try await voice.withPanelRead { store in
            _ = try await store.saveEdit(recordingID: id, text: "另一窗口的修改")
        }
        buffer.submit("我的修改", module: voice)
        #expect(await !modules.finishVoiceDraftSaving())
        await buffer.compareVersions(module: voice)
        #expect(buffer.conflicts.first?.current == "另一窗口的修改")
        #expect(await modules.updateRelaunchBlock() != nil)
        #expect(buffer.conflicts.first?.local == "我的修改")
        #expect(modules.hasPendingVoiceDrafts)
        let copy = root.appendingPathComponent("草稿.txt")
        try modules.exportVoiceDrafts(to: copy) { _ in Issue.record("未能另存仓库修订") }
        await modules.notebook.exportWriter.finish()
        let exported = try String(contentsOf: copy, encoding: .utf8)
        #expect(exported.contains("我的修改"))
        #expect(!exported.contains("另一窗口的修改"))
        #expect(modules.hasPendingVoiceDrafts)
        await buffer.saveReviewedCorrection(module: voice)
        #expect(await modules.finishVoiceDraftSaving())
        #expect(voice.pendingDraftCopy == nil)
        #expect(try await voice.archivePage(.latest, query: "").rows.first?.document.text == "我的修改")
        voice.stop()
        await modules.finishStopping()
    }

    @Test func failedVoiceDraftSurvivesLaterSuccessRetirementAndUpdateRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let voice = modules.voice
        let folder = root.appendingPathComponent("Voice")
        func execute(_ sql: String) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            process.arguments = ["-init", "/dev/null", folder.appendingPathComponent("Saytile.sqlite").path, sql]
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
        }
        try voice.start()
        await voice.waitForTransition()
        let (first, second) = try await voice.withPanelRead { store in
            let a = try await store.createRecording(), b = try await store.createRecording()
            for row in [a, b] {
                try await store.finishRecording(id: row.id)
                _ = try await store.saveEdit(recordingID: row.id, text: "原文")
            }
            return (a.id, b.id)
        }
        await voice.refresh()
        try execute("""
            CREATE TRIGGER reject_draft BEFORE INSERT ON editing_drafts
            WHEN NEW.text LIKE '失败%' BEGIN SELECT RAISE(ABORT, 'fixture'); END;
            """)
        var liveDrafts: [UUID: String] = [:]
        let listener = voice.draftChanges.sink { liveDrafts[$0.id] = $0.text }
        defer { listener.cancel() }
        voice.stageDraft(second, text: "失败后取消")
        #expect(await !modules.finishVoiceDraftSaving())
        #expect(liveDrafts[second] == "失败后取消")
        #expect(await voice.discardDraft(second))
        #expect(liveDrafts[second] == nil)
        #expect(try await voice.archiveVersions(of: second).draft == nil)
        #expect(await modules.finishVoiceDraftSaving())
        voice.stageDraft(second, text: "失败后修订")
        #expect(await !modules.finishVoiceDraftSaving())
        #expect(liveDrafts[second] == "失败后修订")
        #expect(await voice.saveEdit(second, text: "手动修订"))
        #expect(liveDrafts[second] == nil)
        #expect(try await voice.archiveVersions(of: second).draft == nil)
        #expect(await modules.finishVoiceDraftSaving())
        // The user presses Save without changing the rejected draft.
        // Requiring another draft INSERT here would fail even though the
        // revision transaction is healthy and the starting version is valid.
        let editor = try #require(await voice.boardEdit(second))
        voice.stageDraft(second, text: "先前成功写入的草稿", base: editor.base)
        #expect(await modules.finishVoiceDraftSaving())
        voice.stageDraft(second, text: "失败后原样提交", base: editor.base)
        #expect(await !modules.finishVoiceDraftSaving())
        #expect(await voice.saveEdit(second, text: "失败后原样提交", base: editor.base))
        #expect(liveDrafts[second] == nil)
        #expect(try await voice.archiveVersions(of: second).draft == nil)
        #expect(await modules.finishVoiceDraftSaving())
        voice.stageDraft(first, text: "更早的磁盘草稿")
        #expect(await modules.finishVoiceDraftSaving())
        voice.stageDraft(first, text: "失败旧稿")
        voice.stageDraft(first, text: "失败新稿")
        voice.stageDraft(second, text: "另一段")
        #expect(await voice.editText(first) == "失败新稿")
        #expect(liveDrafts == [first: "失败新稿", second: "另一段"])
        #expect(try await voice.archiveVersions(of: first).draft == "失败新稿")
        #expect(try await voice.archiveVersions(of: second).draft == "另一段")
        #expect(await modules.updateRelaunchBlock()?.contains("语音草稿") == true)
        voice.stop()
        await voice.waitForTransition()
        #expect(await modules.updateRelaunchBlock()?.contains("语音草稿") == true)
        #expect(try await voice.archiveVersions(of: first).draft == "失败新稿")
        let copy = root.appendingPathComponent("rescue.txt")
        try modules.exportVoiceDrafts(to: copy) { _ in Issue.record("Voice draft export failed") }
        await modules.notebook.exportWriter.finish()
        let saved = try String(contentsOf: copy, encoding: .utf8)
        #expect(saved.trimmingCharacters(in: .whitespacesAndNewlines) == "失败新稿")
        #expect(modules.hasPendingVoiceDrafts)
        try execute("DROP TRIGGER reject_draft")
        #expect(await modules.updateRelaunchBlock() == nil)
        #expect(!voice.active && !voice.isListening && !modules.hasPendingVoiceDrafts)
        let reopened = try SaytileStore(directory: folder)
        #expect(try await reopened.loadDraft(recordingID: first) == "失败新稿")
        #expect(try await reopened.loadDraft(recordingID: second) == "另一段")
        #expect(try await reopened.recording(id: first)?.text == "原文")
        try await reopened.close()
        await modules.finishStopping()
    }
    #endif

    @Test func writingCopyNeedsNeitherScreenshotDatabaseNorOldFileBoard() async throws {
        let fm = FileManager.default
        let support = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: support) }
        let root = support.appendingPathComponent("Nearpane")
        let modules = EmbeddedModules(support: root, testSession: root)
        _ = try #require(modules.notebook.appendTaskBlock(body: "独立取回"))
        let riftlet = support.appendingPathComponent("Riftlet")
        try fm.createDirectory(at: riftlet, withIntermediateDirectories: true)
        for name in ["files", "queue.sqlite"] { try Data("broken".utf8).write(to: riftlet.appendingPathComponent(name)) }
        let destination = support.appendingPathComponent("writing.txt")
        try modules.exportPendingWriting(to: destination) { _ in Issue.record("Failed to export writing") }
        await modules.notebook.exportWriter.finish()
        let text = try String(contentsOf: destination, encoding: .utf8)
        #expect(text.contains("独立取回") && !text.contains("broken"))
        await modules.finishStopping()
    }

    @Test func failedTaskSaveHasAnIndependentCopyEvenWithoutOpenBoards() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let notebook = modules.notebook
        _ = try #require(notebook.appendTaskBlock(body: "已保存待办"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let saved = root.appendingPathComponent("untouched.json")
        try FileManager.default.moveItem(at: primary, to: saved)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        _ = notebook.appendTaskBlock(body: "新增待办未写入")
        #expect(!modules.prepareNotebookShutdown() && modules.hasPendingWriting)
        #expect(await modules.updateRelaunchBlock()?.contains("待办") == true)
        let destination = root.appendingPathComponent("copy.txt")
        try modules.exportPendingWriting(to: destination) { _ in Issue.record("Cannot export pending task") }
        await notebook.exportWriter.finish()
        let text = try String(contentsOf: destination, encoding: .utf8)
        #expect(text.contains("新增待办未写入") && text.contains("已保存待办"))
        #expect(modules.hasPendingWriting && !modules.prepareNotebookShutdown())
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.moveItem(at: saved, to: primary)
        #expect(await modules.finishNotebookSaving())
        #expect(SidebarNotebook(directory: root).taskRecords.count == 2)
        await modules.finishStopping()
    }

    @Test func stableShutdownHasNoExperimentalSupervisorButStillPersistsDisabledWritingModules() async throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("stable-quit-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        // The production boundary worker requires a canonical recovery root;
        // macOS's temporary directory can include the /var symlink.
        let root = temporary.resolvingSymlinksInPath().standardizedFileURL
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"), catalog: nil,
            hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, candidate: true, installation: installation)
        #expect(modules.workRect == nil && modules.windowPreviews.currentDesktop == nil)
        #if canImport(NearpaneVoice)
        #expect(modules.factories.keys.contains(BuiltinCatalog.voice))
        #expect(PublicReleasePreset.initiallyEnabled.contains(BuiltinCatalog.voice))
        #expect(!modules.voice.active && !modules.voice.isListening)
        #else
        #expect(!modules.factories.keys.contains(BuiltinCatalog.voice))
        #endif
        #expect(!modules.factories.keys.contains(BuiltinCatalog.desktop))
        #expect(modules.notebook.updateContinuousText("停用页面仍须保留的内容", asynchronously: true))
        #expect(await modules.updateRelaunchBlock() == nil)
        #expect(SidebarNotebook(directory: root).continuousText == "停用页面仍须保留的内容")
        let recovery = root.appendingPathComponent("PublicBoundary", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: recovery.path))
        #expect(await modules.prepareStageWindowShutdown())
        #expect(modules.windowShutdownIssue == nil)
        await modules.finishStopping()
        #if canImport(NearpaneVoice)
        #expect(!modules.voice.active && !modules.voice.isListening)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Voice/Saytile.sqlite").path))
        #endif
    }

    @Test func aHealthyNotebookDoesNotWriteOrBlockNormalShutdown() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-shutdown-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        #expect(modules.prepareNotebookShutdown())
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("sidebar-notebook.json").path))
        await modules.finishStopping()
    }

    @Test func failedDraftBlocksReleaseAndUpdateUntilAnAutomaticRetryCanPersistIt() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-shutdown-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let id = try #require(modules.notebook.beginNote())
        #expect(modules.notebook.updateRecord(id, body: "原来已经保存的文字"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        if FileManager.default.fileExists(atPath: journal.path) {
            try FileManager.default.removeItem(at: journal)
        }
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        #expect(!modules.notebook.updateRecord(id, body: "必须保留的最新文字"))
        #expect(!modules.prepareNotebookShutdown())
        let updateBlock = await modules.updateRelaunchBlock()
        #expect(updateBlock?.contains("随手记") == true)
        #expect(modules.notebook.record(id)?.body == "必须保留的最新文字")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.removeItem(at: journal)
        #expect(modules.prepareNotebookShutdown())
        #expect(!modules.notebook.hasUnsavedChanges)
        #expect(SidebarNotebook(directory: root).record(id)?.body == "必须保留的最新文字")
        await modules.finishStopping()
    }
}
