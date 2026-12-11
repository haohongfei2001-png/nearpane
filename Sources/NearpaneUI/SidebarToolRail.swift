import SwiftUI
import NearpaneCore
#if canImport(NearpaneTray)
import NearpaneTray
#endif

extension SurfaceEdge {
    var sidebarCollapseGlyph: String {
        switch self {
        case .left: "chevron.left"
        case .right: "chevron.right"
        case .top: "chevron.up"
        case .bottom: "chevron.down"
        }
    }
}

/// Desktop minimization and fullscreen share one persistent restore affordance.
/// Module selection happens only in the full button board, never in the folded rail.
struct SidebarToolRail: View {
    let tools: [FullscreenToolKind]
    let edge: SurfaceEdge
    let modules: EmbeddedModules?
    let settings: DisplaySettings
    let identifierPrefix: String
    var firstEntryIdentifier: String? = nil
    var permit: () -> Bool = { true }
    let open: (FullscreenToolKind) -> Void

    private var activeCapture: Bool {
        #if canImport(NearpaneTray)
        modules?.tray.captureSessionActive == true
        #else
        false
        #endif
    }

    private var expandGlyph: String {
        switch edge {
        case .left: "chevron.right"
        case .right: "chevron.left"
        case .top: "chevron.down"
        case .bottom: "chevron.up"
        }
    }

    var body: some View {
        Group {
            #if canImport(NearpaneTray)
            if activeCapture, let modules {
                VStack(spacing: 6) {
                    restoreControl
                    TrayCaptureCancelControl(module: modules.tray, size: 32, permitsAction: permit)
                }
            } else {
                restoreControl
            }
            #else
            restoreControl
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SurfaceGlass(radius: FullscreenRailMetrics.cornerRadius, settings: settings.glass) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("精简侧栏")
        .foregroundStyle(Color(nsColor: SidebarTextColor.primary))
        .accessibilityIdentifier(identifierPrefix + "restore")
        #if canImport(NearpaneTray)
        .trayCaptureControlLevel(active: activeCapture)
        #endif
    }

    private var restoreControl: some View {
        Button { if permit() { open(.restore) } } label: {
            Image(systemName: expandGlyph)
                .font(.system(size: 16, weight: .regular))
                // The glass itself is the restore control. During capture
                // leave the cancel control its own independent hit region.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(FullscreenRailButtonStyle())
        .help("展开 Nearpane")
        .accessibilityLabel("展开 Nearpane")
        .accessibilityIdentifier(firstEntryIdentifier ?? "nearpane-open-panel")
    }
}

@MainActor enum SidebarRailTools {
    static func available(host: HostSession, modules: EmbeddedModules?, display: SurfaceDisplay) -> [FullscreenToolKind] {
        DualSurfacePolicy.enabled(host.registry.preferences, content: display.content,
            fullscreen: display.isFullscreenPresentation).isEmpty ? [] : [.restore]
    }
}
