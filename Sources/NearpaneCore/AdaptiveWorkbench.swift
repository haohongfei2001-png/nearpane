import Foundation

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
        let selector = DualSurfacePolicy.buttonBoardExtent(
            itemCount: direct.count + (captureActive ? 1 : 0) + (extraShortcut ? 1 : 0),
            horizontal: false, showsOverflow: direct.count < preferences.count, thickness: width)
        let minimum = preferences.reduce(0.0) { current, item in
            let required: Double
            switch item.id {
            case BuiltinCatalog.desktop:
                // This capability is absent from Stable. A host offering it
                // should leave one real card visible before stacking surfaces.
                required = WorkbenchVisualPolicy.spaceCardSize(thickness: width,
                    displayAspectRatio: displayAspectRatio, horizontal: false).height
            case BuiltinCatalog.voice: required = 144
            case BuiltinCatalog.screenshots: required = WorkbenchVisualPolicy.captureControlsHeight + 76
            case BuiltinCatalog.memo, BuiltinCatalog.tasks: required = 128
            case BuiltinCatalog.files: required = 76
            case BuiltinCatalog.clock: required = 32
            default: required = 104
            }
            return max(current, required)
        }
        return height < selector + DualSurfacePolicy.boardGap + minimum + (wasCompact ? 24 : 0)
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
