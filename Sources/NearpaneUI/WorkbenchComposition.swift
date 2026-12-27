import AppKit
import NearpaneCore
#if canImport(NearpaneTray)
import NearpaneTray
#endif

/// One measurement path for SwiftUI, NSPanel and native fullscreen. The viewport
/// is a budget from the screen. It never depends on the fitted window size.
@MainActor struct WorkbenchComposition {
    let preferences: [ModulePreference]
    let selection: DualSurfaceSelection
    let content: PanelContent
    let modules: EmbeddedModules?
    let display: SurfaceDisplay?
    let activeID: String?
    let captureActive: Bool
    let showsDotShortcut: Bool
    var selectorIDs: [String] {
        DualSurfacePolicy.buttons(preferences).map(\.id) + (showsDotShortcut ? [DualSurfacePolicy.dot] : [])
    }
    var activeCameraIndex: Int? {
        guard captureActive else { return nil }
        return selectorIDs.firstIndex(of: BuiltinCatalog.screenshots) ?? 0
    }
    var regularButtonCount: Int { selectorIDs.count }
    var visibleButtonCount: Int {
        let count = regularButtonCount
        return captureActive ? max(3, count) : count
    }
    var reservedVoiceIndex: Int? {
        #if canImport(NearpaneVoice)
        guard captureActive, let voice = modules?.voice,
              voice.isListening || voice.canPauseFromButtonBoard else { return nil }
        return selectorIDs.firstIndex(of: BuiltinCatalog.voice)
        #else
        return nil
        #endif
    }

    init(host: HostSession, modules: EmbeddedModules?, display: SurfaceDisplay?, selection: DualSurfaceSelection) {
        self.modules = modules
        self.display = display
        self.selection = selection
        content = display?.content ?? .full
        let dotAvailable = host.configuration.showsDotShortcut && [.full, .toolsOnly, .compact].contains(content)
        showsDotShortcut = dotAvailable && !host.configuration.dotInStatusMenu
        let available = DualSurfacePolicy.enabled(host.registry.preferences, content: content,
            fullscreen: display?.isFullscreenPresentation == true)
            .filter { preference in host.registry.manifests.contains { $0.id == preference.id } }
        // Music is ambient content. It never owns a key, a favorite slot, or
        // mutable selection. Re-evaluate playback when the last tool closes.
        preferences = available.filter { $0.id != BuiltinCatalog.lyrics }
        if selection.activeModuleID == DualSurfacePolicy.dot && dotAvailable {
            activeID = DualSurfacePolicy.dot
        } else if let id = selection.activeModuleID, preferences.contains(where: { $0.id == id }),
           !ModulePresentation.needsRecovery(id, registry: host.registry, installation: modules?.installation) {
            activeID = id
        } else if !selection.prefersColumn || (display?.isFullscreenPresentation == true && !host.configuration.surfaceMinimized),
                  !host.configuration.surfaceHidden,
                  available.contains(where: { $0.id == BuiltinCatalog.lyrics }),
                  (modules?.lyricsHeight ?? 0) > 0,
                  !ModulePresentation.needsRecovery(BuiltinCatalog.lyrics, registry: host.registry, installation: modules?.installation) {
            activeID = BuiltinCatalog.lyrics
        } else { activeID = nil }
        #if canImport(NearpaneTray)
        captureActive = activeID == BuiltinCatalog.screenshots && modules?.tray.captureSessionActive == true
        #else
        captureActive = false
        #endif
    }

    func measure(in viewport: WorkbenchViewport, settings: DisplaySettings, edge: SurfaceEdge) -> (DualSurfaceLayout, Double) {
        // Geometry is the user's viewport, not a measurement of the document.
        // Do not even load notebook storage for layout.
        let notesHeight = settings.preferredNotebookHeight
        let direct = DualSurfacePolicy.buttons(preferences)
        let layout = DualSurfaceLayout(width: viewport.width, height: viewport.height,
            settings: settings, content: content, enabledModuleIDs: preferences.map(\.id),
            buttonCount: direct.count,
            activeModuleID: activeID, showsDotShortcut: showsDotShortcut,
            captureSessionActive: captureActive,
            captureButtonIndex: activeCameraIndex,
            voiceCompact: modules?.voiceCompact ?? false,
            trayRows: modules?.trayRowCount ?? 0,
            trayImageCount: modules?.trayImageCount ?? 0, trayFeedbackHeight: modules?.trayFeedbackHeight ?? 0,
            lyricsHeight: modules?.lyricsHeight ?? 0, notesHeight: notesHeight,
            notesMinimumHeight: 88,
            voiceMinimumHeight: modules?.voiceMinimumHeight ?? 80, edge: edge,
            spaceCount: display?.spaceCountResolved == true ? (display?.spaceCount ?? 0) : 0,
            displayAspectRatio: display?.displayAspectRatio ?? 16.0 / 9.0, viewport: viewport)
        return (layout, notesHeight)
    }
}

/// Geometry held for one mouse gesture. System thumbnail updates wait until
/// release; pointer deltas still change the requested thickness immediately.
struct WorkbenchResizeGeometry {
    let band: CGRect
    let viewport: WorkbenchViewport
    let thickness: Double
    let railInset: Double
}

/// The position refers to the original compact key stack. A larger editor
/// can grow inward and vertically without overwriting the stored position.
struct CompactRailTravel {
    // Persist against the whole display, not a transient gap between
    // Stage Manager thumbnails. Changing a distant gap must not move us.
    let band: CGRect
    let slots: [CGRect]
    let compactHeight: CGFloat
    let height: CGFloat
    let keyOffset: CGFloat
    var travel: CGFloat { max(0, band.height - compactHeight) }
    func origin(for fraction: Double) -> CGFloat {
        let wantedTop = band.maxY - (min(1, max(0, fraction)) * travel).rounded() + keyOffset
        let wanted = wantedTop - height
        return slots.lazy.map { min($0.maxY - height, max($0.minY, wanted)) }
            .min { abs($0 - wanted) < abs($1 - wanted) } ?? band.minY
    }
    func fraction(top: CGFloat) -> CGFloat? {
        guard top.isFinite, travel > 0, band.height > height else { return nil }
        let distance = band.maxY - (top - keyOffset)
        if distance <= 5 { return 0 }
        if distance >= travel - 5 { return 1 }
        return distance / travel
    }
}

struct WorkbenchPlacement {
    let railTravel: CompactRailTravel?
    /// Dock depth excludes vertical travel, including saved positions and obstacle detours.
    let dockedRailOriginY: CGFloat?
    let viewport: WorkbenchViewport
    let layout: DualSurfaceLayout
    let frame: CGRect
    let autoCompact: Bool
    let resizeGeometry: WorkbenchResizeGeometry
    let resizeRange: ClosedRange<Double>

    @MainActor init?(screen: ScreenGeometry, settings: DisplaySettings, edge: SurfaceEdge,
                     source: WorkbenchComposition, obstacles: [CGRect], wasCompact: Bool, floating: Bool,
                     resizing: WorkbenchResizeGeometry? = nil, maximumPanelThickness: Double? = nil) {
        guard let full = settings.panel(on: screen, fallbackEdge: edge),
              source.visibleButtonCount > 0 || source.activeID != nil else { return nil }
        let safe = screen.visibleFrame
        let visible = CGRect(x: safe.x, y: safe.y, width: safe.width, height: safe.height)
        var strip = CGRect(x: full.x, y: full.y, width: full.width, height: full.height)
        let thicknessBudget = !floating && resizing == nil
            ? maximumPanelThickness.flatMap { $0.isFinite ? max(0, $0) : nil } : nil
        let widthBudget = edge.isHorizontal ? nil : thicknessBudget
        let heightBudget = edge.isHorizontal ? thicknessBudget : nil
        let minimumWorkspaceWidth = WorkbenchButtonGrid.minimumWidth
        let needsSpaceRail = !edge.isHorizontal && min(widthBudget ?? full.width, full.width) < minimumWorkspaceWidth
        // Keep the selected tool available while it has a usable viewport.
        // At smaller heights the original selector is preferable to a clipped
        // editor, empty screenshot card or inaccessible playback controls.
        let minimumWorkspaceHeight = DisplaySettings.notebookHeightRange.lowerBound
        if !edge.isHorizontal, let requested = resizing?.thickness ?? widthBudget {
            let width = resizing == nil ? min(full.width, max(WorkbenchViewport.columnWidth, requested)) : max(1, requested)
            if edge == .right { strip.origin.x = strip.maxX - width }
            strip.size.width = width
        }
        if edge.isHorizontal, let requested = resizing?.thickness ?? heightBudget {
            let height = WorkbenchButtonGrid.railLength(available: resizing == nil ? min(full.height, safe.height) : safe.height, manual: requested)
            if edge == .top { strip.origin.y = strip.maxY - height }
            strip.size.height = height
        }
        if floating, let origin = settings.floatingPosition {
            if edge.isHorizontal { strip.origin.y = min(visible.maxY - strip.height, visible.minY + origin.y) }
            else { strip.origin.x = min(visible.maxX - strip.width, visible.minX + origin.x) }
        }
        // Size the footprint before obstacle checks and keep the user's strip
        // thickness separate, including when a workspace is open for resizing.
        let stripHeight = strip.height
        if edge.isHorizontal, source.selection.prefersColumn {
            let available = (edge == .top ? strip.maxY - visible.minY : visible.maxY - strip.minY)
                - DesktopWorkArea.avoidanceClearance - PanelSizeMetrics.minimumSide
            // Obstacles and tool eligibility must use the same whole-key
            // height as the rendered boards, not the unsnapped allowance.
            let allowance = max(WorkbenchViewport.columnWidth, heightBudget ?? available)
            let height = WorkbenchButtonGrid.railLength(available: min(safe.height, available, allowance),
                manual: settings.measures[.panelHeight] == nil ? nil : stripHeight)
            if edge == .top { strip.origin.y = strip.maxY - height }
            strip.size.height = height
        }
        var band: CGRect
        let needsHeightRail = edge.isHorizontal && min(strip.height, heightBudget ?? strip.height) < minimumWorkspaceHeight
        var workspaceSuppressed = resizing?.viewport.workspaceSuppressed
            ?? (source.activeID != nil && (needsSpaceRail || needsHeightRail))
        var needsAnchoredColumn = false
        var floatsOverStage = false
        if let resizing {
            band = edge.isHorizontal
                ? CGRect(x: resizing.band.minX, y: strip.minY, width: resizing.band.width, height: strip.height)
                : CGRect(x: strip.minX, y: resizing.band.minY, width: strip.width, height: resizing.band.height)
        } else {
            if edge.isHorizontal {
                band = StageManagerPanelPlacement.availableWidth(for: strip, in: visible, avoiding: obstacles)
            } else {
                let anchored = floating ? nil : StageManagerPanelPlacement.anchoredVerticalBand(for: strip,
                    in: visible, avoiding: obstacles, anchor: settings.anchor, minimumHeight: minimumWorkspaceHeight)
                needsAnchoredColumn = !floating && !obstacles.isEmpty && anchored == nil
                band = anchored ?? StageManagerPanelPlacement.verticalBand(for: strip, in: visible,
                    avoiding: obstacles, anchor: settings.anchor, minimumHeight: minimumWorkspaceHeight)
            }
        }
        if edge.isHorizontal && !obstacles.isEmpty && band.width < WorkbenchViewport.columnWidth { return nil }
        let compact = resizing != nil ? wasCompact : !edge.isHorizontal && (needsSpaceRail || needsAnchoredColumn || WorkbenchViewport.needsColumn(
            height: band.height, width: strip.width, preferences: source.preferences, wasCompact: wasCompact,
            captureActive: source.captureActive, showsDotShortcut: source.showsDotShortcut,
            displayAspectRatio: screen.frame.width / max(1, screen.frame.height)))
        autoCompact = compact
        let column = resizing.map { $0.viewport.column != nil } ?? (compact || source.selection.prefersColumn)
        let anchorRight = edge != .left
        let range = settings.panelExtentRange(for: edge.isHorizontal ? .panelHeight : .panelWidth, on: screen, edge: edge)
        var maximumThickness = range.upperBound
        let railWidth = source.visibleButtonCount > 0 ? WorkbenchViewport.columnWidth : 0
        let railInset = railWidth == 0 ? 0 : railWidth + DualSurfacePolicy.boardGap
        if column {
            // The expanded column includes both the workspace and selector.
            // Leave the same clearance and minimum ordinary area as a normal
            // panel; clamping only the workspace could consume the desktop.
            let available = edge.isHorizontal ? Double(band.width)
                : safe.width - settings.edgeInset(in: safe.width)
                    - DesktopWorkArea.avoidanceClearance - PanelSizeMetrics.minimumSide
            let limit = max(1, min(available, widthBudget ?? available) - railInset)
            if source.activeID != nil && limit < minimumWorkspaceWidth { workspaceSuppressed = true }
            if !edge.isHorizontal {
                maximumThickness = min(maximumThickness, max(1, available - railInset))
            }
            var width = min(WorkbenchVisualPolicy.continuousWidth(in: safe.width, settings: settings),
                            limit)
            if let resizing, !edge.isHorizontal {
                // The grip reports visible workspace points. A constrained
                // viewport may be narrower than the normal preference range.
                width = min(limit, max(1, resizing.thickness))
            } else if !edge.isHorizontal, !obstacles.isEmpty {
                // Only reserve the space actually occupied on this edge. An
                // idle rail fits beside thumbnails that obstruct a full board.
                func footprint(_ workspaceWidth: Double, selectorOnly: Bool = false) -> CGRect {
                    let extent = source.activeID == nil || workspaceSuppressed || selectorOnly ? railWidth
                        : workspaceWidth + railInset
                    return CGRect(x: anchorRight ? strip.maxX - extent : strip.minX,
                                  y: strip.minY, width: extent, height: strip.height)
                }
                let minimum = min(limit, WorkbenchVisualPolicy.widthRange(in: safe.width).lowerBound)
                var widths = [width]
                if source.activeID != nil && !workspaceSuppressed {
                    if width > minimum { widths.append(minimum) }
                }
                // Try every usable width at the original anchor with full
                // clearance before using another unobstructed edge slot.
                var anchored: (width: Double, band: CGRect)?
                for candidate in widths {
                    if let proposed = StageManagerPanelPlacement.anchoredVerticalBand(for: footprint(candidate),
                            in: visible, avoiding: obstacles, anchor: settings.anchor, minimumHeight: minimumWorkspaceHeight) {
                        anchored = (candidate, proposed)
                        break
                    }
                }
                if let anchored {
                    width = anchored.width
                    band = anchored.band
                } else {
                    for candidate in widths {
                        width = candidate
                        band = StageManagerPanelPlacement.verticalBand(for: footprint(candidate), in: visible,
                            avoiding: obstacles, anchor: settings.anchor, minimumHeight: minimumWorkspaceHeight)
                        if band.height >= minimumWorkspaceHeight { break }
                    }
                    if band.height < minimumWorkspaceHeight, railWidth > 0 {
                        let rail = footprint(width, selectorOnly: true)
                        band = StageManagerPanelPlacement.verticalBand(for: rail, in: visible,
                            avoiding: obstacles, anchor: settings.anchor, minimumHeight: minimumWorkspaceHeight)
                        if band.height >= minimumWorkspaceHeight {
                            workspaceSuppressed = source.activeID != nil
                        } else if !floating && strip.height >= minimumWorkspaceHeight && visible.height >= minimumWorkspaceHeight {
                            // Only a completely occupied edge may overlap Stage Manager.
                            // Reuse the floating panel and keep its selector draggable.
                            // A user's closed board and ordinary-window limits still win.
                            floatsOverStage = true
                            band = strip
                            switch settings.anchor {
                            case .top: band.origin.y = strip.maxY - minimumWorkspaceHeight
                            case .center: band.origin.y = strip.midY - minimumWorkspaceHeight / 2
                            case .bottom: break
                            }
                            band.size.height = minimumWorkspaceHeight
                        }
                    }
                }
            }
            let height = band.height
            guard height >= minimumWorkspaceHeight else { return nil }
            // Feed a stable capacity into the observable surface. Distinct
            // thumbnail gaps within one step must not relayout live text.
            let capacity = WorkbenchButtonGrid.railLength(available: min(safe.height, height),
                manual: DisplaySettings.notebookHeightRange.upperBound)
            viewport = .init(width: width, height: capacity,
                             column: anchorRight ? .right : .left, workspaceSuppressed: workspaceSuppressed,
                             selectorLength: WorkbenchViewport.columnWidth, fittedHorizontalHeight: edge.isHorizontal ? stripHeight : nil)
        } else if edge.isHorizontal {
            let height = WorkbenchButtonGrid.railLength(available: band.height, manual: stripHeight)
            viewport = .init(width: band.width, height: height, workspaceSuppressed: workspaceSuppressed,
                             fittedHorizontalHeight: height)
        } else {
            let width = WorkbenchButtonGrid.snapped(band.width, minimum: minimumWorkspaceWidth)
            viewport = .init(width: width, height: band.height, workspaceSuppressed: workspaceSuppressed)
        }
        let visibleThickness = !edge.isHorizontal ? viewport.width : stripHeight
        let initialThickness = edge.isHorizontal ? resizing?.viewport.height : resizing?.viewport.width
        let minimumThickness = min(range.lowerBound, initialThickness ?? visibleThickness, maximumThickness)
        resizeRange = minimumThickness...maximumThickness
        resizeGeometry = .init(band: band, viewport: viewport, thickness: visibleThickness,
                               railInset: column && !edge.isHorizontal ? railInset : 0)
        layout = source.measure(in: viewport, settings: settings, edge: edge).0
        guard layout.buttonBoard != nil || layout.activeModuleID != nil else { return nil }
        let x: CGFloat, y: CGFloat
        if floating, let position = settings.floatingPosition, !column {
            x = min(band.maxX - layout.width, max(band.minX, visible.minX + position.x))
            y = min(band.maxY - layout.height, max(band.minY, visible.minY + position.y))
        } else if edge.isHorizontal {
            let selectorStart = strip.midX - (layout.buttonBoard?.width ?? layout.width) / 2
            let start = column ? strip.midX + railWidth / 2 - layout.width : selectorStart
            x = min(band.maxX - layout.width, max(band.minX, start))
            y = edge == .top ? strip.maxY - layout.height : strip.minY
        } else {
            x = anchorRight ? strip.maxX - layout.width : strip.minX
            switch settings.anchor {
            case .top: y = band.maxY - layout.height
            case .bottom: y = band.minY
            case .center:
                let centered = band.midY + layout.baseHeight / 2 - layout.height + layout.centeredCaptureOffset
                y = min(band.maxY - layout.height, max(band.minY, centered))
            }
        }
        let boundedX = min(visible.maxX - layout.width, max(visible.minX, x))
        var positionedY = y
        if column || (!floating && !edge.isHorizontal), layout.buttonBoard != nil {
            let limits = CGRect(x: boundedX, y: visible.minY, width: layout.width, height: visible.height)
            let slots = StageManagerPanelPlacement.verticalSlots(for: limits, in: visible,
                avoiding: floatsOverStage ? [] : obstacles, minimumHeight: layout.height)
            let keyHeight = min(layout.height, layout.buttonBoard?.height ?? layout.compactButtonExtent)
            let slack = layout.height - keyHeight
            let anchor: PanelAnchor = edge.isHorizontal ? (edge == .bottom ? .bottom : .top) : settings.anchor
            let offset = anchor == .bottom ? slack : (anchor == .center ? slack / 2 + layout.centeredCaptureOffset : 0)
            let range = CompactRailTravel(band: limits, slots: slots, compactHeight: keyHeight, height: layout.height, keyOffset: offset)
            railTravel = slots.isEmpty ? nil : range
            let position = column ? settings.compactRailFraction : settings.dockedBoardFraction
            if let saved = position, saved.isFinite, let railTravel {
                positionedY = railTravel.origin(for: saved)
            }
        } else { railTravel = nil }
        dockedRailOriginY = column && edge.isHorizontal && layout.buttonBoard != nil
            ? min(visible.maxY - layout.height, max(visible.minY, y)) : nil
        frame = CGRect(x: boundedX,
                       y: min(visible.maxY - layout.height, max(visible.minY, positionedY)),
                       width: layout.width, height: layout.height)
    }
}
