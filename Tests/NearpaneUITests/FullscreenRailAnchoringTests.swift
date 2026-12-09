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
                    enabledModuleIDs: [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics], lyricsHeight: 192,
                    activeModuleID: BuiltinCatalog.screenshots, favoriteButtonCount: 2, usesDualSurface: true))
                // One restore control, optionally one live capture cancel. The
                // large count also retains the geometry helper's clipping check.
                for count in [1, 2, 40] {
                    let rail = try #require(settings.fullscreenToolFrame(on: screen, expanded: false,
                        count: count, workspace: workspace))
                    let expanded = try #require(settings.fullscreenToolFrame(on: screen, expanded: true,
                        count: count, workspace: workspace))
                    #expect(rail.width == 44)
                    if count <= 2 { #expect(rail.height == 82) }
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
                        // Auto Layout aligns a trailing edge to backing pixels. An
                        // intermediate width can land halfway between them; that
                        // rounding must not turn into a whole-pixel corner shift.
                        let pixelScale = container.convertToBacking(NSRect(x: 0, y: 0, width: 1, height: 1)).size
                        #expect(abs(x + Double(actual.minX) - rail.x) * Double(pixelScale.width) <= 0.500001)
                        #expect(abs(y + Double(actual.minY) - rail.y) * Double(pixelScale.height) <= 0.500001)
                        #expect(actual.width == rail.width && actual.height == rail.height)
                    }
                    if count == 40 {
                        let availableLength = screen.visibleFrame.height - 2 * FullscreenRailMetrics.edgeInset
                        #expect(rail.height == availableLength && rail.width == 44)
                        #expect(FullscreenRailMetrics.naturalLength(count: count) > availableLength)
                    }
                }
            }
        }
    }
}
