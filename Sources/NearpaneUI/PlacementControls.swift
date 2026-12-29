import NearpaneCore
import SwiftUI

private typealias PlacementState<Value> = State<Value>

struct PreferenceCapsule: ViewModifier {
    @Environment(\.paneAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @PlacementState private var hovering = false

    func body(content: Content) -> some View {
        let strong = appearance.highContrast || contrast == .increased
        content.background {
            Capsule().fill(.primary.opacity(hovering ? 0.10 : 0.055))
                .overlay {
                    if strong { Capsule().strokeBorder(.primary, lineWidth: 1) }
                }
                .allowsHitTesting(false)
        }
        .onHover { hovering = $0 }
    }
}

/// Quiet secondary actions share a stationary hit area. Keep the keyboard
/// focus ring and use a single neutral fill for pointer feedback.
struct PreferenceActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.paneAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @PlacementState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let active = enabled && (hovering || configuration.isPressed)
        let strong = appearance.highContrast || contrast == .increased
        configuration.label
            .contentShape(Rectangle())
            .background {
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                shape.fill(.primary.opacity(active ? (configuration.isPressed ? 0.13 : 0.065) : 0))
                    .overlay {
                        if strong && active { shape.strokeBorder(.primary, lineWidth: 1) }
                    }
                    .allowsHitTesting(false)
            }
            .opacity(enabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// Shared with General so page changes don't shift a heading or group edge.
struct PreferenceSection<Rows: View>: View {
    let title: LocalizedStringKey
    let rows: Rows

    init(_ title: LocalizedStringKey, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .padding(.leading, 4).accessibilityAddTraits(.isHeader)
            PreferenceGroup { rows }
        }
    }
}

struct PreferenceGroup<Content: View>: View {
    @Environment(\.paneAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
                let strong = appearance.highContrast || contrast == .increased
                shape.fill(.white.opacity(scheme == .dark ? 0.085 : 0.78))
                    .overlay(shape.strokeBorder(.primary.opacity(strong ? 0.68 : 0.08), lineWidth: strong ? 1 : 1 / max(scale, 1)))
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
                .padding(.horizontal, 13).frame(height: 32).contentShape(Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(.primary)
        .modifier(PreferenceCapsule())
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
    @PlacementState private var draft: (axis: DisplayMetric, value: Double)?
    @PlacementState private var dragging = false

    private var settings: DisplaySettings { host.configuration.displays[screen.id] ?? .init() }
    private var edge: SurfaceEdge { settings.edge ?? host.configuration.edge }
    private var vertical: Bool { edge.isHorizontal || host.configuration.surfaceMinimized }

    var body: some View {
        let widthLimits = settings.panelExtentRange(for: .panelWidth, on: screen, edge: edge)
        let heightLimits = edge.isHorizontal
            ? settings.panelExtentRange(for: .panelHeight, on: screen, edge: edge)
            : DisplaySettings.notebookHeightRange
        let width = draft.flatMap { $0.axis == .panelWidth ? $0.value : nil }
            ?? (vertical ? WorkbenchVisualPolicy.continuousWidth(in: screen.visibleFrame.width, settings: settings)
                       : WorkbenchVisualPolicy.width(in: screen.visibleFrame.width, settings: settings))
        let height = draft.flatMap { $0.axis == .panelHeight ? $0.value : nil }
            ?? (edge.isHorizontal ? WorkbenchVisualPolicy.height(in: screen.visibleFrame.height, settings: settings)
            : vertical ? WorkbenchButtonGrid.railLength(available: heightLimits.upperBound, manual: settings.notebookHeight)
                       : settings.preferredNotebookHeight)
        VStack(spacing: 0) {
            PlacementMiniature(screen: screen, edge: edge, thickness: edge.isHorizontal ? height : width,
                avoids: avoids, select: select, vertical: vertical, viewport: .init(width: width, height: height))
                .frame(height: previewHeight)
                .padding(.vertical, 20)
            PreferenceGroup {
                slider(.panelWidth, width, limits: widthLimits)
                Divider()
                slider(.panelHeight, height, limits: heightLimits)
                Divider()
                HStack {
                    Spacer()
                    Button {
                        guard stillCurrent(screen), !dragging else { return }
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
                    } label: {
                        Text("恢复默认尺寸").padding(.horizontal, 6).frame(minHeight: 28)
                    }
                    .buttonStyle(PreferenceActionStyle()).foregroundStyle(.tint)
                    .accessibilityIdentifier("sidebar-reset-size")
                    .disabled(dragging || (settings.notebookHeight == nil && settings.measures[.panelWidth] == nil
                        && settings.measures[.reservedWidth] == nil && settings.measures[.panelHeight] == nil))
                }
                .font(.callout).frame(minHeight: 42)
            }
        }
        .onChange(of: screen) { _, _ in draft = nil; dragging = false }
    }

    private func slider(_ axis: DisplayMetric, _ value: Double, limits: ClosedRange<Double>) -> some View {
        let width = axis == .panelWidth
        let stepped = vertical != width
        let label = width ? "宽度" : "高度"
        let range = limits.lowerBound...(stepped
            ? WorkbenchButtonGrid.snapped(limits.upperBound, minimum: limits.lowerBound) : limits.upperBound)
        let track = Binding(get: { value }, set: { raw in
            let next = stepped ? WorkbenchButtonGrid.snapped(raw, minimum: range.lowerBound) : raw.rounded()
            draft = (axis, next)
            if !dragging { commit(next, axis: axis, at: edge) }
        })
        return HStack {
            Text(label)
            Spacer(minLength: 12)
            HStack(spacing: 14) {
                NativePreferenceSlider(label: "侧栏" + label, identifier: width ? "sidebar-width" : "sidebar-height",
                                       value: track, range: range, step: stepped ? WorkbenchButtonGrid.railPitch : nil) { active in
                    dragging = active
                    if !active, let draft, draft.axis == axis { commit(draft.value, axis: axis, at: edge) }
                }
                Text("\(Int(value.rounded())) pt").font(.system(size: 12)).monospacedDigit()
                    .frame(width: 62, height: 27).background(.primary.opacity(0.035), in: .rect(cornerRadius: 8))
                    .accessibilityHidden(true)
            }.frame(maxWidth: 304)
        }.frame(minHeight: 48)
    }

    private func commit(_ value: Double, axis: DisplayMetric, at expected: SurfaceEdge) {
        Task { @MainActor in
            defer {
                if !dragging, draft?.axis == axis, draft?.value == value { draft = nil }
            }
            guard stillCurrent(screen), edge == expected else { return }
            _ = await host.updateDisplaySettings(id: screen.id) {
                if axis == .panelHeight && !expected.isHorizontal {
                    $0.notebookHeight = value
                } else {
                    $0.measures[axis] = Measure(value)
                    if axis == .panelWidth { $0.measures[.reservedWidth] = nil }
                }
            }
        }
    }
}

// Keep one semantic control with the same binding and disabled state
// as the switch's pointer and keyboard actions.
struct PreferenceSwitch: View {
    let title: LocalizedStringKey
    let height: CGFloat
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var enabled

    init(_ title: LocalizedStringKey, height: CGFloat = 52, isOn: Binding<Bool>) {
        self.title = title
        self.height = height
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { if enabled { isOn.toggle() } }
        }
            .toggleStyle(.switch).controlSize(.small)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(title))
            .accessibilityAction { if enabled { isOn.toggle() } }
    }
}
