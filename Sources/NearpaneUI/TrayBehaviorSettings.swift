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
                Picker("默认截图方式", selection: Binding(get: { module.defaultCapture }, set: { module.setDefaultCapture($0) })) {
                    Text("窗口").tag(TrayCapture.window)
                    Text("区域").tag(TrayCapture.region)
                    Text("全屏").tag(TrayCapture.fullScreen)
                }.accessibilityIdentifier("settings-tray-mode")
                Picker("自动收起", selection: Binding(get: { module.screenshotDisplaySeconds }, set: { module.setScreenshotDisplaySeconds($0) })) {
                    ForEach([30.0, 60, 120, 300, 600, 1800], id: \.self) { seconds in
                        Text(seconds < 60 ? "30 秒后" : "\(Int(seconds / 60)) 分钟后").tag(Optional(seconds))
                    }
                    if let saved = module.screenshotDisplaySeconds, ![30.0, 60, 120, 300, 600, 1800].contains(saved) {
                        Text("\(saved.formatted()) 秒后").tag(Optional(saved))
                    }
                    Text("从不").tag(Optional<Double>.none)
                }.accessibilityIdentifier("settings-tray-duration")
                if let issue = module.preferencesIssue {
                    Text(issue).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-tray-save-issue")
                }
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
                        Button("重新连接文件夹") { Task { await module.recheckCollection() } }
                        Button("取消文件夹选择") { module.stopCollecting() }
                    }
                    if !module.active {
                        Text("启用截图板后可连接文件夹。").font(.caption).foregroundStyle(.secondary)
                    } else if !module.connected {
                        Button(module.connecting ? "正在连接…" : "重新连接") { Task { await module.connect() } }
                            .disabled(module.connecting)
                            .accessibilityIdentifier("settings-tray-reconnect")
                    }
                }
                if let issue = module.issue, issue != module.preferencesIssue {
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

struct FileBehaviorSettings: View {
    let module: FileTrayModule
    var body: some View {
        Form {
            Section {
                Toggle("自动收录下载文件", isOn: Binding(get: { module.collectDownloads }, set: { module.setCollectDownloads($0) }))
                    .accessibilityIdentifier("settings-file-downloads")
                if module.collectDownloads {
                    if !module.active {
                        Text("启用文件板后开始收录。").font(.caption).foregroundStyle(.secondary)
                    } else if let issue = module.downloadsIssue {
                        Text(issue).font(.caption).foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings-file-downloads-issue")
                        HStack {
                            if module.downloadsPermissionRequired {
                                Button("打开系统设置…") {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                            }
                            Button("重试") { module.retryDownloads() }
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
                Picker("自动收起", selection: Binding(get: { module.fileDisplaySeconds }, set: { module.setFileDisplaySeconds($0) })) {
                    ForEach([60.0, 300, 600, 1800], id: \.self) { seconds in
                        Text("\(Int(seconds / 60)) 分钟后").tag(Optional(seconds))
                    }
                    if let saved = module.fileDisplaySeconds, ![60.0, 300, 600, 1800].contains(saved) {
                        Text("\(saved.formatted()) 秒后").tag(Optional(saved))
                    }
                    Text("从不").tag(Optional<Double>.none)
                }.accessibilityIdentifier("settings-file-duration")
                if let issue = module.preferencesIssue {
                    Text(issue).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-file-save-issue")
                }
            }
        }.formStyle(.grouped).controlSize(.small)
    }
}
#endif
