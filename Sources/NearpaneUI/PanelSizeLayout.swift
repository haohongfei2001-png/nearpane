import NearpaneCore

/// The panel follows its actual content along the selected edge. Thickness and
/// persistent desktop reservation stay unchanged when modules stow or disappear.
struct PanelSizeLayout {
    let frame: SurfaceRect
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
          buttonBoardExpanded: Bool = false, captureSessionActive: Bool = false, usesDualSurface: Bool = false) {
        guard let full = settings.panel(on: screen, fallbackEdge: edge) else { return nil }
        referenceHeight = full.height
        referenceWidth = full.width
        let selectedEdge = settings.edge ?? edge
        let horizontal = selectedEdge.isHorizontal
        let maximum = horizontal ? full.width : full.height
        if usesDualSurface {
            let composition = DualSurfaceLayout(width: full.width, height: full.height,
                settings: settings, content: content, enabledModuleIDs: toolOrder,
                favoriteButtonCount: favoriteButtonCount, activeModuleID: activeModuleID,
                overflowExpanded: buttonBoardExpanded, captureSessionActive: captureSessionActive,
                voiceCompact: voiceCompact, trayRows: trayRows, trayImageCount: trayImageCount,
                trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows,
                fileFeedbackHeight: fileFeedbackHeight, lyricsHeight: lyricsHeight,
                notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight,
                voiceMinimumHeight: voiceMinimumHeight, edge: selectedEdge, spaceCount: spaceCount,
                displayAspectRatio: displayAspectRatio ?? screen.frame.width / max(1, screen.frame.height))
            guard composition.buttonBoard != nil else { return nil }
            let extent = horizontal ? composition.width : composition.height
            guard let rect = settings.panel(on: screen, fallbackEdge: edge,
                heightFraction: maximum > 0 ? extent / maximum : 1, floating: floating) else { return nil }
            frame = rect
            surfaceLayout = composition.content
            let thickness = horizontal ? rect.height : rect.width
            form = thickness >= (horizontal ? 128 : 188) && extent >= 68 ? .full : .compact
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
        surfaceLayout = layout
        form = settings.sizeForm(width: rect.width, height: rect.height, content: content, voice: voice, tray: tray,
                referenceHeight: full.height, voiceCompact: voiceCompact, trayRows: trayRows, trayFeedbackHeight: trayFeedbackHeight, fileRows: fileRows, fileFeedbackHeight: fileFeedbackHeight,
                lyricsHeight: lyricsHeight, notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight, voiceMinimumHeight: voiceMinimumHeight,
                toolOrder: toolOrder, pinnedCount: pinnedCount,
                edge: selectedEdge, spaceCount: spaceCount,
                displayAspectRatio: displayAspectRatio ?? screen.frame.width / max(1, screen.frame.height))
    }
}
