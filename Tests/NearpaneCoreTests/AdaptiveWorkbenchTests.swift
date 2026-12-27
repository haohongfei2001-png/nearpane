import Testing
@testable import NearpaneCore

struct AdaptiveWorkbenchTests {
    private let ids = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.calendar,
                       BuiltinCatalog.screenshots, BuiltinCatalog.clock]

    @Test func customSizesAlwaysRoundDownToWholeKeys() {
        for request in 0...420 {
            let value = Double(request)
            let vertical = WorkbenchButtonGrid.railLength(available: 700, manual: value)
            let horizontal = WorkbenchButtonGrid.snapped(value, minimum: 240)
            #expect(vertical == Double(124 + max(0, (request - 124) / 58) * 58))
            #expect(horizontal == Double(240 + max(0, (request - 240) / 58) * 58))
        }
        #expect(WorkbenchButtonGrid.railLength(available: 500, manual: 239) == 182)
        #expect(WorkbenchButtonGrid.railLength(available: 500) == 240)
        #expect(WorkbenchButtonGrid.railLength(available: 239, manual: 298) == 182)
        #expect(WorkbenchButtonGrid.railLength(available: 500, manual: 298) == 298)
    }

    @Test func everyScrollStopShowsOnlyWholeKeysOnOneAxis() {
        for vertical in [false, true] {
            for capacity in (vertical ? 2 : 4)...7 {
                let visible = Double(capacity * 58 + 8)
                for count in 1...9 {
                    let grid = WorkbenchButtonGrid(count: count, horizontal: vertical, thickness: visible)
                    let axis = vertical ? grid.height : grid.width
                    #expect((vertical ? grid.width : grid.height) == 68)
                    #expect(axis == Double(max(count, capacity) * 58 + 8))
                    #expect(grid.frames.count == count)
                    #expect(grid.frames.allSatisfy { $0.width == 56 && $0.height == 56 && (vertical ? $0.x : $0.y) == 6 })
                    let origins = grid.frames.map { vertical ? $0.y : $0.x }
                    #expect(origins[0] + origins[count - 1] + 56 == axis)
                    for offset in stride(from: 0.0, through: axis - visible, by: 58) {
                        let margin = grid.scrollInset(in: visible)
                        let start = offset + margin, end = offset + visible - margin
                        let shown = origins.filter { $0 < end && $0 + 56 > start }
                        #expect(shown.count == min(count, capacity))
                        #expect(shown.allSatisfy { $0 >= start && $0 + 56 <= end })
                    }
                }
            }
        }
    }

    @Test func compactCaptureFitsAllThreeTargetsWithoutPaging() throws {
        for count in 0...8 {
            for camera in 0..<max(1, count) {
                let grid = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68,
                    captureIndex: camera, transposedLength: 240, railViewportHeight: 124)
                #expect(grid.width == 68 && grid.height == 124)
                #expect(grid.frames.count == 3)
                #expect(grid.captureSlots(reserving: nil) == [0, 1, 2])
                #expect(grid.frames.allSatisfy { $0.width == 36 && $0.height == 36 && $0.x == 16 })
                #expect(grid.frames.map(\.y) == [6, 44, 82])
                #expect(grid.scrollInset(in: 124) == 0)
            }
        }
    }

    @Test func menuCaptureKeepsAllModesWhenVoiceUsesTheStartingPosition() {
        for slot in 0..<4 {
            let grid = WorkbenchButtonGrid(count: 4, horizontal: true, thickness: 240, captureIndex: slot)
            #expect(grid.captureSlots(reserving: slot) == Array(0..<4).filter { $0 != slot })
        }
    }

    @Test func captureAtNormalSizeKeepsPointerOverTheLaunchMode() throws {
        for count in 1...4 {
            for vertical in [false, true] {
                let idle = WorkbenchButtonGrid(count: count, horizontal: vertical, thickness: 240)
                for camera in 0..<count {
                    let cover = WorkbenchButtonGrid(count: count, horizontal: vertical, thickness: 240,
                                                    captureIndex: camera)
                    let slot = try #require(cover.captureSlot)
                    #expect(cover.frames[slot] == idle.frames[camera])
                    #expect(cover.captureSlots(reserving: nil).count == 3)
                    #expect(cover.width == idle.width && cover.height == idle.height)
                    #expect(cover.frames.allSatisfy { $0.width == 56 && $0.height == 56 })
                }
            }
        }
    }

    @Test func everyDomainSharesTheSameDefaultFrameAndKeepsTheSelectorInPlace() throws {
        let all = ids + [BuiltinCatalog.voice, BuiltinCatalog.desktop, BuiltinCatalog.lyrics]
        for edge in SurfaceEdge.allCases {
            for column in [nil, SurfaceEdge.left, .right] {
                let width = edge.isHorizontal && column == nil ? 1100.0 : 240.0
                let vertical = edge.isHorizontal || column != nil
                let view = WorkbenchViewport(width: width, height: 800, column: column)
                var reference: SurfaceRect?
                for id in all {
                    for count in [1, 2, 4, 7] {
                        let layout = DualSurfaceLayout(width: width, height: 800, enabledModuleIDs: all,
                            buttonCount: count, activeModuleID: id,
                            captureSessionActive: id == BuiltinCatalog.screenshots,
                            voiceCompact: true, trayRows: 1, lyricsHeight: 220,
                            notesHeight: 9000, edge: edge, spaceCount: count, viewport: view)
                        let frame = try #require(layout.content.frame(for: id))
                        let board = try #require(layout.buttonBoard)
                        #expect(frame == layout.workspaceViewport)
                        #expect(frame.width == 240 && frame.height == (vertical ? 240 : 144))
                        #expect(board.width == (vertical ? 68 : 240))
                        #expect(board.height == (vertical ? 240 : 68))
                        if let reference { #expect(frame == reference) }
                        reference = frame
                    }
                }
            }
        }
    }

    @Test func shorteningRailNeverChangesManualSizeOrWorkspaceAlignment() throws {
        var settings = DisplaySettings()
        settings.notebookHeight = 298
        for side in [SurfaceEdge.left, .right] {
            for height in [298.0, 239, 124, 370] {
                let view = WorkbenchViewport(width: 256, height: height, column: side)
                let layout = DualSurfaceLayout(width: 256, height: height, settings: settings,
                    enabledModuleIDs: ids, buttonCount: 1, activeModuleID: BuiltinCatalog.memo,
                    viewport: view)
                let rail = try #require(layout.buttonBoard)
                let frame = try #require(layout.workspaceViewport)
                let expected = height >= 298 ? 298.0 : height >= 182 ? 182.0 : 124.0
                #expect(rail.height == expected && frame.height == expected)
                #expect(rail.y == frame.y && frame.width == 256 && layout.width == 332)
                #expect(side == .left ? frame.x == 76 : rail.x == 264)
                #expect(settings.notebookHeight == 298)
            }
        }
    }

    @Test func pressureUsesOneStripEvenWithPlaybackAndExtraButtons() {
        for count in 1...9 {
            let prefs = (0..<count).map { ModulePreference(id: String($0), enabled: true) }
            func column(_ height: Double, _ compact: Bool) -> Bool {
                WorkbenchViewport.needsColumn(height: height, width: 240, preferences: prefs, wasCompact: compact)
            }
            #expect(column(199, false))
            #expect(!column(200, false))
            #expect(column(200, true))
            #expect(!column(224, true))
        }
    }

    @Test @MainActor func automaticRevealRequiresIdleAndCannotReplayAnOlderDropAfterExplicitSelection() {
        let state = DualSurfaceSelection()
        let atDrop = state.manualIntentRevision
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics, interactionInProgress: true))
        #expect(state.activeModuleID == nil)
        state.selectManually(BuiltinCatalog.memo)
        #expect(!state.presentAutomatically(BuiltinCatalog.calendar))
        state.closeDomain()
        #expect(!state.presentAutomatically(BuiltinCatalog.calendar, preservingIntent: atDrop))
        #expect(state.activeModuleID == nil)
        #expect(state.presentAutomatically(BuiltinCatalog.calendar,
                                           preservingIntent: state.manualIntentRevision))
        #expect(state.activeModuleID == BuiltinCatalog.calendar && !state.manuallySelected)
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics, interactionInProgress: true))
        #expect(state.activeModuleID == BuiltinCatalog.calendar)
        #expect(state.presentAutomatically(BuiltinCatalog.lyrics))
    }

    @Test @MainActor func aMenuChoiceCannotBeDisplacedByLateAutomaticContent() {
        let state = DualSurfaceSelection()
        let revision = state.manualIntentRevision
        state.selectManually(BuiltinCatalog.tasks)
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics,
                                             preservingIntent: revision))
        #expect(state.activeModuleID == BuiltinCatalog.tasks && state.manuallySelected)
        state.toggle(BuiltinCatalog.memo)
        #expect(state.activeModuleID == BuiltinCatalog.memo)
        state.toggle(BuiltinCatalog.memo)
        #expect(state.activeModuleID == nil)
    }

    @Test @MainActor func restoringAnAutomaticBoardDoesNotPromoteItToManual() {
        let state = DualSurfaceSelection()
        #expect(state.presentAutomatically(BuiltinCatalog.calendar))
        state.setMinimized(true)
        state.setMinimized(false)
        #expect(state.activeModuleID == BuiltinCatalog.calendar && !state.manuallySelected)
        #expect(state.presentAutomatically(BuiltinCatalog.lyrics))
        #expect(state.activeModuleID == BuiltinCatalog.lyrics)
    }

    @Test @MainActor func endingAutomaticLyricsWhileMinimizedDoesNotRestoreAnEmptyBoard() {
        let automatic = DualSurfaceSelection()
        #expect(automatic.presentAutomatically(BuiltinCatalog.lyrics))
        automatic.setMinimized(true)
        automatic.endAutomaticPresentation(BuiltinCatalog.lyrics)
        automatic.setMinimized(false)
        #expect(automatic.activeModuleID == nil)

        let manual = DualSurfaceSelection()
        manual.selectManually(BuiltinCatalog.lyrics)
        manual.setMinimized(true)
        manual.endAutomaticPresentation(BuiltinCatalog.lyrics)
        manual.setMinimized(false)
        #expect(manual.activeModuleID == BuiltinCatalog.lyrics && manual.manuallySelected)
        #expect(!manual.presentAutomatically(BuiltinCatalog.calendar))
    }

    @Test @MainActor func closingANewerBoardFromTheRailDoesNotRestoreTheOldBoard() {
        let state = DualSurfaceSelection()
        state.selectManually(BuiltinCatalog.memo)
        state.setMinimized(true)
        state.toggle(BuiltinCatalog.tasks)
        state.toggle(BuiltinCatalog.tasks)
        #expect(state.activeModuleID == nil && state.prefersColumn)
        state.setMinimized(false)
        #expect(state.activeModuleID == nil)
    }

    @Test @MainActor func explicitMinimizationIgnoresBackgroundArrivals() {
        let state = DualSurfaceSelection(activeModuleID: BuiltinCatalog.memo)
        state.setMinimized(true)
        #expect(state.activeModuleID == nil)
        #expect(!state.presentAutomatically(BuiltinCatalog.lyrics))
        state.toggle(BuiltinCatalog.memo)
        #expect(state.activeModuleID == BuiltinCatalog.memo)
        state.toggle(BuiltinCatalog.tasks)
        #expect(state.activeModuleID == BuiltinCatalog.tasks)
        state.toggle(BuiltinCatalog.tasks)
        #expect(state.prefersColumn && state.activeModuleID == nil)
        state.reconcile(availableModuleIDs: [BuiltinCatalog.tasks])
        state.setMinimized(false)
        #expect(state.activeModuleID == nil)
    }
}
