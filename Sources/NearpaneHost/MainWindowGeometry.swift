import Foundation
import CoreGraphics

/// Fits the complete native window frame, including its title bar. Existing
/// on-screen placement is preserved; only overflowing edges or size change.
enum MainWindowGeometry {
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
