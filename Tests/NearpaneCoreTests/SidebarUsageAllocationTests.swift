import Testing
@testable import NearpaneCore

struct SidebarUsageAllocationTests {
    let order = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics,
                 BuiltinCatalog.memo, BuiltinCatalog.desktop]
    let usingBoards = SidebarUsageState(voiceInUse: true, trayHasContent: true,
        activeTools: [BuiltinCatalog.lyrics, BuiltinCatalog.memo])

    @Test func prioritiesUseCurrentDomainFactsAndDoNotConfuseEmptyTrayActivityWithContent() {
        let emptyOperation = SidebarUsageState(trayInUse: true)
        #expect(emptyOperation.priority(of: BuiltinCatalog.screenshots) == 3)
        #expect(SidebarUsageState().priority(of: BuiltinCatalog.screenshots) == 5)
        #expect(usingBoards.priority(of: BuiltinCatalog.voice) == 1)
        #expect(usingBoards.priority(of: BuiltinCatalog.screenshots) == 2)
        #expect(usingBoards.priority(of: BuiltinCatalog.memo) == 3)
        #expect(usingBoards.priority(of: BuiltinCatalog.desktop) == 4)
    }

    @Test func independentFileAndTaskActivityDoesNotActivateTheScreenshotOrNotebookBoards() {
        let fileContent = SidebarUsageState(fileHasContent: true)
        #expect(fileContent.priority(of: BuiltinCatalog.files) == 2)
        #expect(fileContent.priority(of: BuiltinCatalog.screenshots) == 5)
        #expect(SidebarUsageState(fileInUse: true).priority(of: BuiltinCatalog.files) == 3)
        #expect(usingBoards.priority(of: BuiltinCatalog.files) == 5)
        let editingTask = SidebarUsageState(activeTools: [BuiltinCatalog.tasks])
        #expect(editingTask.priority(of: BuiltinCatalog.tasks) == 3)
        #expect(editingTask.priority(of: BuiltinCatalog.memo) == 5)
        #expect(editingTask.priority(of: BuiltinCatalog.files) == 5)
    }

    @Test(arguments: SurfaceEdge.allCases)
    func workingVoiceKeepsNormalExtentAsSpacesGrowAndDisappear(edge: SurfaceEdge) {
        for count in [0, 1, 3, 8, 3, 0] {
            let value = LayoutComposer.compose(width: edge.isHorizontal ? 1100 : 240,
                height: edge.isHorizontal ? 192 : 750, pinnedCount: 0, expanded: false,
                voiceCompact: true, trayRows: 2, lyricsHeight: 192, notesHeight: 128,
                toolOrder: order, edge: edge, spaceCount: count, usage: usingBoards)
            #expect(edge.isHorizontal ? value.voice.width == 240 : value.voice.height == 144)
            #expect(value.spaceCardSize == WorkbenchVisualPolicy.spaceCardSize(thickness: edge.isHorizontal ? 192 : 240,
                displayAspectRatio: 16.0 / 9.0, horizontal: edge.isHorizontal))
            #expect(value.frame(for: BuiltinCatalog.lyrics)?.height == 192)
            #expect(value.collapsedTools.isEmpty)
        }
    }

    @Test func spacesYieldBeforeCurrentToolsAndPopulatedTrayYieldsLast() {
        func layout(_ height: Double) -> SurfaceLayout {
            LayoutComposer.compose(width: 240, height: height, pinnedCount: 0, expanded: false,
                trayRows: 2, lyricsHeight: 192, notesHeight: 128, toolOrder: order,
                spaceCount: 8, usage: usingBoards)
        }
        let enough = layout(900), memoCompact = layout(750), trayCompact = layout(670), tiny = layout(500)
        #expect(enough.voice.height == 144 && enough.screenshots.height == 144)
        #expect(enough.frame(for: BuiltinCatalog.memo)?.height == 128)
        #expect(enough.windowArea.height < 8 * 142 + 7 * 8)
        #expect(memoCompact.frame(for: BuiltinCatalog.memo)?.height == 80)
        #expect(memoCompact.screenshots.height == 144)
        #expect(trayCompact.screenshots.height == 76)
        for value in [enough, memoCompact, trayCompact, tiny] {
            #expect(value.voice.height == 144)
            #expect(value.frame(for: BuiltinCatalog.lyrics)?.height == 192)
            #expect(value.windowArea.height >= 142)
            #expect([76.0, 144.0].contains(value.screenshots.height))
        }
        #expect(tiny.contentHeight > 500) // accessible outer scroll, no shrinking controls
    }

    @Test func idleVoiceYieldsBeforeSpacesButAnActiveNotebookKeepsItsMinimum() {
        let usage = SidebarUsageState(trayHasContent: true, activeTools: [BuiltinCatalog.memo])
        let value = LayoutComposer.compose(width: 240, height: 650, pinnedCount: 0, expanded: false,
            trayRows: 2, notesHeight: 240, notesMinimumHeight: 144,
            toolOrder: [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo],
            spaceCount: 8, usage: usage)
        #expect(value.voice.height == 80)
        #expect(value.screenshots.height == 144)
        #expect((value.frame(for: BuiltinCatalog.memo)?.height ?? 0) >= 144)
        #expect(value.spaceCardSize == .init(width: 240, height: 142))
    }

    @Test func allocationNeverReordersUserModulesOrChangesTheirSharedThickness() throws {
        let reordered = [BuiltinCatalog.desktop, BuiltinCatalog.lyrics, BuiltinCatalog.voice, BuiltinCatalog.screenshots]
        for edge in SurfaceEdge.allCases {
            let layout = LayoutComposer.compose(width: edge.isHorizontal ? 1200 : 240,
                height: edge.isHorizontal ? 192 : 750, pinnedCount: 0, expanded: false,
                trayRows: 2, lyricsHeight: 192, toolOrder: reordered, edge: edge,
                spaceCount: 8, usage: usingBoards)
            let frames = try reordered.map { try #require(layout.frame(for: $0)) }
            for (before, after) in zip(frames, frames.dropFirst()) {
                #expect(edge.isHorizontal ? before.x + before.width < after.x : before.y + before.height < after.y)
            }
            if edge.isHorizontal {
                #expect(layout.contentHeight == 192)
                for (module, frame) in zip(reordered, frames) {
                    if module == BuiltinCatalog.screenshots {
                        #expect(frame.height == 144)
                        #expect(edge == .top ? frame.y == 0 : frame.y + frame.height == layout.contentHeight)
                    } else {
                        #expect(frame.height == layout.contentHeight)
                    }
                }
            } else {
                #expect(layout.contentWidth == 240)
                #expect(frames.allSatisfy { $0.width == layout.contentWidth })
            }
        }
    }
}
