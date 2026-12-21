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
                    if dragging {
                        let remaining = max(0, extent - (avoids ? value + DesktopWorkArea.avoidanceClearance : 0))
                        Text(avoids ? "窗口可用\(horizontal ? "高度" : "宽度")约 \(Int(remaining)) pt" : "窗口可与侧栏重叠")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary).padding(.bottom, 9)
                    }
                }
            PreferenceGroup {
                HStack {
                    Text("停靠位置")
                    Spacer(minLength: 12)
                    PlacementOptions(edge: edge, select: select, accent: host.configuration.accent.color)
                        .frame(maxWidth: 304)
                }.frame(minHeight: 55)
                Divider()
                HStack {
                    Text(horizontal ? "高度" : "宽度")
                    Spacer(minLength: 12)
                    HStack(spacing: 14) {
                        Slider(value: track, in: range.lowerBound...max(range.upperBound, range.lowerBound + 1),
                               onEditingChanged: { active in
                            dragging = active
                            if active {
                                revision &+= 1
                            } else if let draft {
                                commit(draft, at: edge)
                            }
                        })
                        .disabled(range.upperBound == range.lowerBound)
                        .accessibilityLabel(horizontal ? "侧栏高度" : "侧栏宽度")
                        .accessibilityValue("\(Int(value.rounded())) pt")
                        .accessibilityIdentifier("sidebar-width")
                        Text("\(Int(value.rounded())) pt").font(.system(size: 12)).monospacedDigit()
                            .frame(width: 62, height: 27).background(.primary.opacity(0.035), in: .rect(cornerRadius: 8))
                            .accessibilityHidden(true)
                    }.frame(maxWidth: 304)
                }.frame(minHeight: 55)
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

private struct PlacementOptions: View {
    let edge: SurfaceEdge
    let select: (SurfaceEdge) -> Void
    let accent: Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @PlacementState private var hover: SurfaceEdge?

    private let choices: [(edge: SurfaceEdge, title: String)] = [(.left, "左侧"), (.right, "右侧"), (.top, "上方"), (.bottom, "下方")]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.edge) { choice in
                let active = edge == choice.edge
                Button {
                    if !active { select(choice.edge) }
                } label: {
                    Text(choice.title)
                        .font(.system(size: 13, weight: active ? .semibold : .regular))
                        .foregroundStyle(BoardSymbolStyle(accent: active ? accent : nil, fallback: .primary))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background {
                            if active {
                                Capsule().fill(scheme == .dark ? Color(white: 0.30) : .white)
                                    .overlay(Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.62 : 0.08),
                                                                  lineWidth: 0.8))
                                    .shadow(color: .black.opacity(0.09), radius: 2, y: 1)
                            } else if hover == choice.edge {
                                Capsule().fill(.primary.opacity(0.05))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hover = choice.edge } else if hover == choice.edge { hover = nil }
                }
            }
        }
        .padding(2)
        .background(.primary.opacity(scheme == .dark ? 0.09 : 0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.06), lineWidth: 0.6))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: edge)
        .onMoveCommand { direction in
            guard direction == .right || direction == .left, let index = choices.firstIndex(where: { $0.edge == edge }) else { return }
            let next = index + (direction == .right ? 1 : -1)
            if choices.indices.contains(next) { select(choices[next].edge) }
        }
        .accessibilityRepresentation {
            Picker("停靠位置", selection: Binding(get: { edge }, set: { select($0) })) {
                ForEach(choices, id: \.edge) { Text($0.title).tag($0.edge) }
            }.pickerStyle(.segmented)
        }
        .accessibilityIdentifier("sidebar-position")
    }
}
