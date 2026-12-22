#if canImport(Sparkle)
import AppKit
import Combine
import Foundation
import NearpaneCore
import Sparkle
import SwiftUI

/// Sparkle supplies update mechanics; Nearpane supplies every product interaction
/// inside its retained main window. This driver has no windows, alerts or sheets.
@MainActor
final class EmbeddedUpdateUserDriver: NSObject, ObservableObject, SPUUserDriver {
    enum Phase: Equatable { case idle, permission, checking, available, downloading, extracting, ready, installing, result }
    struct Offer {
        let version: String
        let build: String
        let stage: SPUUserUpdateStage
        let userInitiated: Bool
        var informationOnly = false
        var notes: String?
        var informationURL: URL?
        var label: String { "\(version)（\(build)）" }
    }
    @Published private(set) var phase = Phase.idle
    @Published private(set) var progress: Double?
    @Published private(set) var primaryTitle: String?
    @Published private(set) var secondaryTitle: String?
    @Published private(set) var releaseNotes: String?
    @Published private(set) var informationURL: URL?
    var requestManagement: (() -> Void)?
    var reportStatus: ((String) -> Void)?
    var reportOffer: ((String?) -> Void)?
    var retryInstallation: ((@escaping () -> Void) -> Void)?
    var installationPresentationChanged: ((Phase) -> Void)?
    // Sparkle permits multiple uses after cancelled termination, only until
    // the next installer presentation or dismissal. Keep it separate from
    // the one-shot UI actions consumed by performPrimary().
    private(set) var terminationRetry: (() -> Void)?
    private var primaryAction: (() -> Void)?
    private var secondaryAction: (() -> Void)?
    private var downloaded: UInt64 = 0
    private var expected: UInt64 = 0
    private var stopped = false

    // The same SwiftUI slot can change from “download” to “install”
    // while a click is queued. Its authority ends with the rendered offer.
    private var actionGeneration: UInt64 = 0
    enum Choice { case primary, secondary }
    func buttonAction(_ choice: Choice) -> @MainActor () -> Void {
        let generation = actionGeneration
        return { [weak self] in
            guard let self, generation == actionGeneration else { return }
            switch choice {
            case .primary: performPrimary()
            case .secondary: performSecondary()
            }
        }
    }

    func performPrimary() {
        guard !stopped, let action = primaryAction else { return }
        clearActions(); action()
    }
    func performSecondary() {
        guard !stopped, let action = secondaryAction else { return }
        clearActions(); action()
    }
    func stop() { stopped = true; clearActions(); terminationRetry = nil; progress = nil }

    private func clearActions() {
        actionGeneration &+= 1
        primaryAction = nil; secondaryAction = nil
        primaryTitle = nil; secondaryTitle = nil
    }
    private func transition(_ phase: Phase, _ message: String) {
        terminationRetry = nil
        clearActions(); progress = nil
        self.phase = phase
        if phase == .installing || phase == .result || phase == .available || phase == .ready {
            installationPresentationChanged?(phase)
        }
        reportStatus?(message)
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        guard !stopped else { reply(.init(automaticUpdateChecks: false, sendSystemProfile: false)); return }
        transition(.permission, "是否每天自动检查并下载 Nearpane 更新，在正常退出时安装？需要系统授权时会请你确认。")
        primaryTitle = "允许自动更新"; secondaryTitle = "仅手动更新"
        primaryAction = { reply(.init(automaticUpdateChecks: true, automaticUpdateDownloading: NSNumber(value: true), sendSystemProfile: false)) }
        secondaryAction = { reply(.init(automaticUpdateChecks: false, automaticUpdateDownloading: NSNumber(value: false), sendSystemProfile: false)) }
        requestManagement?()
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        guard !stopped else { cancellation(); return }
        releaseNotes = nil
        informationURL = nil
        transition(.checking, "正在检查 Nearpane 更新…")
        secondaryTitle = "取消检查"; secondaryAction = cancellation
        requestManagement?()
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        present(Offer(version: appcastItem.displayVersionString, build: appcastItem.versionString,
            stage: state.stage, userInitiated: state.userInitiated,
            informationOnly: appcastItem.isInformationOnlyUpdate, notes: appcastItem.itemDescription,
            informationURL: appcastItem.infoURL), reply: reply)
    }

    func present(_ offer: Offer, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard !stopped else { reply(.dismiss); return }
        reportOffer?(offer.label)
        releaseNotes = UpdateReleaseNotesText.plain(offer.notes)
        informationURL = ApplicationUpdatePolicy.isSecureUpdateURL(offer.informationURL) ? offer.informationURL : nil
        // Sparkle performs automatic download/install preparation before this UI.
        // Dismissing an un-downloaded reminder does not start a download. Keep the
        // reminder quiet and release its UI session until the user asks to view it.
        if !offer.userInitiated && offer.stage == .notDownloaded {
            transition(.idle, "Nearpane \(offer.label) 可用，可在此查看更新详情。")
            reply(.dismiss)
            return
        }
        switch offer.stage {
        case .notDownloaded:
            transition(.available, "Nearpane \(offer.label) 可用。")
        case .downloaded:
            transition(.available, "Nearpane \(offer.label) 已下载，请继续安装；如需系统授权，会请你确认。")
        case .installing:
            transition(.ready, "Nearpane \(offer.label) 已准备好，将在正常退出时安装，也可现在安装并重新打开。")
        @unknown default:
            transition(.idle, "更新状态暂不可用，请稍后重新检查。")
            reply(.dismiss)
            return
        }
        if !offer.informationOnly {
            switch offer.stage {
            case .notDownloaded: primaryTitle = "下载更新"
            case .downloaded: primaryTitle = "继续安装…"
            case .installing: primaryTitle = "安装并重新打开"
            @unknown default: break
            }
            // Only an explicit button action replies Install. Automatic updates
            // must use Sparkle's SUAutomaticallyUpdate machinery instead.
            primaryAction = { [weak self] in self?.reportOffer?(nil); reply(.install) }
        }
        secondaryTitle = offer.stage == .installing && !offer.informationOnly ? "退出时安装" : "稍后"
        secondaryAction = { [weak self] in
            if offer.stage == .installing && !offer.informationOnly {
                self?.reportStatus?("更新已准备好，将在正常退出 Nearpane 后安装。")
            } else if offer.stage == .downloaded && !offer.informationOnly {
                self?.reportStatus?("更新已下载，稍后可继续安装；尚未安排退出时安装。")
            }
            reply(.dismiss)
        }
        // Background authorization/installation states remain visible in the main
        // window without stealing focus; the menu badge lets the user return here.
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
        guard !stopped, phase == .available || phase == .ready, downloadData.data.count <= 262_144 else { return }
        releaseNotes = UpdateReleaseNotesText.plain(String(data: downloadData.data, encoding: .utf8))
    }
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {
        guard !stopped, phase == .available || phase == .ready else { return }
        releaseNotes = "发行说明暂时无法载入。" + error.localizedDescription
    }
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        guard !stopped else { acknowledgement(); return }
        transition(.result, error.localizedDescription)
        reportOffer?(nil)
        // A normal negative check needs no choice. Clear the old presentation
        // before returning control: Sparkle may start another cycle immediately.
        dismissUpdateInstallation()
        acknowledgement()
    }
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        guard !stopped else { acknowledgement(); return }
        transition(.result, "更新未完成。" + error.localizedDescription)
        primaryTitle = "知道了"; primaryAction = acknowledgement
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        guard !stopped else { cancellation(); return }
        transition(.downloading, "正在下载更新…")
        downloaded = 0; expected = 0
        secondaryTitle = "取消下载"; secondaryAction = cancellation
    }
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        guard !stopped, phase == .downloading else { return }
        expected = expectedContentLength
        updateDownloadProgress()
    }
    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard !stopped, phase == .downloading else { return }
        let total = downloaded.addingReportingOverflow(length)
        downloaded = total.overflow ? UInt64.max : total.partialValue
        updateDownloadProgress()
    }
    private func updateDownloadProgress() {
        progress = expected > 0 ? min(1, Double(downloaded) / Double(expected)) : nil
    }
    func showDownloadDidStartExtractingUpdate() {
        guard !stopped else { return }
        transition(.extracting, "正在准备更新…")
    }
    func showExtractionReceivedProgress(_ progress: Double) {
        guard !stopped, phase == .extracting else { return }
        self.progress = progress.isFinite ? min(1, max(0, progress)) : nil
    }
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard !stopped else { reply(.dismiss); return }
        transition(.ready, "更新已准备好，将在正常退出时安装。现在安装会先保存状态，并等待当前任务结束。")
        primaryTitle = "安装并重新打开"
        primaryAction = { reply(.install) }
        secondaryTitle = "退出时安装"
        secondaryAction = { [weak self] in
            self?.reportStatus?("更新已准备好，将在正常退出 Nearpane 后安装。")
            reply(.dismiss)
        }
    }
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        guard !stopped else { return }
        transition(.installing, applicationTerminated ? "正在安装更新…" : "正在等待 Nearpane 完成当前任务…")
        if !applicationTerminated {
            terminationRetry = retryTerminatingApplication
            primaryTitle = "继续安装"
            primaryAction = { [weak self] in
                guard let self else { return }
                // Sparkle does not repeat its postpone/will-install callbacks
                // on this retry. The Host must admit this new user request.
                if let retryInstallation = self.retryInstallation {
                    retryInstallation(retryTerminatingApplication)
                } else {
                    retryTerminatingApplication()
                }
            }
        }
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        guard !stopped else { acknowledgement(); return }
        transition(.result, relaunched ? "更新已完成，Nearpane 已重新打开。" : "更新已完成。")
        primaryTitle = "完成"; primaryAction = acknowledgement
        reportOffer?(nil)
    }
    func dismissUpdateInstallation() {
        let hadRetry = terminationRetry != nil
        terminationRetry = nil
        clearActions(); phase = .idle; progress = nil; releaseNotes = nil; informationURL = nil
        if hadRetry { installationPresentationChanged?(.idle) }
    }
    func showUpdateInFocus() { if !stopped { requestManagement?() } }
}

/// Render downloaded release notes as inert text. Do not load HTML, remote images,
/// JavaScript or an independent WebKit window from update metadata.
enum UpdateReleaseNotesText {
    static func plain(_ source: String?) -> String? {
        guard let source, !source.isEmpty else { return nil }
        var value = String(source.prefix(65_536))
        value = value.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
        value = value.replacingOccurrences(of: "(?i)<(?:br\\s*/?|/p|/div|/li|/h[1-6])>", with: "\n", options: .regularExpression)
        value = value.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (entity, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            value = value.replacingOccurrences(of: entity, with: character)
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

struct EmbeddedUpdateProgress: View {
    @ObservedObject var driver: EmbeddedUpdateUserDriver
    private static let progressPhases: [EmbeddedUpdateUserDriver.Phase] = [.checking, .downloading, .extracting, .installing]

    static func hasContent(_ driver: EmbeddedUpdateUserDriver) -> Bool {
        progressPhases.contains(driver.phase) || driver.releaseNotes != nil || driver.informationURL != nil
            || driver.primaryTitle != nil || driver.secondaryTitle != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if Self.progressPhases.contains(driver.phase) {
                if let progress = driver.progress { ProgressView(value: progress) }
                else { ProgressView().controlSize(.small) }
            }
            if let notes = driver.releaseNotes {
                DisclosureGroup("发行说明") {
                    ScrollView { Text(notes).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 180)
                }
            }
            if let url = driver.informationURL { Link("查看更新说明", destination: url) }
            if driver.primaryTitle != nil || driver.secondaryTitle != nil {
                HStack {
                    if let title = driver.primaryTitle {
                        Button(title, action: driver.buttonAction(.primary)).buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("np.update.primary")
                    }
                    if let title = driver.secondaryTitle {
                        Button(title, action: driver.buttonAction(.secondary)).accessibilityIdentifier("np.update.secondary")
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .accessibilityIdentifier("np.update.embedded")
    }
}
#endif
