import Foundation

public enum FullscreenToolKind: String, CaseIterable, Sendable {
    case workspace, voice, capture, lyrics, notes, tasks, clock, restore

    public var moduleID: String? {
        switch self {
        case .workspace, .restore: nil
        case .voice: BuiltinCatalog.voice
        case .capture: BuiltinCatalog.screenshots
        case .lyrics: BuiltinCatalog.lyrics
        case .notes: BuiltinCatalog.memo
        case .tasks: BuiltinCatalog.tasks
        case .clock: BuiltinCatalog.clock
        }
    }
    public init?(moduleID: String) {
        guard let kind = Self.allCases.first(where: { $0.moduleID == moduleID }) else { return nil }
        self = kind
    }
}
public enum FullscreenStripCorner: String, Codable, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight

    var left: Bool { self == .topLeft || self == .bottomLeft }
    var top: Bool { self == .topLeft || self == .topRight }
}

/// Stored per display. Expansion is transient; explicit historical opt-outs survive updates.
public struct FullscreenToolSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// The unshipped voice preference cannot disable the released tools.
    public var voice = true
    /// Historical capture opt-outs migrate to the one fullscreen switch, not a second module set.
    public var capture = true
    /// Retained alignment preference: top/bottom on a side, left/right on a horizontal edge.
    public var corner: FullscreenStripCorner = .topRight
    /// Nil follows the historical corner until the user drags the column.
    public var verticalFraction: Double?
    public init(enabled: Bool = true) { self.enabled = enabled }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        voice = try values.decodeIfPresent(Bool.self, forKey: .voice) ?? true
        let savedCapture = try values.decodeIfPresent(Bool.self, forKey: .capture)
        capture = savedCapture ?? true
        // Even though 0.0.1 no longer exposed this switch, a recorded false is
        // an explicit earlier opt-out. Preserve that intent by leaving fullscreen
        // tools off. Missing capture and legacy voice=false do not disable them.
        if savedCapture == false { enabled = false }
        corner = try values.decodeIfPresent(FullscreenStripCorner.self, forKey: .corner) ?? .topRight
        if let fraction = try values.decodeIfPresent(Double.self, forKey: .verticalFraction), fraction.isFinite {
            verticalFraction = min(1, max(0, fraction))
        }
    }
    /// An explicit choice of the current unified switch supersedes the retired
    /// capture opt-out. Preserve unrelated historical fields for a rollback.
    public mutating func setEnabledByUser(_ value: Bool) {
        enabled = value
        if value { capture = true }
    }
    public func allows(_ kind: FullscreenToolKind) -> Bool { enabled }
}

/// V2.4: fixed controls, neutral glass, no scale-down to fit more modules.
public enum FullscreenRailMetrics {
    public static let thickness = 44.0
    public static let controlSide = 32.0
    public static let padding = 6.0
    public static let gap = 6.0
    public static let edgeInset = WorkbenchVisualPolicy.outerEdgeInset
    public static let cornerRadius = 14.0
    public static let transitionDuration = 0.18

    public static func naturalLength(count: Int) -> Double {
        guard count > 0 else { return 0 }
        return max(82, padding * 2 + Double(count) * controlSide + Double(count - 1) * gap)
    }
}

/// Uses the exact shared sidebar composition in the selected orientation, without Spaces.
public struct FullscreenWorkspaceLayout: Equatable, Sendable {
    public static let headerHeight = FullscreenRailMetrics.thickness
    public let width: Double
    public let height: Double
    public let baseWidth: Double
    public let baseHeight: Double
    public let referenceWidth: Double
    public let referenceHeight: Double
    public let content: SurfaceLayout
    public let visibleModuleIDs: [String]
    public var viewportHeight: Double { height - Self.headerHeight }

    public init?(on screen: ScreenGeometry, settings: DisplaySettings, enabledModuleIDs: [String],
                 pinnedCount: Int = 0, expandedSample: Bool = false,
                 voiceCompact: Bool = false, trayRows: Int = 0, trayFeedbackHeight: Double = 0, fileRows: Int = 0, fileFeedbackHeight: Double = 0,
                 lyricsHeight: Double = 0, notesHeight: Double = 128,
                 notesMinimumHeight: Double = 80, voiceMinimumHeight: Double = 80,
                 activeModuleID: String? = nil, favoriteButtonCount: Int = 0,
                 trayImageCount: Int = 0, trayHasHistory: Bool = false,
                 buttonBoardExpanded: Bool = false, showsActiveOverflowButton: Bool = false,
                 captureSessionActive: Bool = false,
                 usesDualSurface: Bool = false, usage: SidebarUsageState = .init()) {
        guard screen.visibleFrame.geometry.isValid else { return nil }
        let edge = settings.edge ?? .right
        let horizontal = edge.isHorizontal
        let availableWidth = screen.visibleFrame.width - 2 * FullscreenRailMetrics.edgeInset
        let availableHeight = screen.visibleFrame.height - 2 * FullscreenRailMetrics.edgeInset
        guard availableWidth >= FullscreenRailMetrics.thickness,
              availableHeight > Self.headerHeight else { return nil }
        let thickness = horizontal
            ? min(WorkbenchVisualPolicy.height(in: screen.visibleFrame.height, settings: settings), availableHeight - Self.headerHeight)
            : WorkbenchVisualPolicy.width(in: availableWidth, settings: settings)
        let maximum = horizontal ? availableWidth : min(720, availableHeight) - Self.headerHeight
        let referenceWidth = horizontal ? maximum : thickness
        let referenceHeight = horizontal ? thickness : maximum
        self.referenceWidth = referenceWidth
        self.referenceHeight = referenceHeight
        if usesDualSurface {
            var seen = Set<String>()
            let enabled = enabledModuleIDs.filter {
                $0 != BuiltinCatalog.desktop && $0 != BuiltinCatalog.lyrics && $0 != BuiltinCatalog.files &&
                    seen.insert($0).inserted
            }
            let selected = activeModuleID.flatMap { enabled.contains($0) ? $0 : nil }
            let playing = selected == nil && !buttonBoardExpanded && lyricsHeight.isFinite && lyricsHeight > 0
                && enabledModuleIDs.contains(BuiltinCatalog.lyrics)
            guard !enabled.isEmpty || playing else { return nil }
            let layout = DualSurfaceLayout(width: referenceWidth, height: referenceHeight,
                settings: settings, content: .toolsOnly, enabledModuleIDs: enabled,
                favoriteButtonCount: min(favoriteButtonCount, enabled.count),
                activeModuleID: playing ? BuiltinCatalog.lyrics : selected, overflowExpanded: buttonBoardExpanded,
                showsActiveOverflowButton: showsActiveOverflowButton,
                captureSessionActive: captureSessionActive, voiceCompact: voiceCompact,
                trayRows: trayRows, trayImageCount: trayImageCount, trayHasHistory: trayHasHistory,
                trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows,
                fileFeedbackHeight: fileFeedbackHeight, lyricsHeight: lyricsHeight,
                notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight,
                voiceMinimumHeight: voiceMinimumHeight, edge: edge, spaceCount: 0)
            self.visibleModuleIDs = playing ? enabled + [BuiltinCatalog.lyrics] : enabled
            self.width = layout.width
            self.height = layout.height + Self.headerHeight
            self.baseWidth = layout.baseWidth
            self.baseHeight = layout.baseHeight + Self.headerHeight
            self.content = layout.content
        } else {
            let order = enabledModuleIDs.filter { $0 != BuiltinCatalog.desktop && $0 != BuiltinCatalog.files }
            func compose(_ length: Double) -> SurfaceLayout {
                LayoutComposer.compose(width: horizontal ? length : thickness, height: horizontal ? thickness : length,
                    pinnedCount: pinnedCount, expanded: expandedSample, settings: settings, content: .toolsOnly,
                    voiceEnabled: order.contains(BuiltinCatalog.voice), trayEnabled: order.contains(BuiltinCatalog.screenshots),
                    referenceHeight: screen.visibleFrame.height, voiceCompact: voiceCompact,
                    trayRows: trayRows, trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows, fileFeedbackHeight: fileFeedbackHeight, lyricsHeight: lyricsHeight, notesHeight: notesHeight,
                    notesMinimumHeight: notesMinimumHeight, voiceMinimumHeight: voiceMinimumHeight, toolOrder: order,
                    edge: edge, spaceCount: 0, usage: usage)
            }
            let initial = compose(maximum)
            guard initial.voice.height > 0 || initial.screenshots.height > 0 ||
                    initial.additionalTools.values.contains(where: { $0.height > 0 }) || initial.moduleRail != nil else { return nil }
            let length = min(maximum, horizontal ? initial.contentWidth : initial.contentHeight)
            let content = compose(length)
            var seen = Set<String>()
            self.visibleModuleIDs = order.filter { seen.insert($0).inserted && content.frame(for: $0) != nil }
            self.width = horizontal ? length : thickness
            self.height = (horizontal ? thickness : length) + Self.headerHeight
            self.baseWidth = horizontal ? length : thickness
            self.baseHeight = (horizontal ? thickness : length) + Self.headerHeight
            self.content = content
        }
    }
}

public extension DisplaySettings {
    /// Screen coordinates, anchored on the same edge in both states. Retired free-floating
    /// toolAnchor data is preserved in the profile but cannot detach the expanded sidebar.
    func fullscreenToolFrame(on screen: ScreenGeometry, expanded: Bool, count: Int,
                             confirmedControls: [SurfaceRect] = [], workspace: FullscreenWorkspaceLayout? = nil) -> SurfaceRect? {
        guard fullscreenTools.enabled, count > 0 else { return nil }
        let visible = screen.visibleFrame, inset = FullscreenRailMetrics.edgeInset
        let safe = SurfaceRect(x: visible.x + inset, y: visible.y + inset,
                               width: visible.width - 2 * inset, height: visible.height - 2 * inset)
        guard safe.geometry.isValid else { return nil }
        let edge = edge ?? .right
        let horizontal = edge.isHorizontal
        // Minimize and native fullscreen use the same vertical restore rail,
        // including when the expanded workbench sits on the top or bottom edge.
        let length = min(FullscreenRailMetrics.naturalLength(count: count), safe.height)
        let width = expanded ? (workspace?.width ?? 220) : FullscreenRailMetrics.thickness
        let height = expanded ? (workspace?.height ?? 96) : length
        guard width <= safe.width, height <= safe.height else { return nil }
        let corner = fullscreenTools.corner
        func anchored(width: Double, height: Double) -> SurfaceRect {
            let x: Double
            let y: Double
            if horizontal {
                x = corner.left ? safe.x : safe.x + safe.width - width
                y = edge == .top ? safe.y + safe.height - height : safe.y
            } else {
                x = edge == .left ? safe.x : safe.x + safe.width - width
                y = corner.top ? safe.y + safe.height - height : safe.y
            }
            return .init(x: x, y: y, width: width, height: height)
        }
        // Avoid a notch or confirmed system control by sliding along this same
        // edge, including when the closed cover had already been moved to fit.
        let obstacles = confirmedControls.compactMap { $0.geometry.intersection(safe.geometry) }
        func avoidingObstructions(_ proposed: SurfaceRect) -> SurfaceRect? {
            let lower = horizontal ? safe.x : safe.y
            let upper = horizontal ? safe.x + safe.width - proposed.width : safe.y + safe.height - proposed.height
            let desired = horizontal ? proposed.x : proposed.y
            let candidates = [desired, lower, upper] + obstacles.flatMap {
                horizontal ? [$0.x - proposed.width, $0.maxX] : [$0.y - proposed.height, $0.maxY]
            }
            return candidates.map { min(upper, max(lower, $0)) }.sorted { abs($0 - desired) < abs($1 - desired) }
                .map { value in
                    SurfaceRect(x: horizontal ? value : proposed.x, y: horizontal ? proposed.y : value,
                                width: proposed.width, height: proposed.height)
                }.first { candidate in obstacles.allSatisfy { $0.intersection(candidate.geometry) == nil } }
        }
        if expanded, let workspace,
           workspace.baseWidth != width || workspace.baseHeight != height {
            guard let base = avoidingObstructions(anchored(width: workspace.baseWidth, height: workspace.baseHeight)) else {
                return nil
            }
            // Surface coordinates start at the top left. Extend its containing
            // window to the right/bottom without recentering the original board.
            let x = min(safe.x + safe.width - width, max(safe.x, base.x))
            let y = min(safe.y + safe.height - height, max(safe.y, base.y + base.height - height))
            return avoidingObstructions(.init(x: x, y: y, width: width, height: height))
        }
        return avoidingObstructions(anchored(width: width, height: height))
    }

    /// Compatibility for archived receipts only. The V2.4 UI has no independent drag surface.
    mutating func saveFullscreenToolFrame(_ frame: SurfaceRect, on screen: ScreenGeometry) {
        guard frame.geometry.isValid, screen.frame.geometry.isValid,
              screen.visibleFrame.geometry.intersection(frame.geometry) == frame.geometry else { return }
        let local = SurfaceRect(x: frame.x - screen.frame.x, y: frame.y - screen.frame.y,
                                width: frame.width, height: frame.height)
        var surface = toolAnchor ?? FloatingToolSurface(anchor: local)
        surface.userMoved(to: local)
        toolAnchor = surface
    }
}
