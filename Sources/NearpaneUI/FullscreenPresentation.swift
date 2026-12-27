import AppKit
import ApplicationServices
import NearpaneCore

/// When AppKit has excluded our all-Spaces, fullScreenNone panel, keep a way
/// to reach our own tools. This is not a native window or Space observation.
/// A maximized window, an occluded panel or an incomplete read alone cannot
/// qualify. Never inspect window names or pixels.
struct ExcludedSidebarPresentation {
    private struct Witness: Equatable {
        let pid: pid_t
        let content, panel: UInt32
        let display: String
        let bounds: CGRect
    }
    private var previous: Witness?
    private var firstSeen: TimeInterval = 0
    private(set) var tracking = false
    var needsConfirmation: Bool { previous != nil && !tracking }
    static let settlingTime: TimeInterval = 0.16

    static func missingFromActiveSpace(_ panel: Int, numbers: [NSNumber]?) -> Bool {
        guard panel > 0, let numbers, !numbers.isEmpty else { return false }
        return !numbers.contains { $0.intValue == panel }
    }

    mutating func resolve(rows: [[String: Any]]?, bounds: CGRect, front: pid_t,
                          ordinaryPanel: UInt32?, display: String, now: TimeInterval) -> Bool {
        let prior = previous
        let wasTracking = tracking
        previous = nil
        tracking = false
        // The ordinary panel is withdrawn after switching to the rail.
        // Only the same foreground window can continue that presentation.
        guard now.isFinite, !display.isEmpty, let panel = ordinaryPanel ?? prior?.panel, panel > 0,
              ordinaryPanel != nil || (wasTracking && prior?.display == display && prior?.bounds == bounds),
              front > 0, front != getpid(), !bounds.isEmpty, let rows else { return false }
        var content: UInt32?
        for row in rows {
            guard let number = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  number != panel else { return false }
            guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == front,
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
                  let raw = row[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: raw as CFDictionary),
                  rect == bounds else { continue }
            guard content == nil else { return false }
            content = number
        }
        guard let content, content > 0, ordinaryPanel != nil ||
            (prior?.pid == front && prior?.content == content) else { return false }
        // WindowServer may report a transitional fullscreen-sized window
        // for just one sample. Never withdraw a sidebar on this first hint.
        let candidate = Witness(pid: front, content: content, panel: panel, display: display, bounds: bounds)
        previous = candidate
        if prior != candidate || now < firstSeen { firstSeen = now }
        tracking = now - firstSeen >= Self.settlingTime
        return tracking
    }
}

/// Presentation owns no AX writer, workspace switcher, speech engine or attachment queue.
@MainActor final class FullscreenPresentation {
    private let host: HostSession
    private let tools: FullscreenToolPanelController
    private let controlMonitor = FullscreenControlMonitor()
    private var transitions = [String: FullscreenTransitionCoordinator]()
    private var selection: (display: String, kind: FullscreenToolKind, generation: UUID)?
    private var expiry: Task<Void, Never>?
    private var visibleOn: String?
    private var visibilityLease = UUID()
    var refresh: (() -> Void)?
    var management: ((String, String, Double?) -> Void)?
    var topologyChanged: ((Set<String>) -> Void)?
    private var topology: [String: ScreenGeometry]?
    private var changedAt = [String: Double]()
    private var sessionBoundaryAt: Double?
    private var lastManagement = [String: String]()
    init(host: HostSession, domains: EmbeddedModules?) {
        self.host = host
        self.tools = FullscreenToolPanelController(host: host, domains: domains)
    }

    func sample(screen: ScreenGeometry, override: FullscreenDisplaySample?, now: Date, uptime: Double,
                suspended: Bool = false, systemOverview: MissionControlVisibility = .unknown,
                ownedOrdinaryWindow: Bool = false, appFullscreenDisplay: String? = nil) -> Bool {
        let id = screen.id
        var state = transitions[id] ?? .init()
        if suspended { state.invalidatePresentation() }
        let reading = suspended ? nil : override ?? host.bus.desktop.flatMap { desktop -> FullscreenDisplaySample? in
            guard let native = desktop.native, native.population == .workWindows else { return nil }
            var observation = desktop.fullscreenObservation(for: id, now: now, uptime: uptime)
            // Absence of work windows does not establish that a system overview
            // has ended. Only this empty-desktop return path needs the existing
            // positive Dock observation; initial tools without AX remain usable.
            if case .ordinary = observation, native.emptyDesktopDisplayIDs?.contains(id) == true,
               systemOverview != .ordinary { observation = .unknown }
            var members = Set<ManagedWindowID>()
            if case let .ordinary(.native(_, _, record)) = observation {
                members = Set(desktop.windows.compactMap { item in
                    guard item.displayID == id, item.metadata?.presentation == .confirmed,
                          case let .known(records) = item.membership, records == [record] else { return nil }
                    return ManagedWindowID(item)
                })
            }
            return .init(session: desktop.sessionID, revision: desktop.revision,
                         validUntil: native.beganUptime + FullscreenDisplaySample.maximumLifetime,
                         observation: observation, ordinaryMembers: members, beganUptime: native.beganUptime)
        }
        let measured = reading.flatMap { sample -> FullscreenDisplaySample? in
            if let cutoff = [changedAt[id], sessionBoundaryAt].compactMap({ $0 }).max() {
                guard let began = sample.beganUptime, began >= cutoff, began <= uptime else { return nil }
            }
            return sample
        }
        let accepted = state.observe(measured, uptime: uptime)
        // With no AX reader the normal panel (.fullScreenNone) is absent in
        // native fullscreen. AppKit still reports the active app's fullscreen
        // mode. Use it only on the keyboard-focus display, never for dispatch.
        // A live snapshot with an unknown observation and no snapshot both
        // lack AX evidence. Neither vetoes AppKit's positive focused-screen
        // signal. A positive ordinary reading still overrides that signal.
        let lacksWindowEvidence = measured == nil || measured?.observation == .unknown
        state.setAppPresentationOnly(host.isPublicRelease && lacksWindowEvidence &&
            !suspended && systemOverview != .exposed && !ownedOrdinaryWindow && appFullscreenDisplay == id)
        // Our main window is excluded from the external work-window reader. Its
        // public active-Space state can nevertheless place our own sidebar after
        // a fullscreen return, including a desktop with no external work windows.
        let restoredOwnPresentation = !suspended && systemOverview != .exposed &&
            ownedOrdinaryWindow && state.presentsOwnTools
        if restoredOwnPresentation { state.restoreOwnOrdinaryPresentation() }
        transitions[id] = state
        if state.phase == .native {
            host.reportFullscreen(state.permitsTool(at: uptime)
                ? "已识别本屏原生全屏，普通面板已收起。"
                : "全屏状态暂时无法核对，可使用屏幕边缘的按钮板。", on: id)
        } else if restoredOwnPresentation {
            host.reportFullscreen(nil, on: id)
        } else if accepted, state.returnEvidence == .unconfirmedSource {
            host.reportFullscreen("普通面板已恢复。原空间或原窗口未能核对，未执行空间切换。", on: id)
        } else if accepted, state.returnEvidence == .witnessedSource {
            host.reportFullscreen("系统已返回来源空间，窗口布局由管理器独立核对。", on: id)
        }
        if restoredOwnPresentation {
            revokeManagementWitness(on: id)
        } else if accepted, let measured {
            let result: String?
            switch measured.observation {
            case .native where state.phase == .native: result = "hold"
            case .ordinary where state.phase == .ordinary:
                result = state.returnEvidence == .witnessedSource ? "returned" : "ordinary"
            default: result = nil
            }
            if let result, result != "hold" || lastManagement[id] != result {
                lastManagement[id] = result
                management?(id, result, result == "hold" ? nil : measured.validUntil)
            }
        } else if measured == nil || measured?.observation == .unknown || (measured?.validUntil ?? 0) <= uptime {
            revokeManagementWitness(on: id)
        }
        return state.presentsOwnTools
    }

    static func appFullscreenDisplay(options: NSApplication.PresentationOptions,
                                     focusedScreen: NSScreen?) -> String? {
        guard options.contains(.fullScreen),
              let number = focusedScreen?.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
              CGDisplayIsInMirrorSet(number.uint32Value) == 0,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// Read only public state of this process's ordinary windows. A fullscreen
    /// auxiliary, all-Spaces window, panel or obscured off-Space window must not
    /// manufacture an ordinary desktop or a Space identity.
    static func hasOrdinaryOwnedWindow(on screen: ScreenGeometry, windows: [NSWindow]) -> Bool {
        windows.contains { window in
            guard !(window is NSPanel), window.windowNumber > 0, window.level == .normal,
                  window.isVisible, !window.isMiniaturized, window.isOnActiveSpace,
                  window.occlusionState.contains(.visible), window.styleMask.contains(.titled),
                  !window.styleMask.contains(.fullScreen), !window.styleMask.contains(.nonactivatingPanel),
                  !window.collectionBehavior.contains(.canJoinAllSpaces),
                  !window.collectionBehavior.contains(.moveToActiveSpace),
                  !window.collectionBehavior.contains(.fullScreenAuxiliary),
                  let actual = window.screen,
                  actual.frame == CGRect(x: screen.frame.x, y: screen.frame.y,
                                         width: screen.frame.width, height: screen.frame.height),
                  !actual.frame.intersection(window.frame).isEmpty,
                  let number = actual.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
                  CGDisplayIsInMirrorSet(number.uint32Value) == 0,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
                  CFUUIDCreateString(nil, uuid) as String == screen.id else { return false }
            if #available(macOS 15.0, *), window.collectionBehavior.contains(.canJoinAllApplications) ||
                window.collectionBehavior.contains(.auxiliary) { return false }
            return true
        }
    }

    /// Neither a still-valid pre-sleep sample nor a read begun while the session
    /// was locked can renew a tool or release a manager after the console returns.
    func sessionBoundary(uptime: Double) {
        sessionBoundaryAt = uptime
        hide()
        for id in Array(transitions.keys) {
            transitions[id]?.invalidatePresentation()
            revokeManagementWitness(on: id)
        }
    }

    func updateTopology(_ screens: [ScreenGeometry], uptime: Double) {
        let current = Dictionary(uniqueKeysWithValues: screens.map { ($0.id, $0) })
        guard current != topology else { return }
        let displays = Set(current.keys)
        if topology.map({ Set($0.keys) }) != displays { topologyChanged?(displays) }
        changedAt = changedAt.filter { displays.contains($0.key) }
        if let previous = topology {
            for screen in screens where previous[screen.id] != screen {
                changedAt[screen.id] = uptime
                let sameDisplay = previous[screen.id]?.sharesFullscreenDisplay(with: screen) == true
                // Even a work-area change requires fresh window evidence. Only a
                // display change retires the user's tool and its mounted editor.
                if !sameDisplay { transitions[screen.id]?.invalidatePresentation() }
                revokeManagementWitness(on: screen.id)
                if !sameDisplay && visibleOn == screen.id { hide() }
            }
        }
        topology = current
        for id in transitions.keys where !displays.contains(id) {
            revokeManagementWitness(on: id)
            host.reportFullscreen(nil, on: id)
        }
        transitions = transitions.filter { displays.contains($0.key) }
        lastManagement = lastManagement.filter { displays.contains($0.key) }
        if let visibleOn, !displays.contains(visibleOn) { hide() }
    }

    private func revokeManagementWitness(on display: String) {
        guard lastManagement[display] != "unknown" else { return }
        lastManagement[display] = "unknown"
        management?(display, "unknown", nil)
    }

    func hide() {
        if let id = visibleOn { visibilityLease = UUID(); transitions[id]?.hideTools() }
        visibleOn = nil; selection = nil
        expiry?.cancel(); expiry = nil
        controlMonitor.reset()
        tools.hide()
    }

    var isVisible: Bool { visibleOn != nil }
    var menuSelection: DualSurfaceSelection { tools.domainSelection }

    // The last board key may live in the menu, leaving no mounted rail to
    // deliver a SwiftUI selection callback. Bind the intent to this Space.
    func commitMenuSelection() {
        guard let id = visibleOn, let state = transitions[id], state.presentsOwnTools, safe(id) else { return }
        if let domain = menuSelection.activeModuleID {
            transitions[id]?.openOwnTools()
            selection = (id, FullscreenToolKind(moduleID: domain) ?? .workspace, state.selectionGeneration)
        } else {
            transitions[id]?.hideTools()
            selection = nil
        }
        refresh?()
    }
    func hasNativePresentation(on display: String) -> Bool { transitions[display]?.phase == .native }
    var isCollapsed: Bool { visibleOn.map { transitions[$0]?.toolsOpen != true } ?? false }

    /// Used by the status menu as well as the rail; both operate the one panel.
    @discardableResult func toggleMinimization() -> Bool {
        guard let id = visibleOn, let state = transitions[id],
              state.presentsOwnTools, safe(id) else { return false }
        if state.toolsOpen {
            transitions[id]?.hideTools(); selection = nil
        } else {
            transitions[id]?.openOwnTools()
            selection = (id, .workspace, state.selectionGeneration)
        }
        refresh?()
        return true
    }

    /// Lock, fast user switching, a non-console session, and mirroring
    /// veto the overlay. Third-party application sharing has no universal public indicator.
    private func safe(_ display: String) -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true else { return false }
        return NSScreen.screens.contains { screen in
            guard let n = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue(),
                  CFUUIDCreateString(nil, uuid) as String == display else { return false }
            return CGDisplayIsInMirrorSet(n.uint32Value) == 0
        }
    }

    /// A positive presentation is independent of accessibility access. The
    /// optional hit test can improve placement, never decide whether to show.
    private func controlTarget(on id: String) -> FullscreenControlProbe? {
        guard let state = transitions[id], state.presentsOwnTools,
              let desktopTop = NSScreen.screens.first?.frame.maxY else { return nil }
        let settings = host.configuration.displays[id] ?? .init()
        let edge = settings.edge ?? host.configuration.edge
        let corner = settings.fullscreenTools.corner
        let left = edge == .left || (edge.isHorizontal && (corner == .topLeft || corner == .bottomLeft))
        let owner: pid_t?
        if let witness = state.displayedWindow, let desktop = host.bus.desktop,
           desktop.native?.population == .workWindows,
           desktop.nativeIsFresh(now: Date(), uptime: ProcessInfo.processInfo.systemUptime) {
            owner = FullscreenControlProbe.edgeOwner(in: desktop.windows, display: id,
                                                     left: left, witness: witness)
        } else {
            owner = state.displayedWindow?.pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
        guard let pid = owner, pid > 0, pid != getpid() else { return nil }
        return .init(display: id, generation: state.selectionGeneration, pid: pid,
                     desktopTop: desktopTop, side: left ? .left : .right)
    }

    private func sampleControls() {
        guard tools.permitsAutomaticPlacement, let id = visibleOn, let window = tools.window, window.isVisible,
              window.alphaValue > 0, !window.ignoresMouseEvents, tools.domainSelection.activeModuleID == nil,
              NSEvent.pressedMouseButtons == 0, !window.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) else { return }
        let current = controlTarget(on: id)
        if current != controlMonitor.probe {
            controlMonitor.reset(to: current)
            refresh?()
            return
        }
        guard let current else { return }
        let width = min(WorkbenchViewport.columnWidth, window.frame.width)
        let height = min(window.frame.height, 248)
        let x = current.side == .left ? window.frame.minX : window.frame.maxX - width
        let rail = CGRect(x: x, y: window.frame.maxY - height, width: width, height: height)
        controlMonitor.sample(rail: rail, valid: { [weak self, weak window] in
            guard let self, let window, window.isVisible, window.alphaValue > 0, !window.ignoresMouseEvents,
                  self.visibleOn == id, self.tools.permitsAutomaticPlacement, self.tools.domainSelection.activeModuleID == nil,
                  self.controlTarget(on: id) == current, self.safe(id),
                  NSEvent.pressedMouseButtons == 0, !window.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) else { return false }
            return true
        }, changed: { [weak self] in self?.refresh?() })
    }

    func present(on screen: ScreenGeometry, allowed: Bool, concealedForCapture: Bool = false) {
        let id = screen.id
        let prefs = host.panelPresentationSettings(on: id).fullscreenTools
        if transitions[id]?.expireObservation(at: ProcessInfo.processInfo.systemUptime) == true {
            revokeManagementWitness(on: id)
        }
        guard allowed, host.isRunning, !host.configuration.surfaceHidden, prefs.enabled,
              let state = transitions[id], state.presentsOwnTools,
              safe(id) else { hide(); return }
        if visibleOn != id { hide(); visibleOn = id }
        let generation = state.selectionGeneration, lease = visibilityLease
        if selection?.generation != generation || selection.map({ !prefs.allows($0.kind) }) == true {
            selection = nil; transitions[id]?.hideTools()
        }
        let valid: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            return visibleOn == id && self.visibilityLease == lease && self.host.isRunning && !self.host.configuration.surfaceHidden &&
                self.host.panelPresentationSettings(on: id).fullscreenTools.enabled &&
                self.transitions[id]?.selectionGeneration == generation &&
                self.transitions[id]?.presentsOwnTools == true && self.safe(id)
        }
        let target = controlTarget(on: id)
        let targetChanged = target != controlMonitor.probe
        controlMonitor.reset(to: target)
        tools.show(on: screen, expanded: transitions[id]?.toolsOpen == true ? selection?.kind : nil,
            presentationID: generation, confirmedControls: controlMonitor.controls,
            concealedForCapture: concealedForCapture, permitInteraction: valid, open: { [weak self] kind in
                guard let self, valid(), self.host.panelPresentationSettings(on: id).fullscreenTools.allows(kind) else { return }
                self.transitions[id]?.openOwnTools()
                self.selection = (id, kind, generation)
                self.refresh?()
            }, close: { [weak self] in
                guard let self, valid() else { return }
                self.transitions[id]?.hideTools(); self.selection = nil; self.refresh?()
            })
        if targetChanged { sampleControls() }
        if expiry == nil {
            expiry = Task { [weak self] in
                // A window can finish its transition before it publishes its
                // toolbar. Make one early recheck, then use the normal cadence.
                var settling = true
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(settling ? 220 : 1000)) } catch { return }
                    settling = false
                    guard let self, let id = self.visibleOn else { return }
                    if self.transitions[id]?.presentsOwnTools != true || !self.safe(id) {
                        self.hide(); return
                    }
                    self.sampleControls()
                    if self.transitions[id]?.expireObservation(at: ProcessInfo.processInfo.systemUptime) == true {
                        self.revokeManagementWitness(on: id)
                        self.refresh?()
                    }
                }
            }
        }
    }
}
