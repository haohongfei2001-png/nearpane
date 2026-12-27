import Foundation
import Testing
@testable import NearpaneCore

@MainActor @Suite struct ModuleWorkbenchTests {
    @Test func everyShippedModuleCanMoveAcrossTheWholePersistedOrder() throws {
        let harness = RegistryHarness()
        for manifest in BuiltinCatalog.productManifests {
            try harness.registry.register(manifest) { TrackingModule() }
        }
        // Startup restores the full catalog, regardless of board capacity.
        harness.registry.restore([])
        let enabledBefore = Dictionary(uniqueKeysWithValues: harness.registry.preferences.map { ($0.id, $0.enabled) })
        try harness.registry.move(BuiltinCatalog.lyrics, before: BuiltinCatalog.voice)
        #expect(harness.registry.preferences.map(\.id).prefix(3) == [BuiltinCatalog.lyrics, BuiltinCatalog.voice, BuiltinCatalog.screenshots])
        try harness.registry.move(BuiltinCatalog.desktop, before: BuiltinCatalog.lyrics)
        try harness.registry.move(BuiltinCatalog.clock, before: BuiltinCatalog.desktop)
        #expect(harness.registry.preferences.map(\.id).prefix(3) == [BuiltinCatalog.clock, BuiltinCatalog.desktop, BuiltinCatalog.lyrics])
        let saved = harness.registry.preferences
        harness.registry.restore(saved)
        #expect(harness.registry.preferences == saved)
        try harness.registry.move(BuiltinCatalog.voice, before: nil)
        #expect(harness.registry.preferences.last?.id == BuiltinCatalog.voice)
        try harness.registry.move(BuiltinCatalog.voice, before: BuiltinCatalog.desktop)
        #expect(harness.registry.preferences.map(\.id).prefix(3) == [BuiltinCatalog.clock, BuiltinCatalog.voice, BuiltinCatalog.desktop])
        #expect(Dictionary(uniqueKeysWithValues: harness.registry.preferences.map { ($0.id, $0.enabled) }) == enabledBefore)
        #expect(throws: RegistryError.unknownModule) { try harness.registry.move("missing", before: nil) }
    }

    @Test func legacyPinsDoNotMoveEntriesAndMenuPlacementIsDurable() async throws {
        let old = Data(#"{"id":"com.holdsnow.nearpane.memo","enabled":true,"pinned":false}"#.utf8)
        let memo = try JSONDecoder().decode(ModulePreference.self, from: old)
        #expect(!memo.inStatusMenu && !memo.pinned)
        var original = HostConfiguration()
        original.modules = [memo, .init(id: BuiltinCatalog.tasks, enabled: true)]
        let store = MemoryConfigurationStore(original)
        let host = HostSession(store: store, includeSampleModules: false, publicRelease: true)
        await host.start()
        defer { host.stop() }
        let id = BuiltinCatalog.memo
        let initial = host.registry.preferences
        #expect(DualSurfacePolicy.buttons(initial).map(\.id) == [id, BuiltinCatalog.tasks])
        #expect(await host.handle(.setInStatusMenu(id, true)) == .accepted)
        #expect(DualSurfacePolicy.buttons(host.registry.preferences).map(\.id) == [BuiltinCatalog.tasks])
        #expect(host.registry.states[id] == .resident)
        #expect(host.registry.preferences.map(\.id) == initial.map(\.id))
        #expect(await host.handle(.setEnabled(id, false)) == .accepted)
        host.stop()
        await host.start()
        #expect(!DualSurfacePolicy.enabled(host.registry.preferences).contains { $0.id == id })
        #expect(await host.handle(.setEnabled(id, true)) == .accepted)
        #expect(host.registry.preferences.first?.inStatusMenu == true)
        #expect(await host.handle(.setInStatusMenu(id, false)) == .accepted)
        #expect(host.registry.preferences == initial)
    }

    @Test func onlyUserContentCreatesLibraryDestinations() {
        let entries = BuiltinCatalog.productManifests
        #expect(entries.first { $0.id == BuiltinCatalog.voice }?.capabilities.library == .voice)
        #expect(entries.first { $0.id == BuiltinCatalog.screenshots }?.capabilities.library == .screenshots)
        #expect(entries.first { $0.id == BuiltinCatalog.lyrics }?.capabilities.library == nil)
        #expect(entries.first { $0.id == BuiltinCatalog.desktop }?.capabilities.library == nil)
        #expect(entries.allSatisfy { !$0.summary.isEmpty })
    }
}
