import Foundation
import Testing
@testable import NearpaneUI

struct StageManagerPanelPlacementTests {
    private let visible = CGRect(x: 0, y: 0, width: 1470, height: 923)
    private let desired = CGRect(x: 1222, y: 595, width: 240, height: 320)

    // WindowManager geometry from native-stage-same-edge-ef71, converted from
    // WindowServer's top-left coordinates using that display's 956pt height.
    private let rightRail = [
        CGRect(x: 1411, y: 680, width: 66, height: 82), CGRect(x: 1354, y: 696, width: 100, height: 119),
        CGRect(x: 1411, y: 554, width: 66, height: 82), CGRect(x: 1367, y: 583, width: 88, height: 106),
        CGRect(x: 1411, y: 375, width: 66, height: 82), CGRect(x: 1323, y: 407, width: 138, height: 162),
        CGRect(x: 1411, y: 249, width: 66, height: 82), CGRect(x: 1385, y: 287, width: 70, height: 103),
        CGRect(x: 1411, y: 71, width: 66, height: 82), CGRect(x: 1343, y: 108, width: 112, height: 172)
    ]

    private func hasGap(_ panel: CGRect, from rectangles: [CGRect], in screen: CGRect) -> Bool {
        rectangles.allSatisfy { rectangle in
            let occupied = rectangle.intersection(screen).insetBy(dx: -8, dy: -8)
            return panel.maxX <= occupied.minX || panel.minX >= occupied.maxX
                || panel.maxY <= occupied.minY || panel.minY >= occupied.maxY
        }
    }

    @Test func observedRightRailUsesTheNearestFullSizeFreePosition() {
        let result = StageManagerPanelPlacement.frame(desired, in: visible, avoiding: rightRail, horizontal: false)
        #expect(result == CGRect(x: 1106, y: 595, width: 240, height: 320))
        #expect(result.size == desired.size && visible.contains(result))
        #expect(hasGap(result, from: rightRail, in: visible))
        #expect(StageManagerPanelPlacement.frame(desired, in: visible, avoiding: rightRail, horizontal: false) == result)
        #expect(StageManagerPanelPlacement.frame(desired, in: visible, avoiding: [], horizontal: false) == desired)
    }

    @Test func leftRailMirrorsTheSamePlacementWithoutChangingSize() {
        func mirror(_ rect: CGRect) -> CGRect {
            CGRect(x: visible.maxX - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
        }
        let original = mirror(desired), rail = rightRail.map(mirror)
        let result = StageManagerPanelPlacement.frame(original, in: visible, avoiding: rail, horizontal: false)
        #expect(result == CGRect(x: 124, y: 595, width: 240, height: 320))
        #expect(result.size == original.size && hasGap(result, from: rail, in: visible))
    }

    @Test func aFreeSlotAlongTheSameEdgeTakesPriorityOverAnInwardMove() {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let original = CGRect(x: 8, y: 572, width: 240, height: 320)
        let rail = [CGRect(x: 8, y: 700, width: 140, height: 160)]
        let result = StageManagerPanelPlacement.frame(original, in: screen, avoiding: rail, horizontal: false)
        #expect(result == CGRect(x: 8, y: 372, width: 240, height: 320))
        #expect(hasGap(result, from: rail, in: screen))
    }

    @Test func topAndBottomHorizontalPanelsKeepTheirVerticalPosition() {
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
        for (y, railY) in [(772.0, 700.0), (8.0, 0.0)] {
            let original = CGRect(x: 8, y: y, width: 500, height: 120)
            let rail = [CGRect(x: 8, y: railY, width: 140, height: 160)]
            let result = StageManagerPanelPlacement.frame(original, in: screen, avoiding: rail, horizontal: true)
            #expect(result == CGRect(x: 156, y: y, width: 500, height: 120))
            #expect(hasGap(result, from: rail, in: screen))
        }
    }

    @Test func negativeAndNonzeroDisplayOriginsUseTheSameGlobalGeometry() {
        for offset in [CGSize(width: -1700, height: 300), CGSize(width: 1800, height: -1100)] {
            let screen = CGRect(x: 0, y: 0, width: 1200, height: 900).offsetBy(dx: offset.width, dy: offset.height)
            let original = CGRect(x: 8, y: 572, width: 240, height: 320).offsetBy(dx: offset.width, dy: offset.height)
            let rail = [CGRect(x: 8, y: 700, width: 140, height: 160).offsetBy(dx: offset.width, dy: offset.height)]
            let result = StageManagerPanelPlacement.frame(original, in: screen, avoiding: rail, horizontal: false)
            #expect(result == CGRect(x: 8, y: 372, width: 240, height: 320).offsetBy(dx: offset.width, dy: offset.height))
            #expect(hasGap(result, from: rail, in: screen))
        }
    }

    @Test func anUnobstructedFrameIsPreservedExactly() {
        let original = CGRect(x: 8.25, y: 594.5, width: 240.5, height: 320.25)
        #expect(StageManagerPanelPlacement.frame(original, in: visible, avoiding: rightRail, horizontal: false) == original)
        #expect(StageManagerPanelPlacement.frame(desired, in: visible, avoiding: [], horizontal: false) == desired)
        let rail = [CGRect(x: 0, y: 600, width: 100, height: 100)]
        let touchingGap = CGRect(x: 108, y: 600, width: 240, height: 200)
        #expect(StageManagerPanelPlacement.frame(touchingGap, in: visible, avoiding: rail, horizontal: false) == touchingGap)
    }

    @Test func invalidCentralOversizedAndOtherDisplayWindowsDoNotDisplaceThePanel() {
        let screen = CGRect(x: -1600, y: 200, width: 1600, height: 900)
        let original = CGRect(x: -1592, y: 772, width: 240, height: 320)
        let ignored = [
            CGRect(x: -1590, y: 220, width: 1580, height: 860), // Main window, not a thumbnail.
            CGRect(x: -1590, y: 210, width: 100, height: 880),
            CGRect(x: -900, y: 800, width: 100, height: 100),
            CGRect(x: 100, y: 800, width: 100, height: 100),
            CGRect(x: -1660, y: 800, width: 100, height: 100), // Centre belongs to the neighbouring screen.
            CGRect(x: -1592, y: 772, width: 0, height: 100),
            CGRect(x: -1592, y: 772, width: -100, height: 100),
            CGRect(x: CGFloat.nan, y: 772, width: 100, height: 100),
            CGRect(x: -1592, y: CGFloat.infinity, width: 100, height: 100)
        ]
        #expect(StageManagerPanelPlacement.frame(original, in: screen, avoiding: ignored, horizontal: false) == original)
    }

    @Test func widthFallbackIgnoresWiderThumbnailsOutsideTheBoardHeight() {
        let screen = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        for left in [true, false] {
            let rail = [
                CGRect(x: left ? -1000 : -200, y: 0, width: 200, height: 280),
                CGRect(x: left ? -1000 : -120, y: 280, width: 120, height: 280),
                CGRect(x: left ? -1000 : -72, y: 560, width: 72, height: 240)
            ]
            // At 568 pt the panel exactly clears the middle thumbnail's
            // safety gap. One point lower and both rectangles must count.
            for (y, clearance) in [(600.0, 80.0), (568.0, 80.0), (567.0, 128.0)] {
                let original = CGRect(x: -992, y: y, width: 984, height: 180)
                let result = StageManagerPanelPlacement.frame(original, in: screen, avoiding: rail, horizontal: true)
                let x = screen.minX + (left ? clearance : 0)
                #expect(result == CGRect(x: x, y: y, width: screen.width - clearance, height: original.height))
                #expect(screen.contains(result) && hasGap(result, from: rail, in: screen))
                #expect(StageManagerPanelPlacement.frame(original, in: screen, avoiding: [], horizontal: true) == original)
            }
        }
    }

    @Test func onlyViewportWidthChangesWhenNoFullSizePositionExists() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let original = CGRect(x: 8, y: 600, width: 984, height: 180)
        let rail = [0.0, 880.0].flatMap { x in
            [CGRect(x: x, y: 0, width: 120, height: 240), CGRect(x: x, y: 240, width: 120, height: 240),
             CGRect(x: x, y: 480, width: 120, height: 320)]
        }
        let result = StageManagerPanelPlacement.frame(original, in: screen, avoiding: rail, horizontal: true)
        #expect(result == CGRect(x: 128, y: 600, width: 744, height: 180))
        #expect(result.height == original.height && screen.contains(result))
        #expect(hasGap(result, from: rail, in: screen))
        #expect(StageManagerPanelPlacement.frame(original, in: screen, avoiding: [], horizontal: true) == original)
    }
}
