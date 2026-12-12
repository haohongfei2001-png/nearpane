import Foundation
import CoreGraphics
import NearpaneCore

/// Fits the complete native window frame, including its title bar. Existing
/// on-screen placement is preserved; only overflowing edges or size change.
enum MainWindowGeometry {
    /// Our floating sidebar is excluded from the external AX avoidance service.
    /// The product's own window still needs an unobscured title bar after zoom.
    static func workArea(in visibleFrame: CGRect, sidebarFrame: CGRect?, edge: SurfaceEdge) -> CGRect {
        guard let sidebarFrame else { return visibleFrame }
        let overlap = visibleFrame.intersection(sidebarFrame)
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
    static func liveResizeSize(_ proposed: CGSize, current: CGRect, in workArea: CGRect) -> CGSize {
        fitting(CGRect(origin: current.origin, size: proposed), in: workArea)?.size ?? proposed
    }

    static func fitting(_ frame: CGRect, in visibleFrame: CGRect) -> CGRect? {
        let values = [frame.minX, frame.minY, frame.width, frame.height,
                      visibleFrame.minX, visibleFrame.minY, visibleFrame.width, visibleFrame.height]
        guard !frame.isInfinite, !frame.isNull, !visibleFrame.isInfinite, !visibleFrame.isNull,
              values.allSatisfy(\.isFinite), frame.width > 0, frame.height > 0,
              visibleFrame.width > 0, visibleFrame.height > 0 else { return nil }
        let width = min(frame.width, visibleFrame.width)
        let height = min(frame.height, visibleFrame.height)
        // Keep the title-bar edge when a shorter work area requires resizing.
        return CGRect(x: min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - width),
                      y: min(max(frame.maxY - height, visibleFrame.minY), visibleFrame.maxY - height),
                      width: width, height: height)
    }
}
