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

    /// A full target is 56 pt. The narrowest four-key row has 5 pt at
    /// either end and 2 pt between targets. Use that same rhythm for paging.
    public static let railPitch = 58.0
    /// A short rail pages by whole keys. Keep the outer margins outside
    /// the scroll clip so no part of the following row can peek through.
    package static func railStep(in visible: Double) -> Double {
        if visible == DisplaySettings.notebookHeightRange.upperBound { return 68 }
        return visible == WorkbenchViewport.columnWidth ? 60 : railPitch
    }

    package func scrollInset(in visible: Double) -> Double {
        guard height > visible else { return 0 }
        return (Self.railStep(in: visible) + 8 - 56) / 2
    }

    public static func railLength(available: Double, manual: Double? = nil) -> Double {
        let normal = WorkbenchVisualPolicy.panelWidth
        let desired = manual.flatMap { $0.isFinite ? $0 : nil } ?? normal
        // Manual edits snap to the nearest stop. An external constraint can
        // only round down. Never store an automatic reduction in the profile.
        let stops = [124.0, 182, normal, DisplaySettings.notebookHeightRange.upperBound]
        let requested = WorkbenchVisualPolicy.nearest(desired, in: stops)
        return stops.last(where: { $0 <= min(available, requested) })
            ?? min(max(0, available), WorkbenchViewport.columnWidth)
    }

    public init(count: Int, horizontal: Bool, thickness: Double, captureIndex: Int? = nil,
                anchoredAtBottom: Bool = false, centeredVertically: Bool = false, transposedLength: Double? = nil,
                railViewportHeight: Double? = nil, reservesCamera: Bool = true) {
        let idle = max(0, count)
        let camera = captureIndex.flatMap { (0..<idle).contains($0) ? $0 : nil }
        // Recording never changes the grid. A fourth live key is possible
        // only when a fourth target already exists before camera takeover.
        let total = camera == nil ? idle : max(3, idle)
        if let length = transposedLength ?? (Self.isRail(horizontal: horizontal, thickness: thickness)
            ? WorkbenchVisualPolicy.panelWidth : nil), length.isFinite, length >= WorkbenchViewport.columnWidth {
            // At the minimum axis width the selector itself is one scrolling
            // lane. Share this geometry with drawing, hit testing and capture.
            let singleLane = length == WorkbenchViewport.columnWidth
            let original = Self(count: idle, horizontal: false,
                                thickness: singleLane ? WorkbenchVisualPolicy.panelWidth : length,
                                captureIndex: camera, reservesCamera: reservesCamera)
            width = singleLane && total > 0 ? length : original.height
            let visible = railViewportHeight ?? length
            // In a two-row clip the centre lies in the gap on either page
            // of a three-mode cover. Give a lone camera the first full row
            // before and after takeover, without moving a lone non-camera.
            let firstRowCamera = idle == 1 && (reservesCamera || camera != nil) && railViewportHeight == 124
                && (singleLane || DualSurfacePolicy.buttonBoardTracks(horizontal: false, thickness: length) >= 3)
            captureSlot = firstRowCamera && camera != nil ? 0 : original.captureSlot
            if total > 0, firstRowCamera || singleLane || (railViewportHeight != nil && original.width > visible) {
                // In a short opening, align every lane to the same rows. A
                // staggered 3+2 group otherwise leaves half a key on screen.
                let reserveMiddle = reservesCamera && total == 2 && (singleLane ? visible >= 182 : visible == 182 && length >= 188)
                let tracks = singleLane ? total : DualSurfacePolicy.buttonBoardColumns(count: total, horizontal: false, thickness: length)
                let rows = reserveMiddle ? 3 : tracks
                let step = Self.railStep(in: visible)
                let extent = Double(rows - 1) * step + 56
                height = max(visible, Double(rows) * step + 8)
                let inset = (height - extent - (firstRowCamera && total == 1 ? step : 0)) / 2
                frames = original.frames.enumerated().map { index, key in
                    // If the middle slot will become the third capture mode,
                    // leave it free now. The cancel key must not move on press.
                    let position = reserveMiddle ? index * 2 : index % rows
                    return SurfaceRect(x: singleLane ? 6 : key.y, y: inset + Double(position) * step, width: key.height, height: key.width)
                }
            } else {
                let offset = (visible - original.width) / 2
                height = total > 0 ? visible : 0
                frames = original.frames.map {
                    SurfaceRect(x: $0.y, y: $0.x + offset, width: $0.height, height: $0.width)
                }
            }
            return
        }
        let columns = DualSurfacePolicy.buttonBoardColumns(count: total, horizontal: horizontal,
                                                            thickness: thickness)
        let rows = (total + columns - 1) / columns
        // A normal pair occupies the middle two slots. On a narrow board,
        // reserve the centre for camera takeover instead.
        let pairLayout = !horizontal && idle == 2 && thickness.isFinite && thickness >= 188
        let tightPair = pairLayout && thickness >= 240
        let widePair = pairLayout && !tightPair && camera == nil && reservesCamera
        let tracks = widePair ? 3 : columns
        let pitch: Double
        if horizontal || tracks < 2 || !thickness.isFinite {
            pitch = 60
        } else {
            let withInset = floor((thickness - 68) / Double(tracks - 1))
            let target = floor(thickness / (pairLayout ? 4 : Double(tracks)))
            pitch = tightPair ? Self.railPitch : max(pairLayout ? 60 : 58, min(62, withInset, target))
        }
        let xStep = widePair ? pitch * 2 : pitch
        let inset = pitch == 58 ? 5.0 : 6.0
        // A pair and its three-key camera cover use one common four-slot
        // coordinate space. Keep both hit tests and drawing on that grid.
        let extra = tightPair ? xStep * (camera == nil ? 2 : 1) : 0
        let gridWidth = total == 0 ? 0 : 2 * inset + 56 + Double(columns - 1) * xStep + extra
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
            if tightPair && expanded {
                // Add a mode to the free outer side. The selected camera
                // stays under the pointer, even with only two enabled tools.
                let shift = camera == 0 ? xStep : 0
                return SurfaceRect(x: inset + Double(index) * xStep + shift,
                                   y: 6, width: 56, height: 56)
            }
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
            // Keep the shorter row centred on the same pitch.
            // Limit the spread to the row's bounds, including narrow widths.
            if !horizontal, total == 5, columns == 3, inRow == 2 {
                let span = xStep
                return SurfaceRect(x: (gridWidth - 56 - span) / 2 + Double(index % columns) * span,
                                   y: 6 + Double(row) * 60, width: 56, height: 56)
            }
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
