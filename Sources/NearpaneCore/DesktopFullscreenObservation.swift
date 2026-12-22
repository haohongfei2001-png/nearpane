import Foundation

/// Evidence about the currently visible work windows on one physical display.
/// The AX element in a native result belongs to this reader sample, not a cross-process action lease.
public enum DesktopFullscreenObservation: Equatable, Sendable {
    case ordinary(workspace: WorkspaceID?)
    case native(window: ManagedWindowID)
    case unknown
}

extension DesktopSnapshot {
    // Suppress the ordinary panel as soon as the reader identifies the
    // display's current native fullscreen Space. Showing a fullscreen tool
    // still needs its own live, frontmost AX window and geometry below.
    func hasCurrentFullscreenSpace(on display: String) -> Bool {
        guard separateSpaces == true, native?.population == .workWindows,
              native?.spaces == .observed else { return false }
        let matching = scopes.filter { $0.displayID == display }
        guard matching.count == 1, let scope = matching.first else { return false }
        let current = scope.records.filter(\.isCurrent)
        return current.count == 1 && current.first?.nativeKind == .fullscreen
    }

    public func fullscreenObservation(for displayID: String, now: Date, uptime: Double) -> DesktopFullscreenObservation {
        guard isStructurallyValid, nativeIsFresh(now: now, uptime: uptime), let native,
              native.accessibility != .denied,
              let display = displays.first(where: { $0.id == displayID }) else { return .unknown }

        let visible = windows.filter { $0.metadata?.globalFrame.geometry.intersection(display.frame.geometry) != nil }
        let fullscreen = visible.filter { item in
            guard item.displayID == displayID, let info = item.metadata, info.fullScreen == true,
                  info.onActiveDesktop != false, fullscreenSampleIdentity(item) != nil else { return false }
            return display.frame.geometry.intersection(info.globalFrame.geometry) == info.globalFrame.geometry
        }
        if let candidate = fullscreen.min(by: { ($0.metadata?.number ?? 0) < ($1.metadata?.number ?? 0) }) {
            // A real AX fullscreen flag, window identity and the visible frame
            // establish this display's presentation. A failed AX read for an
            // unrelated application or a browser toolbar is not a reason to
            // withdraw the user's tools. This result grants no window writes.
            let workArea = display.usable.map {
                SurfaceRect(x: display.frame.x + $0.x, y: display.frame.y + $0.y,
                            width: $0.width, height: $0.height).geometry
            } ?? display.frame.geometry
            guard let window = fullscreenSampleIdentity(candidate) else { return .unknown }
            // AXFullScreen describes the system mode independently for each
            // window. Native content may leave room for other system surfaces;
            // its size, count and arrangement do not grant presentation. The
            // lowest window number keeps the anchor stable between split panes.
            let front = fullscreen.compactMap { $0.metadata?.frontToBack }.min() ?? Int.max
            guard !visible.contains(where: { other in
                      guard let info = other.metadata, info.frontToBack < front,
                            info.fullScreen == false, fullscreenSampleIdentity(other) != nil,
                            let covered = info.globalFrame.geometry.intersection(workArea) else { return false }
                      return covered.componentError(from: workArea) <= 2
                  })
            else { return .unknown }
            return .native(window: window)
        }

        guard !hasCurrentFullscreenSpace(on: displayID) else { return .unknown }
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

        return .unknown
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
    /// Validate an optional diagnostic relationship for AppKit's separate toolbar
    /// window. An absent relationship does not hide a positively identified
    /// fullscreen owner, but a contradictory supplied receipt is malformed.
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
