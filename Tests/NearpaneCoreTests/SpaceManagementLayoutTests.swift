import Foundation
import Testing
@testable import NearpaneCore

struct SpaceManagementLayoutTests {
    private typealias Layout = SpaceManagementLayout
    private let gap = DesktopWorkArea.avoidanceClearance
    private let area = SurfaceRect(x: -1200, y: 33, width: 1000 + DesktopWorkArea.avoidanceClearance, height: 800)
    private let normal = Layout.Size.flexible(minimum: .init(width: 240, height: 180))

    @Test(arguments: SurfaceEdge.allCases)
    func splitStaysInsideTheActualReservationOnEveryEdge(_ edge: SurfaceEdge) throws {
        let screen = ScreenGeometry(id: "display", frame: .init(width: 1440, height: 900),
                                    visibleFrame: .init(y: 30, width: 1440, height: 840))
        var configuration = HostConfiguration()
        configuration.edge = edge
        let panel: SurfaceRect
        switch edge {
        case .left: panel = .init(y: 330, width: 201.5, height: 240)
        case .right: panel = .init(x: 1238.5, y: 330, width: 201.5, height: 240)
        case .top: panel = .init(x: 600, y: 669, width: 240, height: 201)
        case .bottom: panel = .init(x: 600, y: 30, width: 240, height: 201)
        }
        let reservations = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
                                                                  presentationFrames: [screen.id: panel])
        let reservation = try #require(reservations.first)
        let work = reservation.ordinary
        let plan = try #require(Layout(workArea: work, first: normal, second: normal))
        #expect(plan.axis == .horizontal)
        #expect(abs(plan.first.width - plan.second.width) <= 1)
        #expect(plan.first.x == work.x)
        #expect(plan.second.geometry.maxX == work.geometry.maxX)
        #expect(plan.first.geometry.maxX + gap == plan.second.x)
        for frame in [plan.first, plan.second] {
            #expect(!reservation.overlapsReservedStrip(frame))
            #expect(frame.y == work.y && frame.height == work.height)
        }
    }

    @Test(arguments: [SurfaceEdge.top, .bottom])
    func displacedRailAvoidsBothHalvesWithoutReservingItsEntireTravel(edge: SurfaceEdge) throws {
        let bounds = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "display", frame: bounds, visibleFrame: bounds)
        var configuration = HostConfiguration()
        configuration.edge = edge
        let docked = SurfaceRect(x: 686, y: edge == .top ? 660 : 0, width: 68, height: 240)
        var moved = docked
        moved.y += edge == .top ? -86 : 86
        let reservations = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: [screen.id: docked], displacedRails: [screen.id: moved])
        let reservation = try #require(reservations.first)
        let rail = try #require(reservation.displacedRail)
        #expect(rail.y == (edge == .top ? 86 : 574))
        let area = reservation.ordinary
        let previous = try #require(Layout(workArea: area, first: normal, second: normal))
        let current = try #require(Layout(workArea: area, first: normal, second: normal, avoiding: rail))
        for frame in [previous.first, previous.second] {
            let overlap = try #require(frame.geometry.intersection(rail.geometry))
            #expect(overlap.width == 30 && overlap.height == 78)
        }
        #expect(current.first.geometry.maxX + gap == rail.x)
        #expect(current.second.x == rail.geometry.maxX + gap)
        for frame in [current.first, current.second] {
            #expect(frame.geometry.intersection(rail.geometry) == nil)
            #expect(frame.height == area.height && frame.y == area.y)
        }
        // At the opposite edge, never reserve all the space crossed on the way.
        var far = rail
        far.y = edge == .top ? 660 : 0
        let limit = try #require(Layout(workArea: area, first: normal, second: normal, avoiding: far))
        #expect(limit.first == current.first && limit.second == current.second)
    }

    @Test func movedRailUsesOnlyTheAffectedSlotAndRespectsMinimumSizes() throws {
        let rail = SurfaceRect(x: -915.5, y: 30.5, width: 68, height: 240)
        let wide = Layout.Size.flexible(minimum: .init(width: 420, height: 200))
        let clipped = try #require(Layout(workArea: area, first: wide, second: normal, avoiding: rail))
        #expect(clipped.first.width == 500)
        #expect(clipped.first.y == ceil(rail.geometry.maxY + gap))
        #expect(clipped.second.height == area.height)
        #expect(!clipped.isDividerPoint(.init(x: clipped.first.geometry.maxX - 9, y: area.y + 10)))
        let fixed = Layout.Size.fixed(.init(width: 410, height: 240))
        let preserved = try #require(Layout(workArea: area, first: fixed, second: normal, avoiding: rail))
        #expect(preserved.first.width == 410 && preserved.first.height == 240)
        #expect(preserved.first.geometry.intersection(rail.geometry) == nil)
        let impossible = Layout.Size.fixed(.init(width: 500, height: 800))
        #expect(Layout(workArea: area, first: impossible, second: normal, avoiding: rail) == nil)
    }

    @Test func eitherInnerEdgeReplaysTheSameSplitIncludingCoordinatedResize() throws {
        let plan = try #require(Layout(workArea: area, first: normal, second: normal))
        let first = SurfaceRect(x: area.x, y: area.y, width: 640, height: area.height)
        let second = SurfaceRect(x: area.x + 640 + gap, y: area.y, width: 360, height: area.height)
        #expect(plan.isDividerPoint(CGPoint(x: area.x + 500 + gap / 2, y: 220)))
        #expect(!plan.isDividerPoint(CGPoint(x: area.x + 500, y: 20)))
        #expect(!plan.isDividerPoint(CGPoint(x: area.x, y: 220)))
        for (a, b) in [(first, plan.second), (plan.first, second), (first, second)] {
            let ratio = try #require(plan.adjustedRatio(workArea: area, first: a, second: b))
            #expect(ratio == 0.64)
            let replay = try #require(Layout(workArea: area, first: normal, second: normal, ratio: ratio))
            #expect(replay.first == first && replay.second == second)
        }
    }

    @Test func movesOtherEdgesAndWorkAreaChangesDoNotTrainThePair() throws {
        let plan = try #require(Layout(workArea: area, first: normal, second: normal))
        var moved = plan.first, outer = plan.first, corner = plan.first, other = plan.second
        moved.x += 60
        outer.x += 60
        outer.width -= 60
        corner.width -= 60
        corner.height -= 40
        other.width -= 80
        other.x += 80
        for first in [plan.first, moved, outer, corner, area] {
            #expect(plan.adjustedRatio(workArea: area, first: first, second: plan.second) == nil)
        }
        var changedArea = area, inner = plan.first
        changedArea.width -= 40
        inner.width += 60
        #expect(plan.adjustedRatio(workArea: changedArea, first: inner, second: plan.second) == nil)
        #expect(plan.adjustedRatio(workArea: area, first: inner, second: other) == nil)
    }

    @Test func fixedWindowKeepsItsSizeAndOnlyTheFlexibleSideCanResize() throws {
        let fixed = SurfaceRect(x: 1900, y: 120, width: 300, height: 199)
        let plan = try #require(Layout(workArea: area, first: .fixed(fixed), second: normal))
        #expect(plan.first == SurfaceRect(x: area.x + 100, y: area.y + 300, width: 300, height: 199))
        #expect(plan.second.width == 500)
        #expect(!plan.isDividerPoint(CGPoint(x: plan.first.geometry.maxX, y: 480)))
        #expect(plan.isDividerPoint(CGPoint(x: plan.second.x, y: 480)))
        var resized = plan.second
        resized.x -= 260
        resized.width += 260
        let ratio = try #require(plan.adjustedRatio(workArea: area, first: plan.first, second: resized))
        #expect(ratio == 0.3)
        let replay = try #require(Layout(workArea: area, first: .fixed(fixed), second: normal, ratio: ratio))
        #expect(replay.first.x == area.x && replay.first.width == 300 && replay.first.height == 199)
        #expect(replay.second.width == 700)
        let both = try #require(Layout(workArea: area, first: .fixed(fixed), second: .fixed(fixed)))
        #expect(!both.isDividerPoint(CGPoint(x: area.x + 500, y: 480)))
        #expect(both.second.x - both.first.x == 500 + gap)
    }

    @Test func verifiedDividerCanReachAndPassBothEndStopsButOrdinaryZoomIsIgnored() throws {
        for vertical in [false, true] {
            let work = vertical ? SurfaceRect(width: 350, height: 1008) : SurfaceRect(width: 1008, height: 600)
            let size = Layout.Size.flexible(minimum: .init(width: 200, height: 200))
            let plan = try #require(Layout(workArea: work, first: size, second: size))
            for extent in [999.0, 1000, 1008, 1020] {
                var first = plan.first, second = plan.second
                if vertical {
                    first.height = extent
                    second.y = work.height - extent
                    second.height = extent
                } else {
                    first.width = extent
                    second.x = work.width - extent
                    second.width = extent
                }
                #expect(plan.adjustedRatio(workArea: work, first: first, second: plan.second, dividerGesture: true) == 0.8)
                #expect(plan.adjustedRatio(workArea: work, first: plan.first, second: second, dividerGesture: true) == 0.2)
                if extent >= 1000 {
                    #expect(plan.adjustedRatio(workArea: work, first: first, second: plan.second) == nil)
                    #expect(plan.adjustedRatio(workArea: work, first: plan.first, second: second) == nil)
                }
            }
        }
    }

    @Test func minimumSizeClampsTheCutOrFallsBackToRowsWithoutCropping() throws {
        let wide = SurfaceRect(width: 661.5, height: 300)
        let clamped = try #require(Layout(workArea: area, first: normal, second: .fixed(wide), ratio: 0.7))
        #expect(clamped.first.width == 338 && clamped.second.width == 661.5)
        #expect(clamped.second.geometry.maxX <= area.geometry.maxX)
        let tall = SurfaceRect(x: 91, y: -1400, width: 800, height: 1000 + gap)
        let rows = try #require(Layout(workArea: tall, first: normal, second: .fixed(wide)))
        #expect(rows.axis == .vertical)
        #expect(rows.first.height == 500 && rows.first.width == tall.width)
        #expect(rows.second.y == tall.y + 600 + gap)
        #expect(rows.isDividerPoint(CGPoint(x: 550, y: tall.y + 500)))
        var resized = rows.first
        resized.height = 621
        #expect(rows.adjustedRatio(workArea: tall, first: resized, second: rows.second) == 0.621)
        let tooTall = SurfaceRect(width: 600, height: 501)
        #expect(Layout(workArea: area, first: .fixed(tooTall), second: .fixed(wide)) == nil)
        #expect(Layout(workArea: tall, first: .fixed(area), second: normal) == nil)
    }

    @Test func invalidGeometryOrPreferencesCannotProduceWriteTargets() {
        let invalid = SurfaceRect(width: .infinity, height: 0)
        #expect(Layout(workArea: invalid, first: normal, second: normal) == nil)
        #expect(Layout(workArea: area, first: normal, second: .fixed(invalid)) == nil)
        for ratio in [0, 1, Double.nan, .infinity] {
            #expect(Layout(workArea: area, first: normal, second: normal, ratio: ratio) == nil)
        }
    }
}
