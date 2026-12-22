import Testing
@testable import NearpaneCore

struct SidebarVisualV2LayoutTests {
    private let tools = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics]
    private func layout(_ count: Int, height: Double = 958) -> SurfaceLayout {
        LayoutComposer.compose(width: 240, height: height, pinnedCount: 0, expanded: false,
            trayRows: 2, lyricsHeight: 192, toolOrder: tools, spaceCount: count)
    }

    @Test func dailyToolsAndThreeSpacesFitWithoutCompressingAnyPanel() {
        let full = layout(3)
        #expect(full.voice.height == 144)
        #expect(full.screenshots.height == 144)
        #expect(full.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
        #expect(full.spaceCardSize == .init(width: 240, height: 142))
        #expect(full.windowArea.height == 442)
        #expect(full.contentHeight == 950)
        #expect(full.collapsedTools.isEmpty)
        #expect(full.voice.y == 0 && full.screenshots.y == 152)
        #expect(full.windowArea.y == 508)
    }

    @Test func moreSpacesCloseIdleContentRowsThenScrollStableCards() {
        let four = layout(4), five = layout(5), eight = layout(8)
        for value in [four, five, eight] {
            #expect(value.voice.height == 80 && value.screenshots.height == 76)
            #expect(value.collapsedTools.isEmpty)
            #expect(value.contentHeight == 958)
        }
        // Pressure closes defined idle content states; the mature lyric board
        // keeps its complete lines and controls instead of losing arbitrary points.
        for value in [four, five, eight] {
            #expect(value.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
            #expect(value.windowArea.height == 582)
        }
        for value in [layout(1), layout(3), four, five, eight] {
            #expect(value.spaceCardSize == .init(width: 240, height: 142))
        }
        // Three whole cards plus a glimpse of the next one, without scaling. The
        // actual controls stay directly available instead of becoming launchers.
        #expect(eight.windowArea.height > 3 * 142 + 2 * 8)
        #expect(eight.windowArea.height < 4 * 142 + 3 * 8)
    }

    @Test func fullBoardsKeepCompleteLyricControlsAndOneNormalSpaceCard() {
        let order = tools + [BuiltinCatalog.memo, BuiltinCatalog.clock, BuiltinCatalog.desktop]
        func compose(_ count: Int, height: Double = 940, lyrics: Double = 192) -> SurfaceLayout {
            LayoutComposer.compose(width: 240, height: height, pinnedCount: 0, expanded: false,
                trayRows: 2, lyricsHeight: lyrics, notesHeight: 128,
                toolOrder: order, edge: .right, spaceCount: count)
        }
        let noSpaces = compose(0), three = compose(3), eight = compose(8)
        #expect(three.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
        #expect(three.windowArea.height == 436 && three.windowArea.y == 504)
        #expect(three.contentHeight == 940)
        #expect(eight.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
        #expect(eight.windowArea.height == 436 && eight.contentHeight == 940)
        #expect(noSpaces.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
        #expect(noSpaces.voice.height == 144 && noSpaces.screenshots.height == 144)
        for value in [three, eight, compose(3, height: 914), compose(3, height: 913), compose(3, height: 500)] {
            #expect(value.spaceCardSize == .init(width: 240, height: 142))
            #expect(value.voice.height == 80 && value.screenshots.height == 76)
            #expect(value.frame(for: BuiltinCatalog.memo)?.height == 80)
            #expect(value.frame(for: BuiltinCatalog.clock)?.height == 32)
            #expect(value.collapsedTools.isEmpty)
        }
        let exact = compose(3, height: 946), below = compose(3, height: 945)
        #expect(exact.frame(for: BuiltinCatalog.lyrics)?.height == 192 && exact.windowArea.height == 442)
        #expect(below.frame(for: BuiltinCatalog.lyrics)?.height == 192 && below.windowArea.height == 441)
        let tiny = compose(3, height: 500)
        #expect(tiny.frame(for: BuiltinCatalog.lyrics)?.height == 192)
        #expect(tiny.windowArea.height == 142 && tiny.contentHeight == 646)
        // Existing compact/no-lyrics content is never expanded to this minimum.
        #expect(compose(8, lyrics: 104).frame(for: BuiltinCatalog.lyrics)?.height == 104)
        let noSong = compose(8, lyrics: 0)
        #expect(noSong.frame(for: BuiltinCatalog.lyrics) == nil)
    }

    @Test func pausedVoiceKeepsItsBoardWithoutRequiringCaptureToRestart() {
        for edge in [SurfaceEdge.right, .bottom] {
            let value = LayoutComposer.compose(width: edge.isHorizontal ? 1800 : 240,
                height: edge.isHorizontal ? 192 : 958, pinnedCount: 0, expanded: false,
                content: .toolsOnly, voiceEnabled: true, trayEnabled: false, voiceCompact: true,
                toolOrder: [BuiltinCatalog.voice], edge: edge, spaceCount: 0)
            #expect(value.collapsedTools.isEmpty)
            #expect(edge.isHorizontal ? value.voice.width == 192 : value.voice.height == 144)
        }
    }

    @Test func voiceEditingGrowsTheOriginalBoardAndPreservesSpaceGeometry() {
        let order = tools + [BuiltinCatalog.memo, BuiltinCatalog.desktop]
        func compose(_ minimum: Double) -> SurfaceLayout {
            LayoutComposer.compose(width: 240, height: 832, pinnedCount: 0, expanded: false,
                trayRows: 2, lyricsHeight: 192, notesHeight: 108, voiceMinimumHeight: minimum,
                toolOrder: order, spaceCount: 8)
        }
        let reading = compose(80), editing = compose(144), finished = compose(80)
        #expect(reading.voice.height == 80 && editing.voice.height == 144)
        #expect(editing.voice.x == reading.voice.x && editing.voice.y == reading.voice.y)
        #expect(editing.spaceCardSize == reading.spaceCardSize)
        #expect(editing.collapsedTools.isEmpty && editing.contentHeight == 832)
        #expect(finished == reading)
    }

    @Test func horizontalIdlePaperAndPausedTranscriptKeepTheirNaturalReadingWidths() throws {
        let order = tools + [BuiltinCatalog.memo, BuiltinCatalog.clock]
        let value = LayoutComposer.compose(width: 1888, height: 192, pinnedCount: 0, expanded: false,
            content: .toolsOnly, voiceCompact: true, trayRows: 2, lyricsHeight: 192, notesHeight: 108,
            toolOrder: order, edge: .bottom, spaceCount: 0)
        #expect(value.voice == .init(width: 192, height: 192))
        #expect(value.frame(for: BuiltinCatalog.memo)?.width == 176)
        #expect(value.collapsedTools.isEmpty)
        #expect(value.contentWidth == 830)
        #expect(value.windowArea.width == 0)
        let last = try #require(value.frame(for: BuiltinCatalog.clock))
        #expect(value.contentWidth == last.x + last.width)
    }

    @Test func horizontalNotesAlwaysRetainAnEditableReadingWidth() {
        // Even an old 44pt request becomes a direct paper surface, never an
        // icon or text preview that needs a second interaction surface.
        let widths = [44.0: 176.0, 108: 176, 168: 208, 260: 240]
        for (height, width) in widths {
            let value = LayoutComposer.compose(width: 1888, height: 192, pinnedCount: 0, expanded: false,
                content: .toolsOnly, voiceEnabled: false, trayEnabled: false, notesHeight: height,
                toolOrder: [BuiltinCatalog.memo], edge: .top, spaceCount: 0)
            #expect(value.frame(for: BuiltinCatalog.memo) == .init(width: width, height: 192))
            #expect(value.contentWidth == width)
            #expect(value.collapsedTools.isEmpty)
        }
    }

    @Test func horizontalPressureUsesDiscreteContentStatesWithoutScalingControls() throws {
        let order = tools + [BuiltinCatalog.memo, BuiltinCatalog.clock]
        // Current paper Notes with a short draft and one unfinished task.
        func compose(_ width: Double) -> SurfaceLayout {
            LayoutComposer.compose(width: width, height: 192, pinnedCount: 0, expanded: false,
                content: .toolsOnly, voiceCompact: false, trayRows: 2, lyricsHeight: 192, notesHeight: 172.5,
                toolOrder: order, edge: .bottom, spaceCount: 0)
        }
        let natural = compose(1888), fitted = compose(902), overflowing = compose(790)
        #expect(natural.contentWidth == 910 && natural.voice.width == 240)
        #expect(fitted.contentWidth == 862 && fitted.voice.width == 192)
        #expect(fitted.frame(for: BuiltinCatalog.memo)?.width == 208)
        let clock = try #require(fitted.frame(for: BuiltinCatalog.clock))
        #expect(clock.x + clock.width == 862)
        #expect(overflowing.voice.width == 192)
        #expect(overflowing.frame(for: BuiltinCatalog.memo)?.width == 160)
        #expect(overflowing.contentWidth == 814)
        for value in [natural, fitted, overflowing] {
            #expect(value.collapsedTools.isEmpty)
            #expect(value.screenshots.width == 126)
            #expect(value.frame(for: BuiltinCatalog.lyrics)?.width == 224)
            #expect(value.frame(for: BuiltinCatalog.clock)?.width == 80)
            #expect(value.windowArea.width == 0)
        }
    }

    @Test func horizontalPressureKeepsAllBoardsDirectlyUsableBeforeScrollingSpaces() {
        let order = tools + [BuiltinCatalog.memo, BuiltinCatalog.clock, BuiltinCatalog.desktop]
        var card: SurfaceRect?
        for count in [1, 2, 3, 5, 8] {
            let value = LayoutComposer.compose(width: 1888, height: 192, pinnedCount: 0, expanded: false,
                voiceCompact: true, trayRows: 2, lyricsHeight: 192, notesHeight: 108,
                toolOrder: order, edge: .bottom, spaceCount: count,
                usage: .init(trayHasContent: true, activeTools: [BuiltinCatalog.lyrics]))
            if let card { #expect(value.spaceCardSize == card) }
            card = value.spaceCardSize
            if count <= 3 {
                #expect(value.voice.width == 192)
                #expect(value.screenshots.width == 126)
                #expect(value.frame(for: BuiltinCatalog.memo)?.width == 176)
                #expect(value.frame(for: BuiltinCatalog.lyrics)?.width == 224)
                #expect(value.windowArea.width == Double(count) * value.spaceCardSize.width + Double(count - 1) * 8)
                #expect(value.collapsedTools.isEmpty)
            } else {
                #expect(value.voice.width == 192)
                #expect(value.screenshots.width == 126)
                #expect(value.frame(for: BuiltinCatalog.memo)?.width == 160)
                #expect(value.frame(for: BuiltinCatalog.lyrics)?.width == 224)
                #expect(value.windowArea.width == 1062)
                #expect(value.contentWidth == 1888)
                #expect(value.collapsedTools.isEmpty)
            }
        }
    }

    @Test(arguments: [SurfaceEdge.top, .bottom])
    func horizontalScreenshotColumnOpensInwardAtItsNormalCellWidth(edge: SurfaceEdge) {
        for rows in 0...4 {
            let value = LayoutComposer.compose(width: 900, height: 192, pinnedCount: 0, expanded: false,
                content: .trayOnly, voiceEnabled: false, trayRows: rows,
                toolOrder: [BuiltinCatalog.screenshots], edge: edge, spaceCount: 0)
            // A standalone row contains two images; the 192pt column shows two
            // complete 63pt images, with the remaining sequence reachable by scroll.
            let height = rows == 0 ? 52.0 : 144.0
            #expect(value.screenshots == .init(x: 0, y: edge == .bottom ? 192 - height : 0,
                width: 126, height: height))
            #expect(value.contentWidth == 126 && value.collapsedTools.isEmpty)
        }
    }

    @Test func absenceOfSpacesOrLyricsLeavesNoPhantomRegion() {
        let noSpaces = layout(0)
        #expect(noSpaces.windowArea.height == 0)
        #expect(noSpaces.contentHeight == 496)
        #expect(noSpaces.collapsedTools.isEmpty)
        let idle = LayoutComposer.compose(width: 240, height: 958, pinnedCount: 0, expanded: false,
            content: .toolsOnly, trayRows: 2, lyricsHeight: 0, toolOrder: tools, spaceCount: 0)
        #expect(idle.frame(for: BuiltinCatalog.lyrics) == nil)
        #expect(idle.contentHeight == 296)
    }

    @Test func edgeChangesReflowWithoutRotatingContentOrChangingUserOrder() throws {
        let order = [BuiltinCatalog.lyrics, BuiltinCatalog.desktop, BuiltinCatalog.voice, BuiltinCatalog.screenshots]
        for edge in SurfaceEdge.allCases {
            let horizontal = edge.isHorizontal
            let value = LayoutComposer.compose(width: horizontal ? 1888 : 240, height: horizontal ? 192 : 958,
                pinnedCount: 0, expanded: false, trayRows: 2, lyricsHeight: 192, toolOrder: order,
                edge: edge, spaceCount: 2)
            let frames = try order.map { try #require(value.frame(for: $0)) }
            for (first, second) in zip(frames, frames.dropFirst()) {
                #expect(horizontal ? first.x + first.width < second.x : first.y + first.height < second.y)
            }
            for (id, frame) in zip(order, frames) {
                #expect(horizontal ? frame.height == (id == BuiltinCatalog.screenshots ? 144 : 192) : frame.width == 240)
            }
            #expect(value.isHorizontal == horizontal)
            #expect(value.spaceCardSize.height == (horizontal ? 192 : 142))
        }
    }

    @Test func horizontalWarehouseFitsItsLatestRowsAtEitherEdgeWithoutStretchingIntoHistory() throws {
        let cases: [(Double, [Double])] = [(36, [36, 36, 36]), (96, [52, 75, 75]),
                                          (192, [52, 144, 144]), (280, [52, 144, 213])]
        for edge in [SurfaceEdge.top, .bottom] {
            for (thickness, heights) in cases {
                for rows in [0, 1, 2] {
                    for withMusic in [false, true] {
                        let order = [BuiltinCatalog.screenshots] + (withMusic ? [BuiltinCatalog.lyrics] : [])
                        let value = LayoutComposer.compose(width: 900, height: thickness, pinnedCount: 0, expanded: false,
                            content: .toolsOnly, voiceEnabled: false, trayRows: rows,
                            lyricsHeight: withMusic ? 192 : 0, toolOrder: order, edge: edge, spaceCount: 0)
                        let tray = value.screenshots
                        let expectedHeight = heights[rows]
                        #expect(tray.width == 126 && tray.height == expectedHeight)
                        #expect(edge == .top ? tray.y == 0 : tray.y + tray.height == thickness)
                        #expect(tray.y >= 0 && tray.y + tray.height <= thickness)
                        // Only the card viewport changes; panel thickness and
                        // its persistent desktop reservation are independent.
                        #expect(value.contentHeight == thickness)
                        if withMusic {
                            let music = try #require(value.frame(for: BuiltinCatalog.lyrics))
                            #expect(music.height == thickness && music.width == 224 && music.y == 0)
                            #expect(music.x - (tray.x + tray.width) == WorkbenchVisualPolicy.moduleGap)
                        } else {
                            #expect(value.additionalTools.isEmpty && value.contentWidth == 126 && tray.x == 0)
                        }
                    }
                }
            }
        }
    }

    @Test func trayFeedbackOwnsItsHeightWithoutChangingMusicOrEntryGeometry() throws {
        for edge in [SurfaceEdge.left, .right, .top, .bottom] {
            for rows in [0, 1, 2] {
                for withMusic in [false, true] {
                    let horizontal = edge.isHorizontal
                    let value = LayoutComposer.compose(width: horizontal ? 900 : 240, height: horizontal ? 192 : 900,
                        pinnedCount: 0, expanded: false, content: .toolsOnly, voiceEnabled: false,
                        trayRows: rows, trayFeedbackHeight: 40, lyricsHeight: withMusic ? 192 : 0,
                        toolOrder: [BuiltinCatalog.screenshots] + (withMusic ? [BuiltinCatalog.lyrics] : []),
                        edge: edge, spaceCount: 0)
                    let tray = value.screenshots
                    #expect(tray.height == (rows == 0 ? 92 : (horizontal ? 184 : (rows == 1 ? 116 : 184))))
                    #expect(tray.width == (horizontal ? 126 : 240))
                    #expect(edge == .bottom ? tray.y + tray.height == 192 : tray.y == 0)
                    if withMusic {
                        let music = try #require(value.frame(for: BuiltinCatalog.lyrics))
                        #expect(music.height == 192 && music.width == (horizontal ? 224 : 240))
                        #expect(horizontal ? music.x - tray.x - tray.width == 8 : music.y - tray.y - tray.height == 8)
                    }
                }
            }
        }
        let pressured = LayoutComposer.compose(width: 240, height: 300, pinnedCount: 0, expanded: false,
            voiceEnabled: false, trayRows: 2, trayFeedbackHeight: 40, lyricsHeight: 192,
            toolOrder: [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.desktop])
        #expect(pressured.screenshots.height == 116) // Existing 76pt content minimum plus the separate footer.
        let horizontal = LayoutComposer.compose(width: 900, height: 160, pinnedCount: 0, expanded: false,
            content: .trayOnly, voiceEnabled: false, trayRows: 2, trayFeedbackHeight: 40,
            toolOrder: [BuiltinCatalog.screenshots], edge: .top, spaceCount: 0)
        #expect(horizontal.screenshots.height == 115 && horizontal.screenshots.width == 126)
    }

    @Test func portraitSecondaryUsesPortraitCanvasesAndScrollsAlongItsEdge() {
        let value = LayoutComposer.compose(width: 1048, height: 192, pinnedCount: 0, expanded: false,
            content: .spacesOnly, voiceEnabled: false, trayEnabled: false,
            edge: .bottom, spaceCount: 10, displayAspectRatio: 9.0 / 16.0)
        #expect(value.spaceCardSize == .init(width: 115, height: 192))
        #expect(value.windowArea == .init(width: 1048, height: 192))
        #expect(value.voice.width == 0 && value.screenshots.width == 0)
        #expect(value.additionalTools.isEmpty)
        #expect(value.contentWidth == 1048)
    }

    @Test func aThinnerHorizontalBarRetainsTheLyricBoardForInternalScrolling() {
        let value = LayoutComposer.compose(width: 1200, height: 160, pinnedCount: 0, expanded: false,
            content: .toolsOnly, voiceEnabled: false, trayEnabled: false,
            lyricsHeight: 192, toolOrder: [BuiltinCatalog.lyrics], edge: .bottom, spaceCount: 0)
        #expect(value.collapsedTools.isEmpty)
        #expect(value.frame(for: BuiltinCatalog.lyrics) == .init(width: 224, height: 160))
        let noLyrics = LayoutComposer.compose(width: 1200, height: 160, pinnedCount: 0, expanded: false,
            content: .toolsOnly, voiceEnabled: false, trayEnabled: false,
            lyricsHeight: 104, toolOrder: [BuiltinCatalog.lyrics], edge: .bottom, spaceCount: 0)
        #expect(noLyrics.collapsedTools.isEmpty)
    }

    @Test func pressureDoesNotChangeSavedSettingsAndExpandedSamplesDoNotResizeCards() {
        var settings = DisplaySettings().applyingWorkbenchVisualPolicy()
        settings.measures[.panelWidth] = .init(280)
        let original = settings
        let a = LayoutComposer.compose(width: 280, height: 700, pinnedCount: 1, expanded: false,
            settings: settings, trayRows: 2, lyricsHeight: 192, toolOrder: tools, spaceCount: 8)
        let b = LayoutComposer.compose(width: 280, height: 700, pinnedCount: 1, expanded: true,
            settings: settings, trayRows: 2, lyricsHeight: 192, toolOrder: tools, spaceCount: 8)
        #expect(settings == original)
        #expect(a.voice == b.voice && a.screenshots == b.screenshots && a.windowArea == b.windowArea)
        #expect(a.spaceCardSize == b.spaceCardSize)
    }
}
