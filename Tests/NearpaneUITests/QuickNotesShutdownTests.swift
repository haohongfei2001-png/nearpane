import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct QuickNotesShutdownTests {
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
        #expect(!PublicReleasePreset.initiallyEnabled.contains(BuiltinCatalog.voice))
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
