import NearpaneCore
import SwiftUI

extension PaneAppearance {
    var scheme: ColorScheme? {
        switch mode {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

extension View {
    func paneAppearance(_ appearance: PaneAppearance) -> some View {
        // The hosting window must keep inheriting macOS. Writing a preferred
        // scheme there can feed the forced value back into Follow System.
        environment(\.paneAppearance, appearance)
            .transformEnvironment(\.colorScheme) { scheme in
                if let chosen = appearance.scheme { scheme = chosen }
            }
    }
}

/// An explicit material choice is local to this page. If its display
/// disconnects, keep the selection but never redirect its slider to a peer.
struct GlassEditDisplay {
    let screens: [ScreenGeometry]
    let windowID: String?
    let preferredID: String?
    let chosenID: String

    var sidebar: ScreenGeometry? { screens.first { $0.id == preferredID } ?? screens.first }
    var window: ScreenGeometry? { screens.first { $0.id == windowID } ?? sidebar }
    var target: ScreenGeometry? {
        chosenID.isEmpty ? window : screens.first { $0.id == chosenID }
    }

    func name(_ screen: ScreenGeometry) -> String {
        guard let index = screens.firstIndex(where: { $0.id == screen.id }) else { return "已断开" }
        let base = "显示器 \(index + 1)"
        return screen.id == sidebar?.id ? base + "（侧栏）" : base
    }
}

private typealias AppearanceState<Value> = State<Value>

private struct AppearancePreviewBorder: ViewModifier {
    let selected: Bool
    let accent: Color
    @Environment(\.paneAppearance) private var appearance
    @Environment(\.colorSchemeContrast) private var contrast
    @AppearanceState private var hovering = false

    func body(content: Content) -> some View {
        let strong = appearance.highContrast || contrast == .increased
        let outline: Color = selected ? (strong ? .primary : accent)
            : .primary.opacity(hovering ? (strong ? 1 : 0.36) : (strong ? 0.5 : 0))
        content
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(3)
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(outline, lineWidth: selected ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .onHover { hovering = $0 }
    }
}

struct PaneAppearanceSettings: View {
    let host: HostSession
    let display: GlassEditDisplay
    let choose: (String) -> Void
    private var screen: ScreenGeometry? { display.target }
    let stillCurrent: (ScreenGeometry) -> Bool
    let previewExposure: SettingsPreviewExposure?
    @Environment(\.accessibilityReduceTransparency) private var systemOpaque
    @Environment(\.colorSchemeContrast) private var systemContrast

    private var saved: PaneAppearance { host.configuration.paneAppearance }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 12) {
                    ForEach(PaneAppearance.Mode.allCases, id: \.self) { mode in
                        appearanceOption(mode)
                    }
                }
                PreferenceGroup {
                    AccentSettings(host: host).frame(minHeight: 54)
                }
                PreferenceSection("材质") {
                    displayChoice.padding(.vertical, 10)
                    if let screen {
                        Divider()
                        PanelGlassEditor(saved: (host.configuration.displays[screen.id] ?? .init()).glass,
                            withdrawal: previewExposure?.glassWithdrawal ?? 0,
                            preview: { glass in
                                guard glass == nil || stillCurrent(screen) else { return }
                                if let previewExposure {
                                    previewExposure.previewGlass(glass, host: host, display: screen.id)
                                } else { host.previewGlass(glass, on: screen.id) }
                            }, apply: { glass in
                                guard stillCurrent(screen) else { return }
                                await host.updateDisplaySettings(id: screen.id) { $0.glass = glass }
                            })
                            .id(screen.id)
                            .padding(.vertical, 12)
                    }
                }
                VStack(alignment: .leading, spacing: 9) {
                    PreferenceSection("全部显示器") {
                        PreferenceSwitch("降低透明度", isOn: Binding(get: { systemOpaque || saved.opaque }, set: { value in
                            Task { await host.updatePaneAppearance { $0.opaque = value } }
                        }))
                        .disabled(systemOpaque)
                        .accessibilityIdentifier("pane-reduce-transparency")
                        Divider()
                        PreferenceSwitch("增强对比度", isOn: Binding(get: { systemContrast == .increased || saved.highContrast }, set: { value in
                            Task { await host.updatePaneAppearance { $0.highContrast = value } }
                        }))
                        .disabled(systemContrast == .increased)
                        .accessibilityIdentifier("pane-increase-contrast")
                    }
                    if systemOpaque || systemContrast == .increased {
                        Text("跟随 macOS 辅助功能设置").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(.horizontal, 24).padding(.top, 9).padding(.bottom, 24)
        }
    }

    private var displayChoice: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let window = display.window {
                if display.screens.count > 1 || !display.chosenID.isEmpty {
                    Picker("调整显示器", selection: Binding(get: { display.chosenID }, set: choose)) {
                        Text("跟随本窗口 · \(display.name(window))").tag("")
                        if screen == nil { Text("所选显示器已断开").tag(display.chosenID) }
                        ForEach(display.screens, id: \.id) { item in
                            Text(display.name(item)).tag(item.id)
                        }
                    }
                    .accessibilityIdentifier("glass-edit-display")
                } else {
                    Text(display.name(window)).font(.callout)
                }
                if let screen {
                    Text(screen.id == window.id
                         ? "在本窗口和上方示意图中预览。"
                         : "在上方示意图中预览。本窗口仍使用\(display.name(window))的材质。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("请重新连接所选显示器，或改选其他显示器。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("暂时没有可用的显示器。").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func appearanceOption(_ mode: PaneAppearance.Mode) -> some View {
        let selected = saved.mode == mode
        let title = switch mode {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
        return Button {
            guard !selected else { return }
            Task { await host.updatePaneAppearance { $0.mode = mode } }
        } label: {
            VStack(spacing: 9) {
                ZStack {
                    sample(dark: mode == .dark)
                    if mode == .system {
                        sample(dark: true).mask {
                            HStack(spacing: 0) { Color.clear; Color.black }
                        }
                    }
                }
                .frame(width: 100, height: 58)
                .modifier(AppearancePreviewBorder(selected: selected, accent: host.configuration.accent.color))
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(BoardSymbolStyle(accent: selected ? host.configuration.accent.color : nil, fallback: .primary))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("pane-appearance-" + mode.rawValue)
    }

    private func sample(dark: Bool) -> some View {
        let settings = screen.map { host.panelPresentationSettings(on: $0.id).glass } ?? .init()
        let appearance = SurfaceGlassAppearance(settings: settings, role: .controls, dark: dark,
                                               opaque: systemOpaque || saved.opaque)
        let wash = appearance.wash
        return VStack(spacing: 2) {
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { index in
                    Circle().fill(index == 1 ? host.configuration.accent.color : .primary.opacity(0.56))
                        .frame(width: 4, height: 4).frame(width: 13)
                }
            }
            .frame(width: 52, height: 14)
            .background(wash, in: .rect(cornerRadius: 5))
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(.primary.opacity(0.55)).frame(width: 25, height: 2)
                Capsule().fill(.secondary.opacity(0.4)).frame(width: 39, height: 2)
                Capsule().fill(.secondary.opacity(0.4)).frame(width: 33, height: 2)
            }
            .frame(width: 52, height: 31)
            .background(wash, in: .rect(cornerRadius: 5))
        }
        .frame(width: 100, height: 58)
        .background {
            // A fixed horizon on both halves gives the transparency slider
            // a stable reference. The demo does not sample the desktop.
            let dawn = [Color(red: 0.70, green: 0.78, blue: 0.84), Color(red: 0.96, green: 0.90, blue: 0.82)]
            let dusk = [Color(red: 0.17, green: 0.21, blue: 0.28), Color(red: 0.56, green: 0.59, blue: 0.64)]
            LinearGradient(colors: dark ? dusk : dawn, startPoint: .top, endPoint: .bottom)
            Circle().fill(.white.opacity(0.84)).frame(width: 9, height: 9).offset(x: 36, y: -14)
            Path { ridge in
                ridge.move(to: CGPoint(x: 0, y: 19))
                ridge.addCurve(to: CGPoint(x: 100, y: 28), control1: CGPoint(x: 22, y: 15), control2: CGPoint(x: 59, y: 59))
                ridge.addLine(to: CGPoint(x: 100, y: 58))
                ridge.addLine(to: CGPoint(x: 0, y: 58))
            }.fill(dark ? Color(red: 0.32, green: 0.38, blue: 0.46) : Color(red: 0.61, green: 0.69, blue: 0.72))
            Path { shore in
                shore.move(to: CGPoint(x: 0, y: 50))
                shore.addQuadCurve(to: CGPoint(x: 100, y: 40), control: CGPoint(x: 61, y: 19))
                shore.addLine(to: CGPoint(x: 100, y: 58))
                shore.addLine(to: CGPoint(x: 0, y: 58))
            }.fill(dark ? Color(red: 0.12, green: 0.16, blue: 0.22) : Color(red: 0.39, green: 0.49, blue: 0.54))
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityHidden(true)
    }
}
