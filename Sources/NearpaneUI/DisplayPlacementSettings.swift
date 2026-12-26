import NearpaneCore
import SwiftUI

private typealias ViewState<Value> = State<Value>

/// One effective edge and size for the selected screen. Historical defaults and
/// per-screen overrides remain compatible without exposing two competing controls.
struct DisplayPlacementSettings: View {
    let host: HostSession, screens: [ScreenGeometry]
    let request: (String) -> Void, dismiss: (String) -> Void
    let stillCurrent: (ScreenGeometry) -> Bool
    let placementChanged: () -> Void
    var openPermissions: (() -> Void)? = nil
    var boundary: PublicBoundaryAvoidance? = nil
    var permissions: ProductPermissions? = nil
    var requestedDisplayID: String? = nil
    @ViewState private var chosen = ""

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !host.isPublicRelease && screens.count > 1 {
                        Picker("调整显示器", selection: Binding(get: { selectedScreen?.id ?? "" }, set: { chosen = $0 })) {
                            ForEach(Array(screens.enumerated()), id: \.element.id) { index, screen in
                                Text("显示器 \(index + 1)").tag(screen.id)
                            }
                        }.accessibilityIdentifier("display-placement-screen")
                    }
                    if let screen = selectedScreen {
                        let settings = host.configuration.displays[screen.id] ?? .init()
                        let edge = settings.edge ?? host.configuration.edge
                        SidebarThicknessSetting(host: host, screen: screen, stillCurrent: stillCurrent,
                            previewHeight: max(100, min(158, bounds.size.height - 354)),
                            avoids: boundary?.effectiveAvoidanceEnabled == true && screen.id == primaryID,
                            select: { value in update(screen) { $0.edge = value } })
                            .id(screen.id + edge.rawValue)
                        if settings.compactRailFraction != nil || settings.dockedBoardFraction != nil {
                            Button("还原按钮板的位置") {
                                update(screen) { $0.compactRailFraction = nil; $0.dockedBoardFraction = nil }
                            }
                            .accessibilityIdentifier("sidebar-restore-compact-position")
                        }
                        if let issue = host.sidebarPlacementStatus[screen.id] {
                            Text(issue).font(.caption).foregroundStyle(.secondary)
                                .accessibilityIdentifier("sidebar-placement-issue")
                        }
                        if screen.id == primaryID || boundary?.actionableAdjustmentIssue != nil {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("窗口行为").font(.system(size: 13, weight: .semibold)).padding(.leading, 4)
                                PreferenceGroup {
                                    if let boundary {
                                        PublicBoundarySettings(boundary: boundary, showsBehaviorToggle: screen.id == primaryID,
                                            openPermissions: openPermissions,
                                            minimizeSidebar: host.configuration.surfaceMinimized ? nil : {
                                                Task { _ = await host.setSurfaceMinimized(true) }
                                            })
                                        if screen.id == primaryID { Divider() }
                                    }
                                    if screen.id == primaryID {
                                        FullscreenToolPreferencesView(host: host, display: screen.id,
                                            openPermissions: openPermissions, permissions: permissions)
                                    }
                                }
                            }
                        }
                        if screen.id != primaryID && !host.isPublicRelease && host.registry.preferences.contains(where: { $0.id == BuiltinCatalog.desktop && $0.enabled }) {
                            Section("空间调度") {
                                Picker("显示方式", selection: Binding(get: { settings.policy }, set: { value in update(screen) { $0.policy = value } })) {
                                    Text("手动唤出").tag(SecondaryPolicy.onDemand)
                                    Text("有多个窗口时").tag(SecondaryPolicy.contextualAuto)
                                    Text("始终显示").tag(SecondaryPolicy.pinned)
                                }
                                Picker("呈现方式", selection: Binding(get: { settings.placement }, set: { value in update(screen) { $0.placement = value } })) {
                                    Text("贴边驻留").tag(SpacePanelPlacement.docked)
                                    Text("浮动").tag(SpacePanelPlacement.floating)
                                }
                                if settings.placement == .floating && settings.floatingPosition != nil {
                                    Button("回到默认位置") { update(screen) { $0.floatingPosition = nil } }
                                }
                                HStack {
                                    Button("显示空间调度") { if stillCurrent(screen) { request(screen.id) } }
                                    Button("收起空间调度") { if stillCurrent(screen) { dismiss(screen.id) } }
                                }
                            }
                        }
                    } else {
                        Text("连接显示器后可调整侧栏。").foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 32).padding(.bottom, 28)
            }
        }
        .font(.system(size: 14)).toggleStyle(.switch)
        .onChange(of: host.configuration.preferredDisplayID) { _, _ in chosen = primaryID ?? "" }
        .onAppear { if let requestedDisplayID { chosen = requestedDisplayID } }
        .onChange(of: requestedDisplayID) { _, next in chosen = next ?? "" }
    }

    private var primaryID: String? {
        screens.first(where: { $0.id == host.configuration.preferredDisplayID })?.id ?? screens.first?.id
    }
    private var selectedScreen: ScreenGeometry? {
        if !host.isPublicRelease || requestedDisplayID != nil,
           let selected = screens.first(where: { $0.id == chosen || (chosen.isEmpty && $0.id == requestedDisplayID) }) { return selected }
        return screens.first(where: { $0.id == primaryID })
    }
    private func update(_ screen: ScreenGeometry, _ change: @escaping @MainActor (inout DisplaySettings) -> Void) {
        guard stillCurrent(screen) else { return }
        Task { await host.updateDisplaySettings(id: screen.id, change) }
    }
}
