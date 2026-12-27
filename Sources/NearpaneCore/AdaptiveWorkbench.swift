import Foundation

/// Geometry shared by rendering, resizing, camera controls and native hit testing.
/// "horizontal" denotes a top/bottom dock, whose selector is vertical.
public struct WorkbenchButtonGrid: Equatable, Sendable {
    public let frames: [SurfaceRect]
    public let width: Double
    public let height: Double
    /// Slot whose centre coincides with the camera before capture began.
    public let captureSlot: Int?

    /// The three camera modes and the optional recording control share a
    /// physical grid. Rendering and drag hit testing must agree on empty slots.
    package func captureSlots(reserving voice: Int?) -> [Int] {
        guard let camera = captureSlot else { return [] }
        // A camera launched from the status menu has no slot of its own.
        // If voice owns that starting position, use the nearest free key.
        let reserved = frames.count > 3 ? voice : nil
        let adjacent = frames.indices.filter { $0 != reserved }.sorted {
            let lhs = abs($0 - camera), rhs = abs($1 - camera)
            return lhs == rhs ? $0 < $1 : lhs < rhs
        }
        return adjacent.prefix(3).sorted()
    }

    public static let railPitch = 58.0
    public static let minimumHeight = 124.0
    public static let minimumWidth = WorkbenchVisualPolicy.panelWidth

    public static func snapped(_ requested: Double, minimum: Double) -> Double {
        guard requested.isFinite else { return minimum }
        return minimum + floor(max(0, requested - minimum) / railPitch) * railPitch
    }

    public static func railLength(available: Double, manual: Double? = nil) -> Double {
        let desired = manual.flatMap { $0.isFinite ? $0 : nil } ?? minimumWidth
        return snapped(min(available, desired), minimum: minimumHeight)
    }

    package func scrollInset(in visible: Double) -> Double {
        max(width, height) > visible ? 5 : 0
    }

    public init(count: Int, horizontal: Bool, thickness: Double, captureIndex: Int? = nil,
                transposedLength: Double? = nil, railViewportHeight: Double? = nil) {
        let vertical = horizontal || transposedLength != nil || thickness == WorkbenchViewport.columnWidth
        let proposed = railViewportHeight ?? (thickness == WorkbenchViewport.columnWidth
            ? transposedLength ?? Self.minimumWidth : thickness)
        let length = Self.snapped(proposed, minimum: vertical ? Self.minimumHeight : Self.minimumWidth)
        let capacity = Int(min(Double(Int.max / 2), (length - 8) / Self.railPitch))
        let idle = max(0, count)
        let camera = captureIndex.flatMap { (0..<max(1, idle)).contains($0) ? $0 : nil }
        let compact = camera != nil && capacity == 2
        let total = camera == nil ? idle : max(3, min(idle, capacity))
        let span = total == 0 ? 0 : max(length, compact ? length : Double(total) * Self.railPitch + 8)
        let depth = total == 0 ? 0 : WorkbenchVisualPolicy.keyStripThickness
        width = vertical ? depth : span
        height = vertical ? span : depth
        let step = compact ? 38.0 : Self.railPitch
        let side = step - 2
        var start = (span - Double(total) * step + 2) / 2
        if let camera {
            if idle <= 1 {
                captureSlot = 1
            } else if idle == 2 {
                captureSlot = camera == 0 ? 0 : 2
                // On a four-key board a pair retains its original centres.
                if capacity >= 4 { start += camera == 0 ? step / 2 : -step / 2 }
            } else {
                captureSlot = min(camera, total - 1)
            }
        } else {
            captureSlot = nil
        }
        let cross = (depth - side) / 2
        frames = (0..<total).map { index in
            let position = start + Double(index) * step
            return SurfaceRect(x: vertical ? cross : position, y: vertical ? position : cross,
                               width: side, height: side)
        }
    }
}

/// Constraints are taken from the display, never from the last fitted panel.
/// A vertical selector does not consume any of the document's height.
public struct WorkbenchViewport: Equatable, Sendable {
    public static let columnWidth = WorkbenchVisualPolicy.keyStripThickness
    public static let columnInset = columnWidth + DualSurfacePolicy.boardGap
    /// Constraining the workspace or pulling its edge must not reflow the
    /// selector during a drag. Both native and SwiftUI hit tests use this axis.
    public let selectorLength: Double
    public let fittedHorizontalHeight: Double?
    public let column: SurfaceEdge?
    public let width: Double
    public let height: Double
    /// Temporary system-space constraint. The selected domain and its saved
    /// size remain owned by the session while the usable selector stays visible.
    public let workspaceSuppressed: Bool

    public init(width: Double, height: Double, column: SurfaceEdge? = nil, workspaceSuppressed: Bool = false,
                selectorLength: Double? = nil, fittedHorizontalHeight: Double? = nil) {
        self.selectorLength = selectorLength ?? width
        self.fittedHorizontalHeight = fittedHorizontalHeight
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
        let selector = WorkbenchVisualPolicy.keyStripThickness
        let minimum = WorkbenchButtonGrid.minimumHeight
        return height < selector + minimum + DualSurfacePolicy.boardGap + (wasCompact ? 24 : 0)
    }
}

extension SurfaceLayout {
    static func presentation(_ id: String?, frame: SurfaceRect, board: SurfaceRect?,
                             width: Double, height: Double, horizontal: Bool, aspectRatio: Double) -> Self {
        let empty = SurfaceRect(width: 0, height: 0)
        var tools = [String: SurfaceRect]()
        if let id, ![BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.desktop].contains(id) {
            tools[id] = frame
        }
        return Self(voice: id == BuiltinCatalog.voice ? frame : empty,
                    screenshots: id == BuiltinCatalog.screenshots ? frame : empty,
                    additionalTools: tools, desktop: id == BuiltinCatalog.desktop ? frame : empty,
                    moduleRail: nil, expanded: nil, railCapacity: 0, overflowCount: 0,
                    isHorizontal: horizontal, collapsedTools: [],
                    spaceCardSize: WorkbenchVisualPolicy.spaceCardSize(thickness: frame.width,
                        displayAspectRatio: aspectRatio, horizontal: false),
                    contentWidth: width, contentHeight: height, buttonBoard: board)
    }
}
