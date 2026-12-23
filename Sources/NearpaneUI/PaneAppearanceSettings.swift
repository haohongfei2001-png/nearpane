import NearpaneCore
import SwiftUI

private struct PaneAppearanceKey: EnvironmentKey {
    static let defaultValue = PaneAppearance()
}

extension EnvironmentValues {
    var paneAppearance: PaneAppearance {
        get { self[PaneAppearanceKey.self] }
        set { self[PaneAppearanceKey.self] = newValue }
    }
}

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

struct PaneAppearanceSettings: View {
    let host: HostSession
    let screen: ScreenGeometry?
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
                VStack(alignment: .leading, spacing: 9) {
                    Text("材质").font(.system(size: 13, weight: .semibold)).padding(.leading, 4)
                    PreferenceGroup {
                        if let screen {
                            PanelGlassEditor(saved: (host.configuration.displays[screen.id] ?? .init()).glass,
                                withdrawal: previewExposure?.glassWithdrawal ?? 0,
                                preview: { glass in
                                    if let previewExposure {
                                        previewExposure.previewGlass(glass, host: host, display: screen.id)
                                    } else { host.previewGlass(glass, on: screen.id) }
                                }, apply: { glass in
                                    guard stillCurrent(screen) else { return }
                                    await host.updateDisplaySettings(id: screen.id) { $0.glass = glass }
                                })
                                .id(screen.id)
                                .padding(.vertical, 12)
                            Divider()
                        }
                        PlacementSwitch("降低透明度", isOn: Binding(get: { systemOpaque || saved.opaque }, set: { value in
                            Task { await host.updatePaneAppearance { $0.opaque = value } }
                        }))
                        .disabled(systemOpaque).frame(minHeight: 52)
                        .accessibilityIdentifier("pane-reduce-transparency")
                        Divider()
                        PlacementSwitch("增强对比度", isOn: Binding(get: { systemContrast == .increased || saved.highContrast }, set: { value in
                            Task { await host.updatePaneAppearance { $0.highContrast = value } }
                        }))
                        .disabled(systemContrast == .increased).frame(minHeight: 52)
                        .accessibilityIdentifier("pane-increase-contrast")
                    }
                    Text(systemOpaque || systemContrast == .increased
                         ? "macOS 已开启的辅助功能会保持开启。"
                         : "当前显示器上的按钮板、呈现板、主窗口和引导共用这一透明度。文字和图片保持清晰。")
                        .font(.caption).foregroundStyle(.secondary).padding(.leading, 4)
                }
            }.padding(.horizontal, 32).padding(.top, 9).padding(.bottom, 24)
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
                .clipShape(.rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.15), lineWidth: 0.7))
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? host.configuration.accent.color : .clear,
                                                                          lineWidth: 2))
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
        .background(LinearGradient(colors: dark ? [.indigo, Color(white: 0.10)] : [.cyan.opacity(0.45), .indigo.opacity(0.62)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityHidden(true)
    }
}
