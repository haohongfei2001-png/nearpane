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
    let settings: DisplaySettings
    let modules: EmbeddedModules?
    let captureSessionActive: Bool

    var body: some View {
        DomainButtons(host: host, selection: selection, preferences: preferences,
            edge: edge, settings: settings, modules: modules,
            captureSessionActive: captureSessionActive, overflow: false)
    }
}

struct DomainButtonOverflowBoard: View {
    let host: HostSession
    let selection: DualSurfaceSelection
    let preferences: [ModulePreference]
    let edge: SurfaceEdge
    let settings: DisplaySettings
    let modules: EmbeddedModules?
    let captureSessionActive: Bool

    var body: some View {
        DomainButtons(host: host, selection: selection, preferences: preferences,
            edge: edge, settings: settings, modules: modules,
            captureSessionActive: captureSessionActive, overflow: true)
    }
}

private struct DomainButtons: View {
    let host: HostSession
    let selection: DualSurfaceSelection
    let preferences: [ModulePreference]
    let edge: SurfaceEdge
    let settings: DisplaySettings
    let modules: EmbeddedModules?
    let captureSessionActive: Bool
    let overflow: Bool

    private var favorites: [ModulePreference] { DualSurfacePolicy.favorites(preferences) }
    private var favoriteIDs: Set<String> { Set(favorites.map(\.id)) }
    private var manifests: [ModuleManifest] {
        (overflow ? preferences : favorites).compactMap { preference in
            host.registry.manifests.first { $0.id == preference.id }
        }
    }
    private var hasOverflow: Bool { preferences.count > favorites.count }
    private var showsCancel: Bool {
        captureSessionActive && (overflow || selection.activeModuleID != BuiltinCatalog.screenshots ||
            !preferences.contains { $0.id == BuiltinCatalog.screenshots })
    }

    var body: some View {
        Group {
            if edge.isHorizontal {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(56), spacing: 4), count: 2), spacing: 4) {
                    cells
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 4), count: 3), spacing: 4) {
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
        ForEach(manifests) { manifest in
            DomainButtonCell(host: host, manifest: manifest, selected: selection.activeModuleID == manifest.id) {
                NotebookTextEditor.finishSidebarEditing()
                if selection.activeModuleID == manifest.id,
                   manifest.id == BuiltinCatalog.screenshots, captureSessionActive {
                    selection.selectManually(manifest.id, favoriteIDs: favoriteIDs)
                } else {
                    selection.toggle(manifest.id, favoriteIDs: favoriteIDs)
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
        #if canImport(NearpaneTray)
        if showsCancel, let modules {
            VStack(spacing: 0) {
                TrayCaptureCancelControl(module: modules.tray, size: 32)
                Text("取消截图").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .frame(width: 56, height: 56)
        }
        #endif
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
                Text(ModulePresentation.title(manifest))
                    .font(.system(size: 10, weight: selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? host.configuration.accent.color : Color(nsColor: SidebarTextColor.secondary))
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
