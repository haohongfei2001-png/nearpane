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
    var keyAlignment: Alignment = .top

    var body: some View {
        DomainButtons(host: host, selection: selection, preferences: preferences,
            edge: edge, thickness: thickness, settings: settings, modules: modules,
            captureSessionActive: captureSessionActive, overflow: false,
            keyAlignment: keyAlignment)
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
    @BoardState private var recoveryID: String?
    var keyAlignment: Alignment = .top

    private var directEntries: [ModulePreference] { DualSurfacePolicy.favorites(preferences) }
    private var directIDs: Set<String> { Set(directEntries.map(\.id)) }
    private var compactPreferences: [ModulePreference] {
        guard let id = DualSurfacePolicy.activeOverflowModuleID(preferences, activeModuleID: selection.activeModuleID),
              let current = preferences.first(where: { $0.id == id }) else { return directEntries }
        return directEntries + [current]
    }
    private var manifests: [ModuleManifest] {
        (overflow ? preferences : compactPreferences).compactMap { preference in
            host.registry.manifests.first { $0.id == preference.id }
        }
    }
    private var hasOverflow: Bool { preferences.count > directEntries.count }
    private var showsModes: Bool {
        captureSessionActive && selection.activeModuleID == BuiltinCatalog.screenshots
    }

    var body: some View {
        let grid = WorkbenchButtonGrid(
            count: manifests.count + (overflow || hasOverflow ? 1 : 0),
            horizontal: edge.isHorizontal, thickness: thickness,
            captureIndex: showsModes ? manifests.firstIndex { $0.id == BuiltinCatalog.screenshots } : nil)
        GeometryReader { bounds in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    SelectorLayout(grid: grid) { cells }
                        // Align only spare space. A tall grid still scrolls in
                        // reading order, including the camera's extra modes.
                        .frame(maxWidth: .infinity, minHeight: bounds.size.height, alignment: keyAlignment)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
                #if canImport(NearpaneTray)
                .onChange(of: modules?.tray.captureSelection, initial: true) { _, mode in
                    if let mode, showsModes {
                        revealModes(mode, in: bounds.size, proxy: proxy)
                    }
                }
                .onChange(of: bounds.size) { _, size in
                    if let mode = modules?.tray.captureSelection, showsModes {
                        revealModes(mode, in: size, proxy: proxy)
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

    #if canImport(NearpaneTray)
    private func revealModes(_ mode: TrayCapture, in size: CGSize, proxy: ScrollViewProxy) {
        if size.height >= 176 {
            proxy.scrollTo(BuiltinCatalog.screenshots)
        } else {
            proxy.scrollTo(mode, anchor: .center)
        }
    }
    #endif

    @ViewBuilder private var cells: some View {
        ForEach(manifests) { manifest in
            #if canImport(NearpaneTray)
            if showsModes, manifest.id == BuiltinCatalog.screenshots, let modules {
                TrayCaptureModeColumn(module: modules.tray)
                    .id(BuiltinCatalog.screenshots)
            } else {
                domainButton(manifest)
            }
            #else
            domainButton(manifest)
            #endif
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
        Button {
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

private struct DomainButtonCell: View {
    let host: HostSession
    let manifest: ModuleManifest
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: manifest.id == BuiltinCatalog.screenshots ? "camera" : manifest.symbol)
                .font(.system(size: 20, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? host.configuration.accent.color : Color(nsColor: SidebarTextColor.secondary))
                .frame(width: 56, height: 56)
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(DomainKeyStyle(selected: selected, accent: host.configuration.accent.color))
        .boardActivationEvents()
        .accessibilityLabel(ModulePresentation.title(manifest))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("nearpane-domain-" + manifest.id)
    }
}

/// Motion stays inside the key. Hit testing and board geometry never move.
private struct DomainKeyStyle: ButtonStyle {
    let selected: Bool
    let accent: Color
    @BoardState private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let ink = selected ? accent : Color.primary
        let depth = selected ? 0.15 : 0.0
        let level = depth + (pressed ? 0.12 : hovered ? 0.065 : 0)
        let edge = contrast == .increased ? 0.82 : (selected ? 0.28 : 0.12)
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? 0.94 : 1)
            .background {
                shape.fill(LinearGradient(colors: [ink.opacity(level), ink.opacity(level * 0.60)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay {
                        if selected || pressed || hovered {
                            shape.strokeBorder(ink.opacity(edge),
                                lineWidth: contrast == .increased ? 1.5 : 1 / max(1, displayScale))
                        }
                    }
                    .allowsHitTesting(false)
            }
            .frame(width: 56, height: 56)
            .contentShape(shape)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: pressed)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: selected)
    }
}

private extension View {
    @ViewBuilder func boardActivationEvents() -> some View {
        if #available(macOS 15.0, *) { allowsWindowActivationEvents() }
        else { self }
    }
}
