import NearpaneCore
import SwiftUI

private typealias PlacementState<Value> = State<Value>

struct PreferenceCapsule: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.background {
            Capsule().fill(scheme == .dark ? .white.opacity(0.12) : .white.opacity(0.78))
                .overlay(Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 0.7))
                .shadow(color: .black.opacity(0.04), radius: 5, y: 2)
        }
    }
}

struct PreferenceGroup<Content: View>: View {
    @Environment(\.paneAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
                let strong = appearance.highContrast || contrast == .increased
                shape.fill(.white.opacity(scheme == .dark ? 0.075 : 0.74))
                    .overlay(shape.strokeBorder(.primary.opacity(strong ? 0.46 : 0.09), lineWidth: strong ? 1 : 0.7))
            }
    }
}

struct PlacementMonitorMenu: View {
    let host: HostSession, screens: [ScreenGeometry]
    let placementChanged: () -> Void

    private var title: String {
        guard let preferred = host.configuration.preferredDisplayID else { return "主显示器" }
        guard let index = screens.firstIndex(where: { $0.id == preferred }) else { return "显示器已断开" }
        return "显示器 \(index + 1)"
    }

    var body: some View {
        Menu {
            Picker("侧栏显示在", selection: Binding(get: { host.configuration.preferredDisplayID ?? "" }, set: { id in
                Task {
                    if await host.setPlacement(edge: host.configuration.edge, displayID: id.isEmpty ? nil : id) {
                        placementChanged()
                    }
                }
            })) {
                Text("主显示器").tag("")
                ForEach(Array(screens.enumerated()), id: \.element.id) { index, screen in
                    Text("显示器 \(index + 1) · \(Int(screen.frame.width)) × \(Int(screen.frame.height))").tag(screen.id)
                }
                if let missing = host.configuration.preferredDisplayID, !screens.contains(where: { $0.id == missing }) {
                    Text("未连接的显示器").tag(missing).disabled(true)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "display")
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
            }.font(.system(size: 12))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.primary)
        .padding(.horizontal, 13).frame(height: 32).modifier(PreferenceCapsule())
        .accessibilityLabel("侧栏显示在").accessibilityValue(title).accessibilityIdentifier("sidebar-display")
    }
}

struct SidebarThicknessSetting: View {
    let host: HostSession
    let screen: ScreenGeometry
    let stillCurrent: (ScreenGeometry) -> Bool
    let previewHeight: CGFloat
    let avoids: Bool
    let select: (SurfaceEdge) -> Void
    @PlacementState private var draft: Double?
    @PlacementState private var revision: UInt64 = 0
    @PlacementState private var dragging = false

    private var settings: DisplaySettings { host.configuration.displays[screen.id] ?? .init() }
    private var edge: SurfaceEdge { settings.edge ?? host.configuration.edge }

    var body: some View {
        let horizontal = edge.isHorizontal
        let extent = horizontal ? screen.visibleFrame.height : screen.visibleFrame.width
        let current = horizontal ? WorkbenchVisualPolicy.height(in: extent, settings: settings)
                                 : WorkbenchVisualPolicy.width(in: extent, settings: settings)
        let range = horizontal ? WorkbenchVisualPolicy.heightRange(in: extent) : WorkbenchVisualPolicy.widthRange(in: extent)
        let value = draft ?? current
        let track = Binding(get: { draft ?? current }, set: { new in
            draft = new.rounded()
            // Accessibility and keyboard adjustments may not start a tracking session.
            if !dragging { commit(new, at: edge) }
        })
        VStack(spacing: 0) {
            PlacementMiniature(screen: screen, edge: edge, thickness: value, avoids: avoids, select: select)
                .frame(height: previewHeight)
                .padding(.top, 20).padding(.bottom, 39)
                .overlay(alignment: .bottom) {
                    if !dragging {
                        Text("点按预览图的四边切换停靠位置").font(.caption).foregroundStyle(.secondary).padding(.bottom, 9)
                    } else {
                        let remaining = max(0, extent - (avoids ? value + DesktopWorkArea.avoidanceClearance : 0))
                        Text(avoids ? "窗口可用\(horizontal ? "高度" : "宽度")约 \(Int(remaining)) pt" : "窗口可与侧栏重叠")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary).padding(.bottom, 9)
                    }
                }
            PreferenceGroup {
                HStack {
                    Text(horizontal ? "高度" : "宽度")
                    Spacer(minLength: 12)
                    HStack(spacing: 14) {
                        NativePreferenceSlider(label: horizontal ? "侧栏高度" : "侧栏宽度",
                                               identifier: "sidebar-width", value: track, range: range) { active in
                            dragging = active
                            if active {
                                revision &+= 1
                            } else if let draft {
                                commit(draft, at: edge)
                            }
                        }
                        Text("\(Int(value.rounded())) pt").font(.system(size: 12)).monospacedDigit()
                            .frame(width: 62, height: 27).background(.primary.opacity(0.035), in: .rect(cornerRadius: 8))
                            .accessibilityHidden(true)
                    }.frame(maxWidth: 304)
                }.frame(minHeight: 55)
                Divider()
                HStack {
                    let w = horizontal ? WorkbenchVisualPolicy.width(in: screen.visibleFrame.width, settings: settings) : value
                    let h = horizontal ? value : settings.preferredNotebookHeight
                    Text("呈现板").foregroundStyle(.secondary)
                    Text("\(Int(w.rounded())) × \(Int(h.rounded())) pt")
                        .monospacedDigit().foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("恢复默认尺寸") {
                        guard stillCurrent(screen), !dragging else { return }
                        revision &+= 1
                        draft = nil
                        Task { @MainActor in
                            guard stillCurrent(screen) else { return }
                            _ = await host.updateDisplaySettings(id: screen.id) {
                                $0.measures[.panelWidth] = nil
                                $0.measures[.reservedWidth] = nil
                                $0.measures[.panelHeight] = nil
                                $0.notebookHeight = nil
                            }
                        }
                    }
                    .buttonStyle(.plain).foregroundStyle(.tint)
                    .accessibilityIdentifier("sidebar-reset-size")
                    .disabled(dragging || (settings.notebookHeight == nil && settings.measures[.panelWidth] == nil
                        && settings.measures[.reservedWidth] == nil && settings.measures[.panelHeight] == nil))
                }
                .font(.callout).frame(minHeight: 42)
            }
        }
        .onChange(of: screen) { _, _ in draft = nil; dragging = false; revision &+= 1 }
    }

    private func commit(_ value: Double, at expected: SurfaceEdge) {
        revision &+= 1
        let saving = revision
        Task { @MainActor in
            guard revision == saving else { return }
            defer { if revision == saving { draft = nil } }
            guard stillCurrent(screen), edge == expected else { return }
            _ = await host.updateDisplaySettings(id: screen.id) {
                $0.measures[expected.isHorizontal ? .panelHeight : .panelWidth] = Measure(value.rounded())
                $0.measures[.reservedWidth] = nil
            }
        }
    }
}

struct PlacementSwitch: View {
    let title: String
    @Binding var value: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._value = isOn
    }

    var body: some View {
        HStack {
            Text(title).accessibilityHidden(true)
            Spacer()
            Toggle(title, isOn: $value).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}
