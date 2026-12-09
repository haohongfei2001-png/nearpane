import SwiftUI
import NearpaneCore
#if canImport(NearpaneTray)
import NearpaneTray
#endif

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
    var openManagement: ((String, String?) -> Void)? = nil

    var body: some View {
        DomainButtons(host: host, selection: selection, preferences: preferences,
            edge: edge, thickness: thickness, settings: settings, modules: modules,
            captureSessionActive: captureSessionActive, overflow: false, openManagement: openManagement)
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
    var openManagement: ((String, String?) -> Void)? = nil

    var body: some View {
        DomainButtons(host: host, selection: selection, preferences: preferences,
            edge: edge, thickness: thickness, settings: settings, modules: modules,
            captureSessionActive: captureSessionActive, overflow: true, openManagement: openManagement)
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
    let openManagement: ((String, String?) -> Void)?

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
    private var showsCancel: Bool {
        captureSessionActive && (overflow || selection.activeModuleID != BuiltinCatalog.screenshots ||
            !preferences.contains { $0.id == BuiltinCatalog.screenshots })
    }

    var body: some View {
        Group {
            if edge.isHorizontal {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(56), spacing: 4),
                    count: DualSurfacePolicy.buttonBoardTracks(horizontal: true, thickness: thickness)), spacing: 4) {
                    cells
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 4),
                    count: DualSurfacePolicy.buttonBoardTracks(horizontal: false, thickness: thickness)), spacing: 4) {
                    cells
                }
            }
        }
        .fixedSize()
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SurfaceGlass(radius: 16, settings: settings.glass) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(overflow ? "全部功能按钮" : "功能按钮板")
        .accessibilityIdentifier(overflow ? "nearpane-domain-overflow-board" : "nearpane-domain-button-board")
        #if canImport(NearpaneTray)
        .trayCaptureControlLevel(active: showsCancel)
        #endif
    }

    @ViewBuilder private var cells: some View {
        // Cancellation stays in the first visible cell even in a short overlay.
        #if canImport(NearpaneTray)
        if showsCancel, let modules {
            VStack(spacing: 0) {
                TrayCaptureCancelControl(module: modules.tray, size: 32)
                Text("取消截图").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .frame(width: 56, height: 56)
        }
        #endif
        ForEach(manifests) { manifest in
            let needsRecovery = ModulePresentation.needsRecovery(manifest.id, registry: host.registry,
                installation: modules?.installation)
            DomainButtonCell(host: host, manifest: manifest,
                             selected: selection.activeModuleID == manifest.id && !needsRecovery) {
                NotebookTextEditor.finishSidebarEditing()
                if ModulePresentation.needsRecovery(manifest.id, registry: host.registry,
                                                    installation: modules?.installation) {
                    if selection.activeModuleID == manifest.id { selection.closeDomain() }
                    selection.collapseOverflow()
                    (modules?.openManagementPage ?? openManagement)?(manifest.id, "modules")
                    return
                }
                // An automatic arrival opens More over its workspace. Its first
                // choice exposes that workspace; a later manual repeat closes it.
                let keepsCurrentDomain = selection.activeModuleID == manifest.id &&
                    ((overflow && !selection.manuallySelected) ||
                     (manifest.id == BuiltinCatalog.screenshots && captureSessionActive))
                if keepsCurrentDomain {
                    selection.selectManually(manifest.id, favoriteIDs: directIDs)
                } else {
                    selection.toggle(manifest.id, favoriteIDs: directIDs)
                }
                // A choice completes the overlay interaction and exposes the workspace.
                selection.collapseOverflow()
            }
        }
        if overflow || hasOverflow {
            Button {
                NotebookTextEditor.finishSidebarEditing()
                if overflow { selection.collapseOverflow() } else { selection.toggleOverflow() }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: overflow ? "chevron.up" : "ellipsis")
                        .font(.system(size: 18)).frame(height: 23)
                    Text(overflow ? "收起" : "更多").font(.system(size: 10)).lineLimit(1)
                }
                .foregroundStyle(Color(nsColor: SidebarTextColor.secondary))
                .frame(width: 56, height: 56)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(overflow ? "收起更多功能" : "显示更多功能")
            .accessibilityIdentifier(overflow ? "nearpane-domain-overflow-close" : "nearpane-domain-more")
        }
    }
}

private struct DomainButtonCell: View {
    let host: HostSession
    let manifest: ModuleManifest
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: manifest.id == BuiltinCatalog.screenshots ? "camera" : manifest.symbol)
                    .font(.system(size: 18)).frame(height: 23)
                    .foregroundStyle(selected ? host.configuration.accent.color : Color(nsColor: SidebarTextColor.secondary))
                Text(ModulePresentation.title(manifest))
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(Color(nsColor: selected ? SidebarTextColor.primary : SidebarTextColor.secondary))
            }
            .frame(width: 56, height: 56)
            .background(selected ? host.configuration.accent.color.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(ModulePresentation.title(manifest))
        .accessibilityLabel(ModulePresentation.title(manifest))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("nearpane-domain-" + manifest.id)
    }
}
