import AppKit
import SwiftUI
import Testing
@testable import NearpaneCore
@testable import NearpaneUI

@MainActor struct SpacePreviewGeometryTests {
    @Test func fullDisplayProjectionPreservesTheReservedStripAndRelativeWindowSizes() throws {
        let projection = SpacePreviewGeometry(displayFrame: .init(width: 1920, height: 1080),
                                               size: CGSize(width: 224, height: 126))
        let work = try #require(projection.project(.init(x: 16, y: 42, width: 1632, height: 954)))
        #expect(abs(work.minX - 16 * 224.0 / 1920) < 0.0001)
        #expect(abs(work.width - 1632 * 224.0 / 1920) < 0.0001)
        #expect(work.maxX < 224)
        let second = try #require(projection.project(.init(x: 838, y: 42, width: 810, height: 954)))
        #expect(abs(second.width / work.width - 810.0 / 1632) < 0.0001)
        #expect(abs(second.maxX - work.maxX) < 0.0001)
    }

    @Test func portraitSecondaryDisplayUsesItsActualNegativeOriginAndAspectRatio() throws {
        let screen = SurfaceRect(x: -1080, y: -120, width: 1080, height: 1920)
        let projection = SpacePreviewGeometry(displayFrame: screen, size: CGSize(width: 96, height: 176))
        let window = try #require(projection.project(.init(x: -1064, y: -78, width: 1048, height: 1590)))
        #expect(abs(projection.scale - 96.0 / 1080) < 0.0001)
        #expect(abs(window.minX - 16 * projection.scale) < 0.0001)
        #expect(abs(window.minY - (42 * projection.scale + projection.origin.y)) < 0.0001)
        #expect(window.maxY < 176)
        #expect(abs(window.width / window.height - 1048.0 / 1590) < 0.0001)
    }

    @Test func croppingOccursAtTheCanvasNotByDistortingIndividualWindows() throws {
        let projection = SpacePreviewGeometry(displayFrame: .init(width: 1920, height: 1080),
                                               size: CGSize(width: 224, height: 126))
        let frame = try #require(projection.project(.init(x: -120, y: 30, width: 640, height: 400)))
        #expect(frame.minX < 0)
        #expect(abs(frame.width / frame.height - 1.6) < 0.0001)
        #expect(projection.project(.init(x: 2200, y: 30, width: 100, height: 100)) == nil)
        #expect(projection.project(.init(width: 0, height: 100)) == nil)
    }

    @Test func frameRequiresObservedGeometryRatherThanFittingCapturedPixelsToAWorkArea() {
        let screen = DisplayObservation(id: "screen", frame: .init(x: -1920, y: 0, width: 1920, height: 1080),
                                        rotationDegrees: 0, backingScale: 2, usable: .init(width: 1920, height: 1080))
        let guessed = WindowObservation(id: "one", displayID: screen.id, bounds: .init(width: 800, height: 500),
                                        membership: .unknown, confidence: .unknown)
        #expect(SpacePreviewGeometry.frame(of: guessed, on: screen) == nil)
        #expect(SpacePreviewGeometry(displayFrame: screen.frame, size: .zero).project(.init(width: 100, height: 100)) == nil)
    }

    @Test func corroboratedCatalogBoundsSurviveWhenLogicalBoundsAPIIsUnavailable() {
        let screen = DisplayObservation(id: "screen", frame: .init(x: -1920, width: 1920, height: 1080),
                                        rotationDegrees: 0, backingScale: 2, usable: .init(width: 1920, height: 1080))
        let global = SurfaceRect(x: -1880, y: 40, width: 800, height: 600)
        func window(_ corroborated: Bool?) -> WindowObservation {
            WindowObservation(id: "one", displayID: screen.id, bounds: .init(x: 40, y: 40, width: 800, height: 600),
                membership: .unknown, confidence: .unknown,
                metadata: .init(number: 3, pid: 45, launchMicroseconds: 100, element: nil, globalFrame: global,
                    frontToBack: 0, minimized: false, fullScreen: false, isOnscreen: true,
                    onActiveDesktop: true, hasCatalogGeometry: corroborated))
        }
        // CurrentSpaceWindows emits this combination when its repeated CG read
        // is stable with Stage Manager off, even if logical bounds are unavailable.
        #expect(SpacePreviewGeometry.frame(of: window(true), on: screen) == global)
        #expect(SpacePreviewGeometry.frame(of: window(false), on: screen) == nil)
        #expect(SpacePreviewGeometry.frame(of: window(nil), on: screen) == nil)
        #expect(AppleNativeStageCard.fullFrame(window(true), currentStage: true, on: screen) == global)
        #expect(AppleNativeStageCard.fullFrame(window(true), currentStage: false, on: screen) == nil)
        #expect(AppleNativeStageCard.fullFrame(window(false), currentStage: true, on: screen) == nil)
    }
}
