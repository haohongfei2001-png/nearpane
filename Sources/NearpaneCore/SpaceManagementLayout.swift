import Foundation
import WindowGeometryCore

/// The ordinary work area already excludes the panel and its clearance.
/// Split only the remaining area, in order of appearance, in Quartz points.
public struct SpaceManagementLayout: Equatable, Sendable {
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

    public init?(workArea: SurfaceRect, first: Size, second: Size, ratio: Double = 0.5) {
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
        self.first = first.placed(in: axis.orient(left))
        self.second = second.placed(in: axis.orient(right))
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
        return (firstFlexible && abs(along - axis.orient(first).geometry.maxX) <= tolerance)
            || (secondFlexible && abs(along - axis.orient(second).x) <= tolerance)
    }

    /// Called only after a user drag. Accept one moving inner edge or a
    /// coordinated resize of both windows. A translation, a corner resize,
    /// a changed work area or a size change of a fixed window is not a ratio.
    public func adjustedRatio(workArea: SurfaceRect, first: SurfaceRect, second: SurfaceRect) -> Double? {
        guard workArea == self.workArea, first.geometry.isValid, second.geometry.isValid else { return nil }
        let row = axis.orient(workArea.integralInterior)
        let span = row.width - DesktopWorkArea.avoidanceClearance
        let a = axis.orient(first), b = axis.orient(second)
        let aChanged = !PublicBoundaryPolicy.close(first, self.first)
        let bChanged = !PublicBoundaryPolicy.close(second, self.second)
        guard aChanged || bChanged else { return nil }
        if aChanged {
            var expected = row
            expected.width = a.width
            guard firstFlexible, PublicBoundaryPolicy.close(a, expected) else { return nil }
        }
        if bChanged {
            var expected = row
            expected.x += row.width - b.width
            expected.width = b.width
            guard secondFlexible, PublicBoundaryPolicy.close(b, expected) else { return nil }
        }
        if aChanged && bChanged && abs(a.width + b.width - span) > 1 { return nil }
        let proposed = aChanged ? a.width : span - b.width
        guard proposed > 0, proposed < span else { return nil }
        let cut = min(cuts.upperBound, max(cuts.lowerBound, proposed.rounded()))
        guard abs(cut - ratio * span) > 1 else { return nil }
        return cut / span
    }
}
