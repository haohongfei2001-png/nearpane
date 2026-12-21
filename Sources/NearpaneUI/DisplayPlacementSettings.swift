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
        Form {
            if screens.count > 1 || host.configuration.preferredDisplayID != nil {
                Section("显示器") {
                    Picker("侧栏显示在", selection: Binding(get: { host.configuration.preferredDisplayID ?? "" }, set: { id in
                        Task {
                            if await host.setPlacement(edge: host.configuration.edge, displayID: id.isEmpty ? nil : id) {
                                chosen = ""
                                placementChanged()
                            }
                        }
                    })) {
                        Text("主显示器").tag("")
                        ForEach(Array(screens.enumerated()), id: \.element.id) { index, screen in
                            Text("显示器 \(index + 1) · \(Int(screen.frame.width)) × \(Int(screen.frame.height))").tag(screen.id)
                        }
                        if let missing = host.configuration.preferredDisplayID, !screens.contains(where: { $0.id == missing }) {
                            Text("未连接的显示器").tag(missing)
                        }
                    }.accessibilityIdentifier("sidebar-display")
                    if !host.isPublicRelease && screens.count > 1 {
                        Picker("调整显示器", selection: Binding(get: { selectedScreen?.id ?? "" }, set: { chosen = $0 })) {
                            ForEach(Array(screens.enumerated()), id: \.element.id) { index, screen in
                                Text("显示器 \(index + 1)").tag(screen.id)
                            }
                        }.accessibilityIdentifier("display-placement-screen")
                    }
                }
            }
            if let screen = selectedScreen {
                let settings = host.configuration.displays[screen.id] ?? .init()
                let edge = settings.edge ?? host.configuration.edge
                Section("位置与大小") {
                    Picker("停靠位置", selection: Binding(get: { edge }, set: { value in update(screen) { $0.edge = value } })) {
                        Text("左侧").tag(SurfaceEdge.left)
                        Text("右侧").tag(SurfaceEdge.right)
                        Text("上方").tag(SurfaceEdge.top)
                        Text("下方").tag(SurfaceEdge.bottom)
                    }.pickerStyle(.segmented).accessibilityIdentifier("sidebar-position")
                    SidebarThicknessSetting(host: host, screen: screen, stillCurrent: stillCurrent)
                        .id(screen.id + edge.rawValue)
                    if settings.compactRailFraction != nil {
                        Button("还原最小化按钮板的位置") {
                            update(screen) { $0.compactRailFraction = nil }
                        }
                        .accessibilityIdentifier("sidebar-restore-compact-position")
                    }
                    if let issue = host.sidebarPlacementStatus[screen.id] {
                        Text(issue).font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("sidebar-placement-issue")
                    }
                }
                // A constrained secondary screen can open directly here from
                // the menu. Recovery must be reachable without switching screens.
                if let boundary, screen.id == primaryID || boundary.actionableAdjustmentIssue != nil {
                    PublicBoundarySettings(boundary: boundary, showsBehaviorToggle: screen.id == primaryID,
                        openPermissions: openPermissions,
                        minimizeSidebar: host.configuration.surfaceMinimized ? nil : {
                            Task { _ = await host.setSurfaceMinimized(true) }
                        })
                }
                if screen.id == primaryID {
                    FullscreenToolPreferencesView(host: host, display: screen.id,
                        openPermissions: openPermissions, permissions: permissions)
                } else if !host.isPublicRelease && host.registry.preferences.contains(where: { $0.id == BuiltinCatalog.desktop && $0.enabled }) {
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
        }.formStyle(.grouped).toggleStyle(.switch).controlSize(.small)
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

struct SidebarThicknessSetting: View {
    let host: HostSession
    let screen: ScreenGeometry
    let stillCurrent: (ScreenGeometry) -> Bool
    @ViewState private var draftValue: Double?
    @ViewState private var revision: UInt64 = 0

    var body: some View {
        let settings = host.configuration.displays[screen.id] ?? .init()
        let horizontal = (settings.edge ?? host.configuration.edge).isHorizontal
        let extent = horizontal ? screen.visibleFrame.height : screen.visibleFrame.width
        let current = horizontal ? WorkbenchVisualPolicy.height(in: extent, settings: settings)
                                 : WorkbenchVisualPolicy.width(in: extent, settings: settings)
        LabeledContent(horizontal ? "高度" : "宽度") {
            VStack(alignment: .leading, spacing: 8) {
                Slider(value: Binding(get: {
                    draftValue ?? current
                }, set: { draftValue = $0 }),
                    in: horizontal ? WorkbenchVisualPolicy.heightRange(in: extent) : WorkbenchVisualPolicy.widthRange(in: extent),
                    step: 10, onEditingChanged: { editing in
                        guard !editing else {
                            revision &+= 1
                            draftValue = draftValue ?? current
                            return
                        }
                        let value = draftValue ?? current
                        guard stillCurrent(screen) else { draftValue = nil; return }
                        let saving = revision
                        Task {
                            _ = await host.updateDisplaySettings(id: screen.id) {
                                $0.measures[horizontal ? .panelHeight : .panelWidth] = Measure(value.rounded())
                                $0.measures[.reservedWidth] = nil
                            }
                            // A newer press owns the thumb. Never flash an older saved value.
                            if revision == saving { draftValue = nil }
                        }
                    })
                    .accessibilityLabel(horizontal ? "侧栏高度" : "侧栏宽度").accessibilityIdentifier("sidebar-width")
                HStack {
                    Text("紧凑")
                    Spacer()
                    Text("\(Int((draftValue ?? current).rounded())) pt").monospacedDigit()
                    Spacer()
                    Text("宽松")
                }.font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: 360)
        }
    }
}
