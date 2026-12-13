import Foundation

/// The camera grows down from its configured cell. Following keys still flow
/// in reading order, skipping just the two newly occupied cells. The host and
/// the SwiftUI selector use the same measurements, including the More key.
public struct WorkbenchButtonGrid: Equatable, Sendable {
    public let frames: [SurfaceRect]
    public let width: Double
    public let height: Double

    public init(count: Int, horizontal: Bool, thickness: Double, captureIndex: Int? = nil) {
        let count = max(0, count)
        let columns = DualSurfacePolicy.buttonBoardColumns(count: count, horizontal: horizontal,
                                                            thickness: thickness)
        let camera = captureIndex.flatMap { (0..<count).contains($0) ? $0 : nil }
        var index = 0
        var frames = [SurfaceRect]()
        for key in 0..<count {
            if let camera {
                if index == camera + columns { index += 1 }
                if index == camera + 2 * columns { index += 1 }
            }
            frames.append(SurfaceRect(x: 6 + Double(index % columns) * 60, y: 6 + Double(index / columns) * 60,
                                      width: 56, height: key == camera ? 176 : 56))
            index += 1
        }
        self.frames = frames
        let end = max(index, camera.map { $0 + 2 * columns + 1 } ?? 0)
        let rows = (end + columns - 1) / columns
        width = count > 0 ? Double(columns) * 60 + 8 : 0
        height = count > 0 ? Double(rows) * 60 + 8 : 0
    }

}

/// Constraints are taken from the display, never from the last fitted panel.
/// A vertical selector does not consume any of the document's height.
public struct WorkbenchViewport: Equatable, Sendable {
    public static let columnWidth = DualSurfacePolicy.buttonBoardExtent(
        itemCount: 1, horizontal: false, showsOverflow: false)
    public static let columnInset = columnWidth + DualSurfacePolicy.boardGap
    public let column: SurfaceEdge?
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double, column: SurfaceEdge? = nil) {
        self.column = column
        self.width = max(0, width)
        self.height = max(0, height)
    }

    /// Reserve the same minimum for a closed selector as for its eligible
    /// workspaces. Opening a different tool must not flip the selector under the pointer.
    public static func needsColumn(height: Double, width: Double, preferences: [ModulePreference],
                                   wasCompact: Bool, captureActive: Bool = false,
                                   extraShortcut: Bool = false, displayAspectRatio: Double = 16.0 / 9.0) -> Bool {
        let direct = DualSurfacePolicy.favorites(preferences)
        let camera = direct.firstIndex { $0.id == BuiltinCatalog.screenshots } ?? (extraShortcut ? direct.count : nil)
        let count = direct.count + (extraShortcut ? 1 : 0) + (direct.count < preferences.count ? 1 : 0)
        let selector = WorkbenchButtonGrid(count: count, horizontal: false, thickness: width).height
        let imageRow = 76.0
        let minimum = preferences.reduce(0.0) { current, item in
            let required: Double
            switch item.id {
            case BuiltinCatalog.desktop:
                // This capability is absent from Stable. A host offering it
                // should leave one real card visible before stacking surfaces.
                required = WorkbenchVisualPolicy.spaceCardSize(thickness: width,
                    displayAspectRatio: displayAspectRatio, horizontal: false).height
            case BuiltinCatalog.voice: required = 144
            case BuiltinCatalog.screenshots: required = imageRow
            case BuiltinCatalog.memo, BuiltinCatalog.tasks: required = 128
            case BuiltinCatalog.files: required = imageRow
            case BuiltinCatalog.clock: required = 32
            default: required = 104
            }
            return max(current, required)
        }
        // The expanded mode group can only be paired with the screenshot
        // tray. The taller notebook/voice workspace uses the idle selector.
        // Budget for the larger real combination, never both maxima at once.
        var required = selector + minimum
        if captureActive, let camera {
            let modes = WorkbenchButtonGrid(count: count, horizontal: false, thickness: width,
                                            captureIndex: camera)
            required = max(required, modes.height + imageRow)
        }
        return height < required + DualSurfacePolicy.boardGap + (wasCompact ? 24 : 0)
    }
}

extension SurfaceLayout {
    /// Adapt a single selected tool. Other modules (voice, clock, sample
    /// adapters) keep their natural extent inside a scrolling viewport.
    func fittingWorkspace(_ id: String?, available: Double, shared: Bool) -> Self {
        guard !isHorizontal, let id, let rect = frame(for: id) else { return self }
        let height: Double
        switch id {
        case BuiltinCatalog.memo, BuiltinCatalog.tasks:
            height = shared ? available : min(available, rect.height)
        case BuiltinCatalog.lyrics, BuiltinCatalog.files, BuiltinCatalog.screenshots:
            height = min(available, rect.height)
        default: return self
        }
        var frame = rect
        frame.height = max(1, height)
        var tools = additionalTools
        if tools[id] != nil { tools[id] = frame }
        return Self(voice: voice, screenshots: id == BuiltinCatalog.screenshots ? frame : screenshots,
                    additionalTools: tools, desktop: desktop, moduleRail: moduleRail, expanded: expanded,
                    railCapacity: railCapacity, overflowCount: overflowCount, isHorizontal: isHorizontal,
                    collapsedTools: collapsedTools, spaceCardSize: spaceCardSize,
                    contentWidth: contentWidth, contentHeight: frame.height)
    }
}
