import AppKit
import Testing
@testable import LyricUI

@MainActor
struct ResponsiveLyricBoardTests {
    @Test(arguments: [CGFloat(124), 125.5, 132, 135.5, 136, 140, 144, 145, 160, 161, 180, 192])
    func revealedCueFitsBetweenSummaryAndTransport(height: CGFloat) {
        for font in [CGFloat(18), 20, 22] {
            for supplement in [false, true] {
                let layout = LyricPanelLayout.readingLayout(
                    for: "第一行\n第二行\n第三行\n第四行", fontSize: font, availableWidth: 212,
                    hasSupplement: supplement, controlsVisible: true, height: height)
                let top = (height - layout.viewportHeight) / 2 + layout.centerOffset
                let bottom = top + layout.viewportHeight
                let row = LyricPanelLayout.lineHeight(for: font)
                #expect(layout.contextRadius == 0)
                let inset = min(12, (height - 112) / 2)
                #expect(LyricPanelLayout.verticalInset(for: height) == inset)
                #expect(top >= inset + 34)
                #expect(bottom <= height - inset - 14 - 5 - 30)
                #expect(layout.viewportHeight >= row)
                #expect(layout.viewportHeight.truncatingRemainder(dividingBy: row) == 0)
                #expect(LyricPanelLayout.minimumReadingHeight == 124)
                if height == 144 {
                    #expect(top >= 12 + 34 + 4)
                    #expect(bottom <= height - 12 - 14 - 5 - 30 - 4)
                }
            }
        }
    }

    @Test(arguments: [CGFloat(160), 184, 185, 240, 320])
    func currentLineUsesBoardWidthAndKeepsWholeRows(width: CGFloat) {
        for large in [false, true] {
            let font = LyricPanelLayout.currentLineFontSize(width: width, largeText: large)
            #expect(font == (large ? 22 : width <= 184 ? 18 : 20))
            let row = LyricPanelLayout.lineHeight(for: font)
            for controls in [false, true] {
                let layout = LyricPanelLayout.readingLayout(for: String(repeating: "长句 ABC ", count: 40),
                    fontSize: font, availableWidth: width - 28, hasSupplement: true,
                    controlsVisible: controls, height: 144)
                #expect(layout.viewportHeight >= row)
                #expect(layout.viewportHeight.truncatingRemainder(dividingBy: row) == 0)
                #expect(layout.contextRadius == (controls ? 0 : 1))
                if !controls {
                    let used = 24 + 40 + 16 + 2 * layout.spacing + layout.viewportHeight
                    #expect(used + 2 * abs(layout.centerOffset) <= 144)
                }
            }
        }
    }

    @Test func revealingControlsDoesNotMoveASingleLine() {
        for height in [CGFloat(124), 125.5, 132, 135.5, 136, 140, 144, 145.5, 160, 192] {
            for font in [CGFloat(18), 20, 22] {
                for supplement in [false, true] {
                    let rest = LyricPanelLayout.readingLayout(for: "风", fontSize: font,
                        availableWidth: 212, hasSupplement: supplement, controlsVisible: false, height: height)
                    let hover = LyricPanelLayout.readingLayout(for: "风", fontSize: font,
                        availableWidth: 212, hasSupplement: supplement, controlsVisible: true, height: height)
                    let cueOffset = rest.centerOffset - (supplement ? 8 : 0)
                    #expect(cueOffset == hover.centerOffset)
                    #expect(rest.viewportHeight == hover.viewportHeight)
                }
            }
        }
    }

    @Test func restingBoardRetainsOnlyContextThatFits() {
        for height in [CGFloat(124), 125.5, 132, 135.5, 136, 144, 160, 180, 192] {
            for text in ["一句", "一句\n二句", String(repeating: "歌词 ", count: 40)] {
                for supplement in [false, true] {
                    let layout = LyricPanelLayout.readingLayout(for: text, fontSize: 22, availableWidth: 190,
                        hasSupplement: supplement, controlsVisible: false, height: height)
                    let context: CGFloat = layout.contextRadius == 2 ? 72 : 40
                    let spacing = layout.spacing * CGFloat(layout.contextRadius * 2)
                    let insets = 2 * LyricPanelLayout.verticalInset(for: height)
                    let consumed = insets + context + spacing + layout.viewportHeight + (supplement ? 16 : 0)
                    #expect(layout.contextRadius >= 1)
                    #expect(consumed + 2 * abs(layout.centerOffset) <= height)
                }
            }
        }
    }

    @Test func aLongLineAndItsMomentumOwnTheEntireGesture() {
        let wheel = LyricWheelSession()
        #expect(wheel.action(cueID: "A", offset: 0, limit: 42, delta: -30, phase: .began,
                             momentum: [], time: 1) == .scroll(30))
        #expect(wheel.action(cueID: "A", offset: 30, limit: 42, delta: -20, phase: .changed,
                             momentum: [], time: 1.05) == .scroll(42))
        #expect(wheel.action(cueID: "A", offset: 42, limit: 42, delta: -10, phase: .changed,
                             momentum: [], time: 1.1) == .none)
        #expect(wheel.action(cueID: "A", offset: 42, limit: 42, delta: -10, phase: [],
                             momentum: .changed, time: 1.2) == .none)
        #expect(wheel.action(cueID: "A", offset: 42, limit: 42, delta: -10, phase: .began,
                             momentum: [], time: 1.3) == .browse(1))
        // A newly mounted glyph view must not inherit the old event stream.
        #expect(wheel.action(cueID: "B", offset: 0, limit: 40, delta: -10, phase: .changed,
                             momentum: [], time: 1.4) == .none)
        #expect(wheel.action(cueID: "B", offset: 0, limit: 40, delta: -20, phase: [],
                             momentum: .began, time: 1.5) == .none)
        #expect(wheel.action(cueID: "B", offset: 0, limit: 40, delta: 10, phase: .began,
                             momentum: [], time: 1.6) == .browse(-1))
    }

    @Test func unphasedMouseWheelDoesNotSkipCuesInOneBurst() {
        let wheel = LyricWheelSession()
        #expect(wheel.action(cueID: "A", offset: 0, limit: 0, delta: -20, phase: [],
                             momentum: [], time: 1) == .browse(1))
        #expect(wheel.action(cueID: "B", offset: 0, limit: 0, delta: -20, phase: [],
                             momentum: [], time: 1.05) == .none)
        #expect(wheel.action(cueID: "B", offset: 0, limit: 0, delta: 20, phase: [],
                             momentum: [], time: 1.4) == .browse(-1))
    }
}
