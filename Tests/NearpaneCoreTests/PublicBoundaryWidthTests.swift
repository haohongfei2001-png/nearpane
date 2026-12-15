import Foundation
import Testing
@testable import NearpaneCore

struct PublicBoundaryWidthTests {
    @Test func anOrdinaryLargeWindowDoesNotInventAMinimum() {
        let original = SurfaceRect(width: 1440, height: 800)
        var demand = PublicBoundaryWindowWidth(frame: original)
        #expect(demand.minimum == 1)
        demand.observe(frame: .init(width: 1300, height: 800), declared: nil)
        #expect(demand.minimum == 1)
        // A rejected translation says nothing about minimum width.
        demand.observeRefusal(target: .init(x: 40, width: 1300, height: 800), actual: demand.frame)
        #expect(demand.minimum == 1)
        demand.observe(frame: original, declared: .infinity)
        #expect(demand.minimum == 1)
    }

    @Test func aVerifiedClampRemainsAfterSuccessUntilNewSizeEvidenceOrExplicitRetry() {
        var demand = PublicBoundaryWindowWidth(frame: .init(width: 1440, height: 800))
        demand.observeRefusal(target: .init(width: 1100, height: 800), actual: .init(width: 1200, height: 800))
        #expect(demand.minimum == 1200)
        for _ in 0..<8 {
            // The negotiated area now fits. Success is not evidence that this
            // same application can return to the rejected 1100 pt width.
            demand.observe(frame: .init(width: 1200, height: 800), declared: nil)
            #expect(demand.minimum == 1200)
        }
        demand.observe(frame: .init(width: 1000, height: 800), declared: nil)
        #expect(demand.minimum == 1000)
        demand.retry()
        #expect(demand.minimum == 1)
        demand.observe(frame: .init(width: 1000, height: 800), declared: 800)
        demand.retry()
        #expect(demand.minimum == 800)
        demand.observe(frame: .init(width: 1000, height: 800), declared: 600)
        #expect(demand.minimum == 600)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func theBudgetUsesTheWholeUsableDisplayAndPreservesClearance(_ edge: SurfaceEdge) throws {
        let area = SurfaceRect(x: -1440, y: 32, width: 1440, height: 860)
        func reservation(_ width: Double) -> PublicBoundaryReservation {
            .init(displayID: "left-screen", screen: .init(x: -1440, width: 1440, height: 900), usable: area,
                  ordinary: .init(x: edge == .left ? area.x + width + 8 : area.x,
                                  y: area.y, width: area.width - width - 8, height: area.height))
        }
        let first = try #require(PublicBoundaryWidthConstraint(reservation: reservation(420), minimumWindowWidth: 1200))
        let fitted = try #require(PublicBoundaryWidthConstraint(reservation: reservation(232), minimumWindowWidth: 1200))
        #expect(first.maximumWidth == 232 && first == fitted)
        #expect(first.matches(reservation(280)))
        #expect(reservation(first.maximumWidth).ordinary.width == 1200)
        let impossible = try #require(PublicBoundaryWidthConstraint(reservation: reservation(420), minimumWindowWidth: 1440))
        #expect(impossible.maximumWidth == 0)
        let different = PublicBoundaryReservation(displayID: "another-screen", screen: area, usable: area, ordinary: reservation(280).ordinary)
        #expect(!first.matches(different))
    }

    @Test func horizontalReservationsDoNotTreatAWidthRequirementAsAHeightLimit() {
        let area = SurfaceRect(width: 1440, height: 900)
        for ordinary in [SurfaceRect(y: 200, width: 1440, height: 700), SurfaceRect(width: 1440, height: 700)] {
            let reservation = PublicBoundaryReservation(displayID: "main", screen: area, usable: area, ordinary: ordinary)
            #expect(PublicBoundaryWidthConstraint(reservation: reservation, minimumWindowWidth: 1300) == nil)
        }
    }

    @Test func legitimateCrossDisplaySpaceDoesNotCollapseTheSidebarOrReleaseAnOwnedSingleDisplayBudget() throws {
        let main = SurfaceRect(width: 1024, height: 900)
        let other = SurfaceRect(x: -1024, width: 1024, height: 900)
        func reservation(_ width: Double) -> PublicBoundaryReservation {
            .init(displayID: "main", screen: main, usable: main, ordinary: .init(width: 1024 - width - 8, height: 900))
        }
        func limit(_ frame: SurfaceRect, panelWidth: Double, record: PublicBoundaryRecord? = nil) throws -> Double {
            let area = reservation(panelWidth)
            return try #require(PublicBoundaryPolicy.widthConstraint(for: frame, record: record, reservation: area,
                reservations: [area], minimumWindowWidth: 900, visibleAreas: [main, other])).maximumWidth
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
        let leftLimit = try #require(PublicBoundaryPolicy.widthConstraint(for: mirrored, record: nil,
            reservation: left, reservations: [left], minimumWindowWidth: 900, visibleAreas: [main, rightNeighbour]))
        #expect(leftLimit.maximumWidth == 466)
    }
}
