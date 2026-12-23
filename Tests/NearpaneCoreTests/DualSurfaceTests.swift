import Testing
@testable import NearpaneCore

@MainActor
struct DualSurfaceTests {
    @Test func recordingDoesNotReflowCameraOrResizeTheWorkspace() throws {
        for width in [220.0, 224, 239, 240, 256, 308] {
            for count in 2...5 {
                let ids = Array([BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                                 BuiltinCatalog.tasks, BuiltinCatalog.clock].prefix(count))
                for column in [false, true] {
                    let length: Double? = column ? width : nil
                    let idle = WorkbenchButtonGrid(count: count, horizontal: false, thickness: column ? 68 : width,
                                                   transposedLength: length)
                    #expect(idle.frames.count == count)
                    for camera in 0..<count {
                        let cover = WorkbenchButtonGrid(count: count, horizontal: false, thickness: column ? 68 : width,
                            captureIndex: camera, transposedLength: length)
                        let slot = try #require(cover.captureSlot)
                        #expect(cover.frames[slot] == idle.frames[camera])
                        #expect(cover.captureSlots(reserving: count >= 4 ? (camera + 1) % count : nil).count == 3)
                    }
                }
                func layout(_ module: String) -> DualSurfaceLayout {
                    .init(width: width, height: 700, enabledModuleIDs: ids, favoriteButtonCount: count,
                          activeModuleID: module, captureSessionActive: module == BuiltinCatalog.screenshots,
                          viewport: .init(width: width, height: 700))
                }
                let board = try #require(layout(BuiltinCatalog.voice).buttonBoard)
                #expect(board == layout(BuiltinCatalog.screenshots).buttonBoard)
                if count <= 3 { #expect(board.height == WorkbenchVisualPolicy.keyStripThickness) }
            }
        }
    }

    @Test func oneDomainAtATimeAndRepeatedSelectionClosesIt() {
        let state = DualSurfaceSelection()
        let favorites: Set<String> = ["music", "screenshots"]
        state.toggle("music", favoriteIDs: favorites)
        #expect(state.activeModuleID == "music")
        #expect(!state.overflowExpanded)
        state.toggle("notes", favoriteIDs: favorites)
        #expect(state.activeModuleID == "notes")
        #expect(state.overflowExpanded)
        state.toggle("notes", favoriteIDs: favorites)
        #expect(state.activeModuleID == nil)
        #expect(state.overflowExpanded)
    }

    @Test func automaticRevealExpandsMoreWithoutChangingModuleLifecycle() {
        let state = DualSurfaceSelection(activeModuleID: "music")
        let favorites: Set<String> = ["music", "screenshots"]
        #expect(state.presentAutomatically("files", favoriteIDs: favorites))
        #expect(state.activeModuleID == "files")
        #expect(state.overflowExpanded)
        #expect(state.presentAutomatically("music", favoriteIDs: favorites))
        #expect(state.activeModuleID == "music")
        #expect(state.overflowExpanded)
    }

    @Test func automaticArrivalDoesNotStealAUserSelectedDomain() {
        let state = DualSurfaceSelection()
        let favorites: Set<String> = ["music", "screenshots"]
        state.selectManually("notes", favoriteIDs: favorites)
        #expect(!state.presentAutomatically("files", favoriteIDs: favorites))
        #expect(state.activeModuleID == "notes")
        state.closeDomain()
        #expect(state.presentAutomatically("files", favoriteIDs: favorites))
        #expect(state.activeModuleID == "files")
    }

    @Test func usingTheCurrentAutomaticDomainProtectsItUntilTheUserClosesOrSwitchesIt() {
        let state = DualSurfaceSelection()
        let direct: Set<String> = ["files", "music"]
        #expect(state.presentAutomatically("files", favoriteIDs: direct))
        state.adoptCurrentDomain("music")
        #expect(!state.manuallySelected)
        state.adoptCurrentDomain("files")
        #expect(state.manuallySelected && !state.overflowExpanded)
        #expect(!state.presentAutomatically("music", favoriteIDs: direct))
        #expect(state.activeModuleID == "files")
        state.toggle("files", favoriteIDs: direct)
        #expect(state.activeModuleID == nil && !state.manuallySelected)
        #expect(state.presentAutomatically("music", favoriteIDs: direct))
        state.adoptCurrentDomain("files")
        #expect(!state.manuallySelected && state.activeModuleID == "music")
    }

    @Test func choosingMoreKeepsTheCurrentDomainVisibleUntilItsDirectRepeatClosesIt() {
        let preferences = ["music", "screenshots", "files", "notes", "clock", "voice"].enumerated().map {
            ModulePreference(id: $0.element, enabled: true, pinned: $0.offset < 4)
        }
        let favorites = DualSurfacePolicy.favorites(preferences)
        let favoriteIDs = Set(favorites.map(\.id))
        let state = DualSurfaceSelection()
        state.toggleOverflow()
        state.toggle("clock", favoriteIDs: favoriteIDs)
        state.collapseOverflow()
        #expect(!state.overflowExpanded && state.manuallySelected)
        #expect(DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID) == "clock")
        #expect(DualSurfacePolicy.favorites(preferences) == favorites)

        // The current button performs the same direct repeat as any favorite;
        // users do not have to reopen More to find and close their active domain.
        state.toggle("clock", favoriteIDs: favoriteIDs)
        #expect(state.activeModuleID == nil && !state.overflowExpanded)
        #expect(DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID) == nil)
        state.toggle("music", favoriteIDs: favoriteIDs)
        #expect(DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID) == nil)
    }

    @Test func automaticArrivalAndPreferenceChangesDoNotLeaveADuplicateOrStaleCurrentButton() {
        var preferences = [ModulePreference(id: "notes", enabled: true, pinned: true),
                           ModulePreference(id: "music", enabled: true, pinned: false)]
            + ["screenshots", "files", "tasks", "clock"].map {
                ModulePreference(id: $0, enabled: true, pinned: false)
            }
        let state = DualSurfaceSelection()
        #expect(state.presentAutomatically("music", favoriteIDs: ["notes"]))
        state.selectManually("music", favoriteIDs: ["notes"])
        state.collapseOverflow()
        #expect(state.activeModuleID == "music" && state.manuallySelected)
        #expect(DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID) == "music")
        preferences[1].pinned = true
        #expect(DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID) == nil)
        preferences[1].pinned = false
        preferences[1].enabled = false
        #expect(DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID) == nil)
        state.reconcile(availableModuleIDs: ["notes"])
        #expect(state.activeModuleID == nil)
    }

    @Test func currentOverflowButtonGetsItsOwnCellOnEveryEdgeWithoutMovingTheDomainWhenMoreOpens() throws {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                   BuiltinCatalog.clock, BuiltinCatalog.calendar, BuiltinCatalog.tasks]
        for edge in SurfaceEdge.allCases {
            func make(_ more: Bool) -> DualSurfaceLayout {
                DualSurfaceLayout(width: edge.isHorizontal ? 1000 : 168,
                    height: edge.isHorizontal ? 128 : 800,
                    enabledModuleIDs: ids, favoriteButtonCount: 3, activeModuleID: BuiltinCatalog.clock,
                    overflowExpanded: more, showsActiveOverflowButton: true, edge: edge)
            }
            let closed = make(false), open = make(true)
            let board = try #require(closed.buttonBoard)
            // Three favorites, the current domain and a separate More control:
            // five full-size cells occupy three tracks along the layout axis.
            #expect(edge.isHorizontal ? board.width == 188 : board.height == 188)
            let domain = try #require(closed.content.frame(for: BuiltinCatalog.clock))
            #expect(edge.isHorizontal ? domain.x == 196 : domain.y == 196)
            #expect(closed.buttonBoard == open.buttonBoard)
            #expect(closed.content.frame(for: BuiltinCatalog.clock) == open.content.frame(for: BuiltinCatalog.clock))
        }
    }

    @Test func currentOverflowButtonKeepsCaptureCancellationAndFullscreenSizingIntact() throws {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.calendar,
                   BuiltinCatalog.memo, BuiltinCatalog.clock, BuiltinCatalog.tasks]
        let layout = DualSurfaceLayout(width: 168, height: 800, enabledModuleIDs: ids,
            favoriteButtonCount: 4, activeModuleID: BuiltinCatalog.clock,
            showsActiveOverflowButton: true, captureSessionActive: true)
        // Cancel, four favorites, the current clock and More: seven cells.
        #expect(layout.buttonBoard == SurfaceRect(width: 168, height: 248))
        #expect(try #require(layout.content.frame(for: BuiltinCatalog.clock)).y == 256)
        let rect = SurfaceRect(width: 1024, height: 768)
        let screen = ScreenGeometry(id: "overflow-current", frame: rect, visibleFrame: rect)
        var settings = DisplaySettings()
        settings.edge = .right
        settings.measures[.panelWidth] = Measure(240)
        let fullscreen = try #require(FullscreenWorkspaceLayout(on: screen, settings: settings,
            enabledModuleIDs: ids, activeModuleID: BuiltinCatalog.clock, favoriteButtonCount: 4,
            showsActiveOverflowButton: true, captureSessionActive: true, usesDualSurface: true))
        #expect(fullscreen.content.buttonBoard == SurfaceRect(width: 240, height: 128))
        #expect(fullscreen.content.frame(for: BuiltinCatalog.clock)?.y == 136)
    }

    @Test func disabledSelectionIsReconciledWithoutReplayingAutomaticEvents() {
        let state = DualSurfaceSelection()
        state.selectManually(BuiltinCatalog.memo, favoriteIDs: [])
        state.reconcile(availableModuleIDs: [BuiltinCatalog.screenshots])
        #expect(state.activeModuleID == nil && !state.manuallySelected)
        #expect(state.presentAutomatically(BuiltinCatalog.screenshots, favoriteIDs: []))
        state.reconcile(availableModuleIDs: [])
        #expect(state.activeModuleID == nil && !state.overflowExpanded)
    }

    @Test func screenshotDomainAddsItsCaptureHeaderAboveFourVisibleImages() {
        let vertical = LayoutComposer.compose(width: 240, height: 800, pinnedCount: 0, expanded: false, content: .toolsOnly,
            voiceEnabled: false, trayEnabled: true, trayRows: 2,
            captureControlsHeight: WorkbenchVisualPolicy.captureControlsHeight,
            toolOrder: [BuiltinCatalog.screenshots], edge: .right, spaceCount: 0)
        #expect(vertical.screenshots.height == 188)

        let horizontalOne = LayoutComposer.compose(width: 1200, height: 192, pinnedCount: 0, expanded: false, content: .toolsOnly,
            voiceEnabled: false, trayEnabled: true, trayRows: 1,
            captureControlsHeight: WorkbenchVisualPolicy.captureControlsHeight, trayImageCount: 1,
            toolOrder: [BuiltinCatalog.screenshots], edge: .top, spaceCount: 0)
        #expect(horizontalOne.screenshots.height == 119)

        let horizontal = LayoutComposer.compose(width: 1200, height: 192, pinnedCount: 0, expanded: false, content: .toolsOnly,
            voiceEnabled: false, trayEnabled: true, trayRows: 2,
            captureControlsHeight: WorkbenchVisualPolicy.captureControlsHeight, trayImageCount: 4,
            toolOrder: [BuiltinCatalog.screenshots], edge: .top, spaceCount: 0)
        #expect(horizontal.screenshots.height == 188)
        #expect(horizontal.screenshots.width == WorkbenchVisualPolicy.horizontalScreenshotWidth)
    }

    @Test func upToFiveDomainsAreDirectWithoutChangingSavedChoicesOrRequiringMore() {
        let ids = [BuiltinCatalog.tasks, BuiltinCatalog.screenshots, BuiltinCatalog.memo,
                   BuiltinCatalog.calendar, BuiltinCatalog.clock]
        let preferences = ids.map { ModulePreference(id: $0, enabled: true, pinned: $0 == BuiltinCatalog.memo) }
        for count in 1...5 {
            let available = Array(preferences.prefix(count))
            let direct = DualSurfacePolicy.favorites(available)
            #expect(direct == available)
            let state = DualSurfaceSelection()
            let directIDs = Set(direct.map(\.id))
            for preference in available {
                state.toggle(preference.id, favoriteIDs: directIDs)
                #expect(state.activeModuleID == preference.id && !state.overflowExpanded)
                #expect(DualSurfacePolicy.activeOverflowModuleID(available, activeModuleID: preference.id) == nil)
                state.toggle(preference.id, favoriteIDs: directIDs)
                #expect(state.activeModuleID == nil && !state.overflowExpanded)
            }
        }
    }

    @Test func fiveDirectDomainsRetainNormalGeometryOnEveryEdgeAndFullscreen() throws {
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.calendar, BuiltinCatalog.clock,
                   BuiltinCatalog.memo, BuiltinCatalog.tasks]
        // Five 56 pt targets with four 4 pt gaps and two 6 pt insets first fit at 308 pt.
        for (width, boardHeight, contentY) in [(220.0, 128.0, 136.0), (240, 128, 136),
            (280, 128, 136), (307, 128, 136), (308, 68, 76), (320, 68, 76), (420, 68, 76)] {
            for edge in [SurfaceEdge.left, .right] {
                let layout = DualSurfaceLayout(width: width, height: 800,
                    enabledModuleIDs: ids, favoriteButtonCount: 4, activeModuleID: BuiltinCatalog.tasks,
                    overflowExpanded: true, showsActiveOverflowButton: true, edge: edge)
                #expect(layout.buttonBoard == SurfaceRect(width: width, height: boardHeight))
                #expect(layout.overflowBoard == nil)
                #expect(try #require(layout.content.frame(for: BuiltinCatalog.tasks)).y == contentY)
            }
        }
        for edge in [SurfaceEdge.top, .bottom] {
            let layout = DualSurfaceLayout(width: 1200, height: 192,
                enabledModuleIDs: ids, favoriteButtonCount: 4, activeModuleID: BuiltinCatalog.tasks,
                overflowExpanded: true, showsActiveOverflowButton: true, edge: edge)
            #expect(layout.buttonBoard == SurfaceRect(width: 188, height: 192))
            #expect(layout.overflowBoard == nil)
            #expect(try #require(layout.content.frame(for: BuiltinCatalog.tasks)).x == 196)
        }
        let rect = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "five-direct", frame: rect, visibleFrame: rect)
        let fullscreen = try #require(FullscreenWorkspaceLayout(on: screen, settings: .init(),
            enabledModuleIDs: ids, activeModuleID: BuiltinCatalog.tasks, favoriteButtonCount: 4,
            buttonBoardExpanded: true, usesDualSurface: true))
        #expect(fullscreen.content.buttonBoard?.height == 128)
        #expect(fullscreen.content.overflowBoard == nil)
        let automatic = try #require(FullscreenWorkspaceLayout(on: screen, settings: .init(),
            enabledModuleIDs: ids.map { $0 == BuiltinCatalog.clock ? BuiltinCatalog.lyrics : $0 },
            lyricsHeight: 192, favoriteButtonCount: 4, usesDualSurface: true))
        #expect(automatic.content.buttonBoard == SurfaceRect(width: 240, height: 68))
        #expect(automatic.content.frame(for: BuiltinCatalog.lyrics)?.y == 76)
    }

    @Test func droppingToFiveClosesMoreWithoutLosingTheActiveDomainOrSavedFavorites() {
        var preferences = (0..<6).map { ModulePreference(id: "module-\($0)", enabled: true, pinned: $0 < 4) }
        let savedPins = preferences.map(\.pinned)
        let state = DualSurfaceSelection()
        state.presentAutomatically("module-5", favoriteIDs: Set(DualSurfacePolicy.favorites(preferences).map(\.id)))
        #expect(state.overflowExpanded)
        preferences[0].enabled = false
        state.reconcile(availableModuleIDs: Set(DualSurfacePolicy.enabled(preferences).map(\.id)))
        #expect(!state.overflowExpanded && state.activeModuleID == "module-5")
        #expect(DualSurfacePolicy.favorites(preferences).count == 5)
        #expect(DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID) == nil)
        preferences[0].enabled = true
        #expect(DualSurfacePolicy.favorites(preferences).map(\.id) == ["module-0", "module-1", "module-2", "module-3"])
        #expect(DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID) == "module-5")
        #expect(preferences.map(\.pinned) == savedPins)
    }

    @Test func directEntryCapacityUsesTheDomainsAvailableOnEachSurface() {
        let ids = [BuiltinCatalog.screenshots, BuiltinCatalog.calendar, BuiltinCatalog.memo,
                   BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.desktop]
        let preferences = ids.enumerated().map { ModulePreference(id: $0.element, enabled: true, pinned: $0.offset < 4) }
        #expect(DualSurfacePolicy.favorites(preferences).count == 4)
        #expect(DualSurfacePolicy.favorites(preferences, fullscreen: true).map(\.id) == Array(ids.prefix(5)))
        #expect(DualSurfacePolicy.favorites(preferences, content: .toolsOnly).map(\.id) == Array(ids.prefix(5)))
    }

    @Test func playingContentNeverCompetesForButtonsOrPins() {
        let tools = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.screenshots, BuiltinCatalog.clock]
        let saved = ([BuiltinCatalog.lyrics, BuiltinCatalog.files] + tools).map {
            ModulePreference(id: $0, enabled: true, pinned: true)
        }
        #expect(DualSurfacePolicy.normalizedFavorites(saved) == saved)
        #expect(DualSurfacePolicy.buttons(saved).map(\.id) == tools)
        #expect(DualSurfacePolicy.favorites(saved).map(\.id) == tools)
        #expect(DualSurfacePolicy.activeOverflowModuleID(saved, activeModuleID: BuiltinCatalog.lyrics) == nil)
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
            enabledModuleIDs: [BuiltinCatalog.files], favoriteButtonCount: 1,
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
                favoriteButtonCount: 0, activeModuleID: BuiltinCatalog.lyrics, lyricsHeight: 192,
                edge: edge, viewport: .init(width: width, height: height))
            let song = try #require(layout.content.frame(for: BuiltinCatalog.lyrics))
            #expect(layout.buttonBoard == nil && layout.overflowBoard == nil)
            #expect(song.x == 0 && song.y == 0)
            #expect(song.width == layout.width && song.height == layout.height)
        }
        let idle = DualSurfaceLayout(width: 240, height: 760, enabledModuleIDs: [],
            favoriteButtonCount: 0, activeModuleID: BuiltinCatalog.lyrics, lyricsHeight: 0)
        #expect(idle.activeModuleID == nil && idle.height == 0)
    }

    @Test func largerCatalogPreservesFourSavedFavoritesAndMore() {
        let preferences = (0..<7).map { index in
            ModulePreference(id: "module-\(index)", enabled: true, pinned: true)
        }
        let favorites = DualSurfacePolicy.favorites(preferences)
        #expect(favorites.map(\.id) == ["module-0", "module-1", "module-2", "module-3"])
        #expect(DualSurfacePolicy.enabled(preferences).count == 7)
        #expect(DualSurfacePolicy.buttonBoardExtent(itemCount: 4, horizontal: false, showsOverflow: true) == 128)
        #expect(DualSurfacePolicy.buttonBoardExtent(itemCount: 4, horizontal: true, showsOverflow: true) == 188)
        #expect(DualSurfacePolicy.buttonBoardExtent(itemCount: 8, horizontal: false, showsOverflow: true) == 188)
        #expect(DualSurfacePolicy.buttonBoardExtent(itemCount: 4, horizontal: false, showsOverflow: false) == 128)
        #expect(DualSurfacePolicy.buttonBoardExtent(itemCount: 3, horizontal: false, showsOverflow: false) == 68)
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
        #expect(DualSurfacePolicy.favorites(preferences).map(\.id) == ["music", "files"])
        #expect(DualSurfacePolicy.enabled(preferences).map(\.id) == ["music", "files"])
    }

    @Test func legacyFavoritesMigrateOnceWithoutChangingOrderOrEnablement() {
        let old = (0..<7).map { ModulePreference(id: "module-\($0)", enabled: $0 != 0) }
        let migrated = DualSurfacePolicy.normalizedFavorites(old)
        #expect(migrated.map(\.id) == old.map(\.id))
        #expect(migrated.map(\.enabled) == old.map(\.enabled))
        #expect(migrated.filter(\.pinned).map(\.id) == ["module-1", "module-2", "module-3", "module-4"])
        var unpinned = migrated
        unpinned[1].pinned = false
        #expect(DualSurfacePolicy.normalizedFavorites(unpinned) == unpinned)
        #expect(DualSurfacePolicy.favorites(unpinned).count == 3)
    }

    @Test func favoriteReplacementPersistsOnceAndKeepsAllModuleInstances() async throws {
        var configuration = HostConfiguration()
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.desktop,
                   BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock]
        configuration.modules = ids.enumerated().map {
            .init(id: $0.element, enabled: true, pinned: $0.offset < 4)
        }
        let store = FavoriteStore(configuration)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        let before = host.registry.preferences
        let instances = host.bus.moduleSnapshots.mapValues(\.instanceID)
        let states = host.registry.states
        let writes = store.writes
        #expect(await host.setFavorite(BuiltinCatalog.tasks, true))
        #expect(store.writes == writes + 1)
        #expect(host.registry.preferences.map(\.id) == before.map(\.id))
        #expect(host.registry.preferences.map(\.enabled) == before.map(\.enabled))
        #expect(DualSurfacePolicy.favorites(host.registry.preferences).map(\.id)
            == [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.desktop, BuiltinCatalog.tasks])
        #expect(host.bus.moduleSnapshots.mapValues(\.instanceID) == instances)
        #expect(host.registry.states == states)
        let restarted = HostSession(store: store, includeSampleModules: false)
        await restarted.start()
        defer { restarted.stop() }
        #expect(restarted.registry.preferences == host.registry.preferences)

        let durable = store.value
        store.failNext = true
        #expect(!(await host.setFavorite(BuiltinCatalog.clock, true)))
        #expect(host.configurationSaveFailed && store.value == durable)
        #expect(await host.setFavorite(BuiltinCatalog.clock, true))
        #expect(!host.configurationSaveFailed)
        #expect(store.value.modules == host.registry.preferences)
    }

    @Test func displayEligibilityFiltersBothButtonsAndSelectedDomain() {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.desktop]
        let preferences = ids.map { ModulePreference(id: $0, enabled: true) }
        #expect(DualSurfacePolicy.enabled(preferences, content: .toolsOnly).map(\.id) == Array(ids.prefix(3)))
        #expect(DualSurfacePolicy.favorites(preferences, content: .spacesOnly).map(\.id) == [BuiltinCatalog.desktop])
        #expect(DualSurfacePolicy.enabled(preferences, content: .hidden).isEmpty)
        #expect(DualSurfacePolicy.enabled(preferences, fullscreen: true).map(\.id) == Array(ids.prefix(3)))
        let layout = DualSurfaceLayout(width: 240, height: 800, content: .toolsOnly,
            enabledModuleIDs: ids, favoriteButtonCount: 4, activeModuleID: BuiltinCatalog.desktop)
        #expect(layout.activeModuleID == nil && layout.content.frame(for: BuiltinCatalog.desktop) == nil)
        #expect(layout.content.contentHeight == 68)
    }

    @Test func oneSharedCompositionRetainsDomainGeometryWhenMoreCoversTheBoard() throws {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.calendar,
                   BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.lyrics]
        for edge in SurfaceEdge.allCases {
            func make(_ more: Bool) -> DualSurfaceLayout {
                DualSurfaceLayout(width: edge.isHorizontal ? 1200 : 240,
                    height: edge.isHorizontal ? 192 : 800,
                    enabledModuleIDs: ids, favoriteButtonCount: 4, activeModuleID: BuiltinCatalog.memo,
                    overflowExpanded: more, notesHeight: 200, edge: edge)
            }
            let closed = make(false), open = make(true)
            #expect(closed.content.frame(for: BuiltinCatalog.memo) == open.content.frame(for: BuiltinCatalog.memo))
            #expect(closed.buttonBoard == open.buttonBoard)
            let overlay = try #require(open.overflowBoard)
            #expect(overlay.x == 0 && overlay.y == 0)
            #expect(closed.overflowBoard == nil && open.content.overflowBoard == overlay)
            #expect(open.content.frame(for: BuiltinCatalog.voice) == nil)
            #expect(open.content.frame(for: BuiltinCatalog.screenshots) == nil)
        }
    }

    @Test func emptyAndSmallSurfacesDoNotInventContentOrShrinkControls() throws {
        let empty = DualSurfaceLayout(width: 240, height: 800, enabledModuleIDs: [],
            favoriteButtonCount: 0, activeModuleID: BuiltinCatalog.memo, overflowExpanded: true)
        #expect(empty.width == 0 && empty.height == 0)
        #expect(empty.buttonBoard == nil && empty.overflowBoard == nil && empty.activeModuleID == nil)
        #expect(empty.content.contentWidth == 0 && empty.content.contentHeight == 0)
        let small = DualSurfaceLayout(width: 240, height: 100,
            enabledModuleIDs: [BuiltinCatalog.memo], favoriteButtonCount: 1,
            activeModuleID: BuiltinCatalog.memo, notesHeight: 200)
        #expect(small.height == 100)
        #expect(small.content.contentHeight == 276)
        #expect(try #require(small.content.frame(for: BuiltinCatalog.memo)).height == 200)
        #expect(small.buttonBoard?.height == 68)
    }

    @Test func expiredScreenshotHistoryStillHasAUsableViewportAndFixedCaptureHeader() throws {
        for edge in SurfaceEdge.allCases {
            let layout = DualSurfaceLayout(width: edge.isHorizontal ? 1200 : 240,
                height: edge.isHorizontal ? 192 : 800,
                enabledModuleIDs: [BuiltinCatalog.screenshots], favoriteButtonCount: 1,
                activeModuleID: BuiltinCatalog.screenshots, trayHasHistory: true, edge: edge)
            let frame = try #require(layout.content.frame(for: BuiltinCatalog.screenshots))
            #expect(frame.height >= WorkbenchVisualPolicy.captureControlsHeight + 75)
            if edge.isHorizontal { #expect(frame.width == 126) }
        }
        #expect(WorkbenchVisualPolicy.horizontalScreenshotHeight(images: 4, available: .infinity) == 0)
    }

    @Test func captureCancelGetsAFullGridCellOutsideItsDomainAndInsideMore() throws {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.calendar,
                   BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.lyrics,
                   BuiltinCatalog.desktop]
        let layout = DualSurfaceLayout(width: 240, height: 800,
            enabledModuleIDs: ids, favoriteButtonCount: 2, activeModuleID: BuiltinCatalog.memo,
            overflowExpanded: true, captureSessionActive: true)
        #expect(layout.buttonBoard?.height == 68) // Two favorites, more and cancel.
        #expect(layout.overflowBoard?.height == 188) // Eight modules, collapse and cancel.
        #expect(try #require(layout.content.frame(for: BuiltinCatalog.memo)).height == 128)
    }

    @Test func registeredSampleModulesHaveADomainWithoutChangingTheShippedCatalog() throws {
        let id = BuiltinCatalog.calendar
        let layout = DualSurfaceLayout(width: 240, height: 800,
            enabledModuleIDs: [id], favoriteButtonCount: 1, activeModuleID: id)
        #expect(try #require(layout.content.frame(for: id)).height == 144)
        #expect(layout.content.contentHeight == 220)
        #expect(!BuiltinCatalog.productManifests.contains { $0.id == id })
    }

    @Test func savedNarrowThicknessFitsNormalButtonsAndKeepsCaptureCancelInTheGrid() throws {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.calendar,
                   BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.lyrics,
                   BuiltinCatalog.desktop]
        #expect(DualSurfacePolicy.buttonBoardTracks(horizontal: false, thickness: 168) == 2)
        #expect(DualSurfacePolicy.buttonBoardTracks(horizontal: false, thickness: 188) == 3)
        #expect(DualSurfacePolicy.buttonBoardTracks(horizontal: true, thickness: 112) == 1)
        #expect(DualSurfacePolicy.buttonBoardTracks(horizontal: true, thickness: 128) == 2)
        for (width, height) in [(220.0, 128.0), (240, 128), (307, 128), (308, 68), (320, 68), (420, 68)] {
            #expect(DualSurfacePolicy.buttonBoardExtent(itemCount: 5, horizontal: false,
                showsOverflow: false, thickness: width) == height)
        }
        #expect(DualSurfacePolicy.buttonBoardColumns(count: 5, horizontal: true, thickness: 192) == 3)
        #expect(DualSurfacePolicy.buttonBoardColumns(count: 5, horizontal: true, thickness: 112) == 5)
        #expect(DualSurfacePolicy.buttonBoardExtent(itemCount: 6, horizontal: false,
            showsOverflow: false, thickness: 320) == 128)
        let layout = DualSurfaceLayout(width: 168, height: 800,
            enabledModuleIDs: ids, favoriteButtonCount: 4, activeModuleID: BuiltinCatalog.clock,
            overflowExpanded: true, captureSessionActive: true)
        let board = try #require(layout.buttonBoard)
        let overlay = try #require(layout.overflowBoard)
        // Four favorites, More and cancel fit three rows of two full 56 pt cells.
        #expect(board == SurfaceRect(width: 168, height: 188))
        #expect(overlay == SurfaceRect(width: 168, height: 308))
        #expect(layout.content.frame(for: BuiltinCatalog.clock)?.y == 196)
        #expect(layout.baseWidth == 168 && layout.baseHeight == 228)
        #expect(layout.height == 308)

        let horizontal = DualSurfaceLayout(width: 1000, height: 112,
            enabledModuleIDs: ids, favoriteButtonCount: 4, activeModuleID: nil, edge: .top)
        #expect(horizontal.buttonBoard == SurfaceRect(width: 308, height: 112))
        #expect(horizontal.content.contentWidth == 308)
    }

    @Test func overflowKeepsTheClosedViewportSizeAvailableForNativeAnchoring() {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.calendar,
                   BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.lyrics,
                   BuiltinCatalog.desktop]
        func make(_ expanded: Bool) -> DualSurfaceLayout {
            DualSurfaceLayout(width: 240, height: 800, enabledModuleIDs: ids,
                favoriteButtonCount: 4, activeModuleID: BuiltinCatalog.clock, overflowExpanded: expanded)
        }
        let closed = make(false), open = make(true)
        #expect(closed.width == open.baseWidth && closed.height == open.baseHeight)
        #expect(open.height > open.baseHeight)
        #expect(closed.content.frame(for: BuiltinCatalog.clock) == open.content.frame(for: BuiltinCatalog.clock))
        #expect(closed.buttonBoard == open.buttonBoard)
    }
}

@MainActor private final class FavoriteStore: ConfigurationStore {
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
