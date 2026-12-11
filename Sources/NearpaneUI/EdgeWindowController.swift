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
    var floatBounds: NSRect? { didSet { if floatBounds != oldValue { floatDrag = nil } } }
    var floatMoved: ((NSPoint) -> Void)?
    fileprivate var draggingFloating: Bool { floatDrag != nil }
    fileprivate func cancelFloatingDrag() { floatDrag = nil }
    private var floatDrag: (origin:NSPoint, pointer:NSPoint)?
    public override func sendEvent(_ event: NSEvent) {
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

private final class FoldedHostingView: NSHostingView<FoldedSurfaceButton> {
    override var needsPanelToBecomeKey: Bool { false }
}

@MainActor
public final class EdgeWindowController: NSWindowController {
    private let host: HostSession
    private let modules: EmbeddedModules?
    private let display = SurfaceDisplay()
    private let independentSelection = DualSurfaceSelection()
    var domainSelection: DualSurfaceSelection { display.domainSelection }
    private var presentationAllowed = true
    private(set) var captureSuppressed = false
    var exposureDidChange: (() -> Void)?
    public private(set) var hasPlacement = false
    public private(set) var requestedFrame: NSRect?
    private var placedFrame: NSRect?
    private let surface = NSView()
    private let material = PanelGlassMaterial(frame: .zero)
    private let contentView: SurfaceHostingView
    private var contentBottom: NSLayoutConstraint
    private var foldedView: FoldedHostingView?
    private var closeExpansion: NSButton?
    private var placement: (screen: ScreenGeometry, primary: String, content: PanelContent)?
    private var placementGeneration: UInt64 = 0
    private var presentedContentHeight: Double?
    private var presentedContentWidth: Double?
    private var presentedNotesHeight: Double?
    private var presentedSpaceCount: Int?
    private var contentRefitPending = false
    private var savedPanelWidth: Measure?, savedPanelHeight: Measure?
    private var savedPanelEdge: SurfaceEdge?
    private var folded = false
    private var requiresCompactRail = false

    /// An undersized viewport uses a rail even with the saved minimization
    /// preference off. Opening either kind of rail is local to this placement.
    var temporaryRailMinimized: Bool? {
        guard hasPlacement, presentationAllowed, requiresCompactRail || temporarilyExpanded else { return nil }
        return !temporarilyExpanded
    }
    private var interactionHidden: Bool?
    var nativeStageThumbnailFrames: [CGRect] = []
    var placementDidChange: ((String, CGRect) -> Void)?
    private(set) var temporarilyExpanded = false
    public init(host: HostSession, modules: EmbeddedModules? = nil,
                openManagement: ((String, String?) -> Void)? = nil) {
        self.host = host; self.modules = modules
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
        panel.hasShadow = true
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
        contentBottom = content.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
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
            contentBottom
        ])
        panel.contentView = surface
        super.init(window: panel)
        display.updateMaterial = { [weak self] layout, notesHeight in
            guard let self, !folded, let placement, let size = window?.frame.size else { return }
            if presentedContentHeight != layout.contentHeight || presentedContentWidth != layout.contentWidth
                || presentedNotesHeight != notesHeight || presentedSpaceCount != display.spaceCount {
                presentedContentHeight = layout.contentHeight
                presentedContentWidth = layout.contentWidth
                presentedNotesHeight = notesHeight
                presentedSpaceCount = display.spaceCount
                // A growing note can be compressed into the old viewport without
                // changing layout.contentHeight. Refit from the intrinsic request.
                scheduleContentRefit()
            }
            var settings = host.panelPresentationSettings(on: placement.screen.id)
            if display.usesDefaultExpandedRim { settings.glass.rimWidth = nil }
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
            guard !self.folded, let placement = self.placement, self.window != nil else { return }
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
        temporarilyExpanded = false
        placement = nil
        display.content = .hidden
        display.id = nil
    }

    // A held card must not become a click/drop after control returns from the system.
    func cancelWindowDispatchGesture() {
        (window as? EdgePanel)?.cardPointer.cancel()
    }

    private func cancelPlacementGestures() {
        placementGeneration += 1
        if let panel = window as? EdgePanel {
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
    func refreshGlass(on id: String) {
        guard let placement, placement.screen.id == id else { return }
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
        var config = host.panelPresentationSettings(on: screen.id)
        if display.id != screen.id || display.primaryID != primary || content == .hidden
            || savedPanelWidth != config.measures[.panelWidth] || savedPanelHeight != config.measures[.panelHeight]
            || savedPanelEdge != (config.edge ?? host.configuration.edge) {
            temporarilyExpanded = false
        }
        savedPanelWidth = config.measures[.panelWidth]
        savedPanelHeight = config.measures[.panelHeight]
        savedPanelEdge = config.edge ?? host.configuration.edge
        placement = (screen, primary, content)
        display.id = screen.id; display.primaryID = primary
        display.secondary = screen.id != primary; display.content = content
        let selection = display.secondary ? independentSelection : (modules?.domainSelection ?? independentSelection)
        if display.domainSelection !== selection { display.domainSelection = selection }
        display.displayAspectRatio = screen.frame.width / max(1, screen.frame.height)
        let floating = display.secondary && config.placement == .floating
        presentationAllowed = content != .hidden
        let activeDomainID = display.domainSelection.activeModuleID
        let preferences = DualSurfacePolicy.enabled(host.registry.preferences, content: content)
            .filter { preference in host.registry.manifests.contains { $0.id == preference.id } }
        let favoriteButtonCount = DualSurfacePolicy.favorites(preferences).count
        let enabledButtonCount = preferences.count
        let showsActiveOverflowButton = DualSurfacePolicy.activeOverflowModuleID(preferences,
            activeModuleID: activeDomainID) != nil
        let voice = activeDomainID == BuiltinCatalog.voice
        let tray = activeDomainID == BuiltinCatalog.screenshots
        let horizontal = (config.edge ?? host.configuration.edge).isHorizontal
        let notesWidth = horizontal ? 240 : (config.panel(on: screen, fallbackEdge: host.configuration.edge)?.width ?? 240)
        guard let layout = PanelSizeLayout(settings: config, screen: screen, edge: host.configuration.edge,
                                           content: content, voice: voice, tray: tray, floating: floating,
                                           toolOrder: preferences.map(\.id),
                                           voiceCompact: modules?.voiceCompact ?? false, trayRows: modules?.trayRowCount ?? 0,
                                           trayFeedbackHeight: modules?.trayFeedbackHeight ?? 0, fileRows: modules?.fileRows ?? 0, fileFeedbackHeight: modules?.fileFeedbackHeight ?? 0, lyricsHeight: modules?.lyricsHeight ?? 0,
                                           notesHeight: notebookHeight(width: notesWidth, content: content),
                                           notesMinimumHeight: notebookMinimumHeight(content: content), voiceMinimumHeight: modules?.voiceMinimumHeight ?? 80,
                                           pinnedCount: 0,
                                           expanded: false,
                                           spaceCount: activeDomainID == BuiltinCatalog.desktop && display.spaceCountResolved ? display.spaceCount : 0,
                                           displayAspectRatio: display.displayAspectRatio,
                                           activeModuleID: activeDomainID,
                                           trayImageCount: activeDomainID == BuiltinCatalog.screenshots ? (modules?.trayImageCount ?? 0) : 0,
                                           favoriteButtonCount: favoriteButtonCount,
                                           enabledButtonCount: enabledButtonCount,
                                           showsActiveOverflowButton: showsActiveOverflowButton,
                                           buttonBoardExpanded: display.domainSelection.overflowExpanded,
                                           captureSessionActive: captureActive,
                                           usesDualSurface: true) else {
            hasPlacement = false; hide(); return
        }
        requiresCompactRail = layout.form != .full
        let userMinimized = host.configuration.surfaceMinimized
        let form: PanelSizeForm = userMinimized && !temporarilyExpanded ? .compact : layout.form
        var r = layout.frame, referenceHeight = layout.referenceHeight, referenceWidth = layout.referenceWidth
        if layout.form == .full && !userMinimized { temporarilyExpanded = false }
        if form == .compact && !temporarilyExpanded {
            guard let rail = minimizedRailFrame(from: layout.railReferenceFrame, on: screen, settings: config) else {
                hasPlacement = false; hide(); return
            }
            r = rail
        }
        display.sizeForm = form
        var usesDefaultExpandedRim = false
        let closeHeight = FullscreenRailMetrics.thickness
        func expandedContentOverflow(_ frame: SurfaceRect, settings: DisplaySettings) -> Double {
            let safe = screen.visibleFrame
            let contentHeight = frame.height - closeHeight
            let selectedEdge = settings.edge ?? host.configuration.edge
            let thickness = selectedEdge.isHorizontal ? contentHeight : frame.width
            // Lengths round-trip through a fraction of the display. A 412 pt
            // workspace on 1428 pt of usable width, for example, comes back
            // one ulp short. Neither clipping nor recomposition should turn
            // that rounding error into a full-width fallback.
            let tolerance = 0.000001
            guard let visible = safe.geometry.intersection(frame.geometry),
                  visible.componentError(from: frame.geometry) <= tolerance,
                  contentHeight > 0 else { return .infinity }
            let composition = DualSurfaceLayout(width: frame.width, height: contentHeight,
                settings: settings, content: content, enabledModuleIDs: preferences.map(\.id),
                favoriteButtonCount: favoriteButtonCount, activeModuleID: activeDomainID,
                overflowExpanded: display.domainSelection.overflowExpanded,
                showsActiveOverflowButton: showsActiveOverflowButton,
                captureSessionActive: captureActive, voiceCompact: modules?.voiceCompact ?? false,
                trayRows: modules?.trayRowCount ?? 0, trayImageCount: modules?.trayImageCount ?? 0,
                trayFeedbackHeight: modules?.trayFeedbackHeight ?? 0,
                fileRows: modules?.fileRows ?? 0, fileFeedbackHeight: modules?.fileFeedbackHeight ?? 0,
                lyricsHeight: modules?.lyricsHeight ?? 0,
                notesHeight: notebookHeight(width: selectedEdge.isHorizontal ? 240 : frame.width, content: content),
                notesMinimumHeight: notebookMinimumHeight(content: content),
                voiceMinimumHeight: modules?.voiceMinimumHeight ?? 80,
                edge: selectedEdge, spaceCount: display.spaceCount,
                displayAspectRatio: display.displayAspectRatio)
            let overflow = max(0, 128 - thickness) +
                max(0, composition.content.contentWidth - frame.width) +
                max(0, composition.content.contentHeight - contentHeight)
            return overflow <= tolerance ? 0 : overflow
        }
        func expandedContentFits(_ frame: SurfaceRect, settings: DisplaySettings) -> Bool {
            expandedContentOverflow(frame, settings: settings) <= 0
        }
        var usedNaturalExpansion = false
        if temporarilyExpanded && userMinimized && layout.form == .full {
            // First retain the natural boards and the configured anchor. The
            // close row is real space: validate the remaining content viewport
            // before accepting a screen- or margin-clamped candidate.
            var candidate = r
            switch config.edge ?? host.configuration.edge {
            case .top:
                let top = candidate.y + candidate.height
                candidate.height = min(candidate.height + closeHeight, top - screen.visibleFrame.y)
                candidate.y = top - candidate.height
            case .bottom:
                candidate.height = min(candidate.height + closeHeight,
                    screen.visibleFrame.y + screen.visibleFrame.height - candidate.y)
            case .left, .right:
                let fraction = min(1, (candidate.height + closeHeight) / max(1, layout.referenceHeight))
                if let frame = config.panel(on: screen, fallbackEdge: host.configuration.edge,
                                            heightFraction: fraction, floating: floating) {
                    candidate = frame
                }
            }
            if expandedContentFits(candidate, settings: config) {
                r = candidate
                referenceHeight = horizontal ? candidate.height - closeHeight
                    : max(1, layout.referenceHeight - closeHeight)
                usedNaturalExpansion = true
            }
        }
        if temporarilyExpanded && !usedNaturalExpansion {
            // Grow the existing panel on its own display. The override never enters the
            // configuration store, layout journal, workspace provider or management service.
            let factory = DisplaySettings()
            let safe = screen.visibleFrame
            func expanded(ignoring insets: [DisplayMetric]) -> (frame: SurfaceRect, fits: Bool)? {
                var open = config
                for inset in insets { open.measures[inset] = nil }
                // A manually minimized, already usable side panel has a
                // chosen width. Moving the same buttons into fewer rows is
                // not permission to cover more of the user's desktop. Keep
                // bounded vertical scrolling; true compact fallbacks can grow.
                let keepWidth = userMinimized && layout.form == .full && !horizontal
                open.measures[.panelWidth] = .init(keepWidth ? r.width : max(r.width, factory.points(.panelWidth, in: safe.width)))
                open.measures[.panelHeight] = .init(max(r.height, factory.points(.panelHeight, in: safe.height)))
                guard var frame = open.panel(on: screen, fallbackEdge: host.configuration.edge, floating: floating) else { return nil }
                let limit = open.panelExtentRange(for: .panelWidth, on: screen).upperBound
                var overflow = expandedContentOverflow(frame, settings: open)
                var probe = frame
                while !keepWidth && overflow > 0 && probe.width < limit {
                    open.measures[.panelWidth] = .init(min(limit, probe.width * 1.5))
                    guard let next = open.panel(on: screen, fallbackEdge: host.configuration.edge, floating: floating),
                          next.width > probe.width else { break }
                    let nextOverflow = expandedContentOverflow(next, settings: open)
                    // A wider panel must recover usable space. Keep probing past
                    // a text-height plateau, but never accept ineffective growth.
                    if nextOverflow < overflow {
                        frame = next
                        overflow = nextOverflow
                    }
                    probe = next
                }
                return (frame, overflow <= 0)
            }
            if var opening = expanded(ignoring: []) {
                // Committed margins can leave only an icon even on a large display.
                // Relax them only in the temporary surface and only when that makes the controls fit.
                let horizontal: [DisplayMetric] = [.sideInset].filter { config.points($0, in: safe.width) > 0 }
                let vertical: [DisplayMetric] = [.topInset, .bottomInset].filter { config.points($0, in: safe.height) > 0 }
                if !opening.fits {
                    var options = [horizontal, vertical].filter { !$0.isEmpty }
                    if options.count == 2 { options.append(horizontal + vertical) }
                    for margins in options {
                        if let candidate = expanded(ignoring: margins), candidate.fits {
                            opening = candidate
                            break
                        }
                    }
                    if !opening.fits, config.glass.rimWidth != nil {
                        let savedRim = config.glass.rimWidth
                        config.glass.rimWidth = nil
                        if let candidate = expanded(ignoring: horizontal + vertical), candidate.fits {
                            usesDefaultExpandedRim = true
                            opening = candidate
                        } else {
                            config.glass.rimWidth = savedRim
                        }
                    }
                }
                r = opening.frame
                referenceHeight = max(1, r.height - closeHeight)
                referenceWidth = r.width
            }
        }
        display.usesDefaultExpandedRim = usesDefaultExpandedRim
        display.referenceWidth = referenceWidth
        display.referenceHeight = referenceHeight
        updateControls(form: form, edge: config.edge ?? host.configuration.edge)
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
        let desiredFrame = NSRect(x:r.x, y:r.y, width:r.width, height:r.height)
        let safe = screen.visibleFrame
        let frame = StageManagerPanelPlacement.frame(desiredFrame,
            in: CGRect(x: safe.x, y: safe.y, width: safe.width, height: safe.height),
            avoiding: nativeStageThumbnailFrames, horizontal: horizontal)
        if frame.width < desiredFrame.width {
            display.referenceWidth = min(display.referenceWidth ?? Double(desiredFrame.width), Double(frame.width))
        }
        // AppKit can round a fractional point when placing an NSPanel. Remember both values:
        // repeating the same request every observation tick would keep resizing that panel.
        let previousFrame = window?.frame
        if (window as? EdgePanel)?.draggingFloating != true && (requestedFrame != frame || window?.frame != placedFrame) {
            window?.setFrame(frame,display:false)
            requestedFrame = frame
            placedFrame = window?.frame
        }
        // This borderless panel fills its frame with the material. Read the frame
        // AppKit accepted; the backing view may still be unlaid-out while hidden.
        // A settings change can also update the corner without resizing the panel.
        let radius = folded ? CGFloat(FullscreenRailMetrics.cornerRadius)
            : SurfaceCardGeometry.shellRadius(settings: config, size: window?.frame.size ?? frame.size)
        window?.hasShadow = folded
        if surface.layer?.cornerRadius != radius { surface.layer?.cornerRadius = radius }
        let size = window?.frame.size ?? frame.size
        let materialLayout: SurfaceLayout? = folded ? nil : layout.surfaceLayout
        material.configure(size: size, layout: materialLayout, settings: config)

        hasPlacement = true
        if let window, window.isVisible, window.frame != previousFrame {
            placementDidChange?(screen.id, window.frame)
        }
    }

    private func minimizedRailFrame(from frame: SurfaceRect, on screen: ScreenGeometry,
                                    settings: DisplaySettings) -> SurfaceRect? {
        let safe = screen.visibleFrame
        let edge = settings.edge ?? host.configuration.edge
        let count = SidebarRailTools.available(host: host, modules: modules, display: display).count
        guard count > 0 else { return nil }
        // Product rail geometry is fixed at 44 pt; minimumSide is a separate
        // content-layout threshold and must not shrink the minimized affordance.
        let thickness = min(44.0, safe.width)
        let inset = settings.edgeInset(in: edge.isHorizontal ? safe.height : safe.width)
        let length = min(FullscreenRailMetrics.naturalLength(count: count),
                         max(0, safe.height - 2 * inset))
        var rail: SurfaceRect
        switch edge {
        case .left:
            rail = .init(x: safe.x + inset, y: frame.y + frame.height - length, width: thickness, height: length)
        case .right:
            rail = .init(x: safe.x + safe.width - inset - thickness, y: frame.y + frame.height - length,
                         width: thickness, height: length)
        case .top:
            rail = .init(x: frame.x + frame.width - thickness, y: safe.y + safe.height - inset - length,
                         width: thickness, height: length)
        case .bottom:
            rail = .init(x: frame.x + frame.width - thickness, y: safe.y + inset, width: thickness, height: length)
        }
        rail.x = min(safe.x + safe.width - rail.width, max(safe.x, rail.x))
        rail.y = min(safe.y + safe.height - rail.height, max(safe.y, rail.y))
        return rail
    }

    private var captureActive: Bool {
        #if canImport(NearpaneTray)
        modules?.tray.captureSessionActive == true
        #else
        false
        #endif
    }

    private func notebookHeight(width: Double, content: PanelContent) -> Double {
        // Loading a legacy notebook may migrate it. A layout measurement must
        // not open an unavailable or disabled module's personal data.
        guard display.domainSelection.activeModuleID == BuiltinCatalog.memo,
              content == .full || content == .toolsOnly,
              host.registry.manifests.contains(where: { $0.id == BuiltinCatalog.memo }),
              host.registry.preferences.contains(where: { $0.id == BuiltinCatalog.memo && $0.enabled }) else { return 44 }
        return modules?.notebook.sidebarHeight(width: width) ?? 44
    }

    private func notebookMinimumHeight(content: PanelContent) -> Double {
        guard display.domainSelection.activeModuleID == BuiltinCatalog.memo,
              content == .full || content == .toolsOnly,
              host.registry.manifests.contains(where: { $0.id == BuiltinCatalog.memo }),
              host.registry.preferences.contains(where: { $0.id == BuiltinCatalog.memo && $0.enabled }) else { return 80 }
        return modules?.notebook.sidebarMinimumHeight ?? 80
    }

    @objc func toggleTemporaryExpansion() {
        guard presentationAllowed, !host.configuration.surfaceHidden, !captureSuppressed,
              hasPlacement, let placement, temporarilyExpanded || display.sizeForm != .full else { return }
        temporarilyExpanded.toggle()
        place(on: placement.screen, primary: placement.primary, content: placement.content)
    }

    private func updateControls(form: PanelSizeForm, edge: SurfaceEdge) {
        let shouldFold = form != .full && !temporarilyExpanded
        if shouldFold && foldedView == nil {
            let view = FoldedHostingView(rootView: FoldedSurfaceButton(host: host, modules: modules, display: display) { [weak self] in
                self?.toggleTemporaryExpansion()
            })
            view.sizingOptions = []
            view.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: surface.leadingAnchor), view.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
                view.topAnchor.constraint(equalTo: surface.topAnchor), view.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
            ])
            foldedView = view
        }
        if temporarilyExpanded && closeExpansion == nil {
            let close = NSButton(image: NSImage(systemSymbolName: edge.sidebarCollapseGlyph, accessibilityDescription: nil)!,
                                 target: self, action: #selector(toggleTemporaryExpansion))
            close.isBordered = false
            close.toolTip = "收起 Nearpane"
            close.setAccessibilityLabel("收起 Nearpane")
            close.setAccessibilityIdentifier("nearpane-close-panel")
            close.translatesAutoresizingMaskIntoConstraints = false
            surface.addSubview(close)
            NSLayoutConstraint.activate([
                close.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -FullscreenRailMetrics.padding),
                close.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -FullscreenRailMetrics.padding),
                close.widthAnchor.constraint(equalToConstant: FullscreenRailMetrics.controlSide),
                close.heightAnchor.constraint(equalToConstant: FullscreenRailMetrics.controlSide)
            ])
            closeExpansion = close
        }
        closeExpansion?.image = NSImage(systemSymbolName: edge.sidebarCollapseGlyph, accessibilityDescription: nil)
        if shouldFold != folded {
            if shouldFold { display.revealModuleID = nil }
            if shouldFold, let window, window.isKeyWindow {
                window.makeFirstResponder(nil)
                NSApp.deactivate()
            }
            folded = shouldFold
            if window?.isVisible == true { updateInteraction(hidden: folded) }
        }
        // Keep the same mounted module views, including the current text editor and draft.
        contentView.isHidden = shouldFold
        foldedView?.isHidden = !shouldFold
        closeExpansion?.isHidden = !temporarilyExpanded
        contentBottom.constant = temporarilyExpanded ? -FullscreenRailMetrics.thickness : 0
    }

    private func updateInteraction(hidden: Bool) {
        if let id = display.id {
            let spaces = display.domainSelection.activeModuleID == BuiltinCatalog.desktop &&
                (display.content == .full || display.content == .spacesOnly)
            display.pointer?.windowPreviews?.setVisible(!hidden && spaces, on: id)
        }
        guard interactionHidden != hidden else { return }
        interactionHidden = hidden
        display.interactionVisible = !hidden
        modules?.setInteractionHidden(hidden)
    }

    /// Never called by build scripts or tests. User launch is the only automatic presentation path.
    public func presentIfNeeded() {
        guard host.isRunning, hasPlacement, presentationAllowed, !captureSuppressed, !host.configuration.surfaceHidden else { hide(); return }
        updateInteraction(hidden: folded)
        if let window, !window.isVisible {
            window.orderFront(nil)
            if window.isVisible, let placement { placementDidChange?(placement.screen.id, window.frame) }
        }
    }
    public func hide() {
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
