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
        let management = ModuleManagementView(host: host, modules: modules, switches: switches, open: { _ in })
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
        #expect(management.enabled.contains { $0.id == BuiltinCatalog.memo })
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.removeItem(at: journal)
        #expect(modules.prepareNotebookShutdown())
        await switches.setEnabled(BuiltinCatalog.memo, false, host: host, modules: modules)
        #expect(management.disabled.contains { $0.id == BuiltinCatalog.memo })
        #expect(SidebarNotebook(directory: root).record(id)?.body == "保存失败时仍保留的新内容")
        host.stop()
        await modules.finishStopping()
    }
}
