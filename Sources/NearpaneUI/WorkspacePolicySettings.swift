import NearpaneCore
import SwiftUI
import UniformTypeIdentifiers

private typealias ViewState<T> = State<T>
struct WorkspacePolicySettings: View {
    let host: HostSession
    // Compatibility with the former caller while the latest Host settings merge.
    var showWindowManagement: () -> Void = {}
    @ViewState private var choosingApplication = false
    @ViewState private var applicationError: String?
    private enum ApplicationRule: Hashable { case automatic, naturalSize, centered, excluded }
    static func exclusionIdentifier(at url: URL) -> String? {
        guard url.isFileURL, url.pathExtension.lowercased() == "app", let bundle = Bundle(url: url),
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              let executable = bundle.executableURL, FileManager.default.isExecutableFile(atPath: executable.path),
              let id = bundle.bundleIdentifier, !id.isEmpty, id.count <= 255,
              !id.contains(where: \.isWhitespace) else { return nil }
        return id
    }
    private func applicationName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              let bundle = Bundle(url: url), bundle.bundleIdentifier == id else { return id }
        return bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ??
            bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? url.deletingPathExtension().lastPathComponent
    }
    @discardableResult private func edit(_ change: (inout WorkspacePreferences) -> Void) -> Bool {
        var prefs = host.workspacePreferencesDraft
        change(&prefs)
        return host.setWorkspacePreferences(prefs)
    }
    private func applicationRule(_ id: String, in prefs: WorkspacePreferences) -> ApplicationRule {
        if prefs.excludedApps.contains(id) { return .excluded }
        switch prefs.applicationLayouts?[id] ?? .automatic {
        case .automatic: return .automatic
        case .naturalSize: return .naturalSize
        case .centered: return .centered
        }
    }
    private func setRule(_ rule: ApplicationRule, for id: String) {
        edit { prefs in
            if rule == .excluded { prefs.excludedApps.insert(id); return }
            prefs.excludedApps.remove(id)
            var layouts = prefs.applicationLayouts ?? [:]
            switch rule {
            case .automatic: layouts[id] = .automatic
            case .naturalSize: layouts[id] = .naturalSize
            case .centered: layouts[id] = .centered
            case .excluded: break
            }
            prefs.applicationLayouts = layouts
        }
    }
    var body: some View {
        let prefs = host.workspacePreferencesDraft
        let applications = prefs.excludedApps.union(Set((prefs.applicationLayouts ?? [:]).keys)).sorted()
        ScrollView {
            Form {
                Picker("新窗口", selection: Binding(get: { prefs.newWindow }, set: { v in edit { $0.newWindow = v } })) {
                    Text("单独成组").tag(NewWindowPlacement.newWorkspace)
                    Text("加入当前应用的窗口组").tag(NewWindowPlacement.joinExisting)
                }
                Section("点击墙纸移开窗口") {
                    Text("「显示桌面」控制窗口是否移开。桌面文件和图标的显示方式可在 Nearpane 的「本屏窗口」中设置。")
                        .font(.caption)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                        Link("打开桌面与程序坞设置", destination: url)
                    }
                }
                Button("添加应用规则…") {
                    applicationError = nil
                    choosingApplication = true
                }
                .fileImporter(isPresented: $choosingApplication, allowedContentTypes: [.applicationBundle]) { result in
                    do {
                        let url = try result.get()
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        guard let id = Self.exclusionIdentifier(at: url) else {
                            applicationError = "无法确认所选应用的身份。"; return
                        }
                        edit { prefs in
                            var layouts = prefs.applicationLayouts ?? [:]
                            if layouts[id] == nil { layouts[id] = .automatic }
                            prefs.applicationLayouts = layouts
                        }
                    } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError {
                        return
                    } catch { applicationError = "无法读取所选应用。请重新选择。" }
                }
                if let applicationError { Text(applicationError).font(.caption) }
                if let unsaved = host.unsavedWorkspacePreferences {
                    Text("应用规则尚未保存，请检查资料目录后重试。").font(.caption)
                    Button("重试保存") { host.setWorkspacePreferences(unsaved) }
                }
                ForEach(applications, id: \.self) { bundle in
                    HStack {
                        Text(applicationName(bundle)).help(bundle)
                        Spacer()
                        Picker("窗口布局", selection: Binding(get: { applicationRule(bundle, in: prefs) },
                                                              set: { setRule($0, for: bundle) })) {
                            Text("自动平铺").tag(ApplicationRule.automatic)
                            Text("保留自然尺寸").tag(ApplicationRule.naturalSize)
                            Text("居中常用尺寸").tag(ApplicationRule.centered)
                            Text("不参与调度").tag(ApplicationRule.excluded)
                        }.labelsHidden()
                        Button("移除规则") {
                            edit { $0.excludedApps.remove(bundle); $0.applicationLayouts?[bundle] = nil }
                        }
                    }
                }
                Text("布局规则用于新建或成员变化的窗口组。手动调整后，切回时会保持最近的布局。居中常用尺寸使用工作区宽高的四分之三。")
                    .font(.caption).foregroundStyle(.secondary)
                if !prefs.windows.isEmpty {
                    Button("清除单个窗口的自定义规则") { edit { $0.windows.removeAll() } }
                    Text("恢复这些窗口的默认规则，保留按应用设置的排除项。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding()
        }
    }
}
