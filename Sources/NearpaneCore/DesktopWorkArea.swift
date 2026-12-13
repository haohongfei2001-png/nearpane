import Foundation

public extension SurfaceRect {
    /// Largest whole-point rectangle inside the exact reservation. Rounding outward
    /// would let an ordinary AppKit window cover a fraction of the sidebar or Dock.
    var integralInterior: Self {
        let left = ceil(x), top = ceil(y)
        return .init(x: left, y: top, width: floor(x + width) - left, height: floor(y + height) - top)
    }
}

/// Global Quartz logical points, after display rotation and conversion of the usable inset.
public struct DesktopWorkArea: Equatable, Sendable {
    /// Clear breathing room between the Nearpane reservation and ordinary windows.
    /// Kept independent from the product's own edge inset and visual shadow.
    public static let avoidanceClearance: Double = 8
    public enum ReservationError: LocalizedError, Equatable {
        case narrowerThanPanel

        public var errorDescription: String? {
            "独立预留厚度小于面板及其边缘留距。请增加持久预留，或恢复随面板调整。"
        }
    }
    public let display: String, screen: SurfaceRect, ordinary: SurfaceRect
    public init(
        display: String, screen: SurfaceRect, usable: SurfaceRect, primary: Bool,
        settings: DisplaySettings, fallbackEdge: SurfaceEdge
    ) throws {
        guard screen.geometry.isValid, usable.geometry.isValid,
            screen.geometry.intersection(usable.geometry) == usable.geometry
        else { throw WorkspaceFailure.display }
        let docked = primary || settings.placement == .docked
        let edge = settings.edge ?? fallbackEdge
        let extent = edge.isHorizontal ? usable.height : usable.width
        let width: Double
        if !docked {
            width = 0
        } else {
            // Match the panel's horizontal geometry in display-local points. Subtracting
            // global frame origins would introduce rounding differences on other displays.
            let metric: DisplayMetric = edge.isHorizontal ? .panelHeight : .panelWidth
            guard (settings.measures[metric] ?? metric.factory).validPanelExtent,
                  (settings.measures[.sideInset] ?? DisplayMetric.sideInset.factory).valid else {
                throw WorkspaceFailure.invalidLayout
            }
            let panelWidth = settings.committedPanelThickness(in: extent, edge: edge)
            let sideInset = edge == .top ? 0 : min(settings.edgeInset(in: extent), extent - panelWidth)
            let occupied = panelWidth + sideInset
            // A persisted reservation remains an explicit minimum contract:
            // reject it if it cannot contain the panel and its edge inset.
            // Breathing room is additional and must never silently rewrite it.
            if let reserved = settings.measures[.reservedWidth] {
                guard reserved.valid else { throw WorkspaceFailure.invalidLayout }
                let points = reserved.points(in: extent)
                guard points >= occupied else { throw ReservationError.narrowerThanPanel }
                width = points + Self.avoidanceClearance
            } else {
                width = occupied + Self.avoidanceClearance
            }
        }
        guard width >= 0, width <= extent - PanelSizeMetrics.minimumSide else { throw WorkspaceFailure.minimumSize }
        self.display = display
        self.screen = screen
        ordinary = SurfaceRect(
            x: usable.x + (edge == .left ? width : 0),
            y: usable.y + (edge == .top ? width : 0),
            width: usable.width - (edge.isHorizontal ? 0 : width),
            height: usable.height - (edge.isHorizontal ? width : 0))
    }
    public func frame(nativeFullscreen: Bool) -> SurfaceRect { nativeFullscreen ? screen : ordinary }
}
