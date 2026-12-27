import Foundation

public enum MeasureUnit: String, Codable, CaseIterable, Sendable {
    case points = "pt"
    case percent = "%"
}
public struct Measure: Codable, Equatable, Sendable {
    public var value: Double, unit: MeasureUnit
    public init(_ value: Double, _ unit: MeasureUnit = .points) {
        self.value = value
        self.unit = unit
    }
    public func points(in extent: Double) -> Double { unit == .points ? value : extent * value / 100 }
    public var step: Double { unit == .points ? 0.5 : 0.1 }
    public var valid: Bool { value.isFinite && value >= 0 && value <= (unit == .percent ? 100 : 16384) }
    public var validPanelExtent: Bool { value.isFinite && value >= 0 && (unit == .points || value <= 100) }
}

public enum DisplayMetric: String, Codable, CaseIterable, Sendable {
    case panelWidth, panelHeight, reservedWidth, sideInset, topInset, bottomInset, verticalOffset
    case voiceHeight, trayHeight, spacesHeight, sectionGap
    case textHeight, textPadding, textSize, lineGap, voiceButtonWidth, voiceButtonHeight, copySize, buttonGap, waveformSize
    case cellWidth, cellHeight, columnGap, rowGap, trayPadding, trayMenuHeight, trayButtonSize
    case spaceRowHeight, spaceRowGap, desktopWidth, desktopHeight, spacePadding, scrollHeight
    case cornerRadius, borderWidth, iconSize, labelSize, hitSize
    case railHeight, railButtonWidth, modulePadding, moduleHeight

    public var factory: Measure {
        switch self {
        case .panelWidth, .reservedWidth: .init(12.5, .percent)
        case .panelHeight, .textHeight, .desktopWidth, .desktopHeight, .scrollHeight: .init(100, .percent)
        case .voiceHeight: .init(144)
        case .trayHeight: .init(76)
        case .spacesHeight: .init(100, .percent)
        case .sectionGap: .init(8)
        case .cellHeight, .cellWidth, .trayMenuHeight: .init(50, .percent)
        case .moduleHeight: .init(68, .percent)
        case .spaceRowHeight: .init(100, .percent)
        case .textPadding: .init(12)
        case .buttonGap: .init(8)
        case .textSize: .init(14)
        case .copySize, .iconSize: .init(13)
        case .waveformSize: .init(19.04)
        case .lineGap: .init(3)
        case .voiceButtonWidth: .init(54)
        case .railHeight: .init(32)
        case .voiceButtonHeight: .init(26)
        case .columnGap, .rowGap: .init(WorkbenchVisualPolicy.trayGap)
        case .spacePadding: .init(0)
        case .spaceRowGap: .init(8)
        case .trayPadding: .init(WorkbenchVisualPolicy.trayInset)
        case .trayButtonSize: .init(18)
        case .cornerRadius: .init(16)
        case .borderWidth: .init(0.5)
        case .labelSize: .init(11)
        case .hitSize: .init(18)
        case .railButtonWidth: .init(28)
        case .modulePadding: .init(12)
        default: .init(0)
        }
    }
    public var horizontal: Bool {
        switch self {
        case .panelWidth, .reservedWidth, .sideInset, .voiceButtonWidth, .cellWidth, .columnGap, .desktopWidth,
            .textPadding, .trayPadding, .spacePadding, .modulePadding, .railButtonWidth, .buttonGap:
            true
        default: false
        }
    }
}

public enum SpacePanelPlacement: String, Codable, CaseIterable, Sendable { case docked, floating }
public enum SecondaryPolicy: String, Codable, CaseIterable, Sendable { case onDemand, contextualAuto, pinned }
public enum PanelAnchor: String, Codable, CaseIterable, Sendable { case top, center, bottom }
public enum PanelContent: Equatable, Sendable { case full, compact, toolsOnly, voiceOnly, trayOnly, spacesOnly, hidden }

public enum PanelSizeForm: Equatable, Sendable { case full, compact, icon }

/// Logical points. The icon view and the window clamp use the same small application icon and glass inset.
public enum PanelSizeMetrics {
    public static let iconSide = 16.0
    public static let glassInset = 2.0
    public static var minimumSide: Double { iconSide + 2 * glassInset }
    public static func cardInset(width: Double) -> Double { min(max(0, width) / 2, 12) }
}

/// Percent transparent (0 = opaque). Unset card values follow the original light/dark palette.
public struct PanelGlassSettings: Codable, Equatable, Sendable {
    public var overallTransparency: Double?
    public var outerTransparency: Double?
    public var innerTransparency: Double?
    public var rimWidth: Measure?
    public init() {}

    public var valid: Bool {
        [overallTransparency, outerTransparency, innerTransparency].compactMap { $0 }.allSatisfy {
            $0.isFinite && (0...100).contains($0)
        } && (rimWidth?.valid != false)
    }

    public func inset(width: Double) -> Double {
        guard let rimWidth, rimWidth.valid else { return PanelSizeMetrics.cardInset(width: width) }
        return min(width / 2, rimWidth.points(in: width))
    }
}

public struct PanelPosition: Codable, Equatable, Sendable {
    public var x: Double, y: Double
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}
public struct DisplaySettings: Codable, Equatable, Sendable {
    static let recoverRetiredValues = CodingUserInfoKey(rawValue: "Nearpane.recoverRetiredValues")!
    /// Internal migration state; retired values remain recoverable, never as
    /// hidden advanced controls or active layout overrides.
    // New display profiles start with current geometry. Decoder fallback stays
    // at zero below so historical arbitrary dimensions can still be migrated.
    public var visualStyleRevision = WorkbenchVisualPolicy.revision
    public var retiredVisualOverrides: [DisplayMetric: Measure] = [:]
    public var retiredGlassOverrides: PanelGlassSettings?
    public var floatingPosition: PanelPosition?
    /// A vertical position within the current usable band, independent of
    /// fullscreen app controls and the ordinary expanded sidebar anchor.
    public var compactRailFraction: Double?
    /// Ordinary side-docked rows move independently of the minimized rail.
    public var dockedBoardFraction: Double?
    public var glass = PanelGlassSettings()
    public var fullscreenTools = FullscreenToolSettings()
    public var toolAnchor: FloatingToolSurface?
    public var placement: SpacePanelPlacement = .docked
    public var policy: SecondaryPolicy = .onDemand
    public var spacesDismissed = false
    public var edge: SurfaceEdge?
    public var anchor: PanelAnchor = .top
    public var measures: [DisplayMetric: Measure] = [:]
    public static let notebookHeightRange = WorkbenchButtonGrid.minimumHeight...420.0
    public var notebookHeight: Double?
    // Preserve the original persisted key for explicitly sized workspaces.
    public static let defaultNotebookHeight = WorkbenchVisualPolicy.panelHeight
    public var preferredNotebookHeight: Double { notebookHeight ?? Self.defaultNotebookHeight }
    public init() {}
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        visualStyleRevision = try values.decodeIfPresent(Int.self, forKey: .visualStyleRevision) ?? 0
        if decoder.userInfo[Self.recoverRetiredValues] as? Bool == true {
            let legacy = try? values.decode([DisplayMetric: Measure].self, forKey: .retiredVisualOverrides)
            retiredVisualOverrides = (legacy ?? [:]).filter { metric, measure in
                metric == .panelWidth || metric == .panelHeight ? measure.validPanelExtent : measure.valid
            }
            if let glass = try? values.decode(PanelGlassSettings.self, forKey: .retiredGlassOverrides), glass.valid {
                retiredGlassOverrides = glass
            }
        } else {
            retiredVisualOverrides = try values.decodeIfPresent([DisplayMetric: Measure].self, forKey: .retiredVisualOverrides) ?? [:]
            retiredGlassOverrides = try values.decodeIfPresent(PanelGlassSettings.self, forKey: .retiredGlassOverrides)
        }
        floatingPosition = try values.decodeIfPresent(PanelPosition.self, forKey: .floatingPosition)
        if let saved = try values.decodeIfPresent(Double.self, forKey: .dockedBoardFraction), saved.isFinite {
            dockedBoardFraction = min(1, max(0, saved))
        }
        if let saved = try values.decodeIfPresent(Double.self, forKey: .compactRailFraction), saved.isFinite {
            compactRailFraction = min(1, max(0, saved))
        }
        glass = try values.decodeIfPresent(PanelGlassSettings.self, forKey: .glass) ?? .init()
        fullscreenTools = try values.decodeIfPresent(FullscreenToolSettings.self, forKey: .fullscreenTools) ?? .init()
        toolAnchor = try values.decodeIfPresent(FloatingToolSurface.self, forKey: .toolAnchor)
        placement = try values.decodeIfPresent(SpacePanelPlacement.self, forKey: .placement) ?? .docked
        spacesDismissed = try values.decodeIfPresent(Bool.self, forKey: .spacesDismissed) ?? false
        policy = try values.decodeIfPresent(SecondaryPolicy.self, forKey: .policy) ?? .onDemand
        edge = try values.decodeIfPresent(SurfaceEdge.self, forKey: .edge)
        anchor = try values.decodeIfPresent(PanelAnchor.self, forKey: .anchor) ?? .top
        measures = try values.decodeIfPresent([DisplayMetric: Measure].self, forKey: .measures) ?? [:]
        let savedNotebookHeight = try values.decodeIfPresent(Double.self, forKey: .notebookHeight)
        notebookHeight = savedNotebookHeight.flatMap { height in
            guard height.isFinite, height > 0, height <= Self.notebookHeightRange.upperBound else { return nil }
            return max(Self.notebookHeightRange.lowerBound, height)
        }
    }
    public func points(_ key: DisplayMetric, in extent: Double) -> Double {
        if measures[key] == nil, key == .panelWidth || key == .reservedWidth {
            return Self.recommendedPanelWidth(in: extent)
        }
        return (measures[key] ?? key.factory).points(in: max(0, extent))
    }

    public static func recommendedPanelWidth(in extent: Double) -> Double {
        guard extent.isFinite, extent > 0 else { return 0 }
        return min(WorkbenchVisualPolicy.panelWidth, extent).rounded(.down)
    }

    private func extentRange(_ extent: Double, inset: Double) -> ClosedRange<Double> {
        let safe = extent.isFinite ? max(0, extent) : 0
        let minimum = min(PanelSizeMetrics.minimumSide, safe)
        return minimum...max(minimum, safe - inset)
    }

    /// A docked panel must leave a non-zero ordinary desktop strip after
    /// both its outer inset and the independent avoidance clearance.
    private func panelThicknessRange(_ extent: Double, inset: Double) -> ClosedRange<Double> {
        let safe = extent.isFinite ? max(0, extent) : 0
        let minimum = min(PanelSizeMetrics.minimumSide, safe)
        let maximum = max(minimum, safe - inset - PanelSizeMetrics.minimumSide)
        return minimum...maximum
    }

    public func panelExtentRange(for axis: DisplayMetric, on screen: ScreenGeometry,
                                  edge explicitEdge: SurfaceEdge? = nil) -> ClosedRange<Double> {
        let safe = screen.visibleFrame
        let selectedEdge = explicitEdge ?? edge ?? .right
        switch axis {
        case .panelWidth:
            let available = max(0, safe.width - edgeInset(in: safe.width)
                - DesktopWorkArea.avoidanceClearance - PanelSizeMetrics.minimumSide)
            let upper = min(WorkbenchVisualPolicy.widthRange(in: safe.width).upperBound, available)
            return min(WorkbenchVisualPolicy.widthRange(in: safe.width).lowerBound, upper)...upper
        case .panelHeight:
            if selectedEdge.isHorizontal {
                let outerInset = selectedEdge == .top ? 0 : edgeInset(in: safe.height)
                let available = max(0, safe.height - outerInset - DesktopWorkArea.avoidanceClearance
                    - PanelSizeMetrics.minimumSide)
                let policy = WorkbenchVisualPolicy.heightRange(in: safe.height)
                let upper = min(policy.upperBound, available)
                return min(policy.lowerBound, upper)...upper
            }
            let topInset = anchor == .top ? 0 : points(.topInset, in: safe.height)
            return extentRange(safe.height, inset: topInset + points(.bottomInset, in: safe.height))
        default:
            preconditionFailure("Expected panelWidth or panelHeight")
        }
    }

    func committedPanelWidth(in available: Double) -> Double {
        let range = panelThicknessRange(available, inset: edgeInset(in: available)
            + DesktopWorkArea.avoidanceClearance)
        if visualStyleRevision >= WorkbenchVisualPolicy.revision {
            return min(range.upperBound, max(range.lowerBound, WorkbenchVisualPolicy.width(in: available, settings: self)))
        }
        var desired = points(.panelWidth, in: available)
        if measures[.panelWidth] == nil, let savedReservation = measures[.reservedWidth] {
            let usable = savedReservation.points(in: available) - points(.sideInset, in: available)
            // Older profiles could save a reservation for the original 1/8 default.
            // Keep that valid reservation while fitting the new recommended width.
            if usable >= DisplayMetric.panelWidth.factory.points(in: available) { desired = min(desired, usable) }
        }
        return min(range.upperBound, max(range.lowerBound, desired))
    }

    /// Thickness is independent of content length. Resizing or hiding a module
    /// never changes the ordinary-window reservation along the chosen edge.
    public func committedPanelThickness(in available: Double, edge: SurfaceEdge) -> Double {
        if !edge.isHorizontal { return committedPanelWidth(in: available) }
        let outerInset = edge == .top ? 0 : edgeInset(in: available)
        let range = panelThicknessRange(available, inset: outerInset + DesktopWorkArea.avoidanceClearance)
        return min(range.upperBound, max(range.lowerBound, WorkbenchVisualPolicy.height(in: available, settings: self)))
    }

    public func edgeInset(in available: Double) -> Double {
        measures[.sideInset]?.points(in: available) ?? (visualStyleRevision >= 2 ? WorkbenchVisualPolicy.outerEdgeInset : 0)
    }

    public func panel(
        on screen: ScreenGeometry, fallbackEdge: SurfaceEdge, heightFraction: Double = 1, floating: Bool = false
    ) -> SurfaceRect? {
        let f = screen.visibleFrame
        guard f.geometry.isValid, heightFraction.isFinite, heightFraction > 0 else { return nil }
        let selectedEdge = edge ?? fallbackEdge
        if selectedEdge.isHorizontal {
            let h = committedPanelThickness(in: f.height, edge: selectedEdge)
            // The top edge is the workbench's fixed system anchor.
            // Keep its outer edge flush; the bottom edge retains its inset.
            let side = selectedEdge == .top ? 0
                : min(max(0, edgeInset(in: f.height)), max(0, f.height - h))
            let margin = visualStyleRevision >= 2 ? min(WorkbenchVisualPolicy.outerEdgeInset, f.width / 4) : 0
            let available = max(0, f.width - 2 * margin)
            let w = min(available, max(min(PanelSizeMetrics.minimumSide, available), available * min(1, heightFraction)))
            if floating, placement == .floating, let p = floatingPosition {
                return .init(x: f.x + min(max(0, p.x), f.width - w),
                             y: f.y + min(max(0, p.y), f.height - h), width: w, height: h)
            }
            return .init(x: f.x + (f.width - w) / 2,
                         y: selectedEdge == .top ? f.y + f.height - side - h : f.y + side,
                         width: w, height: h)
        }
        let w = committedPanelWidth(in: f.width)
        let side = min(edgeInset(in: f.width), f.width - w)
        let heights = panelExtentRange(for: .panelHeight, on: screen)
        // A top-anchored docked workbench touches the system usable edge.
        // Menu-bar safety is already represented by NSScreen.visibleFrame.
        let topRequest = anchor == .top ? 0
            : (measures[.topInset]?.points(in: f.height) ?? (visualStyleRevision >= 2 ? WorkbenchVisualPolicy.menuBarGap : 0))
        let bottomRequest = measures[.bottomInset]?.points(in: f.height) ?? (visualStyleRevision >= 2 ? WorkbenchVisualPolicy.outerEdgeInset : 0)
        let available = max(heights.lowerBound, min(heights.upperBound, f.height - topRequest - bottomRequest))
        let top = min(topRequest, f.height - available)
        let full = visualStyleRevision >= 2 ? available
            : min(available, max(heights.lowerBound, points(.panelHeight, in: f.height)))
        let h = max(heights.lowerBound, min(full, full * heightFraction))
        let spare = available - h
        let fromTop = min(
            spare, (anchor == .center ? spare / 2 : anchor == .bottom ? spare : 0) + points(.verticalOffset, in: f.height))
        if floating, placement == .floating, let p = floatingPosition {
            return .init(
                x: f.x + min(max(0, p.x), f.width - w), y: f.y + min(max(0, p.y), f.height - h), width: w, height: h)
        }
        // NSScreen uses bottom-left coordinates. Desktop work areas use Quartz top-left coordinates.
        return .init(
            x: selectedEdge == .left ? f.x + side : f.x + f.width - side - w,
            y: f.y + f.height - top - fromTop - h, width: w, height: h)
    }
}

public struct DisplayDemand: Equatable, Sendable {
    public var hasCurrentDesktopWindows = false
    public var spaces, windows: Int
    public var blocked: Bool, complete: Bool
    public init(spaces: Int = 0, windows: Int = 0, blocked: Bool = false, complete: Bool = false) {
        self.spaces = spaces
        self.windows = windows
        self.blocked = blocked
        self.complete = complete
    }
    public var multiple: Bool { spaces >= 2 || windows >= 2 }
}

public struct DisplaySurfacePlan: Equatable, Sendable {
    public let id: String, primary: Bool, content: PanelContent
    public init(id: String, primary: Bool, content: PanelContent) {
        self.id = id; self.primary = primary; self.content = content
    }
}

public struct MultiDisplayPresentationCoordinator {
    private var requested = Set<String>()
    private var residentID: String?
    private var suppressed = Set<String>()
    private var lastSettings: [String: DisplaySettings] = [:]
    private var lastMultiple: [String: Double] = [:]
    public init() {}
    public mutating func request(_ id: String) {
        suppressed.remove(id)
        requested.insert(id)
    }
    public mutating func dismiss(_ id: String) {
        suppressed.insert(id)
        requested.remove(id)
    }
    /// End a temporary presentation without changing the user's display policy
    /// or its persistent manual dismissal.
    @discardableResult public mutating func finishRequest(_ id: String) -> Bool {
        requested.remove(id) != nil
    }

    /// An invalid second record with the same UUID still makes that identity ambiguous.
    public static func identifiedScreens(_ screens: [ScreenGeometry]) -> [ScreenGeometry] {
        let records = Dictionary(grouping: screens, by: \.id)
        return screens.filter {
            !$0.id.isEmpty && $0.id != "unidentified-display" && records[$0.id]?.count == 1 &&
                $0.rotationDegrees.isFinite && $0.backingScale.isFinite && $0.backingScale > 0 && $0.visibleFrame.geometry.isValid &&
                $0.frame.geometry.intersection($0.visibleFrame.geometry) == $0.visibleFrame.geometry
        }
    }

    public mutating func resolve(
        screens: [ScreenGeometry], preferred: String?, settings: [String: DisplaySettings],
        demand: [String: DisplayDemand], hidden: Bool, voice: Bool, tray: Bool, lyrics: Bool = false,
        auxiliaryTools: Bool = false, spacesEnabled: Bool, uptime: Double
    ) -> [DisplaySurfacePlan] {
        let ids = Self.identifiedScreens(screens).map(\.id)
        suppressed.formIntersection(ids)
        for id in ids where (lastSettings[id]?.policy ?? .onDemand) != (settings[id]?.policy ?? .onDemand) { suppressed.remove(id) }
        lastSettings = settings
        requested.formIntersection(ids)
        lastMultiple = lastMultiple.filter { ids.contains($0.key) }
        guard let primary = ids.first(where: { $0 == preferred }) ?? ids.first else {
            residentID = nil
            return []
        }
        if let residentID, residentID != primary {
            requested.remove(residentID)
            requested.remove(primary)
        }
        residentID = primary
        return ids.map { id in
            let context = demand[id] ?? .init()
            let isPrimary = id == primary
            let dismissed = suppressed.contains(id) || settings[id]?.spacesDismissed == true
            var content: PanelContent = .hidden
            if !spacesEnabled { requested.remove(id) }
            if hidden || context.blocked {
                requested.remove(id)
                lastMultiple[id] = nil
            } else if isPrimary {
                let spaces = spacesEnabled && !dismissed && (requested.contains(id) || context.hasCurrentDesktopWindows || context.multiple || !context.complete)
                if spaces {
                    content = voice || tray || lyrics || auxiliaryTools ? .full : .spacesOnly
                } else if lyrics || auxiliaryTools {
                    content = .toolsOnly
                } else if voice && tray {
                    content = .compact
                } else if voice {
                    content = .voiceOnly
                } else if tray {
                    content = .trayOnly
                }
            } else if spacesEnabled && !dismissed {
                if context.multiple { lastMultiple[id] = uptime } else { requested.remove(id) }
                switch settings[id]?.policy ?? .onDemand {
                case .onDemand: if requested.contains(id) && context.multiple { content = .spacesOnly }
                case .contextualAuto:
                    if context.multiple
                        || (context.complete && lastMultiple[id].map { uptime >= $0 && uptime - $0 < 2 } == true)
                    {
                        content = .spacesOnly
                    }
                case .pinned: content = .spacesOnly
                }
            }
            return .init(id: id, primary: isPrimary, content: content)
        }
    }
}

extension DisplaySettings {
    /// Retain the module's default typography when unset and preserve explicit point sizes. A percentage
    /// cannot reduce the visible transcript or Space caption below its factory text token.
    public func readableFontSize(_ metric: DisplayMetric, in extent: Double) -> Double? {
        guard let choice = measures[metric] else { return nil }
        let requested = choice.points(in: extent)
        return choice.unit == .percent ? max(metric.factory.value, requested) : requested
    }

    /// Fit ordinary module controls at their configured sizes. Condensing the panel never changes their stored metrics.
    public func sizeForm(width: Double, height: Double, content: PanelContent, voice: Bool, tray: Bool,
                         referenceHeight: Double? = nil, temporarilyExpanded: Bool = false,
                         voiceCompact: Bool = false, trayRows: Int = 0, trayFeedbackHeight: Double = 0, fileRows: Int = 0, fileFeedbackHeight: Double = 0,
                         lyricsHeight: Double = 0, notesHeight: Double = 128,
                         notesMinimumHeight: Double = 80, voiceMinimumHeight: Double = 80,
                         toolOrder: [String] = [BuiltinCatalog.voice, BuiltinCatalog.screenshots],
                         pinnedCount: Int = 0, edge: SurfaceEdge? = nil, spaceCount: Int = 1,
                         displayAspectRatio: Double = 16.0 / 9.0) -> PanelSizeForm {
        let minimum = PanelSizeMetrics.minimumSide
        let compactSpan = 2 * minimum + 2 * PanelSizeMetrics.glassInset
        guard width.isFinite, height.isFinite, min(width, height) >= minimum,
              max(width, height) >= compactSpan else { return .icon }
        let horizontal = (edge ?? self.edge ?? .right).isHorizontal
        if content == .full, (voice || tray), (horizontal ? height : width) < 128, !temporarilyExpanded { return .compact }
        let layout = LayoutComposer.compose(width: width, height: height, pinnedCount: pinnedCount, expanded: false,
            settings: self, content: content, voiceEnabled: voice, trayEnabled: tray, referenceHeight: referenceHeight,
            voiceCompact: voiceCompact, trayRows: trayRows, trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows, fileFeedbackHeight: fileFeedbackHeight,
            lyricsHeight: lyricsHeight, notesHeight: notesHeight,
            notesMinimumHeight: notesMinimumHeight, voiceMinimumHeight: voiceMinimumHeight, toolOrder: toolOrder,
            edge: edge, spaceCount: spaceCount, displayAspectRatio: displayAspectRatio)
        if visualStyleRevision >= 2 || horizontal {
            // Boards remain directly usable and scroll at their readable minima.
            // Content pressure does not turn the workbench into a preview gate.
            let thickness = horizontal ? height : width
            return thickness >= 128 ? .full : .compact
        }
        if lyricsHeight > 0 && toolOrder.contains(BuiltinCatalog.lyrics) && (content == .full || content == .toolsOnly),
           layout.additionalTools[BuiltinCatalog.lyrics] == nil { return .compact }
        let cardPadding = 2 * glass.inset(width: width)
        let sections = (voice: max(0, layout.voice.height), tray: max(0, layout.screenshots.height),
                        spaces: max(0, layout.windowArea.height))
        let width = max(0, width - cardPadding)
        if content == .full || content == .toolsOnly {
            if toolOrder.contains(BuiltinCatalog.clock), width < 144 { return .compact }
            if toolOrder.contains(BuiltinCatalog.memo) {
                // Short viewports scroll the stack instead of clipping the
                // current editor and explicitly opened task region.
                if width < 96 || (layout.additionalTools[BuiltinCatalog.memo]?.height ?? 0) < min(notesMinimumHeight, max(80, notesHeight)) { return .compact }
            }
            if pinnedCount > 0 && (layout.moduleRail?.height ?? 0) < min(points(.railHeight, in: referenceHeight ?? height), 24) {
                return .compact
            }
        }
        let showsVoice = voice && [.full, .compact, .toolsOnly, .voiceOnly].contains(content)
        if showsVoice && voiceCompact {
            // Saytile's paused row contains one 48 × 27 control and two 12 pt margins.
            if width < 72 || sections.voice < 27 { return .compact }
        } else if showsVoice {
            let pad = points(.textPadding, in: width)
            let requestedFont = points(.textSize, in: sections.voice)
            let font = readableFontSize(.textSize, in: sections.voice) ?? requestedFont
            if !temporarilyExpanded && font > requestedFont { return .compact }
            let waveformWidth = points(.waveformSize, in: width)
            let copySize = points(.copySize, in: sections.voice)
            let buttonHeight = max(points(.voiceButtonHeight, in: sections.voice), waveformWidth * 24 / 28, copySize)
            let rowWidth = max(points(.voiceButtonWidth, in: width), waveformWidth)
                + max(copySize, points(.voiceButtonHeight, in: sections.voice))
                + 2 * points(.buttonGap, in: width)
            // Saytile's 14.04 pt reference face occupies an 18.72 pt line box.
            let lineHeight = measures[.textSize] == nil ? font * 4 / 3 : font * 1.3
            if width < 2 * pad + max(rowWidth, 2 * font)
                || min(height, sections.voice) < 2 * pad + buttonHeight + lineHeight + Self.voiceFooterGap { return .compact }
        }
        if tray && [.full, .compact, .toolsOnly, .trayOnly].contains(content) {
            let pad = points(.trayPadding, in: width)
            let glyph = points(.trayButtonSize, in: sections.tray)
            if width < 2 * pad + 2 * glyph + points(.columnGap, in: width)
                || min(height, sections.tray) < 2 * pad + 2 * glyph + points(.rowGap, in: sections.tray) {
                return .compact
            }
        }
        if content == .full || content == .spacesOnly {
            let pad = points(.spacePadding, in: width)
            let labelBasis = referenceHeight ?? height
            let requestedLabel = points(.labelSize, in: labelBasis)
            let label = readableFontSize(.labelSize, in: labelBasis) ?? requestedLabel
            if !temporarilyExpanded && label > requestedLabel { return .compact }
            if width < 2 * pad + 4 * label || min(height, sections.spaces) < 2 * pad + label * 1.3 + minimum {
                return .compact
            }
        }
        return .full
    }

    /// Gap between the transcript and the control row in Saytile's compact card.
    public static let voiceFooterGap = 2.0

    public func contentHeights(_ height: Double, content: PanelContent, voice: Bool, tray: Bool) -> (
        voice: Double, tray: Double, spaces: Double, gap: Double
    ) {
        let h = max(0, height)
        let showVoice = voice && [.full, .compact, .toolsOnly, .voiceOnly].contains(content)
        let showTray = tray && [.full, .compact, .toolsOnly, .trayOnly].contains(content)
        let showSpaces = content == .full || content == .spacesOnly
        let gaps = max(0, [showVoice, showTray, showSpaces].filter { $0 }.count - 1)
        let gap = min(points(.sectionGap, in: h), h / Double(max(1, gaps + 1)))
        let v = showVoice ? points(.voiceHeight, in: h) : 0
        let t = showTray ? points(.trayHeight, in: h) : 0
        let remaining = max(0, h - v - t - Double(gaps) * gap)
        return (v, t, showSpaces ? min(remaining, points(.spacesHeight, in: h)) : 0, gap)
    }
}

extension DisplaySettings {
    /// Same logical-point bases used by the panel, its sections and the two-column tray.
    public func referenceExtent(for key: DisplayMetric, screen: ScreenGeometry, primary: Bool) -> Double {
        let safe = screen.visibleFrame
        let panel = panel(on: screen, fallbackEdge: .right) ?? safe
        let sizes = contentHeights(panel.height, content: primary ? .full : .spacesOnly, voice: primary, tray: primary)
        switch key {
        case .panelWidth, .reservedWidth, .sideInset: return safe.width
        case .panelHeight, .topInset, .bottomInset, .verticalOffset: return safe.height
        case .voiceHeight, .trayHeight, .spacesHeight, .sectionGap, .railHeight, .labelSize: return panel.height
        case .textHeight, .textSize, .lineGap, .voiceButtonHeight, .copySize: return sizes.voice
        case .columnGap: return max(0, panel.width - 2 * points(.trayPadding, in: panel.width))
        case .rowGap: return max(0, sizes.tray - 2 * points(.trayPadding, in: panel.width))
        case .cellWidth:
            let width = referenceExtent(for: .columnGap, screen: screen, primary: primary)
            return max(0, width - min(points(.columnGap, in: width), width / 8))
        case .cellHeight, .trayMenuHeight:
            let height = referenceExtent(for: .rowGap, screen: screen, primary: primary)
            return max(0, height - min(points(.rowGap, in: height), height / 8))
        case .trayButtonSize: return sizes.tray
        case .spaceRowHeight, .spaceRowGap:
            return min(sizes.spaces, points(.desktopHeight, in: sizes.spaces))
        case .desktopHeight, .scrollHeight, .moduleHeight: return sizes.spaces
        default: return panel.width
        }
    }
}
