import NearpaneCore
import SwiftUI

private typealias ViewState<Value> = State<Value>

/// User-facing controls are deliberately narrower than internal layout tokens.
public enum DisplaySettingsScope: Equatable, Sendable {
    case global, voice, tray, spaces
    var metrics: [DisplayMetric] {
        switch self {
        case .global: [.panelWidth]
        case .voice: [.textSize]
        case .tray: []
        case .spaces: [.labelSize]
        }
    }
}

public struct WorkspaceDisplaySettings: View {
    let host: HostSession, screens: [ScreenGeometry], request: (String) -> Void, dismiss: (String) -> Void
    let stillCurrent: (ScreenGeometry) -> Bool
    let scope: DisplaySettingsScope
    let previewExposure: SettingsPreviewExposure?
    @ViewState private var chosen = ""

    // Historical acceptance callers remain source-compatible; old element-size
    // arguments no longer expose controls or override product defaults.
    public init(host: HostSession, screens: [ScreenGeometry], request: @escaping (String) -> Void,
                dismiss: @escaping (String) -> Void, initialMetric: DisplayMetric = .panelWidth,
                stillCurrent: @escaping (ScreenGeometry) -> Bool = { _ in true },
                previewExposure: SettingsPreviewExposure? = nil, voiceCompact: Bool = false,
                trayRows: Int = 0, lyricsHeight: Double = 0, scope: DisplaySettingsScope = .global) {
        self.host = host; self.screens = screens; self.request = request; self.dismiss = dismiss
        self.stillCurrent = stillCurrent; self.scope = scope
        self.previewExposure = previewExposure
    }

    public var body: some View {
        if scope == .global {
            Form {
                Section("颜色") { AccentSettings(host: host) }
                if let screen = selectedScreen {
                    let target = screens.firstIndex { $0.id == screen.id }.map { "显示器 \($0 + 1)" }
                    Section(screens.count > 1 ? "侧栏材质 · " + (target ?? "当前显示器") : "侧栏材质") {
                        PanelGlassEditor(saved: (host.configuration.displays[screen.id] ?? .init()).glass,
                            withdrawal: previewExposure?.glassWithdrawal ?? 0,
                            preview: { glass in
                                if let previewExposure { previewExposure.previewGlass(glass, host: host, display: screen.id) }
                                else { host.previewGlass(glass, on: screen.id) }
                            }, apply: { glass in
                                guard stillCurrent(screen) else { return }
                                await host.updateDisplaySettings(id: screen.id) { $0.glass = glass }
                            })
                            .id(screen.id)
                    }
                }
            }.formStyle(.grouped).controlSize(.small)
        } else {
            ModuleTextSizeSettings(host: host, screens: screens, scope: scope, stillCurrent: stillCurrent)
        }
    }

    private var selectedScreen: ScreenGeometry? {
        screens.first(where: { $0.id == host.configuration.preferredDisplayID }) ?? screens.first
    }

}

/// A bounded typography choice belongs to the module whose text it changes.
struct ModuleTextSizeSettings: View {
    let host: HostSession, screens: [ScreenGeometry], scope: DisplaySettingsScope
    var stillCurrent: (ScreenGeometry) -> Bool = { _ in true }
    @ViewState private var chosen = ""

    var body: some View {
        if let metric = scope.metrics.first, scope == .voice || scope == .spaces,
           let screen = screens.first(where: { $0.id == chosen })
            ?? screens.first(where: { $0.id == host.configuration.preferredDisplayID }) ?? screens.first {
            VStack(alignment: .leading, spacing: 12) {
                if scope == .spaces && screens.count > 1 {
                    Picker("显示器", selection: Binding(get: { screen.id }, set: { chosen = $0 })) {
                        ForEach(Array(screens.enumerated()), id: \.element.id) { index, display in
                            Text("显示器 \(index + 1)").tag(display.id)
                        }
                    }
                }
                HStack(spacing: 20) {
                    Text(scope == .voice ? "侧栏文字大小" : "窗口名称大小")
                    Spacer(minLength: 8)
                    Picker("文字大小", selection: Binding(get: {
                        let settings = host.configuration.displays[screen.id] ?? .init()
                        return TextSize.nearest(settings.measures[metric]?.points(in: screen.visibleFrame.width)
                            ?? metric.factory.value, metric: metric)
                    }, set: { size in
                        guard stillCurrent(screen) else { return }
                        Task {
                            await host.updateDisplaySettings(id: screen.id) {
                                $0.measures[metric] = size == .standard ? nil : Measure(size.points(metric: metric))
                            }
                        }
                    })) {
                        Text("小").tag(TextSize.small)
                        Text("标准").tag(TextSize.standard)
                        Text("大").tag(TextSize.large)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 200)
                        .accessibilityIdentifier(scope == .voice ? "voice-text-size" : "spaces-text-size")
                }
            }
        }
    }

    private enum TextSize: Int, CaseIterable {
        case small, standard, large
        func points(metric: DisplayMetric) -> Double {
            metric == .textSize ? WorkbenchVisualPolicy.voiceTextSizes[rawValue] : WorkbenchVisualPolicy.windowLabelSizes[rawValue]
        }
        static func nearest(_ value: Double, metric: DisplayMetric) -> Self {
            allCases.min { abs($0.points(metric: metric) - value) < abs($1.points(metric: metric) - value) } ?? .standard
        }
    }
}

/// Compatibility for historical recovery receipts; there is no user-facing reset control.
struct DisplaySizeReset {
    let screen: ScreenGeometry, saved: DisplaySettings, group: DisplayMetricGroup?
    func applying(to current: DisplaySettings, on live: ScreenGeometry) -> DisplaySettings? {
        guard live == screen, current == saved else { return nil }
        let next = current.restoringSizes(group: group)
        return next == current ? nil : next
    }
}
