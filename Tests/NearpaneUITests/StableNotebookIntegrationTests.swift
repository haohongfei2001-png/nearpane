import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct StableNotebookIntegrationTests {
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
