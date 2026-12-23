import Foundation

/// One physical grid shared by the selector and its temporary camera cover.
/// Transpose the final hit rectangles, including the end margins and camera slots.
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

    public static func isRail(horizontal: Bool, thickness: Double?) -> Bool {
        !horizontal && thickness == WorkbenchViewport.columnWidth
    }

    public static func railHeight(_ count: Int) -> Double {
        count <= 0 ? 0 : WorkbenchVisualPolicy.panelWidth
    }

    public init(count: Int, horizontal: Bool, thickness: Double, captureIndex: Int? = nil,
                anchoredAtBottom: Bool = false, centeredVertically: Bool = false, transposedLength: Double? = nil, reservesLiveVoice: Bool = false) {
        let idle = max(0, count)
        let camera = captureIndex.flatMap { (0..<idle).contains($0) ? $0 : nil }
        // When a live microphone must remain available, align the idle keys
        // to the four physical capture slots. The camera stays under the pointer.
        if reservesLiveVoice, (2...3).contains(idle) {
            let grid = Self(count: 4, horizontal: horizontal, thickness: thickness,
                            transposedLength: transposedLength)
            let order = idle == 2 ? [0, 3, 1, 2] : [0, 1, 3, 2]
            width = grid.width
            height = grid.height
            captureSlot = camera
            frames = order.prefix(camera == nil ? idle : 4).map { grid.frames[$0] }
            return
        }
        let total = camera == nil ? idle : max(3, idle)
        if let length = transposedLength ?? (Self.isRail(horizontal: horizontal, thickness: thickness)
            ? WorkbenchVisualPolicy.panelWidth : nil), length.isFinite, length > WorkbenchViewport.columnWidth {
            let original = Self(count: idle, horizontal: false, thickness: length, captureIndex: camera)
            let offset = (length - original.width) / 2
            width = original.height
            height = total > 0 ? length : 0
            captureSlot = original.captureSlot
            frames = original.frames.map {
                SurfaceRect(x: $0.y, y: $0.x + offset, width: $0.height, height: $0.width)
            }
            return
        }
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
        height = total == 0 ? 0 : Double(rows - 1) * 60 + WorkbenchVisualPolicy.keyStripThickness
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
        let buttons = DualSurfacePolicy.buttons(preferences)
        let direct = DualSurfacePolicy.favorites(buttons)
        let count = direct.count + (showsDotShortcut ? 1 : 0) + (extraShortcut ? 1 : 0) + (direct.count < buttons.count ? 1 : 0)
        // Include the three-key cover in the steady pressure calculation.
        // Clicking a camera must not be what flips a selector to a column.
        let canCapture = preferences.contains { $0.enabled && $0.id == BuiltinCatalog.screenshots }
        let selector = WorkbenchButtonGrid(count: canCapture ? max(3, count) : count,
                                           horizontal: false, thickness: width).height
        let minimum = WorkbenchVisualPolicy.panelHeight
        let required = selector + minimum
        return height < required + DualSurfacePolicy.boardGap + (wasCompact ? 24 : 0)
    }
}

extension SurfaceLayout {
    static func presentation(_ id: String?, frame: SurfaceRect, board: SurfaceRect?, cover: SurfaceRect?,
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
                    contentWidth: width, contentHeight: height, buttonBoard: board, overflowBoard: cover)
    }
}
