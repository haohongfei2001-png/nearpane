import Foundation
import Testing
@testable import NearpaneCore

@Suite(.serialized)
struct LayoutTests {
    // The old "all spare height belongs to Spaces" assertions were superseded
    // by the owner-approved V2 intrinsic length and stable thumbnail policy.
    @Test func oneSpaceUsesOnlyTheContentItNeeds() {
        let result = LayoutComposer.compose(width: 240, height: 900, pinnedCount: 0, expanded: false)
        #expect(result.voice.height == 144 && result.screenshots.height == 52)
        #expect(result.windowArea.height == 142)
        #expect(result.windowArea.y == 216)
        #expect(result.contentHeight == 358)
    }

    @Test func reorderedToolsKeepTheirOwnHeightsWithoutAReservedBlankSection() {
        let order = [BuiltinCatalog.memo, BuiltinCatalog.voice, BuiltinCatalog.screenshots]
        for paused in [false, true] {
            for rows in 0...2 {
                let layout = LayoutComposer.compose(width: 240, height: 900, pinnedCount: 0, expanded: false,
                    voiceCompact: paused, trayRows: rows, toolOrder: order)
                #expect(layout.additionalTools[BuiltinCatalog.memo] == .init(width: 240, height: 128))
                #expect(layout.voice.y == 136 && layout.voice.height == 144)
                #expect(layout.screenshots.y == layout.voice.y + layout.voice.height + 8)
                #expect(layout.screenshots.height == (rows == 0 ? 52 : (rows == 1 ? 76 : 144)))
                #expect(layout.windowArea.y == layout.screenshots.y + layout.screenshots.height + 12)
                #expect(layout.windowArea.y + layout.windowArea.height == layout.contentHeight)
            }
        }
    }

    @Test func overlayDoesNotChangeTheUnderlyingLayout() {
        let base = LayoutComposer.compose(width: 240, height: 864, pinnedCount: 2, expanded: false)
        let expanded = LayoutComposer.compose(width: 240, height: 864, pinnedCount: 2, expanded: true)
        #expect(base.voice == expanded.voice && base.screenshots == expanded.screenshots)
        #expect(base.desktop == expanded.desktop && base.spaceCardSize == expanded.spaceCardSize)
        #expect(expanded.expanded != nil)
        #expect(expanded.expanded!.y >= expanded.windowArea.y)
    }

    @Test func invalidAndTinySurfaceSizesStayFiniteAndNonnegative() {
        for (w, h) in [(0.0, 0.0), (-10, -10), (.nan, .infinity), (8, 8)] {
            let layout = LayoutComposer.compose(width: w, height: h, pinnedCount: 3, expanded: true)
            for rect in [layout.voice, layout.screenshots, layout.desktop, layout.expanded!] {
                #expect(rect.x.isFinite && rect.y.isFinite && rect.width.isFinite && rect.height.isFinite)
                #expect(rect.width >= 0 && rect.height >= 0)
            }
        }
    }

    @Test func windowsFollowOnlyPresentedTools() {
        for voice in [false, true] {
            for tray in [false, true] {
                let layout = LayoutComposer.compose(width: 240, height: 900, pinnedCount: 0,
                    expanded: false, voiceEnabled: voice, trayEnabled: tray)
                let toolCount = [voice, tray].filter { $0 }.count
                let expectedStart = (voice ? 144.0 : 0) + (tray ? 52.0 : 0)
                    + (toolCount > 1 ? 8 : 0) + (toolCount > 0 ? 12 : 0)
                #expect(layout.windowArea.y == expectedStart)
                #expect(layout.windowArea.height == 142)
            }
        }
        let secondary = LayoutComposer.compose(width: 240, height: 900, pinnedCount: 0,
            expanded: false, content: .spacesOnly, spaceCount: 2)
        #expect(secondary.moduleRail == nil && secondary.windowArea == .init(width: 240, height: 292))
    }

    @Test func defaultEdgesUseVisibleAreaAndRecommendedWidth() {
        let screen = ScreenGeometry(id: "main", frame: .init(width: 1440, height: 900),
                                    visibleFrame: .init(x: 0, y: 40, width: 1440, height: 830))
        let right = SurfacePlacement.resolve(screens: [screen], preferredID: nil, edge: .right)
        #expect(right?.width == 240)
        #expect(right.map { screen.visibleFrame.geometry.intersection($0.geometry) == $0.geometry } == true)
        #expect((SurfacePlacement.resolve(screens: [screen], preferredID: nil, edge: .left)?.x ?? .infinity) < (right?.x ?? 0))
    }

    @Test func testRotatedNegativeOriginAndMissingDisplayFallback() {
        let main = ScreenGeometry(id: "main", frame: .init(width: 1440, height: 900), visibleFrame: .init(width: 1440, height: 860))
        let rotated = ScreenGeometry(id: "portrait", frame: .init(x: -1080, y: -400, width: 1080, height: 1920),
                                     visibleFrame: .init(x: -1080, y: -370, width: 1080, height: 1890))
        let result = SurfacePlacement.resolve(screens: [main, rotated], preferredID: "portrait", edge: .left)
        #expect(result?.width == 240)
        #expect(result.map { rotated.visibleFrame.geometry.intersection($0.geometry) == $0.geometry } == true)
        #expect(SurfacePlacement.resolve(screens: [main], preferredID: "portrait", edge: .right)?.width == 240)
        #expect(SurfacePlacement.resolve(screens: [], preferredID: "portrait", edge: .right) == nil)
    }
}
