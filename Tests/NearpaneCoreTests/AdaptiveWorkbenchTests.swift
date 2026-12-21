import Testing
@testable import NearpaneCore

struct AdaptiveWorkbenchTests {
    private let ids = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.files,
                       BuiltinCatalog.screenshots, BuiltinCatalog.lyrics]

    @Test func pressureUsesSelectorRowsAndHysteresis() {
        let prefs = ids.map { ModulePreference(id: $0, enabled: true, pinned: false) }
        func column(_ height: Double, _ previous: Bool, width: Double = 240) -> Bool {
            WorkbenchViewport.needsColumn(height: height, width: width,
                preferences: prefs, wasCompact: previous)
        }
        #expect(column(263, false))
        #expect(!column(264, false))
        #expect(column(264, true))
        #expect(!column(288, true))
        #expect(!column(234, false, width: 320))
    }

    @Test func screenshotModesNeverChangeTheOriginalButtonSlotOrBoardExtent() {
        for horizontal in [false, true] {
            for thickness in [68.0, 140, 192, 220, 320] {
                for count in 1...8 {
                    let idle = WorkbenchButtonGrid(count: count, horizontal: horizontal, thickness: thickness)
                    for index in 0..<count {
                        let active = WorkbenchButtonGrid(count: count, horizontal: horizontal,
                                                         thickness: thickness, captureIndex: index)
                        #expect(active.frames == idle.frames)
                        #expect(active.width == idle.width)
                        #expect(active.height == idle.height)
                        #expect(active.frames[index].width == 56 && active.frames[index].height == 56)
                    }
                }
            }
        }
    }

    @Test func cameraFitsTheActualSelectorAndTheImageBoardHasNoHeader() throws {
        let preferences = ids.map { ModulePreference(id: $0, enabled: true) }
        // Three screenshot modes share the existing camera slot. Capture
        // therefore adds no selector rows; only the normal image viewport remains.
        let threshold = WorkbenchButtonGrid(count: preferences.count, horizontal: false, thickness: 240).height
            + 128 + DualSurfacePolicy.boardGap
        #expect(WorkbenchViewport.needsColumn(height: threshold - 1, width: 240,
            preferences: preferences, wasCompact: false, captureActive: true))
        #expect(!WorkbenchViewport.needsColumn(height: threshold, width: 240,
            preferences: preferences, wasCompact: false, captureActive: true))
        for width in [240.0, 247, 248] {
            var compact = false
            for capture in [false, true, false] {
                compact = WorkbenchViewport.needsColumn(height: 338, width: width,
                    preferences: preferences, wasCompact: compact, captureActive: capture)
                #expect(!compact)
            }
            let minimum = WorkbenchButtonGrid(count: preferences.count, horizontal: false, thickness: width).height
                + 128 + DualSurfacePolicy.boardGap
            for previous in [false, true] {
                let boundary = minimum + (previous ? 24 : 0)
                #expect(WorkbenchViewport.needsColumn(height: boundary - 1, width: width,
                    preferences: preferences, wasCompact: previous, captureActive: true))
                #expect(!WorkbenchViewport.needsColumn(height: boundary, width: width,
                    preferences: preferences, wasCompact: previous, captureActive: true))
            }
        }
        for column in [SurfaceEdge?.none, .left, .right] {
            func layout(active: Bool, images: Int) -> DualSurfaceLayout {
                DualSurfaceLayout(width: 240, height: 460, enabledModuleIDs: ids, favoriteButtonCount: 5,
                    activeModuleID: BuiltinCatalog.screenshots, captureSessionActive: active,
                    trayRows: (images + 1) / 2, trayImageCount: images,
                    viewport: .init(width: 240, height: 460, column: column))
            }
            let idle = layout(active: false, images: 0)
            let active = layout(active: true, images: 4)
            let selector = try #require(active.buttonBoard)
            #expect(idle.content.screenshots.height == 76)
            #expect(active.content.screenshots.height == 144)
            #expect(active.width == idle.width && active.height <= 460)
            #expect(selector.height == (column == nil ? 128 : 308))
            #expect(active.content.screenshots.y == (column == nil ? 136 : 0))
        }
    }

    @Test func boundedWorkspaceWithoutChangingStoredWidth() throws {
        for edge in [SurfaceEdge.left, .right] {
            for available in [86.0, 220, 490] {
                func layout(_ id: String?) -> DualSurfaceLayout {
                    DualSurfaceLayout(width: 256, height: available,
                        enabledModuleIDs: ids, favoriteButtonCount: 5, activeModuleID: id,
                        notesHeight: 9000, edge: edge,
                        viewport: .init(width: 256, height: available, column: edge))
                }
                let closed = layout(nil), open = layout(BuiltinCatalog.memo)
                let rail = try #require(open.buttonBoard)
                let editor = try #require(open.content.frame(for: BuiltinCatalog.memo))
                #expect(rail.width == 68 && closed.width == 68)
                #expect(open.width == 332 && editor.width == 256)
                #expect(rail.height == editor.height && rail.height <= available)
                #expect(edge == .left ? rail.x == 0 && editor.x == 76 : rail.x == 264 && editor.x == 0)
                #expect(open.height == closed.height)
            }
        }
        let normal = DualSurfaceLayout(width: 240, height: 290,
            enabledModuleIDs: ids, favoriteButtonCount: 5, activeModuleID: BuiltinCatalog.memo,
            notesHeight: 9000, viewport: .init(width: 240, height: 290))
        #expect(normal.content.frame(for: BuiltinCatalog.memo)?.height == 154)
        #expect(normal.height == 290)
    }

    @Test func groupViewportKeepsOneFullCardWhenPossibleAndScrollsAdditionalGroups() throws {
        let desktop = BuiltinCatalog.desktop
        let preferences = [ModulePreference(id: desktop, enabled: true)]
        let columns: [SurfaceEdge?] = [nil, .left, .right]
        for width in [240.0, 420.0] {
            for aspect in [16.0 / 9.0, 9.0 / 16.0] {
                let card = WorkbenchVisualPolicy.spaceCardSize(thickness: width,
                    displayAspectRatio: aspect, horizontal: false)
                let threshold = 68 + DualSurfacePolicy.boardGap + card.height
                #expect(WorkbenchViewport.needsColumn(height: threshold - 1, width: width,
                    preferences: preferences, wasCompact: false, displayAspectRatio: aspect))
                #expect(!WorkbenchViewport.needsColumn(height: threshold, width: width,
                    preferences: preferences, wasCompact: false, displayAspectRatio: aspect))
                for groups in [1, 2, 8] {
                    let total = Double(groups) * card.height + Double(groups - 1) * WorkbenchVisualPolicy.moduleGap
                    for column in columns {
                        let budget = column == nil ? threshold + card.height + 8 : card.height + 8
                        let composition = DualSurfaceLayout(width: width, height: budget,
                            enabledModuleIDs: [desktop], favoriteButtonCount: 1, activeModuleID: desktop,
                            spaceCount: groups, displayAspectRatio: aspect,
                            viewport: .init(width: width, height: budget, column: column))
                        let region = try #require(composition.content.frame(for: desktop))
                        let button = try #require(composition.buttonBoard)
                        #expect(composition.content.spaceCardSize == card)
                        #expect(composition.height <= budget && region.width == width)
                        #expect(region.y == (column == nil ? button.height + DualSurfacePolicy.boardGap : 0))
                        #expect(region.x == (column == .left ? WorkbenchViewport.columnInset : 0))
                        let expected = min(total, budget - region.y)
                        #expect(abs(region.height - expected) < 0.0001)
                        #expect(region.height >= card.height)
                    }
                }
            }
        }
    }

    @Test @MainActor func automaticRevealRequiresIdleAndCannotReplayAnOlderDropAfterExplicitSelection() {
        let state = DualSurfaceSelection()
        let favorites = Set(ids)
        let atDrop = state.manualIntentRevision
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: favorites, interactionInProgress: true))
        #expect(state.activeModuleID == nil)
        state.selectManually(BuiltinCatalog.memo, favoriteIDs: favorites)
        #expect(!state.presentAutomatically(BuiltinCatalog.files, favoriteIDs: favorites))
        state.closeDomain()
        #expect(!state.presentAutomatically(BuiltinCatalog.files, favoriteIDs: favorites, preservingIntent: atDrop))
        #expect(state.activeModuleID == nil)
        #expect(state.presentAutomatically(BuiltinCatalog.files, favoriteIDs: favorites,
                                           preservingIntent: state.manualIntentRevision))
        #expect(state.activeModuleID == BuiltinCatalog.files && !state.manuallySelected)
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: favorites, interactionInProgress: true))
        #expect(state.activeModuleID == BuiltinCatalog.files)
        #expect(state.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: favorites))
    }

    @Test @MainActor func browsingMoreIsAnExplicitInteractionNotAnAutomaticRevealTarget() {
        let state = DualSurfaceSelection()
        state.toggleOverflow()
        #expect(state.overflowExpanded)
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: []))
        #expect(state.activeModuleID == nil && state.overflowExpanded)
        state.toggleOverflow()
        #expect(state.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: []))
        #expect(state.overflowExpanded && state.activeModuleID == BuiltinCatalog.lyrics)
        // Auto-expanded More does not impersonate a user's open menu.
        #expect(state.presentAutomatically(BuiltinCatalog.files, favoriteIDs: []))
    }

    @Test @MainActor func aConfirmedDropKeepsTheNonfavoriteFilesKeyWithAnUncoveredWorkspace() {
        let favoriteIDs = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.lyrics, BuiltinCatalog.screenshots]
        let all = favoriteIDs + [BuiltinCatalog.voice, BuiltinCatalog.files]
        let preferences = all.map { ModulePreference(id: $0, enabled: true, pinned: favoriteIDs.contains($0)) }
        let state = DualSurfaceSelection()
        #expect(state.presentAutomatically(BuiltinCatalog.files, favoriteIDs: Set(favoriteIDs)))
        #expect(state.overflowExpanded)
        state.adoptCurrentDomain(BuiltinCatalog.files)
        state.collapseOverflow()

        let transientKey = DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID)
        #expect(transientKey == BuiltinCatalog.files)
        #expect(!DualSurfacePolicy.favorites(preferences).contains { $0.id == BuiltinCatalog.files })
        let layout = DualSurfaceLayout(width: 248, height: 700, enabledModuleIDs: all,
            favoriteButtonCount: favoriteIDs.count, activeModuleID: state.activeModuleID,
            overflowExpanded: state.overflowExpanded, showsActiveOverflowButton: transientKey != nil, fileRows: 1)
        #expect(layout.overflowBoard == nil)
        #expect(layout.content.frame(for: BuiltinCatalog.files) != nil)
        #expect(state.activeModuleID == BuiltinCatalog.files && state.manuallySelected)
    }

    @Test @MainActor func restoringAnAutomaticBoardDoesNotPromoteItToManual() {
        let state = DualSurfaceSelection()
        let favorites = Set(ids)
        #expect(state.presentAutomatically(BuiltinCatalog.files, favoriteIDs: favorites))
        state.setMinimized(true)
        state.setMinimized(false)
        #expect(state.activeModuleID == BuiltinCatalog.files && !state.manuallySelected)
        #expect(state.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: favorites))
        #expect(state.activeModuleID == BuiltinCatalog.lyrics)
    }

    @Test @MainActor func endingAutomaticLyricsWhileMinimizedDoesNotRestoreAnEmptyBoard() {
        let automatic = DualSurfaceSelection()
        let favorites = Set(ids)
        #expect(automatic.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: favorites))
        automatic.setMinimized(true)
        automatic.endAutomaticPresentation(BuiltinCatalog.lyrics)
        automatic.setMinimized(false)
        #expect(automatic.activeModuleID == nil)

        let manual = DualSurfaceSelection()
        manual.selectManually(BuiltinCatalog.lyrics, favoriteIDs: favorites)
        manual.setMinimized(true)
        manual.endAutomaticPresentation(BuiltinCatalog.lyrics)
        manual.setMinimized(false)
        #expect(manual.activeModuleID == BuiltinCatalog.lyrics && manual.manuallySelected)
        #expect(!manual.presentAutomatically(BuiltinCatalog.files, favoriteIDs: favorites))
    }

    @Test @MainActor func closingANewerBoardFromTheRailDoesNotRestoreTheOldBoard() {
        let state = DualSurfaceSelection()
        let favorites = Set(ids)
        state.selectManually(BuiltinCatalog.memo, favoriteIDs: favorites)
        state.setMinimized(true)
        state.toggle(BuiltinCatalog.tasks, favoriteIDs: favorites)
        state.toggle(BuiltinCatalog.tasks, favoriteIDs: favorites)
        #expect(state.activeModuleID == nil && state.prefersColumn)
        state.setMinimized(false)
        #expect(state.activeModuleID == nil)
    }

    @Test @MainActor func explicitMinimizationIgnoresBackgroundArrivals() {
        let state = DualSurfaceSelection(activeModuleID: BuiltinCatalog.memo)
        state.setMinimized(true)
        #expect(state.activeModuleID == nil)
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: Set(ids)))
        state.toggle(BuiltinCatalog.memo, favoriteIDs: Set(ids))
        #expect(state.activeModuleID == BuiltinCatalog.memo)
        state.toggle(BuiltinCatalog.tasks, favoriteIDs: Set(ids))
        #expect(state.activeModuleID == BuiltinCatalog.tasks)
        state.toggle(BuiltinCatalog.tasks, favoriteIDs: Set(ids))
        #expect(state.prefersColumn && state.activeModuleID == nil)
        state.reconcile(availableModuleIDs: [BuiltinCatalog.tasks])
        state.setMinimized(false)
        #expect(state.activeModuleID == nil)
    }
}
