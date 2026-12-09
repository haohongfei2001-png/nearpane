import Testing
@testable import NearpaneCore

@MainActor struct PublicReleasePresetTests {
    @Test func predecessorKeepsItsExactChoicesAndAppendsTheNewDisabledSpacesModuleOnce() {
        let previous = [
            ModulePreference(id: BuiltinCatalog.screenshots, enabled: false, pinned: false),
            ModulePreference(id: "remembered-unavailable-module", enabled: false),
            ModulePreference(id: BuiltinCatalog.lyrics, enabled: true)
        ]
        let spaces = ModulePreference(id: BuiltinCatalog.desktop, enabled: false)
        let registered = [spaces, previous[2], previous[0]]
        let saved = PublicReleasePreset.persistedModules(previous, registered: registered)
        #expect(saved == previous + [spaces])
        #expect(PublicReleasePreset.persistedModules(saved, registered: registered) == saved)
        #expect(PublicReleasePreset.persistedModules(previous, registered: Array(registered.dropFirst())) == previous)
        #expect(PublicReleasePreset.persistedModules([], registered: registered) == registered)
    }

    @Test(arguments: [false, true])
    func freshProfileStartsEmbeddedNotebookAndPreinstalledMusicOnly(_ workspaceRequested: Bool) async {
        let store = MemoryConfigurationStore()
        let music = PublicPresetModule(), tray = PublicPresetModule(), notebook = PublicPresetModule()
        let files = PublicPresetModule(), tasks = PublicPresetModule()
        let unreleased = PublicPresetModule()
        var unreleasedFactories = 0
        let host = HostSession(store: store, includeSampleModules: false, coreFactories: [
            BuiltinCatalog.lyrics: { music },
            BuiltinCatalog.screenshots: { tray },
            BuiltinCatalog.memo: { notebook },
            BuiltinCatalog.files: { files },
            BuiltinCatalog.tasks: { tasks },
            BuiltinCatalog.voice: { unreleasedFactories += 1; return unreleased },
            BuiltinCatalog.desktop: { unreleasedFactories += 1; return unreleased }
        ], publicRelease: true, independentWorkspace: workspaceRequested,
            moduleMayStart: { $0 != BuiltinCatalog.screenshots })
        await host.start()
        #expect(Set(host.registry.manifests.map(\.id)) == PublicReleasePreset.hostModuleIDs)
        #expect(PublicReleasePreset.moduleIDs == Set([BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]))
        #expect(Set(host.registry.preferences.filter(\.enabled).map(\.id)) == PublicReleasePreset.initiallyEnabled)
        #expect(music.starts == 1 && tray.starts == 0 && notebook.starts == 1 && unreleasedFactories == 0)
        #expect(files.starts == 0 && tasks.starts == 0)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.lyrics, false)) == .accepted)
        host.stop()
        await host.start()
        #expect(music.starts == 1 && notebook.starts == 2)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.lyrics }?.enabled == false)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.memo }?.enabled == true)
        #expect(unreleasedFactories == 0)
        #expect(files.starts == 0 && tasks.starts == 0)
        host.stop()
    }

    @Test func freshIndependentWorkspaceStartsOnlyTheApprovedR4ModulesAndRemembersChoices() async {
        let store = MemoryConfigurationStore()
        let music = PublicPresetModule(), tray = PublicPresetModule(), spaces = PublicPresetModule()
        let notebook = PublicPresetModule()
        let files = PublicPresetModule(), tasks = PublicPresetModule()
        let unreleased = PublicPresetModule()
        var unreleasedFactories = 0
        let host = HostSession(store: store, includeSampleModules: false, coreFactories: [
            BuiltinCatalog.lyrics: { music }, BuiltinCatalog.screenshots: { tray }, BuiltinCatalog.desktop: { spaces },
            BuiltinCatalog.voice: { unreleasedFactories += 1; return unreleased },
            BuiltinCatalog.memo: { notebook }, BuiltinCatalog.files: { files }, BuiltinCatalog.tasks: { tasks }
        ], independentWorkspace: true)
        await host.start()
        let defaults: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots, BuiltinCatalog.desktop, BuiltinCatalog.memo]
        let registered = defaults.union([BuiltinCatalog.files, BuiltinCatalog.tasks])
        #expect(!host.isPublicRelease)
        #expect(Set(host.registry.manifests.map(\.id)) == registered)
        #expect(Set(store.value.modules.filter(\.enabled).map(\.id)) == defaults)
        #expect(music.starts == 1 && tray.starts == 1 && spaces.starts == 1 && notebook.starts == 1 && unreleasedFactories == 0)
        #expect(files.starts == 0 && tasks.starts == 0)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.lyrics, false)) == .accepted)
        host.stop()
        await host.start()
        #expect(music.starts == 1 && tray.starts == 2 && spaces.starts == 2 && notebook.starts == 2 && unreleasedFactories == 0)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.lyrics }?.enabled == false)
        #expect(files.starts == 0 && tasks.starts == 0)
        host.stop()
    }

    @Test func independentWorkspaceKeepsLegacyPreferencesWithoutStartingUnreleasedModules() async {
        var configuration = HostConfiguration()
        let voice = ModulePreference(id: BuiltinCatalog.voice, enabled: true, pinned: false)
        let notes = ModulePreference(id: BuiltinCatalog.memo, enabled: true)
        let future = ModulePreference(id: "com.holdsnow.nearpane.future", enabled: true, pinned: false)
        configuration.modules = [voice, .init(id: BuiltinCatalog.lyrics, enabled: false), notes, future,
                                 .init(id: BuiltinCatalog.screenshots, enabled: true),
                                 .init(id: BuiltinCatalog.desktop, enabled: true)]
        let store = MemoryConfigurationStore(configuration)
        let music = PublicPresetModule(), tray = PublicPresetModule(), spaces = PublicPresetModule()
        let notebook = PublicPresetModule()
        let unreleased = PublicPresetModule()
        var unreleasedFactories = 0
        let host = HostSession(store: store, includeSampleModules: false, coreFactories: [
            BuiltinCatalog.lyrics: { music }, BuiltinCatalog.screenshots: { tray }, BuiltinCatalog.desktop: { spaces },
            BuiltinCatalog.voice: { unreleasedFactories += 1; return unreleased },
            BuiltinCatalog.memo: { notebook }
        ], independentWorkspace: true)
        await host.start()
        #expect(music.starts == 0 && tray.starts == 1 && spaces.starts == 1 && notebook.starts == 1 && unreleasedFactories == 0)
        #expect(host.registry.states[BuiltinCatalog.voice] == nil && host.registry.states[BuiltinCatalog.memo] != nil)
        #expect(store.value.modules == configuration.modules)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.screenshots, false)) == .accepted)
        #expect(store.value.modules[0] == voice && store.value.modules[2] == notes && store.value.modules[3] == future)
        #expect(store.value.modules.first { $0.id == BuiltinCatalog.lyrics }?.enabled == false)
        #expect(store.value.modules.first { $0.id == BuiltinCatalog.desktop }?.enabled == true)
        host.stop()
    }

    @Test(arguments: [false, true])
    func installedGateIsCheckedBeforeDownloadableRuntimesAndNeverAppliedToEmbeddedBoards(_ independentWorkspace: Bool) async {
        var available = false
        var constructions = 0
        let music = PublicPresetModule(), notebook = PublicPresetModule()
        let files = PublicPresetModule(), tasks = PublicPresetModule()
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false,
            coreFactories: [
                BuiltinCatalog.lyrics: { constructions += 1; return music },
                BuiltinCatalog.memo: { notebook }, BuiltinCatalog.files: { files }, BuiltinCatalog.tasks: { tasks }
            ], publicRelease: !independentWorkspace, independentWorkspace: independentWorkspace,
            moduleMayStart: { _ in available })
        await host.start()
        #expect(constructions == 0 && music.starts == 0 && notebook.starts == 1)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.lyrics }?.enabled == true)
        #expect(host.registry.states[BuiltinCatalog.lyrics] == .degraded)
        #expect(files.starts == 0 && tasks.starts == 0)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.files, true)) == .accepted)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.tasks, true)) == .accepted)
        #expect(files.starts == 1 && tasks.starts == 1 && notebook.starts == 1 && constructions == 0)
        #expect(await host.handle(.setEnabled(BuiltinCatalog.files, false)) == .accepted)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.tasks }?.enabled == true)
        #expect(host.registry.preferences.first { $0.id == BuiltinCatalog.memo }?.enabled == true)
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

    @Test(arguments: [false, true])
    func olderProfileWithoutMusicOrNotebookDoesNotAcquireThemOnUpgrade(_ independentWorkspace: Bool) async {
        var configuration = HostConfiguration()
        configuration.modules = [.init(id: BuiltinCatalog.screenshots, enabled: false)]
        let music = PublicPresetModule(), notebook = PublicPresetModule()
        let host = HostSession(store: MemoryConfigurationStore(configuration), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { music }, BuiltinCatalog.memo: { notebook }],
            publicRelease: !independentWorkspace, independentWorkspace: independentWorkspace)
        await host.start()
        #expect(music.starts == 0 && notebook.starts == 0)
        #expect(host.registry.preferences.allSatisfy { !$0.enabled })
        host.stop()
    }

    @Test func downloadableAndEmbeddedModulesKeepTheirReleaseBoundaries() {
        let published: Set<String> = [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
        let r4 = published.union([BuiltinCatalog.desktop])
        let embedded: Set<String> = [BuiltinCatalog.memo, BuiltinCatalog.files, BuiltinCatalog.tasks]
        #expect(PublicReleasePreset.moduleIDs(for: 120) == published)
        #expect(PublicReleasePreset.moduleIDs(for: PublicReleasePreset.currentBuild) == published)
        #expect(PublicReleasePreset.moduleIDs(for: PublicReleasePreset.r4Build) == r4)
        #expect(PublicReleasePreset.hostModuleIDs(for: PublicReleasePreset.currentBuild) == published.union(embedded))
        #expect(PublicReleasePreset.hostModuleIDs(for: PublicReleasePreset.r4Build) == r4.union(embedded))
        #expect(PublicReleasePreset.initiallyEnabled == [BuiltinCatalog.lyrics, BuiltinCatalog.memo])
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
