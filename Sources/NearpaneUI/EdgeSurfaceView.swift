import SwiftUI
import NearpaneCore
#if canImport(NearpaneVoice)
import NearpaneVoice
import NearpaneTray
#endif

private typealias ViewState<Value> = State<Value>

public struct EdgeSurfaceView: View {
    private let host: HostSession
    private let modules: EmbeddedModules?
    private let display: SurfaceDisplay?
    private let openManagement: ((String, String?) -> Void)?
    @ViewState private var scrollOffset = 0.0
    @ViewState private var localDomainSelection = DualSurfaceSelection()
    @ViewState private var localNotebookEditorSession = NotebookTextEditor.Session()
    @ViewState private var localTaskBoardSession = TaskBoardSession()
    #if canImport(NearpaneTray)
    @ViewState private var localFileBoardSession = FileBoardSession()
    #endif
    @ViewState private var fileDropTargeted = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    public init(host: HostSession, modules: EmbeddedModules? = nil,
                openManagement: ((String, String?) -> Void)? = nil) {
        self.host = host; self.modules = modules; display = nil; self.openManagement = openManagement
    }
    init(host: HostSession, modules: EmbeddedModules?, display: SurfaceDisplay,
         openManagement: ((String, String?) -> Void)? = nil) {
        self.host = host; self.modules = modules; self.display = display; self.openManagement = openManagement
    }

    private var domainSelection: DualSurfaceSelection {
        display?.domainSelection ?? modules?.domainSelection ?? localDomainSelection
    }
    private var content: PanelContent { display?.content ?? .full }
    private var eligiblePreferences: [ModulePreference] {
        DualSurfacePolicy.enabled(host.registry.preferences, content: content,
                                  fullscreen: display?.isFullscreenPresentation == true)
            .filter { preference in host.registry.manifests.contains { $0.id == preference.id } }
    }
    private var favoriteDomainIDs: Set<String> {
        Set(DualSurfacePolicy.favorites(eligiblePreferences).map(\.id))
    }
    private var selectedModuleNeedsRecovery: Bool {
        guard let id = domainSelection.activeModuleID else { return false }
        return ModulePresentation.needsRecovery(id, registry: host.registry, installation: modules?.installation)
    }
    private var captureActive: Bool {
        #if canImport(NearpaneTray)
        modules?.tray.captureSessionActive == true
        #else
        false
        #endif
    }
    @discardableResult
    private func presentDomain(_ id: String, automatic: Bool = false,
                               preservingIntent revision: UInt64? = nil) -> Bool {
        guard eligiblePreferences.contains(where: { $0.id == id }),
              !ModulePresentation.needsRecovery(id, registry: host.registry, installation: modules?.installation) else { return false }
        if automatic {
            guard !host.configuration.surfaceHidden, display?.interactionVisible != false else { return false }
            let editor = display?.notebookEditorSession ?? localNotebookEditorSession
            var busy = editor.editingDocument || modules?.blocksAutomaticBoardPresentation == true || fileDropTargeted
            #if canImport(NearpaneTray)
            busy = busy || (display?.fileBoardSession ?? localFileBoardSession).hasActiveInteraction
            #endif
            return domainSelection.presentAutomatically(id, favoriteIDs: favoriteDomainIDs,
                interactionInProgress: busy, preservingIntent: revision)
        }
        domainSelection.selectManually(id, favoriteIDs: favoriteDomainIDs)
        return true
    }

    #if canImport(NearpaneTray)
    private func acceptFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let filesEnabled = eligiblePreferences.contains { $0.id == BuiltinCatalog.files }
        guard filesEnabled, let files = modules?.fileTray else { return false }
        let selection = domainSelection
        if selection.activeModuleID == BuiltinCatalog.files {
            guard files.importDroppedFiles(providers, alreadyPresented: true) else { return false }
            selection.adoptCurrentDomain(BuiltinCatalog.files)
            return true
        }
        // Admission is not a saved file. A delayed or failed drop must not
        // replace another board (including a selection made while it loads).
        let revision = selection.manualIntentRevision
        guard files.importDroppedFiles(providers, onFirstSaved: {
            guard self.domainSelection === selection,
                  self.presentDomain(BuiltinCatalog.files, automatic: true, preservingIntent: revision) else { return }
            selection.adoptCurrentDomain(BuiltinCatalog.files)
            // The compact selector retains a transient Files key, while
            // removing the More overlay leaves the new workspace usable.
            selection.collapseOverflow()
        }) else { return false }
        fileDropTargeted = false
        return true
    }
    #endif

    private var settings: DisplaySettings {
        let id = display?.id ?? host.configuration.preferredDisplayID ?? ""
        return host.panelPresentationSettings(on: id)
    }
    private var innerMaterialStrength: Double {
        SurfaceGlassLevels(settings.glass, dark: scheme == .dark, reduceTransparency: reduceTransparency).innerMaterial
    }
    private var selectedEdge: SurfaceEdge { display?.presentationEdge ?? settings.edge ?? host.configuration.edge }

    public var body: some View {
        GeometryReader { geometry in
            let source = WorkbenchComposition(host: host, modules: modules, display: display, selection: domainSelection)
            let preferences = source.preferences
            let viewport = display?.viewport ?? WorkbenchViewport(width: geometry.size.width, height: geometry.size.height)
            let (composition, notesHeight) = source.measure(in: viewport, settings: settings, edge: selectedEdge)
            let horizontal = composition.content.isHorizontal
            let layout = composition.content
            let activeID = composition.activeModuleID
            let captureScrollAnchor = "nearpane-board-origin"
            let overflows = horizontal ? layout.contentWidth > geometry.size.width + 0.5
                : layout.contentHeight > geometry.size.height + 0.5
            let visibleLayout = layout.translated(x: horizontal && overflows ? scrollOffset : 0,
                                                  y: !horizontal && overflows ? scrollOffset : 0)
            ScrollViewReader { proxy in
                withDomainUpdates(
                    withLayoutUpdates(
                        scrollSurface(composition: composition, preferences: preferences, size: geometry.size),
                        composition: composition, visibleLayout: visibleLayout, notesHeight: notesHeight,
                        size: geometry.size, proxy: proxy, captureScrollAnchor: captureScrollAnchor),
                    activeID: activeID, proxy: proxy, captureScrollAnchor: captureScrollAnchor)
            }
        }
        .scrollIndicators(.never)
        .productAccent(host.configuration.accent)
        .nativeVerificationAccessibility()
    }

    // Opaque view boundaries keep the native scroll surface and its event
    // chains small enough for each supported SwiftUI compiler to type-check.
    private func scrollSurface(composition: DualSurfaceLayout, preferences: [ModulePreference],
                               size: CGSize) -> some View {
        let horizontal = composition.content.isHorizontal
        let layout = composition.content
        return ScrollView(horizontal ? .horizontal : .vertical) {
            moduleContents(composition: composition, preferences: preferences)
                .frame(width: horizontal ? max(size.width, layout.contentWidth) : size.width,
                       height: horizontal ? size.height : max(size.height, layout.contentHeight),
                       alignment: .topLeading)
                .id("nearpane-board-origin")
                .background {
                    GeometryReader { child in
                        let rect = child.frame(in: .named("nearpane-module-scroll"))
                        Color.clear.preference(key: SidebarScrollOffsetKey.self,
                            value: Double(horizontal ? rect.minX : rect.minY))
                    }
                }
        }
        .scrollBounceBehavior(.basedOnSize, axes: horizontal ? .horizontal : .vertical)
        .scrollIndicators(.never)
        .coordinateSpace(name: "nearpane-module-scroll")
        .onPreferenceChange(SidebarScrollOffsetKey.self) { [offset = $scrollOffset] in offset.wrappedValue = $0 }
        .accessibilityIdentifier(display?.isFullscreenPresentation == true
            ? (composition.activeModuleID == nil ? "np.fullscreen.rail" : "np.fullscreen.workspace")
            : "sidebar-module-scroll")
        .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
    }

    private func withLayoutUpdates<Surface: View>(_ surface: Surface,
        composition: DualSurfaceLayout, visibleLayout: SurfaceLayout, notesHeight: Double,
        size: CGSize, proxy: ScrollViewProxy, captureScrollAnchor: String) -> some View {
        return surface
        .onChange(of: visibleLayout, initial: true) { _, next in display?.updateMaterial?(next, notesHeight) }
        .onChange(of: notesHeight) { _, next in display?.updateMaterial?(visibleLayout, next) }
        .onChange(of: selectedEdge) { _, _ in
            scrollOffset = 0
            proxy.scrollTo(captureScrollAnchor, anchor: .topLeading)
        }
        .onChange(of: composition.overflowBoard != nil) { _, _ in
            display?.boardChanged?()
            scrollOffset = 0
            proxy.scrollTo(captureScrollAnchor, anchor: .topLeading)
        }
        .onChange(of: captureScrollAnchor) { _, target in
            proxy.scrollTo(target, anchor: .topLeading)
        }
        .onChange(of: size) { _, _ in
            if captureActive { proxy.scrollTo(captureScrollAnchor, anchor: .topLeading) }
        }
    }

    private func withDomainUpdates<Surface: View>(_ surface: Surface, activeID: String?,
        proxy: ScrollViewProxy, captureScrollAnchor: String) -> some View {
        return surface
        .onChange(of: display?.revealModuleID, initial: true) { _, id in
            if let id { presentDomain(id) }
        }
        .onChange(of: host.registry.preferences) { _, preferences in
            display?.boardChanged?()
            domainSelection.reconcile(availableModuleIDs: Set(preferences.filter(\.enabled).map(\.id)))
        }
        .onChange(of: selectedModuleNeedsRecovery, initial: true) { _, needsRecovery in
            if needsRecovery {
                domainSelection.closeDomain()
            }
        }
        .onChange(of: activeID, initial: true) { old, next in
            scrollOffset = 0
            proxy.scrollTo(captureScrollAnchor, anchor: .topLeading)
            #if canImport(NearpaneTray)
            if old == BuiltinCatalog.screenshots, next != BuiltinCatalog.screenshots {
                if display?.interactionVisible == true && display?.content != .hidden {
                    modules?.tray.endBoardCapture()
                }
                modules?.tray.dismissCaptureMenuIfIdle()
            }
            if next == BuiltinCatalog.screenshots { Task { await modules?.tray.prepareCaptureDomain() } }
            #endif
            updateDesktopExposure(activeID: next)
            if old != next { display?.selectionChanged?(next) }
        }
        .onChange(of: display?.interactionVisible) { _, _ in updateDesktopExposure(activeID: activeID) }
        .onChange(of: modules?.lyricsHeight ?? 0) { old, next in
            // The primary session receives the real playback event
            // before Host startup; secondary surfaces keep local choices.
            if display?.secondary == true, next > 0, old <= 0 {
                presentDomain(BuiltinCatalog.lyrics, automatic: true)
            }
            if next <= 0, domainSelection.activeModuleID == BuiltinCatalog.lyrics,
               !domainSelection.manuallySelected { domainSelection.closeDomain() }
        }
        #if canImport(NearpaneTray)
        .onChange(of: modules?.fileTray.importedFilesRevision ?? 0) { old, next in
            if next != old { presentDomain(BuiltinCatalog.files, automatic: true) }
        }
        .onChange(of: captureActive, initial: true) { old, active in
            if old != active { display?.boardChanged?() }
            if active {
                scrollOffset = 0
                proxy.scrollTo(captureScrollAnchor, anchor: .topLeading)
                if display?.interactionVisible != false && domainSelection.activeModuleID == BuiltinCatalog.screenshots {
                    domainSelection.adoptCurrentDomain(BuiltinCatalog.screenshots)
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $fileDropTargeted, perform: acceptFileDrop)
        #endif
    }

    private func updateDesktopExposure(activeID: String?) {
        guard let display, let id = display.id else { return }
        display.pointer?.windowPreviews?.setVisible(
            activeID == BuiltinCatalog.desktop && display.interactionVisible, on: id)
    }

    /// In a shared-height column, point the keys at the same edge as the
    /// panel. Fullscreen uses its own draggable top coordinate on every edge.
    private var columnKeyAlignment: Alignment {
        guard display?.isFullscreenPresentation != true else { return .top }
        if selectedEdge.isHorizontal { return selectedEdge == .bottom ? .bottom : .top }
        switch settings.anchor {
        case .top: return .top
        case .center: return .center
        case .bottom: return .bottom
        }
    }

    private func moduleContents(composition: DualSurfaceLayout, preferences: [ModulePreference]) -> some View {
        let layout = composition.content
        let activeID = composition.activeModuleID
        let showsOverflow = composition.overflowBoard != nil
        let selectorEdge = composition.column ?? selectedEdge
        return ZStack(alignment: .topLeading) {
            if let id = activeID, let rect = layout.frame(for: id) {
                let viewport = composition.workspaceViewport ?? rect
                let departure = composition.buttonBoard.map { WorkspaceMaterialArrival.Seam(rail: $0, workspace: rect) }
                workspaceViewport(id: id, layout: layout, rect: rect, viewport: viewport,
                                  seam: domainSelection.manuallySelected && !captureActive && !showsOverflow ? departure : nil)
                    .background(alignment: .topLeading) {
                        DomainWorkspaceInteraction(active: !showsOverflow && !domainSelection.manuallySelected) {
                            domainSelection.adoptCurrentDomain(id)
                        }
                        .frame(width: rect.width, height: rect.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("nearpane-domain-workspace-" + id)
                    .place(in: viewport)
                    .id(id)
                    .accessibilityHidden(showsOverflow)
                    .allowsHitTesting(!showsOverflow)
            }
            if let rect = composition.buttonBoard {
                DomainButtonBoard(host: host, selection: domainSelection, preferences: preferences,
                    edge: selectorEdge, thickness: selectorEdge.isHorizontal ? rect.height : rect.width,
                    settings: settings, modules: modules,
                    captureSessionActive: captureActive,
                    keyAlignment: composition.column == nil ? .top : columnKeyAlignment)
                    .place(in: rect)
                    .opacity(showsOverflow ? 0 : 1)
                    .allowsHitTesting(!showsOverflow)
                    .accessibilityHidden(showsOverflow)
            }
            if activeID == BuiltinCatalog.screenshots, !captureActive, !showsOverflow,
               let board = composition.buttonBoard {
                // The camera always starts capture. Only an idle image tray
                // offers a separate way back to the buttons, at the seam.
                let seam = TrayCollapsePlacement(board: board, column: composition.column,
                                                  horizontal: layout.isHorizontal)
                Button {
                    guard !captureActive, domainSelection.activeModuleID == BuiltinCatalog.screenshots else { return }
                    domainSelection.closeDomain()
                } label: {
                    Image(systemName: seam.symbol)
                        .font(.system(size: 11, weight: .bold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TrayCollapseStyle())
                .help("收起截图板").accessibilityLabel("收起截图板")
                .accessibilityIdentifier("tray-collapse-workspace")
                .place(in: seam.rect)
            }
            if let rect = composition.overflowBoard {
                DomainButtonOverflowBoard(host: host, selection: domainSelection, preferences: preferences,
                    edge: selectorEdge, thickness: selectorEdge.isHorizontal ? rect.height : rect.width,
                    settings: settings, modules: modules,
                    captureSessionActive: captureActive)
                    .place(in: rect)
                    .zIndex(50)
            }
        }
    }

    @ViewBuilder private func workspaceViewport(id: String, layout: SurfaceLayout,
                                                 rect: SurfaceRect, viewport: SurfaceRect,
                                                 seam: WorkspaceMaterialArrival.Seam?) -> some View {
        // Keep native scroll owners (including the text view and both trays)
        // mounted as the column appears. Only fixed-size controls need a
        // separate scroll viewport on displays shorter than the controls.
        if id == BuiltinCatalog.voice || !BuiltinCatalog.sidebarTools.contains(id) && id != BuiltinCatalog.desktop {
            ScrollView(.vertical) {
                activeWorkspace(id: id, layout: layout, seam: seam).frame(width: rect.width, height: rect.height)
            }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
        } else {
            activeWorkspace(id: id, layout: layout, seam: seam).frame(width: rect.width, height: rect.height)
        }
    }

    @ViewBuilder private func activeWorkspace(id: String, layout: SurfaceLayout,
                                              seam: WorkspaceMaterialArrival.Seam?) -> some View {
        let width = layout.isHorizontal ? layout.contentHeight : (layout.frame(for: id)?.width ?? layout.contentWidth)
        if id == BuiltinCatalog.desktop {
            desktop(horizontal: layout.isHorizontal, cardSize: layout.spaceCardSize)
        } else {
            Group {
                switch id {
                case BuiltinCatalog.voice:
                    voice
                case BuiltinCatalog.screenshots:
                    screenshots
                case BuiltinCatalog.files:
                    #if canImport(NearpaneTray)
                    if let files = modules?.fileTray {
                        FileTraySurface(files, settings: settings,
                            session: display?.fileBoardSession ?? localFileBoardSession, acceptDrop: acceptFileDrop,
                            onContentUse: { domainSelection.adoptCurrentDomain(BuiltinCatalog.files) })
                    }
                    #else
                    EmptyView()
                    #endif
                case BuiltinCatalog.tasks:
                    if let notebook = modules?.notebook {
                        TaskBoardCard(notebook: notebook, session: display?.taskBoardSession ?? localTaskBoardSession)
                    }
                case BuiltinCatalog.memo:
                    if let notebook = modules?.notebook { notes(notebook) }
                case BuiltinCatalog.lyrics:
                    #if canImport(NearpaneLyricsModule)
                    if let lyrics = modules?.lyrics {
                        HostLyricsCard(lyrics: lyrics, presented: display?.interactionVisible != false,
                            onContentUse: { domainSelection.adoptCurrentDomain(BuiltinCatalog.lyrics) })
                    }
                    #else
                    EmptyView()
                    #endif
                case BuiltinCatalog.clock:
                    clock(horizontal: layout.isHorizontal)
                default:
                    expandedModule(id, width: width)
                }
            }
            .background {
                WorkspaceMaterialArrival(seam: seam,
                    radius: SurfaceCardGeometry.radius(settings: settings, width: width, moduleID: id))
            }
            .surfaceCard(width: width, settings: settings, moduleID: id)
        }
    }

    private func notes(_ notebook: SidebarNotebook) -> some View {
        QuickNotesCard(notebook: notebook,
            editorSession: display?.notebookEditorSession ?? localNotebookEditorSession)
    }

    private func clock(horizontal: Bool) -> some View {
        Group {
            if clockVisible {
            TimelineView(.everyMinute) { tick in
                let formattedTime = LocalClock.time(tick.date)
                let visibleTime = horizontal ? horizontalClockTime(tick.date) : AttributedString(formattedTime)
                let axis = horizontal ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                axis {
                    // A narrow horizontal column shares the full sidebar height.
                    // Give its primary content a readable scale; localized AM/PM
                    // can wrap instead of shrinking the whole time to a caption.
                    Text(visibleTime)
                        .font(.system(size: horizontal ? 22 : 15, weight: horizontal ? .regular : .medium))
                        .monospacedDigit().multilineTextAlignment(.center)
                        .lineLimit(horizontal ? 2 : 1).minimumScaleFactor(horizontal ? 0.9 : 0.8)
                        .accessibilityLabel(formattedTime)
                    if !horizontal { Spacer(minLength: 0) }
                    if let id = host.configuration.clockTimeZoneID, let zone = TimeZone(identifier: id) {
                        Text(LocalClock.time(tick.date, zone: zone)).font(.system(size: 12)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(tick.date, format: .dateTime.month(.abbreviated).day()).font(.system(size: 12))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, horizontal ? 8 : 12).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            }
        }.accessibilityElement(children: .combine)
            .accessibilityIdentifier("sidebar-clock")
    }

    private func horizontalClockTime(_ date: Date) -> AttributedString {
        var time = LocalClock.attributedTime(date)
        // Allow wrapping without discarding the localized period or its order.
        // Replace separators first so Foundation's field ranges stay authoritative.
        for separator in ["\u{202F}", "\u{00A0}"] {
            while let range = time.range(of: separator) {
                time.replaceSubrange(range, with: AttributedString(" "))
            }
        }
        for run in time.runs where run.attributes.foundation.dateField == .amPM {
            time[run.range].font = .system(size: 12, weight: .regular)
            time[run.range].foregroundColor = Color(nsColor: SidebarTextColor.secondary)
        }
        return time
    }

    private func enabled(_ id: String) -> Bool {
        host.registry.preferences.first(where: { $0.id == id })?.enabled == true
    }

    @ViewBuilder private var voice: some View {
        #if canImport(NearpaneVoice)
        if let modules, host.registry.states[BuiltinCatalog.voice] == .resident {
            VoiceSurface(modules.voice, pasteboard: modules.voicePasteboard, settings: settings)
        } else { unavailableVoice }
        #else
        unavailableVoice
        #endif
    }

    private var unavailableVoice: some View {
        Text(enabled(BuiltinCatalog.voice) ? "语音模块暂不可用" : "语音模块已停用")
            .font(.caption).foregroundStyle(Color(nsColor: SidebarTextColor.secondary)).padding(8)
    }

    @ViewBuilder private var screenshots: some View {
        #if canImport(NearpaneTray)
        if let tray = modules?.tray, host.registry.states[BuiltinCatalog.screenshots] == .resident {
            // A column opening from a top/bottom preference still has a
            // vertical workspace. Fit the same two image columns we measured.
            let edge = display?.viewport?.column ?? selectedEdge
            TraySurface(tray, left: edge == .left, settings: settings, edge: edge, showsCaptureControls: false, imagesOnly: true,
                onContentUse: { domainSelection.adoptCurrentDomain(BuiltinCatalog.screenshots) })
        } else { unavailableTray }
        #else
        unavailableTray
        #endif
    }

    private var unavailableTray: some View {
        Text(enabled(BuiltinCatalog.screenshots) ? "截图托盘暂不可用" : "截图模块已停用")
            .font(.caption).foregroundStyle(Color(nsColor: SidebarTextColor.secondary)).padding(8)
    }

    private func desktop(horizontal: Bool, cardSize: SurfaceRect) -> some View {
        DesktopSurface(host: host, displayID: display?.id ?? host.configuration.preferredDisplayID,
                       enabled: enabled(BuiltinCatalog.desktop), display:display, settings:settings,
                       openPermissions: (modules?.openManagementPage ?? openManagement).map { open in
                           { open(BuiltinCatalog.desktop, "permissions") }
                       }, horizontal: horizontal, cardSize: cardSize)
    }

    private var clockVisible: Bool {
        host.isRunning && !host.configuration.surfaceHidden && display?.interactionVisible != false
    }

    private func expandedModule(_ id: String,width:Double) -> some View {
        let manifest = host.registry.manifests.first { $0.id == id }
        let projection = host.bus.moduleSnapshots[id]?.snapshot
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(manifest?.name ?? "Sample").font(.callout)
                Spacer()
                Button { domainSelection.closeDomain() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("关闭模块").accessibilityIdentifier("nearpane-module-close")
            }
            ScrollView {
                if id == BuiltinCatalog.clock {
                    if clockVisible { ClockDetails(host: host) }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(projection?.message ?? "Module unavailable.").font(.callout)
                        Text("Sample refreshes: \(projection?.refreshCount ?? 0)").font(.caption).monospacedDigit()
                        Button("Refresh sample") { Task { await host.handle(.module(id, .refresh)) } }
                        Text("This is a Host lifecycle sample. Module data remains owned by its future adapter.")
                            .font(.caption2).foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                    }
                }
            }
            .scrollIndicators(.never)
            Spacer(minLength: 0)
        }
        .padding(settings.points(.modulePadding,in:width))
        .background {
            RoundedRectangle(cornerRadius:settings.measures[.cornerRadius]?.points(in:width) ?? 10)
                .fill(.regularMaterial).opacity(innerMaterialStrength)
        }
        .overlay(RoundedRectangle(cornerRadius:settings.measures[.cornerRadius]?.points(in:width) ?? 10)
            .stroke(.secondary.opacity(0.2 * innerMaterialStrength)))
        .shadow(color: .black.opacity(0.12 * innerMaterialStrength), radius: 8, y: 3)
    }
}

/// A short material response from the keys toward the selected workspace.
/// Never move or duplicate the controls, scroll owners, or native hit surface.
private struct WorkspaceMaterialArrival: View {
    enum Seam: Sendable {
        case top, bottom, left, right

        init(rail: SurfaceRect, workspace: SurfaceRect) {
            if rail.x + rail.width <= workspace.x { self = .left }
            else if workspace.x + workspace.width <= rail.x { self = .right }
            else if rail.y < workspace.y { self = .top }
            else { self = .bottom }
        }

        var points: (start: UnitPoint, end: UnitPoint) {
            switch self {
            case .top: (.top, .bottom)
            case .bottom: (.bottom, .top)
            case .left: (.leading, .trailing)
            case .right: (.trailing, .leading)
            }
        }
        var horizontal: Bool { self == .left || self == .right }
    }

    var seam: Seam?
    var radius: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var finished = false

    var body: some View {
        let direction = seam ?? .top
        let enabled = seam != nil && !reduceMotion && !reduceTransparency && contrast != .increased
        LinearGradient(stops: [
            .init(color: (scheme == .dark ? Color.white : Color.black).opacity(0.07), location: 0),
            .init(color: .clear, location: 0.8)
        ], startPoint: direction.points.start, endPoint: direction.points.end)
        .scaleEffect(x: direction.horizontal && !finished ? 0.33 : 1,
                     y: !direction.horizontal && !finished ? 0.33 : 1,
                     anchor: direction.points.start)
        .opacity(enabled && !finished ? 1 : 0)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task { [enabled] in
            guard enabled else { finished = true; return }
            withAnimation(.easeOut(duration: 0.18)) { finished = true }
        }
    }
}

private struct SidebarScrollOffsetKey: PreferenceKey {
    static let defaultValue = 0.0
    static func reduce(value: inout Double, nextValue: () -> Double) { value = nextValue() }
}

private extension View {
    func place(in rect: SurfaceRect) -> some View {
        frame(width: rect.width, height: rect.height, alignment: .topLeading)
            .clipped().offset(x: rect.x, y: rect.y)
            .accessibilitySortPriority(-rect.y - rect.x)
    }
}

private struct TrayCollapseStyle: ButtonStyle {
    @ViewState private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(hovered || configuration.isPressed ? Color.primary : Color.secondary)
            .background(Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.16 : (hovered ? 0.08 : 0))))
            .onHover { hovered = $0 }
    }
}

/// Use the gutter and adjacent six-point insets, never a thumbnail or camera.
struct TrayCollapsePlacement {
    let rect: SurfaceRect
    let symbol: String

    init(board: SurfaceRect, column: SurfaceEdge?, horizontal: Bool) {
        let gap = DualSurfacePolicy.boardGap
        if column != nil || horizontal {
            let right = column == .right
            let x = right ? board.x - gap : board.x + board.width
            rect = SurfaceRect(x: x - 6, y: board.y + (board.height - 44) / 2,
                               width: gap + 12, height: 44)
            symbol = right ? "chevron.right" : "chevron.left"
        } else {
            rect = SurfaceRect(x: board.x + (board.width - 44) / 2, y: board.y + board.height - 6,
                               width: 44, height: gap + 12)
            symbol = "chevron.up"
        }
    }
}
