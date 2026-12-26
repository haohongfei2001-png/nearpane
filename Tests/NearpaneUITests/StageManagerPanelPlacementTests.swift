import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

struct StageManagerPanelPlacementTests {
    private let visible = CGRect(x: 0, y: 0, width: 1470, height: 923)
    private let desired = CGRect(x: 1222, y: 8, width: 240, height: 907)

    // Real right-side icon/thumbnail pairs from native-stage-same-edge-ef71.
    // Their raw WindowServer bounds use a 956 pt, top-left-origin display.
    private let rightRail = [
        CGRect(x: 1411, y: 680, width: 66, height: 82), CGRect(x: 1354, y: 696, width: 100, height: 119),
        CGRect(x: 1411, y: 554, width: 66, height: 82), CGRect(x: 1367, y: 583, width: 88, height: 106),
        CGRect(x: 1411, y: 375, width: 66, height: 82), CGRect(x: 1323, y: 407, width: 138, height: 162),
        CGRect(x: 1411, y: 249, width: 66, height: 82), CGRect(x: 1385, y: 287, width: 70, height: 103),
        CGRect(x: 1411, y: 71, width: 66, height: 82), CGRect(x: 1343, y: 108, width: 112, height: 172)
    ]

    @Test func hoverDoesNotRepublishTheRailOrConsumeAnotherSlot() throws {
        var observer = StageManagerThumbnailObservation()
        let thumb = CGRect(x: 1350, y: 565, width: 100, height: 92)
        let first = observer.placementFrames([thumb], on: [visible])
        let slot = try #require(first.first)
        #expect(slot.contains(thumb.insetBy(dx: -12, dy: -12)))
        for amount in [1.0, 7, 13, 15, 3, 0, 15, 0] {
            let larger = thumb.insetBy(dx: -amount, dy: -amount)
            #expect(observer.placementFrames([larger], on: [visible]) == first)
        }
        #expect(observer.placementFrames([], on: [visible]) == first)
        #expect(observer.placementFrames([thumb.insetBy(dx: -11, dy: -11)], on: [visible]) == first)
        let added = thumb.offsetBy(dx: 0, dy: -160)
        let crowded = observer.placementFrames([thumb, added], on: [visible])
        #expect(crowded.count == 2)
        #expect(observer.placementFrames([thumb], on: [visible]) == crowded)
        #expect(observer.placementFrames([thumb], on: [visible]) == first)
        #expect(observer.placementFrames([], on: [visible.offsetBy(dx: -1600, dy: 0)]).isEmpty)
    }

    @Test func reservationUsesOnlyEligibleWindowsAndFitsTheUsableScreen() throws {
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 704)
        let panel = CGRect(x: 8, y: 8, width: 240, height: 688)
        var observer = StageManagerThumbnailObservation()
        let oversized = CGRect(x: 0, y: 230, width: 150, height: 370)
        let central = CGRect(x: 410, y: 122, width: 100, height: 100)
        // A transient WindowManager overlay must never become the reusable
        // slot of a smaller, valid thumbnail inside its bounds.
        #expect(observer.placementFrames([oversized, central], on: [screen]).isEmpty)
        let thumb = CGRect(x: 5, y: 250, width: 120, height: 330)
        let first = observer.placementFrames([thumb, central], on: [screen])
        let slot = try #require(first.first)
        #expect(first.count == 1 && slot.height == 362 && slot.contains(thumb))
        let band = StageManagerPanelPlacement.verticalBand(for: panel, in: screen, avoiding: first)
        #expect(band.minY == slot.maxY + 8 && band.maxY == panel.maxY)
        #expect(observer.placementFrames([thumb, central.offsetBy(dx: 34, dy: 22)], on: [screen]) == first)
        for _ in 0..<3 {
            #expect(observer.placementFrames([thumb.insetBy(dx: -15, dy: -15)], on: [screen]) == first)
        }
    }

    @Test func magnificationAcrossTheEdgeThresholdNeverReleasesAnOccupiedSlot() throws {
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 704)
        let thumb = CGRect(x: 778, y: 320, width: 240, height: 140)
        let hover = thumb.insetBy(dx: -14, dy: -14)
        var observer = StageManagerThumbnailObservation()
        // Only an existing reservation can qualify a frame beyond the quarter-width limit.
        #expect(observer.placementFrames([hover], on: [screen]).isEmpty)
        let slots = observer.placementFrames([thumb], on: [screen])
        let slot = try #require(slots.first)
        #expect(slot.contains(hover.intersection(screen)))
        for sample in [hover, hover, hover, thumb, hover, hover] {
            #expect(observer.placementFrames([sample], on: [screen]) == slots)
        }
        let panel = CGRect(x: 784, y: 8, width: 232, height: 688)
        let band = StageManagerPanelPlacement.verticalBand(for: panel, in: screen, avoiding: slots)
        #expect(band.minY == slot.maxY + 8 && band.maxY == panel.maxY)
    }

    @Test func rightRailLimitsHeightWithoutMovingTheWorkbenchInward() {
        let result = StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: rightRail)
        #expect(result == CGRect(x: 1222, y: 823, width: 240, height: 92))
        #expect(result.maxX == desired.maxX && result.maxY == desired.maxY)
        #expect(rightRail.allSatisfy { !result.intersects($0) })
        let shuffled = Array(rightRail.reversed()) + rightRail
        #expect(StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: shuffled) == result)
        #expect(StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: []) == desired)
    }

    @Test func leftRailAndNonzeroDisplayOriginsUseTheSameBudget() {
        func mirror(_ rect: CGRect) -> CGRect {
            CGRect(x: visible.maxX - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
        }
        for offset in [CGSize.zero, CGSize(width: -1700, height: 300), CGSize(width: 1800, height: -1100)] {
            func shifted(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: offset.width, dy: offset.height) }
            let original = shifted(mirror(desired))
            let rail = rightRail.map { shifted(mirror($0)) }
            let band = StageManagerPanelPlacement.verticalBand(for: original, in: shifted(visible), avoiding: rail)
            #expect(band == shifted(CGRect(x: 8, y: 823, width: 240, height: 92)))
        }
    }

    @Test func changingThumbnailCountReleasesOnlyTheSpaceThatActuallyCleared() {
        let heights = stride(from: 0, through: rightRail.count, by: 2).map { count in
            StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: Array(rightRail.dropFirst(count))).height
        }
        #expect(heights == [92, 218, 338, 517, 627, 907])
        let topOnly = StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: Array(rightRail.prefix(2)))
        #expect(topOnly.height == 92) // no inward shift or jump underneath the only thumbnail
    }

    @Test func centerAndBottomAnchorsRemainAtTheirOriginalCoordinates() {
        let rail = [CGRect(x: 1400, y: 600, width: 70, height: 160)]
        let bottom = StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: rail, anchor: .bottom)
        #expect(bottom == CGRect(x: 1222, y: 8, width: 240, height: 584))
        let center = StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: rail, anchor: .center)
        #expect(center.midY == desired.midY && center.maxY == bottom.maxY)
        #expect(center.minX == desired.minX && center.width == desired.width)
    }

    @Test func aCompleteButtonNeverConsumesTheRequiredClearance() {
        let rail = CGRect(x: 1400, y: 700, width: 70, height: 147)
        #expect(StageManagerPanelPlacement.anchoredVerticalBand(for: desired, in: visible, avoiding: [rail]) == nil)
        let result = StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: [rail], minimumHeight: 68)
        #expect(result.maxY == rail.minY - 8 && result.height >= 68)
        #expect(rail.minY - result.maxY == 8)
        let taller = rail.insetBy(dx: 0, dy: -2)
        let alternate = StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: [taller])
        #expect(alternate.maxY == taller.minY - 8)
        #expect(alternate.minX == desired.minX && alternate.width == desired.width)
        #expect(StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: []) == desired)
    }

    @Test func aNarrowerViewportCanKeepItsAnchorBeforeFallingBelowAThumbnail() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let thumbnail = CGRect(x: 1080, y: 750, width: 90, height: 150)
        let preferred = CGRect(x: 944, y: 0, width: 496, height: 900)
        #expect(StageManagerPanelPlacement.anchoredVerticalBand(
            for: preferred, in: screen, avoiding: [thumbnail]) == nil)
        let fallback = StageManagerPanelPlacement.verticalBand(for: preferred, in: screen, avoiding: [thumbnail])
        #expect(fallback.maxY == 742)

        // The 186 pt workspace plus the unchanged 76 pt column allocation
        // fits beside the thumbnail with the complete independent clearance.
        let narrowed = CGRect(x: 1178, y: 0, width: 262, height: 900)
        let anchored = try #require(StageManagerPanelPlacement.anchoredVerticalBand(
            for: narrowed, in: screen, avoiding: [thumbnail]))
        #expect(anchored == narrowed)
        #expect(anchored.maxX == preferred.maxX && anchored.maxY == preferred.maxY)
        // Keep numeric types equal: Swift Testing can otherwise select
        // AnyHashable equality for CGFloat/Double (swiftlang/swift#91221).
        #expect(Double(anchored.minX - thumbnail.maxX) == DesktopWorkArea.avoidanceClearance)
    }

    @Test func anEntirelyObstructedEdgeDoesNotInventAvailableSpace() {
        let rail = [0, 320, 640].map { CGRect(x: 1350, y: CGFloat($0), width: 120, height: 320) }
        let result = StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: rail)
        #expect(result.height == 0 && result.maxX == desired.maxX)
    }

    @Test func oppositeSideFractionalAndExactlyTouchingFramesStayPut() {
        let original = CGRect(x: 8.25, y: 594.5, width: 240.5, height: 320.25)
        #expect(StageManagerPanelPlacement.verticalBand(for: original, in: visible, avoiding: rightRail) == original)
        let rail = [CGRect(x: 0, y: 600, width: 100, height: 100)]
        let touchingGap = CGRect(x: 108, y: 600, width: 240, height: 200)
        #expect(StageManagerPanelPlacement.verticalBand(for: touchingGap, in: visible, avoiding: rail) == touchingGap)
    }

    @Test func invalidCentralOversizedAndOtherDisplayWindowsAreIgnored() {
        let screen = CGRect(x: -1600, y: 200, width: 1600, height: 900)
        let original = CGRect(x: -1592, y: 772, width: 240, height: 320)
        let ignored = [
            CGRect(x: -1590, y: 220, width: 1580, height: 860),
            CGRect(x: -1590, y: 210, width: 100, height: 880),
            CGRect(x: -900, y: 800, width: 100, height: 100),
            CGRect(x: 100, y: 800, width: 100, height: 100),
            CGRect(x: -1660, y: 800, width: 100, height: 100),
            CGRect(x: -1592, y: 772, width: 0, height: 100),
            CGRect(x: -1592, y: 772, width: -100, height: 100),
            CGRect(x: CGFloat.nan, y: 772, width: 100, height: 100),
            CGRect(x: -1592, y: CGFloat.infinity, width: 100, height: 100)
        ]
        var observer = StageManagerThumbnailObservation()
        #expect(observer.placementFrames(ignored, on: [screen]).isEmpty)
        #expect(StageManagerPanelPlacement.verticalBand(for: original, in: screen, avoiding: ignored) == original)
    }

    @Test func horizontalPanelsOnlyLoseWidthToThumbnailsInsideTheirHeight() {
        let screen = CGRect(x: -1000, y: 0, width: 1000, height: 800)
        for left in [true, false] {
            let rail = [
                CGRect(x: left ? -1000 : -200, y: 0, width: 200, height: 280),
                CGRect(x: left ? -1000 : -120, y: 280, width: 120, height: 280),
                CGRect(x: left ? -1000 : -72, y: 560, width: 72, height: 240)
            ]
            for (y, clearance) in [(600.0, 80.0), (568.0, 80.0), (567.0, 128.0), (8.0, 208.0)] {
                let original = CGRect(x: -992, y: y, width: 984, height: 180)
                let result = StageManagerPanelPlacement.availableWidth(for: original, in: screen, avoiding: rail)
                let x = screen.minX + (left ? clearance : 8)
                #expect(result == CGRect(x: x, y: y, width: screen.width - 8 - clearance, height: original.height))
                #expect(screen.contains(result) && rail.allSatisfy { !result.intersects($0) })
                #expect(StageManagerPanelPlacement.availableWidth(for: original, in: screen, avoiding: []) == original)
            }
        }
    }

    @Test func bothRailsAreConsideredWhenBoundingTheHorizontalViewport() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let original = CGRect(x: 8, y: 600, width: 984, height: 180)
        let rail = [0.0, 880.0].map { CGRect(x: $0, y: 480, width: 120, height: 320) }
        let result = StageManagerPanelPlacement.availableWidth(for: original, in: screen, avoiding: rail)
        #expect(result == CGRect(x: 128, y: 600, width: 744, height: 180))
    }

    @Test func conversionAcceptsOnlyVisibleSystemGeometryAndUsesTheMainScreenOrigin() {
        func row(_ bounds: CGRect, owner: String = "WindowManager", layer: Int = 0, alpha: Double = 1) -> [String: Any] {
            [kCGWindowOwnerName as String: owner, kCGWindowLayer as String: layer,
             kCGWindowAlpha as String: alpha, kCGWindowBounds as String: bounds.dictionaryRepresentation]
        }
        let bounds = CGRect(x: 1354, y: 141, width: 100, height: 119)
        let neighbour = bounds.offsetBy(dx: -2000, dy: -1300)
        let result = StageManagerThumbnailObservation.frames(in: [
            row(bounds), row(bounds, layer: 2), row(bounds, owner: "Editor"), row(bounds, alpha: 0),
            row(neighbour), row(.zero), [:]
        ], menuBarScreenTop: 956)
        #expect(result == [rightRail[1].offsetBy(dx: -2000, dy: 1300), rightRail[1]])
    }

    @Test func displayReorderingAndRemovalDoNotReleaseTheOtherScreensRail() {
        var observation = StageManagerThumbnailObservation()
        let left = visible.offsetBy(dx: -visible.width, dy: -300)
        let top = rightRail[1]
        let other = top.offsetBy(dx: -visible.width, dy: -300)
        let both = [other, top]
        #expect(observation.coalesced(both, on: [visible, left]) == both)
        #expect(observation.coalesced([], on: [left, visible]) == both)
        #expect(observation.coalesced(both, on: [visible, left]) == both)
        let remaining = observation.coalesced([], on: [visible])
        #expect(remaining == [top])
        let band = StageManagerPanelPlacement.verticalBand(for: desired, in: visible, avoiding: remaining)
        #expect(band.minY == top.maxY + 8)
        #expect(observation.coalesced([], on: [visible]).isEmpty)
    }

    @Test func transientReadDuringStageSwitchDoesNotReopenTheFullPanel() {
        var observation = StageManagerThumbnailObservation()
        let top = rightRail[1], lower = rightRail[3]
        let screens = [visible]
        #expect(observation.coalesced([top], on: screens) == [top])
        #expect(observation.coalesced([], on: screens) == [top])
        #expect(observation.coalesced([top], on: screens) == [top])
        #expect(observation.coalesced([lower], on: screens) == [top, lower])
        #expect(observation.coalesced([lower], on: screens) == [lower])
        #expect(observation.coalesced([], on: screens) == [lower])
        #expect(observation.coalesced([], on: screens).isEmpty)
        #expect(observation.coalesced([top], on: screens) == [top])
        #expect(observation.coalesced([], on: [visible.offsetBy(dx: 800, dy: 0)]).isEmpty)
    }
}
