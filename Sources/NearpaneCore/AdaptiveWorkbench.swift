import Foundation

/// One physical grid shared by the selector and its temporary camera cover.
/// Only the air between keys changes. The ink and the 56 pt hit areas stay fixed.
public struct WorkbenchButtonGrid: Equatable, Sendable {
    public let frames: [SurfaceRect]
    public let width: Double
    public let height: Double
    /// Slot whose centre coincides with the camera before capture began.
    public let captureSlot: Int?

    /// The three camera modes and the optional recording control share a
    /// physical grid. Rendering and drag hit testing must agree on empty slots.
    package func captureSlots(reserving voice: Int?) -> [Int] {
        guard let camera = captureSlot, camera != voice else { return [] }
        let adjacent = frames.indices.filter { $0 != voice && $0 != camera }.sorted {
            let lhs = abs($0 - camera), rhs = abs($1 - camera)
            return lhs == rhs ? $0 < $1 : lhs < rhs
        }
        guard adjacent.count >= 2 else { return [] }
        return ([camera] + adjacent.prefix(2)).sorted()
    }

    public init(count: Int, horizontal: Bool, thickness: Double, captureIndex: Int? = nil,
                anchoredAtBottom: Bool = false, centeredVertically: Bool = false) {
        let idle = max(0, count)
        let camera = captureIndex.flatMap { (0..<idle).contains($0) ? $0 : nil }
        let total = camera == nil ? idle : max(3, idle)
        let columns = DualSurfacePolicy.buttonBoardColumns(count: total, horizontal: horizontal,
                                                            thickness: thickness)
        let rows = (total + columns - 1) / columns
        // Prefer quarter points for a pair. Leave exactly enough room for
        // a third key to appear in the middle without moving the camera.
        let pairLayout = !horizontal && idle == 2 && thickness.isFinite && thickness >= 188
        let widePair = pairLayout && camera == nil
        let tracks = widePair ? 3 : columns
        let pitch: Double
        if horizontal || tracks < 2 || !thickness.isFinite {
            pitch = 60
        } else {
            let withInset = floor((thickness - 68) / Double(tracks - 1))
            let target = floor(thickness / (pairLayout ? 4 : Double(tracks)))
            pitch = max(pairLayout ? 60 : 58, min(72, withInset, target))
        }
        let xStep = widePair ? pitch * 2 : pitch
        let inset = pitch == 58 ? 5.0 : 6.0
        let gridWidth = total == 0 ? 0 : 2 * inset + 56 + Double(columns - 1) * xStep
        width = gridWidth
        height = total == 0 ? 0 : Double(rows) * 60 + 8
        let expanded = camera != nil && idle < 3
        if expanded && columns == 3 && !horizontal {
            captureSlot = idle == 1 ? 1 : (camera == 0 ? 0 : 2)
        } else if expanded && columns == 1 && !horizontal, let camera {
            if anchoredAtBottom { captureSlot = camera + 3 - idle }
            else if centeredVertically { captureSlot = idle == 1 ? 1 : camera * 2 }
            else { captureSlot = camera }
        } else {
            captureSlot = camera
        }

        frames = (0..<total).map { index in
            // On a horizontal edge a two-high selector grows to the right.
            // The original keys stay in their column. For a narrow standing
            // selector with one key keep its top centre and add a pair below.
            if expanded && horizontal && columns == 2 {
                return SurfaceRect(x: index == 2 ? 66 : 6, y: index == 1 ? 66 : 6,
                                   width: 56, height: 56)
            }
            if expanded && !horizontal && columns == 2 && idle == 1 {
                let x = index == 0 ? (gridWidth - 56) / 2 : inset + Double(index - 1) * xStep
                return SurfaceRect(x: x, y: index == 0 ? 6 : 66, width: 56, height: 56)
            }
            let row = index / columns
            let inRow = min(columns, total - row * columns)
            let start = (gridWidth - 56 - Double(inRow - 1) * xStep) / 2
            return SurfaceRect(x: start + Double(index % columns) * xStep,
                               y: 6 + Double(row) * 60, width: 56, height: 56)
        }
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
    /// Temporary system-space constraint. The selected domain and its saved
    /// size remain owned by the session while the usable selector stays visible.
    public let workspaceSuppressed: Bool

    public init(width: Double, height: Double, column: SurfaceEdge? = nil, workspaceSuppressed: Bool = false) {
        self.column = column
        self.width = max(0, width)
        self.height = max(0, height)
        self.workspaceSuppressed = workspaceSuppressed
    }

    /// Reserve the same minimum for a closed selector as for its eligible
    /// workspaces. Opening a different tool must not flip the selector under the pointer.
    public static func needsColumn(height: Double, width: Double, preferences: [ModulePreference],
                                   wasCompact: Bool, captureActive: Bool = false,
                                   extraShortcut: Bool = false, showsDotShortcut: Bool = false,
                                   displayAspectRatio: Double = 16.0 / 9.0) -> Bool {
        let buttons = DualSurfacePolicy.buttons(preferences)
        let direct = DualSurfacePolicy.favorites(buttons)
        let count = direct.count + (showsDotShortcut ? 1 : 0) + (extraShortcut ? 1 : 0) + (direct.count < buttons.count ? 1 : 0)
        // Include the three-key cover in the steady pressure calculation.
        // Clicking a camera must not be what flips a selector to a column.
        let canCapture = preferences.contains { $0.enabled && $0.id == BuiltinCatalog.screenshots }
        let selector = WorkbenchButtonGrid(count: canCapture ? max(3, count) : count,
                                           horizontal: false, thickness: width).height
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
            case BuiltinCatalog.clock: required = 32
            default: required = 104
            }
            return max(current, required)
        }
        let required = selector + minimum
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
        case BuiltinCatalog.memo, BuiltinCatalog.tasks, DualSurfacePolicy.dot:
            height = shared ? available : min(available, rect.height)
        case BuiltinCatalog.lyrics, BuiltinCatalog.screenshots:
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
