import AppKit
import SwiftUI
import Testing
@testable import NearpaneCore
@testable import NearpaneUI

@MainActor struct SpacePreviewCardStripTests {
    @Test(arguments: SurfaceEdge.allCases)
    func productionVisibleGroupStripReservesEachNormalCardBeforeTheNextHeldCard(edge: SurfaceEdge) {
        _ = NSApplication.shared
        let horizontal = edge.isHorizontal
        // Use a whole-point 16:9 canvas so AppKit's pixel rounding cannot hide
        // whether the production wrapper reserved all of its actual cards.
        let normal = WorkbenchVisualPolicy.spaceCardSize(thickness: horizontal ? 196 : 240,
            displayAspectRatio: 16.0 / 9.0, horizontal: horizontal)
        let size = CGSize(width: normal.width, height: normal.height)
        for visibleCount in [1, 2, 3] {
            let roster = horizontal ? AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            // This is the same container used by DesktopSurface.windowList,
            // not the separate desktopVisualGroups acceptance renderer.
            let hosting = NSHostingView(rootView: roster {
                SpacePreviewCardStrip(horizontal: horizontal, cardWidth: size.width) {
                    ForEach(0..<visibleCount, id: \.self) { _ in
                        SpacePreviewCard(size: size) { Color.clear }
                    }
                }
                SpacePreviewCard(size: size) { Color.clear } // following held group
            }.fixedSize())
            let extent = hosting.fittingSize
            let cards = Double(visibleCount + 1), gaps = Double(visibleCount) * 8
            #expect(abs(extent.width - (horizontal ? cards * normal.width + gaps : normal.width)) < 0.0001)
            #expect(abs(extent.height - (horizontal ? normal.height : cards * normal.height + gaps)) < 0.0001)
        }
    }
}
