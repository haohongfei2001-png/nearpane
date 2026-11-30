import Testing
@testable import NearpaneCore

struct QuickNotesLayoutTests {
    @Test func anIdleRecordBoardUsesOnlyItsNaturalPaperHeight() throws {
        let layout = LayoutComposer.compose(width: 240, height: 832, pinnedCount: 0, expanded: false,
            content: .toolsOnly, voiceEnabled: false, trayEnabled: false, notesHeight: 108,
            toolOrder: [BuiltinCatalog.memo])
        #expect(layout.additionalTools[BuiltinCatalog.memo]?.height == 108)
        #expect(layout.additionalTools[BuiltinCatalog.tasks] == nil)
        #expect(layout.contentHeight == 108)
        #expect(layout.collapsedTools.isEmpty)
        #expect(DisplaySettings().applyingWorkbenchVisualPolicy().sizeForm(width: 240, height: 150, content: .toolsOnly,
            voice: false, tray: false, notesHeight: 44, toolOrder: [BuiltinCatalog.memo]) == .full)
    }

    @Test func aLongDraftIsBoundedAndKeepsTheWindowViewport() throws {
        let order = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics,
                     BuiltinCatalog.memo, BuiltinCatalog.desktop]
        for width in [176.0, 240, 320] {
            for height in [220.0, 832, 1080] {
                let layout = LayoutComposer.compose(width: width, height: height, pinnedCount: 0, expanded: false,
                    lyricsHeight: 192, notesHeight: 10000, toolOrder: order)
                let note = try #require(layout.frame(for: BuiltinCatalog.memo))
                #expect(note.height >= 80 && note.height <= 280)
                #expect(layout.collapsedTools.isEmpty)
                #expect(layout.windowArea.height >= min(layout.spaceCardSize.height, height))
                let frames = order.compactMap { layout.frame(for: $0) }
                for (left, right) in zip(frames, frames.dropFirst()) {
                    #expect(left.y + left.height <= right.y)
                }
            }
        }
    }

    @Test func fullscreenReusesTheSamePaperWithoutAGhostTaskModule() throws {
        let rect = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "notes", frame: rect, visibleFrame: rect)
        let layout = try #require(FullscreenWorkspaceLayout(on: screen, settings: .init(),
            enabledModuleIDs: [BuiltinCatalog.memo], notesHeight: 108))
        #expect(layout.visibleModuleIDs == [BuiltinCatalog.memo])
        #expect(layout.content.frame(for: BuiltinCatalog.memo)?.height == 108)
        #expect(layout.content.windowArea.height == 0)
        #expect(layout.height == 108 + FullscreenWorkspaceLayout.headerHeight)
    }

    @Test func openingTasksKeepsTheSameBoardUsableUnderSpacePressure() throws {
        let order = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics,
                     BuiltinCatalog.memo, BuiltinCatalog.desktop]
        func compose(_ minimum: Double) -> SurfaceLayout {
            LayoutComposer.compose(width: 240, height: 832, pinnedCount: 0, expanded: false,
                trayRows: 2, lyricsHeight: 192, notesHeight: 280, notesMinimumHeight: minimum,
                toolOrder: order, spaceCount: 8)
        }
        let closed = compose(80), opened = compose(144)
        #expect(closed.frame(for: BuiltinCatalog.memo)?.height == 80)
        #expect(opened.frame(for: BuiltinCatalog.memo)?.height == 144)
        #expect(opened.collapsedTools.isEmpty && closed.collapsedTools.isEmpty)
        #expect(opened.spaceCardSize == closed.spaceCardSize)
        #expect(opened.windowArea.height >= opened.spaceCardSize.height)
        #expect(opened.contentHeight == 832)
        let note = try #require(opened.frame(for: BuiltinCatalog.memo))
        #expect(opened.windowArea.y > note.y + note.height)
    }
}
