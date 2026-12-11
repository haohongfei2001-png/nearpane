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
    private func presentDomain(_ id: String, automatic: Bool = false) {
        guard eligiblePreferences.contains(where: { $0.id == id }),
              !ModulePresentation.needsRecovery(id, registry: host.registry, installation: modules?.installation) else { return }
        if automatic {
            _ = domainSelection.presentAutomatically(id, favoriteIDs: favoriteDomainIDs)
        } else {
            domainSelection.selectManually(id, favoriteIDs: favoriteDomainIDs)
        }
    }

    #if canImport(NearpaneTray)
    private func acceptFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let filesEnabled = eligiblePreferences.contains { $0.id == BuiltinCatalog.files }
        guard filesEnabled, let files = modules?.fileTray else { return false }
        guard files.importDroppedFiles(providers) else { return false }
        presentDomain(BuiltinCatalog.files)
        domainSelection.collapseOverflow()
        return true
    }
    #endif

    private var settings: DisplaySettings {
        let id = display?.id ?? host.configuration.preferredDisplayID ?? ""
        var settings = host.panelPresentationSettings(on: id)
        if display?.usesDefaultExpandedRim == true { settings.glass.rimWidth = nil }
        return settings
    }
    private var innerMaterialStrength: Double {
        SurfaceGlassLevels(settings.glass, dark: scheme == .dark, reduceTransparency: reduceTransparency).innerMaterial
    }
    private var selectedEdge: SurfaceEdge { display?.presentationEdge ?? settings.edge ?? host.configuration.edge }

    public var body: some View {
        GeometryReader { geometry in
            let horizontal = selectedEdge.isHorizontal
            let preferences = eligiblePreferences
            let notesEnabled = domainSelection.activeModuleID == BuiltinCatalog.memo &&
                preferences.contains { $0.id == BuiltinCatalog.memo }
            let notesHeight = notesEnabled
                ? (modules?.notebook.sidebarHeight(width: horizontal ? 240 : geometry.size.width) ?? 112) : 112
            // Measure against the available work area, not the window's previous
            // content-sized frame. Selection and content growth cannot shrink-loop.
            let composition = DualSurfaceLayout(
                width: horizontal ? (display?.referenceWidth ?? geometry.size.width) : geometry.size.width,
                height: horizontal ? geometry.size.height : (display?.referenceHeight ?? geometry.size.height),
                settings: settings, content: content,
                enabledModuleIDs: preferences.map(\.id), favoriteButtonCount: favoriteDomainIDs.count,
                activeModuleID: selectedModuleNeedsRecovery ? nil : domainSelection.activeModuleID,
                overflowExpanded: domainSelection.overflowExpanded,
                showsActiveOverflowButton: DualSurfacePolicy.activeOverflowModuleID(preferences,
                    activeModuleID: domainSelection.activeModuleID) != nil,
                captureSessionActive: captureActive,
                voiceCompact: modules?.voiceCompact ?? false, trayRows: modules?.trayRowCount ?? 0,
                trayImageCount: modules?.trayImageCount ?? 0,
                trayFeedbackHeight: modules?.trayFeedbackHeight ?? 0,
                fileRows: modules?.fileRows ?? 0, fileFeedbackHeight: modules?.fileFeedbackHeight ?? 0,
                lyricsHeight: modules?.lyricsHeight ?? 0, notesHeight: notesHeight,
                notesMinimumHeight: notesEnabled ? (modules?.notebook.sidebarMinimumHeight ?? 80) : 80,
                voiceMinimumHeight: modules?.voiceMinimumHeight ?? 80, edge: selectedEdge,
                spaceCount: display?.spaceCountResolved == true ? (display?.spaceCount ?? 0) : 0,
                displayAspectRatio: display?.displayAspectRatio ?? 16.0 / 9.0)
            let layout = composition.content
            let activeID = composition.activeModuleID
            let captureHeaderClipped = horizontal
                ? layout.screenshots.x + layout.screenshots.width > geometry.size.width + 0.5
                    || layout.screenshots.y + WorkbenchVisualPolicy.captureControlsHeight > geometry.size.height + 0.5
                : layout.screenshots.y + WorkbenchVisualPolicy.captureControlsHeight > geometry.size.height + 0.5
            let captureScrollAnchor = captureActive && activeID == BuiltinCatalog.screenshots
                && composition.overflowBoard == nil && captureHeaderClipped
                ? BuiltinCatalog.screenshots : "nearpane-board-origin"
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
        let horizontal = selectedEdge.isHorizontal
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
        .scrollDisabled(captureActive)
        .scrollIndicators(.never)
        .coordinateSpace(name: "nearpane-module-scroll")
        .onPreferenceChange(SidebarScrollOffsetKey.self) { [offset = $scrollOffset] in offset.wrappedValue = $0 }
        .accessibilityIdentifier("sidebar-module-scroll")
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
                modules?.tray.dismissCaptureMenuIfIdle()
            }
            if next == BuiltinCatalog.screenshots { Task { await modules?.tray.prepareCaptureDomain() } }
            #endif
            updateDesktopExposure(activeID: next)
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
        .onChange(of: captureActive, initial: true) { _, active in
            if active {
                scrollOffset = 0
                proxy.scrollTo(captureScrollAnchor, anchor: .topLeading)
                presentDomain(BuiltinCatalog.screenshots, automatic: true)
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

    private func moduleContents(composition: DualSurfaceLayout, preferences: [ModulePreference]) -> some View {
        let layout = composition.content
        let activeID = composition.activeModuleID
        let showsOverflow = composition.overflowBoard != nil
        return ZStack(alignment: .topLeading) {
            if let id = activeID, let rect = layout.frame(for: id) {
                activeWorkspace(id: id, layout: layout)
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
                    .place(in: rect)
                    .id(id)
                    .accessibilityHidden(showsOverflow)
                    .allowsHitTesting(!showsOverflow)
            }
            if let rect = composition.buttonBoard {
                DomainButtonBoard(host: host, selection: domainSelection, preferences: preferences,
                    edge: selectedEdge, thickness: selectedEdge.isHorizontal ? rect.height : rect.width,
                    settings: settings, modules: modules,
                    captureSessionActive: captureActive, openManagement: openManagement)
                    .place(in: rect)
                    .opacity(showsOverflow ? 0 : 1)
                    .allowsHitTesting(!showsOverflow)
                    .accessibilityHidden(showsOverflow)
            }
            if let rect = composition.overflowBoard {
                DomainButtonOverflowBoard(host: host, selection: domainSelection, preferences: preferences,
                    edge: selectedEdge, thickness: selectedEdge.isHorizontal ? rect.height : rect.width,
                    settings: settings, modules: modules,
                    captureSessionActive: captureActive, openManagement: openManagement)
                    .place(in: rect)
                    .zIndex(50)
            }
        }
    }

    @ViewBuilder private func activeWorkspace(id: String, layout: SurfaceLayout) -> some View {
        let width = layout.isHorizontal ? layout.contentHeight : layout.contentWidth
        if id == BuiltinCatalog.desktop {
            desktop(horizontal: layout.isHorizontal, cardSize: layout.spaceCardSize)
        } else {
            Group {
                switch id {
                case BuiltinCatalog.voice:
                    voice.contextMenu {
                        Button("语音仓库…") { modules?.openManagementPage?(id, "library") }
                        Button("语音设置…") { modules?.openManagementPage?(id, nil) }
                    }
                case BuiltinCatalog.screenshots:
                    screenshots.contextMenu {
                        Button("截图仓库…") { modules?.openManagementPage?(id, "library") }
                        Button("截图设置…") { modules?.openManagementPage?(id, nil) }
                    }
                case BuiltinCatalog.files:
                    #if canImport(NearpaneTray)
                    if let files = modules?.fileTray {
                        FileTraySurface(files, settings: settings, acceptDrop: acceptFileDrop,
                            onContentUse: { domainSelection.adoptCurrentDomain(BuiltinCatalog.files) })
                    }
                    #else
                    EmptyView()
                    #endif
                case BuiltinCatalog.tasks:
                    if let notebook = modules?.notebook { TaskBoardCard(notebook: notebook) }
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
            .surfaceCard(width: width, settings: settings, moduleID: id)
        }
    }

    private func notes(_ notebook: SidebarNotebook) -> some View {
        QuickNotesCard(notebook: notebook,
            editorSession: display?.notebookEditorSession ?? localNotebookEditorSession) { record in
            modules?.openManagementPage?(BuiltinCatalog.memo, record.map { "record:" + $0.uuidString } ?? "library")
        }
    }

    private func clock(horizontal: Bool) -> some View {
        Button { modules?.openManagementPage?(BuiltinCatalog.clock, nil) } label: {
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
        }.buttonStyle(.plain).accessibilityLabel("时钟")
            .accessibilityIdentifier("sidebar-clock").help("时钟与时区")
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
            TraySurface(tray, left: selectedEdge == .left, settings: settings, edge: selectedEdge, showsCaptureControls: true,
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

/// A single restore control remains reachable when the normal workspace is folded.
struct FoldedSurfaceButton: View {
    let host: HostSession
    let modules: EmbeddedModules?
    let display: SurfaceDisplay
    let open: () -> Void

    var body: some View {
        let settings = host.panelPresentationSettings(on: display.id ?? "")
        SidebarToolRail(tools: [.restore],
            edge: settings.edge ?? host.configuration.edge, modules: modules, settings: settings,
            identifierPrefix: "np.sidebar.open.", firstEntryIdentifier: "nearpane-open-panel") { _ in
                open()
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("精简侧栏")
            .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
            .productAccent(host.configuration.accent)
            .nativeVerificationAccessibility()
    }
}
