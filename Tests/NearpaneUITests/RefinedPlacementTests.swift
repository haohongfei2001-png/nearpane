import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

struct RefinedPlacementTests {
    @Test func previewAccountsForClearanceAndRespectsVerticalDirection() {
        for size in [CGSize(width: 280, height: 158), CGSize(width: 82, height: 158)] {
            for edge in SurfaceEdge.allCases {
                let dock = PlacementProjection(size: size, edge: edge, fraction: 0.125, avoidance: 1)
                let overlay = PlacementProjection(size: size, edge: edge, fraction: 0.125, avoidance: 0)
                #expect(overlay.application == CGRect(origin: .zero, size: size))
                #expect(overlay.rail == dock.rail)
                #expect(!dock.application.intersects(dock.rail))
                switch edge {
                case .left: #expect(dock.rail.maxX + 1 == dock.application.minX)
                case .right: #expect(dock.application.maxX + 1 == dock.rail.minX)
                case .top: #expect(dock.rail.maxY + 1 == dock.application.minY)
                case .bottom: #expect(dock.application.maxY + 1 == dock.rail.minY)
                }
                let key = CGPoint(x: dock.rail.midX, y: dock.rail.midY)
                #expect(PlacementProjection.hit(key, in: size) == edge)
            }
            #expect(PlacementProjection.hit(CGPoint(x: size.width / 2, y: size.height / 2), in: size) == nil)
        }
    }
}
