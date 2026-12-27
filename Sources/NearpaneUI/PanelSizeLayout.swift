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
          buttonCount: Int = 0, enabledButtonCount: Int = 0,
          captureSessionActive: Bool = false, usesDualSurface: Bool = false) {
        guard let full = settings.panel(on: screen, fallbackEdge: edge) else { return nil }
        referenceHeight = full.height
        referenceWidth = full.width
        let selectedEdge = settings.edge ?? edge
        let horizontal = selectedEdge.isHorizontal
        let maximum = horizontal ? full.width : full.height
        if usesDualSurface {
            let composition = DualSurfaceLayout(width: full.width, height: full.height,
                settings: settings, content: content, enabledModuleIDs: toolOrder,
                buttonCount: buttonCount, activeModuleID: activeModuleID,
                captureSessionActive: captureSessionActive,
                voiceCompact: voiceCompact, trayRows: trayRows, trayImageCount: trayImageCount,
                trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows,
                fileFeedbackHeight: fileFeedbackHeight, lyricsHeight: lyricsHeight,
                notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight,
                voiceMinimumHeight: voiceMinimumHeight, edge: selectedEdge, spaceCount: spaceCount,
                displayAspectRatio: displayAspectRatio ?? screen.frame.width / max(1, screen.frame.height))
            guard composition.buttonBoard != nil || composition.activeModuleID != nil else { return nil }
            let extent = horizontal ? composition.width : composition.height
            guard var rect = settings.panel(on: screen, fallbackEdge: edge,
                heightFraction: maximum > 0 ? extent / maximum : 1, floating: floating) else { return nil }
            if horizontal {
                guard let selector = settings.panel(on: screen, fallbackEdge: edge,
                    heightFraction: maximum > 0 ? (composition.buttonBoard?.width ?? extent) / maximum : 1,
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
                railReferenceFrame = rect
            }
            frame = rect
            surfaceLayout = composition.content
            let minimum = horizontal ? WorkbenchButtonGrid.minimumHeight : WorkbenchButtonGrid.minimumWidth
            form = (horizontal ? rect.height : rect.width) >= minimum && maximum >= extent ? .full : .compact
            return
        }
        let layout = LayoutComposer.compose(width: full.width, height: full.height, pinnedCount: pinnedCount,
                expanded: expanded, settings: settings, content: content, voiceEnabled: voice, trayEnabled: tray,
                referenceHeight: full.height, voiceCompact: voiceCompact, trayRows: trayRows, trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows, fileFeedbackHeight: fileFeedbackHeight,
                lyricsHeight: lyricsHeight, notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight, voiceMinimumHeight: voiceMinimumHeight, toolOrder: toolOrder,
                edge: selectedEdge, spaceCount: spaceCount,
                displayAspectRatio: displayAspectRatio ?? screen.frame.width / max(1, screen.frame.height))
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
                displayAspectRatio: displayAspectRatio ?? screen.frame.width / max(1, screen.frame.height))
    }
}
