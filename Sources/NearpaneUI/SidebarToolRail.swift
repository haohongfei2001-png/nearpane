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

/// Desktop minimization and fullscreen use the same module controls. Only the
/// presentation owner decides when to show the rail or expand its existing view.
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

    var body: some View {
        let horizontal = edge.isHorizontal
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: FullscreenRailMetrics.gap))
            : AnyLayout(VStackLayout(spacing: FullscreenRailMetrics.gap))
        ScrollViewReader { reader in
            ScrollView(horizontal ? .horizontal : .vertical) {
                layout {
                    ForEach(tools, id: \.rawValue) { tool in control(tool).id(tool.rawValue) }
                }.padding(FullscreenRailMetrics.padding)
            }
            .scrollIndicators(.hidden)
            .scrollDisabled(activeCapture)
            .onChange(of: activeCapture, initial: true) { _, active in
                if active { DispatchQueue.main.async { reader.scrollTo(FullscreenToolKind.capture.rawValue, anchor: .center) } }
            }
        }
        .background { SurfaceGlass(radius: FullscreenRailMetrics.cornerRadius, settings: settings.glass) }
        #if canImport(NearpaneTray)
        .trayCaptureControlLevel(active: activeCapture)
        #endif
    }

    @ViewBuilder private func control(_ tool: FullscreenToolKind) -> some View {
        #if canImport(NearpaneTray)
        if tool == .capture, activeCapture, let modules {
            TrayCaptureCancelControl(module: modules.tray, size: FullscreenRailMetrics.controlSide, permitsAction: permit)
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
        }
        .buttonStyle(FullscreenRailButtonStyle())
        .help("展开" + identity.1).accessibilityLabel("展开" + identity.1)
        .accessibilityIdentifier(tool == tools.first ? firstEntryIdentifier ?? identifierPrefix + tool.rawValue
                                                   : identifierPrefix + tool.rawValue)
    }
}

@MainActor enum SidebarRailTools {
    static func available(host: HostSession, modules: EmbeddedModules?, display: SurfaceDisplay) -> [FullscreenToolKind] {
        guard display.content != .hidden else { return [] }
        let showsTools = !display.secondary && display.content != .spacesOnly
        var seen = Set<String>()
        return host.registry.preferences.compactMap { preference in
            guard preference.enabled, seen.insert(preference.id).inserted,
                  host.registry.manifests.contains(where: { $0.id == preference.id }) else { return nil }
            if preference.id == BuiltinCatalog.desktop {
                return (display.content == .full || display.content == .spacesOnly) && display.spaceCount > 0 ? .workspace : nil
            }
            guard showsTools, let tool = FullscreenToolKind(moduleID: preference.id) else { return nil }
            if display.content == .voiceOnly && tool != .voice { return nil }
            if display.content == .trayOnly && tool != .capture { return nil }
            if tool == .lyrics && (modules?.lyricsHeight ?? 0) <= 0 { return nil }
            return tool
        }
    }
}
