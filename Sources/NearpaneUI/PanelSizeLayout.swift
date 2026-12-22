import NearpaneCore

/// The panel follows its actual content along the selected edge. Thickness and
/// persistent desktop reservation stay unchanged when modules stow or disappear.
struct PanelSizeLayout {
    let frame: SurfaceRect
    let railReferenceFrame: SurfaceRect
    let referenceHeight: Double
    let referenceWidth: Double
    let form: PanelSizeForm
    let surfaceLayout: SurfaceLayout

    init?(settings: DisplaySettings, screen: ScreenGeometry, edge: SurfaceEdge,
          content: PanelContent, voice: Bool, tray: Bool, floating: Bool,
          toolOrder: [String] = [BuiltinCatalog.voice, BuiltinCatalog.screenshots], voiceCompact: Bool = false,
          trayRows: Int = 0, trayFeedbackHeight: Double = 0, fileRows: Int = 0, fileFeedbackHeight: Double = 0, lyricsHeight: Double = 0, notesHeight: Double = 128,
          notesMinimumHeight: Double = 80, voiceMinimumHeight: Double = 80,
          pinnedCount: Int = 0, expanded: Bool = false, spaceCount: Int = 1,
          displayAspectRatio: Double? = nil, activeModuleID: String? = nil,
          trayImageCount: Int = 0,
          favoriteButtonCount: Int = 0, enabledButtonCount: Int = 0,
          showsActiveOverflowButton: Bool = false,
          buttonBoardExpanded: Bool = false, captureSessionActive: Bool = false, usesDualSurface: Bool = false,
          usage: SidebarUsageState = .init()) {
        guard let full = settings.panel(on: screen, fallbackEdge: edge) else { return nil }
        referenceHeight = full.height
        referenceWidth = full.width
        let selectedEdge = settings.edge ?? edge
        let horizontal = selectedEdge.isHorizontal
        let maximum = horizontal ? full.width : full.height
        if usesDualSurface {
            let composition = DualSurfaceLayout(width: full.width, height: full.height,
                // The enabled content list also contains ambient music. Only
                // selector entries take space on the button board.
                settings: settings, content: content, enabledModuleIDs: toolOrder.filter(DualSurfacePolicy.hasButton),
                favoriteButtonCount: favoriteButtonCount, activeModuleID: activeModuleID,
                overflowExpanded: buttonBoardExpanded, showsActiveOverflowButton: showsActiveOverflowButton,
                captureSessionActive: captureSessionActive,
                voiceCompact: voiceCompact, trayRows: trayRows, trayImageCount: trayImageCount,
                trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows,
                fileFeedbackHeight: fileFeedbackHeight, lyricsHeight: lyricsHeight,
                notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight,
                voiceMinimumHeight: voiceMinimumHeight,
                // 0.0.19 swaps the selector buttons in place. A second
                // capture header would reserve a phantom 44 pt above the tray.
                captureControlsHeight: 0, edge: selectedEdge, spaceCount: spaceCount,
                displayAspectRatio: displayAspectRatio ?? screen.frame.width / max(1, screen.frame.height))
            guard composition.buttonBoard != nil else { return nil }
            let extent = horizontal ? composition.width : composition.height
            guard var rect = settings.panel(on: screen, fallbackEdge: edge,
                heightFraction: maximum > 0 ? extent / maximum : 1, floating: floating) else { return nil }
            if horizontal {
                guard let selector = settings.panel(on: screen, fallbackEdge: edge,
                    heightFraction: maximum > 0 ? composition.compactButtonExtent / maximum : 1,
                    floating: floating) else { return nil }
                // Center only the persistent buttons. The workspace grows to
                // their right; shift left only when it reaches the safe edge.
                // A folded rail always uses the original selector, even when
                // the hidden workspace is too wide to grow from that point.
                railReferenceFrame = selector
                if !floating || settings.placement != .floating || settings.floatingPosition == nil {
                    rect.x = min(selector.x, full.x + max(0, full.width - rect.width))
                }
            } else {
                if composition.overflowBoard != nil {
                    let baseExtent = composition.baseHeight
                    if let base = settings.panel(on: screen, fallbackEdge: edge,
                        heightFraction: maximum > 0 ? baseExtent / maximum : 1, floating: floating) {
                        // Cover the existing buttons at the same top left.
                        let safe = screen.visibleFrame
                        rect.x = min(safe.x + safe.width - rect.width, max(safe.x, base.x))
                        rect.y = min(safe.y + safe.height - rect.height,
                            max(safe.y, base.y + base.height - rect.height))
                    }
                }
                railReferenceFrame = rect
            }
            frame = rect
            surfaceLayout = composition.content
            let thickness = horizontal ? rect.height : rect.width
            let board = composition.buttonBoard!
            var requiredExtent = horizontal ? board.width : board.height
            if composition.activeModuleID == BuiltinCatalog.screenshots,
               composition.overflowBoard == nil {
                let shots = composition.content.screenshots
                requiredExtent = horizontal ? shots.x + shots.width
                    : shots.y + WorkbenchVisualPolicy.captureControlsHeight
            }
            // Reflow the selector at narrow widths without shrinking controls.
            // A short viewport must expose the complete capture entry/cancel path.
            form = thickness >= 128 && extent >= requiredExtent ? .full : .compact
            return
        }
        let layout = LayoutComposer.compose(width: full.width, height: full.height, pinnedCount: pinnedCount,
                expanded: expanded, settings: settings, content: content, voiceEnabled: voice, trayEnabled: tray,
                referenceHeight: full.height, voiceCompact: voiceCompact, trayRows: trayRows, trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows, fileFeedbackHeight: fileFeedbackHeight,
                lyricsHeight: lyricsHeight, notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight, voiceMinimumHeight: voiceMinimumHeight, toolOrder: toolOrder,
                edge: selectedEdge, spaceCount: spaceCount,
                displayAspectRatio: displayAspectRatio ?? screen.frame.width / max(1, screen.frame.height), usage: usage)
        let domainExtent = horizontal ? layout.contentWidth : layout.contentHeight
        let extent = min(maximum, max(PanelSizeMetrics.minimumSide, domainExtent))
        guard let rect = settings.panel(on: screen, fallbackEdge: edge,
            heightFraction: maximum > 0 ? extent / maximum : 1, floating: floating) else { return nil }
        frame = rect
        railReferenceFrame = rect
        surfaceLayout = layout
        form = settings.sizeForm(width: rect.width, height: rect.height, content: content, voice: voice, tray: tray,
                referenceHeight: full.height, voiceCompact: voiceCompact, trayRows: trayRows, trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows, fileFeedbackHeight: fileFeedbackHeight,
                lyricsHeight: lyricsHeight, notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight, voiceMinimumHeight: voiceMinimumHeight,
                toolOrder: toolOrder, pinnedCount: pinnedCount,
                edge: selectedEdge, spaceCount: spaceCount,
                displayAspectRatio: displayAspectRatio ?? screen.frame.width / max(1, screen.frame.height), usage: usage)
    }
}
