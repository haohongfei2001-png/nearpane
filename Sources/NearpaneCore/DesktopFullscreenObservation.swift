import Foundation

/// Evidence about the currently visible work windows on one physical display.
/// The AX element in a native result belongs to this reader sample, not a cross-process action lease.
public enum DesktopFullscreenObservation: Equatable, Sendable {
    case ordinary(workspace: WorkspaceID?)
    case native(window: ManagedWindowID)
    case unknown
}

extension DesktopSnapshot {
    public func fullscreenObservation(for displayID: String, now: Date, uptime: Double) -> DesktopFullscreenObservation {
        guard isStructurallyValid, nativeIsFresh(now: now, uptime: uptime), let native,
              native.accessibility != .denied,
              let display = displays.first(where: { $0.id == displayID }) else { return .unknown }

        let visible = windows.filter { $0.metadata?.globalFrame.geometry.intersection(display.frame.geometry) != nil }
        let fullscreen = visible.filter { $0.metadata?.fullScreen == true }
        if let candidate = fullscreen.first {
            // A real AX fullscreen flag, window identity and the visible frame
            // establish this display's presentation. A failed AX read for an
            // unrelated application or a browser toolbar is not a reason to
            // withdraw the user's tools. This result grants no window writes.
            guard let usable = display.usable else { return .unknown }
            let workArea = SurfaceRect(x: display.frame.x + usable.x, y: display.frame.y + usable.y,
                                       width: usable.width, height: usable.height).geometry
            guard fullscreen.count == 1, candidate.displayID == displayID,
                  let m = candidate.metadata, let window = fullscreenSampleIdentity(candidate),
                  display.frame.geometry.intersection(m.globalFrame.geometry) == m.globalFrame.geometry,
                  let coverage = m.globalFrame.geometry.intersection(workArea),
                  coverage.componentError(from: workArea) <= 2,
                  !visible.contains(where: { other in
                      guard let info = other.metadata, info.frontToBack < m.frontToBack,
                            info.fullScreen == false, fullscreenSampleIdentity(other) != nil,
                            let covered = info.globalFrame.geometry.intersection(workArea) else { return false }
                      return covered.componentError(from: workArea) <= 2
                  })
            else { return .unknown }
            return .native(window: window)
        }

        // A missing/filtered work-window list cannot prove an empty desktop.
        // This separate reader receipt covers the original, unfiltered CG lists;
        // it resumes presentation only and deliberately has no Space identity.
        if visible.isEmpty, native.emptyDesktopDisplayIDs?.contains(displayID) == true {
            return .ordinary(workspace: nil)
        }

        let workspace = native.rows.first(where: { $0.displayID == displayID })
            .flatMap { workspaceID(display: displayID, record: $0.recordID) }
        guard !visible.isEmpty || workspace != nil else { return .unknown }
        if visible.allSatisfy({ $0.metadata?.fullScreen == false && fullscreenSampleIdentity($0) != nil }) {
            return .ordinary(workspace: workspace)
        }

        // Unknown background windows do not turn a positively identified
        // ordinary foreground window into an indeterminate global desktop.
        // Retain unknown when an unrecognized foreground surface could be the
        // fullscreen owner; only smaller same-app auxiliary surfaces may lead.
        if let front = visible.filter({ $0.metadata?.fullScreen == false && fullscreenSampleIdentity($0) != nil })
            .min(by: { ($0.metadata?.frontToBack ?? Int.max) < ($1.metadata?.frontToBack ?? Int.max) }),
           let main = front.metadata,
           visible.allSatisfy({ item in
               guard let info = item.metadata else { return false }
               return info.frontToBack >= main.frontToBack ||
                   (info.pid == main.pid && info.launchMicroseconds == main.launchMicroseconds &&
                    info.globalFrame.geometry.intersection(main.globalFrame.geometry) == info.globalFrame.geometry &&
                    info.globalFrame != main.globalFrame)
           }) {
            return .ordinary(workspace: nil)
        }

        // Stage Manager keeps small peripheral CG surfaces without matching AX
        // windows. They must not indefinitely retain a prior fullscreen hold
        // after a positively identified ordinary foreground window returns.
        // This exception releases presentation only; it supplies no Space or
        // window-management identity and does not alter the native branch above.
        guard native.stageManagerEnabled == true,
              let foreground = visible.min(by: { ($0.metadata?.frontToBack ?? -1) < ($1.metadata?.frontToBack ?? -1) }),
              foreground.displayID == displayID, foreground.metadata?.fullScreen == false,
              foreground.metadata?.isOnscreen == true, foreground.metadata?.onActiveDesktop == true,
              fullscreenSampleIdentity(foreground) != nil,
              visible.allSatisfy({
                  ($0.metadata?.fullScreen == false && fullscreenSampleIdentity($0) != nil) ||
                      isPeripheralStageManagerSurface($0, behind: foreground, on: display)
              }) else { return .unknown }
        return .ordinary(workspace: nil)
    }

    private func isPeripheralStageManagerSurface(_ window: WindowObservation, behind foreground: WindowObservation,
                                                  on display: DisplayObservation) -> Bool {
        guard window.displayID == display.id, window.confidence == .unknown,
              let m = window.metadata, let front = foreground.metadata,
              m.pid > 0, m.number > 0, (m.launchMicroseconds ?? 0) > 0,
              m.frontToBack > front.frontToBack, m.isOnscreen == true, m.onActiveDesktop == true,
              m.element == nil, m.axFrame == nil, m.axStandardWindowNumber == nil,
              m.fullScreen == nil, m.minimized == nil, m.fullscreenToolbarOwner == nil else { return false }
        let frame = m.globalFrame.geometry, screen = display.frame.geometry
        let limit = min(240, min(screen.width, screen.height) / 4)
        guard frame.isValid, frame.width <= limit, frame.height <= limit,
              screen.intersection(frame) == frame, frame.intersection(front.globalFrame.geometry) == nil else { return false }
        // A small central work window is still unknown. Only the outer side
        // bands qualify; size alone does not identify a thumbnail or its owner.
        return frame.maxX <= screen.x + limit || frame.x >= screen.maxX - limit
    }

    private func fullscreenSampleIdentity(_ window: WindowObservation) -> ManagedWindowID? {
        guard window.confidence == .corroboratedMetadata || window.confidence == .geometryOnly,
              let m = window.metadata, m.presentation == .confirmed, m.minimized == false,
              m.axStandardWindowNumber == m.number, let launch = m.launchMicroseconds, launch > 0,
              let element = m.element else { return nil }
        return .init(pid: m.pid, launch: launch, number: m.number, element: element)
    }
}

extension WindowObservation {
    /// AppKit can draw a native window's toolbar in a separate layer-zero CG
    /// window. Only the reader's explicit AX parent receipt permits that surface
    /// in front of its own fullscreen owner; geometry alone is never sufficient.
    func isToolbarSurface(of candidate: WindowObservation, identity: ManagedWindowID) -> Bool {
        guard confidence == .unknown, displayID == candidate.displayID,
              let m = metadata, let parent = candidate.metadata,
              m.fullscreenToolbarOwner == identity, m.number != identity.number,
              m.pid == identity.pid, m.launchMicroseconds == identity.launch,
              parent.pid == identity.pid, parent.launchMicroseconds == identity.launch,
              parent.number == identity.number, parent.element == identity.element,
              parent.axStandardWindowNumber == parent.number, parent.fullScreen == true,
              parent.minimized == false, parent.presentation == .confirmed,
              candidate.confidence == .geometryOnly || candidate.confidence == .corroboratedMetadata,
              m.element == nil, m.axFrame == nil, m.axStandardWindowNumber == nil,
              m.fullScreen == nil, m.minimized == nil, m.isOnscreen == true, m.onActiveDesktop == true,
              m.globalFrame != parent.globalFrame,
              parent.globalFrame.geometry.intersection(m.globalFrame.geometry) == m.globalFrame.geometry
        else { return false }
        return true
    }
}
