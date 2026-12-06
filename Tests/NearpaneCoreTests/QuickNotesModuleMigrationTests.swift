import Foundation
import Testing
@testable import NearpaneCore

@MainActor struct QuickNotesModuleMigrationTests {
    @Test func independentPreferencesAndOrderAreNeverCombined() {
        let saved = [ModulePreference(id: BuiltinCatalog.tasks, enabled: true, pinned: false),
            .init(id: "future.module", enabled: false, pinned: false),
            .init(id: BuiltinCatalog.memo, enabled: false),
            .init(id: BuiltinCatalog.files, enabled: true)]
        #expect(QuickNotesModuleMigration.merge(saved) == saved)
        #expect(QuickNotesModuleMigration.merge(QuickNotesModuleMigration.merge(saved)) == saved)
    }

    @Test func freshInstallationKeepsNotebookEnabledAndNewBoardsOptional() async {
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false)
        await host.start()
        #expect(host.registry.states[BuiltinCatalog.memo] == .resident)
        #expect(host.registry.states[BuiltinCatalog.tasks] == .disabled)
        #expect(host.registry.states[BuiltinCatalog.files] == .disabled)
        #expect(host.registry.preferences.map(\.id) == [BuiltinCatalog.voice, BuiltinCatalog.screenshots,
            BuiltinCatalog.files, BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.desktop])
        host.stop()
    }

    @Test func upgradingCombinedNotebookDoesNotEnableTheNewBoards() async {
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.memo, enabled: true),
                                 .init(id: BuiltinCatalog.screenshots, enabled: false)]
        let host = HostSession(store: MemoryConfigurationStore(configuration), includeSampleModules: false)
        await host.start()
        #expect(host.registry.preferences.prefix(2) == configuration.modules.prefix(2))
        #expect(host.registry.states[BuiltinCatalog.memo] == .resident)
        #expect(host.registry.states[BuiltinCatalog.tasks] == .disabled)
        #expect(host.registry.states[BuiltinCatalog.files] == .disabled)
        host.stop()
    }

    @Test func disablingAndReorderingOneBoardPreservesTheOtherAcrossRestart() async {
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.tasks, enabled: true),
                                 .init(id: BuiltinCatalog.memo, enabled: false),
                                 .init(id: BuiltinCatalog.files, enabled: true),
                                 .init(id: BuiltinCatalog.screenshots, enabled: false)]
        let store = MemoryConfigurationStore(configuration)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        #expect(host.registry.states[BuiltinCatalog.tasks] == .resident)
        #expect(host.registry.states[BuiltinCatalog.memo] == .disabled)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.memo, true)) == .accepted)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.tasks, false)) == .accepted)
        #expect(host.registry.states[BuiltinCatalog.memo] == .resident)
        #expect(host.registry.states[BuiltinCatalog.files] == .resident)
        #expect(host.registry.states[BuiltinCatalog.screenshots] == .disabled)
        host.stop()
        await host.start()
        #expect(host.registry.states[BuiltinCatalog.memo] == .resident)
        #expect(host.registry.states[BuiltinCatalog.tasks] == .disabled)
        #expect(host.registry.preferences.prefix(4).map(\.id) == configuration.modules.map(\.id))
        host.stop()
    }

    @Test func allFourBoardsHaveIndependentLibraryDestinationsAndGeometry() throws {
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.files, BuiltinCatalog.memo, BuiltinCatalog.tasks]
        #expect(FullscreenToolKind(moduleID: BuiltinCatalog.files) == .files)
        #expect(FullscreenToolKind(moduleID: BuiltinCatalog.tasks) == .tasks)
        let libraries = BuiltinCatalog.manifests.filter { ids.contains($0.id) }.compactMap { $0.capabilities.library }
        #expect(Set(libraries.map(\.rawValue)) == Set(["screenshots", "files", "notes", "tasks"]))
        for edge in SurfaceEdge.allCases {
            let layout = LayoutComposer.compose(width: edge.isHorizontal ? 1200 : 240,
                height: edge.isHorizontal ? 200 : 1200, pinnedCount: 0, expanded: false,
                content: .toolsOnly, voiceEnabled: false, toolOrder: ids, edge: edge, spaceCount: 0)
            let frames = try ids.map { try #require(layout.frame(for: $0)) }
            #expect(Set(frames.map { edge.isHorizontal ? $0.x : $0.y }).count == 4)
        }
    }
    @Test func oneFileRowKeepsFullCellsAndDoesNotResizeScreenshotBoard() throws {
        let layout = LayoutComposer.compose(width: 240, height: 1000, pinnedCount: 0, expanded: false,
            content: .toolsOnly, voiceEnabled: false, trayRows: 0, fileRows: 1,
            toolOrder: [BuiltinCatalog.screenshots, BuiltinCatalog.files], spaceCount: 0)
        #expect(layout.screenshots.height == 52)
        #expect(layout.frame(for: BuiltinCatalog.files)?.height == 76)
    }

}
