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
        if let candidate = fullscreen.min(by: { ($0.metadata?.number ?? 0) < ($1.metadata?.number ?? 0) }) {
            // A real AX fullscreen flag, window identity and the visible frame
            // establish this display's presentation. A failed AX read for an
            // unrelated application or a browser toolbar is not a reason to
            // withdraw the user's tools. This result grants no window writes.
            guard let usable = display.usable else { return .unknown }
            let workArea = SurfaceRect(x: display.frame.x + usable.x, y: display.frame.y + usable.y,
                                       width: usable.width, height: usable.height).geometry
            guard (1...2).contains(fullscreen.count), let window = fullscreenSampleIdentity(candidate),
                  fullscreen.allSatisfy({ item in
                      guard item.displayID == displayID, let info = item.metadata,
                            fullscreenSampleIdentity(item) != nil else { return false }
                      return display.frame.geometry.intersection(info.globalFrame.geometry) == info.globalFrame.geometry
                  }) else { return .unknown }
            let frames = fullscreen.compactMap { $0.metadata?.globalFrame.geometry.intersection(workArea) }
                .sorted { $0.x < $1.x }
            let coversDisplay: Bool
            if frames.count == 1 {
                coversDisplay = fullscreen.count == 1 && frames[0].componentError(from: workArea) <= 2
            } else if frames.count == 2 {
                // Completed native Split View has two independently identified
                // AXFullScreen windows, each full-height, with only the system
                // divider between them. A single half and its picker cannot
                // qualify. Keep a stable member as the presentation anchor so
                // focusing the other half does not collapse the user's tools.
                let left = frames[0], right = frames[1], gap = right.x - left.maxX
                coversDisplay = abs(left.x - workArea.x) <= 2 && abs(right.maxX - workArea.maxX) <= 2 &&
                    gap >= 0 && gap <= 24 && frames.allSatisfy {
                        abs($0.y - workArea.y) <= 2 && abs($0.maxY - workArea.maxY) <= 2
                    }
            } else { coversDisplay = false }
            let front = fullscreen.compactMap { $0.metadata?.frontToBack }.min() ?? Int.max
            guard coversDisplay,
                  !visible.contains(where: { other in
                      guard let info = other.metadata, info.frontToBack < front,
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
