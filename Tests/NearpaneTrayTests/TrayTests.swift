import Foundation
import Testing
@testable import NearpaneTray

struct TrayLayoutTests {
    @Test func collapsingTrayRetainsCellAndMenuGeometryAndOnlyChangesAccessibleViewport() {
        for horizontal in [false, true] {
            let natural = CGSize(width: horizontal ? 216 : 240, height: horizontal ? 192 : 144)
            let closed = CGSize(width: horizontal ? 111 : 240, height: horizontal ? 192 : 76)
            let full = TrayBoardViewport(size: natural, naturalRows: 2, horizontal: horizontal, settings: .init())
            let compact = TrayBoardViewport(size: closed, naturalRows: 2, horizontal: horizontal, settings: .init())
            let restored = TrayBoardViewport(size: natural, naturalRows: 2, horizontal: horizontal, settings: .init())
            #expect(full.cell == compact.cell && compact.cell == restored.cell)
            #expect(full.naturalSize == compact.naturalSize && compact.naturalSize == restored.naturalSize)
            #expect(!full.overflows && compact.overflows && !restored.overflows)
            #expect(horizontal ? compact.visibleColumns == 1 : compact.visibleRows == 1)
            #expect(TrayCaptureMenuLayout(cell: full.cell, count: 4).itemSize
                    == TrayCaptureMenuLayout(cell: compact.cell, count: 4).itemSize)
        }
    }

    @Test func captureModesKeepUsableTargetsInBothPressuredBoardDirections() {
        // The real two-column tray leaves 6pt outside and between cells. At
        // minimum horizontal width, four actions in one cell were only 17pt
        // wide. The vertical minimum instead has width but little height.
        let boards: [CGSize] = [.init(width: 160, height: 192),
                                .init(width: 216, height: 160),
                                .init(width: 220, height: 76),
                                .init(width: 240, height: 76)]
        for board in boards {
            let cell = CGSize(width: (board.width - 18) / 2, height: (board.height - 18) / 2)
            let menu = TrayCaptureMenuLayout(cell: cell, count: TrayCapture.menuCases.count)
            #expect(menu.itemSize.width >= 24)
            #expect(menu.itemSize.height >= 26)
            #expect(CGFloat(menu.columns) * menu.itemSize.width + CGFloat(menu.columns - 1) * menu.spacing <= cell.width)
            #expect(CGFloat(menu.rows) * menu.itemSize.height + CGFloat(menu.rows - 1) * menu.spacing <= cell.height)
            #expect(menu.columns * menu.rows == TrayCapture.menuCases.count)
        }
        #expect(TrayCaptureMenuLayout(cell: .init(width: 71, height: 87), count: 4).columns == 2)
        #expect(TrayCaptureMenuLayout(cell: .init(width: 111, height: 29), count: 4).rows == 1)
    }

    @Test func motionPreferenceProtectsUnreadableBytesAndHonorsReducedMotion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-motion-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("arrival-motion-settings.json")
        let missing = ArrivalMotionPreferences(url: file)
        #expect(missing.selectedMode == nil && missing.mode == .none && !FileManager.default.fileExists(atPath: file.path))
        let future = Data(#"{"version":99,"mode":"future"}"#.utf8)
        try future.write(to: file)
        var preferences = ArrivalMotionPreferences(url: file)
        #expect(preferences.loadState == .unreadable && preferences.mode == .none)
        #expect(try Data(contentsOf: file) == future)
        try preferences.select(.magnet)
        let explicit = ArrivalMotionPreferences(url: file)
        #expect(explicit.mode.effective(reduceMotion: false) == .magnet)
        #expect(explicit.mode.effective(reduceMotion: true) == .none)
        try preferences.select(.none)
        #expect(ArrivalMotionPreferences(url: file).mode.effective(reduceMotion: false) == .none)
    }

    @Test func fixedViewportExpansionAndBackfillKeepOriginalIdentities() {
        let s = CGSize(width: 200, height: 100), ids = (0..<8).map { _ in UUID() }
        for count in 0...ids.count {
            let items = Array(ids.prefix(count))
            let closed = TrayLayout(ids: items, size: s, captureEntry: true, expanded: false)
            let opened = TrayLayout(ids: items, size: s, captureEntry: true, expanded: true)
            #expect(closed.cells.map(\.slot) == items.map(TraySlot.asset) + [.camera])
            #expect(opened.cells.map(\.slot) == items.map(TraySlot.asset))
            #expect(opened.menu?.width == s.width && opened.menu?.maxY == s.height)
            #expect(closed.cells.filter { $0.frame.maxY <= s.height }.count <= 4)
            #expect(opened.cells.filter { $0.frame.maxY <= opened.imageViewport }.count <= 2)
            if count == 1 { #expect(opened.cells[0].frame.minY < closed.cells[0].frame.minY) }
            if count > 3 { #expect(closed.contentHeight > s.height) }
        }
        let entryOff = TrayLayout(ids: ids, size: s, captureEntry: false, expanded: true)
        #expect(entryOff.menu == nil && !entryOff.cells.contains { $0.slot == .camera })
        #expect(TrayLayout.fitted(pixels: .init(width: 30, height: 3), cell: s) == .init(width: 30, height: 3))
        #expect(TrayLayout.fitted(pixels: .init(width: 30, height: 600), cell: s) == .init(width: 5, height: 100))
    }
}
