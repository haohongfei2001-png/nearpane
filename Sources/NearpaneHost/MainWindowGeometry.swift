import AppKit
import CoreGraphics
import NearpaneCore

/// The main window is excluded from AX avoidance. Keep its requested frame
/// separate from the temporary fit, for this display and this window only.
struct MainWindowPlacement {
    private let displayID: UInt32?
    private let preferred: CGRect
    private let target: CGRect
    private(set) var applied: CGRect
    let needsAdjustment: Bool

    init?(current: CGRect, displayID: UInt32?, in workArea: CGRect, previous: Self?,
          minimumFrameSize: CGSize = .zero) {
        // A move, zoom, resize or display transfer supersedes our last fit.
        let unchanged = previous.flatMap { $0.displayID == displayID && $0.applied == current ? $0 : nil }
        let preferred = unchanged?.preferred ?? current
        guard let target = MainWindowGeometry.fitting(preferred, in: workArea, minimumFrameSize: minimumFrameSize) else { return nil }
        self.displayID = displayID
        self.preferred = preferred
        self.target = target
        self.applied = current
        self.needsAdjustment = target != current && unchanged?.target != target
    }

    /// Remember AppKit's actual result, including pixel rounding. The next
    /// didMove/didResize notification must not reapply the same request.
    mutating func apply(using setFrame: (CGRect) -> CGRect) {
        if needsAdjustment { applied = setFrame(target) }
    }
}

/// Fits the complete native window frame, including its title bar. Existing
/// on-screen placement is preserved; only overflowing edges or size change.
enum MainWindowGeometry {
    static let minimumContentSize = CGSize(width: 740, height: 520)

    /// AppKit's resize proposal and AXSize describe the entire window. The
    /// title-bar height can vary with the live window's style and toolbar.
    @MainActor static func minimumFrameSize(of window: NSWindow) -> CGSize {
        window.frameRect(forContentRect: CGRect(origin: .zero, size: minimumContentSize)).size
    }

    /// Our floating sidebar is excluded from the external AX avoidance service.
    /// The product's own window still needs an unobscured title bar after zoom.
    static func workArea(in visibleFrame: CGRect, sidebarFrame: CGRect?, edge: SurfaceEdge) -> CGRect {
        guard let sidebarFrame else { return visibleFrame }
        // Keep the main application window separated from the visible sidebar
        // by the same clearance used by the global ordinary-window reservation.
        let clearance = CGFloat(DesktopWorkArea.avoidanceClearance)
        let reservedFrame = sidebarFrame.insetBy(dx: -clearance, dy: -clearance)
        let overlap = visibleFrame.intersection(reservedFrame)
        guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return visibleFrame }
        var available = visibleFrame
        switch edge {
        case .left:
            available.origin.x = overlap.maxX
            available.size.width = visibleFrame.maxX - overlap.maxX
        case .right:
            available.size.width = overlap.minX - visibleFrame.minX
        case .top:
            available.size.height = overlap.minY - visibleFrame.minY
        case .bottom:
            available.origin.y = overlap.maxY
            available.size.height = visibleFrame.maxY - overlap.maxY
        }
        return available.width > 0 && available.height > 0 ? available : visibleFrame
    }

    /// Use the same work area for the native live-resize proposal and the
    /// final frame fit. Avoid temporarily offering an impossible outer size
    /// while the user is holding a window edge.
    static func liveResizeSize(_ proposed: CGSize, current: CGRect, in workArea: CGRect,
                               minimumFrameSize: CGSize = .zero) -> CGSize {
        fitting(CGRect(origin: current.origin, size: proposed), in: workArea,
                minimumFrameSize: minimumFrameSize)?.size ?? proposed
    }

    static func fitting(_ frame: CGRect, in visibleFrame: CGRect, minimumFrameSize: CGSize = .zero) -> CGRect? {
        let values = [frame.minX, frame.minY, frame.width, frame.height,
                      visibleFrame.minX, visibleFrame.minY, visibleFrame.width, visibleFrame.height,
                      minimumFrameSize.width, minimumFrameSize.height]
        guard !frame.isInfinite, !frame.isNull, !visibleFrame.isInfinite, !visibleFrame.isNull,
              values.allSatisfy(\.isFinite), frame.width > 0, frame.height > 0,
              visibleFrame.width > 0, visibleFrame.height > 0 else { return nil }
        // Keep the ordinary content minimum on a roomy desktop. When the
        // workbench leaves less room, retaining the entire title bar wins.
        let width = min(max(frame.width, minimumFrameSize.width), visibleFrame.width)
        let height = min(max(frame.height, minimumFrameSize.height), visibleFrame.height)
        // Keep the title-bar edge when a shorter work area requires resizing.
        return CGRect(x: min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - width),
                      y: min(max(frame.maxY - height, visibleFrame.minY), visibleFrame.maxY - height),
                      width: width, height: height)
    }
}
