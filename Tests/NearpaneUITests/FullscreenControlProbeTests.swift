import AppKit
import ApplicationServices
import Testing
import NearpaneCore
@testable import NearpaneUI

struct FullscreenControlProbeTests {
    private func owner() -> FullscreenControlProbe {
        .init(display: "secondary", generation: UUID(), pid: 123, desktopTop: 900, side: .left)
    }

    @Test func splitViewUsesTheAppAtTheRailEdgeWithoutChangingItsPresentationWitness() {
        let witness = ManagedWindowID(pid: 81, launch: 11, number: 1, element: UUID())
        func pane(_ pid: Int32, _ x: Double, display: String = "d", full: Bool = true) -> WindowObservation {
            let number = UInt32(pid - 80)
            let frame = SurfaceRect(x: x, y: 0, width: 600, height: 900)
            return .init(id: String(pid), displayID: display, bounds: frame, membership: .unknown,
                         confidence: .corroboratedMetadata, metadata: .init(number: number, pid: pid,
                         launchMicroseconds: 11, element: pid == witness.pid ? witness.element : UUID(),
                         globalFrame: frame, frontToBack: 1, minimized: false, fullScreen: full,
                         axFrame: frame, isOnscreen: true, axStandardWindowNumber: number, onActiveDesktop: true))
        }
        let windows = [pane(81, -1200), pane(82, -600), pane(83, 0, display: "other"), pane(84, 120, full: false)]
        #expect(FullscreenControlProbe.edgeOwner(in: windows, display: "d", left: true, witness: witness) == 81)
        #expect(FullscreenControlProbe.edgeOwner(in: windows, display: "d", left: false, witness: witness) == 82)
        #expect(FullscreenControlProbe.edgeOwner(in: Array(windows.dropFirst()), display: "d", left: false,
                                                 witness: witness) == 81)
    }

    @Test func mixedScaleDesktopUsesPointsAndThePrimaryScreenOrigin() throws {
        let probe = owner()
        // Screen to the left of the primary, with its top edge above it.
        let rail = CGRect(x: -1600, y: 1080, width: 68, height: 188)
        let points = probe.samples(anchor: rail, rail: rail)
        #expect(!points.isEmpty && points.count <= 30)
        #expect(points.allSatisfy { $0.x >= -1600 && $0.x < -1532 && $0.y >= -368 && $0.y < -180 })
        #expect(points.contains { $0.x == -1566 })
        let frame = CGRect(x: -1596, y: -368, width: 28, height: 26)
        let hit = try #require(points.first(where: { frame.contains($0) }))
        let obstacle = probe.obstruction(role: "AXButton", frame: frame, at: hit)
        #expect(obstacle == SurfaceRect(x: -1602, y: 1236, width: 40, height: 38))
        let below = CGRect(x: 1250, y: -750, width: 68, height: 188)
        let moved = probe.samples(anchor: rail, rail: below)
        #expect(moved.count > points.count && moved.count <= 40)
        #expect(moved.starts(with: probe.samples(anchor: below, rail: below)))
        #expect(moved.contains { $0.y > 1462 && $0.y < 1650 })
    }

    @Test func smallActionsCannotFitBetweenSamplesOnAnyRail() {
        let probe = owner()
        for height: CGFloat in [68, 128, 188, 248] {
            let rail = CGRect(x: -800, y: 900 - height, width: 68, height: height)
            let points = probe.samples(anchor: rail, rail: rail)
            #expect(points.count <= 40)
            // 20 pt controls can be anywhere inside the footprint, even
            // directly between two lanes or on the fourth button row.
            let misses = (0...Int(height - 20)).contains { y in
                (0...48).contains { x in
                    let box = CGRect(x: x - 800, y: y, width: 20, height: 20)
                    return !points.contains(where: { box.contains($0) })
                }
            }
            #expect(!misses, "Uncovered 20 pt control on rail height \(height)")
        }
    }

    @Test @MainActor func aSecondObstacleCannotBounceFourButtonsBackOntoTheFirst() async throws {
        let bounds = SurfaceRect(width: 900, height: 1100)
        var settings = DisplaySettings()
        settings.edge = .left
        let column = try #require(FullscreenColumn(screen: ScreenGeometry(id: "secondary", frame: bounds,
            visibleFrame: bounds), settings: settings, buttons: 4, obstacles: []))
        let probe = owner()
        let monitor = FullscreenControlMonitor()
        monitor.reset(to: probe)
        let preferred = 0.5
        var position = column.automaticFraction(preferred: preferred, controls: [])
        let initial = column.top(position)
        let left = column.bounds.minX
        let obstacles = [initial - 142, initial + 56].map {
            CGRect(x: left + 8, y: probe.desktopTop - $0, width: 24, height: 24)
        }
        func frame() -> CGRect {
            CGRect(x: left, y: column.top(position) - column.railHeight, width: 68, height: column.railHeight)
        }
        let anchor = frame()
        for step in 0..<6 {
            let rail = frame()
            let points = probe.samples(anchor: anchor, rail: rail)
            let hits = obstacles.compactMap { box -> SurfaceRect? in
                guard let point = points.first(where: { box.contains($0) }) else { return nil }
                return probe.obstruction(role: "AXButton", frame: box, at: point)
            }
            if step < 2 { try #require(hits.count == 1) }
            let reading = monitor.sample(rail: rail, now: Double(step),
                reader: { _, _, _ in hits }, valid: { true }, changed: {})
            let task = try #require(reading)
            await task.value
            position = column.automaticFraction(preferred: preferred, controls: monitor.controls, previous: position)
            if step == 5 { #expect(monitor.controls.isEmpty) }
            if step >= 1 {
                let adjusted = frame()
                let ax = CGRect(x: adjusted.minX, y: probe.desktopTop - adjusted.maxY,
                                width: adjusted.width, height: adjusted.height)
                #expect(!obstacles.contains(where: { ax.intersects($0) }))
            }
        }
    }

    @Test func acceptsSmallControlsButNeverTreatsDocumentsOrStaleHitsAsControls() {
        let probe = owner()
        let box = CGRect(x: 0, y: 30, width: 64, height: 32)
        let point = CGPoint(x: 24, y: 37)
        for role in [kAXToolbarRole, "AXSlider", "AXTextField", "AXCheckBox", "AXPopUpButton", "AXLink"] {
            #expect(probe.obstruction(role: role, frame: box, at: point) != nil)
        }
        for role in ["AXWebArea", "AXStaticText", "AXGroup", "AXScrollArea", "AXWindow"] {
            #expect(probe.obstruction(role: role, frame: box, at: point) == nil)
        }
        #expect(probe.obstruction(role: "AXButton", frame: box, at: .zero) == nil)
        #expect(probe.obstruction(role: "AXButton", frame: .infinite, at: point) == nil)
        #expect(probe.obstruction(role: "AXButton", frame: .zero, at: .zero) == nil)
        #expect(probe.samples(anchor: .null, rail: .zero).isEmpty)
    }

    @Test @MainActor func emptyFirstReadAllowsOnlyOneEarlyRetryForALateToolbar() async throws {
        let monitor = FullscreenControlMonitor()
        monitor.reset(to: owner())
        let rail = CGRect(x: 1200, y: 140, width: 68, height: 188)
        func read(_ now: TimeInterval) -> Task<Void, Never>? {
            monitor.sample(rail: rail, now: now, reader: { _, _, _ in [] },
                           valid: { true }, changed: { Issue.record("Empty results moved the rail") })
        }
        let initial = try #require(read(0))
        await initial.value
        #expect(read(0.1) == nil)
        let settling = try #require(read(0.22))
        await settling.value
        #expect(read(0.5) == nil)
        let steady = try #require(read(1.22))
        await steady.value
    }

    @Test @MainActor func lateReadsCannotRepositionANewOwnerOrAMovingPanel() async throws {
        let monitor = FullscreenControlMonitor()
        let rail = CGRect(x: 1200, y: 140, width: 68, height: 188)
        let button = SurfaceRect(x: 1200, y: 146, width: 28, height: 32)
        var updates = 0
        func sample(_ t: TimeInterval, _ value: [SurfaceRect]?, _ valid: Bool = true) -> Task<Void, Never>? {
            monitor.sample(rail: rail, now: t, reader: { _, _, _ in value },
                           valid: { valid }, changed: { updates += 1 })
        }
        monitor.reset(to: owner())
        let stale = try #require(sample(0, [button]))
        monitor.reset(to: owner())
        await stale.value
        #expect(updates == 0 && monitor.controls.isEmpty)
        let moving = try #require(sample(0, [button], false))
        await moving.value
        #expect(updates == 0 && monitor.controls.isEmpty)
        let live = try #require(sample(1, [button]))
        #expect(sample(1, [button]) == nil)
        await live.value
        #expect(updates == 1 && monitor.controls == [button])
        #expect(sample(1.2, []) == nil)
        let noReply = try #require(sample(2, nil))
        await noReply.value
        let transient = try #require(sample(3, []))
        await transient.value
        #expect(updates == 1 && monitor.controls == [button])
        let gone = try #require(sample(4, []))
        await gone.value
        #expect(updates == 2 && monitor.controls.isEmpty)
        monitor.reset()
        #expect(sample(5, [button]) == nil)
    }
}
