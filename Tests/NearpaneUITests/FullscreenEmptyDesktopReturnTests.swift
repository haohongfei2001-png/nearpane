import AppKit
import NearpaneCore
import Testing
@testable import NearpaneUI

/// Supply public visibility facts without displaying a test window on the
/// desktop. Its frame, backing window number and owning NSScreen remain native.
@MainActor private final class OrdinaryOwnedPresentationWindow: NSWindow {
    override var isVisible: Bool { true }
    override var isMiniaturized: Bool { false }
    override var isOnActiveSpace: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

@MainActor struct FullscreenEmptyDesktopReturnTests {
    private let frame = SurfaceRect(width: 900, height: 700)

    @Test func unavailableReaderUsesOnlyPositiveFocusedAppFullscreenForOwnedTools() throws {
        _ = NSApplication.shared
        let focus = try #require(NSScreen.main)
        let display = try #require(FullscreenPresentation.appFullscreenDisplay(
            options: [.fullScreen], focusedScreen: focus))
        #expect(FullscreenPresentation.appFullscreenDisplay(
            options: [.autoHideDock, .autoHideMenuBar], focusedScreen: focus) == nil)
        #expect(FullscreenPresentation.appFullscreenDisplay(options: [.fullScreen], focusedScreen: nil) == nil)
        let host = HostSession(store: MemoryConfigurationStore(), publicRelease: true)
        let view = FullscreenPresentation(host: host, domains: nil)
        let screen = ScreenGeometry(id: display, frame: frame, visibleFrame: frame)
        var changes = [String]()
        view.management = { _, value, _ in changes.append(value) }
        func sample(_ active: String?, suspended: Bool = false, overview: MissionControlVisibility = .unknown,
                    owned: Bool = false) -> Bool {
            view.sample(screen: screen, override: nil, now: Date(), uptime: 101, suspended: suspended,
                        systemOverview: overview, ownedOrdinaryWindow: owned, appFullscreenDisplay: active)
        }
        #expect(!sample(nil))
        #expect(!sample("another-display"))
        #expect(sample(display))
        #expect(!sample(display, suspended: true))
        #expect(!sample(display, overview: .exposed))
        #expect(!sample(display, owned: true))
        #expect(sample(display, overview: .ordinary))
        #expect(!sample(nil))
        #expect(changes == ["unknown"])
        #expect(host.bus.desktop == nil)

        let ordinary = FullscreenDisplaySample(session: UUID(), revision: 1, validUntil: 120,
            observation: .ordinary(workspace: nil))
        #expect(!view.sample(screen: screen, override: ordinary, now: Date(), uptime: 102,
                             appFullscreenDisplay: display))
        #expect(changes == ["unknown", "ordinary"])
    }

    @Test func focusedFullScreenWithPartialDesktopEvidenceOnlyPresentsOurOwnRail() {
        let host = HostSession(store: MemoryConfigurationStore(), publicRelease: true)
        let view = FullscreenPresentation(host: host, domains: nil)
        let screen = ScreenGeometry(id: "focus", frame: frame, visibleFrame: frame)
        let session = UUID()
        func sample(_ revision: UInt64, _ observation: DesktopFullscreenObservation,
                    focus: String?, overview: MissionControlVisibility = .ordinary) -> Bool {
            let tick = Double(revision) + 10
            let input = FullscreenDisplaySample(session: session, revision: revision, validUntil: tick + 1,
                observation: observation)
            return view.sample(screen: screen, override: input, now: Date(), uptime: tick,
                systemOverview: overview, appFullscreenDisplay: focus)
        }
        #expect(sample(1, .unknown, focus: "focus"))
        #expect(!sample(2, .unknown, focus: "other"))
        #expect(!sample(3, .unknown, focus: "focus", overview: .exposed))
        #expect(!sample(4, .ordinary(workspace: nil), focus: "focus"))
        #expect(!sample(5, .unknown, focus: nil))
        #expect(host.bus.desktop == nil)
    }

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

    @Test func ownOrdinaryMainWindowRestoresOnlyPresentationAfterAnUnknownDesktopHandoff() {
        let host = HostSession(store: MemoryConfigurationStore())
        let view = FullscreenPresentation(host: host, domains: nil)
        let screen = ScreenGeometry(id: "display", frame: frame, visibleFrame: frame)
        let session = UUID(), date = Date()
        let window = ManagedWindowID(pid: 91, launch: 101, number: 12, element: UUID())
        var events = [String]()
        view.management = { _, state, _ in events.append(state) }
        view.updateTopology([screen], uptime: 99)
        func sample(_ revision: UInt64, _ observation: DesktopFullscreenObservation, began: Double) -> FullscreenDisplaySample {
            .init(session: session, revision: revision, validUntil: began + 12,
                  observation: observation, beganUptime: began)
        }
        let native = sample(1, .native(window: window), began: 100)
        #expect(view.sample(screen: screen, override: native, now: date, uptime: 101))
        view.sessionBoundary(uptime: 102)
        // The cached pre-boundary native read is inadmissible. Our ordinary main
        // window still supplies a current public presentation fact without AX.
        #expect(!view.sample(screen: screen, override: native, now: date, uptime: 103,
                             systemOverview: .unknown, ownedOrdinaryWindow: true))
        #expect(events == ["hold", "unknown"])
        #expect(host.bus.desktop == nil)
        // A later actual fullscreen/ordinary cycle is accepted normally and
        // never manufactures a return to the lost source Space.
        #expect(view.sample(screen: screen, override: sample(2, .native(window: window), began: 104),
                            now: date, uptime: 105))
        #expect(!view.sample(screen: screen, override: sample(3, .ordinary(workspace: nil), began: 106),
                             now: date, uptime: 107))
        #expect(events == ["hold", "unknown", "hold", "ordinary"])
    }

    @Test func ownedWindowPresentationCannotCrossSuspensionOrAnExposedSystemOverview() {
        let host = HostSession(store: MemoryConfigurationStore())
        let view = FullscreenPresentation(host: host, domains: nil)
        let screen = ScreenGeometry(id: "display", frame: frame, visibleFrame: frame)
        let session = UUID(), date = Date()
        let window = ManagedWindowID(pid: 91, launch: 101, number: 12, element: UUID())
        var events = [String]()
        view.management = { _, state, _ in events.append(state) }
        let entered = view.sample(screen: screen, override: .init(session: session, revision: 1, validUntil: 120,
            observation: .native(window: window)), now: date, uptime: 100)
        #expect(entered)
        let suspended = view.sample(screen: screen, override: nil, now: date, uptime: 101,
                                    suspended: true, systemOverview: .ordinary, ownedOrdinaryWindow: true)
        #expect(suspended)
        let overview = view.sample(screen: screen, override: .init(session: session, revision: 2, validUntil: 120,
            observation: .unknown), now: date, uptime: 102, systemOverview: .exposed, ownedOrdinaryWindow: true)
        #expect(overview)
        let returned = view.sample(screen: screen, override: .init(session: session, revision: 3, validUntil: 120,
            observation: .unknown), now: date, uptime: 103, systemOverview: .ordinary, ownedOrdinaryWindow: true)
        #expect(!returned)
        #expect(events == ["hold", "unknown"])
    }

    @Test func partiallyOffscreenOwnedOrdinaryWindowRestoresOnlyItsActualDisplay() throws {
        _ = NSApplication.shared
        let actual = try #require(NSScreen.screens.first)
        let screen = try #require(SystemScreens.geometry().first)
        let window = OrdinaryOwnedPresentationWindow(contentRect: .init(x: actual.frame.midX, y: actual.frame.midY,
            width: 160, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setFrameOrigin(.init(x: actual.frame.maxX - 100, y: actual.frame.midY - 60))
        #expect(window.screen === actual)
        #expect(!actual.frame.contains(window.frame) && !actual.frame.intersection(window.frame).isEmpty)
        #expect(FullscreenPresentation.hasOrdinaryOwnedWindow(on: screen, windows: [window]))

        let other = ScreenGeometry(id: "another-display", frame: screen.frame, visibleFrame: screen.visibleFrame)
        #expect(!FullscreenPresentation.hasOrdinaryOwnedWindow(on: other, windows: [window]))
        window.collectionBehavior = [.canJoinAllSpaces]
        #expect(!FullscreenPresentation.hasOrdinaryOwnedWindow(on: screen, windows: [window]))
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
