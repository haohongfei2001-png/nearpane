import Testing
@testable import NearpaneCore

@MainActor
struct DualSurfaceTests {
    @Test func recordingDoesNotReflowCameraOrResizeTheWorkspace() throws {
        for width in [220.0, 224, 239, 240, 256, 308] {
            for count in 2...5 {
                let ids = Array([BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                                 BuiltinCatalog.tasks, BuiltinCatalog.clock].prefix(count))
                func layout(_ module: String) -> DualSurfaceLayout {
                    .init(width: width, height: 700, enabledModuleIDs: ids, buttonCount: count,
                          activeModuleID: module, captureSessionActive: module == BuiltinCatalog.screenshots,
                          viewport: .init(width: width, height: 700))
                }
                let board = try #require(layout(BuiltinCatalog.voice).buttonBoard)
                #expect(board == layout(BuiltinCatalog.screenshots).buttonBoard)
                #expect(board.height == WorkbenchVisualPolicy.keyStripThickness)
            }
        }
    }

    @Test func oneDomainAtATimeAndRepeatedSelectionClosesIt() {
        let state = DualSurfaceSelection()
        let favorites: Set<String> = ["music", "screenshots"]
        state.toggle("music")
        #expect(state.activeModuleID == "music")
        state.toggle("notes")
        #expect(state.activeModuleID == "notes")
        state.toggle("notes")
        #expect(state.activeModuleID == nil)
    }

    @Test func automaticRevealChangesOnlyTheWorkspace() {
        let state = DualSurfaceSelection(activeModuleID: "music")
        let favorites: Set<String> = ["music", "screenshots"]
        #expect(state.presentAutomatically("files"))
        #expect(state.activeModuleID == "files")
        #expect(state.presentAutomatically("music"))
        #expect(state.activeModuleID == "music")
    }

    @Test func automaticArrivalDoesNotStealAUserSelectedDomain() {
        let state = DualSurfaceSelection()
        let favorites: Set<String> = ["music", "screenshots"]
        state.selectManually("notes")
        #expect(!state.presentAutomatically("files"))
        #expect(state.activeModuleID == "notes")
        state.closeDomain()
        #expect(state.presentAutomatically("files"))
        #expect(state.activeModuleID == "files")
    }

    @Test func usingTheCurrentAutomaticDomainProtectsItUntilTheUserClosesOrSwitchesIt() {
        let state = DualSurfaceSelection()
        let direct: Set<String> = ["files", "music"]
        #expect(state.presentAutomatically("files"))
        state.adoptCurrentDomain("music")
        #expect(!state.manuallySelected)
        state.adoptCurrentDomain("files")
        #expect(state.manuallySelected)
        #expect(!state.presentAutomatically("music"))
        #expect(state.activeModuleID == "files")
        state.toggle("files")
        #expect(state.activeModuleID == nil && !state.manuallySelected)
        #expect(state.presentAutomatically("music"))
        state.adoptCurrentDomain("files")
        #expect(!state.manuallySelected && state.activeModuleID == "music")
    }

    @Test func movingAnActiveEntryRemovesItsButtonWithoutLosingTheDomain() throws {
        let ids = ["notes", "clock", "tasks", "memo", "calendar", "report", "camera"]
        var preferences = ids.map { ModulePreference(id: $0, enabled: true, pinned: false) }
        let state = DualSurfaceSelection()
        state.selectManually("report")
        for index in preferences.indices {
            preferences[index].inStatusMenu = true
            let board = DualSurfacePolicy.buttons(preferences)
            #expect(board.map(\.id) == Array(ids.dropFirst(index + 1)))
            let available = DualSurfacePolicy.enabled(preferences).map(\.id)
            state.reconcile(availableModuleIDs: Set(available))
            #expect(state.activeModuleID == "report" && state.manuallySelected)
            let layout = DualSurfaceLayout(width: 240, height: 800,
                enabledModuleIDs: available, buttonCount: board.count, activeModuleID: state.activeModuleID)
            #expect(layout.activeModuleID == "report")
            #expect((layout.buttonBoard == nil) == board.isEmpty)
            #expect(layout.workspaceViewport?.width == 240 && layout.workspaceViewport?.height == 144)
        }
        state.toggle("clock")
        #expect(state.activeModuleID == "clock")
        state.toggle("clock")
        #expect(state.activeModuleID == nil)
    }

    @Test func disabledSelectionIsReconciledWithoutReplayingAutomaticEvents() {
        let state = DualSurfaceSelection()
        state.selectManually(BuiltinCatalog.memo)
        state.reconcile(availableModuleIDs: [BuiltinCatalog.screenshots])
        #expect(state.activeModuleID == nil && !state.manuallySelected)
        #expect(state.presentAutomatically(BuiltinCatalog.screenshots))
        state.reconcile(availableModuleIDs: [])
        #expect(state.activeModuleID == nil)
    }

    @Test func menuOnlyCameraTemporarilyUsesThreeCaptureKeysWithoutRestoringTheSelector() throws {
        for edge in SurfaceEdge.allCases {
            let width = edge.isHorizontal ? 1200.0 : 240.0
            let height = edge.isHorizontal ? 124.0 : 800.0
            for active in [false, true, false] {
                let layout = DualSurfaceLayout(width: width, height: height, enabledModuleIDs: [BuiltinCatalog.screenshots],
                    buttonCount: 0, activeModuleID: BuiltinCatalog.screenshots, captureSessionActive: active,
                    trayImageCount: 4, edge: edge, viewport: .init(width: width, height: height))
                #expect((layout.buttonBoard != nil) == active)
                #expect(layout.content.screenshots.width == 240)
                #expect(layout.content.screenshots.height == (edge.isHorizontal ? 124 : 144))
                if active {
                    let board = try #require(layout.buttonBoard)
                    #expect(board.width == (edge.isHorizontal ? 68 : 240))
                    #expect(board.height == (edge.isHorizontal ? 124 : 68))
                }
            }
        }
    }

    @Test func directEntryCapacityUsesTheDomainsAvailableOnEachSurface() {
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.calendar, BuiltinCatalog.memo,
                   BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.desktop]
        let preferences = ids.enumerated().map { ModulePreference(id: $0.element, enabled: true, pinned: $0.offset < 4) }
        #expect(DualSurfacePolicy.buttons(preferences).map(\.id) == ids)
        #expect(DualSurfacePolicy.buttons(preferences, fullscreen: true).map(\.id) == Array(ids.prefix(5)))
        #expect(DualSurfacePolicy.buttons(preferences, content: .toolsOnly).map(\.id) == Array(ids.prefix(5)))
    }

    @Test func playingContentNeverCompetesForButtonsOrPins() {
        let tools = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.screenshots, BuiltinCatalog.clock]
        let saved = ([BuiltinCatalog.lyrics, BuiltinCatalog.files] + tools).map {
            ModulePreference(id: $0, enabled: true, pinned: true)
        }
        #expect(DualSurfacePolicy.buttons(saved).map(\.id) == tools)
    }

    @Test func upgradeRetainsPreferencesWithoutReactivatingTheRetiredFileBoard() async {
        let ids = [BuiltinCatalog.tasks, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                   BuiltinCatalog.files, BuiltinCatalog.lyrics]
        var configuration = HostConfiguration()
        configuration.modules = ids.map { .init(id: $0, enabled: true, pinned: $0 != BuiltinCatalog.tasks) }
        let store = MemoryConfigurationStore(configuration)
        for _ in 0..<2 {
            let host = HostSession(store: store, includeSampleModules: false,
                coreFactories: [BuiltinCatalog.lyrics: { SampleModule(message: "") }], publicRelease: true)
            await host.start()
            #expect(host.registry.preferences == configuration.modules.filter { $0.id != BuiltinCatalog.files })
            #expect(store.value.modules == configuration.modules)
            host.stop()
        }
    }

    @Test func retiredWorkspaceNeverFallsBackToASampleCard() {
        let retired = DualSurfaceLayout(width: 240, height: 720,
            enabledModuleIDs: [BuiltinCatalog.files], buttonCount: 1,
            activeModuleID: BuiltinCatalog.files, fileRows: 2, fileFeedbackHeight: 40)
        #expect(retired.buttonBoard == nil && retired.activeModuleID == nil)
        #expect(retired.width == 0 && retired.height == 0)
        let direct = LayoutComposer.compose(width: 240, height: 720, pinnedCount: 0,
            expanded: false, settings: .init(), content: .toolsOnly, fileRows: 2,
            toolOrder: [BuiltinCatalog.files])
        #expect(direct.frame(for: BuiltinCatalog.files) == nil)
    }

    @Test func automaticPlaybackDoesNotReserveAnInvisibleButtonOrGap() throws {
        for edge in SurfaceEdge.allCases {
            let width = edge.isHorizontal ? 960.0 : 240.0
            let height = edge.isHorizontal ? 192.0 : 760.0
            let layout = DualSurfaceLayout(width: width, height: height, enabledModuleIDs: [],
                buttonCount: 0, activeModuleID: BuiltinCatalog.lyrics, lyricsHeight: 192,
                edge: edge, viewport: .init(width: width, height: height))
            let song = try #require(layout.content.frame(for: BuiltinCatalog.lyrics))
            #expect(layout.buttonBoard == nil)
            #expect(song.x == 0 && song.y == 0)
            #expect(song.width == layout.width && song.height == layout.height)
        }
        let idle = DualSurfaceLayout(width: 240, height: 760, enabledModuleIDs: [],
            buttonCount: 0, activeModuleID: BuiltinCatalog.lyrics, lyricsHeight: 0)
        #expect(idle.activeModuleID == nil && idle.height == 0)
    }

    @Test func restoringDefaultOrderPreservesEnabledAndFavoriteChoices() async {
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        let defaults = host.registry.preferences
        guard let first = defaults.first, let last = defaults.last else {
            Issue.record("Expected the host to register its built-in modules")
            return
        }
        #expect(await host.moveModule(last.id, before: first.id))
        let beforeRestore = host.registry.preferences
        #expect(beforeRestore.first?.id == last.id)
        let stateByID = Dictionary(uniqueKeysWithValues: beforeRestore.map { ($0.id, $0) })
        #expect(await host.restoreDefaultModuleOrder())
        #expect(host.registry.preferences.map(\.id) == defaults.map(\.id))
        for preference in host.registry.preferences {
            let old = stateByID[preference.id]
            #expect(preference.enabled == old?.enabled)
            #expect(preference.pinned == old?.pinned)
        }
        let restarted = HostSession(store: store, includeSampleModules: false)
        await restarted.start()
        defer { restarted.stop() }
        #expect(restarted.registry.preferences == host.registry.preferences)
    }

    @Test func disabledPinnedModulesDoNotAppearAsButtons() {
        let preferences = [
            ModulePreference(id: "music", enabled: true, pinned: true),
            ModulePreference(id: "notes", enabled: false, pinned: true),
            ModulePreference(id: "files", enabled: true, pinned: false)
        ]
        #expect(DualSurfacePolicy.buttons(preferences).map(\.id) == ["music", "files"])
        #expect(DualSurfacePolicy.enabled(preferences).map(\.id) == ["music", "files"])
    }

    @Test func menuMovePersistsOnceAndKeepsAllModuleInstances() async throws {
        var configuration = HostConfiguration()
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.desktop,
                   BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock]
        configuration.modules = ids.enumerated().map {
            .init(id: $0.element, enabled: true, pinned: $0.offset < 4)
        }
        let store = EntryStore(configuration)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        let before = host.registry.preferences
        let instances = host.bus.moduleSnapshots.mapValues(\.instanceID)
        let states = host.registry.states
        let writes = store.writes
        #expect(await host.handle(.setInStatusMenu(BuiltinCatalog.tasks, true)) == .accepted)
        #expect(store.writes == writes + 1)
        #expect(host.registry.preferences.map(\.id) == before.map(\.id))
        #expect(host.registry.preferences.map(\.enabled) == before.map(\.enabled))
        #expect(!DualSurfacePolicy.buttons(host.registry.preferences).contains { $0.id == BuiltinCatalog.tasks })
        #expect(DualSurfacePolicy.buttons(host.registry.preferences).contains { $0.id == BuiltinCatalog.memo })
        #expect(host.bus.moduleSnapshots.mapValues(\.instanceID) == instances)
        #expect(host.registry.states == states)
        let restarted = HostSession(store: store, includeSampleModules: false)
        await restarted.start()
        defer { restarted.stop() }
        #expect(restarted.registry.preferences == host.registry.preferences)

        let durable = store.value
        store.failNext = true
        #expect(await host.handle(.setInStatusMenu(BuiltinCatalog.clock, true)) == .rejected(.configurationWriteFailed))
        #expect(host.configurationSaveFailed && store.value == durable)
        #expect(await host.handle(.setInStatusMenu(BuiltinCatalog.clock, true)) == .accepted)
        #expect(!host.configurationSaveFailed)
        #expect(store.value.modules == host.registry.preferences)
    }

    @Test func displayEligibilityFiltersBothButtonsAndSelectedDomain() {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.desktop]
        let preferences = ids.map { ModulePreference(id: $0, enabled: true) }
        #expect(DualSurfacePolicy.enabled(preferences, content: .toolsOnly).map(\.id) == Array(ids.prefix(3)))
        #expect(DualSurfacePolicy.buttons(preferences, content: .spacesOnly).map(\.id) == [BuiltinCatalog.desktop])
        #expect(DualSurfacePolicy.enabled(preferences, content: .hidden).isEmpty)
        #expect(DualSurfacePolicy.enabled(preferences, fullscreen: true).map(\.id) == Array(ids.prefix(3)))
        let layout = DualSurfaceLayout(width: 240, height: 800, content: .toolsOnly,
            enabledModuleIDs: ids, buttonCount: 4, activeModuleID: BuiltinCatalog.desktop)
        #expect(layout.activeModuleID == nil && layout.content.frame(for: BuiltinCatalog.desktop) == nil)
        #expect(layout.content.contentHeight == 68)
    }

    @Test func legacyPinFlagsNeverImplicitlyMoveEntriesToTheStatusMenu() {
        for count in 1...16 {
            let prefs = (0..<count).map { ModulePreference(id: String($0), enabled: true, pinned: $0 < 4) }
            #expect(DualSurfacePolicy.buttons(prefs) == prefs)
            #expect(prefs.allSatisfy { !$0.inStatusMenu })
        }
    }
}

@MainActor private final class EntryStore: ConfigurationStore {
    var value: HostConfiguration
    var writes = 0
    var failNext = false
    init(_ value: HostConfiguration) { self.value = value }
    func load() async throws -> HostConfiguration { value }
    func save(_ configuration: HostConfiguration) async throws {
        writes += 1
        if failNext { failNext = false; throw ConfigurationError.invalid }
        value = try configuration.validated()
    }
}
