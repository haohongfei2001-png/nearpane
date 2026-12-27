import Testing
@testable import NearpaneCore

@MainActor struct PublicReleasePresetTests {
    @Test func freshProfileStartsVoiceRuntimeAndRespectsExplicitDisable() async {
        let store = MemoryConfigurationStore()
        let voice = PublicPresetModule()
        let host = HostSession(store: store, includeSampleModules: false,
            coreFactories: [BuiltinCatalog.voice: { voice }], publicRelease: true,
            moduleMayStart: { _ in false })
        await host.start()
        #expect(voice.starts == 1)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.voice, true)) == .accepted)
        #expect(voice.starts == 1)
        host.stop()
        await host.start()
        #expect(voice.starts == 2)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.voice, false)) == .accepted)
        host.stop()
        await host.start()
        #expect(voice.starts == 2)
        host.stop()
    }

    @Test func freshProfileHasFourToolsAndAutomaticMusic() async {
        let store = MemoryConfigurationStore()
        let music = PublicPresetModule(), tray = PublicPresetModule(), notebook = PublicPresetModule()
        let unreleased = PublicPresetModule()
        var unreleasedFactories = 0
        var installationChecks: [String] = []
        let host = HostSession(store: store, includeSampleModules: false, coreFactories: [
            BuiltinCatalog.lyrics: { music },
            BuiltinCatalog.screenshots: { tray },
            BuiltinCatalog.memo: { notebook },
            BuiltinCatalog.tasks: { PublicPresetModule() },
            BuiltinCatalog.voice: { PublicPresetModule() },
            BuiltinCatalog.spaceManagement: { unreleasedFactories += 1; return unreleased },
            BuiltinCatalog.desktop: { unreleasedFactories += 1; return unreleased }
        ], publicRelease: true, moduleMayStart: { id in
            installationChecks.append(id)
            return true
        })
        await host.start()
        #expect(Set(host.registry.manifests.map(\.id)) == PublicReleasePreset.hostModuleIDs)
        #expect(PublicReleasePreset.moduleIDs == Set([BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]))
        #expect(music.starts == 1 && tray.starts == 1 && notebook.starts == 1 && unreleasedFactories == 0)
        #expect(host.registry.states[BuiltinCatalog.voice] == .resident && host.registry.states[BuiltinCatalog.tasks] == .resident)
        let entries = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice, BuiltinCatalog.screenshots]
        #expect(store.value.modules.map(\.id) == entries + [BuiltinCatalog.lyrics, BuiltinCatalog.spaceManagement])
        #expect(DualSurfacePolicy.enabled(host.registry.preferences).map(\.id) == entries + [BuiltinCatalog.lyrics])
        #expect(DualSurfacePolicy.buttons(host.registry.preferences).map(\.id) == entries)
        #expect(installationChecks == [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics])
        #expect(host.permissions.requests.isEmpty)
        #expect(await host.handle(.setInStatusMenu(BuiltinCatalog.lyrics, true)) == .rejected(.unsupported))
        #expect(await host.handle(.setEnabled(BuiltinCatalog.lyrics, false)) == .accepted)
        host.stop()
        await host.start()
        #expect(music.starts == 1 && notebook.starts == 2)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.lyrics }?.enabled == false)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.memo }?.enabled == true)
        #expect(unreleasedFactories == 0)
        host.stop()
    }

    @Test func firstRunOrderDoesNotMoveAnExistingUsersToolsOrChangeTheirChoices() async {
        var configuration = HostConfiguration()
        configuration.modules = [
            .init(id: BuiltinCatalog.lyrics, enabled: true, pinned: true),
            .init(id: BuiltinCatalog.tasks, enabled: true, pinned: false),
            .init(id: BuiltinCatalog.memo, enabled: false, pinned: true),
            .init(id: BuiltinCatalog.files, enabled: true, pinned: false),
            .init(id: BuiltinCatalog.screenshots, enabled: false, pinned: false)
        ]
        let store = MemoryConfigurationStore(configuration)
        let host = HostSession(store: store, includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { PublicPresetModule() }], publicRelease: true)
        await host.start()
        defer { host.stop() }
        #expect(host.registry.preferences == configuration.modules.filter { $0.id != BuiltinCatalog.files })
        #expect(host.registry.states[BuiltinCatalog.files] == nil)
        #expect(!host.registry.manifests.contains { $0.id == BuiltinCatalog.files })
        #expect(store.value.modules == configuration.modules)
    }

    @Test func installedGateIsCheckedBeforeAnyRuntimeIsConstructed() async {
        var available = false
        var constructions = 0
        let music = PublicPresetModule(), notebook = PublicPresetModule()
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [
                BuiltinCatalog.lyrics: { constructions += 1; return music },
                BuiltinCatalog.memo: { notebook }
            ], publicRelease: true, moduleMayStart: { _ in available })
        await host.start()
        #expect(constructions == 0 && music.starts == 0 && notebook.starts == 1)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.lyrics }?.enabled == true)
        #expect(host.registry.states[BuiltinCatalog.lyrics] == .degraded)
        available = true
        #expect(await host.handle(.setEnabled(BuiltinCatalog.lyrics, true)) == .accepted)
        #expect(constructions == 1 && music.starts == 1 && notebook.starts == 1)
        host.stop()
    }

    @Test func upgradeKeepsRetiredAndFutureModulePreferencesWithoutStartingThem() async {
        var configuration = HostConfiguration()
        let hidden = ModulePreference(id: BuiltinCatalog.voice, enabled: true, pinned: false)
        let future = ModulePreference(id: "com.holdsnow.nearpane.future", enabled: true, pinned: false)
        configuration.modules = [hidden, .init(id: BuiltinCatalog.lyrics, enabled: false), future,
                                 .init(id: BuiltinCatalog.screenshots, enabled: true)]
        let store = MemoryConfigurationStore(configuration)
        let music = PublicPresetModule(), tray = PublicPresetModule(), notebook = PublicPresetModule()
        let host = HostSession(store: store, includeSampleModules: false,
            coreFactories: [
                BuiltinCatalog.lyrics: { music },
                BuiltinCatalog.screenshots: { tray },
                BuiltinCatalog.memo: { notebook }
            ], publicRelease: true)
        await host.start()
        #expect(music.starts == 0 && tray.starts == 1 && notebook.starts == 0)
        #expect(host.registry.states[BuiltinCatalog.voice] == nil)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.screenshots, false)) == .accepted)
        #expect(store.value.modules[0] == hidden && store.value.modules[2] == future)
        #expect(store.value.modules.first { $0.id == BuiltinCatalog.lyrics }?.enabled == false)
        host.stop()
    }

    @Test func olderProfileWithoutMusicOrNotebookDoesNotAcquireThemOnUpgrade() async {
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.screenshots, enabled: false)]
        let music = PublicPresetModule(), notebook = PublicPresetModule()
        let host = HostSession(store: MemoryConfigurationStore(configuration), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { music }, BuiltinCatalog.memo: { notebook }],
            publicRelease: true)
        await host.start()
        #expect(music.starts == 0 && notebook.starts == 0)
        #expect(host.registry.preferences.allSatisfy { !$0.enabled })
        host.stop()
    }
}

@MainActor private final class PublicPresetModule: HostModule {
    var starts = 0
    func start() throws { starts += 1 }
    func stop() {}
    func suspend() {}
    func resume() throws {}
    func perform(_ action: ModuleAction) throws {}
    func snapshot() throws -> ModuleProjection { .init(message: "lifecycle-only test") }
}
