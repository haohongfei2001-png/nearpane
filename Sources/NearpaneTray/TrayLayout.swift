import Foundation
import NearpaneCore

/// Closing a row/column changes only the viewport. All existing items, controls
/// and cell metrics remain at the board's natural two-column geometry.
struct TrayBoardViewport {
    let naturalSize: CGSize
    let padding, columnGap, rowGap: CGFloat
    let cell: CGSize
    let overflows: Bool
    let visibleRows, visibleColumns: Int

    init(size: CGSize, naturalRows: Int, horizontal: Bool, settings: DisplaySettings) {
        let rows = min(2, max(1, naturalRows))
        let naturalHeight: CGFloat = naturalRows == 0 ? WorkbenchVisualPolicy.emptyTrayHeight : (rows > 1 ? 144 : 76)
        let natural = CGSize(width: horizontal ? max(216, size.width) : max(1, size.width),
                             height: horizontal ? max(1, size.height) : naturalHeight)
        naturalSize = natural
        padding = settings.points(.trayPadding, in: natural.width)
        columnGap = settings.points(.columnGap, in: natural.width)
        rowGap = settings.points(.rowGap, in: natural.height)
        // The shipped V2.3 warehouse has two natural columns of 63-point
        // thumbnail cells. Pressure changes its clip, never these tile sizes.
        cell = CGSize(width: max(1, (natural.width - 2 * padding - columnGap) / 2), height: 63)
        overflows = horizontal ? natural.width > size.width + 0.5 : natural.height > size.height + 0.5
        visibleRows = min(rows, max(1, Int((size.height - 2 * padding + rowGap) / (cell.height + rowGap))))
        visibleColumns = min(2, max(1, Int((size.width - 2 * padding + columnGap) / (cell.width + columnGap))))
    }
}

/// The V2.3 warehouse owns layout; image fitting never crops or stretches a shot.
public enum TrayLayout {
    static func warehouseCellWidth(viewport: CGFloat, padding: CGFloat, gap: CGFloat, displayScale: CGFloat) -> CGFloat {
        // NSClipView aligns its viewport to backing pixels. A fractional pair
        // must fit that native width or FlowLayout wraps the camera into a
        // third/fourth row while the warehouse still addresses two columns.
        let scale = max(1, displayScale)
        let nativeWidth = (viewport * scale).rounded(.down) / scale
        return max(1, (((nativeWidth - 2 * padding - gap) / 2) * scale).rounded(.down) / scale)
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
