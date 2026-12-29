import Foundation
import WindowGeometryCore

/// The ordinary work area already excludes the panel and its clearance.
/// Split only the remaining area, in order of appearance, in Quartz points.
public struct SpaceManagementLayout: Equatable, Sendable {
    static func clearance(around rail: SurfaceRect) -> SurfaceRect {
        let gap = DesktopWorkArea.avoidanceClearance
        return SurfaceRect(x: rail.x - gap, y: rail.y - gap,
                        width: rail.width + 2 * gap, height: rail.height + 2 * gap)
    }

    static func freeSlots(in slot: SurfaceRect, outside clear: SurfaceRect) -> [SurfaceRect] {
        let left = floor(clear.x), right = ceil(clear.geometry.maxX)
        let top = floor(clear.y), bottom = ceil(clear.geometry.maxY)
        return [
            .init(x: slot.x, y: slot.y, width: left - slot.x, height: slot.height),
            .init(x: right, y: slot.y, width: slot.geometry.maxX - right, height: slot.height),
            .init(x: slot.x, y: slot.y, width: slot.width, height: top - slot.y),
            .init(x: slot.x, y: bottom, width: slot.width, height: slot.geometry.maxY - bottom)
        ]
    }

    public enum Size: Equatable, Sendable {
        case flexible(minimum: SurfaceRect)
        case fixed(SurfaceRect)

        fileprivate var minimum: SurfaceRect {
            switch self {
            case .flexible(let size), .fixed(let size): .init(width: size.width, height: size.height)
            }
        }

        fileprivate var canResize: Bool {
            if case .flexible = self { return true }
            return false
        }

        fileprivate func placed(in slot: SurfaceRect) -> SurfaceRect {
            guard case .fixed(let size) = self else { return slot }
            return .init(x: slot.x + floor((slot.width - size.width) / 2),
                         y: slot.y + floor((slot.height - size.height) / 2),
                         width: size.width, height: size.height)
        }

        /// Trim only the affected slot. A small obstruction beside the divider
        /// should not make both windows surrender an entire row of the desktop.
        fileprivate func placed(in slot: SurfaceRect, avoiding rail: SurfaceRect?) -> SurfaceRect? {
            let original = placed(in: slot)
            guard let rail else { return original }
            let clear = SpaceManagementLayout.clearance(around: rail)
            guard clear.geometry.intersection(original.geometry) != nil else { return original }
            let candidates = SpaceManagementLayout.freeSlots(in: slot, outside: clear)
            let size = minimum
            let best = candidates.filter { $0.width >= size.width && $0.height >= size.height }
                .max { $0.width * $0.height < $1.width * $1.height }
            return best.map { placed(in: $0) }
        }
    }

    public enum Axis: Equatable, Sendable {
        case horizontal, vertical

        // Transposing twice yields the original coordinates. This keeps the
        // split and the interpretation of a drag identical on both axes.
        fileprivate func orient(_ rect: SurfaceRect) -> SurfaceRect {
            self == .horizontal ? rect : .init(x: rect.y, y: rect.x, width: rect.height, height: rect.width)
        }
    }

    public let workArea, first, second: SurfaceRect
    public let axis: Axis
    /// Actual fraction of the two slots, excluding the gap. A temporary size
    /// constraint must not overwrite the user's saved preference.
    public let ratio: Double
    private let firstFlexible, secondFlexible: Bool
    private let cuts: ClosedRange<Double>

    public init?(workArea: SurfaceRect, first: Size, second: Size, ratio: Double = 0.5,
                 avoiding rail: SurfaceRect? = nil) {
        let area = workArea.integralInterior
        let a = first.minimum, b = second.minimum
        guard area.geometry.isValid, a.geometry.isValid, b.geometry.isValid,
              ratio > 0, ratio < 1, max(a.width, b.width) <= area.width,
              max(a.height, b.height) <= area.height else { return nil }

        let gap = DesktopWorkArea.avoidanceClearance
        let axis: Axis = ceil(a.width) + gap + ceil(b.width) <= area.width ? .horizontal : .vertical
        let row = axis.orient(area)
        let span = row.width - gap
        let lower = ceil(axis.orient(a).width), upper = span - ceil(axis.orient(b).width)
        guard lower <= upper else { return nil }
        let cut = min(upper, max(lower, (span * ratio).rounded()))
        var left = row, right = row
        left.width = cut
        right.x += cut + gap
        right.width = span - cut

        self.workArea = workArea
        self.axis = axis
        self.ratio = cut / span
        guard let aFrame = first.placed(in: axis.orient(left), avoiding: rail),
              let bFrame = second.placed(in: axis.orient(right), avoiding: rail) else { return nil }
        self.first = aFrame
        self.second = bFrame
        firstFlexible = first.canResize
        secondFlexible = second.canResize
        cuts = lower...upper
    }

    /// The user can grab either resizable inner edge, including its resize
    /// hit area in the gap. A fixed-size window never supplies a handle.
    public func isDividerPoint(_ point: CGPoint, tolerance: Double = 12) -> Bool {
        let along = axis == .horizontal ? point.x : point.y
        let across = axis == .horizontal ? point.y : point.x
        let row = axis.orient(workArea.integralInterior)
        guard tolerance.isFinite, tolerance >= 0, across >= row.y, across < row.geometry.maxY,
              along >= row.x, along < row.geometry.maxX else { return false }
        let a = axis.orient(first), b = axis.orient(second)
        return (firstFlexible && across >= a.y && across < a.geometry.maxY && abs(along - a.geometry.maxX) <= tolerance)
            || (secondFlexible && across >= b.y && across < b.geometry.maxY && abs(along - b.x) <= tolerance)
    }

    public func isEndStop(_ ratio: Double) -> Bool {
        let span = axis.orient(workArea.integralInterior).width - DesktopWorkArea.avoidanceClearance
        let cut = (ratio * span).rounded()
        return cut == cuts.lowerBound || cut == cuts.upperBound
    }

    /// Called only after a user drag. Accept one moving inner edge or a
    /// coordinated resize of both windows. A translation, a corner resize,
    /// a changed work area or a size change of a fixed window is not a ratio.
    public func adjustedRatio(workArea: SurfaceRect, first: SurfaceRect, second: SurfaceRect,
                              dividerGesture: Bool = false) -> Double? {
        guard workArea == self.workArea, first.geometry.isValid, second.geometry.isValid else { return nil }
        let row = axis.orient(workArea.integralInterior)
        let span = row.width - DesktopWorkArea.avoidanceClearance
        let a = axis.orient(first), b = axis.orient(second)
        let aChanged = !PublicBoundaryPolicy.close(first, self.first)
        let bChanged = !PublicBoundaryPolicy.close(second, self.second)
        guard aChanged || bChanged else { return nil }
        // Measure the displacement from the actual inner edges. A rail may
        // temporarily shorten either slot without moving the logical divider.
        let oldA = axis.orient(self.first), oldB = axis.orient(self.second)
        if aChanged {
            var expected = oldA
            expected.width = a.width
            guard firstFlexible, PublicBoundaryPolicy.close(a, expected) else { return nil }
        }
        if bChanged {
            var expected = oldB
            expected.x += oldB.width - b.width
            expected.width = b.width
            guard secondFlexible, PublicBoundaryPolicy.close(b, expected) else { return nil }
        }
        let deltaA = a.width - oldA.width, deltaB = oldB.width - b.width
        if aChanged && bChanged && abs(deltaA - deltaB) > 1 { return nil }
        let proposed = (ratio * span).rounded() + (aChanged ? deltaA : deltaB)
        // Zoom-to-fill has the same frame as a drag beyond the opposite
        // edge. Only consume that geometry for a verified divider gesture.
        guard proposed.isFinite, dividerGesture || (proposed > 0 && proposed < span) else { return nil }
        let cut = min(cuts.upperBound, max(cuts.lowerBound, proposed.rounded()))
        guard abs(cut - ratio * span) > 1 else { return nil }
        return cut / span
    }
}
