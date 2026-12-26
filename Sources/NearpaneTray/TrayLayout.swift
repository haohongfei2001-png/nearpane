import Foundation
import NearpaneCore

enum TrayContentSlot: Equatable, Hashable {
    case shot(UUID), camera, spacer
}

/// The V2.3 warehouse owns layout; image fitting never crops or stretches a shot.
public enum TrayLayout {
    /// Keep the visible grid intact. A two-row tray must not silently scroll
    /// its top pair out of view to fit an attachment error below the images.
    static func noticeAtSide(height: CGFloat, padding: CGFloat, notice: CGFloat,
                             rows: Int = 1, gap: CGFloat = WorkbenchVisualPolicy.trayGap) -> Bool {
        let row = WorkbenchVisualPolicy.trayRowHeight
        let grid = 2 * padding + row + (rows > 1 ? row + gap : 0)
        return notice > 0 && height < grid + notice
    }

    static func warehouseCellWidth(viewport: CGFloat, padding: CGFloat, gap: CGFloat, displayScale: CGFloat,
                                   columns: Int = 2) -> CGFloat {
        // NSClipView aligns its viewport to backing pixels. A fractional pair
        // must fit that native width or FlowLayout wraps the camera into a
        // third/fourth row while the warehouse still addresses two columns.
        let scale = max(1, displayScale)
        let nativeWidth = (viewport * scale).rounded(.down) / scale
        let count = CGFloat(max(1, columns))
        return max(1, (((nativeWidth - 2 * padding - gap * (count - 1)) / count) * scale).rounded(.down) / scale)
    }

    public static func fitted(pixels: CGSize, cell: CGSize) -> CGSize {
        guard pixels.width > 0, pixels.height > 0 else { return .zero }
        let scale = max(0, min(1, cell.width / pixels.width, cell.height / pixels.height))
        return .init(width: pixels.width * scale, height: pixels.height * scale)
    }
}

/// Capture actions stay inside the camera's existing grid cell. A narrow,
/// tall horizontal board has room for two rows; a shallow vertical board keeps
/// the same actions in one row instead of clipping their hit regions.
struct TrayCaptureMenuLayout {
    let columns: Int
    let rows: Int
    let itemSize: CGSize
    let spacing: CGFloat = 1
    private let origin: CGPoint

    init(cell: CGSize, count: Int) {
        let count = max(1, count)
        let width = max(0, cell.width), height = max(0, cell.height)
        let twoRowsFit = height >= 2 * 26 + 1
        let oneRowIsNarrow = width < CGFloat(count) * 26 + CGFloat(count - 1)
        columns = twoRowsFit && oneRowIsNarrow ? (count + 1) / 2 : count
        rows = (count + columns - 1) / columns
        itemSize = .init(width: min(32, max(0, width - CGFloat(columns - 1)) / CGFloat(columns)),
                         height: min(28, max(0, height - CGFloat(rows - 1)) / CGFloat(rows)))
        origin = CGPoint(x: (width - CGFloat(columns) * itemSize.width - CGFloat(columns - 1) * spacing) / 2,
                         y: (height - CGFloat(rows) * itemSize.height - CGFloat(rows - 1) * spacing) / 2)
    }

    func frame(at index: Int) -> CGRect {
        CGRect(x: origin.x + CGFloat(index % columns) * (itemSize.width + spacing),
               y: origin.y + CGFloat(index / columns) * (itemSize.height + spacing),
               width: itemSize.width, height: itemSize.height)
    }
}
