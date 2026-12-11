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
