import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct FullscreenEmptyDesktopReturnTests {
    private let frame = SurfaceRect(width: 900, height: 700)

    private func snapshot(session: UUID, revision: UInt64, full: Bool?, date: Date) -> DesktopSnapshot {
        let request = DesktopReadRequest(session: session, revision: revision, parentPID: 1,
            fixtureWindows: nil, anchors: [], experimentalSpaces: false)
        let display = DisplayObservation(id: "display", frame: frame, rotationDegrees: 0,
            backingScale: 2, usable: frame)
        let windows: [WindowObservation] = full.map { fullscreen in
            [.init(id: "ordinary-or-fullscreen", displayID: display.id, bounds: frame, membership: .unknown,
                confidence: .geometryOnly, metadata: .init(number: 7, pid: 12, launchMicroseconds: 6,
                    element: UUID(), globalFrame: frame, frontToBack: 0, minimized: false, fullScreen: fullscreen,
                    axFrame: frame, isOnscreen: true, axStandardWindowNumber: 7))]
        } ?? []
        return .observed(request, from: date, to: date, build: "test", topology: "one", consistent: true,
            separateSpaces: true, displays: [display], scopes: [], windows: windows,
            evidence: .init(population: .workWindows, accessibility: .available, spaces: .disabled,
                rows: [], windowLimitReached: false, beganUptime: 100, endedUptime: 100.1,
                emptyDesktopDisplayIDs: full == nil ? [display.id] : nil))
    }

    @Test func emptyReturnKeepsTheNativeHoldUntilTheExistingDockObserverIsPositivelyOrdinary() throws {
        let host = HostSession(store: MemoryConfigurationStore())
        let view = FullscreenPresentation(host: host, domains: nil)
        let screen = ScreenGeometry(id: "display", frame: frame, visibleFrame: frame)
        let session = UUID(), date = Date()
        var events = [String]()
        view.management = { _, state, _ in events.append(state) }
        view.updateTopology([screen], uptime: 99)
        let nativeAccepted = host.bus.acceptDesktop(snapshot(session: session, revision: 1, full: true, date: date), now: date)
        try #require(nativeAccepted)
        let entered = view.sample(screen: screen, override: nil, now: date, uptime: 101, systemOverview: .ordinary)
        #expect(entered)
        for (revision, state) in [(UInt64(2), MissionControlVisibility.unknown), (3, .exposed), (4, .ordinary)] {
            let accepted = host.bus.acceptDesktop(snapshot(session: session, revision: revision, full: nil, date: date), now: date)
            try #require(accepted)
            let held = view.sample(screen: screen, override: nil, now: date, uptime: 101, systemOverview: state)
            #expect(held == (state != .ordinary))
        }
        #expect(events == ["hold", "unknown", "ordinary"])
        #expect(host.bus.desktop?.native?.rows.isEmpty == true)
        #expect(host.bus.desktop?.scopes.isEmpty == true)
        #expect(host.bus.desktop?.userSpaceSemantics == .unknown)
    }

    @Test func anObservedOrdinaryWorkWindowDoesNotDependOnTheEmptyDesktopException() throws {
        let host = HostSession(store: MemoryConfigurationStore())
        let view = FullscreenPresentation(host: host, domains: nil)
        let screen = ScreenGeometry(id: "display", frame: frame, visibleFrame: frame)
        let session = UUID(), date = Date()
        view.updateTopology([screen], uptime: 99)
        let nativeAccepted = host.bus.acceptDesktop(snapshot(session: session, revision: 1, full: true, date: date), now: date)
        try #require(nativeAccepted)
        let entered = view.sample(screen: screen, override: nil, now: date, uptime: 101, systemOverview: .ordinary)
        #expect(entered)
        let ordinaryAccepted = host.bus.acceptDesktop(snapshot(session: session, revision: 2, full: false, date: date), now: date)
        try #require(ordinaryAccepted)
        let held = view.sample(screen: screen, override: nil, now: date, uptime: 101, systemOverview: .unknown)
        #expect(!held)
    }

    @Test func emptyReturnDoesNotUseAnExpiredOrUnstampedOrdinaryDockRead() {
        let host = HostSession(store: MemoryConfigurationStore())
        let primary = EdgeWindowController(host: host)
        let panels = DisplayPanels(host: host, primary: primary, missionControlReader: .init(), present: { _ in })
        defer { panels.stop(); primary.close() }
        panels.setMissionControl(.ordinary, interval: (10, 10.2))
        #expect(panels.emptyDesktopSystemOverview(at: 10.75) == .ordinary)
        #expect(panels.emptyDesktopSystemOverview(at: 10.76) == .unknown)
        panels.setMissionControl(.ordinary)
        #expect(panels.emptyDesktopSystemOverview(at: 10.3) == .unknown)
        panels.setMissionControl(.exposed, interval: (10, 10.2))
        #expect(panels.emptyDesktopSystemOverview(at: 10.3) == .exposed)
        panels.setMissionControl(.unknown, interval: (10, 10.2))
        #expect(panels.emptyDesktopSystemOverview(at: 10.3) == .unknown)

    }
}
