#if canImport(NearpaneTray)
import AppKit
import NearpaneTray
import SwiftUI

struct TrayBehaviorSettings: View {
    let module: TrayModule
    let openPermissions: () -> Void

    var body: some View {
        Form {
            Section {
                if module.captureDisablePending {
                    Button("重新保存关闭内置截图") { module.setBuiltInCaptureEnabled(false) }
                }
                if module.canRepairCapturePreferences {
                    Button("保留原件并开启内置截图") { module.setBuiltInCaptureEnabled(true) }
                } else if !module.captureSettingsUnavailable {
                    Toggle("内置截图", isOn: Binding(get: { !module.builtInCaptureDisabled },
                                                  set: { module.setBuiltInCaptureEnabled($0) }))
                        .accessibilityIdentifier("settings-tray-built-in-capture")
                    if module.builtInCaptureDisabled {
                        Text("点按截图板可浏览或收起。收录系统截图不受影响。").font(.caption)
                    }
                }
                Picker("默认截图方式", selection: Binding(get: { module.defaultCapture },
                                                     set: { module.setDefaultCapture($0) })) {
                    ForEach(TrayCapture.menuCases, id: \.self) { Text($0.label).tag($0) }
                }.accessibilityIdentifier("settings-tray-default-capture")
                    .disabled(module.captureSettingsUnavailable)
                Toggle("悬停预览截图", isOn: Binding(get: { module.screenshotHoverPreview },
                                                  set: { module.setScreenshotHoverPreview($0) }))
                    .accessibilityIdentifier("settings-tray-hover-preview")
                Picker("截图在侧栏的显示时长", selection: Binding(get: { module.screenshotDisplaySeconds }, set: { module.setScreenshotDisplaySeconds($0) })) {
                    ForEach([30.0, 60, 120, 300, 600, 1800], id: \.self) { seconds in
                        Text(seconds < 60 ? "30 秒" : "\(Int(seconds / 60)) 分钟").tag(Optional(seconds))
                    }
                    if let saved = module.screenshotDisplaySeconds, ![30.0, 60, 120, 300, 600, 1800].contains(saved) {
                        Text("\(saved.formatted()) 秒").tag(Optional(saved))
                    }
                    Text("不限时").tag(Optional<Double>.none)
                }.accessibilityIdentifier("settings-tray-duration")
                if let issue = module.preferencesIssue {
                    Text(issue).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-tray-save-issue")
                    if module.hoverDisablePending {
                        Button("重试保存") { module.setScreenshotHoverPreview(false) }
                    }
                }
            } footer: {
                Text("到期后截图从默认视图收起，仍可在侧栏下滑查看。仓库中的原图会保留。")
            }
            Section("收录系统截图") {
                if let directory = module.collectionSourceDirectory {
                    LabeledContent("来源文件夹") {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([directory])
                        } label: {
                            Label(directory.lastPathComponent, systemImage: "folder")
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .buttonStyle(.link)
                        .help(directory.path)
                        .accessibilityIdentifier("settings-tray-collection-source")
                    }
                    Button("停止收录") { module.stopCollecting() }
                        .accessibilityIdentifier("settings-tray-stop-collection")
                } else {
                    Button("选择系统截图文件夹…", action: chooseFolder)
                        .disabled(!module.active || !module.connected)
                        .accessibilityIdentifier("settings-tray-collection-folder")
                    if module.hasSavedCollection && module.active && module.connected {
                        if module.collectionStopPending {
                            Button("重试停止收录") { module.stopCollecting() }
                        } else {
                            Button("重新连接文件夹") { Task { await module.recheckCollection() } }
                            Button("取消文件夹选择") { module.stopCollecting() }
                        }
                    }
                    if !module.active {
                        Text("启用截图板后可连接文件夹。").font(.caption).foregroundStyle(.secondary)
                    } else if !module.connected {
                        Button(module.connecting ? "正在连接…" : "重新连接") { Task { await module.connect() } }
                            .disabled(module.connecting)
                            .accessibilityIdentifier("settings-tray-reconnect")
                    }
                }
                if let issue = module.settingsIssue, issue != module.preferencesIssue {
                    Text(issue).font(.caption).foregroundStyle(.secondary)
                }
            }
            if module.attachmentAccessNotice != nil {
                Section {
                    Button("查看浏览器权限…", action: openPermissions)
                }
            }
        }.formStyle(.grouped).controlSize(.small)
    }

    private func chooseFolder() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        picker.prompt = "选择"
        picker.begin { response in
            guard response == .OK, let url = picker.url else { return }
            Task { await module.collect(from: url) }
        }
    }
}

#if NEARPANE_LEGACY_FILES
private typealias FileSettingsState<Value> = State<Value>

struct FileBehaviorSettings: View {
    let module: FileTrayModule
    let permissions: ProductPermissions
    @FileSettingsState private var settingsOpenFailed = false
    var body: some View {
        Form {
            Section {
                Toggle("自动收录下载文件", isOn: Binding(get: { module.collectDownloads }, set: { module.setCollectDownloads($0) }))
                    .accessibilityIdentifier("settings-file-downloads")
                if module.collectDownloads {
                    if !module.active {
                        Text("启用文件板后开始收录。").font(.caption).foregroundStyle(.secondary)
                    } else if let issue = module.downloadsIssue {
                        Text(settingsOpenFailed && module.downloadsPermissionRequired
                             ? "未能打开系统设置。请在「隐私与安全性 → 文件与文件夹」中允许 Nearpane 访问下载文件夹。"
                             : issue)
                            .font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings-file-downloads-issue")
                        HStack {
                            if module.downloadsPermissionRequired {
                                Button("打开系统设置…") {
                                    let opened = permissions.openRelatedSystemSettings {
                                        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") else { return false }
                                        return NSWorkspace.shared.open(url)
                                    }
                                    settingsOpenFailed = !opened
                                }
                                .accessibilityIdentifier("settings-file-downloads-permission")
                            }
                            Button("重试") { settingsOpenFailed = false; module.retryDownloads() }
                                .accessibilityIdentifier("settings-file-downloads-retry")
                        }
                    } else if !module.downloadsAreObserved {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("正在连接下载文件夹…").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("仅收录开启后出现在下载文件夹中的新文件，原文件保留。")
            }
            Section {
                Picker("文件在侧栏的显示时长", selection: Binding(get: { module.fileDisplaySeconds }, set: { module.setFileDisplaySeconds($0) })) {
                    ForEach([60.0, 300, 600, 1800], id: \.self) { seconds in
                        Text("\(Int(seconds / 60)) 分钟").tag(Optional(seconds))
                    }
                    if let saved = module.fileDisplaySeconds, ![60.0, 300, 600, 1800].contains(saved) {
                        Text("\(saved.formatted()) 秒").tag(Optional(saved))
                    }
                    Text("不限时").tag(Optional<Double>.none)
                }.accessibilityIdentifier("settings-file-duration")
                if let issue = module.preferencesIssue {
                    Text(issue).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-file-save-issue")
                }
            } footer: {
                Text("到期后文件从默认视图收起，仍可在侧栏下滑查看。保存副本会保留。")
            }
        }.formStyle(.grouped).controlSize(.small)
        .onChange(of: module.downloadsPermissionRequired) { _, _ in settingsOpenFailed = false }
    }
}
#endif
#endif
