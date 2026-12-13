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

    @Test func cameraExpansionUsesItsOriginalCellAndTwoBelowItOnEveryEdge() {
        for horizontal in [false, true] {
            for thickness in [68.0, 140, 192, 220, 320] {
                for count in 1...8 {
                    let idle = WorkbenchButtonGrid(count: count, horizontal: horizontal, thickness: thickness)
                    for index in 0..<count {
                        let grid = WorkbenchButtonGrid(count: count, horizontal: horizontal,
                                                       thickness: thickness, captureIndex: index)
                        let group = grid.frames[index]
                        #expect(group.x == idle.frames[index].x && group.y == idle.frames[index].y)
                        #expect(group.height == 176 && group.width == 56)
                        #expect(grid.width == idle.width && grid.frames.count == count)
                        var occupied = Set<Int>()
                        var previous = -1
                        for (offset, cell) in grid.frames.enumerated() {
                            let key = Int(cell.y * 1_000 + cell.x)
                            #expect(key > previous)
                            previous = key
                            #expect(occupied.insert(key).inserted)
                            if offset == index {
                                #expect(occupied.insert(key + 60_000).inserted)
                                #expect(occupied.insert(key + 120_000).inserted)
                            } else {
                                #expect(cell.width == 56 && cell.height == 56)
                            }
                            #expect(cell.x + cell.width + 6 <= grid.width)
                            #expect(cell.y + cell.height + 6 <= grid.height)
                        }
                    }
                }
            }
        }
    }

    @Test func cameraFitsTheActualSelectorAndTheImageBoardHasNoHeader() throws {
        let preferences = ids.map { ModulePreference(id: $0, enabled: true) }
        // At 240 pt the configured camera is on row two. The third mode
        // therefore needs row four, not just an extra cell in row two.
        // A notebook needs more height only while its own workspace is
        // active. During capture one complete 76 pt tray row suffices.
        let threshold = 248.0 + 8 + 76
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
            let minimum = (width < 248 ? 248.0 : 188.0) + 8 + 76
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
            #expect(selector.height == (column == nil ? 248 : 428))
            #expect(active.content.screenshots.y == (column == nil ? 256 : 0))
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
