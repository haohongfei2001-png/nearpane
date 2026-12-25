import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct FullscreenRailAnchoringTests {
    @Test func fullscreenMenuClearanceUsesExactDisplayIdentityAndPreservesScaleAndRotation() throws {
        // Synthetic overlapping logical frames model mirrored/scale-transition
        // records without asserting that physical mixed-density hardware ran.
        let frame = SurfaceRect(x: -800, y: 200, width: 800, height: 1200)
        let visible = SurfaceRect(x: -800, y: 210, width: 800, height: 1190)
        let screen = ScreenGeometry(id: "target", frame: frame, visibleFrame: visible,
            rotationDegrees: 90, backingScale: 2)
        let neighbour = FullscreenMenuScreenMeasurement(id: "other", frame: frame,
            rotationDegrees: 0, backingScale: 1, menuHeight: 80)
        let correct = FullscreenMenuScreenMeasurement(id: screen.id, frame: frame,
            rotationDegrees: 90, backingScale: 2, menuHeight: 26)
        let adjusted = try #require(FullscreenMenuScreenMeasurement.presentation(screen, measurements: [neighbour, correct]))
        #expect(adjusted.id == screen.id && adjusted.frame == frame)
        #expect(adjusted.rotationDegrees == 90 && adjusted.backingScale == 2)
        #expect(adjusted.visibleFrame == .init(x: -800, y: 210, width: 800, height: 1164))
        #expect(FullscreenMenuScreenMeasurement.presentation(screen, measurements: [neighbour]) == nil)
        let staleScale = FullscreenMenuScreenMeasurement(id: screen.id, frame: frame,
            rotationDegrees: 90, backingScale: 1, menuHeight: 26)
        let staleRotation = FullscreenMenuScreenMeasurement(id: screen.id, frame: frame,
            rotationDegrees: 0, backingScale: 2, menuHeight: 26)
        #expect(FullscreenMenuScreenMeasurement.presentation(screen, measurements: [staleScale]) == nil)
        #expect(FullscreenMenuScreenMeasurement.presentation(screen, measurements: [staleRotation]) == nil)
        #expect(FullscreenMenuScreenMeasurement.presentation(screen, measurements: [correct, staleScale]) == nil)
        let changedScale = ScreenGeometry(id: screen.id, frame: frame, visibleFrame: visible,
            rotationDegrees: 90, backingScale: 1)
        let changed = try #require(FullscreenMenuScreenMeasurement.presentation(changedScale, measurements: [staleScale]))
        #expect(changed.frame == adjusted.frame && changed.visibleFrame == adjusted.visibleFrame)
        // Even if the logical panel geometry is unchanged, presentation
        // identity must change so the controller retires old drag geometry.
        #expect(changed != adjusted && changed.backingScale == 1)
        let changedRotation = ScreenGeometry(id: screen.id, frame: frame, visibleFrame: visible,
            rotationDegrees: 0, backingScale: 2)
        let turned = try #require(FullscreenMenuScreenMeasurement.presentation(changedRotation, measurements: [staleRotation]))
        #expect(turned != adjusted && turned.rotationDegrees == 0)
    }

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
                        #expect(abs(x + actual.minX - rail.x) < 0.01)
                        #expect(abs(y + actual.minY - rail.y) < 0.01)
                        #expect(actual.width == rail.width && actual.height == rail.height)
                    }
                    if count == 40 {
                        let availableLength = screen.visibleFrame.height - 2 * FullscreenRailMetrics.edgeInset
                        #expect(rail.height == availableLength)
                        #expect(FullscreenRailMetrics.naturalLength(count: count) > availableLength)
                    }
                }
            }
        }
    }
}
