import AppKit
import SwiftUI
import Testing
@testable import NearpaneCore
@testable import NearpaneUI

@MainActor struct SpacePreviewGeometryTests {
    private func member(_ number: UInt32, frame: SurfaceRect, display: DisplayObservation,
                        rank: Int, confirmed: Bool = true) -> WindowObservation {
        WindowObservation(id: "member-\(number)", displayID: display.id,
            bounds: .init(x: frame.x - display.frame.x, y: frame.y - display.frame.y,
                          width: frame.width, height: frame.height),
            membership: .unknown, confidence: .unknown,
            metadata: .init(number: number, pid: 45, launchMicroseconds: 100,
                element: nil, globalFrame: frame, frontToBack: rank,
                minimized: false, fullScreen: false, isOnscreen: true,
                onActiveDesktop: true, hasCatalogGeometry: confirmed))
    }

    @Test func workgroupCanvasFitsTheWholeTiledGroupWithOneSharedScale() throws {
        let display = DisplayObservation(id: "screen", frame: .init(width: 1920, height: 1080),
            rotationDegrees: 0, backingScale: 2, usable: .init(width: 1920, height: 1080))
        let size = CGSize(width: 224, height: 126)
        let full = SurfaceRect(x: 16, y: 42, width: 1632, height: 954)
        let single = SpacePreviewGroupLayout(windows: [member(3, frame: full, display: display, rank: 0)],
            display: display, size: size)
        let paired = SpacePreviewGroupLayout(windows: [
            member(3, frame: .init(x: 16, y: 42, width: 810, height: 954), display: display, rank: 0),
            member(4, frame: .init(x: 838, y: 42, width: 810, height: 954), display: display, rank: 1)
        ], display: display, size: size)
        let complete = try #require(single.members.first?.frame)
        let left = try #require(paired.members.first(where: { $0.id.number == 3 })?.frame)
        let right = try #require(paired.members.first(where: { $0.id.number == 4 })?.frame)
        #expect(paired.members.count == 2)
        #expect(abs(left.minX - complete.minX) < 0.0001 && abs(right.maxX - complete.maxX) < 0.0001)
        #expect(abs(left.height - complete.height) < 0.0001 && abs(right.height - complete.height) < 0.0001)
        #expect(abs(left.width - right.width) < 0.0001)
        #expect(abs(right.minX - left.maxX - 12 * 126.0 / 954) < 0.0001)
        #expect(abs(complete.height - size.height) < 0.0001)
        #expect(abs(complete.midX - size.width / 2) < 0.0001)
        #expect(complete.width > 1632 * 224.0 / 1920) // no inherited desktop/sidebar blank strip
    }

    @Test func groupCanvasPreservesManualProportionsAndPaintsFrontMembersLast() throws {
        let display = DisplayObservation(id: "screen", frame: .init(x: -1920, width: 1920, height: 1080),
            rotationDegrees: 0, backingScale: 2, usable: .init(width: 1920, height: 1080))
        let layout = SpacePreviewGroupLayout(windows: [
            member(3, frame: .init(x: -1904, y: 42, width: 1000, height: 954), display: display, rank: 2),
            member(4, frame: .init(x: -892, y: 42, width: 620, height: 954), display: display, rank: 1),
            member(5, frame: .init(x: -1200, y: 220, width: 500, height: 400), display: display, rank: 0)
        ], display: display, size: CGSize(width: 224, height: 126))
        #expect(layout.members.map(\.id.number) == [3, 4, 5])
        let first = try #require(layout.members.first?.frame)
        let second = layout.members[1].frame
        let overlay = layout.members[2].frame
        #expect(abs(first.width / second.width - 1000.0 / 620) < 0.0001)
        #expect(overlay.intersects(first) && overlay.intersects(second))
        #expect(abs(overlay.width / overlay.height - 1.25) < 0.0001)
    }

    @Test func groupCanvasDoesNotInventUnconfirmedOrAmbiguousWindowGeometry() {
        let display = DisplayObservation(id: "screen", frame: .init(width: 1920, height: 1080),
            rotationDegrees: 0, backingScale: 2, usable: .init(width: 1920, height: 1080))
        let frame = SurfaceRect(x: 16, y: 42, width: 800, height: 954)
        let confirmed = member(3, frame: frame, display: display, rank: 0)
        let uncertain = member(4, frame: frame, display: display, rank: 1, confirmed: false)
        let duplicate = member(5, frame: frame, display: display, rank: 2)
        let layout = SpacePreviewGroupLayout(windows: [confirmed, uncertain, duplicate, duplicate],
            display: display, size: CGSize(width: 224, height: 126))
        #expect(layout.members.map(\.id.number) == [3])
    }

    @Test(arguments: ["left", "right", "top", "bottom", "allEdges"])
    func fullWindowAndHitAreaFitTogetherEvenWhenTheWindowCrossesAScreenEdge(edge: String) throws {
        let display = DisplayObservation(id: "screen", frame: .init(x: -100, y: -50, width: 400, height: 300),
            rotationDegrees: 0, backingScale: 2, usable: .init(width: 400, height: 300))
        let frame: SurfaceRect
        switch edge {
        case "left": frame = .init(x: -140, y: 0, width: 100, height: 80)
        case "right": frame = .init(x: 260, y: 0, width: 100, height: 80)
        case "top": frame = .init(x: 0, y: -90, width: 100, height: 80)
        case "bottom": frame = .init(x: 0, y: 220, width: 100, height: 80)
        default: frame = .init(x: -140, y: -90, width: 480, height: 380)
        }
        let layout = SpacePreviewGroupLayout(windows: [member(3, frame: frame, display: display, rank: 0)],
            display: display, size: CGSize(width: 200, height: 150))
        let projected = try #require(layout.members.first)
        let viewport = CGRect(x: 0, y: 0, width: 200, height: 150)
        #expect(projected.visibleFrame == projected.frame)
        #expect(projected.frame.minX >= -0.0001 && projected.frame.maxX <= viewport.maxX + 0.0001)
        #expect(projected.frame.minY >= -0.0001 && projected.frame.maxY <= viewport.maxY + 0.0001)
        let scale = min(200 / frame.width, 150 / frame.height)
        #expect(abs(projected.frame.width - frame.width * scale) < 0.0001)
        #expect(abs(projected.frame.height - frame.height * scale) < 0.0001)
        #expect(projected.pictureOrigin == .zero)
        #expect(projected.window.metadata?.globalFrame == frame)
    }

    @Test(arguments: [SurfaceRect(x: 700, y: 300, width: 320, height: 200),
                      SurfaceRect(x: 900, y: 80, width: 200, height: 800)])
    func smallAndNarrowWindowsUseTheirOwnBoundsInsteadOfDesktopCoordinates(frame: SurfaceRect) throws {
        let size = CGSize(width: 224, height: 126)
        let projection = SpacePreviewGeometry(contentFrames: [frame], size: size)
        let picture = try #require(projection.project(frame))
        #expect(abs(picture.midX - size.width / 2) < 0.0001)
        #expect(abs(picture.midY - size.height / 2) < 0.0001)
        #expect(abs(picture.width / picture.height - frame.width / frame.height) < 0.0001)
        #expect(abs(picture.width - size.width) < 0.0001 || abs(picture.height - size.height) < 0.0001)
        #expect(picture.width > frame.width * 224 / 1920)
    }

    @Test func portraitSecondaryDisplayUsesItsActualNegativeOriginAndAspectRatio() throws {
        let frame = SurfaceRect(x: -1064, y: -78, width: 1048, height: 1590)
        let projection = SpacePreviewGeometry(contentFrames: [frame], size: CGSize(width: 96, height: 176))
        let window = try #require(projection.project(frame))
        #expect(abs(projection.scale - 96.0 / 1048) < 0.0001)
        #expect(abs(window.minX) < 0.0001 && abs(window.width - 96) < 0.0001)
        #expect(abs(window.midY - 88) < 0.0001)
        #expect(abs(window.width / window.height - 1048.0 / 1590) < 0.0001)
    }

    @Test func projectionKeepsTheCompleteWindowAndRejectsInvalidOrUnrelatedGeometry() throws {
        let original = SurfaceRect(x: -120, y: 30, width: 640, height: 400)
        let projection = SpacePreviewGeometry(contentFrames: [original], size: CGSize(width: 224, height: 126))
        let frame = try #require(projection.project(original))
        #expect(frame.minX >= 0 && frame.maxX <= 224)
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
        #expect(SpacePreviewGeometry(contentFrames: [screen.frame], size: .zero).project(.init(width: 100, height: 100)) == nil)
        #expect(SpacePreviewGeometry(contentFrames: [], size: CGSize(width: 224, height: 126)).scale == 0)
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
