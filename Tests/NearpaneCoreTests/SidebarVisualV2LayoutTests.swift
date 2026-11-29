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

    @Test func moreSpacesStowToolsBeforeScrollingTheirOwnStableCards() {
        let four = layout(4), five = layout(5), eight = layout(8)
        #expect(four.voice.height == 80 && four.screenshots.height == 44)
        #expect(four.additionalTools[BuiltinCatalog.lyrics]?.height == 192)
        #expect(four.collapsedTools == [BuiltinCatalog.screenshots])
        for value in [five, eight] {
            #expect(value.voice.height == 44 && value.screenshots.height == 44)
            #expect(value.additionalTools[BuiltinCatalog.lyrics]?.height == 44)
            #expect(value.collapsedTools == Set(tools))
        }
        #expect(five.windowArea.height == 742 && five.contentHeight == 902)
        #expect(eight.windowArea.height == 798 && eight.contentHeight == 958)
        for value in [layout(1), layout(3), four, five, eight] {
            #expect(value.spaceCardSize == .init(width: 240, height: 142))
        }
        // Five whole cards plus a visible part of the next one, without scaling.
        #expect(eight.windowArea.height > 5 * 142 + 4 * 8)
        #expect(eight.windowArea.height < 6 * 142 + 5 * 8)
    }

    @Test func pausedVoiceRetainsAnExpandEntryWithoutRequiringCaptureToRestart() {
        for edge in [SurfaceEdge.right, .bottom] {
            let value = LayoutComposer.compose(width: edge.isHorizontal ? 1800 : 240,
                height: edge.isHorizontal ? 192 : 958, pinnedCount: 0, expanded: false,
                content: .toolsOnly, voiceEnabled: true, trayEnabled: false, voiceCompact: true,
                toolOrder: [BuiltinCatalog.voice], edge: edge, spaceCount: 0)
            #expect(value.collapsedTools.contains(BuiltinCatalog.voice))
            #expect(edge.isHorizontal ? value.voice.width == 192 : value.voice.height == 44)
        }
    }

    @Test func horizontalIdlePaperAndPausedTranscriptKeepTheirNaturalReadingWidths() throws {
        let order = tools + [BuiltinCatalog.memo, BuiltinCatalog.clock]
        let value = LayoutComposer.compose(width: 1888, height: 192, pinnedCount: 0, expanded: false,
            content: .toolsOnly, voiceCompact: true, trayRows: 2, lyricsHeight: 192, notesHeight: 108,
            toolOrder: order, edge: .bottom, spaceCount: 0)
        #expect(value.voice == .init(width: 192, height: 192))
        #expect(value.frame(for: BuiltinCatalog.memo)?.width == 176)
        #expect(value.collapsedTools == [BuiltinCatalog.voice])
        #expect(value.contentWidth == 920)
        #expect(value.windowArea.width == 0)
        let last = try #require(value.frame(for: BuiltinCatalog.clock))
        #expect(value.contentWidth == last.x + last.width)
    }

    @Test func horizontalNotesUseTheirCurrentContentAndRetainTheCompressedEntry() {
        // 108 is the current idle paper; 44 remains a legacy/compressed request,
        // not the idle state of the owner-approved Notes paper presentation.
        let widths = [44.0: 64.0, 108: 176, 168: 208, 260: 240]
        for (height, width) in widths {
            let value = LayoutComposer.compose(width: 1888, height: 192, pinnedCount: 0, expanded: false,
                content: .toolsOnly, voiceEnabled: false, trayEnabled: false, notesHeight: height,
                toolOrder: [BuiltinCatalog.memo], edge: .top, spaceCount: 0)
            #expect(value.frame(for: BuiltinCatalog.memo) == .init(width: width, height: 192))
            #expect(value.contentWidth == width)
            #expect(value.collapsedTools.contains(BuiltinCatalog.memo) == (height == 44))
        }
    }

    @Test func horizontalToolsOnlyYieldEightPointsBeforeClippingTheLastTool() throws {
        let order = tools + [BuiltinCatalog.memo, BuiltinCatalog.clock]
        // Current paper Notes with a short draft and one unfinished task.
        func compose(_ width: Double) -> SurfaceLayout {
            LayoutComposer.compose(width: width, height: 192, pinnedCount: 0, expanded: false,
                content: .toolsOnly, voiceCompact: false, trayRows: 2, lyricsHeight: 192, notesHeight: 172.5,
                toolOrder: order, edge: .bottom, spaceCount: 0)
        }
        let natural = compose(1888), fitted = compose(992), overflowing = compose(880)
        #expect(natural.contentWidth == 1000 && natural.voice.width == 240)
        #expect(fitted.contentWidth == 992 && fitted.voice.width == 232)
        #expect(fitted.frame(for: BuiltinCatalog.memo)?.width == 208)
        let clock = try #require(fitted.frame(for: BuiltinCatalog.clock))
        #expect(clock.x + clock.width == 992)
        #expect(overflowing.voice.width == 192)
        #expect(overflowing.frame(for: BuiltinCatalog.memo)?.width == 160)
        #expect(overflowing.contentWidth == 904)
        for value in [natural, fitted, overflowing] {
            #expect(value.collapsedTools.isEmpty)
            #expect(value.screenshots.width == 216)
            #expect(value.frame(for: BuiltinCatalog.lyrics)?.width == 224)
            #expect(value.frame(for: BuiltinCatalog.clock)?.width == 80)
            #expect(value.windowArea.width == 0)
        }
    }

    @Test func horizontalPressureStillStowsToolsBeforeChangingTheSpacesViewport() {
        let order = tools + [BuiltinCatalog.memo, BuiltinCatalog.clock, BuiltinCatalog.desktop]
        var card: SurfaceRect?
        for count in [1, 2, 3, 5, 8] {
            let value = LayoutComposer.compose(width: 1888, height: 192, pinnedCount: 0, expanded: false,
                voiceCompact: true, trayRows: 2, lyricsHeight: 192, notesHeight: 108,
                toolOrder: order, edge: .bottom, spaceCount: count)
            if let card { #expect(value.spaceCardSize == card) }
            card = value.spaceCardSize
            if count <= 2 {
                #expect(value.voice.width == 192)
                #expect(value.screenshots.width == 216)
                #expect(value.frame(for: BuiltinCatalog.memo)?.width == 176)
                #expect(value.frame(for: BuiltinCatalog.lyrics)?.width == 224)
                #expect(value.windowArea.width == Double(count) * value.spaceCardSize.width + Double(count - 1) * 8)
                #expect(value.collapsedTools == [BuiltinCatalog.voice])
            } else if count == 3 {
                // The full combination no longer fits once the idle paper is
                // included: tighten Notes and stow the tray, not the Space cards.
                #expect(value.voice.width == 192)
                #expect(value.screenshots.width == 64)
                #expect(value.frame(for: BuiltinCatalog.memo)?.width == 160)
                #expect(value.frame(for: BuiltinCatalog.lyrics)?.width == 224)
                #expect(value.windowArea.width == 3 * value.spaceCardSize.width + 16)
                #expect(value.collapsedTools == [BuiltinCatalog.voice, BuiltinCatalog.screenshots])
                #expect(value.contentWidth < 1888)
            } else {
                #expect(value.voice.width == 128)
                #expect(value.screenshots.width == 64)
                #expect(value.frame(for: BuiltinCatalog.lyrics)?.width == 64)
                #expect(value.windowArea.width == 1444)
                #expect(value.contentWidth == 1888)
            }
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
            #expect(frames.allSatisfy { horizontal ? $0.height == 192 : $0.width == 240 })
            #expect(value.isHorizontal == horizontal)
            #expect(value.spaceCardSize.height == (horizontal ? 192 : 142))
        }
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

    @Test func aThinnerHorizontalBarStowsLyricsInsteadOfClippingItsHoverControls() {
        let value = LayoutComposer.compose(width: 1200, height: 160, pinnedCount: 0, expanded: false,
            content: .toolsOnly, voiceEnabled: false, trayEnabled: false,
            lyricsHeight: 192, toolOrder: [BuiltinCatalog.lyrics], edge: .bottom, spaceCount: 0)
        #expect(value.collapsedTools == [BuiltinCatalog.lyrics])
        #expect(value.frame(for: BuiltinCatalog.lyrics) == .init(width: 64, height: 160))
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
