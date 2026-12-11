import Foundation
import Testing
@testable import NearpaneTray

struct TrayLayoutTests {
    @Test func collapsingTrayRetainsCellAndMenuGeometryAndOnlyChangesAccessibleViewport() {
        for horizontal in [false, true] {
            let natural = CGSize(width: horizontal ? 111 : 240, height: 144)
            let closed = CGSize(width: horizontal ? 80 : 240, height: 76)
            let full = TrayBoardViewport(size: natural, naturalRows: 2, horizontal: horizontal, settings: .init())
            let compact = TrayBoardViewport(size: closed, naturalRows: 2, horizontal: horizontal, settings: .init())
            let restored = TrayBoardViewport(size: natural, naturalRows: 2, horizontal: horizontal, settings: .init())
            #expect(full.cell == compact.cell && compact.cell == restored.cell)
            #expect(full.naturalSize == compact.naturalSize && compact.naturalSize == restored.naturalSize)
            #expect(!full.overflows && compact.overflows && !restored.overflows)
            #expect(full.columns == (horizontal ? 1 : 2) && compact.visibleRows == 1)
            #expect(full.cell == CGSize(width: horizontal ? 99 : 111, height: 63))
            #expect(TrayCaptureMenuLayout(cell: full.cell, count: 4).itemSize
                    == TrayCaptureMenuLayout(cell: compact.cell, count: 4).itemSize)
        }
    }

    @Test func captureModesKeepUsableTargetsInBothPressuredBoardDirections() {
        // Direction changes column count, not the size of capture controls.
        let boards: [(CGSize, Bool)] = [(.init(width: 111, height: 192), true),
                                        (.init(width: 111, height: 160), true),
                                        (.init(width: 220, height: 76), false),
                                        (.init(width: 240, height: 76), false)]
        for (size, horizontal) in boards {
            let cell = TrayBoardViewport(size: size, naturalRows: 2, horizontal: horizontal, settings: .init()).cell
            let menu = TrayCaptureMenuLayout(cell: cell, count: TrayCapture.menuCases.count)
            #expect(menu.itemSize.width >= 24)
            #expect(menu.itemSize.height >= 26)
            #expect(CGFloat(menu.columns) * menu.itemSize.width + CGFloat(menu.columns - 1) * menu.spacing <= cell.width)
            #expect(CGFloat(menu.rows) * menu.itemSize.height + CGFloat(menu.rows - 1) * menu.spacing <= cell.height)
            #expect(menu.columns * menu.rows >= TrayCapture.menuCases.count)
        }
        #expect(TrayCaptureMenuLayout(cell: .init(width: 71, height: 87), count: 3).columns == 2)
        #expect(TrayCaptureMenuLayout(cell: .init(width: 111, height: 29), count: 3).rows == 1)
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

    @Test func screenshotFittingPreservesOriginalAspectAndDoesNotUpscale() {
        let s = CGSize(width: 200, height: 100)
        #expect(TrayLayout.fitted(pixels: .init(width: 30, height: 3), cell: s) == .init(width: 30, height: 3))
        #expect(TrayLayout.fitted(pixels: .init(width: 30, height: 600), cell: s) == .init(width: 5, height: 100))
    }

}
