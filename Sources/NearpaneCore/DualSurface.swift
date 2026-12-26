import Foundation
import Observation

/// Transient selection for the one visible domain workspace. Module runtimes and
/// their data remain owned by ModuleRegistry and their adapters.
@Observable @MainActor
public final class DualSurfaceSelection {
    public private(set) var activeModuleID: String?
    public private(set) var overflowExpanded = false
    public private(set) var manuallySelected = false
    public private(set) var manualIntentRevision: UInt64 = 0
    private var manuallyExpandedOverflow = false

    public private(set) var prefersColumn = false
    public var lastSelection: String? { suspendedDomain?.id }
    private var suspendedDomain: (id: String, manual: Bool)?

    /// Minimization is a presentation preference, not a module lifecycle event.
    public func setMinimized(_ minimized: Bool, restore: Bool = true) {
        guard prefersColumn != minimized else { return }
        prefersColumn = minimized
        if minimized {
            // Suspending a board does not change how it was selected.
            let suspended = activeModuleID.map { (id: $0, manual: manuallySelected) }
            closeDomain()
            collapseOverflow()
            suspendedDomain = suspended
        } else {
            manualIntentRevision &+= 1
            if restore, activeModuleID == nil, let suspendedDomain {
                activeModuleID = suspendedDomain.id
                manuallySelected = suspendedDomain.manual
            }
            suspendedDomain = nil
        }
    }

    public init(activeModuleID: String? = nil, overflowExpanded: Bool = false) {
        self.activeModuleID = activeModuleID
        self.overflowExpanded = overflowExpanded
    }

    /// A direct repeat closes the current domain; another button replaces it.
    public func toggle(_ moduleID: String, favoriteIDs: Set<String>) {
        if activeModuleID == moduleID { closeDomain() }
        else { selectManually(moduleID, favoriteIDs: favoriteIDs) }
    }

    public func selectManually(_ moduleID: String, favoriteIDs: Set<String>) {
        manualIntentRevision &+= 1
        // New rail selections supersede the suspended board, even when
        // the newly selected board is closed before expanding the rail.
        suspendedDomain = nil
        activeModuleID = moduleID
        manuallySelected = true
        if DualSurfacePolicy.hasButton(moduleID), !favoriteIDs.contains(moduleID) { overflowExpanded = true }
    }

    /// Using the already visible workspace adopts its presentation without
    /// toggling it or changing the button board. Stale input cannot adopt a new
    /// domain after the original workspace has been replaced or removed.
    public func adoptCurrentDomain(_ moduleID: String) {
        guard activeModuleID == moduleID, !manuallySelected else { return }
        manualIntentRevision &+= 1
        manuallySelected = true
    }

    /// Automatic arrivals may replace another automatic presentation, but never
    /// interrupt a domain the user has explicitly selected.
    @discardableResult
    public func presentAutomatically(_ moduleID: String, favoriteIDs: Set<String>,
                                     interactionInProgress: Bool = false,
                                     preservingIntent revision: UInt64? = nil) -> Bool {
        guard !prefersColumn, !interactionInProgress, !manuallyExpandedOverflow,
              revision == nil || revision == manualIntentRevision else { return false }
        guard !manuallySelected || activeModuleID == moduleID else { return false }
        if manuallySelected, activeModuleID == moduleID { return true }
        activeModuleID = moduleID
        manuallySelected = false
        if DualSurfacePolicy.hasButton(moduleID), !favoriteIDs.contains(moduleID) { overflowExpanded = true }
        return true
    }

    public func closeDomain() {
        manualIntentRevision &+= 1
        suspendedDomain = nil
        activeModuleID = nil
        manuallySelected = false
    }
    /// End an automatic arrival without reopening it from the rail later.
    /// A board that the user chose or began using is unaffected.
    public func endAutomaticPresentation(_ moduleID: String) {
        if suspendedDomain?.id == moduleID, suspendedDomain?.manual == false {
            suspendedDomain = nil
        }
        if activeModuleID == moduleID, !manuallySelected { closeDomain() }
    }

    public func toggleOverflow() {
        manualIntentRevision &+= 1
        overflowExpanded.toggle()
        manuallyExpandedOverflow = overflowExpanded
    }
    public func collapseOverflow() { overflowExpanded = false; manuallyExpandedOverflow = false }

    /// A removed or disabled module cannot leave a stale selected domain behind.
    /// Presentation filtering never changes module lifecycle or saved preferences.
    public func reconcile(availableModuleIDs: Set<String>) {
        if let lastSelection, !availableModuleIDs.contains(lastSelection) { suspendedDomain = nil }
        if let activeModuleID, !availableModuleIDs.contains(activeModuleID) { closeDomain() }
        if availableModuleIDs.count <= DualSurfacePolicy.directEntryLimit { collapseOverflow() }
    }
}

/// Up to five available domains fit the same board as four favorites and More.
/// Larger sets retain the user's saved shortcuts and an expanded button board.
public enum DualSurfacePolicy {
    /// A host-owned workspace. It does not consume a registry favorite.
    public static let dot = "dot-shortcut"
    public static let directEntryLimit = 5

    /// Playing music is eligible content, never a selector or a saved shortcut.
    /// Retain old pin metadata on disk without spending an interaction slot on it.
    public static func hasButton(_ id: String) -> Bool {
        id != BuiltinCatalog.lyrics && id != BuiltinCatalog.files && id != BuiltinCatalog.spaceManagement
    }
    public static func buttons(_ preferences: [ModulePreference], content: PanelContent = .full,
                               fullscreen: Bool = false) -> [ModulePreference] {
        enabled(preferences, content: content, fullscreen: fullscreen).filter { hasButton($0.id) }
    }
    public static let favoriteLimit = 4
    public static let boardGap = 8.0

    /// The visible compact entries, not a rewrite of the saved pin preference.
    /// Apply surface eligibility first so a fullscreen or secondary surface does
    /// not hide a directly reachable domain just because another surface has more.
    public static func favorites(_ preferences: [ModulePreference], content: PanelContent = .full,
                                 fullscreen: Bool = false) -> [ModulePreference] {
        let available = buttons(preferences, content: content, fullscreen: fullscreen)
        if available.count <= directEntryLimit { return available }
        return Array(available.filter(\.pinned).prefix(favoriteLimit))
    }

    /// Keep the current domain directly identifiable and closable when it is not
    /// one of the saved shortcuts. This is a transient button, not a new favorite.
    public static func activeOverflowModuleID(_ preferences: [ModulePreference], activeModuleID: String?) -> String? {
        guard let activeModuleID, hasButton(activeModuleID),
              preferences.contains(where: { $0.id == activeModuleID && $0.enabled }),
              !favorites(preferences).contains(where: { $0.id == activeModuleID }) else { return nil }
        return activeModuleID
    }

    public static func enabled(_ preferences: [ModulePreference], content: PanelContent = .full,
                               fullscreen: Bool = false) -> [ModulePreference] {
        preferences.filter { $0.enabled && allows($0.id, content: content, fullscreen: fullscreen) }
    }

    public static func allows(_ moduleID: String, content: PanelContent, fullscreen: Bool = false) -> Bool {
        // Legacy profiles can retain this ID for rollback. Never let it
        // reappear as an unknown sample adapter in a restored workspace.
        if moduleID == BuiltinCatalog.files || moduleID == BuiltinCatalog.spaceManagement { return false }
        if fullscreen && moduleID == BuiltinCatalog.desktop { return false }
        switch content {
        case .full: return true
        case .compact: return moduleID == BuiltinCatalog.voice || moduleID == BuiltinCatalog.screenshots
        case .toolsOnly: return moduleID != BuiltinCatalog.desktop
        case .voiceOnly: return moduleID == BuiltinCatalog.voice
        case .trayOnly: return moduleID == BuiltinCatalog.screenshots
        case .spacesOnly: return moduleID == BuiltinCatalog.desktop
        case .hidden: return false
        }
    }

    /// Before the button board existed every module defaulted to pinned. Migrate
    /// that overfull list once to the first four enabled choices. Disabled choices
    /// fill only remaining places; subsequent unpinning never reveals a fifth one.
    /// Existing choices that already fit are preserved, including disabled ones.
    public static func normalizedFavorites(_ preferences: [ModulePreference]) -> [ModulePreference] {
        let pinned = preferences.filter { $0.pinned && hasButton($0.id) }
        guard pinned.count > favoriteLimit else { return preferences }
        let ordered = pinned.filter(\.enabled) + pinned.filter { !$0.enabled }
        let retained = Set(ordered.prefix(favoriteLimit).map(\.id))
        return preferences.map { preference in
            var next = preference
            next.pinned = preference.pinned && (!hasButton(preference.id) || retained.contains(preference.id))
            return next
        }
    }

    /// The common 240 pt board takes four full 56 pt keys with 2 pt gaps
    /// and 5 pt margins. No icon or target shrinks at this breakpoint.
    public static func buttonBoardTracks(horizontal: Bool, thickness: Double? = nil) -> Int {
        guard let thickness else { return horizontal ? 2 : 3 }
        let maximum = horizontal ? 2 : directEntryLimit
        guard thickness.isFinite else { return 1 }
        if !horizontal && thickness >= 240 && thickness < 248 { return 4 }
        let fitting = floor((max(0, thickness) - 12 + 4) / 60)
        return max(1, Int(min(Double(maximum), max(0, fitting))))
    }

    /// Keep visual rows in the user's order on every edge. On the top and
    /// bottom edges the thickness limits rows rather than columns.
    public static func buttonBoardColumns(count: Int, horizontal: Bool, thickness: Double) -> Int {
        let tracks = buttonBoardTracks(horizontal: horizontal, thickness: thickness)
        let total = max(1, count)
        if !horizontal && total == 5 {
            if tracks >= 5 { return 5 }
            return min(3, tracks)
        }
        return horizontal ? (total - 1) / tracks + 1 : min(total, tracks)
    }

    public static func buttonBoardExtent(itemCount: Int, horizontal: Bool, showsOverflow: Bool = true,
                                         thickness: Double? = nil) -> Double {
        let count = max(0, itemCount) + (showsOverflow ? 1 : 0)
        guard count > 0 else { return 0 }
        let tracks = buttonBoardTracks(horizontal: horizontal, thickness: thickness)
        if WorkbenchButtonGrid.isRail(horizontal: horizontal, thickness: thickness) {
            return WorkbenchButtonGrid.railHeight(count)
        }
        let cells = Int(ceil(Double(count) / Double(tracks)))
        return Double(cells) * 56 + Double(max(0, cells - 1)) * 4 + 12
    }
}

/// One composition shared by the ordinary and fullscreen hosts and the SwiftUI
/// surface. Inputs describe the available screen space, not the previous fitted
/// window; a newly selected domain can therefore grow from a buttons-only state.
public struct DualSurfaceLayout: Equatable, Sendable {
    public let column: SurfaceEdge?
    public let workspaceViewport: SurfaceRect?
    public let buttonBoard: SurfaceRect?
    /// Length of the persistent selector alone. A temporary active shortcut,
    /// capture control or expanded workspace does not move its screen anchor.
    public let compactButtonExtent: Double
    public let showsDotShortcut: Bool
    /// AppKit y adjustment for a centre-anchored column changing from two
    /// idle keys to three capture keys. The idle rail stays two keys tall.
    public let centeredCaptureOffset: Double
    public let overflowBoard: SurfaceRect?
    public let activeModuleID: String?
    public let content: SurfaceLayout
    public let width: Double
    public let height: Double
    /// Size with the overflow cover closed, used to keep the same screen origin
    /// while the same native window grows to contain that cover.
    public let baseWidth: Double
    public let baseHeight: Double

    public init(width: Double, height: Double, settings: DisplaySettings = .init(),
                content: PanelContent = .full, enabledModuleIDs: [String],
                favoriteButtonCount: Int, activeModuleID: String?, overflowExpanded: Bool = false,
                showsActiveOverflowButton: Bool = false, showsDotShortcut: Bool = false,
                captureSessionActive: Bool = false, captureButtonIndex: Int? = nil,
                voiceCompact: Bool = false, trayRows: Int = 0, trayImageCount: Int = 0,
                trayHasHistory: Bool = false, trayFeedbackHeight: Double = 0,
                fileRows: Int = 0, fileFeedbackHeight: Double = 0, lyricsHeight: Double = 0,
                notesHeight: Double = 128, notesMinimumHeight: Double = 80,
                voiceMinimumHeight: Double = 80,
                captureControlsHeight: Double = WorkbenchVisualPolicy.captureControlsHeight,
                edge: SurfaceEdge? = nil, spaceCount: Int = 1,
                displayAspectRatio: Double = 16.0 / 9.0, viewport: WorkbenchViewport? = nil) {
        let w = viewport?.width ?? (width.isFinite ? max(0, width) : 0)
        let h = viewport?.height ?? (height.isFinite ? max(0, height) : 0)
        let column = viewport?.column
        self.column = column
        let selectedEdge = column ?? edge ?? settings.edge ?? .right
        let horizontal = selectedEdge.isHorizontal
        let available = horizontal ? w : h
        let thickness = horizontal ? h : w
        var seen = Set<String>()
        let enabled = enabledModuleIDs.filter {
            DualSurfacePolicy.allows($0, content: content) && seen.insert($0).inserted
        }
        // Playback is an automatic workspace, independent of selector entries.
        let playing = activeModuleID == BuiltinCatalog.lyrics && lyricsHeight.isFinite && lyricsHeight > 0
            && DualSurfacePolicy.allows(BuiltinCatalog.lyrics, content: content)
        let dot = showsDotShortcut && activeModuleID == DualSurfacePolicy.dot
            && [.full, .toolsOnly, .compact].contains(content)
        let selected = activeModuleID.flatMap { enabled.contains($0) || playing || dot ? $0 : nil }
        let active = viewport?.workspaceSuppressed == true ? nil : selected
        self.activeModuleID = active
        let favoriteCount = enabled.count <= DualSurfacePolicy.directEntryLimit ? enabled.count
            : min(DualSurfacePolicy.favoriteLimit, max(0, min(enabled.count, favoriteButtonCount)))
        let showsOverflow = enabled.count > favoriteCount
        let currentButtonCount = showsActiveOverflowButton && selected != nil && showsOverflow ? 1 : 0
        let showsCancel = viewport == nil && captureSessionActive && active != BuiltinCatalog.screenshots
        let modes = viewport != nil && captureSessionActive && selected == BuiltinCatalog.screenshots
        let camera = captureButtonIndex ?? (currentButtonCount > 0 ? favoriteCount : enabled.firstIndex(of: BuiltinCatalog.screenshots))
        let boardThickness = column == nil ? thickness : WorkbenchViewport.columnWidth
        // The optional dot key has its own slot regardless of selection.
        self.showsDotShortcut = showsDotShortcut
        let persistentCount = favoriteCount + (showsDotShortcut ? 1 : 0)
        let count = persistentCount + currentButtonCount + (showsOverflow ? 1 : 0) + (showsCancel ? 1 : 0)
        // Live surfaces reserve geometry once, before any module measures its content.
        // A dock on the top or bottom puts the same strip beside the workspace.
        if let viewport {
            let rail = column != nil
            let length = horizontal ? WorkbenchVisualPolicy.width(in: w, settings: settings) : w
            let axis = rail ? viewport.selectorLength : nil
            let manual: Double?
            if let dock = viewport.fittedHorizontalHeight {
                manual = settings.measures[.panelHeight] == nil ? nil : dock
            } else {
                manual = settings.notebookHeight
            }
            let railHeight = rail ? WorkbenchButtonGrid.railLength(available: h, manual: manual) : nil
            func strip(_ count: Int, camera: Int? = nil) -> WorkbenchButtonGrid {
                WorkbenchButtonGrid(count: count, horizontal: false, thickness: length,
                                    captureIndex: camera, transposedLength: axis, railViewportHeight: railHeight,
                                    reservesCamera: enabled.contains(BuiltinCatalog.screenshots))
            }
            let keys = strip(count, camera: modes ? camera : nil)
            let menu = strip(overflowExpanded && showsOverflow ? enabled.count + 1 : 0,
                             camera: modes ? enabled.firstIndex(of: BuiltinCatalog.screenshots) : nil)
            let hasKeys = keys.height > 0
            let keyWidth = rail ? keys.width : (hasKeys ? length : 0)
            let keyHeight = hasKeys ? (railHeight ?? keys.height) : 0
            let sideBySide = rail || horizontal
            let gap = hasKeys && active != nil ? DualSurfacePolicy.boardGap : 0
            let availableHeight = sideBySide ? h : max(0, h - keyHeight - gap)
            // Rotating just the selector into a column does not change the
            // dock's saved height or the current ordinary-window allowance.
            let requestedHeight = viewport.fittedHorizontalHeight ?? settings.preferredNotebookHeight
            let panelHeight = active == nil ? 0 : (hasKeys && rail ? keyHeight : min(requestedHeight, availableHeight))
            let panelWidth = active == nil ? 0 : length
            let bodyHeight = sideBySide ? max(keyHeight, panelHeight) : keyHeight + gap + panelHeight
            let bodyWidth = sideBySide ? keyWidth + gap + panelWidth : max(keyWidth, panelWidth)
            let menuWidth = rail ? menu.width : (menu.height > 0 ? length : 0)
            let menuHeight = menu.height > 0 ? (railHeight ?? menu.height) : 0
            let extent = max(bodyHeight, menuHeight)
            let span = max(bodyWidth, menuWidth)
            let anchor = edge == .bottom ? PanelAnchor.bottom : edge == .top ? .top : settings.anchor
            func offset(_ height: Double) -> Double {
                let slack = max(0, min(h, extent) - height)
                return anchor == .bottom ? slack : anchor == .center ? slack / 2 : 0
            }
            let keyX = column == .right ? span - keyWidth : 0
            let panelX = column == .right ? keyX - panelWidth - gap : sideBySide ? keyWidth + gap : 0
            let board = hasKeys ? SurfaceRect(x: keyX, y: sideBySide ? offset(keyHeight) : 0,
                width: keyWidth, height: min(h, keyHeight)) : nil
            let cover = menu.height > 0 ? SurfaceRect(x: column == .right ? span - menuWidth : 0,
                y: sideBySide ? offset(menuHeight) : 0, width: menuWidth, height: min(h, menuHeight)) : nil
            let panel = SurfaceRect(x: panelX, y: sideBySide ? offset(panelHeight) : keyHeight + gap,
                                    width: panelWidth, height: panelHeight)
            self.buttonBoard = board
            self.overflowBoard = cover
            self.workspaceViewport = active == nil ? nil : panel
            self.compactButtonExtent = horizontal ? keyWidth : rail ? keyHeight : strip(persistentCount + (showsOverflow ? 1 : 0)).height
            self.centeredCaptureOffset = 0
            self.baseWidth = horizontal ? min(w, bodyWidth) : bodyWidth
            self.width = horizontal ? min(w, span) : span
            self.height = min(h, extent)
            self.baseHeight = min(h, bodyHeight)
            self.content = .presentation(active, frame: panel, board: board, cover: cover,
                width: span, height: min(h, extent), horizontal: horizontal, aspectRatio: displayAspectRatio)
            return
        }
        let keys = WorkbenchButtonGrid(count: count, horizontal: horizontal, thickness: boardThickness)
        centeredCaptureOffset = 0
        let buttonExtent = horizontal ? keys.width : keys.height
        compactButtonExtent = DualSurfacePolicy.buttonBoardExtent(itemCount: persistentCount,
            horizontal: horizontal, showsOverflow: showsOverflow, thickness: boardThickness)
        let menu = WorkbenchButtonGrid(
            count: overflowExpanded && showsOverflow ? enabled.count + 1 + (viewport == nil && captureSessionActive ? 1 : 0) : 0,
            horizontal: horizontal, thickness: boardThickness,
            captureIndex: modes ? enabled.firstIndex(of: BuiltinCatalog.screenshots) : nil)
        let overflowExtent = horizontal ? menu.width : menu.height
        let offset = buttonExtent + (active == nil || buttonExtent == 0 ? 0 : DualSurfacePolicy.boardGap)
        let domainAvailable = column != nil ? h : max(0, available - offset)
        // With the camera in the selector, even an empty warehouse has a real
        // image-sized footprint. The first arrival doesn't move the controls.
        let minimumImages = trayHasHistory || (viewport != nil && active == BuiltinCatalog.screenshots) ? 1 : 0
        let imageCount = max(trayImageCount, minimumImages)
        let imageRows = max(trayRows, minimumImages)
        var base = LayoutComposer.compose(width: horizontal ? domainAvailable : thickness,
            height: horizontal ? thickness : domainAvailable,
            pinnedCount: 0, expanded: false, settings: settings,
            content: active == BuiltinCatalog.desktop ? .spacesOnly : .toolsOnly,
            voiceEnabled: active == BuiltinCatalog.voice, trayEnabled: active == BuiltinCatalog.screenshots,
            referenceHeight: h, voiceCompact: voiceCompact,
            trayRows: imageRows, trayFeedbackHeight: trayFeedbackHeight,
            fileRows: fileRows, fileFeedbackHeight: fileFeedbackHeight,
            lyricsHeight: active == BuiltinCatalog.lyrics ? max(104, lyricsHeight.isFinite ? lyricsHeight : 0) : 0,
            notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight,
            voiceMinimumHeight: voiceMinimumHeight,
            voiceReadingHeight: WorkbenchVisualPolicy.panelHeight,
            captureControlsHeight: viewport == nil && active == BuiltinCatalog.screenshots ? captureControlsHeight : 0,
            trayImageCount: imageCount, toolOrder: active.map { [$0] } ?? [],
            edge: selectedEdge, spaceCount: active == BuiltinCatalog.desktop ? max(1, spaceCount) : 0,
            displayAspectRatio: displayAspectRatio)
        if let active, !BuiltinCatalog.sidebarTools.contains(active), active != BuiltinCatalog.desktop {
            // Registered sample adapters still have a directly usable domain;
            // enabling the button board does not turn them into blank entries.
            let frame = horizontal ? SurfaceRect(width: min(domainAvailable, WorkbenchVisualPolicy.panelWidth), height: thickness)
                : SurfaceRect(width: thickness, height: min(domainAvailable, settings.preferredNotebookHeight))
            base = base.withAdditionalTool(active, frame: frame)
                .withContentExtent(width: frame.width, height: frame.height)
        }
        self.workspaceViewport = nil
        let domainExtent = active == nil ? 0 : (horizontal ? base.contentWidth : base.contentHeight)
        let baseExtent = max(buttonExtent, offset + domainExtent)
        let naturalExtent = max(baseExtent, overflowExtent)
        let fittedBaseExtent = min(available, baseExtent)
        let fittedExtent = min(available, naturalExtent)
        let board: SurfaceRect? = buttonExtent > 0 ? (horizontal
            ? .init(width: buttonExtent, height: thickness)
            : .init(width: thickness, height: buttonExtent)) : nil
        let overflow: SurfaceRect? = overflowExtent > 0 ? (horizontal
            ? .init(width: overflowExtent, height: thickness)
            : .init(width: thickness, height: overflowExtent)) : nil
        self.buttonBoard = board
        self.overflowBoard = overflow
        let empty = enabled.isEmpty && !showsDotShortcut && active == nil
        self.width = empty ? 0 : (horizontal ? fittedExtent : thickness)
        self.height = empty ? 0 : (horizontal ? thickness : fittedExtent)
        self.baseWidth = empty ? 0 : (horizontal ? fittedBaseExtent : thickness)
        self.baseHeight = empty ? 0 : (horizontal ? thickness : fittedBaseExtent)
        self.content = base.translated(x: horizontal ? offset : 0, y: horizontal ? 0 : offset)
            .withContentExtent(width: empty ? 0 : (horizontal ? naturalExtent : thickness),
                               height: empty ? 0 : (horizontal ? thickness : naturalExtent))
            .withButtonBoards(buttonBoard: board, overflowBoard: overflow)
    }
}
