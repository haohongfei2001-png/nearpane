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
