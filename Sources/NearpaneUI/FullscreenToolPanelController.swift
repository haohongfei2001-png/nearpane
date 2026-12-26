import AppKit
import SwiftUI
import QuartzCore
import NearpaneCore
#if canImport(NearpaneVoice)
import NearpaneVoice
import NearpaneTray
#endif

final class ToolPanel: NSPanel, NativeEditingFocusWindow {
    let boardDrag = BoardDragGesture()
    var permitInteraction: (() -> Bool)?
    var interactionInvalidated: (() -> Void)?
    private var editingWasRequested = false
    override var canBecomeKey: Bool { editingWasRequested && permitInteraction?() == true }
    override var canBecomeMain: Bool { false }

    func prepareForEditing() -> Bool {
        guard permitInteraction?() == true else { return false }
        editingWasRequested = true
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type != .appKitDefined && event.type != .systemDefined && event.type != .applicationDefined {
            guard permitInteraction?() == true else { interactionInvalidated?(); return }
        }
        if boardDrag.receive(event, in: self) { return }
        if event.type == .leftMouseDown, let content = contentView {
            var target = content.hitTest(content.convert(event.locationInWindow, from: nil))
            while let view = target {
                let editor = (view as? NSTextView).map { $0.isEditable } == true ||
                    (view as? NSTextField).map { $0.isEditable && $0.isEnabled } == true
                if editor {
                    focusForEditing(view)
                    break
                }
                target = view.superview
            }
        }
        super.sendEvent(event)
    }

    func withdrawEditing() {
        editingWasRequested = false
        makeFirstResponder(nil)
        if isKeyWindow { resignKey() }
    }
}

private struct ToolPresentation: Equatable {
    let display: String
    let presentationID: UUID?
    let expanded: FullscreenToolKind?
    let edge: SurfaceEdge
    let corner: FullscreenStripCorner
}

extension ScreenGeometry {
    /// A Dock or menu reveal changes the usable area, not the display on which
    /// the current tool was opened.
    func sharesFullscreenDisplay(with other: ScreenGeometry) -> Bool {
        id == other.id && frame == other.frame && rotationDegrees == other.rotationDegrees &&
            backingScale == other.backingScale
    }
}

/// Menu reveal geometry belongs to one exact native display identity. A
/// mirrored logical frame or a stale scale/rotation observation is not a
/// substitute for the display selected by the latest screen inventory.
struct FullscreenMenuScreenMeasurement: Equatable {
    let id: String
    let frame: SurfaceRect
    let rotationDegrees: Double
    let backingScale: Double
    let menuHeight: Double

    func matches(_ screen: ScreenGeometry) -> Bool {
        id == screen.id && frame == screen.frame && rotationDegrees == screen.rotationDegrees &&
            backingScale == screen.backingScale
    }

    static func presentation(_ screen: ScreenGeometry, measurements: [Self]) -> ScreenGeometry? {
        let candidates = measurements.filter { $0.id == screen.id }
        guard candidates.count == 1, let native = candidates.first, native.matches(screen),
              native.menuHeight.isFinite, native.menuHeight >= 0 else { return nil }
        let top = min(screen.visibleFrame.y + screen.visibleFrame.height,
                      screen.frame.y + screen.frame.height - native.menuHeight)
        let safe = SurfaceRect(x: screen.visibleFrame.x, y: screen.visibleFrame.y,
            width: screen.visibleFrame.width, height: max(0, top - screen.visibleFrame.y))
        return ScreenGeometry(id: screen.id, frame: screen.frame, visibleFrame: safe,
            rotationDegrees: screen.rotationDegrees, backingScale: screen.backingScale)
    }
}

/// Rail and full boards are states of one panel. The existing Host owns all business lifetimes.
@MainActor public final class FullscreenToolPanelController {
    private let host: HostSession
    private let domains: EmbeddedModules?
    public private(set) var window: NSPanel?
    private var state: ToolPresentation?
    private var screen: ScreenGeometry?
    private var controls: [SurfaceRect] = []
    private var cutouts: [SurfaceRect] = []
    private var automaticPosition: Double?
    private var manualPosition: Double?
    private var lastPreferred: Double?
    private var lastBinding: String?
    private var generation = UUID()
    private var requestOpen: ((FullscreenToolKind) -> Void)?
    private var requestClose: (() -> Void)?
    private var permitted: (() -> Bool)?
    private let display = SurfaceDisplay()
    private var refitScheduled = false
    private var concealedForCapture = false
    private var savedSelection: String?
    private let dragMargin = ColumnDragMargin()
    private var dragFraction: Double?
    private var column: FullscreenColumn?
    private var moveRevision = UUID()
    private var previousLayout: SurfaceLayout?
    private var previousNotes: Double?
    var domainSelection: DualSurfaceSelection { display.domainSelection }
    var permitsAutomaticPlacement: Bool {
        manualPosition == nil && dragFraction == nil && !concealedForCapture
    }

    public init(host: HostSession, domains: EmbeddedModules?) {
        self.host = host
        self.domains = domains
        // The fullscreen selection is temporary. Neither closing it nor an
        // automatic playback arrival may rewrite the ordinary desktop selection.
        display.domainSelection.setMinimized(true)
        display.isFullscreenPresentation = true
        display.content = .toolsOnly
        display.spaceCountResolved = true
        dragMargin.changed = { [weak self] top, ended in self?.move(to: top, ended: ended) }
        dragMargin.toolTip = "上下拖动按钮板"
    }

    public func show(on screen: ScreenGeometry, expanded: FullscreenToolKind?, presentationID: UUID? = nil,
                     confirmedControls: [SurfaceRect] = [], concealedForCapture: Bool = false,
                     permitInteraction: @escaping () -> Bool = { true },
                     open: @escaping (FullscreenToolKind) -> Void, close: @escaping () -> Void) {
        guard let screen = presentationScreen(on: screen),
              let cutouts = displayObstructions(on: screen), host.isRunning,
              !host.configuration.surfaceHidden, let domains, permitInteraction() else { hide(); return }
        let settings = settings(on: screen.id)
        let next = ToolPresentation(display: screen.id, presentationID: presentationID, expanded: expanded,
                                    edge: settings.edge ?? .right, corner: settings.fullscreenTools.corner)
        let newSession = state?.display != screen.id || state?.presentationID != presentationID
        let changed = newSession || state?.expanded != expanded
        if newSession {
            hide()
            domainSelection.closeDomain()
            domainSelection.collapseOverflow()
        }
        let anchorChanged = state?.edge != next.edge || state?.corner != next.corner
        if self.screen != screen || anchorChanged {
            (window as? ToolPanel)?.boardDrag.cancel()
            automaticPosition = nil
            dragFraction = nil
            dragMargin.cancel()
            // A drag uses the old hit geometry, but an already committed
            // fraction still belongs to this display, even during its save.
            if anchorChanged || self.screen?.sharesFullscreenDisplay(with: screen) != true {
                manualPosition = nil
                lastPreferred = nil
                moveRevision = UUID()
            }
        }
        state = next
        self.screen = screen
        controls = confirmedControls
        self.cutouts = cutouts
        if concealedForCapture {
            (window as? ToolPanel)?.boardDrag.cancel()
            dragMargin.cancel()
        }
        self.concealedForCapture = concealedForCapture
        requestOpen = open; requestClose = close; permitted = permitInteraction
        display.id = screen.id; display.primaryID = screen.id
        display.presentationEdge = next.edge
        display.displayAspectRatio = screen.frame.width / max(1, screen.frame.height)
        let source = WorkbenchComposition(host: host, modules: domains, display: display,
                                          selection: domainSelection)
        let eligible = source.preferences
        guard settings.fullscreenTools.enabled,
              source.visibleButtonCount > 0 || source.activeID == BuiltinCatalog.lyrics else { hide(); return }
        if changed {
            if let expanded, expanded != .lyrics {
                let candidates = [expanded.moduleID, domainSelection.activeModuleID, savedSelection,
                                  domains.selectedDomainID, eligible.first?.id]
                if let id = candidates.compactMap({ $0 }).first(where: { id in (source.showsDotShortcut && id == DualSurfacePolicy.dot) || eligible.contains { $0.id == id } }),
                   id != domainSelection.activeModuleID {
                    domainSelection.selectManually(id, favoriteIDs: Set(DualSurfacePolicy.favorites(eligible).map(\.id)).union([DualSurfacePolicy.dot]))
                    domainSelection.collapseOverflow()
                }
            } else {
                (window as? ToolPanel)?.withdrawEditing()
                #if canImport(NearpaneTray)
                if domainSelection.activeModuleID == BuiltinCatalog.screenshots { domains.tray.endBoardCapture() }
                #endif
                domainSelection.closeDomain()
                domainSelection.collapseOverflow()
            }
        }
        let panel = window ?? makePanel()
        window = panel
        guard refit(installContent: newSession || panel.contentView == nil) else { hide(); return }
        panel.alphaValue = concealedForCapture ? 0 : 1
        panel.ignoresMouseEvents = concealedForCapture
        if !panel.isVisible { panel.orderFront(nil) }
        display.interactionVisible = panel.isVisible && !concealedForCapture
        domains.setFullscreenInteractionVisible(panel.isVisible)
    }

    private func install(in panel: NSPanel, domains: EmbeddedModules) {
        let binding = generation
        let container = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        let content = ToolHostingView(rootView: EdgeSurfaceView(host: host, modules: domains, display: display))
        content.sizingOptions = []
        content.frame = container.bounds
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        container.addSubview(dragMargin)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        panel.contentView = container
        if let panel = panel as? ToolPanel {
            panel.boardDrag.changed = { [weak self] in self?.move(to: $0, ended: $1) }
            panel.boardDrag.cancelled = { [weak self] in
                guard let self else { return }
                dragFraction = nil
                scheduleRefit()
            }
            panel.permitInteraction = { [weak self] in self?.isCurrent(binding) == true }
            panel.interactionInvalidated = { [weak self] in self?.hide() }
        }
        display.updateMaterial = { [weak self] layout, height in
            guard let self, binding == generation,
                  previousLayout != layout || previousNotes != height else { return }
            previousLayout = layout; previousNotes = height
            scheduleRefit()
        }
        display.boardChanged = { [weak self] in self?.scheduleRefit() }
        display.selectionChanged = { [weak self] id in
            DispatchQueue.main.async { [weak self] in
                guard let self, isCurrent(binding), domainSelection.activeModuleID == id else { return }
                if let id {
                    savedSelection = id
                    if state?.expanded?.moduleID != id { requestOpen?(FullscreenToolKind(moduleID: id) ?? .workspace) }
                } else if state?.expanded != nil {
                    (window as? ToolPanel)?.withdrawEditing()
                    requestClose?()
                }
                _ = refit()
            }
        }
    }

    private func settings(on id: String) -> DisplaySettings {
        var settings = host.panelPresentationSettings(on: id)
        settings.edge = settings.edge ?? host.configuration.edge
        return settings
    }

    @discardableResult private func refit(installContent: Bool = false) -> Bool {
        guard let screen, let window, let domains, let state else { return false }
        let settings = settings(on: screen.id)
        let source = WorkbenchComposition(host: host, modules: domains, display: display, selection: domainSelection)
        let buttons = source.visibleButtonCount
        let reserved = FullscreenColumn.reservedButtonCount(visible: buttons, selectorIDs: source.selectorIDs)
        guard buttons > 0 || source.activeID == BuiltinCatalog.lyrics,
              let column = FullscreenColumn(screen: screen, settings: settings, buttons: reserved, obstacles: cutouts,
                                             musicOnly: buttons == 0) else { return false }
        let gesture = (window as? ToolPanel)?.boardDrag
        let binding = source.selectorIDs.joined(separator: "|") +
            (source.captureActive ? "/capture" : "/selector") + (domainSelection.overflowExpanded ? "/more" : "")
        if binding != lastBinding {
            gesture?.cancel()
            dragMargin.cancel()
            lastBinding = binding
        }
        let preferred = settings.fullscreenTools.verticalFraction
        if lastPreferred != preferred {
            if manualPosition != preferred { manualPosition = nil }
            automaticPosition = nil
            lastPreferred = preferred
        }
        let interacting = window.isVisible && (window.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation)
            || window.isKeyWindow || gesture?.isTracking == true || source.captureActive || concealedForCapture)
        if dragFraction == nil && manualPosition == nil && (automaticPosition == nil || !interacting) {
            automaticPosition = column.automaticFraction(preferred: preferred, controls: controls, previous: automaticPosition)
        }
        self.column = column
        let fraction = dragFraction ?? manualPosition ?? automaticPosition ?? preferred
        let viewport = column.viewport(at: fraction)
        if display.viewport != viewport { display.viewport = viewport }
        let layout = source.measure(in: viewport, settings: settings, edge: state.edge).0
        let frame = column.frame(for: layout, at: fraction)
        let frameChanged = window.frame != frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if frameChanged { window.setFrame(frame, display: false) }
        // A fresh host must first see the final size, never the zero-sized
        // construction frame or the preceding Space's expanded width.
        if installContent { install(in: window, domains: domains) }
        dragMargin.isHidden = buttons == 0 || column.travel <= 0 || layout.overflowBoard != nil
        dragMargin.frame = CGRect(x: column.side == .left ? 0 : frame.width - 6, y: 0,
                                 width: 6, height: frame.height)
        if let board = layout.buttonBoard, layout.overflowBoard == nil, !concealedForCapture, column.travel > 0 {
            gesture?.configure(board: CGRect(x: board.x, y: frame.height - board.y - board.height,
                                             width: board.width, height: board.height), buttons: source.regularButtonCount,
                               captureIndex: source.activeCameraIndex, liveVoiceIndex: source.reservedVoiceIndex,
                               transposedLength: viewport.width,
                               reservesCamera: source.selectorIDs.contains(BuiltinCatalog.screenshots), in: window)
        } else {
            gesture?.configure(board: nil, buttons: 0)
        }
        if installContent || frameChanged || window.contentView?.needsLayout == true {
            window.contentView?.layoutSubtreeIfNeeded()
        }
        if installContent { window.contentView?.displayIfNeeded() }
        return true
    }

    private func scheduleRefit() {
        guard !refitScheduled else { return }
        refitScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            refitScheduled = false
            guard permitted?() == true else { return }
            _ = refit()
        }
    }

    private func move(to top: CGFloat, ended: Bool) {
        guard let column, let screen, isCurrent(generation), column.travel > 0 else { return }
        let fraction = column.fraction(at: top)
        dragFraction = fraction
        let revision = UUID()
        moveRevision = revision
        if !ended, let window {
            // The two boards now share a fixed height. Translate the native
            // window only, even with a live editor, until the pointer lifts.
            let y = column.top(fraction) - window.frame.height
            if y != window.frame.minY {
                window.setFrameOrigin(NSPoint(x: window.frame.minX, y: y))
            }
            return
        }
        refit()
        guard ended else { return }
        manualPosition = fraction
        Task { [weak self, host] in
            let stored = await host.updateDisplaySettings(id: screen.id) { $0.fullscreenTools.verticalFraction = fraction }
            guard let self, revision == moveRevision else { return }
            if !stored { manualPosition = nil }
            dragFraction = nil
            refit()
        }
    }

    /// Leave the system menu strip reachable even while it is automatically hidden.
    /// This is overlay placement only; it never changes a fullscreen application's frame.
    private static func menuMeasurement(_ native: NSScreen) -> FullscreenMenuScreenMeasurement? {
        guard let number = native.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return .init(id: CFUUIDCreateString(nil, uuid) as String, frame: SurfaceRect(native.frame),
            rotationDegrees: CGDisplayRotation(number.uint32Value), backingScale: Double(native.backingScaleFactor),
            menuHeight: max(Double(NSStatusBar.system.thickness), Double(native.safeAreaInsets.top)))
    }

    private func presentationScreen(on screen: ScreenGeometry) -> ScreenGeometry? {
        FullscreenMenuScreenMeasurement.presentation(screen, measurements: NSScreen.screens.compactMap { Self.menuMeasurement($0) })
    }

    /// The display's own insets and unobscured wings are public geometry. Avoid the actual
    /// camera area when available; never inspect the fullscreen application's view tree.
    private func displayObstructions(on screen: ScreenGeometry) -> [SurfaceRect]? {
        let candidates = NSScreen.screens.compactMap { native in
            Self.menuMeasurement(native).map { (native: native, measurement: $0) }
        }.filter { $0.measurement.id == screen.id }
        guard candidates.count == 1, let candidate = candidates.first,
              candidate.measurement.matches(screen) else { return nil }
        let match = candidate.native
        let frame = match.frame, inset = match.safeAreaInsets
        var rectangles = [
            CGRect(x: frame.minX, y: frame.minY, width: inset.left, height: frame.height),
            CGRect(x: frame.maxX - inset.right, y: frame.minY, width: inset.right, height: frame.height),
            CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: inset.bottom)
        ]
        if inset.top > 0 {
            let top = CGRect(x: frame.minX, y: frame.maxY - inset.top, width: frame.width, height: inset.top)
            if let left = match.auxiliaryTopLeftArea, let right = match.auxiliaryTopRightArea,
               !left.isEmpty, !right.isEmpty, frame.contains(left), frame.contains(right),
               left.maxX < right.minX, left.minY <= top.minY, right.minY <= top.minY,
               left.maxY >= top.maxY, right.maxY >= top.maxY {
                rectangles.append(CGRect(x: left.maxX, y: top.minY, width: right.minX - left.maxX, height: top.height))
            } else { rectangles.append(top) }
        }
        return rectangles.filter { !$0.isEmpty }.map(SurfaceRect.init)
    }

    private func isCurrent(_ binding: UUID) -> Bool {
        guard binding == generation, window?.isVisible == true, !concealedForCapture,
              host.isRunning, !host.configuration.surfaceHidden,
              let state, permitted?() == true else { return false }
        return host.panelPresentationSettings(on: state.display).fullscreenTools.enabled
    }

    public func hide() {
        guard state != nil else { return }
        generation = UUID()
        display.interactionVisible = false; display.updateMaterial = nil; display.revealModuleID = nil
        domains?.setFullscreenInteractionVisible(false)
        (window as? ToolPanel)?.withdrawEditing()
        window?.orderOut(nil)
        window?.contentView = nil
        previousLayout = nil; previousNotes = nil
        display.boardChanged = nil
        display.selectionChanged = nil
        dragMargin.cancel()
        dragMargin.removeFromSuperview()
        (window as? ToolPanel)?.boardDrag.configure(board: nil, buttons: 0)
        manualPosition = nil; automaticPosition = nil; lastPreferred = nil; lastBinding = nil
        cutouts = []
        column = nil; dragFraction = nil; moveRevision = UUID()
        state = nil; screen = nil; controls = []
        requestOpen = nil; requestClose = nil; permitted = nil
        concealedForCapture = false
    }

    private func makePanel() -> NSPanel {
        let panel = ToolPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless],
                              backing: .buffered, defer: true)
        panel.identifier = NSUserInterfaceItemIdentifier("np.fullscreen.panel")
        panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hasShadow = true; panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.isMovable = false; panel.level = .floating
        // Legacy .none can produce empty native window captures on macOS.
        // Our screenshots exclude Host windows/selection layers in their own
        // capture filters; sharingType is not a screen-capture privacy guarantee.
        panel.sharingType = .readOnly
        panel.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces, .transient, .ignoresCycle]
        if #available(macOS 15.0, *) { panel.collectionBehavior.insert(.canJoinAllApplications) }
        return panel
    }
}

@MainActor enum FullscreenRailConstraints {
    static func install(_ content: NSView, in container: NSView, viewport: CGSize,
                        edge: SurfaceEdge, corner: FullscreenStripCorner) {
        let leading = edge == .left || (edge.isHorizontal && (corner == .topLeft || corner == .bottomLeft))
        let top = edge == .top || (!edge.isHorizontal && (corner == .topLeft || corner == .topRight))
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: viewport.width),
            content.heightAnchor.constraint(equalToConstant: viewport.height),
            leading ? content.leadingAnchor.constraint(equalTo: container.leadingAnchor)
                : content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            top ? content.topAnchor.constraint(equalTo: container.topAnchor)
                : content.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}

private extension SurfaceRect {
    init(_ rect: CGRect) { self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height) }
    var nsRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

private final class ToolHostingView: NSHostingView<EdgeSurfaceView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
}
