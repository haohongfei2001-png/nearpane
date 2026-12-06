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
    private var protectsFullscreenCapture: Bool {
        #if canImport(NearpaneTray)
        display?.isFullscreenPresentation == true && modules?.tray.captureSessionActive == true
        #else
        false
        #endif
    }

    public var body: some View {
        GeometryReader { geometry in
            let horizontal = selectedEdge.isHorizontal
            let notesEnabled = enabled(BuiltinCatalog.memo)
            let notesHeight = notesEnabled
                ? (modules?.notebook.sidebarHeight(width: horizontal ? 240 : geometry.size.width) ?? 80) : 80
            let notesMinimumHeight = notesEnabled ? (modules?.notebook.sidebarMinimumHeight ?? 80) : 80
            let layout = LayoutComposer.compose(width: horizontal ? (display?.referenceWidth ?? geometry.size.width) : geometry.size.width,
                height: horizontal ? geometry.size.height : (display?.referenceHeight ?? geometry.size.height),
                pinnedCount: display?.secondary == true ? 0 : host.registry.pinnedModules.count,
                expanded: host.registry.expandedID != nil, settings: settings, content: display?.content ?? .full,
                voiceEnabled: enabled(BuiltinCatalog.voice), trayEnabled: enabled(BuiltinCatalog.screenshots),
                referenceHeight: display?.referenceHeight, voiceCompact: modules?.voiceCompact ?? false,
                trayRows: modules?.trayRowCount(horizontal: horizontal) ?? 0, trayFeedbackHeight: modules?.trayFeedbackHeight ?? 0, fileRows: modules?.fileRows ?? 0, fileFeedbackHeight: modules?.fileFeedbackHeight ?? 0,
                lyricsHeight: modules?.lyricsHeight ?? 0,
                notesHeight: notesHeight, notesMinimumHeight: notesMinimumHeight, voiceMinimumHeight: modules?.voiceMinimumHeight ?? 80,
                toolOrder: host.registry.preferences.filter(\.enabled).map(\.id),
                edge: selectedEdge, spaceCount: display?.spaceCountResolved == true ? (display?.spaceCount ?? 0) : 0,
                displayAspectRatio: display?.displayAspectRatio ?? 16.0 / 9.0,
                usage: modules?.sidebarUsage ?? .init())
            let overflows = horizontal ? layout.contentWidth > geometry.size.width + 0.5
                : layout.contentHeight > geometry.size.height + 0.5
            let visibleLayout = layout.translated(x: horizontal && overflows ? scrollOffset : 0,
                                                  y: !horizontal && overflows ? scrollOffset : 0)
            // Each module owns its material. The gaps have no full-sidebar shell.
            ScrollViewReader { reader in
                ScrollView(horizontal ? .horizontal : .vertical) {
                    moduleContents(layout: layout, width: horizontal ? geometry.size.height : geometry.size.width)
                        .frame(width: horizontal ? max(geometry.size.width, layout.contentWidth) : geometry.size.width,
                               height: horizontal ? geometry.size.height : max(geometry.size.height, layout.contentHeight),
                               alignment: .topLeading)
                        .background {
                            GeometryReader { content in
                                let rect = content.frame(in: .named("nearpane-module-scroll"))
                                Color.clear.preference(key: SidebarScrollOffsetKey.self,
                                    value: Double(horizontal ? rect.minX : rect.minY))
                            }
                        }
                        .overlayScrollbars()
                }
                // A fitted sidebar stays aligned with its material while its
                // child trays scroll. Oversized sidebars still scroll normally.
                .scrollBounceBehavior(.basedOnSize, axes: horizontal ? .horizontal : .vertical)
                .scrollIndicators(.hidden, axes: .vertical)
                .scrollIndicators(overflows ? .automatic : .hidden, axes: .horizontal)
                .scrollDisabled(protectsFullscreenCapture)
                .coordinateSpace(name: "nearpane-module-scroll")
                .onPreferenceChange(SidebarScrollOffsetKey.self) { [offset = $scrollOffset] value in
                    offset.wrappedValue = value
                }
                .accessibilityIdentifier("sidebar-module-scroll")
                .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .clipped()
                .onChange(of: visibleLayout, initial: true) { _, next in
                    display?.updateMaterial?(next, notesHeight)
                }
                .onChange(of: notesHeight) { _, next in display?.updateMaterial?(visibleLayout, next) }
                .onChange(of: selectedEdge) { _, _ in scrollOffset = 0 }
                .onChange(of: display?.revealModuleID, initial: true) { _, id in
                    guard let id = protectsFullscreenCapture ? BuiltinCatalog.screenshots : id else { return }
                    // Rail entries reveal the original board, never a preview or a second domain.
                    DispatchQueue.main.async { reader.scrollTo(id, anchor: horizontal ? .leading : .top) }
                }
                .onChange(of: protectsFullscreenCapture, initial: true) { _, active in
                    guard display?.isFullscreenPresentation == true else { return }
                    // An active selector cannot strand the real three-mode cancel control
                    // outside the outer viewport. Restore the requested board after exit.
                    guard let id = active ? BuiltinCatalog.screenshots : display?.revealModuleID else { return }
                    DispatchQueue.main.async { reader.scrollTo(id, anchor: horizontal ? .leading : .top) }
                }
                #if canImport(NearpaneTray)
                .contentShape(Rectangle())
                .simultaneousGesture(SpatialTapGesture().onEnded { event in
                    let r = visibleLayout.screenshots
                    if !CGRect(x: r.x, y: r.y, width: r.width, height: r.height).contains(event.location) {
                        modules?.tray.dismissCaptureMenuIfIdle()
                    }
                })
                #endif
            }
        }
        .productAccent(host.configuration.accent)
        .nativeVerificationAccessibility()
    }

    private func moduleContents(layout: SurfaceLayout, width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            if layout.voice.width > 0, layout.voice.height > 0 {
                voice
                    .surfaceCard(width: width, settings: settings, moduleID: BuiltinCatalog.voice)
                    .contextMenu {
                        Button("语音仓库…") { modules?.openManagementPage?(BuiltinCatalog.voice, "library") }
                        Button("语音设置…") { modules?.openManagementPage?(BuiltinCatalog.voice, nil) }
                    }
                    .place(in: layout.voice).id(BuiltinCatalog.voice)
            }
            if layout.screenshots.width > 0, layout.screenshots.height > 0 {
                screenshots
                    .surfaceCard(width: width, settings: settings, moduleID: BuiltinCatalog.screenshots)
                    .contextMenu {
                        Button("截图仓库…") { modules?.openManagementPage?(BuiltinCatalog.screenshots, "library") }
                        Button("截图设置…") { modules?.openManagementPage?(BuiltinCatalog.screenshots, nil) }
                    }
                    .place(in: layout.screenshots).id(BuiltinCatalog.screenshots)
            }
            #if canImport(NearpaneTray)
            if let files = modules?.fileTray, let rect = layout.additionalTools[BuiltinCatalog.files] {
                FileTraySurface(files, settings: settings)
                    .surfaceCard(width: width, settings: settings, moduleID: BuiltinCatalog.files)
                    .place(in: rect).id(BuiltinCatalog.files)
            }
            #endif
            if let rect = layout.additionalTools[BuiltinCatalog.tasks], let notebook = modules?.notebook {
                TaskBoardCard(notebook: notebook)
                    .surfaceCard(width: width, settings: settings, moduleID: BuiltinCatalog.tasks)
                    .place(in: rect).id(BuiltinCatalog.tasks)
            }
            #if canImport(NearpaneLyricsModule)
            if let lyrics = modules?.lyrics, let rect = layout.additionalTools[BuiltinCatalog.lyrics] {
                HostLyricsCard(lyrics: lyrics)
                .surfaceCard(width: width, settings: settings, moduleID: BuiltinCatalog.lyrics)
                .place(in: rect).id(BuiltinCatalog.lyrics)
            }
            #endif
            if let rect = layout.additionalTools[BuiltinCatalog.memo], let notebook = modules?.notebook {
                notes(notebook)
                .surfaceCard(width: width, settings: settings, moduleID: BuiltinCatalog.memo)
                .place(in: rect).id(BuiltinCatalog.memo)
            }
            if let rect = layout.additionalTools[BuiltinCatalog.clock] {
                clock(horizontal: layout.isHorizontal)
                    .surfaceCard(width: width, settings: settings, moduleID: BuiltinCatalog.clock).place(in: rect).id(BuiltinCatalog.clock)
            }
            if let rail = layout.moduleRail { moduleRail(width: rail.width, height: rail.height).place(in: rail) }
            // Stay mounted at zero height as an observer so an empty display can
            // publish newly arrived groups without creating a blank placeholder.
            if display?.content != .toolsOnly {
                desktop(horizontal: layout.isHorizontal, cardSize: layout.spaceCardSize).place(in: layout.windowArea)
            }
            if display?.secondary != true, let rect = layout.expanded, let id = host.registry.expandedID {
                Color.clear.contentShape(Rectangle()).onTapGesture { host.handle(.collapse) }.place(in: layout.windowArea)
                expandedModule(id, width: width).place(in: rect)
            }
        }
    }

    private func notes(_ notebook: SidebarNotebook) -> some View {
        QuickNotesCard(notebook: notebook) { record in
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
            TraySurface(tray, left: selectedEdge == .left, settings: settings, horizontal: selectedEdge.isHorizontal)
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

    private func moduleRail(width:Double,height:Double) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 4) {
                ForEach(host.registry.pinnedModules) { module in
                    Button {
                        host.handle(host.registry.expandedID == module.id ? .collapse : .expand(module.id))
                    } label: {
                        let minimumWidth = max(settings.points(.railButtonWidth,in:width), settings.points(.hitSize,in:width))
                        let railHeight = min(height, max(26, settings.points(.hitSize,in:width)))
                        Group {
                            if module.id == BuiltinCatalog.clock, clockVisible {
                                TimelineView(.everyMinute) { tick in
                                    Text(LocalClock.time(tick.date)).font(.callout).monospacedDigit().fixedSize()
                                }
                                .frame(minWidth: minimumWidth).frame(height: railHeight)
                            } else {
                                Image(systemName:module.symbol)
                                    .font(settings.measures[.iconSize].map { .system(size:$0.points(in:width)) } ?? .body)
                                    .frame(width: minimumWidth, height: railHeight)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(module.name)
                    .accessibilityLabel(module.name)
                    .accessibilityIdentifier(module.id)
                    .foregroundStyle(host.registry.expandedID == module.id ? host.configuration.accent.color : Color(nsColor: SidebarTextColor.secondary))
                }
            }.padding(.horizontal, 8)
        }
        .background { Rectangle().fill(.regularMaterial).opacity(innerMaterialStrength) }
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
                Button { host.handle(.collapse) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("关闭模块").accessibilityIdentifier("nearpane-module-close")
            }
            ScrollView {
                if id == BuiltinCatalog.clock {
                    if clockVisible { ClockDetails(host: host) }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(projection?.message ?? "Module unavailable.").font(.callout)
                        Text("Sample refreshes: \(projection?.refreshCount ?? 0)").font(.caption).monospacedDigit()
                        Button("Refresh sample") { host.handle(.module(id, .refresh)) }
                        Text("This is a Host lifecycle sample. Module data remains owned by its future adapter.")
                            .font(.caption2).foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                    }
                }
            }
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

/// A single button remains reachable when the normal controls no longer fit. Its image
/// is the icon Finder resolves for this very bundle (including the system fallback).
struct FoldedSurfaceButton: View {
    let host: HostSession
    let modules: EmbeddedModules?
    let display: SurfaceDisplay
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let appIcon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)

    static func minimizedModules(host: HostSession, content: PanelContent) -> [ModuleManifest] {
        host.registry.preferences.filter(\.enabled).compactMap { preference in
            let spaces = preference.id == BuiltinCatalog.desktop
            guard (content != .toolsOnly || !spaces), (content != .spacesOnly || spaces) else { return nil }
            return host.registry.manifests.first { $0.id == preference.id }
        }
    }

    private var symbols: [String] {
        var result: [String] = []
        if !display.secondary {
            #if canImport(NearpaneVoice)
            if let voice = modules?.voice, voice.active {
                switch voice.capture {
                case .speaking: result.append("waveform")
                case .listening: result.append("mic")
                default: result.append("pause")
                }
            }
            if let tray = modules?.tray, tray.connected {
                result.append(tray.visibleIDs.isEmpty ? "photo" : "photo.stack")
            }
            #endif
        }
        if !display.secondary, (modules?.lyricsHeight ?? 0) > 0 { result.append("music.note") }
        if display.content == .full || display.content == .spacesOnly { result.append("rectangle.3.group") }
        return result
    }

    var body: some View {
        if host.sidebarMinimized {
            ScrollView(.vertical) {
                VStack(spacing: FullscreenRailMetrics.gap) {
                    let entries = Self.minimizedModules(host: host, content: display.content)
                    if entries.isEmpty {
                        railButton(symbol: "sidebar.right", title: "恢复侧栏", id: "nearpane-open-panel")
                    } else {
                        ForEach(entries, id: \.id) { entry in
                            minimizedControl(entry)
                        }
                    }
                }.padding(FullscreenRailMetrics.padding)
            }
            .scrollIndicators(.hidden)
            .background { SurfaceGlass(radius: FullscreenRailMetrics.cornerRadius,
                                       settings: host.panelPresentationSettings(on: display.id ?? "").glass) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("已最小化的 Nearpane 侧栏")
            .accessibilityIdentifier("nearpane-minimized-sidebar")
            #if canImport(NearpaneTray)
            .trayCaptureControlLevel(active: modules?.tray.captureSessionActive == true)
            #endif
        } else {
        GeometryReader { g in
            let horizontal = g.size.width >= g.size.height
            let axis = horizontal ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 4))
            let available = max(g.size.width, g.size.height) - PanelSizeMetrics.glassInset * 2
            let count = display.sizeForm == .compact ? max(0, Int((available + 4) / (PanelSizeMetrics.iconSide + 4)) - 1) : 0
            Button(action: open) {
                axis {
                    Image(nsImage: Self.appIcon).resizable().scaledToFit()
                        .frame(width: PanelSizeMetrics.iconSide, height: PanelSizeMetrics.iconSide)
                    ForEach(Array(symbols.prefix(count)), id: \.self) { symbol in
                        Image(systemName: symbol).font(.caption).foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                            .frame(width: PanelSizeMetrics.iconSide, height: PanelSizeMetrics.iconSide)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background {
                SurfaceGlassPalette(dark: scheme == .dark, increasedContrast: contrast == .increased,
                                    reduceTransparency: reduceTransparency,
                                    settings: host.panelPresentationSettings(on: display.id ?? "").glass).folded
            }
            .help("展开 Nearpane")
            .accessibilityLabel("展开 Nearpane")
            .accessibilityIdentifier("nearpane-open-panel")
        }
        }
    }

    private func railButton(symbol: String, title: String, id: String) -> some View {
        Button(action: open) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: FullscreenRailMetrics.controlSide, height: FullscreenRailMetrics.controlSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(FullscreenRailButtonStyle())
        .help(title).accessibilityLabel(title).accessibilityIdentifier(id)
    }

    @ViewBuilder private func minimizedControl(_ entry: ModuleManifest) -> some View {
        #if canImport(NearpaneTray)
        if entry.id == BuiltinCatalog.screenshots, let tray = modules?.tray, tray.captureSessionActive {
            TrayCaptureCancelControl(module: tray, size: FullscreenRailMetrics.controlSide,
                permitsAction: { host.isRunning && host.sidebarMinimized && !host.configuration.surfaceHidden })
        } else {
            railButton(symbol: entry.symbol, title: "展开" + ModulePresentation.title(entry),
                       id: "nearpane-open-panel-" + entry.id)
        }
        #else
        railButton(symbol: entry.symbol, title: "展开" + ModulePresentation.title(entry),
                   id: "nearpane-open-panel-" + entry.id)
        #endif
    }
}
