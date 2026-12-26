import Testing
@testable import NearpaneCore

struct AdaptiveWorkbenchTests {
    private let ids = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.calendar,
                       BuiltinCatalog.screenshots, BuiltinCatalog.clock]

    @Test func pressureOnlyChangesWholeKeyCapacityAndLeavesBothBoardsAligned() throws {
        for available in 68...460 {
            let h = Double(available)
            let expected = h < 124 ? 68.0 : h < 182 ? 124.0 : h < 240 ? 182.0 : 240.0
            let layout = DualSurfaceLayout(width: 240, height: h, enabledModuleIDs: Array(ids.prefix(4)),
                favoriteButtonCount: 4, activeModuleID: BuiltinCatalog.memo,
                viewport: .init(width: 240, height: h, column: .right))
            let board = try #require(layout.buttonBoard)
            #expect(board.height == expected && layout.workspaceViewport?.height == expected)
            #expect(layout.workspaceViewport?.y == board.y && layout.height == expected)
            let grid = WorkbenchButtonGrid(count: 4, horizontal: false, thickness: 68,
                transposedLength: 240, railViewportHeight: board.height)
            let complete = grid.frames.filter { $0.y >= 0 && $0.y + $0.height <= board.height }
            #expect(complete.count == (h < 124 ? 1 : h < 182 ? 2 : h < 240 ? 3 : 4))
            #expect(grid.frames.allSatisfy { $0.width == 56 && $0.height == 56 })
        }
    }

    @Test func everyScrollStopContainsOnlyWholeTargetsIncludingWideFiveKeyLayouts() {
        for h in [68.0, 124, 182, 240, 280] {
            for width in [68.0, 220, 240, 268, 320] {
                for count in 1...9 {
                    let grid = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68,
                        transposedLength: width, railViewportHeight: h)
                    if width == 68 {
                        #expect(grid.width == 68 && grid.frames.count == count)
                        #expect(grid.frames.allSatisfy { $0.x == 6 && $0.width == 56 })
                        #expect(Set(grid.frames.map(\.y)).count == count)
                    }
                    let step = WorkbenchButtonGrid.railStep(in: h)
                    let padding = grid.scrollInset(in: h)
                    #expect((grid.height - h).truncatingRemainder(dividingBy: step) == 0)
                    for offset in stride(from: 0.0, through: grid.height - h, by: step) {
                        let top = offset + padding, bottom = offset + h - padding
                        let visible = grid.frames.filter { $0.y < bottom && $0.y + $0.height > top }
                        #expect(!visible.isEmpty)
                        #expect(visible.allSatisfy { $0.y >= top && $0.y + $0.height <= bottom })
                    }
                }
            }
        }
    }

    @Test func aPairWithoutCameraNeverReservesAnEmptyMiddleKey() {
        for width in [220.0, 239, 240, 280] {
            let pair = WorkbenchButtonGrid(count: 2, horizontal: false, thickness: width, reservesCamera: false)
            #expect((58...60).contains(pair.frames[1].x - pair.frames[0].x))
            for height in [124.0, 182, 240, 280] {
                let rail = WorkbenchButtonGrid(count: 2, horizontal: false, thickness: 68,
                    transposedLength: width, railViewportHeight: height, reservesCamera: false)
                #expect((58...60).contains(rail.frames[1].y - rail.frames[0].y))
                #expect(rail.frames[0].y + rail.frames[1].y + 56 == height)
            }
        }
    }

    @Test func threeRowRailKeepsThePairInPlaceWhenCameraTakesOver() throws {
        for width in [220.0, 240, 308] {
            let idle = WorkbenchButtonGrid(count: 2, horizontal: false, thickness: 68,
                transposedLength: width, railViewportHeight: 182)
            for camera in 0...1 {
                let active = WorkbenchButtonGrid(count: 2, horizontal: false, thickness: 68,
                    captureIndex: camera, transposedLength: width, railViewportHeight: 182)
                let slot = try #require(active.captureSlot)
                #expect(idle.frames[camera] == active.frames[slot])
            }
        }
    }

    @Test func switchContentWithoutMovingTheOuterFrame() throws {
        let modules = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks,
            BuiltinCatalog.voice, BuiltinCatalog.clock, BuiltinCatalog.lyrics, DualSurfacePolicy.dot, "future"]
        for edge in SurfaceEdge.allCases {
            for column in [SurfaceEdge?.none, .left, .right] {
                for manual in [Double?.none, 148, 256] {
                    var settings = DisplaySettings()
                    settings.notebookHeight = manual
                    settings.anchor = .center
                    let alongTop = column == nil && edge.isHorizontal
                    let width = alongTop ? 900.0 : 240
                    let viewport = WorkbenchViewport(width: width, height: 620, column: column)
                    var reference: SurfaceRect?
                    for id in modules {
                        for count in [0, 1, 4, 18] {
                            let layout = DualSurfaceLayout(width: width, height: 620, settings: settings,
                                enabledModuleIDs: [id, "b", "c"], favoriteButtonCount: 3,
                                activeModuleID: id, showsDotShortcut: true, voiceCompact: count == 1,
                                trayRows: (count + 1) / 2, trayImageCount: count,
                                trayFeedbackHeight: count > 4 ? 40 : 0, lyricsHeight: 500,
                                notesHeight: 800, edge: edge, viewport: viewport)
                            let frame = try #require(layout.content.frame(for: id))
                            let expected = column == nil ? (manual ?? 144) : (manual == 148 ? 124.0 : 240)
                            #expect(frame.width == 240 && frame.height == expected)
                            if column != nil { #expect(layout.buttonBoard?.height == frame.height) }
                            #expect(frame == layout.workspaceViewport)
                            if let reference { #expect(frame == reference) }
                            reference = frame
                        }
                    }
                }
            }
        }
    }

    @Test func transposeAfterUserResizeIncludesEveryModeAndHitTarget() {
        for width in [220.0, 240, 267, 320, 420] {
            for count in 1...9 {
                for index in -1..<count {
                    let original = WorkbenchButtonGrid(count: count, horizontal: false, thickness: width, captureIndex: index)
                    let rail = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68,
                                                   captureIndex: index, transposedLength: width)
                    #expect(rail.width == original.height && rail.height == width)
                    #expect(rail.captureSlot == original.captureSlot && rail.frames.count == original.frames.count)
                    for (a, b) in zip(original.frames, rail.frames) {
                        #expect(a.x + (width - original.width) / 2 == b.y && a.y == b.x)
                        #expect(a.width == b.height && a.height == b.width && a.height == 56)
                    }
                }
            }
        }
    }

    @Test func pressureUsesSelectorRowsAndHysteresis() {
        let prefs = ids.map { ModulePreference(id: $0, enabled: true, pinned: false) }
        func column(_ height: Double, _ previous: Bool, width: Double = 240) -> Bool {
            WorkbenchViewport.needsColumn(height: height, width: width,
                preferences: prefs, wasCompact: previous)
        }
        #expect(column(279, false))
        #expect(!column(280, false))
        #expect(column(280, true))
        #expect(!column(304, true))
        #expect(!column(234, false, width: 320))
    }

    @Test func playbackDoesNotPushFourManualKeysOntoASecondRow() {
        let manual = ids.prefix(4).map { ModulePreference(id: $0, enabled: true) }
        let playing = manual + [ModulePreference(id: BuiltinCatalog.lyrics, enabled: true)]
        #expect(DualSurfacePolicy.buttons(playing).map(\.id) == Array(ids.prefix(4)))
        for width in [239.0, 240, 248] {
            for compact in [true, false] {
                for height in [203.0, 204, 227, 228, 263, 264] {
                    let normal = WorkbenchViewport.needsColumn(height: height, width: width,
                        preferences: manual, wasCompact: compact)
                    #expect(WorkbenchViewport.needsColumn(height: height, width: width,
                        preferences: playing, wasCompact: compact) == normal)
                }
            }
        }
    }

    @Test func boardFillsFourSlotsWithoutShrinkingTheKeysOrChangingThePanelWidth() throws {
        for width in [220.0, 239, 240, 241, 247, 248, 308, 420] {
            let three = WorkbenchButtonGrid(count: 3, horizontal: false, thickness: width)
            let four = WorkbenchButtonGrid(count: 4, horizontal: false, thickness: width)
            #expect(three.height == 68)
            #expect(four.height == (width < 240 ? 128 : 68))
            #expect(three.width <= width && four.width <= width)
            #expect(four.height == DualSurfacePolicy.buttonBoardExtent(
                itemCount: 4, horizontal: false, showsOverflow: false, thickness: width))
            for grid in [three, four] {
                for key in grid.frames { #expect(key.width == 56 && key.height == 56) }
                let topRow = grid.frames.filter { $0.y == 6 }
                #expect(topRow[0].x + topRow[topRow.count - 1].x + 56 == grid.width)
                let board = DualSurfaceLayout(width: width, height: 700,
                    enabledModuleIDs: Array(ids.prefix(grid.frames.count)), favoriteButtonCount: 4,
                    activeModuleID: BuiltinCatalog.memo, viewport: .init(width: width, height: 700))
                #expect(board.buttonBoard == SurfaceRect(width: width, height: grid.height))
                #expect(try #require(board.content.frame(for: BuiltinCatalog.memo)).y == grid.height + 8)
            }
            if width == 240 { #expect(four.frames.map(\.x) == [5, 63, 121, 179]) }
            if width < 240 { #expect(four.frames[3].x * 2 + 56 == four.width) }
        }
    }

    @Test func pairedKeysBalanceOuterInsetsAndTheSpaceBetweenIcons() {
        let pair = WorkbenchButtonGrid(count: 2, horizontal: false, thickness: 240)
        let centred = (240 - pair.width) / 2
        #expect(pair.frames.map { centred + $0.x + $0.width / 2 } == [91, 149])
    }

    @Test func coverKeepsTheCameraCentreAndHasThreeFullControls() throws {
        for horizontal in [false, true] {
            for thickness in [68.0, 128, 140, 188, 192, 220, 239, 240, 248, 320] {
                for count in 1...8 {
                    let idle = WorkbenchButtonGrid(count: count, horizontal: horizontal, thickness: thickness)
                    for index in 0..<count {
                        let active = WorkbenchButtonGrid(count: count, horizontal: horizontal,
                                                        thickness: thickness, captureIndex: index)
                        let slot = try #require(active.captureSlot)
                        #expect(active.frames.count == max(3, count))
                        let idleX = idle.frames[index].x + (horizontal ? 0 : (thickness - idle.width) / 2)
                        let activeX = active.frames[slot].x + (horizontal ? 0 : (thickness - active.width) / 2)
                        #expect(activeX == idleX && active.frames[slot].y == idle.frames[index].y)
                        if count >= 3 {
                            #expect(active.frames == idle.frames)
                            #expect(active.width == idle.width && active.height == idle.height)
                        }
                        for (i, frame) in active.frames.enumerated() {
                            #expect(frame.width == 56 && frame.height == 56)
                            #expect(frame.x >= 0 && frame.x + 56 <= active.width)
                            #expect(frame.y >= 0 && frame.y + 56 <= active.height)
                            for other in active.frames.prefix(i) {
                                #expect(frame.geometry.intersection(other.geometry) == nil)
                            }
                        }
                    }
                }
            }
        }
        let bottom = WorkbenchButtonGrid(count: 2, horizontal: false, thickness: 68,
                                         captureIndex: 1, anchoredAtBottom: true)
        #expect(bottom.captureSlot == 2)
        let centre = WorkbenchButtonGrid(count: 1, horizontal: false, thickness: 68,
                                         captureIndex: 0, centeredVertically: true)
        #expect(centre.captureSlot == 1)
        let invalid = WorkbenchButtonGrid(count: 1, horizontal: false, thickness: 68, captureIndex: 1)
        #expect(invalid.captureSlot == nil && invalid.frames.count == 1)
    }

    @Test func centeredShortRailRetainsBothDimensionsAndCameraCenter() throws {
        var settings = DisplaySettings()
        settings.anchor = .center
        for camera in 0...1 {
            let ids = camera == 0 ? [BuiltinCatalog.screenshots, BuiltinCatalog.memo]
                                  : [BuiltinCatalog.memo, BuiltinCatalog.screenshots]
            func layout(_ capturing: Bool) -> DualSurfaceLayout {
                DualSurfaceLayout(width: 240, height: 800, settings: settings, enabledModuleIDs: ids,
                    favoriteButtonCount: 2, activeModuleID: capturing ? BuiltinCatalog.screenshots : nil,
                    captureSessionActive: capturing, viewport: .init(width: 240, height: 800, column: .left))
            }
            let idle = layout(false), active = layout(true)
            #expect(idle.buttonBoard?.height == 240 && active.buttonBoard?.height == 240)
            let keys = WorkbenchButtonGrid(count: 2, horizontal: false, thickness: 68,
                                            captureIndex: camera, centeredVertically: true)
            let slot = try #require(keys.captureSlot)
            let before = idle.height / 2 - 91 - Double(camera * 58)
            let after = active.height / 2 - keys.frames[slot].y - 28 + active.centeredCaptureOffset
            #expect(before == after)
        }
    }

    @Test func captureWithOneEntryOffersAllThreeModesOnEveryEdge() throws {
        for edge in SurfaceEdge.allCases {
            let width = edge.isHorizontal ? 960.0 : 240.0
            let height = edge.isHorizontal ? 160.0 : 900.0
            let layout = DualSurfaceLayout(width: width, height: height,
                enabledModuleIDs: [BuiltinCatalog.screenshots], favoriteButtonCount: 1,
                activeModuleID: BuiltinCatalog.screenshots, captureSessionActive: true,
                edge: edge, viewport: .init(width: width, height: height))
            let board = try #require(layout.buttonBoard)
            #expect(board.width == 240 && board.height == 68)
        }
        let rail = DualSurfaceLayout(width: 240, height: 900,
            enabledModuleIDs: [BuiltinCatalog.screenshots], favoriteButtonCount: 1,
            activeModuleID: BuiltinCatalog.screenshots, captureSessionActive: true,
            viewport: .init(width: 240, height: 900, column: .right))
        #expect(rail.buttonBoard?.height == 240)
        #expect(rail.buttonBoard?.width == 68)
    }

    @Test func cameraFitsTheActualSelectorAndTheImageBoardHasNoHeader() throws {
        let preferences = ids.map { ModulePreference(id: $0, enabled: true) }
        // A selector with three or more keys is covered in place.
        let threshold = WorkbenchButtonGrid(count: preferences.count, horizontal: false, thickness: 240).height
            + 144 + DualSurfacePolicy.boardGap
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
                + 144 + DualSurfacePolicy.boardGap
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
            let expectedHeight = column == nil ? 144.0 : 240
            #expect(idle.content.screenshots.height == expectedHeight)
            #expect(active.content.screenshots.height == expectedHeight)
            #expect(active.width == idle.width && active.height <= 460)
            #expect(selector.height == (column == nil ? 128 : 240))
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
                #expect(rail.width == 128 && closed.width == 128)
                #expect(open.width == 392 && editor.width == 256)
                let stop = available == 86 ? 68.0 : (available == 220 ? 182.0 : 240)
                #expect(rail.height == stop && editor.height == stop)
                #expect(edge == .left ? rail.x == 0 && editor.x == 136 : rail.x == 264 && editor.x == 0)
                #expect(closed.height == stop)
                #expect(open.height == stop)
            }
        }
        let normal = DualSurfaceLayout(width: 240, height: 290,
            enabledModuleIDs: ids, favoriteButtonCount: 5, activeModuleID: BuiltinCatalog.memo,
            notesHeight: 9000, viewport: .init(width: 240, height: 290))
        #expect(normal.content.frame(for: BuiltinCatalog.memo)?.height == 144)
        #expect(normal.height == 280)
    }

    @Test func groupViewportKeepsTheSameOuterFrameForEveryCardCount() throws {
        let desktop = BuiltinCatalog.desktop
        let preferences = [ModulePreference(id: desktop, enabled: true)]
        let columns: [SurfaceEdge?] = [nil, .left, .right]
        for width in [240.0, 420.0] {
            for aspect in [16.0 / 9.0, 9.0 / 16.0] {
                let card = WorkbenchVisualPolicy.spaceCardSize(thickness: width,
                    displayAspectRatio: aspect, horizontal: false)
                let threshold = 68 + DualSurfacePolicy.boardGap + 144.0
                #expect(WorkbenchViewport.needsColumn(height: threshold - 1, width: width,
                    preferences: preferences, wasCompact: false, displayAspectRatio: aspect))
                #expect(!WorkbenchViewport.needsColumn(height: threshold, width: width,
                    preferences: preferences, wasCompact: false, displayAspectRatio: aspect))
                for groups in [1, 2, 8] {
                    let total = WorkbenchVisualPolicy.panelHeight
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
                        let expected = column == nil ? min(total, budget - region.y)
                            : WorkbenchButtonGrid.railLength(available: budget)
                        #expect(abs(region.height - expected) < 0.0001)
                        #expect(region == composition.workspaceViewport)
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
        #expect(!state.presentAutomatically(BuiltinCatalog.calendar, favoriteIDs: favorites))
        state.closeDomain()
        #expect(!state.presentAutomatically(BuiltinCatalog.calendar, favoriteIDs: favorites, preservingIntent: atDrop))
        #expect(state.activeModuleID == nil)
        #expect(state.presentAutomatically(BuiltinCatalog.calendar, favoriteIDs: favorites,
                                           preservingIntent: state.manualIntentRevision))
        #expect(state.activeModuleID == BuiltinCatalog.calendar && !state.manuallySelected)
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: favorites, interactionInProgress: true))
        #expect(state.activeModuleID == BuiltinCatalog.calendar)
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
        #expect(!state.overflowExpanded && state.activeModuleID == BuiltinCatalog.lyrics)
        // Only a real shortcut can request space in More.
        #expect(state.presentAutomatically(BuiltinCatalog.calendar, favoriteIDs: []))
        #expect(state.overflowExpanded)
        #expect(state.presentAutomatically(BuiltinCatalog.memo, favoriteIDs: []))
    }

    @Test @MainActor func adoptingAnOverflowArrivalKeepsTheTransientShortcutWithAnUncoveredWorkspace() {
        let favoriteIDs = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock, BuiltinCatalog.screenshots]
        let all = favoriteIDs + [BuiltinCatalog.voice, BuiltinCatalog.calendar]
        let preferences = all.map { ModulePreference(id: $0, enabled: true, pinned: favoriteIDs.contains($0)) }
        let state = DualSurfaceSelection()
        #expect(state.presentAutomatically(BuiltinCatalog.calendar, favoriteIDs: Set(favoriteIDs)))
        #expect(state.overflowExpanded)
        state.adoptCurrentDomain(BuiltinCatalog.calendar)
        state.collapseOverflow()

        let transientKey = DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: state.activeModuleID)
        #expect(transientKey == BuiltinCatalog.calendar)
        #expect(!DualSurfacePolicy.favorites(preferences).contains { $0.id == BuiltinCatalog.calendar })
        let layout = DualSurfaceLayout(width: 248, height: 700, enabledModuleIDs: all,
            favoriteButtonCount: favoriteIDs.count, activeModuleID: state.activeModuleID,
            overflowExpanded: state.overflowExpanded, showsActiveOverflowButton: transientKey != nil)
        #expect(layout.overflowBoard == nil)
        #expect(layout.content.frame(for: BuiltinCatalog.calendar) != nil)
        #expect(state.activeModuleID == BuiltinCatalog.calendar && state.manuallySelected)
    }

    @Test @MainActor func restoringAnAutomaticBoardDoesNotPromoteItToManual() {
        let state = DualSurfaceSelection()
        let favorites = Set(ids)
        #expect(state.presentAutomatically(BuiltinCatalog.calendar, favoriteIDs: favorites))
        state.setMinimized(true)
        state.setMinimized(false)
        #expect(state.activeModuleID == BuiltinCatalog.calendar && !state.manuallySelected)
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
        #expect(!manual.presentAutomatically(BuiltinCatalog.calendar, favoriteIDs: favorites))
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
