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
        let natural = CGSize(width: horizontal ? 216 : max(1, size.width),
                             height: horizontal ? max(1, size.height) : (rows > 1 ? 144 : 76))
        naturalSize = natural
        padding = settings.points(.trayPadding, in: natural.width)
        columnGap = settings.points(.columnGap, in: natural.width)
        rowGap = settings.points(.rowGap, in: natural.height)
        let room = CGSize(width: max(1, natural.width - 2 * padding - columnGap),
                          height: max(1, natural.height - 2 * padding - CGFloat(rows - 1) * rowGap))
        cell = CGSize(width: max(1, min(room.width / 2, settings.measures[.cellWidth]?.points(in: room.width) ?? room.width)),
                      height: max(1, min(room.height / CGFloat(rows), settings.measures[.cellHeight]?.points(in: room.height) ?? room.height)))
        overflows = horizontal ? natural.width > size.width + 0.5 : natural.height > size.height + 0.5
        visibleRows = min(rows, max(1, Int((size.height - 2 * padding + rowGap) / (cell.height + rowGap))))
        visibleColumns = min(2, max(1, Int((size.width - 2 * padding + columnGap) / (cell.width + columnGap))))
    }
}

/// Tray coordinates use logical points from the top left. A camera slot never enters QueueStore.
public enum TraySlot: Hashable { case asset(UUID), camera }
public struct TrayCell: Equatable { public let slot: TraySlot; public let frame: CGRect }
public struct TrayLayout {
    public let cellSize: CGSize
    public let columnGap, rowGap: CGFloat
    public let cells: [TrayCell]
    public let menu: CGRect?
    public let contentHeight: CGFloat
    public let imageViewport: CGFloat

    public init(ids: [UUID], size: CGSize, captureEntry: Bool, expanded: Bool) {
        self.init(ids:ids,size:size,captureEntry:captureEntry,expanded:expanded,settings:.init())
    }
    public init(ids: [UUID], size: CGSize, captureEntry: Bool, expanded: Bool, settings: DisplaySettings) {
        let w = max(0,size.width), h = max(0,size.height)
        columnGap = min(settings.points(.columnGap,in:w),min(w,h)/8)
        rowGap = min(settings.points(.rowGap,in:h),min(w,h)/8)
        let cw = min((w - columnGap)/2,settings.points(.cellWidth,in:w - columnGap))
        let ch = min(h,settings.points(.cellHeight,in:h-rowGap))
        cellSize = CGSize(width:cw,height:ch)
        let open = captureEntry && expanded
        let dx = cw + columnGap, dy = ch + rowGap
        let items = ids.map(TraySlot.asset) + (captureEntry && !open ? [.camera] : [])
        // A one-row tray is bottom-aligned: a single image moves UP when the camera expands.
        let top = !open && items.count <= 2 ? ch + rowGap : 0
        cells = items.enumerated().map { i, slot in
            .init(slot: slot, frame: CGRect(x: CGFloat(i % 2) * dx,
                                            y: top + CGFloat(i / 2) * dy, width: cw, height: ch))
        }
        let menuHeight = min(h-rowGap,settings.points(.trayMenuHeight,in:h-rowGap))
        imageViewport = open ? max(0,h-menuHeight-rowGap) : h
        menu = open ? CGRect(x:0,y:imageViewport+rowGap,width:w,height:menuHeight) : nil
        contentHeight = max(imageViewport, cells.last?.frame.maxY ?? 0)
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

    init(cell: CGSize, count: Int) {
        let count = max(1, count)
        let width = max(0, cell.width), height = max(0, cell.height)
        let twoRowsFit = height >= 2 * 26 + 1
        let oneRowIsNarrow = width < CGFloat(count) * 26 + CGFloat(count - 1)
        columns = twoRowsFit && oneRowIsNarrow ? (count + 1) / 2 : count
        rows = (count + columns - 1) / columns
        itemSize = .init(width: max(0, width - CGFloat(columns - 1)) / CGFloat(columns),
                         height: max(0, height - CGFloat(rows - 1)) / CGFloat(rows))
    }

    func frame(at index: Int) -> CGRect {
        CGRect(x: CGFloat(index % columns) * (itemSize.width + spacing),
               y: CGFloat(index / columns) * (itemSize.height + spacing),
               width: itemSize.width, height: itemSize.height)
    }
}
