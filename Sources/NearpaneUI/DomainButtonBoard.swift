import AppKit
import SwiftUI
import NearpaneCore
#if canImport(NearpaneTray)
import NearpaneTray
import NearpaneVoice
#endif

private typealias BoardState<Value> = SwiftUI.State<Value>

private struct SelectorLayout: Layout {
    let grid: WorkbenchButtonGrid

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: grid.width, height: grid.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (key, frame) in zip(subviews, grid.frames) {
            key.place(at: CGPoint(x: bounds.minX + frame.x, y: bounds.minY + frame.y),
                      anchor: .topLeading, proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// One compact selector and its same-window overflow use the same button geometry.
struct DomainButtonBoard: View {
    let host: HostSession
    let selection: DualSurfaceSelection
    let preferences: [ModulePreference]
    let edge: SurfaceEdge
    let thickness: Double
    let settings: DisplaySettings
    let modules: EmbeddedModules?
    let captureSessionActive: Bool
    var showsDotShortcut = false
    var keyAlignment: Alignment = .top

    var body: some View {
        DomainButtons(host: host, selection: selection, preferences: preferences,
            edge: edge, thickness: thickness, settings: settings, modules: modules,
            captureSessionActive: captureSessionActive, overflow: false,
            showsDotShortcut: showsDotShortcut, keyAlignment: keyAlignment)
    }
}

struct DomainButtonOverflowBoard: View {
    let host: HostSession
    let selection: DualSurfaceSelection
    let preferences: [ModulePreference]
    let edge: SurfaceEdge
    let thickness: Double
    let settings: DisplaySettings
    let modules: EmbeddedModules?
    let captureSessionActive: Bool

    var body: some View {
        DomainButtons(host: host, selection: selection, preferences: preferences,
            edge: edge, thickness: thickness, settings: settings, modules: modules,
            captureSessionActive: captureSessionActive, overflow: true)
    }
}

enum ModuleRecoveryRoute: Equatable {
    case obtainCompleteApplication
    case reinstallBundled
    case retryDownload
    case restart

    static func resolve(isPublicModule: Bool, isInstalled: Bool,
                        requiresApplicationReplacement: Bool, hasBundledArchive: Bool) -> Self {
        guard isPublicModule, !isInstalled else { return .restart }
        if requiresApplicationReplacement { return .obtainCompleteApplication }
        return hasBundledArchive ? .reinstallBundled : .retryDownload
    }
}

private struct DomainButtons: View {
    let host: HostSession
    let selection: DualSurfaceSelection
    let preferences: [ModulePreference]
    let edge: SurfaceEdge
    let thickness: Double
    let settings: DisplaySettings
    let modules: EmbeddedModules?
    let captureSessionActive: Bool
    let overflow: Bool
    var showsDotShortcut = false
    @BoardState private var recoveryID: String?
    var keyAlignment: Alignment = .top

    private var buttons: [ModulePreference] { DualSurfacePolicy.buttons(preferences) }
    private var directEntries: [ModulePreference] { DualSurfacePolicy.favorites(preferences) }
    private var directIDs: Set<String> { Set(directEntries.map(\.id)) }
    private var compactPreferences: [ModulePreference] {
        guard let id = DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: selection.activeModuleID),
              let current = preferences.first(where: { $0.id == id }) else { return directEntries }
        return directEntries + [current]
    }
    private var manifests: [ModuleManifest] {
        (overflow ? buttons : compactPreferences).compactMap { preference in
            host.registry.manifests.first { $0.id == preference.id }
        }
    }
    private var hasOverflow: Bool { buttons.count > directEntries.count }
    private var showsModes: Bool {
        captureSessionActive && selection.activeModuleID == BuiltinCatalog.screenshots
    }

    private var voiceSlot: Int? {
        guard modules?.voiceKeyLive == true else { return nil }
        return manifests.firstIndex { $0.id == BuiltinCatalog.voice }
    }

    var body: some View {
        let regular = manifests.count + (showsDotShortcut ? 1 : 0) + (overflow || hasOverflow ? 1 : 0)
        let grid = WorkbenchButtonGrid(
            count: showsModes && voiceSlot != nil ? max(4, regular) : regular,
            horizontal: edge.isHorizontal, thickness: thickness,
            captureIndex: showsModes ? manifests.firstIndex { $0.id == BuiltinCatalog.screenshots } : nil,
            anchoredAtBottom: keyAlignment == .bottom, centeredVertically: keyAlignment == .center)
        GeometryReader { bounds in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    board(grid)
                        .frame(maxWidth: .infinity, minHeight: bounds.size.height, alignment: keyAlignment)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
                #if canImport(NearpaneTray)
                .onChange(of: modules?.tray.captureSelection, initial: true) { _, mode in
                    if let mode, showsModes, grid.height > bounds.size.height {
                        proxy.scrollTo(mode, anchor: .center)
                    }
                }
                .onChange(of: bounds.size) { _, size in
                    if let mode = modules?.tray.captureSelection, showsModes, grid.height > size.height {
                        proxy.scrollTo(mode, anchor: .center)
                    }
                }
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SurfaceGlass(radius: SurfaceCardGeometry.panelRadius, settings: settings.glass, role: .controls) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(overflow ? "全部功能按钮" : "功能按钮板")
        .background {
            ModuleRecoveryPopover(id: recoveryID, edge: edge, dismiss: { id in
                if recoveryID == id { recoveryID = nil }
            }) {
            if let id = recoveryID {
                VStack(alignment: .leading, spacing: 10) {
                    let installation = modules?.installation
                    let route = ModuleRecoveryRoute.resolve(
                        isPublicModule: PublicReleasePreset.moduleIDs.contains(id),
                        isInstalled: installation?.isInstalled(id) ?? true,
                        requiresApplicationReplacement: installation?.requiresApplicationReplacement(id) ?? false,
                        hasBundledArchive: installation?.hasBundledArchive(id) ?? false)
                    switch route {
                    case .obtainCompleteApplication:
                        Text("随附模块未通过验证，不能重复安装这份文件。请重新获取完整应用。")
                            .font(.callout)
                        Link("获取完整应用", destination: PublicReleasePreset.downloadPage)
                            .accessibilityIdentifier("module-recovery-replace-app-" + id)
                    case .reinstallBundled, .retryDownload:
                        if let modules, modules.moduleSwitches.changing.contains(id) {
                            ProgressView("正在恢复模块…").controlSize(.small)
                        } else {
                            Text(modules?.moduleSwitches.visibleIssue(id, host: host) ?? "模块尚未安装。")
                                .font(.callout)
                            Button(route == .reinstallBundled ? "重新安装" : "重新下载") {
                                modules?.moduleSwitches.download(id, host: host, modules: modules)
                            }
                            .accessibilityIdentifier("module-recovery-reinstall-" + id)
                        }
                    case .restart:
                        Text("模块暂时无法启动。")
                        Button("重新启动模块") {
                            Task { @MainActor in
                                guard recoveryID == id else { return }
                                let result = await host.handle(.setEnabled(id, true))
                                guard recoveryID == id, result == .accepted,
                                      !ModulePresentation.needsRecovery(id, registry: host.registry,
                                          installation: modules?.installation) else { return }
                                recoveryID = nil
                                selection.selectManually(id, favoriteIDs: directIDs)
                            }
                        }.accessibilityIdentifier("module-recovery-restart-" + id)
                    }
                }.frame(width: 190).padding(14)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(id)
            }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onChange(of: selection.overflowExpanded) { _, expanded in
            if expanded != overflow { recoveryID = nil }
        }
        .onChange(of: modules?.moduleSwitches.changing) { previous, current in
            guard let id = recoveryID, previous?.contains(id) == true, current?.contains(id) == false,
                  !ModulePresentation.needsRecovery(id, registry: host.registry,
                      installation: modules?.installation) else { return }
            recoveryID = nil
        }
        .accessibilityIdentifier(overflow ? "nearpane-domain-overflow-board" : "nearpane-domain-button-board")
        #if canImport(NearpaneTray)
        .trayCaptureControlLevel(active: showsModes)
        #endif
    }

    @ViewBuilder private func board(_ grid: WorkbenchButtonGrid) -> some View {
        #if canImport(NearpaneTray)
        if showsModes, grid.captureSlot != nil, let modules {
            // Replace rather than overlay the original controls: no hidden keys
            // can take a click, focus, or accessibility action during capture.
            ZStack(alignment: .topLeading) {
                TrayCaptureModeBoard(module: modules.tray, grid: grid, accent: host.configuration.accent.color,
                                     reservedSlot: voiceSlot)
                if let index = voiceSlot, grid.frames.indices.contains(index) {
                    let frame = grid.frames[index]
                    domainButton(manifests[index])
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.x, y: frame.y)
                }
            }
        } else {
            selector(grid)
        }
        #else
        selector(grid)
        #endif
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.paneAppearance) private var appearance

    /// Only the highlight travels. Each native button and the gaps available
    /// to the board drag gesture stay put throughout a module switch.
    private func selector(_ grid: WorkbenchButtonGrid) -> some View {
        let items = manifests
        return SelectorLayout(grid: grid) { cells }
            .background(alignment: .topLeading) {
                if let index = items.firstIndex(where: { $0.id == selection.activeModuleID }),
                   grid.frames.indices.contains(index),
                   !ModulePresentation.needsRecovery(items[index].id, registry: host.registry,
                                                      installation: modules?.installation) {
                    let frame = grid.frames[index]
                    Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.135 : 0.067))
                        .overlay {
                            if contrast == .increased || appearance.highContrast {
                                Capsule().strokeBorder(.primary.opacity(0.76), lineWidth: 1.5)
                            }
                        }
                        .frame(width: 58, height: 42)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.x, y: frame.y)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.174), value: index)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }

    @ViewBuilder private var cells: some View {
        ForEach(manifests) { manifest in
            domainButton(manifest)
        }
        if showsDotShortcut {
            DotBoardKey(host: host, edge: edge, modules: modules, selection: selection) {
                host.usage.used(.dot)
                recoveryID = nil
                NotebookTextEditor.finishSidebarEditing()
            }
        }
        if overflow || hasOverflow { moreButton }
    }

    private func domainButton(_ manifest: ModuleManifest) -> some View {
        let needsRecovery = ModulePresentation.needsRecovery(manifest.id, registry: host.registry,
            installation: modules?.installation)
        return DomainButtonCell(host: host, manifest: manifest, modules: modules,
                                selected: selection.activeModuleID == manifest.id && !needsRecovery) {
            recoveryID = nil
            NotebookTextEditor.finishSidebarEditing()
            #if canImport(NearpaneTray)
            if manifest.id != BuiltinCatalog.screenshots { modules?.tray.endBoardCapture() }
            #endif
            if ModulePresentation.needsRecovery(manifest.id, registry: host.registry,
                                                installation: modules?.installation) {
                if selection.activeModuleID == manifest.id { selection.closeDomain() }
                recoveryID = manifest.id
                return
            }
            if manifest.id == BuiltinCatalog.screenshots {
                // Cancel leaves the tray open. Its separate collapse control
                // closes it, so the camera always starts the saved mode.
                host.usage.used(.screenshot)
            } else if selection.activeModuleID != manifest.id {
                if manifest.id == BuiltinCatalog.memo { host.usage.used(.notebook) }
                if manifest.id == BuiltinCatalog.tasks { host.usage.used(.tasks) }
            }
            if manifest.id == BuiltinCatalog.screenshots {
                #if canImport(NearpaneTray)
                if let tray = modules?.tray, tray.builtInCaptureDisabled || tray.captureSettingsUnavailable {
                    selection.toggle(manifest.id, favoriteIDs: directIDs)
                    selection.collapseOverflow()
                    return
                }
                #endif
                selection.selectManually(manifest.id, favoriteIDs: directIDs)
                #if canImport(NearpaneTray)
                modules?.tray.startBoardCapture()
                #endif
            } else if overflow && !selection.manuallySelected && selection.activeModuleID == manifest.id {
                // Adopt the automatic arrival under More on the first explicit press.
                selection.selectManually(manifest.id, favoriteIDs: directIDs)
            } else {
                selection.toggle(manifest.id, favoriteIDs: directIDs)
            }
            selection.collapseOverflow()
        }
    }

    private var moreButton: some View {
        BoardKeyButton(id: overflow ? "overflow-close" : "more") {
            recoveryID = nil
            NotebookTextEditor.finishSidebarEditing()
            #if canImport(NearpaneTray)
            modules?.tray.endBoardCapture()
            #endif
            if overflow { selection.collapseOverflow() } else { selection.toggleOverflow() }
        } label: {
            Image(systemName: overflow ? "chevron.up" : "ellipsis")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
                .frame(width: 56, height: 56)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .boardActivationEvents()
        .accessibilityLabel(overflow ? "收起更多功能" : "显示更多功能")
        .accessibilityIdentifier(overflow ? "nearpane-domain-overflow-close" : "nearpane-domain-more")
    }
}

private struct DotBoardKey: View {
    let host: HostSession
    let edge: SurfaceEdge
    let modules: EmbeddedModules?
    let selection: DualSurfaceSelection
    let prepare: () -> Void
    private var selected: Bool { selection.activeModuleID == DualSurfacePolicy.dot }
    @BoardState private var hovered = false
    @BoardState private var anchor = DotPanelAnchor()

    var body: some View {
        BoardKeyButton(id: DualSurfacePolicy.dot) {
            prepare()
            selection.toggle(DualSurfacePolicy.dot, favoriteIDs: [DualSurfacePolicy.dot])
            selection.collapseOverflow()
        } label: {
            Image(systemName: "ellipsis.message")
                .font(.system(size: 20, weight: selected ? .medium : .regular))
                .foregroundStyle(BoardSymbolStyle(accent: selected ? host.configuration.accent.color : nil,
                                                  fallback: Color(nsColor: SidebarTextColor.primary)))
                .frame(width: 56, height: 56)
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .background { DotWindowReader(anchor: anchor).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .buttonStyle(DomainKeyFinish(selected: selected, hovered: hovered))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovered = $0 }
        .boardActivationEvents()
        .contextMenu {
            #if canImport(NearpaneTray)
            if let tray = modules?.tray {
                Button("打开本地截图草稿") {
                    prepare()
                    tray.presentLocalDraft(from: anchor.window, edge: edge) { [weak host] in
                        host?.configuration.paneAppearance ?? .init()
                    }
                }
            }
            #endif
        }
        .help("打开或收起 dot")
        .accessibilityLabel("打开或收起 dot")
        .environment(\.isDotBoardKey, true)
        .accessibilityIdentifier("nearpane-dot-shortcut")
    }
}

private struct DomainButtonCell: View {
    let host: HostSession
    let manifest: ModuleManifest
    let modules: EmbeddedModules?
    let selected: Bool
    let action: () -> Void
    @BoardState private var hovered = false

    var body: some View {
        BoardKeyButton(id: manifest.id, action: action) {
            Group {
                #if canImport(NearpaneVoice)
                if manifest.id == BuiltinCatalog.voice, !selected, let modules, modules.voiceKeyLive {
                    LiveVoiceMark(modules.voice)
                } else { symbol }
                #else
                symbol
                #endif
            }
                .frame(width: 56, height: 56)
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(DomainKeyFinish(selected: selected, hovered: hovered))
        .onHover { hovered = $0 }
        .boardActivationEvents()
        .accessibilityLabel(ModulePresentation.title(manifest))
        #if canImport(NearpaneVoice)
        .accessibilityValue(announcesCapture ? "正在收音" : "")
        .contextMenu {
            if manifest.id == BuiltinCatalog.voice, let modules, modules.voice.canPauseFromButtonBoard {
                Button("暂停收音") { Task { await modules.voice.pauseFromButtonBoard() } }
            }
        }
        #endif
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("nearpane-domain-" + manifest.id)
    }

    private var announcesCapture: Bool {
        manifest.id == BuiltinCatalog.voice && modules?.voiceKeyLive == true
    }
    private var symbol: some View {
        WorkbenchGlyph(.module(manifest.id), selected: selected, fallback: manifest.symbol)
            .foregroundStyle(Color(nsColor: SidebarTextColor.primary).opacity(selected || hovered ? 1 : 0.73))
    }
}

/// Only the paint animates. A parent layout change must never interpolate
/// the button's event target away from the anchored point on the desktop.
private enum DotBoardKeyMarker: EnvironmentKey { static let defaultValue = false }
private extension EnvironmentValues {
    var isDotBoardKey: Bool {
        get { self[DotBoardKeyMarker.self] }
        set { self[DotBoardKeyMarker.self] = newValue }
    }
}

private struct DomainKeyFinish: ButtonStyle {
    @Environment(\.isDotBoardKey) private var isDot
    let selected: Bool
    let hovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.paneAppearance) private var appearance

    func makeBody(configuration: Configuration) -> some View {
        let edge = contrast == .increased || appearance.highContrast
        let down = configuration.isPressed
        let fill = Color.primary.opacity(down ? (selected ? 0.07 : 0.135) : hovered && !selected ? 0.045 : 0)
        return configuration.label
            .opacity(isDot ? 0 : 1)
            .overlay {
                if isDot {
                    WorkbenchGlyph(.dot, selected: selected).allowsHitTesting(false)
                        .foregroundStyle(Color(nsColor: SidebarTextColor.primary)
                            .opacity(selected || hovered || down || edge ? 1 : 0.73))
                }
            }.background {
            Capsule().fill(fill)
                .overlay {
                    if edge && !selected && (down || hovered) {
                        Capsule().strokeBorder(Color.primary.opacity(0.76), lineWidth: 1.5)
                    }
                }
                // SwiftUI unions visible decoration into the button's AX frame.
                // Inherit the key width so hovering never moves the hit boundary.
                .frame(height: 42)
                .accessibilityHidden(true)
                .scaleEffect(down && !reduceMotion ? 0.94 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: down)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private extension View {
    @ViewBuilder func boardActivationEvents() -> some View {
        if #available(macOS 15.0, *) { allowsWindowActivationEvents() }
        else { self }
    }
}
