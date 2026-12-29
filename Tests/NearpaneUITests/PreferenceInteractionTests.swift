import AppKit
import NearpaneCore
import SwiftUI
import Testing
@testable import NearpaneUI

struct PreferenceInteractionTests {
    @Test func onlyAlternativeEdgesOfferPlacementAndAcceptClicks() {
        for size in [CGSize(width: 280, height: 158), CGSize(width: 82, height: 158)] {
            for current in SurfaceEdge.allCases {
                for target in SurfaceEdge.allCases {
                    let rail = PlacementProjection(size: size, edge: target, fraction: 0.05, avoidance: 0).rail
                    let point = CGPoint(x: rail.midX, y: rail.midY)
                    let result = PlacementProjection.destination(point, in: size, current: current)
                    #expect(result == (current == target ? nil : target))
                }
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                #expect(PlacementProjection.destination(center, in: size, current: current) == nil)
                #expect(PlacementProjection.destination(CGPoint(x: -1, y: 10), in: size, current: current) == nil)
            }
        }
    }

    @MainActor @Test func helpReflowsWhenBilingualActionsExceedTheAvailableWidth() {
        _ = NSApplication.shared
        let navigation = SettingsNavigation()
        let guide = NearpaneGettingStarted(navigation: navigation, canUseModule: { _ in true }, language: .english)
        func height(_ width: CGFloat) -> CGFloat {
            NSHostingView(rootView: guide.shortcutLayout.frame(width: width)
                .fixedSize(horizontal: false, vertical: true)).fittingSize.height
        }
        let wide = height(940)
        #expect(wide > 0)
        #expect(height(440) > 2 * wide)
    }
}
