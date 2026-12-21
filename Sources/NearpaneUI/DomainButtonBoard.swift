import AppKit
import SwiftUI
import NearpaneCore
#if canImport(NearpaneTray)
import NearpaneTray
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

    var body: some View {
        let grid = WorkbenchButtonGrid(
            count: manifests.count + (showsDotShortcut ? 1 : 0) + (overflow || hasOverflow ? 1 : 0),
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
        .background { SurfaceGlass(radius: 16, settings: settings.glass) }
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
            TrayCaptureModeBoard(module: modules.tray, grid: grid, accent: host.configuration.accent.color)
        } else {
            SelectorLayout(grid: grid) { cells }
        }
        #else
        SelectorLayout(grid: grid) { cells }
        #endif
    }

    @ViewBuilder private var cells: some View {
        ForEach(manifests) { manifest in
            domainButton(manifest)
        }
        if showsDotShortcut {
            DotBoardKey(edge: edge, accent: host.configuration.accent.color,
                        useBrowser: host.configuration.dotUsesDefaultBrowser) {
                recoveryID = nil
                NotebookTextEditor.finishSidebarEditing()
            }
        }
        if overflow || hasOverflow { moreButton }
    }

    private func domainButton(_ manifest: ModuleManifest) -> some View {
        let needsRecovery = ModulePresentation.needsRecovery(manifest.id, registry: host.registry,
            installation: modules?.installation)
        return DomainButtonCell(host: host, manifest: manifest,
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
                .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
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
    let edge: SurfaceEdge
    let accent: Color
    let useBrowser: Bool
    let prepare: () -> Void
    @BoardState private var hovered = false
    @BoardState private var anchor = DotPanelAnchor()

    var body: some View {
        BoardKeyButton(id: "dot-shortcut") {
            prepare()
            DotPanelBridge.shared.toggle(from: anchor.window, edge: edge, useBrowser: useBrowser)
        } label: {
            Image(systemName: "ellipsis.message")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                .frame(width: 56, height: 56)
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .background { DotWindowReader(anchor: anchor).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .buttonStyle(DomainKeyFinish(selected: false, hovered: hovered, accent: accent))
        .onHover { hovered = $0 }
        .boardActivationEvents()
        .contextMenu {
            Button("在 Nearpane 内打开 dot") {
                prepare()
                DotPanelBridge.shared.showEmbedded(from: anchor.window, edge: edge)
            }
            Button("在默认浏览器中打开 dot") {
                prepare()
                DotPanelBridge.shared.openBrowser()
            }
        }
        .accessibilityLabel("打开或收起 dot")
        .accessibilityIdentifier("nearpane-dot-shortcut")
    }
}

private struct DomainButtonCell: View {
    let host: HostSession
    let manifest: ModuleManifest
    let selected: Bool
    let action: () -> Void
    @BoardState private var hovered = false

    var body: some View {
        BoardKeyButton(id: manifest.id, action: action) {
            Image(systemName: manifest.id == BuiltinCatalog.screenshots ? "camera" : manifest.symbol)
                // Optical correction for the wider camera symbol is independent
                // of button count, board width, and capture state.
                .font(.system(size: manifest.id == BuiltinCatalog.screenshots ? 19 : 20,
                              weight: selected ? .medium : .regular))
                .foregroundStyle(BoardSymbolStyle(accent: selected ? host.configuration.accent.color : nil,
                                                  fallback: Color(nsColor: SidebarTextColor.secondary)))
                .frame(width: 56, height: 56)
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(DomainKeyFinish(selected: selected, hovered: hovered, accent: host.configuration.accent.color))
        .onHover { hovered = $0 }
        .boardActivationEvents()
        .accessibilityLabel(ModulePresentation.title(manifest))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("nearpane-domain-" + manifest.id)
    }
}

/// Only the paint animates. A parent layout change must never interpolate
/// the button's event target away from the anchored point on the desktop.
private struct DomainKeyFinish: ButtonStyle {
    let selected: Bool
    let hovered: Bool
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let ink = selected ? accent : Color.primary
        let active = hovered || configuration.isPressed
        let level = selected ? (active ? 0.13 : 0.095) : (hovered ? 0.055 : 0)
        let edge = contrast == .increased ? 0.82 : (selected ? 0.20 : 0.12)
        return configuration.label.background {
            shape.fill(ink.opacity(level))
                .overlay { shape.fill(Color.primary.opacity(configuration.isPressed ? 0.08 : 0)) }
                .overlay {
                    shape.strokeBorder((contrast == .increased ? Color.primary : ink).opacity(selected || active ? edge : 0),
                                       lineWidth: contrast == .increased ? 1.5 : 1 / max(1, displayScale))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        }
    }
}

private extension View {
    @ViewBuilder func boardActivationEvents() -> some View {
        if #available(macOS 15.0, *) { allowsWindowActivationEvents() }
        else { self }
    }
}
