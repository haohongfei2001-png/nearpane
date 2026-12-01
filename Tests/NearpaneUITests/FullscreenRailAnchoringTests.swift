import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct FullscreenRailAnchoringTests {
    @Test func collapsingRailKeepsItsScreenCornerAndViewportAtIntermediateWindowSizes() throws {
        let screen = ScreenGeometry(id: "rail-animation",
            frame: .init(x: -800, y: 500, width: 800, height: 1280),
            visibleFrame: .init(x: -800, y: 510, width: 800, height: 1230))
        for edge in [SurfaceEdge.left, .right, .top, .bottom] {
            for corner in FullscreenStripCorner.allCases {
                var settings = DisplaySettings()
                settings.edge = edge
                settings.fullscreenTools.corner = corner
                let workspace = try #require(FullscreenWorkspaceLayout(on: screen, settings: settings,
                    enabledModuleIDs: [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics], lyricsHeight: 192))
                for count in [2, 40] {
                    let rail = try #require(settings.fullscreenToolFrame(on: screen, expanded: false,
                        count: count, workspace: workspace))
                    let expanded = try #require(settings.fullscreenToolFrame(on: screen, expanded: true,
                        count: count, workspace: workspace))
                    let container = NSView(frame: .init(x: 0, y: 0, width: expanded.width, height: expanded.height))
                    let content = NSView()
                    content.translatesAutoresizingMaskIntoConstraints = false
                    container.addSubview(content)
                    FullscreenRailConstraints.install(content, in: container,
                        viewport: .init(width: rail.width, height: rail.height), edge: edge, corner: corner)
                    for progress in [0.0, 0.5, 1.0] {
                        let x = expanded.x + (rail.x - expanded.x) * progress
                        let y = expanded.y + (rail.y - expanded.y) * progress
                        let width = expanded.width + (rail.width - expanded.width) * progress
                        let height = expanded.height + (rail.height - expanded.height) * progress
                        container.setFrameSize(.init(width: width, height: height))
                        container.needsLayout = true
                        container.layoutSubtreeIfNeeded()
                        let actual = content.frame
                        #expect(abs(x + actual.minX - rail.x) < 0.01)
                        #expect(abs(y + actual.minY - rail.y) < 0.01)
                        #expect(actual.width == rail.width && actual.height == rail.height)
                    }
                    if count == 40 {
                        let availableLength = (edge.isHorizontal ? screen.visibleFrame.width : screen.visibleFrame.height)
                            - 2 * FullscreenRailMetrics.edgeInset
                        #expect((edge.isHorizontal ? rail.width : rail.height) == availableLength)
                        #expect(FullscreenRailMetrics.naturalLength(count: count) > availableLength)
                    }
                }
            }
        }
    }
}
