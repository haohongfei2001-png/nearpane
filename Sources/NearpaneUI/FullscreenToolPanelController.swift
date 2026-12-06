import AppKit
import SwiftUI
import QuartzCore
import NearpaneCore
#if canImport(NearpaneVoice)
import NearpaneVoice
import NearpaneTray
#endif

private final class ToolPanel: NSPanel {
    var permitInteraction: (() -> Bool)?
    var interactionInvalidated: (() -> Void)?
    private var editingWasRequested = false
    override var canBecomeKey: Bool { editingWasRequested && permitInteraction?() == true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type != .appKitDefined && event.type != .systemDefined && event.type != .applicationDefined {
            guard permitInteraction?() == true else { interactionInvalidated?(); return }
        }
        if event.type == .leftMouseDown, let content = contentView {
            var target = content.hitTest(content.convert(event.locationInWindow, from: nil))
            while let view = target {
                let editor = (view as? NSTextView).map { $0.isEditable } == true ||
                    (view as? NSTextField).map { $0.isEditable && $0.isEnabled } == true
                if editor {
                    editingWasRequested = true
                    makeKey(); makeFirstResponder(view)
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
    let tools: [FullscreenToolKind]
    let edge: SurfaceEdge
    let corner: FullscreenStripCorner
}

/// Rail and full boards are states of one panel. The existing Host owns all business lifetimes.
@MainActor public final class FullscreenToolPanelController {
    private let host: HostSession
    private let domains: EmbeddedModules?
    public private(set) var window: NSPanel?
    private var state: ToolPresentation?
    private var screen: ScreenGeometry?
    private var controls: [SurfaceRect] = []
    private var generation = UUID()
    private var requestOpen: ((FullscreenToolKind) -> Void)?
    private var requestClose: (() -> Void)?
    private var permitted: (() -> Bool)?
    private let display = SurfaceDisplay()
    private var presentedLayout: SurfaceLayout?
    private var presentedNotesHeight: Double?
    private var placementTarget: SurfaceRect?
    private var refitScheduled = false
    private var concealedForCapture = false

    public init(host: HostSession, domains: EmbeddedModules?) {
        self.host = host
        self.domains = domains
    }

    public func show(on screen: ScreenGeometry, expanded: FullscreenToolKind?, presentationID: UUID? = nil,
                     confirmedControls: [SurfaceRect] = [], concealedForCapture: Bool = false,
                     permitInteraction: @escaping () -> Bool = { true },
                     open: @escaping (FullscreenToolKind) -> Void, close: @escaping () -> Void) {
        let screen = presentationScreen(on: screen)
        guard let cutouts = displayObstructions(on: screen) else { hide(); return }
        let obstructions = confirmedControls + cutouts
        let settings = settings(on: screen.id)
        guard host.isRunning, !host.configuration.surfaceHidden, let domains, permitInteraction(),
              let workspace = workspace(on: screen, settings: settings, domains: domains) else { hide(); return }
        let tools = workspace.visibleModuleIDs.compactMap(FullscreenToolKind.init(moduleID:))
        guard let frame = settings.fullscreenToolFrame(on: screen, expanded: expanded != nil, count: tools.count,
                  confirmedControls: obstructions, workspace: workspace) else { hide(); return }
        let next = ToolPresentation(display: screen.id, presentationID: presentationID, expanded: expanded,
                                    tools: tools, edge: settings.edge ?? .right, corner: settings.fullscreenTools.corner)
        let panel = window ?? makePanel()
        window = panel
        requestOpen = open; requestClose = close; permitted = permitInteraction
        let prior = state
        let geometryChanged = self.screen != screen || controls != obstructions
        self.screen = screen; controls = obstructions
        self.concealedForCapture = concealedForCapture
        display.id = screen.id; display.primaryID = screen.id
        display.presentationEdge = next.edge
        display.isFullscreenPresentation = true
        display.referenceHeight = workspace.viewportHeight
        display.referenceWidth = workspace.width
        display.content = .toolsOnly; display.secondary = false; display.sizeForm = .full
        display.spaceCount = 0; display.spaceCountResolved = true
        if state != next || geometryChanged {
            state = next
            generation = UUID()
            let binding = generation
            display.revealModuleID = expanded?.moduleID
            let view = FullscreenToolPanelView(host: host, domains: domains, state: next, display: display,
                permit: { [weak self] in self?.isCurrent(binding) == true },
                open: { [weak self] tool in
                    guard let self, isCurrent(binding) else { return }
                    requestOpen?(tool)
                }, close: { [weak self] in
                    guard let self, isCurrent(binding) else { return }
                    requestClose?()
                })
            let content = ToolHostingView(rootView: view)
            content.sizingOptions = []
            content.translatesAutoresizingMaskIntoConstraints = false
            let container = NSView()
            container.wantsLayer = true
            container.layer?.cornerCurve = .continuous
            container.layer?.cornerRadius = FullscreenRailMetrics.cornerRadius
            container.layer?.masksToBounds = true
            presentedLayout = workspace.content
            presentedNotesHeight = nil
            display.updateMaterial = { [weak self] layout, notesHeight in
                guard let self, binding == generation, state?.expanded != nil else { return }
                let changed = presentedLayout?.contentHeight != layout.contentHeight ||
                    presentedLayout?.contentWidth != layout.contentWidth || presentedNotesHeight != notesHeight
                presentedLayout = layout; presentedNotesHeight = notesHeight
                if changed { scheduleRefit(binding: binding) }
            }
            container.addSubview(content)
            if next.expanded == nil {
                // Keep the rail at its final size and screen-facing corner while
                // the same panel shrinks. Filling the intermediate window lets
                // the ScrollView's leading content drift with its moving edge.
                FullscreenRailConstraints.install(content, in: container, viewport: frame.nsRect.size,
                    edge: next.edge, corner: next.corner)
            } else {
                NSLayoutConstraint.activate([
                    content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    content.topAnchor.constraint(equalTo: container.topAnchor),
                    content.bottomAnchor.constraint(equalTo: container.bottomAnchor)
                ])
            }
            panel.contentView = container
            container.layoutSubtreeIfNeeded()
            if let panel = panel as? ToolPanel {
                panel.withdrawEditing()
                panel.permitInteraction = { [weak self] in self?.isCurrent(binding) == true }
                panel.interactionInvalidated = { [weak self] in self?.hide() }
            }
        }
        let changesState = prior?.expanded != next.expanded && prior?.display == next.display &&
            prior?.edge == next.edge && prior?.corner == next.corner && prior?.presentationID == next.presentationID
        let animate = changesState && panel.isVisible && !concealedForCapture && !captureIsActive &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        place(frame, animate: animate)
        panel.contentView?.layoutSubtreeIfNeeded()
        // A pixel capture temporarily conceals this same surface, retaining expanded
        // state and controls. It never closes or recreates the capture session.
        panel.alphaValue = concealedForCapture ? 0 : 1
        panel.ignoresMouseEvents = concealedForCapture
        if !panel.isVisible { panel.orderFront(nil) }
        display.interactionVisible = panel.isVisible && !concealedForCapture
        domains.setFullscreenInteractionVisible(panel.isVisible)
    }

    private func settings(on id: String) -> DisplaySettings {
        var settings = host.panelPresentationSettings(on: id)
        settings.edge = settings.edge ?? host.configuration.edge
        return settings
    }

    private var captureIsActive: Bool {
        #if canImport(NearpaneTray)
        domains?.tray.captureSessionActive == true
        #else
        false
        #endif
    }

    private func place(_ frame: SurfaceRect, animate: Bool = false) {
        guard let window else { return }
        // Module layout and exposure publish again while AppKit is interpolating.
        // Reapplying the same destination without animation would snap an opening
        // transition to its last frame on the next run-loop turn.
        guard placementTarget != frame || !window.isVisible else { return }
        placementTarget = frame
        guard window.frame != frame.nsRect else { return }
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = FullscreenRailMetrics.transitionDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().setFrame(frame.nsRect, display: true)
            }
        } else { window.setFrame(frame.nsRect, display: true) }
    }

    private func scheduleRefit(binding: UUID) {
        guard !refitScheduled else { return }
        refitScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            refitScheduled = false
            guard binding == generation, let screen, let state, let domains,
                  state.expanded != nil, permitted?() == true else { return }
            let settings = settings(on: screen.id)
            guard let workspace = workspace(on: screen, settings: settings, domains: domains),
                  let frame = settings.fullscreenToolFrame(on: screen, expanded: true, count: state.tools.count,
                      confirmedControls: controls, workspace: workspace) else { return }
            display.referenceHeight = workspace.viewportHeight
            display.referenceWidth = workspace.width
            place(frame)
        }
    }

    /// Leave the system menu strip reachable even while it is automatically hidden.
    /// This is overlay placement only; it never changes a fullscreen application's frame.
    private func presentationScreen(on screen: ScreenGeometry) -> ScreenGeometry {
        guard let native = NSScreen.screens.first(where: { $0.frame == screen.frame.nsRect }) else { return screen }
        let menuHeight = max(Double(NSStatusBar.system.thickness), Double(native.safeAreaInsets.top))
        let top = min(screen.visibleFrame.y + screen.visibleFrame.height, screen.frame.y + screen.frame.height - menuHeight)
        let safe = SurfaceRect(x: screen.visibleFrame.x, y: screen.visibleFrame.y,
                               width: screen.visibleFrame.width, height: max(0, top - screen.visibleFrame.y))
        return ScreenGeometry(id: screen.id, frame: screen.frame, visibleFrame: safe)
    }

    /// The display's own insets and unobscured wings are public geometry. Avoid the actual
    /// camera area when available; never inspect the fullscreen application's view tree.
    private func displayObstructions(on screen: ScreenGeometry) -> [SurfaceRect]? {
        guard let match = NSScreen.screens.first(where: { candidate in
            guard candidate.frame == screen.frame.nsRect,
                  let n = candidate.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue() else { return false }
            return CFUUIDCreateString(nil, uuid) as String == screen.id
        }) else { return nil }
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

    private func workspace(on screen: ScreenGeometry, settings: DisplaySettings, domains: EmbeddedModules) -> FullscreenWorkspaceLayout? {
        let enabled = host.registry.preferences.filter { preference in
            preference.enabled && host.registry.manifests.contains { $0.id == preference.id }
        }.map(\.id)
        let showsNotebook = enabled.contains(BuiltinCatalog.memo)
        let noteWidth = settings.edge?.isHorizontal == true ? 240
            : WorkbenchVisualPolicy.width(in: screen.visibleFrame.width, settings: settings)
        return FullscreenWorkspaceLayout(on: screen, settings: settings,
            enabledModuleIDs: enabled, pinnedCount: host.registry.pinnedModules.count,
            expandedSample: host.registry.expandedID != nil,
            voiceCompact: domains.voiceCompact, trayRows: domains.trayRowCount,
            trayFeedbackHeight: domains.trayFeedbackHeight, fileRows: domains.fileRows, fileFeedbackHeight: domains.fileFeedbackHeight, lyricsHeight: domains.lyricsHeight,
            notesHeight: showsNotebook ? domains.notebook.sidebarHeight(width: noteWidth) : 44,
            notesMinimumHeight: showsNotebook ? domains.notebook.sidebarMinimumHeight : 80,
            voiceMinimumHeight: domains.voiceMinimumHeight, usage: domains.sidebarUsage)
    }

    private func isCurrent(_ binding: UUID) -> Bool {
        guard binding == generation, window?.isVisible == true, !concealedForCapture,
              host.isRunning, !host.configuration.surfaceHidden,
              let state, let screen, let domains, permitted?() == true else { return false }
        let prefs = host.configuration.displays[state.display]?.fullscreenTools ?? .init()
        return prefs.enabled && workspace(on: screen, settings: settings(on: state.display), domains: domains) != nil
    }

    public func hide() {
        guard state != nil else { return }
        generation = UUID()
        display.interactionVisible = false; display.updateMaterial = nil; display.revealModuleID = nil
        domains?.setFullscreenInteractionVisible(false)
        (window as? ToolPanel)?.withdrawEditing()
        window?.orderOut(nil)
        window?.contentView = nil
        presentedLayout = nil; presentedNotesHeight = nil
        placementTarget = nil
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

private final class ToolHostingView: NSHostingView<FullscreenToolPanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
}

private struct FullscreenToolPanelView: View {
    let host: HostSession
    let domains: EmbeddedModules, state: ToolPresentation
    let display: SurfaceDisplay
    let permit: @MainActor () -> Bool
    let open: (FullscreenToolKind) -> Void, close: () -> Void

    private var settings: DisplaySettings { host.panelPresentationSettings(on: state.display) }
    private var activeCapture: Bool {
        #if canImport(NearpaneTray)
        domains.tray.captureSessionActive
        #else
        false
        #endif
    }
    private var collapseGlyph: String {
        switch state.edge {
        case .left: "chevron.left"
        case .right: "chevron.right"
        case .top: "chevron.up"
        case .bottom: "chevron.down"
        }
    }

    var body: some View {
        Group {
            if state.expanded != nil {
                VStack(spacing: 0) {
                    if state.edge != .bottom { collapseRow }
                    EdgeSurfaceView(host: host, modules: domains, display: display)
                    if state.edge == .bottom { collapseRow }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("全屏工具板")
                .accessibilityIdentifier("np.fullscreen.workspace")
            } else {
                let horizontal = state.edge.isHorizontal
                let layout = horizontal ? AnyLayout(HStackLayout(spacing: FullscreenRailMetrics.gap))
                    : AnyLayout(VStackLayout(spacing: FullscreenRailMetrics.gap))
                ScrollViewReader { reader in
                    ScrollView(horizontal ? .horizontal : .vertical) {
                        layout {
                            ForEach(state.tools, id: \.rawValue) { tool in railControl(tool).id(tool.rawValue) }
                        }.padding(FullscreenRailMetrics.padding)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDisabled(activeCapture)
                    .onChange(of: activeCapture, initial: true) { _, active in
                        if active { DispatchQueue.main.async { reader.scrollTo(FullscreenToolKind.capture.rawValue, anchor: .center) } }
                    }
                }
                .background { SurfaceGlass(radius: FullscreenRailMetrics.cornerRadius, settings: settings.glass) }
                .accessibilityElement(children: .contain).accessibilityLabel("全屏精简侧栏")
                .accessibilityIdentifier("np.fullscreen.rail")
                #if canImport(NearpaneTray)
                .trayCaptureControlLevel(active: activeCapture)
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .disabled(!display.interactionVisible)
        .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
        .productAccent(host.configuration.accent)
        .nativeVerificationAccessibility()
    }

    private var collapseRow: some View {
        HStack(spacing: 0) {
            if state.edge != .left { Spacer(minLength: 0) }
            Button { if permit() { close() } } label: {
                Image(systemName: collapseGlyph)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: FullscreenRailMetrics.controlSide, height: FullscreenRailMetrics.controlSide)
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(FullscreenRailButtonStyle())
            .background { SurfaceGlass(radius: 10, settings: settings.glass) }
            .help("收起为精简侧栏").accessibilityLabel("收起为精简侧栏")
            .accessibilityIdentifier("np.fullscreen.close")
            if state.edge == .left { Spacer(minLength: 0) }
        }.padding(.horizontal, FullscreenRailMetrics.padding)
            .frame(height: FullscreenWorkspaceLayout.headerHeight)
    }

    @ViewBuilder private func railControl(_ tool: FullscreenToolKind) -> some View {
        #if canImport(NearpaneTray)
        if tool == .capture, activeCapture {
            TrayCaptureCancelControl(module: domains.tray, size: FullscreenRailMetrics.controlSide, permitsAction: permit)
        } else { openControl(tool) }
        #else
        openControl(tool)
        #endif
    }

    private func openControl(_ tool: FullscreenToolKind) -> some View {
        let identity: (String, String) = switch tool {
        case .capture: ("camera", "截图板")
        case .lyrics: ("music.note", "音乐板")
        case .voice: ("waveform", "语音板")
        case .notes: ("square.and.pencil", "记事本")
        case .tasks: ("checklist", "待办板")
        case .files: ("doc.on.doc", "文件板")
        case .clock: ("clock", "时钟")
        case .workspace: ("rectangle.stack", "工具板")
        }
        return Button { if permit() { open(tool) } } label: {
            Image(systemName: identity.0).font(.system(size: 16, weight: .regular))
                .frame(width: FullscreenRailMetrics.controlSide, height: FullscreenRailMetrics.controlSide)
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.buttonStyle(FullscreenRailButtonStyle())
            .help("展开" + identity.1).accessibilityLabel("展开" + identity.1)
            .accessibilityIdentifier("np.fullscreen.open." + tool.rawValue)
    }
}

private struct FullscreenRailButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.primary.opacity(configuration.isPressed ? 0.14 : 0.045))
        }
    }
}
