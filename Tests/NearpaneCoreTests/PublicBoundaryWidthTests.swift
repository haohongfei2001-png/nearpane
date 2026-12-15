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
}
