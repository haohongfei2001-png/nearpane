import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct StableNotebookIntegrationTests {
    @Test func unreadableOrMissingPrimaryPreservesHistoryAndNeverWritesBackDuringDiscovery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = SidebarNotebook(directory: root)
        try #require(writer.updateContinuousText("保留正文"))
        try #require(await writer.finishSaving())
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let valid = try Data(contentsOf: primary)
        try valid.write(to: recovery)
        let broken = Data("{".utf8)
        try broken.write(to: primary)
        let modules = EmbeddedModules(support: root, testSession: root)
        let ids: Set<String> = [BuiltinCatalog.tasks, BuiltinCatalog.memo]
        #expect(await RetainedModuleHistory.available(in: modules, disabled: ids) == ids)
        #expect(try Data(contentsOf: primary) == broken)
        try FileManager.default.removeItem(at: primary)
        #expect(await RetainedModuleHistory.available(in: modules, disabled: ids) == ids)
        #expect(!FileManager.default.fileExists(atPath: primary.path))
        #expect(try Data(contentsOf: recovery) == valid)
        try valid.write(to: primary)
        #expect(await RetainedModuleHistory.available(in: modules, disabled: ids) == [BuiltinCatalog.memo])
    }

    @Test func disabledHistoryReadsBothColdAndUnsavedContentsWithoutOpeningWorkspaces() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ids: Set<String> = [BuiltinCatalog.tasks, BuiltinCatalog.memo]
        let modules = EmbeddedModules(support: root, testSession: root)
        #expect(await RetainedModuleHistory.available(in: modules, disabled: ids).isEmpty)

        let writer = SidebarNotebook(directory: root)
        try #require(writer.updateContinuousText("原本"))
        try #require(writer.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0),
            replacement: "正文"), text: "原本正文") != nil)
        try #require(await writer.finishSaving())
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        var damaged = try Data(contentsOf: journal)
        damaged.append(Data("{incomplete\n".utf8))
        try damaged.write(to: journal)
        let filenames = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        let read = try await modules.retainedNotebookContents()
        #expect(read.partialJournalRecovery)
        #expect(NotebookTextProjection(read.undatedBlocks + read.days.flatMap(\.blocks)).text == "原本正文")
        #expect(read.taskRecords.isEmpty)
        // A partial replay recovered known memo text, but cannot prove that there
        // were no tasks in the unreadable journal. Both disabled readers must
        // expose the partial-recovery warning without activating either module.
        #expect(await RetainedModuleHistory.available(in: modules, disabled: ids) == ids)
        #expect(await RetainedModuleHistory.available(in: modules, disabled: [BuiltinCatalog.memo]) == [BuiltinCatalog.memo])
        #expect(await RetainedModuleHistory.available(in: modules, disabled: [BuiltinCatalog.tasks]) == [BuiltinCatalog.tasks])
        #expect(await RetainedModuleHistory.available(in: modules, disabled: []) == [])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == filenames)
        #expect(try Data(contentsOf: journal) == damaged)

        // Normal activation keeps its existing damaged-journal safeguards.
        let active = modules.notebook
        let task = try #require(active.appendTaskBlock(body: "保留待办"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        if FileManager.default.fileExists(atPath: journal.path) { try FileManager.default.removeItem(at: journal) }
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        try #require(!active.updateContinuousText("尚未写回的正文"))
        let latest = try await modules.retainedNotebookContents()
        #expect(NotebookTextProjection(latest.undatedBlocks + latest.days.flatMap(\.blocks)).text == "尚未写回的正文")
        #expect(latest.taskRecords.map(\.id) == [task])
        #expect(await RetainedModuleHistory.available(in: modules, disabled: [BuiltinCatalog.tasks]) == [BuiltinCatalog.tasks])
        #expect(await RetainedModuleHistory.available(in: modules, disabled: []) == [])
        #expect(active.hasUnsavedChanges)
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.removeItem(at: journal)
        #expect(await active.finishSaving())
    }

    @Test func retainedReaderHasNoWritableBindingAndSearchSelectsTheOriginalUTF16Range() throws {
        _ = NSApplication.shared
        let text = "第一行 📝\n资料"
        let match = (text as NSString).range(of: "资料")
        let host = NSHostingView(rootView: RetainedTextView(text: text, match: match))
        host.frame = NSRect(x: 0, y: 0, width: 480, height: 310)
        let panel = NSPanel(contentRect: host.frame, styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.close() }
        host.layoutSubtreeIfNeeded()
        func reader(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            for child in view.subviews {
                if let body = reader(in: child) { return body }
            }
            return nil
        }
        let body = try #require(reader(in: host))
        #expect(!body.isEditable && body.isSelectable && !body.allowsUndo)
        #expect(body.string == text)
        #expect(body.selectedRange() == match)
    }

    @Test(arguments: ["validJournal", "damagedJournal", "blockedRecovery"])
    func coldWritingModulesDoNotOpenOrCheckpointOnExitOrUpdate(_ fault: String) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        do {
            let writer = SidebarNotebook(directory: root)
            try #require(writer.updateContinuousText("已经保存"))
            _ = try #require(writer.appendTaskBlock(body: "旧待办"))
            try #require(writer.retrySave())
            try #require(writer.acceptContinuousEdit(.init(range: NSRange(location: 4, length: 0),
                replacement: "的增量"), text: "已经保存的增量") != nil)
            try #require(await writer.finishSaving())
        }
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        if fault == "damagedJournal" {
            var bytes = try Data(contentsOf: journal)
            bytes.append(Data("{damaged tail}\n".utf8))
            try bytes.write(to: journal)
        } else if fault == "blockedRecovery" {
            if fm.fileExists(atPath: recovery.path) { try fm.removeItem(at: recovery) }
            try fm.createDirectory(at: recovery, withIntermediateDirectories: false)
        }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        var config = HostConfiguration()
        config.modules = [.init(id: BuiltinCatalog.memo, enabled: false),
                          .init(id: BuiltinCatalog.tasks, enabled: false)]
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        let disabled = Set([BuiltinCatalog.memo, BuiltinCatalog.tasks])
        #expect(host.registry.preferences.filter { disabled.contains($0.id) }.allSatisfy { !$0.enabled })
        #expect(!modules.hasPendingWriting)
        // Capturing the bytes does not create NotebookPersistence or apply
        // its replay; all originals and absence of sidecars are significant.
        let filesBefore = try fm.contentsOfDirectory(atPath: root.path)
            .filter { $0.hasPrefix("sidebar-notebook.") }.sorted()
        var originals: [URL: Data] = [:]
        for name in filesBefore {
            let url = root.appendingPathComponent(name)
            var directory: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &directory), !directory.boolValue {
                originals[url] = try Data(contentsOf: url)
            }
        }
        func unchanged() throws {
            #expect(try fm.contentsOfDirectory(atPath: root.path)
                .filter { $0.hasPrefix("sidebar-notebook.") }.sorted() == filesBefore)
            for (url, bytes) in originals { #expect(try Data(contentsOf: url) == bytes) }
            #expect(!modules.hasPendingWriting)
        }
        #expect(await modules.updateRelaunchBlock() == nil)
        try unchanged()
        #expect(await modules.finishNotebookSaving())
        try unchanged()
        #expect(modules.prepareNotebookShutdown())
        try unchanged()
        #expect(await host.stopAfterSavingConfiguration())
        await modules.finishStopping(restoreWindows: false, retiringServices: false)
        try unchanged()
        // Only explicit opening may apply normal replay and activate its
        // recovery path. It still sees the complete valid prefix and task.
        let opened = modules.notebook
        #expect(opened.continuousText == "已经保存的增量")
        #expect(opened.taskRecords.map(\.body) == ["旧待办"])
        #expect(opened.hasUnsavedChanges)
        if fault == "blockedRecovery" { try fm.removeItem(at: recovery) }
        #expect(await opened.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "已经保存的增量")
    }

    @Test func aWritingModuleOpenedAfterColdUpdateAdmissionStillProtectsItsNewEdits() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        #expect(await modules.updateRelaunchBlock() == nil)
        let opened = modules.notebook
        try #require(opened.updateContinuousText("准备退出之后打开的正文"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        try fm.removeItem(at: primary)
        try fm.createDirectory(at: primary, withIntermediateDirectories: false)
        if fm.fileExists(atPath: journal.path) { try fm.removeItem(at: journal) }
        try fm.createDirectory(at: journal, withIntermediateDirectories: false)
        #expect(!opened.updateContinuousText("准备退出之后新输入的正文"))
        #expect(!modules.prepareNotebookShutdown())
        #expect(!(await modules.finishNotebookSaving()))
        #expect(opened.continuousText == "准备退出之后新输入的正文")
        try fm.removeItem(at: primary)
        try fm.removeItem(at: journal)
        #expect(await modules.finishNotebookSaving())
        #expect(modules.prepareNotebookShutdown())
        #expect(SidebarNotebook(directory: root).continuousText == "准备退出之后新输入的正文")
    }

    @Test func embeddedNotebookCanBeEnabledAndOpenedWithoutDownloadingAPackage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stable-notebook-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        var config = HostConfiguration()
        config.modules = [.init(id: BuiltinCatalog.memo, enabled: false)]
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        let switches = ModuleSwitchCoordinator()
        let management = ModuleManagementView(host: host, modules: modules, switches: switches,
            open: { _ in }, canOpen: { _ in true })
        #expect(management.disabled.contains { $0.id == BuiltinCatalog.memo })
        #expect(!management.available.contains { $0.id == BuiltinCatalog.memo })
        await switches.setEnabled(BuiltinCatalog.memo, true, host: host, modules: modules)
        #expect(switches.issues[BuiltinCatalog.memo] == nil)
        #expect(management.enabled.contains { $0.id == BuiltinCatalog.memo })
        let navigation = SettingsNavigation()
        navigation.showNotebookLibrary()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: navigation, domains: modules, placementChanged: {})
        #expect(settings.availablePages.contains(.memoArchive))
        #expect(!settings.availablePages.contains(.wordArchive))
        #expect(!settings.availablePages.contains(.desktop))
        let id = try #require(modules.notebook.ensureCurrentWritingBlock())
        #expect(modules.notebook.updateRecord(id, body: "第一段本地记事"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        if FileManager.default.fileExists(atPath: journal.path) {
            try FileManager.default.removeItem(at: journal)
        }
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        #expect(!modules.notebook.updateRecord(id, body: "保存失败时仍保留的新内容"))
        #expect(!modules.prepareNotebookShutdown())
        await switches.setEnabled(BuiltinCatalog.memo, false, host: host, modules: modules)
        #expect(management.disabled.contains { $0.id == BuiltinCatalog.memo })
        #expect(switches.issues[BuiltinCatalog.memo] == nil)
        #expect(modules.notebook.record(id)?.body == "保存失败时仍保留的新内容")
        #expect(!modules.prepareNotebookShutdown())
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.removeItem(at: journal)
        #expect(modules.prepareNotebookShutdown())
        await switches.setEnabled(BuiltinCatalog.memo, false, host: host, modules: modules)
        #expect(management.disabled.contains { $0.id == BuiltinCatalog.memo })
        #expect(SidebarNotebook(directory: root).record(id)?.body == "保存失败时仍保留的新内容")
        host.stop()
        await modules.finishStopping()
    }

    @Test func disablingEitherWritingModuleRetainsFailedDraftsAndDoesNotDisableTheOther() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("independent-writing-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.memo, enabled: true), .init(id: BuiltinCatalog.tasks, enabled: true)]
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        await host.start()
        let notebook = modules.notebook
        #expect(notebook.updateContinuousText("原文"))
        let task = try #require(notebook.appendTaskBlock(body: "原待办"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        #expect(!notebook.updateContinuousText("原文与未保存的更改"))
        let switches = ModuleSwitchCoordinator()
        await switches.setEnabled(BuiltinCatalog.tasks, false, host: host, modules: modules)
        #expect(host.registry.preferences.contains { $0.id == BuiltinCatalog.tasks && !$0.enabled })
        #expect(host.registry.preferences.contains { $0.id == BuiltinCatalog.memo && $0.enabled })
        #expect(notebook.continuousText == "原文与未保存的更改")
        #expect(!modules.prepareNotebookShutdown())
        await switches.setEnabled(BuiltinCatalog.tasks, true, host: host, modules: modules)
        #expect(notebook.updateRecord(task, body: "待办的新草稿", asynchronously: true))
        await switches.setEnabled(BuiltinCatalog.memo, false, host: host, modules: modules)
        #expect(host.registry.preferences.contains { $0.id == BuiltinCatalog.memo && !$0.enabled })
        #expect(host.registry.preferences.contains { $0.id == BuiltinCatalog.tasks && $0.enabled })
        #expect(notebook.record(task)?.body == "待办的新草稿")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.removeItem(at: journal)
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == "原文与未保存的更改")
        #expect(reopened.record(task)?.body == "待办的新草稿")
        host.stop()
        await modules.finishStopping()
    }
}
