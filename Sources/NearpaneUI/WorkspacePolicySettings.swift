import NearpaneCore
import SwiftUI
import UniformTypeIdentifiers

private typealias ViewState<T> = State<T>
struct WorkspacePolicySettings: View {
    let host: HostSession
    @ViewState private var choosingApplication = false
    @ViewState private var applicationError: String?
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
    var body: some View {
        let prefs = host.workspacePreferencesDraft
        ScrollView {
            Form {
                Picker("普通新窗口", selection: Binding(get: { prefs.newWindow }, set: { v in edit { $0.newWindow = v } })) {
                    Text("优先进入独立工作空间").tag(NewWindowPlacement.newWorkspace)
                    Text("加入实际归属空间").tag(NewWindowPlacement.joinExisting)
                }
                Section("点击墙纸移开窗口") {
                    Text("「显示桌面」控制窗口是否移开。桌面文件和图标的显示方式可在 Nearpane 的「本屏窗口」中设置。")
                        .font(.caption)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                        Link("打开桌面与程序坞设置", destination: url)
                    }
                }
                Button("选择要排除的应用…") {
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
                        edit { $0.excludedApps.insert(id) }
                    } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError {
                        return
                    } catch { applicationError = "无法读取所选应用。请重新选择。" }
                }
                if let applicationError { Text(applicationError).font(.caption) }
                if let unsaved = host.unsavedWorkspacePreferences {
                    Text("应用规则尚未保存，请检查资料目录后重试。").font(.caption)
                    Button("重试保存") { host.setWorkspacePreferences(unsaved) }
                }
                ForEach(prefs.excludedApps.sorted(), id: \.self) { bundle in
                    HStack {
                        Text(applicationName(bundle)).help(bundle)
                        Spacer()
                        Button("取消排除") { edit { $0.excludedApps.remove(bundle) } }
                    }
                }
                if !prefs.windows.isEmpty {
                    Button("清除单个窗口的自定义规则") { edit { $0.windows.removeAll() } }
                    Text("恢复这些窗口的默认规则，保留按应用设置的排除项。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding()
        }
        .scrollIndicators(.hidden)
    }
}
