import AppKit
import SwiftUI
import NearpaneCore

// The linked Corner executor identifies this exact in-process class when checking
// the R4 surface above its normal-level sheet. Window titles are not identities.
@objc(NearpaneR4EdgePanel)
public final class EdgePanel: NSPanel {
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    let cardPointer = SidebarPanelPointer()
    let boardDrag = BoardDragGesture()
    var floatBounds: NSRect? { didSet { if floatBounds != oldValue { floatDrag = nil } } }
    var floatMoved: ((NSPoint) -> Void)?
    fileprivate var draggingFloating: Bool { floatDrag != nil }
    fileprivate func cancelFloatingDrag() { floatDrag = nil }
    private var floatDrag: (origin:NSPoint, pointer:NSPoint)?
    private var contentPress: UInt32?
    fileprivate var inputDidSettle: (() -> Void)?
    fileprivate var hasActiveContentInteraction: Bool {
        if (firstResponder as? NSTextInputClient)?.hasMarkedText() == true { return true }
        return contentPress == PanelResizePointer.currentPress &&
            CGEventSource.buttonState(.combinedSessionState, button: .left)
    }
    fileprivate func cancelContentInteraction() { contentPress = nil }
    public override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let changed = super.makeFirstResponder(responder)
        if changed { inputDidSettle?() }
        return changed
    }
    public override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { contentPress = PanelResizePointer.currentPress }
        if event.type == .leftMouseUp { contentPress = nil }
        defer { inputDidSettle?() }
        if let bounds = floatBounds {
            if event.type == .leftMouseDown, event.modifierFlags.contains(.option) {
                floatDrag = (frame.origin,convertPoint(toScreen:event.locationInWindow)); return
            }
            if let start = floatDrag, event.type == .leftMouseDragged || event.type == .leftMouseUp {
                let p = convertPoint(toScreen:event.locationInWindow)
                let x = min(bounds.maxX-frame.width,max(bounds.minX,start.origin.x+p.x-start.pointer.x))
                let y = min(bounds.maxY-frame.height,max(bounds.minY,start.origin.y+p.y-start.pointer.y))
                setFrameOrigin(.init(x:x,y:y))
                if event.type == .leftMouseUp {
                    floatDrag = nil; floatMoved?(.init(x:frame.minX-bounds.minX,y:frame.minY-bounds.minY))
                }
                return
            }
        }
        if boardDrag.receive(event, in: self) { return }
        if cardPointer.receive(event, in: self) { return }
        if event.type == .leftMouseDown, !isKeyWindow, let content = contentView,
           let text = content.hitTest(content.convert(event.locationInWindow, from: nil)) as? NSTextView,
           text.isEditable {
            makeKey()
            makeFirstResponder(text)
        }
        super.sendEvent(event)
    }
}

private final class SurfaceHostingView: NSHostingView<EdgeSurfaceView> {
    // Button clicks do not become key. An explicitly clicked native text editor can opt in.
    override var needsPanelToBecomeKey: Bool { false }
}

@MainActor
public final class EdgeWindowController: NSWindowController {
    private let host: HostSession
    private let modules: EmbeddedModules?
    private let display = SurfaceDisplay()
    private let independentSelection: DualSurfaceSelection
    var domainSelection: DualSurfaceSelection { display.domainSelection }
    private var presentationAllowed = true
    private(set) var captureSuppressed = false
    private var permissionSettingsSuppressed = false
    func yieldToPermissionSettings(_ yielded: Bool) {
        guard permissionSettingsSuppressed != yielded else { return }
        permissionSettingsSuppressed = yielded
        if yielded { hide() }
    }
    var exposureDidChange: (() -> Void)?
    public private(set) var hasPlacement = false
    public private(set) var placementNeedsRecovery = false
    public var unavailablePlacementDisplayID: String? { placementNeedsRecovery ? placement?.screen.id : nil }
    public private(set) var requestedFrame: NSRect?
    private var placedFrame: NSRect?
    private let surface = NSView()
    private let material = PanelGlassMaterial(frame: .zero)
    private let contentView: SurfaceHostingView
    private var placement: (screen: ScreenGeometry, primary: String, content: PanelContent)?
    private var placementGeneration: UInt64 = 0
    private var presentedContentHeight: Double?
    private var presentedContentWidth: Double?
    private var presentedNotesHeight: Double?
    private var presentedSpaceCount: Int?
    private var contentRefitPending = false
    private var autoCompact = false
    private var lastDomain: String?
    private var appliedDomain: String?
    private var previewThickness: Double?
    private var presentedResizeGeometry: WorkbenchResizeGeometry?
    private var resizeGeometry: WorkbenchResizeGeometry?
    private var resizePresentationFrame: CGRect?
    private var dragGeneration = UUID()
    private let resizeGrip = PanelResizeGrip()
    private let notebookGrip = PanelResizeGrip()
    private var notebookResizeGeneration = UUID()
    private var notebookPreviewDisplay: String?
    private var notebookCommitPending = false
    private var railTravel: CompactRailTravel?
    private var dockedRailOriginY: CGFloat?
    private var railPreview: Double?
    private var railOriginalFrame: CGRect?
    private var railRevision = UUID()
    private var railBinding: [String] = []
    var isResizing: Bool { resizeGrip.dragging || notebookGrip.dragging || railOriginalFrame != nil }
    /// Public desktop reservations follow the last committed native frame,
    /// even when a periodic refresh samples the panel during a resize preview.
    var committedPresentation: (display: String, frame: CGRect)? {
        guard hasPlacement, let placement, let frame = railOriginalFrame ?? resizePresentationFrame ?? window?.frame else { return nil }
        return (placement.screen.id, frame)
    }
    /// A top/bottom rail moves over the desktop. Its travel must never
    /// consume the space between the dock and its current screen position.
    var boundaryPresentation: (display: String, frame: CGRect)? {
        guard var presentation = committedPresentation else { return nil }
        if let dockedRailOriginY { presentation.frame.origin.y = dockedRailOriginY }
        return presentation
    }
    /// The edge strip stays docked. Split windows must additionally clear the
    /// settled rail itself, never the path swept by a drag preview.
    var displacedRailFrame: SurfaceRect? {
        guard let dockedRailOriginY, let frame = committedPresentation?.frame,
              frame.minY != dockedRailOriginY else { return nil }
        return .init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
    }
    var temporaryRailMinimized: Bool? {
        guard hasPlacement, presentationAllowed, display.viewport?.column != nil else { return nil }
        return !temporarilyExpanded
    }
    private var interactionHidden: Bool?
    var nativeStageThumbnailFrames: [CGRect] = []
    var ordinaryWindowThicknessLimit: Double?
    private var appliedOrdinaryWindowThicknessLimit: Double?
    private var appliedStageThumbnailFrames: [CGRect] = []
    private var deferredAutomaticLayout = false
    var placementDidChange: ((String, CGRect) -> Void)?
    var placementDidSettle: (() -> Void)?
    private(set) var temporarilyExpanded = false
    public init(host: HostSession, modules: EmbeddedModules? = nil,
                openManagement: ((String, String?) -> Void)? = nil) {
        self.host = host; self.modules = modules
        // Commands may arrive before the first screen is placed. Keep the
        // display's initial selection as its independent session, and bind
        // the primary host before exposing it to the view or any caller.
        independentSelection = display.domainSelection
        if let modules { display.domainSelection = modules.domainSelection }
        let panel = EdgePanel(contentRect: NSRect(x: 0, y: 0, width: 180, height: 800),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // WindowServer zoom can temporarily extend a full-height edge panel onto a neighboring screen.
        // Keep window geometry fixed; domain controls own their internal animations.
        panel.animationBehavior = .none
        panel.title = ""
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone, .transient, .ignoresCycle]
        // Floating tool boards can join the active app in Stage Manager.
        if #available(macOS 15.0, *) { panel.collectionBehavior.insert(.canJoinAllApplications) }
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerCurve = .continuous
        surface.layer?.masksToBounds = false
        material.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(material)
        let content = SurfaceHostingView(rootView: EdgeSurfaceView(host: host, modules: modules, display: display,
                                                                  openManagement: openManagement))
        contentView = content
        content.sizingOptions = []
        content.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(content)
        NSLayoutConstraint.activate([
            material.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            material.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            material.topAnchor.constraint(equalTo: surface.topAnchor),
            material.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            content.topAnchor.constraint(equalTo: surface.topAnchor),
            content.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
        ])
        panel.contentView = surface
        super.init(window: panel)
        panel.boardDrag.changed = { [weak self] in self?.moveRail(top: $0, ended: $1) }
        panel.boardDrag.cancelled = { [weak self] in
            guard let self else { return }
            railPreview = nil
            railOriginalFrame = nil
            railRevision = UUID()
            let revision = railRevision
            DispatchQueue.main.async { [weak self] in
                guard let self, railRevision == revision, hasPlacement, let placement,
                      window?.isVisible == true else { return }
                place(on: placement.screen, primary: placement.primary, content: placement.content)
            }
        }
        panel.inputDidSettle = { [weak self, weak panel] in
            guard let self, deferredAutomaticLayout, panel?.hasActiveContentInteraction == false else { return }
            scheduleContentRefit()
        }
        surface.addSubview(resizeGrip)
        resizeGrip.changed = { [weak self] value, start, ended in self?.resize(to: value, from: start, ended: ended) }
        resizeGrip.activityChanged = { [weak self] active in
            guard let self else { return }
            resizeGeometry = active ? presentedResizeGeometry : nil
            resizePresentationFrame = active ? window?.frame : nil
            if !active {
                previewThickness = nil
                scheduleContentRefit()
            }
        }
        notebookGrip.isHidden = true
        notebookGrip.changed = { [weak self] value, start, ended in
            self?.resizeNotebook(to: value, from: start, ended: ended)
        }
        notebookGrip.activityChanged = { [weak self] active in
            guard !active, let self else { return }
            // The shared grip reports mouse-up before its final value.
            let generation = notebookResizeGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == notebookResizeGeneration,
                      !notebookCommitPending, !notebookGrip.dragging else { return }
                clearNotebookPreview(refit: true)
            }
        }
        display.boardChanged = { [weak self] in self?.scheduleContentRefit() }
        display.selectionChanged = { [weak self] _ in self?.scheduleContentRefit() }
        display.updateMaterial = { [weak self] layout, notesHeight in
            guard let self, let placement, let size = window?.frame.size else { return }
            if presentedContentHeight != layout.contentHeight || presentedContentWidth != layout.contentWidth
                || presentedNotesHeight != notesHeight || presentedSpaceCount != display.spaceCount {
                presentedContentHeight = layout.contentHeight
                presentedContentWidth = layout.contentWidth
                presentedNotesHeight = notesHeight
                presentedSpaceCount = display.spaceCount
                // A deliberate resize can update the preference while the current
                // viewport is still constrained. Refit using the new request.
                scheduleContentRefit()
            }
            let settings = host.panelPresentationSettings(on: placement.screen.id)
            material.configure(size: window?.frame.size ?? size, layout: layout, settings: settings)
        }
        #if canImport(NearpaneTray)
        modules?.tray.exposureChanged = { [weak self] hidden in
            guard let self, captureSuppressed != hidden else { return }
            captureSuppressed = hidden
            if let exposureDidChange { exposureDidChange() } else { presentIfNeeded() }
        }
        #endif
    }

    private func scheduleContentRefit() {
        guard !contentRefitPending else { return }
        contentRefitPending = true
        // The callback originates inside SwiftUI's layout-change transaction.
        // Mutating the native frame and observed display there can leave AppKit
        // at the preceding tools-only extent. Coalesce a refit after that turn,
        // and read the newest placement if an edge/content change arrived too.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.contentRefitPending = false
            guard let placement = self.placement, self.window != nil else { return }
            // place() updates both the native frame and its final material size.
            self.place(on: placement.screen, primary: placement.primary, content: placement.content)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public func place(screens: [ScreenGeometry]) {
        let usable = MultiDisplayPresentationCoordinator.identifiedScreens(screens)
        guard let screen = usable.first(where: { $0.id == host.configuration.preferredDisplayID }) ?? usable.first else {
            removePlacement(); return
        }
        place(on:screen,primary:screen.id,content:.full)
    }

    func removePlacement() {
        guard placement != nil || window?.isVisible == true else {
            updateInteraction(hidden: true)
            return
        }
        endPlacementInteractions()
        if window?.isVisible == true { window?.orderOut(nil) }
        hasPlacement = false
        placementNeedsRecovery = false
        temporarilyExpanded = false
        placement = nil
        display.content = .hidden
        display.id = nil
    }

    // A held card must not become a click/drop after control returns from the system.
    func cancelWindowDispatchGesture() {
        (window as? EdgePanel)?.cardPointer.cancel()
    }

    private func clearRailGesture() {
        (window as? EdgePanel)?.boardDrag.configure(board: nil, buttons: 0)
        railTravel = nil; railPreview = nil; railOriginalFrame = nil
        railRevision = UUID()
        railBinding = []
    }

    private func moveRail(top: CGFloat, ended: Bool) {
        guard let placement, hasPlacement, let window, let railTravel,
              let fraction = railTravel.fraction(top: top), !captureSuppressed,
              !host.configuration.surfaceHidden else { return }
        if railOriginalFrame == nil { railOriginalFrame = window.frame }
        let revision = UUID()
        railRevision = revision
        railPreview = fraction
        // During a drag only the native origin changes. Avoid recalculating
        // the editor, writing a preference, or moving other windows per pixel.
        let y = railTravel.origin(for: fraction)
        if window.frame.minY != y {
            window.setFrameOrigin(NSPoint(x: window.frame.minX, y: y))
            placedFrame = window.frame
            requestedFrame?.origin.y = y
        }
        guard ended else { return }
        railOriginalFrame = nil
        placementDidSettle?()
        let id = placement.screen.id
        let isColumn = display.viewport?.column != nil
        Task { [weak self, host] in
            _ = await host.updateDisplaySettings(id: id) {
                if isColumn { $0.compactRailFraction = fraction }
                else { $0.dockedBoardFraction = fraction }
            }
            guard let self, railRevision == revision, let current = self.placement, current.screen.id == id else { return }
            railPreview = nil
            place(on: current.screen, primary: current.primary, content: current.content)
        }
    }

    private func cancelPlacementGestures() {
        clearRailGesture()
        placementGeneration += 1
        deferredAutomaticLayout = false
        resizeGrip.cancelDrag()
        notebookGrip.cancelDrag()
        clearNotebookPreview(refit: false)
        previewThickness = nil
        dragGeneration = UUID()
        if let panel = window as? EdgePanel {
            panel.cancelContentInteraction()
            panel.cardPointer.cancel()
            panel.cancelFloatingDrag()
            panel.floatBounds = nil
            panel.floatMoved = nil
        }
        host.cancelWorkspaceGesture()
    }

    private func endPlacementInteractions() {
        cancelPlacementGestures()
        if let panel = window as? EdgePanel, panel.isKeyWindow {
            panel.makeFirstResponder(nil)
            panel.orderOut(nil)
        }
        updateInteraction(hidden: true)
    }

    func presentInSplitView(_ enabled: Bool) {
        guard let window else { return }
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, enabled ? .fullScreenAuxiliary : .fullScreenNone, .transient, .ignoresCycle]
        if #available(macOS 15.0, *) { behavior.insert(.canJoinAllApplications) }
        if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
    }

    func usePointer(_ registry: WorkspacePointerRegistry) { display.pointer = registry }
    func refreshGlass(on id: String?) {
        guard let placement, id == nil || placement.screen.id == id else { return }
        place(on: placement.screen, primary: placement.primary, content: placement.content)
    }
    public func place(on screen: ScreenGeometry, primary: String, content: PanelContent) {
        if let placement, placement.screen != screen || placement.primary != primary {
            let sameDisplay = placement.primary == primary && placement.screen.id == screen.id &&
                placement.screen.frame == screen.frame && placement.screen.backingScale == screen.backingScale &&
                placement.screen.rotationDegrees == screen.rotationDegrees
            if sameDisplay {
                // Dock/menu-bar reflow changes the usable area without hiding
                // this panel. Invalidate old hit geometry without withdrawing
                // its editor, screenshot tray or other live module surfaces.
                cancelPlacementGestures()
            } else {
                endPlacementInteractions()
            }
        }
        let initialSettings = host.panelPresentationSettings(on: screen.id)
        let edge = initialSettings.edge ?? host.configuration.edge
        if display.id != screen.id || display.presentationEdge != edge {
            clearRailGesture()
            notebookGrip.cancelDrag()
            clearNotebookPreview(refit: false)
        }
        var config = host.panelPresentationSettings(on: screen.id)
        let samePlacement = placement?.screen == screen && placement?.primary == primary &&
            placement?.content == content && display.presentationEdge == edge
        if display.id != screen.id || display.presentationEdge != edge {
            autoCompact = false
            previewThickness = nil
            resizeGrip.cancelDrag()
            dragGeneration = UUID()
        }
        display.presentationEdge = edge
        if let previewThickness {
            config.measures[edge.isHorizontal ? .panelHeight : .panelWidth] = .init(previewThickness)
        }
        placement = (screen, primary, content)
        display.id = screen.id; display.primaryID = primary
        display.secondary = screen.id != primary; display.content = content
        let selection = display.secondary ? independentSelection : (modules?.domainSelection ?? independentSelection)
        if display.domainSelection !== selection { display.domainSelection = selection }
        display.displayAspectRatio = screen.frame.width / max(1, screen.frame.height)
        let floating = display.secondary && config.placement == .floating
        presentationAllowed = content != .hidden
        let userMinimized = host.configuration.surfaceMinimized
        if userMinimized && !selection.prefersColumn {
            if window?.isKeyWindow == true { window?.makeFirstResponder(nil) }
            lastDomain = selection.activeModuleID
        }
        selection.setMinimized(userMinimized)
        let source = WorkbenchComposition(host: host, modules: modules, display: display, selection: selection)
        let nextRailBinding = source.selectorIDs + [source.captureActive ? "capture" : "selector",
            userMinimized ? "manual" : "adaptive"]
        if railBinding != nextRailBinding {
            clearRailGesture()
            railBinding = nextRailBinding
        }
        if let railPreview {
            if display.viewport?.column != nil { config.compactRailFraction = railPreview }
            else { config.dockedBoardFraction = railPreview }
        }
        let resizing = resizeGeometry.map {
            WorkbenchResizeGeometry(band: $0.band, viewport: $0.viewport,
                                    thickness: previewThickness ?? $0.thickness, railInset: $0.railInset)
        }
        // Delay automatic space changes during a live content gesture.
        // Explicit selection, edge and topology changes still apply.
        // Resize already has its own fixed viewport and commit-on-release path.
        deferredAutomaticLayout = resizing == nil && samePlacement && source.activeID == appliedDomain &&
            (nativeStageThumbnailFrames != appliedStageThumbnailFrames || ordinaryWindowThicknessLimit != appliedOrdinaryWindowThicknessLimit) &&
            (window as? EdgePanel)?.hasActiveContentInteraction == true
        let obstacles = deferredAutomaticLayout ? appliedStageThumbnailFrames : nativeStageThumbnailFrames
        let thicknessLimit = deferredAutomaticLayout ? appliedOrdinaryWindowThicknessLimit : ordinaryWindowThicknessLimit
        guard let presentation = WorkbenchPlacement(screen: screen, settings: config, edge: edge,
                source: source, obstacles: obstacles,
                wasCompact: autoCompact, floating: floating, resizing: resizing, maximumPanelThickness: thicknessLimit) else {
            let blocked = !nativeStageThumbnailFrames.isEmpty && source.visibleButtonCount > 0
            placementNeedsRecovery = blocked
            hasPlacement = false; hide(); return
        }
        placementNeedsRecovery = presentation.viewport.workspaceSuppressed
        appliedStageThumbnailFrames = obstacles
        appliedOrdinaryWindowThicknessLimit = thicknessLimit
        appliedDomain = source.activeID
        let layout = presentation.layout
        let frame = presentation.frame
        presentedResizeGeometry = presentation.resizeGeometry
        autoCompact = presentation.autoCompact
        if display.viewport != presentation.viewport { display.viewport = presentation.viewport }
        let column = presentation.viewport.column != nil
        railTravel = presentation.railTravel
        dockedRailOriginY = presentation.dockedRailOriginY
        if let panel = window as? EdgePanel {
            if let board = layout.buttonBoard, let railTravel, railTravel.travel > 0,
               !captureSuppressed {
                let alignment: PanelAnchor = edge.isHorizontal ? (edge == .bottom ? .bottom : .top) : config.anchor
                panel.boardDrag.configure(board: CGRect(x: board.x, y: frame.height - board.y - board.height,
                                                       width: board.width, height: board.height),
                                          buttons: max(1, source.regularButtonCount), captureIndex: source.activeCameraIndex,
                                          liveVoiceIndex: source.reservedVoiceIndex, firstVisible: display.firstVisibleKey, alignment: alignment,
                                          column: column || edge.isHorizontal, thickness: board.width,
                                          transposedLength: column || edge.isHorizontal ? board.height : nil,
                                          collapseButton: layout.trayCollapse(capturing: source.captureActive)?
                                              .windowRect(height: frame.height), in: panel)
            } else { panel.boardDrag.configure(board: nil, buttons: 0) }
        }
        temporarilyExpanded = column && layout.activeModuleID != nil
        if let active = source.activeID { lastDomain = active }
        if let panel = window as? EdgePanel {
            let safe = screen.visibleFrame
            panel.floatBounds = floating && !temporarilyExpanded && !userMinimized
                ? NSRect(x:safe.x,y:safe.y,width:safe.width,height:safe.height) : nil
            let generation = placementGeneration
            panel.floatMoved = { [weak self] point in
                guard let self, generation == placementGeneration, hasPlacement, !temporarilyExpanded,
                      host.isRunning, !host.configuration.surfaceHidden, !captureSuppressed,
                      placement?.screen == screen, screen.id != primary,
                      host.configuration.displays[screen.id]?.placement == .floating else { return }
                Task { await host.updateDisplaySettings(id: screen.id) { $0.floatingPosition = .init(x: point.x, y: point.y) } }
            }
        }
        // AppKit can round a fractional point when placing an NSPanel. Remember both values:
        // repeating the same request every observation tick would keep resizing that panel.
        let previousFrame = window?.frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if (window as? EdgePanel)?.draggingFloating != true && (requestedFrame != frame || window?.frame != placedFrame) {
            window?.setFrame(frame,display:false)
            requestedFrame = frame
            placedFrame = window?.frame
        }
        // This borderless panel fills its frame with the material. Read the frame
        // AppKit accepted; the backing view may still be unlaid-out while hidden.
        // A settings change can also update the corner without resizing the panel.
        let size = window?.frame.size ?? frame.size
        let radius = SurfaceCardGeometry.shellRadius(settings: config, size: size)
        if surface.layer?.cornerRadius != radius { surface.layer?.cornerRadius = radius }
        material.configure(size: size, layout: layout.content, settings: config)
        // Drag in visible workspace points, including temporary narrow views.
        // Only a final visible change may replace the saved preference.
        resizeGrip.configure(size: size, workspace: column ? layout.workspaceViewport : nil, edge: edge,
            thickness: column && edge.isHorizontal ? size.height : presentation.resizeGeometry.thickness,
            range: presentation.resizeRange,
            enabled: !floating && (!column || temporarilyExpanded))
        configureNotebookGrip(layout: layout, viewport: presentation.viewport, size: size,
                              enabled: !edge.isHorizontal && !floating,
                              anchor: config.anchor)
        // Commit the hosting constraints and glass against the same native
        // frame before a Space switch can expose the next layer transaction.
        if previousFrame?.size != size || !samePlacement {
            surface.layoutSubtreeIfNeeded()
        }
        hasPlacement = true
        // Only the committed native workspace owns the desktop-preview service.
        // A render/refit must not reopen a hidden or geometrically suppressed board.
        if display.interactionVisible { updateDesktopExposure() }
        if let window, window.isVisible, window.frame != previousFrame {
            placementDidChange?(screen.id, window.frame)
        }
    }

    func configureNotebookGrip(layout: DualSurfaceLayout, viewport: WorkbenchViewport,
                                       size: CGSize, enabled: Bool, anchor: PanelAnchor) {
        guard enabled, let id = layout.activeModuleID, let rect = layout.content.frame(for: id) else {
            withdrawNotebookGrip()
            return
        }
        let limits = DisplaySettings.notebookHeightRange
        let otherHeight = layout.column == nil ? max(0, layout.content.contentHeight - rect.height) : 0
        let ceiling = min(limits.upperBound, (viewport.height - otherHeight).rounded(.down))
        guard ceiling > limits.lowerBound, rect.height >= limits.lowerBound else {
            withdrawNotebookGrip()
            return
        }
        let fromBottom = anchor != .bottom
        let y = fromBottom ? size.height - rect.y - rect.height : size.height - rect.y - 5
        if notebookGrip.superview == nil { surface.addSubview(notebookGrip) }
        notebookGrip.configureNotebook(frame: .init(x: rect.x + 10, y: y,
                                                      width: max(0, rect.width - 20), height: 5),
                                       height: rect.height, range: limits.lowerBound...ceiling,
                                       fromBottom: fromBottom)
    }

    private func withdrawNotebookGrip() {
        notebookGrip.isHidden = true
        if notebookGrip.dragging {
            notebookGrip.cancelDrag()
            clearNotebookPreview(refit: true)
        }
        notebookGrip.removeFromSuperview()
    }

    func resizeNotebook(to requested: CGFloat, from start: CGFloat, ended: Bool) {
        guard hasPlacement, let placement else { return }
        let value = display.viewport?.column == nil ? requested
            : WorkbenchButtonGrid.railLength(available: DisplaySettings.notebookHeightRange.upperBound,
                                              manual: requested)
        let id = placement.screen.id
        if ended && value == start {
            clearNotebookPreview(refit: true)
            return
        }
        // A second drag owns its preview from its first movement, even
        // while the previous release is still waiting for the profile store.
        if notebookCommitPending {
            notebookResizeGeneration = UUID()
            notebookCommitPending = false
        }
        notebookPreviewDisplay = id
        host.previewNotebookHeight(value, on: id)
        place(on: placement.screen, primary: placement.primary, content: placement.content)
        guard ended else { return }
        notebookCommitPending = true
        let generation = UUID()
        notebookResizeGeneration = generation
        Task { [weak self, host] in
            _ = await host.updateDisplaySettings(id: id) { $0.notebookHeight = value }
            guard let self, generation == notebookResizeGeneration else { return }
            clearNotebookPreview(refit: true)
        }
    }

    private func clearNotebookPreview(refit: Bool) {
        notebookResizeGeneration = UUID()
        notebookCommitPending = false
        guard let id = notebookPreviewDisplay else { return }
        notebookPreviewDisplay = nil
        host.previewNotebookHeight(nil, on: id)
        if refit { scheduleContentRefit() }
    }

    private func resize(to requested: CGFloat, from start: CGFloat, ended: Bool) {
        guard hasPlacement, let placement, let edge = display.presentationEdge else { return }
        let value: Double
        if edge.isHorizontal {
            value = WorkbenchButtonGrid.railLength(available: DisplaySettings.notebookHeightRange.upperBound, manual: requested)
        } else if display.viewport?.column == nil {
            value = WorkbenchButtonGrid.snapped(requested, minimum: WorkbenchButtonGrid.minimumWidth)
        } else {
            value = requested
        }
        let id = placement.screen.id
        let generation = UUID()
        dragGeneration = generation
        previewThickness = value
        let previousFrame = window?.frame
        place(on: placement.screen, primary: placement.primary, content: placement.content)
        guard ended else { return }
        // Preview frames were not committed to desktop avoidance. If release
        // kept the last drag frame, place() sent no change, so still publish
        // the final reservation and let the main window finish its fit.
        if hasPlacement, let window, window.frame == previousFrame { placementDidSettle?() }
        let extent = edge.isHorizontal ? placement.screen.visibleFrame.height : placement.screen.visibleFrame.width
        // A user's requested thickness and the room temporarily lent to another
        // application are different values. Release may already reapply the
        // ordinary-window budget; never save that automatic result instead.
        let requestedOuterThickness = Double(value) + (presentedResizeGeometry?.railInset ?? 0)
        let ordinaryThicknessLimited = ordinaryWindowThicknessLimit.map { $0 < requestedOuterThickness } == true
        let committed = ordinaryThicknessLimited
            ? Double(value) : (presentedResizeGeometry?.thickness ?? Double(value))
        if value == start || committed.rounded() == start {
            previewThickness = nil
            refreshGlass(on: id)
            return
        }
        let metric: DisplayMetric = edge.isHorizontal ? .panelHeight : .panelWidth
        let continuous = !edge.isHorizontal && display.viewport?.column != nil
        Task { [weak self, host] in
            _ = await host.updateDisplaySettings(id: id) { settings in
                // The previous release may still be queued. Compare only once
                // its write has settled, keeping equivalent percentage settings.
                let current = continuous ? WorkbenchVisualPolicy.continuousWidth(in: extent, settings: settings)
                    : settings.committedPanelThickness(in: extent, edge: edge)
                if current.rounded() != committed.rounded() {
                    settings.measures[metric] = .init(committed)
                }
            }
            guard let self, dragGeneration == generation else { return }
            previewThickness = nil
            refreshGlass(on: id)
        }
    }

    /// Menu/explicit Space commands only. Normal interaction uses the very
    /// same domain buttons in every geometry; no click-to-restore view.
    func toggleTemporaryExpansion() {
        guard presentationAllowed, !host.configuration.surfaceHidden, !captureSuppressed,
              hasPlacement, let placement, display.viewport?.column != nil else { return }
        if domainSelection.activeModuleID != nil {
            if domainSelection.activeModuleID == BuiltinCatalog.screenshots { modules?.retireScreenshotBoardPresentation() }
            if window?.isKeyWindow == true { window?.makeFirstResponder(nil) }
            domainSelection.closeDomain()
        } else {
            let prefs = DualSurfacePolicy.enabled(host.registry.preferences, content: placement.content)
                .filter { pref in pref.id != BuiltinCatalog.lyrics && host.registry.manifests.contains { $0.id == pref.id } }
            guard let id = prefs.first(where: { $0.id == lastDomain })?.id ?? prefs.first?.id else { return }
            domainSelection.selectManually(id)
        }
        place(on: placement.screen, primary: placement.primary, content: placement.content)
    }

    private func updateDesktopExposure() {
        guard let id = display.id else { return }
        let visible = display.interactionVisible && hasPlacement && window?.isVisible == true &&
            appliedDomain == BuiltinCatalog.desktop && display.viewport?.workspaceSuppressed != true &&
            display.pointer?.navigation?.dispatchAvailable != false
        display.pointer?.windowPreviews?.setVisible(visible, on: id)
    }

    private func updateInteraction(hidden: Bool) {
        let changed = interactionHidden != hidden
        interactionHidden = hidden
        if changed { display.interactionVisible = !hidden }
        updateDesktopExposure()
        if changed { modules?.setInteractionHidden(hidden) }
    }

    /// Show the mounted surface only after a valid placement.
    public func presentIfNeeded() {
        guard host.isRunning, hasPlacement, presentationAllowed, !captureSuppressed,
              !permissionSettingsSuppressed, !host.configuration.surfaceHidden else { hide(); return }
        guard let window else { return }
        let wasVisible = window.isVisible
        if !wasVisible { window.orderFront(nil) }
        updateInteraction(hidden: !window.isVisible)
        if !wasVisible, window.isVisible, let placement { placementDidChange?(placement.screen.id, window.frame) }
    }
    public func hide() {
        clearRailGesture()
        // A hidden surface no longer owns a resize gesture. Retire it before
        // orderOut so a queued release cannot save the abandoned preview.
        resizeGrip.cancelDrag()
        notebookGrip.cancelDrag()
        notebookGrip.removeFromSuperview()
        clearNotebookPreview(refit: false)
        (window as? EdgePanel)?.cancelFloatingDrag()
        updateInteraction(hidden: true)
        if window?.isVisible == true { window?.orderOut(nil) }
    }
}

@MainActor
public enum SystemScreens {
    public static func geometry() -> [ScreenGeometry] {
        // NSScreen.screens[0] is the menu-bar display, independent of the user's current key window.
        let raw: [ScreenGeometry?] = NSScreen.screens.map { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            guard let number, let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
            let id = CFUUIDCreateString(nil, uuid) as String
            return ScreenGeometry(id: id, frame: rect(screen.frame), visibleFrame: rect(screen.visibleFrame),
                                  rotationDegrees: CGDisplayRotation(number.uint32Value), backingScale: screen.backingScaleFactor)
        }
        return identifiedTopology(raw)
    }

    /// AppKit→Quartz coordinates depend on the original menu-bar screen's frame.
    /// Never promote the next display into that position when the first identity is missing.
    static func identifiedTopology(_ raw: [ScreenGeometry?]) -> [ScreenGeometry] {
        guard let first = raw.first ?? nil else { return [] }
        let screens = MultiDisplayPresentationCoordinator.identifiedScreens(raw.compactMap { $0 })
        return screens.first?.id == first.id ? screens : []
    }

    private static func rect(_ rect: NSRect) -> SurfaceRect {
        SurfaceRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}
