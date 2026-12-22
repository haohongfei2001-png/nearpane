import Foundation
import Testing
@testable import NearpaneCore

struct PublicBoundaryThicknessTests {
    @Test func aSingleDeclaredAxisCanBeReleasedWithoutForgettingVerifiedRefusals() {
        let frame = SurfaceRect(width: 1400, height: 800)
        var demand = PublicBoundaryWindowMinimum(frame: frame, declared: .init(width: 0, height: 680))
        #expect(demand.minimum.width == 1 && demand.minimum.height == 680)
        demand.observe(frame: frame, declared: .init(width: 1150, height: .nan))
        #expect(demand.minimum.width == 1150 && demand.minimum.height == 680)
        demand.observe(frame: frame, declared: nil)
        #expect(demand.minimum.width == 1150 && demand.minimum.height == 680)
        demand.observeRefusal(target: .init(width: 1100, height: 800), actual: .init(width: 1200, height: 800))
        demand.observe(frame: demand.frame, declared: .init(width: 0, height: 0))
        #expect(demand.minimum.width == 1200 && demand.minimum.height == 1)
        demand.retry()
        #expect(demand.minimum.width == 1 && demand.minimum.height == 1)
    }

    @Test func anOrdinaryLargeWindowDoesNotInventAMinimum() {
        let original = SurfaceRect(width: 1440, height: 800)
        var demand = PublicBoundaryWindowMinimum(frame: original)
        #expect(demand.minimum.width == 1)
        demand.observe(frame: .init(width: 1300, height: 800), declared: nil)
        #expect(demand.minimum.width == 1)
        // A rejected translation says nothing about minimum width.
        demand.observeRefusal(target: .init(x: 40, width: 1300, height: 800), actual: demand.frame)
        #expect(demand.minimum.width == 1)
        demand.observe(frame: original, declared: .init(width: .infinity, height: 1))
        #expect(demand.minimum.width == 1)
    }

    @Test func aVerifiedClampRemainsAfterSuccessUntilNewSizeEvidenceOrExplicitRetry() {
        var demand = PublicBoundaryWindowMinimum(frame: .init(width: 1440, height: 800))
        demand.observeRefusal(target: .init(width: 1100, height: 800), actual: .init(width: 1200, height: 800))
        #expect(demand.minimum.width == 1200)
        for _ in 0..<8 {
            // The negotiated area now fits. Success is not evidence that this
            // same application can return to the rejected 1100 pt width.
            demand.observe(frame: .init(width: 1200, height: 800), declared: nil)
            #expect(demand.minimum.width == 1200)
        }
        demand.observe(frame: .init(width: 1000, height: 800), declared: nil)
        #expect(demand.minimum.width == 1000)
        demand.retry()
        #expect(demand.minimum.width == 1)
        demand.observe(frame: .init(width: 1000, height: 800), declared: .init(width: 800, height: 1))
        demand.retry()
        #expect(demand.minimum.width == 800)
        demand.observe(frame: .init(width: 1000, height: 800), declared: .init(width: 600, height: 1))
        #expect(demand.minimum.width == 600)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func theBudgetUsesTheWholeUsableDisplayAndPreservesClearance(_ edge: SurfaceEdge) throws {
        let area = SurfaceRect(x: -1440, y: 32, width: 1440, height: 860)
        func reservation(_ width: Double) -> PublicBoundaryReservation {
            .init(displayID: "left-screen", screen: .init(x: -1440, width: 1440, height: 900), usable: area,
                  ordinary: .init(x: edge == .left ? area.x + width + 8 : area.x,
                                  y: area.y, width: area.width - width - 8, height: area.height))
        }
        let first = try #require(PublicBoundaryThicknessConstraint(reservation: reservation(420), minimumWindowThickness: 1200))
        let fitted = try #require(PublicBoundaryThicknessConstraint(reservation: reservation(232), minimumWindowThickness: 1200))
        #expect(first.maximumThickness == 232 && first == fitted)
        #expect(first.matches(reservation(280)))
        #expect(reservation(first.maximumThickness).ordinary.width == 1200)
        let impossible = try #require(PublicBoundaryThicknessConstraint(reservation: reservation(420), minimumWindowThickness: 1440))
        #expect(impossible.maximumThickness == 0)
        let different = PublicBoundaryReservation(displayID: "another-screen", screen: area, usable: area, ordinary: reservation(280).ordinary)
        #expect(!first.matches(different))
    }

    @Test(arguments: [SurfaceEdge.top, .bottom])
    func horizontalBudgetUsesHeightAndOnlyLearnsIndependentVerifiedReductions(_ edge: SurfaceEdge) throws {
        let area = SurfaceRect(x: 32, y: -900, width: 1440, height: 860)
        func reservation(_ height: Double) -> PublicBoundaryReservation {
            .init(displayID: "upper", screen: area, usable: area,
                  ordinary: .init(x: area.x, y: edge == .top ? area.y + height + 8 : area.y,
                                  width: area.width, height: area.height - height - 8))
        }
        var demand = PublicBoundaryWindowMinimum(frame: .init(width: 1400, height: 800),
            declared: .init(width: 1300, height: 1))
        #expect(demand.minimumThickness(for: edge) == 1)
        #expect(PublicBoundaryThicknessConstraint(reservation: reservation(192),
            minimumWindowThickness: demand.minimumThickness(for: edge)) == nil)
        demand.observeRefusal(target: .init(width: 1400, height: 600), actual: .init(width: 1400, height: 700))
        #expect(demand.minimum.width == 1300 && demand.minimum.height == 700)
        let first = try #require(PublicBoundaryThicknessConstraint(reservation: reservation(192),
            minimumWindowThickness: demand.minimumThickness(for: edge)))
        #expect(first.maximumThickness == 152)
        let fitted = try #require(PublicBoundaryThicknessConstraint(reservation: reservation(152),
            minimumWindowThickness: demand.minimumThickness(for: edge)))
        #expect(first == fitted && first.matches(reservation(200)))
        #expect(reservation(first.maximumThickness).ordinary.height == 700)
        // Success, a rejected translation, or a width-only refusal cannot
        // erase the observed height floor or manufacture a new one.
        demand.observe(frame: .init(width: 1400, height: 700), declared: nil)
        demand.observeRefusal(target: .init(x: 20, y: 40, width: 1310, height: 700),
            actual: .init(width: 1350, height: 700))
        #expect(demand.minimum.width == 1350 && demand.minimum.height == 700)
        demand.retry()
        #expect(demand.minimum.width == 1300 && demand.minimum.height == 1)
        demand.observe(frame: .init(width: 1400, height: 700), declared: .init(width: 1300, height: 680))
        demand.retry()
        #expect(demand.minimum.height == 680)
        let impossible = try #require(PublicBoundaryThicknessConstraint(reservation: reservation(200), minimumWindowThickness: 860))
        #expect(impossible.maximumThickness == 0)
    }

    @Test(arguments: [SurfaceEdge.top, .bottom])
    func horizontalCrossDisplayBudgetUsesTheActualFreeSpace(_ edge: SurfaceEdge) throws {
        let main = SurfaceRect(width: 1440, height: 900)
        let neighbour = SurfaceRect(y: edge == .top ? 900 : -900, width: 1440, height: 900)
        let spanning = SurfaceRect(y: edge == .top ? 350 : -350, width: 1200, height: 900)
        func reservation(_ height: Double) -> PublicBoundaryReservation {
            .init(displayID: "main", screen: main, usable: main,
                ordinary: .init(y: edge == .top ? height + 8 : 0, width: 1440, height: 900 - height - 8))
        }
        let reserved = reservation(160)
        let result = try #require(PublicBoundaryPolicy.thicknessConstraint(for: spanning, record: nil,
            reservation: reserved, reservations: [reserved], minimumWindowThickness: 900,
            visibleAreas: [main, neighbour]))
        #expect(result.maximumThickness == 342)
    }

    @Test func clearingAPerpendicularNeighbourDoesNotCollapseThisPanel() throws {
        let main = SurfaceRect(width: 1024, height: 900)
        let other = SurfaceRect(x: -1024, width: 1024, height: 900)
        let side = PublicBoundaryReservation(displayID: "main", screen: main, usable: main,
            ordinary: .init(width: 596, height: 900))
        let top = PublicBoundaryReservation(displayID: "other", screen: other, usable: other,
            ordinary: .init(x: -1024, y: 200, width: 1024, height: 700))
        let original = SurfaceRect(x: -350, y: 180, width: 900, height: 480)
        let moved = SurfaceRect(x: -350, y: 200, width: 900, height: 480)
        let record = PublicBoundaryRecord(pid: 42, launch: 1, window: 7, bundle: "test.application",
            original: original, applied: moved)
        func budget(_ frame: SurfaceRect, _ entry: PublicBoundaryRecord?) throws -> Double {
            try #require(PublicBoundaryPolicy.thicknessConstraint(for: frame, record: entry,
                reservation: side, reservations: [side, top], minimumWindowThickness: 900,
                visibleAreas: [main, other])).maximumThickness
        }
        #expect(try budget(original, nil) == 466)
        #expect(try budget(moved, record) == 466)
        // No usable translation fits at full size. Do not count space on
        // the neighbour when the unrelated original frame cannot be used.
        let blocked = SurfaceRect(x: -350, y: 60, width: 900, height: 840)
        #expect(try budget(blocked, nil) == 116)
    }

    @Test func legitimateCrossDisplaySpaceDoesNotCollapseTheSidebarOrReleaseAnOwnedSingleDisplayBudget() throws {
        let main = SurfaceRect(width: 1024, height: 900)
        let other = SurfaceRect(x: -1024, width: 1024, height: 900)
        func reservation(_ width: Double) -> PublicBoundaryReservation {
            .init(displayID: "main", screen: main, usable: main, ordinary: .init(width: 1024 - width - 8, height: 900))
        }
        func limit(_ frame: SurfaceRect, panelWidth: Double, record: PublicBoundaryRecord? = nil) throws -> Double {
            let area = reservation(panelWidth)
            return try #require(PublicBoundaryPolicy.thicknessConstraint(for: frame, record: record, reservation: area,
                reservations: [area], minimumWindowThickness: 900, visibleAreas: [main, other])).maximumThickness
        }
        let spanning = SurfaceRect(x: -350, width: 900, height: 800)
        // A first-seen legal window can use its neighbour. Treating all 900 pt
        // as main-screen demand would incorrectly leave only a 116 pt budget.
        #expect(try limit(spanning, panelWidth: 420) == 466)
        let fitted = SurfaceRect(width: 900, height: 800)
        let record = PublicBoundaryRecord(pid: 42, launch: 1, window: 7, bundle: "test.application",
            original: .init(width: 1024, height: 800), applied: fitted)
        #expect(try limit(fitted, panelWidth: 116, record: record) == 116)
        // A real user move away from the geometry we own releases that demand.
        #expect(try limit(spanning, panelWidth: 116, record: record) == 466)
        let limited = SurfaceRect(x: -100, width: 900, height: 800)
        #expect(try limit(limited, panelWidth: 116) == 216)
        #expect(try limit(limited, panelWidth: 216) == 216)

        let left = PublicBoundaryReservation(displayID: "main", screen: main, usable: main,
            ordinary: .init(x: 428, width: 596, height: 900))
        let rightNeighbour = SurfaceRect(x: 1024, width: 1024, height: 900)
        let mirrored = SurfaceRect(x: 474, width: 900, height: 800)
        let leftLimit = try #require(PublicBoundaryPolicy.thicknessConstraint(for: mirrored, record: nil,
            reservation: left, reservations: [left], minimumWindowThickness: 900, visibleAreas: [main, rightNeighbour]))
        #expect(leftLimit.maximumThickness == 466)
    }
}
