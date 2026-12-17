import Foundation
import Testing
@testable import NearpaneCore

struct PublicBoundaryPresentationTests {
    private let screen = ScreenGeometry(id: "main", frame: .init(width: 1440, height: 900),
        visibleFrame: .init(x: 0, y: 30, width: 1440, height: 840))

    @Test(arguments: SurfaceEdge.allCases)
    func inwardPresentationExpandsTheCorrectEdgeAndClearingRestoresConfiguration(_ edge: SurfaceEdge) throws {
        var configuration = HostConfiguration()
        configuration.edge = edge
        let original = configuration
        let baseline = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen])
        let frame: SurfaceRect, expected: SurfaceRect
        switch edge {
        case .left:
            frame = .init(x: 100, y: 250, width: 240, height: 300)
            expected = .init(x: 348, y: 30, width: 1092, height: 840)
        case .right:
            frame = .init(x: 1070, y: 250, width: 240, height: 300)
            expected = .init(x: 0, y: 30, width: 1062, height: 840)
        case .top:
            frame = .init(x: 250, y: 500, width: 480, height: 180)
            expected = .init(x: 0, y: 408, width: 1440, height: 462)
        case .bottom:
            frame = .init(x: 250, y: 140, width: 480, height: 180)
            expected = .init(x: 0, y: 30, width: 1440, height: 542)
        }
        let reservations = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: [screen.id: frame])
        let expanded = try #require(reservations.first)
        #expect(expanded.ordinary == expected)
        #expect(try PublicBoundaryPolicy.correction(expanded.usable, reservations: reservations) == expected)
        #expect(expanded.ordinary.geometry.intersection(baseline[0].ordinary.geometry) == expanded.ordinary.geometry)
        #expect(configuration == original)
        #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: [:]) == baseline)
    }

    @Test(arguments: SurfaceEdge.allCases)
    func aShortRailReleasesSpaceWithoutChangingTheConfiguredThickness(_ edge: SurfaceEdge) throws {
        var configuration = HostConfiguration()
        configuration.edge = edge
        let baseline = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen])
        let rail: SurfaceRect
        switch edge {
        case .left: rail = .init(x: 6, y: 400, width: 44, height: 132)
        case .right: rail = .init(x: 1390, y: 400, width: 44, height: 132)
        case .top: rail = .init(x: 500, y: 820, width: 132, height: 44)
        case .bottom: rail = .init(x: 500, y: 36, width: 132, height: 44)
        }
        let current = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: [screen.id: rail])
        let reservation = try #require(current.first)
        let expected = SurfaceRect(x: edge == .left ? 58 : 0, y: edge == .top ? 88 : 30,
            width: edge.isHorizontal ? 1440 : 1382, height: edge.isHorizontal ? 782 : 840)
        #expect(reservation.ordinary == expected)
        #expect(try PublicBoundaryPolicy.correction(reservation.usable, reservations: current) == expected)
        #expect(try PublicBoundaryPolicy.correction(expected, reservations: current) == nil)
        #expect(baseline != current)
        #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen]) == baseline)
    }

    @Test func reflowAlwaysUsesTheUnconstrainedFrameAndDoesNotChaseItsOwnWrites() throws {
        let configuration = HostConfiguration()
        let usable = screen.visibleFrame
        let minimum = SurfaceRect(width: 320, height: 180)
        var journal: PublicBoundaryRecord?
        var frame = usable
        for width in [248.0, 68, 320, 68, 251.5, 420, 68, 248] {
            let panel = SurfaceRect(x: 1440 - width, y: 300, width: width, height: 420)
            let reservations = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
                presentationFrames: [screen.id: panel])
            let target = try #require(try PublicBoundaryPolicy.adjustment(frame, record: journal,
                reservations: reservations, minimum: minimum, visibleAreas: [usable]))
            #expect(target == SurfaceRect(x: 0, y: 30, width: (1440 - width - DesktopWorkArea.avoidanceClearance).rounded(.down), height: 840))
            journal = .init(pid: 42, launch: 8, window: 7, bundle: "test.app", original: usable, applied: target)
            frame = target
            #expect(try PublicBoundaryPolicy.adjustment(frame, record: journal, reservations: reservations,
                minimum: minimum, visibleAreas: [usable]) == nil)
            let taller = SurfaceRect(x: panel.x, y: 70, width: panel.width, height: 800)
            #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
                presentationFrames: [screen.id: taller]) == reservations)
        }
    }

    @Test func shrinkingTheStripRestoresOnlyOwnedWindowsAndRespectsLaterUserEdits() throws {
        let usable = screen.visibleFrame
        let minimum = SurfaceRect(width: 320, height: 180)
        let original = SurfaceRect(x: 600, y: 90, width: 750, height: 600)
        let applied = SurfaceRect(x: 390, y: 90, width: 750, height: 600)
        let record = PublicBoundaryRecord(pid: 42, launch: 8, window: 7, bundle: "test.app", original: original, applied: applied)
        let rail = SurfaceRect(x: 1372, y: 300, width: 68, height: 240)
        let reservations = try PublicBoundaryPolicy.reservations(configuration: .init(), screens: [screen],
            presentationFrames: [screen.id: rail])
        #expect(try PublicBoundaryPolicy.adjustment(applied, record: record, reservations: reservations,
            minimum: minimum, visibleAreas: [usable]) == original)
        let manual = SurfaceRect(x: 105, y: 75, width: 560, height: 360)
        #expect(try PublicBoundaryPolicy.adjustment(manual, record: record, reservations: reservations,
            minimum: minimum, visibleAreas: [usable]) == nil)
        let crossing = SurfaceRect(x: 900, y: 75, width: 540, height: 360)
        #expect(try PublicBoundaryPolicy.adjustment(crossing, record: record, reservations: reservations,
            minimum: minimum, visibleAreas: [usable]) == SurfaceRect(x: 824, y: 75, width: 540, height: 360))
        #expect(try PublicBoundaryPolicy.adjustment(applied, record: record, reservations: [],
            minimum: minimum, visibleAreas: [usable]) == original)
    }

    @Test(arguments: SurfaceEdge.allCases)
    func reflowNeverRequestsGrowthBeyondTheFarEdgeAndJournalsEveryPhase(_ edge: SurfaceEdge) throws {
        let usable = SurfaceRect(x: -1440, y: -810, width: 1440, height: 840)
        func constrained(_ depth: Double) -> SurfaceRect {
            .init(x: usable.x + (edge == .left ? depth : 0),
                  y: usable.y + (edge == .top ? depth : 0),
                  width: usable.width - (edge.isHorizontal ? 0 : depth),
                  height: usable.height - (edge.isHorizontal ? depth : 0))
        }
        let wide = constrained(360), narrow = constrained(68)
        for (from, to) in [(wide, narrow), (narrow, wide), (wide, usable)] {
            let plan = PublicBoundaryPolicy.writePlan(from: from, to: to)
            #expect(plan.frames.first == from)
            #expect(plan.frames.last == to)
            #expect(plan.frames.allSatisfy { usable.geometry.intersection($0.geometry) == $0.geometry })
            var record = PublicBoundaryRecord(pid: 42, launch: 8, window: 7, bundle: "test.app", original: usable, applied: from)
            record.prepareRecovery(from: from, to: to)
            let saved = try JSONDecoder().decode(PublicBoundaryRecord.self, from: JSONEncoder().encode(record))
            #expect(saved.valid)
            #expect(plan.frames.allSatisfy { saved.owns($0) })
        }
    }

    @Test func switchingFromLeftToTopMovesOnlyTheGrowingAxisBeforeResizing() {
        let left = SurfaceRect(x: 300, y: 30, width: 1140, height: 840)
        let top = SurfaceRect(x: 0, y: 210, width: 1440, height: 660)
        let plan = PublicBoundaryPolicy.writePlan(from: left, to: top)
        #expect(plan.beforeSize == SurfaceRect(x: 0, y: 30, width: 1140, height: 840))
        #expect(plan.frames == [left, plan.beforeSize, SurfaceRect(x: 0, y: 30, width: 1440, height: 660), top])
        var record = PublicBoundaryRecord(pid: 42, launch: 8, window: 7, bundle: "test.app", original: screen.visibleFrame, applied: left)
        record.prepareRecovery(from: left, to: top)
        #expect(record.valid)
        #expect(record.pendingFrames == plan.frames)
    }

    @Test func fullscreenExemptsOnlyTheCoveredDisplayAndTheNormalFrameReturns() throws {
        let other = ScreenGeometry(id: "other", frame: .init(x: 1440, y: 0, width: 1200, height: 900),
            visibleFrame: .init(x: 1440, y: 30, width: 1200, height: 840))
        var configuration = HostConfiguration()
        var settings = DisplaySettings()
        settings.placement = .docked
        configuration.displays[other.id] = settings
        let all = [screen, other]
        let frames = [screen.id: SurfaceRect(x: 1372, y: 300, width: 68, height: 200),
                      other.id: SurfaceRect(x: 2400, y: 300, width: 240, height: 200)]
        let ordinary = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: all, presentationFrames: frames)
        let full = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: all,
            presentationFrames: frames, fullscreenDisplays: [screen.id])
        #expect(full.count == 1)
        #expect(full == ordinary.filter { $0.displayID == other.id })
        #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: all,
            presentationFrames: frames, fullscreenDisplays: [screen.id, other.id]).isEmpty)
        #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: all,
            presentationFrames: frames, fullscreenDisplays: []) == ordinary)
    }

    @Test(arguments: [SurfaceEdge.left, .right])
    func minimizedLaunchHasNoFullWidthPassBeforeTheFirstAppKitFrame(_ edge: SurfaceEdge) throws {
        var configuration = HostConfiguration()
        configuration.edge = edge
        configuration.surfaceMinimized = true
        let panelDepth = WorkbenchViewport.columnWidth + WorkbenchVisualPolicy.outerEdgeInset
        let reservationDepth = panelDepth + DesktopWorkArea.avoidanceClearance
        let initial = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen], presentationFrames: [:])
        let rail = SurfaceRect(x: edge == .left ? WorkbenchVisualPolicy.outerEdgeInset : 1440 - panelDepth,
            y: 300, width: WorkbenchViewport.columnWidth, height: 240)
        #expect(initial.first?.ordinary.width == 1440 - reservationDepth)
        #expect(try PublicBoundaryPolicy.reservations(configuration: configuration, screens: [screen],
            presentationFrames: [screen.id: rail]) == initial)
    }

    @Test func secondaryDisplayUsesTheMenuBarOriginAndFloatingStillReservesNothing() throws {
        let upperLeft = ScreenGeometry(id: "upper-left", frame: .init(x: -1600, y: 900, width: 1600, height: 1000),
            visibleFrame: .init(x: -1600, y: 930, width: 1600, height: 940))
        var configuration = HostConfiguration()
        var settings = DisplaySettings()
        settings.edge = .bottom
        settings.placement = .docked
        configuration.displays[upperLeft.id] = settings
        let screens = [screen, upperLeft]
        let baseline = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens)
        let frames = [upperLeft.id: SurfaceRect(x: -1200, y: 1100, width: 700, height: 180)]
        let expanded = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens,
            presentationFrames: frames)
        #expect(expanded.first(where: { $0.displayID == screen.id }) == baseline.first(where: { $0.displayID == screen.id }))
        let secondary = try #require(expanded.first(where: { $0.displayID == upperLeft.id }))
        #expect(secondary.usable == .init(x: -1600, y: -970, width: 1600, height: 940))
        #expect(secondary.ordinary == .init(x: -1600, y: -970, width: 1600, height: 582))

        configuration.displays[upperLeft.id]?.placement = .floating
        let floating = try PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens,
            presentationFrames: frames)
        #expect(floating.map(\.displayID) == [screen.id])
        #expect(try floating == PublicBoundaryPolicy.reservations(configuration: configuration, screens: screens))
    }
}
