import AVFoundation
import Combine
import SaytileKit
import SwiftUI

private typealias ViewState<T> = State<T>

/// Checking readiness never opens the device. The VoiceSurface button owns capture.
public struct VoiceInputSettings: View {
    private let module: VoiceModule
    private let microphoneSettings: VoiceMicrophoneSettings
    @ViewState private var availability: SpeechAvailability?
    @ViewState private var route: VoiceInputRoute = .unknown
    private let textSize: AnyView?
    @ViewState private var preparing = false
    @ViewState private var error: String?
    @ViewState private var editingAPI = false
    @ViewState private var language: LanguagePreference = .chinese
    @ViewState private var region = "cn-beijing"
    @ViewState private var workspace = ""
    @ViewState private var expertKey = ""
    @ViewState private var fusionKey = ""
    @ViewState private var consent = false

    public init(module: VoiceModule, textSize: AnyView? = nil,
                microphoneSettings: VoiceMicrophoneSettings = .init()) {
        self.module = module
        self.microphoneSettings = microphoneSettings
        self.textSize = textSize
    }

    public var body: some View {
        Form {
            if let profile = module.recognitionProfile {
                Section("识别方式") {
                    LabeledContent("当前", value: profile.enabled ? "API · " + (profile.language?.label ?? "") : "本机")
                    if let issue = profile.issue { Text(issue).foregroundStyle(.secondary) }
                    if profile.needsCleanup {
                        Button(profile.enabled ? "切回本机并清除 API 密钥" : "清除 API 授权") {
                            Task {
                                do { try await module.disableAPI(); error = nil; await refresh() }
                                catch { self.error = error.localizedDescription }
                            }
                        }.disabled(module.changingRecognition)
                    } else if editingAPI {
                        apiForm
                    } else {
                        Button("使用在线识别…") { editingAPI = true; error = nil }
                    }
                }
            }
            if let models = module.localModels, module.recognitionProfile?.enabled != true {
                Section("本机识别") {
                    LabeledContent("模型状态", value: models.needsSetup ? "需要准备" : models.checked ? "已就绪" : "检查中…")
                    if models.needsSetup { prepareLocal(models) }
                    DisclosureGroup("模型选择") {
                        Picker("模型", selection: Binding(get: { models.requested }, set: { choice in
                            models.requested = choice
                            Task { _ = await models.resolve(inventory: true) }
                        })) {
                            Text("自动").tag(Optional<LocalASRID>.none)
                            ForEach(LocalASRID.consumer.filter { models.available.contains($0) || models.requested == $0 },
                                    id: \.rawValue) { id in Text(id.title).tag(Optional(id)) }
                        }.disabled(module.isListening || module.busy || models.preparing)
                        if let choice = models.current { LabeledContent("当前模型", value: choice.title) }
                        if models.checked, !models.needsSetup, !models.available.contains(.qwen) { prepareLocal(models) }
                        if let availability, availability.supported && !availability.installed {
                            Button(preparing ? "正在准备…" : "准备 Apple 中文识别资源") {
                                guard !preparing else { return }
                                preparing = true
                                error = nil
                                Task {
                                    do { try await AppleSpeechService.prepare() }
                                    catch { self.error = error.localizedDescription }
                                    await refresh()
                                    preparing = false
                                }
                            }.disabled(preparing)
                        }
                    }
                    if let failure = models.failure { Text(failure).foregroundStyle(.secondary) }
                }
            }
            Section("本机输入") {
                VoiceMicrophonePermission(settings: microphoneSettings)
                LabeledContent("输入设备", value: route.label)
                if let notice = module.draftSaveIssue ?? module.issue ?? module.insertionNotice,
                   !notice.contains("检测到合盖") {
                    Text(notice).foregroundStyle(.secondary)
                }
                if module.recognitionProfile?.enabled != true && (module.localModels?.current == nil || module.localModels?.current == .apple) {
                    Text(availability?.message ?? "正在检查 Apple 中文识别资源…")
                }
                Button("重新检查") { Task { await refresh() } }.disabled(preparing)
            }
            if let textSize { Section { textSize } }
            if let error { Text(error).foregroundStyle(.secondary).textSelection(.enabled) }
        }.formStyle(.grouped).scrollContentBackground(.hidden).task { await refresh() }
        .modifier(VoiceRouteObserver(route: $route))
        .onDisappear { clearDraft() }
    }

    private func prepareLocal(_ models: VoiceLocalModels) -> some View {
        Button(models.preparing ? "正在准备…" : "下载中文识别模型（约 713 MB）") {
            Task { await models.prepare(.qwen) }
        }.disabled(models.preparing || module.isListening || module.busy)
    }

    @ViewBuilder private var apiForm: some View {
        Picker("识别语言", selection: $language) {
            ForEach([LanguagePreference.chinese, .english, .chineseEnglishMixed], id: \.self) { Text($0.label).tag($0) }
        }.onChange(of: language) { expertKey = ""; consent = false }
        if language == .chinese {
            Picker("Qwen 地域", selection: $region) {
                Text("北京").tag("cn-beijing")
                Text("新加坡").tag("ap-southeast-1")
            }.onChange(of: region) { expertKey = ""; consent = false }
            TextField("Qwen Workspace ID", text: $workspace)
                .onChange(of: workspace) { consent = false }
        }
        let expert = ASRModelRegistry.provider(for: language)?.label ?? ""
        SecureField(expert + " API Key", text: $expertKey)
        SecureField("OpenAI API Key", text: $fusionKey)
        Toggle("允许 " + expert + " 处理本次启用后的录音，并允许 OpenAI GPT-6 Astra 处理识别文字。服务可能计费。", isOn: $consent)
        HStack {
            Button("启用 API") {
                Task {
                    do {
                        try await module.enableAPI(language: language, workspace: workspace, region: region,
                                                   expertKey: expertKey, fusionKey: fusionKey, consent: consent)
                        error = nil
                    } catch { self.error = error.localizedDescription }
                    clearDraft()
                }
            }.disabled(!consent || expertKey.isEmpty || fusionKey.isEmpty || (language == .chinese && workspace.isEmpty)
                       || module.changingRecognition)
            Button("取消") { clearDraft() }
        }
    }
    private func clearDraft() {
        expertKey = ""; fusionKey = ""; consent = false; editingAPI = false
    }

    private func refreshDevice() {
        route = VoiceInputRoute.current()
    }

    private func refresh() async {
        refreshDevice()
        _ = await module.localModels?.resolve(inventory: true)
        availability = await AppleSpeechService.availability()
    }

}

struct VoiceRouteObserver: ViewModifier {
    @Binding var route: VoiceInputRoute

    func body(content: Content) -> some View {
        content.onAppear { update() }
            .task {
                for await _ in VoiceInputRouteObservation.shared.changes() { update() }
            }
            .onReceive(Publishers.MergeMany([AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification,
                NSApplication.didBecomeActiveNotification, NSApplication.didChangeScreenParametersNotification].map {
                    NotificationCenter.default.publisher(for: $0)
                })) { _ in update() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in update() }
    }

    private func update() { route = VoiceInputRoute.current() }
}

/// A nonactivating board need not make Nearpane the active application
/// when the user leaves System Settings. Re-read the grant even if the
/// default input device itself did not change.
struct VoiceGrantObserver: ViewModifier {
    @Binding var microphone: AVAuthorizationStatus

    func body(content: Content) -> some View {
        content
            .onAppear { refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didDeactivateApplicationNotification)) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == "com.apple.systempreferences" { refresh() }
            }
    }

    private func refresh() { microphone = AVCaptureDevice.authorizationStatus(for: .audio) }
}

/// The host owns the sidebar handoff. A standalone settings surface can
/// still report launch failures without prompting for microphone access.
@MainActor
public struct VoiceMicrophoneSettings {
    private let open: @MainActor () -> Bool

    public init(open: @escaping @MainActor () -> Bool = VoiceMicrophoneSettings.openSystemPane) {
        self.open = open
    }

    public static func openSystemPane() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        else { return false }
        return NSWorkspace.shared.open(url)
    }

    public func openingIssue(for grant: AVAuthorizationStatus) -> String? {
        guard grant == .denied else { return nil }
        return open() ? nil : "未能打开系统设置，请重试。"
    }
}

/// One live system grant, shared by both settings surfaces. Reading never starts capture.
public struct VoiceMicrophonePermission: View {
    @ViewState private var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    private let settings: VoiceMicrophoneSettings
    @ViewState private var openingIssue: String?
    public init(settings: VoiceMicrophoneSettings = .init()) { self.settings = settings }

    public var body: some View {
        LabeledContent("麦克风") {
            Text(permissionLabel).foregroundStyle(.secondary)
                .accessibilityIdentifier("settings-permission-microphone")
            if microphone == .denied {
                Button("打开系统设置") {
                    let grant = AVCaptureDevice.authorizationStatus(for: .audio)
                    microphone = grant
                    openingIssue = settings.openingIssue(for: grant)
                }
                if let openingIssue {
                    Text(openingIssue).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("microphone-settings-open-failed")
                }
            }
        }
        .modifier(VoiceGrantObserver(microphone: $microphone))
        .onChange(of: microphone) { _, grant in if grant != .denied { openingIssue = nil } }
    }

    private var permissionLabel: String {
        switch microphone {
        case .authorized: "已允许"
        case .notDetermined: "首次开始收音时询问"
        case .denied: "系统未允许"
        case .restricted: "系统已限制访问"
        @unknown default: "状态未知"
        }
    }
}
