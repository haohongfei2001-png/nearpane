import AppKit
import Combine
import SwiftUI
import NearpaneCore
import NearpaneUI
#if canImport(Sparkle)
import Sparkle
#endif

/// One updater belongs to the owning Host. Showing a panel never creates one.
@MainActor
final class ApplicationUpdater: NSObject, ObservableObject {
    @Published private(set) var canCheck = false
    @Published private(set) var automaticChecks = false
    @Published private(set) var automaticDownloads = false
    @Published private var resultMessage: String?
    private(set) var status: String {
        get { Self.displayStatus(result: resultMessage, summary: automaticUpdateSummary) }
        set { resultMessage = newValue }
    }

    // Idle state follows the live Sparkle preferences. A delivery, error or
    // prepared installer remains independent of subsequent toggle changes.
    static func displayStatus(result: String?, summary: String) -> String { result ?? summary }
    @Published private(set) var offeredVersion: String?
    @Published private(set) var installationDeferred = false
    @Published private(set) var sessionInProgress = false
    @Published private(set) var installOnQuit = false
    @Published private var installationAdmission = UpdateInstallationAdmission()
    var openManagement: (() -> Void)?
    weak var writingModules: EmbeddedModules?
    private let allowNetwork: Bool
    private let bundle: Bundle
    private let installationBlock: @MainActor () -> String?
    private let activityBlock: @MainActor () async -> String?
    private let relaunchCheckTimeout: Duration
    private var started = false
    private var stopped = false
    private var pendingInstallation: (() -> Void)?
    @Published private var checkingRelaunch = false
    private var installationGeneration: UInt64 = 0
    private var presentationGeneration: UInt64 = 0
    private var installerRequestedTermination = false
    private var installOnQuitHandler: (() -> Void)?
    private var engineReady = false
    var manualUpdates: Bool { bundle.object(forInfoDictionaryKey: "NearpaneUpdateMode") as? String == "manual" }
    #if canImport(Sparkle)
    let userDriver = EmbeddedUpdateUserDriver()
    private var engine: SPUUpdater?
    private var observations: [NSKeyValueObservation] = []
    #endif

    init(allowNetwork: Bool, bundle: Bundle = .main, relaunchCheckTimeout: Duration = .seconds(15),
         activityBlock: @escaping @MainActor () async -> String? = { nil },
         installationBlock: @escaping @MainActor () -> String? = { nil }) {
        self.allowNetwork = allowNetwork
        self.bundle = bundle
        self.installationBlock = installationBlock
        self.activityBlock = activityBlock
        self.relaunchCheckTimeout = relaunchCheckTimeout
        resultMessage = allowNetwork ? "更新尚未开始检查。" : "隔离验收期间不连接更新服务。"
        super.init()
        #if canImport(Sparkle)
        userDriver.requestManagement = { [weak self] in self?.openManagement?() }
        userDriver.reportStatus = { [weak self] in self?.status = $0 }
        userDriver.reportOffer = { [weak self] in self?.offeredVersion = $0 }
        userDriver.retryInstallation = { [weak self] install in self?.deferInstallation(install) }
        userDriver.installationPresentationChanged = { [weak self] phase in
            guard let self, !stopped else { return }
            presentationGeneration &+= 1
            // A fresh installer retry replaces a previous on-quit fallback,
            // even if its activity check is still suspended. Do not start it
            // until the user presses the driver's button. A result must stay
            // actionable until its acknowledgement finishes the Sparkle cycle.
            if phase == .idle {
                // Dismissing the installer also expires a retry already handed
                // to the Host. A quit that actually began still belongs to its
                // caller until AppKit replies or Sparkle ends the cycle.
                if pendingInstallation != nil {
                    discardPendingInstallation()
                    status = "本次安装已暂缓。你可以重新检查更新。"
                }
            } else if phase != .installing {
                invalidateInstallationActions()
            } else {
                // The on-quit block belongs to the earlier staging phase. A
                // second refusal must reuse the driver's current retry only.
                installOnQuitHandler = nil
                installOnQuit = false
                if pendingInstallation != nil { discardPendingInstallation() }
            }
        }
        #endif
    }

    func start() {
        guard !started, !stopped else { return }
        started = true
        guard allowNetwork else { return }
        if manualUpdates {
            status = "此版本通过 Nearpane 官网手动更新。退出后替换「应用程序」中的 Nearpane，模块选择、设置和个人资料会保留。"
            return
        }
        #if canImport(Sparkle)
        // Finder can launch an installed app on a read-only translocation mount.
        // Only replacing the bundle needs a writable volume. Profiles live elsewhere.
        if (try? bundle.bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true {
            status = Locale.preferredLanguages.first?.hasPrefix("en") == true
                ? "This copy is read-only. To update, quit Nearpane and open the copy in Applications."
                : "当前副本只读。如需更新，请退出 Nearpane，再从「应用程序」打开已安装的副本。"
            return
        }
        if let problem = ApplicationUpdatePolicy.configurationProblem(bundle.infoDictionary ?? [:]) {
            status = problem
            return
        }
        let engine = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: userDriver, delegate: self)
        self.engine = engine
        engine.sendsSystemProfile = false
        // Info.plist supplies defaults. Sparkle owns the user's persistent choices;
        // setting either preference on launch would undo an explicit opt-out.
        automaticChecks = engine.automaticallyChecksForUpdates
        automaticDownloads = engine.automaticallyDownloadsUpdates
        do {
            try engine.start()
            engineReady = true
            if userDriver.phase == .idle && !installOnQuit {
                resultMessage = nil
            }
        } catch {
            status = "更新暂不可用。" + error.localizedDescription
            return
        }
        observations = [
            engine.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            },
            engine.observe(\.automaticallyChecksForUpdates, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            },
            engine.observe(\.automaticallyDownloadsUpdates, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            },
            engine.observe(\.sessionInProgress, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            }
        ]
        #else
        status = "此工程构建不包含更新组件。"
        #endif
    }

    func stop() {
        stopped = true
        canCheck = false
        finishUpdateCycle()
        engineReady = false
        #if canImport(Sparkle)
        observations.removeAll()
        userDriver.stop()
        #endif
    }

    var mayChangePreference: Bool { allowNetwork && engineReady && !stopped && !manualUpdates }

    var hasUpdateResult: Bool { resultMessage != nil }

    var automaticUpdateSummary: String {
        if !automaticChecks { return "自动检查已关闭，你仍可随时手动检查更新。" }
        if !automaticDownloads { return "每天自动检查更新；下载和安装由你选择。" }
        return "每天自动检查并在后台下载更新，准备完成后在正常退出时安装；不会为更新主动中断当前任务。"
    }

    var canInstallPreparedUpdate: Bool {
        !stopped && installOnQuitHandler != nil && !installationDeferred && !installerRequestedTermination
            && !driverOwnsInstallationAction
    }

    private var driverOwnsInstallationAction: Bool {
        #if canImport(Sparkle)
        return (userDriver.phase == .available || userDriver.phase == .ready || userDriver.phase == .installing)
            && userDriver.primaryTitle != nil
        #else
        return false
        #endif
    }

    var canSwitchProfile: Bool {
        guard !stopped else { return false }
        #if canImport(Sparkle)
        let busy = engine?.sessionInProgress ?? false
        #else
        let busy = false
        #endif
        return installationAdmission.permitsProfileSwitch(sessionInProgress: busy,
            installationDeferred: pendingInstallation != nil)
    }

    func setAutomaticChecks(_ enabled: Bool) {
        guard mayChangePreference else { return }
        #if canImport(Sparkle)
        engine?.automaticallyChecksForUpdates = enabled
        refresh()
        #endif
    }

    func setAutomaticDownloads(_ enabled: Bool) {
        guard mayChangePreference else { return }
        #if canImport(Sparkle)
        engine?.automaticallyDownloadsUpdates = enabled
        refresh()
        #endif
    }

    /// Sparkle has already downloaded, verified and staged this update. Registering
    /// it must never call the immediate handler or request application termination.
    @discardableResult
    func registerInstallationOnQuit(version: String, install: @escaping () -> Void) -> Bool {
        guard !stopped else { return false }
        #if canImport(Sparkle)
        // A newly staged update supersedes any previous driver's retry.
        if userDriver.terminationRetry != nil { userDriver.dismissUpdateInstallation() }
        #endif
        discardPendingInstallation()
        installerRequestedTermination = false
        installOnQuitHandler = install
        installOnQuit = true
        installationAdmission.acceptInstallation()
        offeredVersion = version
        status = "Nearpane \(version) 已准备好，将在正常退出时自动安装。也可选择现在安装并重新打开。"
        return true
    }

    func preparedAction() -> @MainActor () -> Void {
        let generation = installationGeneration
        let presentation = presentationGeneration
        return { [weak self] in
            guard let self, canInstallPreparedUpdate, generation == installationGeneration,
                  presentation == presentationGeneration else { return }
            openManagement?()
            // Presenting the existing window may synchronously end this
            // Sparkle cycle. Do not revive its handler or admit a replacement.
            guard canInstallPreparedUpdate, generation == installationGeneration,
                  presentation == presentationGeneration, let install = installOnQuitHandler else { return }
            deferInstallation(install)
        }
    }

    func installPreparedUpdate() {
        preparedAction()()
    }

    func check() {
        guard !stopped else { return }
        #if canImport(Sparkle)
        guard userDriver.phase == .idle, canCheck, let engine else { openManagement?(); return }
        // The checking callback owns the single navigation. Later download,
        // readiness and error callbacks only update the existing page.
        status = "正在检查 Nearpane 更新…"
        engine.checkForUpdates()
        #else
        openManagement?()
        #endif
    }

    private func liveRelaunchBlock() async -> String? {
        if let problem = installationBlock() { return problem }
        let activity = await activityBlock()
        return installationBlock() ?? activity
    }

    func deferInstallation(_ install: @escaping () -> Void) {
        guard !stopped else { return }
        // The user-driver retry can arrive while a refused on-quit installation
        // already owns a pending handler. The newest explicit request replaces
        // it and gets a fresh check; it must not consume a click and do nothing.
        installationGeneration &+= 1
        // Sparkle can call willInstall before asking us to postpone, including
        // synchronously inside its immediate handler. Until the postponed
        // handler is admitted, a user Quit is still an ordinary Host drain.
        installerRequestedTermination = false
        checkingRelaunch = false
        pendingInstallation = install
        installationDeferred = true
        continueInstallation()
    }

    func continueInstallation() {
        guard !stopped, let install = pendingInstallation, !checkingRelaunch else { return }
        checkingRelaunch = true
        installationGeneration &+= 1
        let generation = installationGeneration
        let admission = ApplicationTerminationPreparation(timeout: relaunchCheckTimeout) { [weak self] failure in
            guard let self, !stopped, installationGeneration == generation else { return }
            checkingRelaunch = false
            status = failure.timedOut
                ? "安装前的保存或任务检查仍未完成。资料会继续保留，请稍后选择继续安装。"
                : failure.reason
        }
        Task {
            var problem: String?
            let permitted = await admission.check(.update, reason: { problem ?? "暂时无法安装，请稍后重试。" }, operation: {
                problem = await liveRelaunchBlock()
                return problem == nil
            })
            // The old cycle may finish while its live check is suspended. Never
            // run a later cycle's handler using the old check's result, or clear
            // the later cycle's in-flight state when the old result arrives.
            guard !stopped, installationGeneration == generation else { return }
            guard permitted, admission.commit() else { return }
            pendingInstallation = nil
            installationDeferred = false
            installerRequestedTermination = true
            status = "正在安全退出并安装更新…"
            // Sparkle may synchronously ask to postpone its relaunch from this
            // handler. That callback must be able to begin a fresh admission.
            checkingRelaunch = false
            install()
        }
    }

    func willRequestInstallation() {
        guard !stopped else { return }
        installerRequestedTermination = true
        installationAdmission.acceptInstallation()
    }

    /// A background download or staged install does not own an ordinary Quit.
    /// Only an active installer can bind an AppKit request to its generation.
    var terminationGeneration: UInt64? {
        installerRequestedTermination ? installationGeneration : nil
    }

    /// Capture the exact retry before replying to AppKit. A replacement can
    /// already be pending when an old save finishes, or arrive synchronously
    /// while AppKit delivers the refusal to its original caller.
    func retryAfterRefusal(of request: UInt64?, reason: String) -> (@MainActor () -> Bool)? {
        guard let request, request == terminationGeneration else { return nil }
        terminationWasCancelled(reason: reason)
        return installationRetry()
    }

    func terminationWasCancelled(reason: String? = nil) {
        guard !stopped else { return }
        let wasInstalling = installerRequestedTermination || pendingInstallation != nil
        // This identity belongs to one termination request. Keeping it after a
        // refusal makes every later ordinary Quit repeat an installation-only
        // barrier, even though the Host can safely save and stop those modules.
        installerRequestedTermination = false
        installationGeneration &+= 1
        checkingRelaunch = false
        guard wasInstalling else { return }
        offerOnQuitRetryIfNeeded()
        status = reason.map { "安装暂缓。" + $0 } ?? "安装暂缓。请先完成阻止退出的操作，再选择继续安装。"
    }

    /// An AppKit refusal sheet may outlive its Sparkle offer. Bind retry to
    /// this exact admission and UI action. Never replace it with NSApp.terminate:
    /// an ordinary quit lacks the installer's fresh checks and relaunch intent.
    func installationRetry() -> (@MainActor () -> Bool)? {
        guard !stopped, !checkingRelaunch, !installerRequestedTermination else { return nil }
        let generation = installationGeneration
        let presentation = presentationGeneration
        if installationDeferred, pendingInstallation != nil {
            return { [weak self] in
                guard let self, !stopped, installationGeneration == generation,
                      presentationGeneration == presentation, pendingInstallation != nil,
                      !checkingRelaunch, !installerRequestedTermination else { return false }
                continueInstallation()
                return true
            }
        }
        #if canImport(Sparkle)
        if userDriver.phase == .installing, userDriver.terminationRetry != nil, driverOwnsInstallationAction {
            return { [weak self] in
                guard let self, !stopped, installationGeneration == generation,
                      presentationGeneration == presentation, userDriver.phase == .installing,
                      userDriver.terminationRetry != nil, driverOwnsInstallationAction,
                      !checkingRelaunch, !installerRequestedTermination else { return false }
                userDriver.performPrimary()
                return true
            }
        }
        #endif
        return nil
    }

    private func offerOnQuitRetryIfNeeded() {
        guard !driverOwnsInstallationAction, pendingInstallation == nil else { return }
        #if canImport(Sparkle)
        pendingInstallation = userDriver.terminationRetry ?? installOnQuitHandler
        #else
        pendingInstallation = installOnQuitHandler
        #endif
        installationDeferred = pendingInstallation != nil
    }

    private func discardPendingInstallation() {
        installationGeneration &+= 1
        checkingRelaunch = false
        pendingInstallation = nil
        installationDeferred = false
    }

    private func invalidateInstallationActions() {
        discardPendingInstallation()
        installerRequestedTermination = false
        installOnQuitHandler = nil
        installOnQuit = false
    }

    /// Sparkle has invalidated this cycle's driver. Its independent installer
    /// may still be alive, so retain that profile-switch admission; its old UI
    /// and relaunch closures must nevertheless never control another cycle.
    func finishUpdateCycle() {
        invalidateInstallationActions()
        installationAdmission.cancelDownload()
        #if canImport(Sparkle)
        userDriver.dismissUpdateInstallation()
        #endif
    }

    /// Some Sparkle paths do not deliver the postpone callback. Recheck in the Host's
    /// termination barrier before stopping capture or restoring managed windows.
    func permitsTermination() async -> Bool {
        await permitsTermination(for: terminationGeneration)
    }

    func permitsTermination(for request: UInt64?) async -> Bool {
        guard let generation = request else { return true }
        guard !stopped, terminationGeneration == generation else { return false }
        let problem = await liveRelaunchBlock()
        // An obsolete installer request cannot be reclassified as a new
        // ordinary Quit just because its cycle ended while saving.
        guard !stopped, terminationGeneration == generation else { return false }
        if let problem {
            status = problem
            // Sparkle permits reusing its on-quit immediate handler after a refused
            // termination. Expose a user-driven retry, never retry automatically.
            offerOnQuitRetryIfNeeded()
            return false
        }
        return true
    }

    #if canImport(Sparkle)
    private func refresh() {
        guard !stopped else { return }
        guard let updater = engine else { return }
        canCheck = !stopped && updater.canCheckForUpdates
        automaticChecks = updater.automaticallyChecksForUpdates
        automaticDownloads = updater.automaticallyDownloadsUpdates
        sessionInProgress = updater.sessionInProgress
    }
    #endif
}

#if canImport(Sparkle)
extension ApplicationUpdater: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        // Historical SUFeedURL defaults must not override the signed product channel.
        ApplicationUpdatePolicy.feedURL
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard allowNetwork, !stopped else { throw updateError("此运行环境已停止更新检查。") }
        if let problem = installationBlock() { throw updateError(problem) }
        if let problem = ApplicationUpdatePolicy.configurationProblem(bundle.infoDictionary ?? [:]) {
            throw updateError(problem)
        }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        guard allowNetwork, !stopped else { throw updateError("此运行环境已停止更新。") }
        if let problem = installationBlock() { throw updateError(problem) }
        guard let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              ApplicationUpdatePolicy.accepts(currentVersion: version, currentBuild: build,
                  candidateVersion: item.displayVersionString, candidateBuild: item.versionString,
                  feedSignatureValid: item.signingValidationStatus == .succeeded) else {
            throw updateError("无法验证更新签名或版本顺序，已停止此更新。")
        }
        let destination = item.isInformationOnlyUpdate ? item.infoURL : item.fileURL
        guard ApplicationUpdatePolicy.isSecureUpdateURL(destination) else {
            throw updateError("更新下载地址不符合安全要求。")
        }
    }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool {
        ApplicationUpdatePolicy.isSecureUpdateURL(item.releaseNotesURL)
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem,
                 with request: NSMutableURLRequest) {
        guard !stopped else { return }
        // Automatic downloads do not pass through a user-driver Install choice.
        installationAdmission.acceptDownload()
        if userDriver.phase == .idle {
            offeredVersion = "\(item.displayVersionString)（\(item.versionString)）"
            status = "正在后台下载 Nearpane \(offeredVersion ?? item.displayVersionString)…"
        }
    }

    func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        guard !stopped else { return }
        if userDriver.phase == .idle { status = "更新已下载，正在校验并准备安装…" }
    }

    func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: Error) {
        guard !stopped else { return }
        // This callback proves a pre-install download failed. A later installer
        // admission is intentionally not released by cancelDownload().
        installationAdmission.cancelDownload()
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        // YES retains the immediate handler while Sparkle waits for normal quit.
        // A prepared update pauses further cycles until it is applied; it never
        // requests a restart just because the app has become idle.
        registerInstallationOnQuit(version: "\(item.displayVersionString)（\(item.versionString)）",
            install: immediateInstallHandler)
    }

    @objc(updater:userDidMakeChoice:forUpdate:state:)
    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        guard !stopped, choice == .install else { return }
        if state.stage == .notDownloaded {
            installationAdmission.acceptDownload()
        } else {
            installationAdmission.acceptInstallation()
        }
    }

    func userDidCancelDownload(_ updater: SPUUpdater) {
        guard !stopped else { return }
        installationAdmission.cancelDownload()
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        willRequestInstallation()
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard !stopped else { return true }
        installationAdmission.acceptInstallation()
        deferInstallation(installHandler)
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        guard !stopped else { return }
        finishUpdateCycle()
        if let problem = error as NSError? {
            if problem.domain == SUSparkleErrorDomain && problem.code == Int(SUError.noUpdateError.rawValue) {
                status = "当前已经是可用的最新版本。"
            } else if problem.domain == SUSparkleErrorDomain &&
                [SUError.installationCanceledError.rawValue, SUError.installationAuthorizeLaterError.rawValue]
                .map(Int.init).contains(problem.code) {
                status = "更新已取消，当前版本可继续使用。"
            } else {
                status = "更新未完成。" + problem.localizedDescription
            }
        }
        refresh()
    }

    private func updateError(_ message: String) -> NSError {
        NSError(domain: "com.holdsnow.nearpane.update", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message])
    }
}
#endif

struct ApplicationUpdateSettings: View {
    @ObservedObject var updater: ApplicationUpdater
    #if canImport(Sparkle)
    @ObservedObject private var driver: EmbeddedUpdateUserDriver
    #endif

    init(updater: ApplicationUpdater) {
        self.updater = updater
        #if canImport(Sparkle)
        driver = updater.userDriver
        #endif
    }

    var body: some View {
        if updater.manualUpdates {
            Section("更新") {
                Text(statusText).font(.callout).foregroundStyle(.secondary)
                    .accessibilityIdentifier("np.update.status")
                Link("从官网下载更新", destination: PublicReleasePreset.downloadPage)
                    .accessibilityIdentifier("np.update.website")
            }
        } else {
            Section("自动更新") {
                Toggle("每天检查更新", isOn: Binding(get: { updater.automaticChecks },
                    set: { updater.setAutomaticChecks($0) }))
                    .disabled(!updater.mayChangePreference)
                    .accessibilityIdentifier("np.update.daily")
                Toggle("自动下载并在退出时安装", isOn: Binding(get: { updater.automaticDownloads },
                    set: { updater.setAutomaticDownloads($0) }))
                    .disabled(!updater.mayChangePreference || !updater.automaticChecks)
                    .accessibilityIdentifier("np.update.automatic-download")
            }
            Section("更新") {
                if updater.hasUpdateResult {
                    Text(statusText).font(.callout).foregroundStyle(.secondary)
                        .accessibilityIdentifier("np.update.status")
                }
                if updater.installOnQuit && (!updater.automaticChecks || !updater.automaticDownloads) {
                    Text("已下载的更新仍会在退出时安装。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if updater.canInstallPreparedUpdate {
                    Button("安装并重新打开", action: updater.preparedAction())
                        .accessibilityIdentifier("np.update.install-now")
                }
                if updater.installationDeferred {
                    if let modules = updater.writingModules, modules.hasPendingWriting {
                        modules.writingCopyButton
                    }
                    if let modules = updater.writingModules, modules.hasPendingVoiceDrafts {
                        modules.voiceCopyButton
                    }
                    let retry = updater.installationRetry()
                    Button("继续安装") { _ = retry?() }
                        .disabled(retry == nil)
                        .accessibilityIdentifier("np.update.continue")
                }
                #if canImport(Sparkle)
                if !updater.installationDeferred && EmbeddedUpdateProgress.hasContent(driver) {
                    EmbeddedUpdateProgress(driver: driver)
                }
                #endif
                if !updater.installationDeferred && !updater.sessionInProgress {
                    Button(updater.offeredVersion == nil ? "检查更新…" : "查看更新…") { updater.check() }
                        .disabled(!updater.canCheck).accessibilityIdentifier("np.update.check")
                }
            }
        }
    }

    private var statusText: String {
        switch updater.status {
        case "隔离验收期间不连接更新服务。", "此工程构建不包含更新组件。":
            "此版本暂不支持自动更新。"
        default:
            updater.status
        }
    }
}
