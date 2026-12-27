import Foundation

/// The supported product controls are deliberately smaller than the internal
/// design-token vocabulary. Legacy overrides are retained for recovery, while
/// current surfaces use the same adaptive width, type and spacing rules.
public enum WorkbenchVisualPolicy {
    public static let revision = 2
    public static let moduleGap = 8.0
    /// NSScreen.visibleFrame already excludes the system's unsafe area.
    /// The panel stays flush; ordinary windows receive independent clearance.
    public static let outerEdgeInset = 0.0
    public static let menuBarGap = 0.0
    public static let panelWidth = 240.0
    public static let readingInset = 17.0
    public static let panelRadius = 24.0
    public static let keyStripThickness = 68.0
    public static let trayInset = 6.0
    public static let trayRowHeight = 63.0
    public static let trayGap = 6.0
    public static let panelHeight = 2 * (trayInset + trayRowHeight) + trayGap

    public static let emptyTrayHeight = 52.0
    /// The screenshot domain's capture controls are a separate header above its image-only warehouse.
    public static let captureControlsHeight = 44.0
    /// A horizontal workbench contains a vertical, single-column screenshot
    /// board. Keep a normal 114 x 63 pt cell with the existing 6 pt padding.
    public static let horizontalScreenshotWidth = 126.0

    public static func horizontalScreenshotHeight(images: Int, available: Double) -> Double {
        guard images > 0, available.isFinite, available > 0 else { return 0 }
        // A horizontal-edge screenshot board is a single vertical column.
        // Allocate only complete normal-sized image cells; overflow remains
        // available through the same native continuous scroll sequence.
        let capacity = max(0, Int(min(Double(Int.max / 2), (available - 6) / 69)))
        guard capacity > 0 else { return 0 }
        let count = min(images, capacity)
        return min(available, Double(count) * 69 + 6)
    }

    /// Standalone camera-cell consumers retain their original empty entry and
    /// row projection. The dual surface uses the explicit image-count overload.
    public static func horizontalScreenshotHeight(rows: Int, available: Double) -> Double {
        guard available.isFinite, available > 0 else { return 0 }
        guard rows > 0 else { return min(available, emptyTrayHeight) }
        let capacity = max(1, Int(min(Double(Int.max / 2), (available - 6) / 69)))
        let count = min(max(1, min(rows, 100_000) * 2), capacity)
        return min(available, Double(count) * 69 + 6)
    }
    /// Two readable feedback lines, with their own space below the warehouse.
    public static let trayFeedbackHeight = 40.0
    public static let spacesSeparation = 12.0
    public static let spaceCanvasInset = 8.0
    public static let horizontalVoiceWidth = 240.0
    public static let horizontalPausedVoiceWidth = 192.0

    /// A horizontal bar has a shared height, so an idle note must relinquish
    /// width instead of reserving an empty, full-sized sheet. The intrinsic
    /// vertical request already accounts for the current draft, tasks and save
    /// status; use that content signal to choose a comfortable reading measure.
    public static func horizontalNotesWidth(intrinsicHeight: Double) -> Double {
        guard intrinsicHeight.isFinite else { return 0 }
        switch intrinsicHeight {
        case ...112: return 176
        case ...192: return 208
        default: return 240
        }
    }

    /// All cards on a display share one scale. Count affects the viewport, not
    /// this geometry; portrait screens therefore remain portrait at every edge.
    public static func spaceCardSize(thickness: Double, displayAspectRatio: Double, horizontal: Bool) -> SurfaceRect {
        let t = thickness.isFinite ? max(0, thickness) : 0
        guard t > 0 else { return .init(width: 0, height: 0) }
        let ratio = displayAspectRatio.isFinite && displayAspectRatio > 0 ? displayAspectRatio : 16.0 / 9.0
        let inset = min(spaceCanvasInset, t / 2)
        let canvas = max(0, t - 2 * inset)
        return horizontal ? .init(width: canvas * ratio + 2 * inset, height: t)
            : .init(width: t, height: canvas / ratio + 2 * inset)
    }
    public static let voiceTextSizes = [12.0, 14.0, 16.0]
    public static let windowLabelSizes = [10.0, 11.0, 12.0]

    public static func widthRange(in available: Double) -> ClosedRange<Double> {
        let upper = available.isFinite ? min(420, max(0, available)) : 0
        return min(panelWidth, upper)...upper
    }

    public static func width(in available: Double, settings: DisplaySettings) -> Double {
        min(widthRange(in: available).upperBound,
            WorkbenchButtonGrid.snapped(continuousWidth(in: available, settings: settings), minimum: panelWidth))
    }

    public static func continuousWidth(in available: Double, settings: DisplaySettings) -> Double {
        let range = widthRange(in: available)
        let saved = settings.measures[.panelWidth] ?? settings.measures[.reservedWidth]
        let raw = saved?.points(in: max(0, available)) ?? DisplaySettings.recommendedPanelWidth(in: available)
        let finite = raw.isFinite ? raw : range.lowerBound
        return min(range.upperBound, max(range.lowerBound, finite))
    }

    public static func heightRange(in available: Double) -> ClosedRange<Double> {
        let upper = available.isFinite ? min(DisplaySettings.notebookHeightRange.upperBound, max(0, available)) : 0
        return min(WorkbenchButtonGrid.minimumHeight, upper)...upper
    }

    public static func height(in available: Double, settings: DisplaySettings) -> Double {
        let range = heightRange(in: available)
        let raw = settings.measures[.panelHeight]?.points(in: max(0, available))
        return min(range.upperBound, WorkbenchButtonGrid.railLength(available: range.upperBound, manual: raw))
    }

    public static func nearest(_ value: Double, in choices: [Double]) -> Double {
        choices.min(by: { abs($0 - value) < abs($1 - value) }) ?? value
    }
}

extension DisplaySettings {
    public func applyingWorkbenchVisualPolicy() -> Self {
        var next = self
        var supported: Set<DisplayMetric> = [.panelWidth, .textSize, .labelSize]
        if visualStyleRevision >= WorkbenchVisualPolicy.revision { supported.insert(.panelHeight) }
        for (metric, value) in measures where !supported.contains(metric) {
            if next.retiredVisualOverrides[metric] == nil { next.retiredVisualOverrides[metric] = value }
        }
        next.measures = measures.filter { supported.contains($0.key) }
        if next.measures[.panelWidth] == nil, let oldReservation = measures[.reservedWidth] {
            next.measures[.panelWidth] = oldReservation
        }
        for (metric, sizes) in [(DisplayMetric.textSize, WorkbenchVisualPolicy.voiceTextSizes),
                                (.labelSize, WorkbenchVisualPolicy.windowLabelSizes)] {
            guard let saved = next.measures[metric] else { continue }
            let resolved = Measure(WorkbenchVisualPolicy.nearest(saved.points(in: 100), in: sizes))
            if saved != resolved, next.retiredVisualOverrides[metric] == nil {
                next.retiredVisualOverrides[metric] = saved
            }
            next.measures[metric] = resolved
        }
        if glass.outerTransparency != nil || glass.innerTransparency != nil || glass.rimWidth != nil {
            if next.retiredGlassOverrides == nil { next.retiredGlassOverrides = glass }
            next.glass.outerTransparency = nil
            next.glass.innerTransparency = nil
            next.glass.rimWidth = nil
        }
        next.visualStyleRevision = WorkbenchVisualPolicy.revision
        return next
    }
}
