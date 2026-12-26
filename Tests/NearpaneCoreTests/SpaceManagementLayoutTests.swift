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
