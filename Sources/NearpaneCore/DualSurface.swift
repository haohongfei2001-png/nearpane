import Foundation
import Observation

/// Transient selection for the one visible domain workspace. Module runtimes and
/// their data remain owned by ModuleRegistry and their adapters.
@Observable @MainActor
public final class DualSurfaceSelection {
    public private(set) var activeModuleID: String?
    public private(set) var manuallySelected = false
    public private(set) var manualIntentRevision: UInt64 = 0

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

    public init(activeModuleID: String? = nil) {
        self.activeModuleID = activeModuleID
    }

    /// A direct repeat closes the current domain; another button replaces it.
    public func toggle(_ moduleID: String) {
        if activeModuleID == moduleID { closeDomain() }
        else { selectManually(moduleID) }
    }

    public func selectManually(_ moduleID: String) {
        manualIntentRevision &+= 1
        // New rail selections supersede the suspended board, even when
        // the newly selected board is closed before expanding the rail.
        suspendedDomain = nil
        activeModuleID = moduleID
        manuallySelected = true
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
    public func presentAutomatically(_ moduleID: String,
                                     interactionInProgress: Bool = false,
                                     preservingIntent revision: UInt64? = nil) -> Bool {
        guard !prefersColumn, !interactionInProgress,
              revision == nil || revision == manualIntentRevision else { return false }
        guard !manuallySelected || activeModuleID == moduleID else { return false }
        if manuallySelected, activeModuleID == moduleID { return true }
        activeModuleID = moduleID
        manuallySelected = false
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


    /// A removed or disabled module cannot leave a stale selected domain behind.
    /// Presentation filtering never changes module lifecycle or saved preferences.
    public func reconcile(availableModuleIDs: Set<String>) {
        if let lastSelection, !availableModuleIDs.contains(lastSelection) { suspendedDomain = nil }
        if let activeModuleID, !availableModuleIDs.contains(activeModuleID) { closeDomain() }
    }
}

/// An enabled tool belongs either to this scrolling selector or to the status menu.
public enum DualSurfacePolicy {
    /// A host-owned workspace outside the module registry.
    public static let dot = "dot-shortcut"

    /// Playing music is eligible content, never a selector or a saved shortcut.
    public static func hasButton(_ id: String) -> Bool {
        id != BuiltinCatalog.lyrics && id != BuiltinCatalog.files && id != BuiltinCatalog.spaceManagement
    }
    public static func buttons(_ preferences: [ModulePreference], content: PanelContent = .full,
                               fullscreen: Bool = false) -> [ModulePreference] {
        enabled(preferences, content: content, fullscreen: fullscreen).filter { hasButton($0.id) && !$0.inStatusMenu }
    }
    public static let boardGap = 8.0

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

}

/// One composition shared by the ordinary and fullscreen hosts and the SwiftUI
/// surface. Inputs describe the available screen space, not the previous fitted
/// window; a newly selected domain can therefore grow from a buttons-only state.
public struct DualSurfaceLayout: Equatable, Sendable {
    public let column: SurfaceEdge?
    public let workspaceViewport: SurfaceRect?
    public let buttonBoard: SurfaceRect?
    /// Viewport length is independent of how many entries belong to the board.
    public let compactButtonExtent: Double
    public let showsDotShortcut: Bool
    public let centeredCaptureOffset: Double
    public let activeModuleID: String?
    public let content: SurfaceLayout
    public let width: Double
    public let height: Double
    public let baseWidth: Double
    public let baseHeight: Double

    public init(width: Double, height: Double, settings: DisplaySettings = .init(),
                content: PanelContent = .full, enabledModuleIDs: [String],
                buttonCount: Int, activeModuleID: String?, showsDotShortcut: Bool = false,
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
        var seen = Set<String>()
        let enabled = enabledModuleIDs.filter {
            DualSurfacePolicy.allows($0, content: content) && seen.insert($0).inserted
        }
        // Playback is an automatic workspace, independent of selector entries.
        let playing = activeModuleID == BuiltinCatalog.lyrics && lyricsHeight.isFinite && lyricsHeight > 0
            && DualSurfacePolicy.allows(BuiltinCatalog.lyrics, content: content)
        let dot = activeModuleID == DualSurfacePolicy.dot && [.full, .toolsOnly, .compact].contains(content)
        let selected = activeModuleID.flatMap { enabled.contains($0) || playing || dot ? $0 : nil }
        let active = viewport?.workspaceSuppressed == true ? nil : selected
        self.activeModuleID = active
        self.showsDotShortcut = showsDotShortcut
        let modes = captureSessionActive && selected == BuiltinCatalog.screenshots
        let hasKeys = modes || (buttonCount > 0 && enabled.contains(where: DualSurfacePolicy.hasButton)) || showsDotShortcut
        let vertical = column != nil || horizontal
        let strip = hasKeys ? WorkbenchVisualPolicy.keyStripThickness : 0
        let gap = hasKeys && active != nil ? DualSurfacePolicy.boardGap : 0
        let railManual = viewport?.fittedHorizontalHeight ?? (horizontal ? (settings.measures[.panelHeight] == nil ? nil : h) : settings.notebookHeight)
        let length = vertical
            ? WorkbenchButtonGrid.railLength(available: h, manual: railManual)
            : WorkbenchButtonGrid.snapped(w, minimum: WorkbenchButtonGrid.minimumWidth)
        let keyWidth = hasKeys ? (vertical ? strip : length) : 0
        let keyHeight = hasKeys ? (vertical ? length : strip) : 0
        let panelWidth = active == nil ? 0 : !vertical ? length : horizontal
            ? max(0, min(w - strip - gap, WorkbenchVisualPolicy.continuousWidth(in: w, settings: settings))) : w
        let panelHeight = active == nil ? 0 : vertical ? length
            : min(settings.preferredNotebookHeight, max(0, h - strip - gap))
        let span = vertical ? keyWidth + gap + panelWidth : max(keyWidth, panelWidth)
        let extent = vertical ? max(keyHeight, panelHeight) : keyHeight + gap + panelHeight
        let right = column == .right
        let board = hasKeys ? SurfaceRect(x: right ? span - keyWidth : 0, y: 0,
                                         width: keyWidth, height: keyHeight) : nil
        let panel = SurfaceRect(x: vertical && !right ? keyWidth + gap : 0,
                                y: vertical ? 0 : keyHeight + gap, width: panelWidth, height: panelHeight)
        self.buttonBoard = board
        self.workspaceViewport = active == nil ? nil : panel
        self.compactButtonExtent = vertical ? keyHeight : keyWidth
        self.centeredCaptureOffset = 0
        self.baseWidth = span
        self.width = span
        self.height = extent
        self.baseHeight = extent
        self.content = .presentation(active, frame: panel, board: board,
            width: span, height: extent, horizontal: horizontal, aspectRatio: displayAspectRatio)
    }
}
