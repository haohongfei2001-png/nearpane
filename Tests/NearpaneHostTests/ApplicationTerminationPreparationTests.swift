import AppKit
import Observation
import Foundation
import Testing
import NearpaneUI
@testable import NearpaneHost

@MainActor @Suite(.serialized)
struct ApplicationTerminationPreparationTests {
    @Test func privateRecoveryMasksInitialAndLateStatusWithoutLosingTheLatestReason() async throws {
        _ = NSApplication.shared
        let status = RecoveryStatusSample()
        let panel = WindowRecoveryPanel(installing: false, canResumeInstall: false,
                                        status: { status.message }, completion: { _ in })
        defer { panel.invalidate() }
        panel.isPrivatePresentation = { true }
        #expect(panel.displayedStatus.contains("演示模式") && panel.displayedStatus != status.message)
        panel.settingsButton.performClick(nil)
        status.message = "示例：本机文件名"
        for _ in 0..<20 { await Task.yield() }
        #expect(panel.displayedStatus.contains("演示模式") && !panel.displayedStatus.contains("文件名"))
        panel.isPrivatePresentation = { false }
        #expect(panel.displayedStatus == status.message)
    }

    #if DEBUG
    #if canImport(SaytileKit) && canImport(RiftletCore)
    @Test(arguments: [false, true])
    func copyRefusalRetiresInstallerAndRequiresAnExplicitRecheckedRetry(isPrivate: Bool) async throws {
        let app = NSApplication.shared
        let host = HostAppDelegate()
        if isPrivate { host.presentationPause.togglePrivacy() }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("support/Nearpane")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let data = NearpaneDataPanel.shared
        try #require(!data.busy)
        data.configure(root: root) { true }
        data.testDestination = base
        defer { data.testDestination = nil; data.hide() }
        var installs = 0, checks = 0
        let updater = ApplicationUpdater(allowNetwork: false, installationBlock: {
            checks += 1
            return data.isTransferring ? "资料复制中" : nil
        })
        defer { updater.stop() }
        let modules = EmbeddedModules(support: root, testSession: base)
        host.connectUpdater(updater, modules: modules)
        try #require(updater.registerInstallationOnQuit(version: "test") { installs += 1 })
        updater.willRequestInstallation()
        let requested = try #require(updater.terminationGeneration)
        let previous = Set(app.windows.map(ObjectIdentifier.init))
        data.backup()
        try #require(data.isTransferring)
        #expect(host.applicationShouldTerminate(app) == .terminateCancel)
        let prompt = app.windows.compactMap { $0 as? WindowRecoveryPanel }
            .first { !previous.contains(ObjectIdentifier($0)) && $0.isVisible }
        defer { prompt?.invalidate() }
        #expect(prompt?.retryButton.title == "继续安装")
        #expect(updater.terminationGeneration == nil && updater.installationDeferred)
        #expect(updater.status.contains("复制") && installs == 0)
        try #require(await SettingsModuleLifecycleAcceptance.waitUntil { !data.busy })
        #expect(installs == 0 && checks == 0)
        let panel = try #require(prompt)
        if isPrivate {
            panel.settingsButton.performClick(nil)
            #expect(panel.isVisible && !host.pendingMainWindow)
        }
        // Never let an unexpected ordinary-quit button terminate the test host.
        try #require(panel.retryButton.title == "继续安装" && panel.retryButton.isEnabled)
        panel.retryButton.performClick(nil)
        try #require(await SettingsModuleLifecycleAcceptance.waitUntil { installs == 1 })
        #expect(updater.terminationGeneration != nil && updater.terminationGeneration != requested)
        #expect(checks > 0 && !panel.isVisible && updater.installationRetry() == nil)
    }
    #endif

    @Test func privateQuitDuringCopyExplainsRefusalWithoutOpeningTheDataPage() throws {
        let app = NSApplication.shared
        let host = HostAppDelegate()
        host.presentationPause.togglePrivacy()
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("support/Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let data = NearpaneDataPanel.shared
        try #require(!data.busy)
        data.configure(root: root) { true }
        data.testDestination = base
        defer { data.testDestination = nil; data.hide() }
        let previous = Set(app.windows.map(ObjectIdentifier.init))
        data.backup()
        try #require(data.isTransferring)
        #expect(host.applicationShouldTerminate(app) == .terminateCancel)
        let prompt = try #require(app.windows.compactMap { $0 as? WindowRecoveryPanel }
            .first { !previous.contains(ObjectIdentifier($0)) && $0.isVisible })
        defer { prompt.invalidate() }
        #expect(prompt.displayedStatus.contains("复制") && prompt.retryButton.isEnabled)
        prompt.settingsButton.performClick(nil)
        #expect(!host.pendingMainWindow && host.presentationPause.isPrivate && data.isTransferring)
        #expect(prompt.isVisible && prompt.displayedStatus.contains("演示模式"))
        prompt.cancelOperation(nil)
        #expect(!prompt.isVisible && data.isTransferring)
    }
    #endif

    @Test func privateRecoveryGuardsClicksBeforeAndAfterDrainWithoutDroppingRetry() {
        _ = NSApplication.shared
        var hidden = true, copies = 0
        var choices = [WindowRecoveryPanel.Choice]()
        let panel = WindowRecoveryPanel(installing: false, canResumeInstall: false,
                                        detailsTitle: "另存文字副本…", status: { "保存超时" }) { choices.append($0) }
        panel.isPrivatePresentation = { hidden }
        panel.offerCopy = { window in
            #expect(window === panel)
            copies += 1
        }
        defer { panel.offerCopy = nil }
        panel.settingsButton.performClick(nil)
        #expect(copies == 0 && choices.isEmpty && panel.displayedStatus.contains("演示模式"))
        panel.preparationDidFinish()
        panel.settingsButton.performClick(nil)
        #expect(copies == 0 && choices.isEmpty && panel.retryButton.isEnabled)
        hidden = false
        panel.settingsButton.performClick(nil)
        #expect(copies == 1 && choices.isEmpty)
        hidden = true
        panel.retryButton.performClick(nil)
        #expect(choices == [.retry])

        let expired = WindowRecoveryPanel(installing: true, canResumeInstall: false,
                                          detailsTitle: nil, status: { "安装暂缓" }) { choices.append($0) }
        expired.isPrivatePresentation = { hidden }
        expired.preparationDidFinish()
        expired.retryButton.performClick(nil)
        #expect(choices == [.retry] && expired.displayedStatus.contains("演示模式"))
        hidden = false
        expired.retryButton.performClick(nil)
        #expect(choices == [.retry, .retry])
    }

    @Test func aNoncooperativeSaveGetsABoundedRefusalAndCannotCommitAfterItCompletes() async throws {
        var replies: [ApplicationTerminationPreparation.Failure] = []
        var saving: CheckedContinuation<Bool, Never>?
        let preparation = ApplicationTerminationPreparation(timeout: .milliseconds(40)) { replies.append($0) }
        let checking = Task {
            await preparation.check(.notebook, reason: { "保存失败" }) {
                await withCheckedContinuation { saving = $0 }
            }
        }
        for _ in 0..<100 where saving == nil { await Task.yield() }
        let completeSave = try #require(saving)
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while replies.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(replies.count == 1 && replies.first?.stage == .notebook && replies.first?.timedOut == true)
        #expect(!preparation.commit())
        // Cancellation cannot interrupt this accepted write. Its late success
        // must not advance to a later, destructive shutdown stage or reply YES.
        completeSave.resume(returning: true)
        #expect(await checking.value == false)
        var retired = false
        #expect(await preparation.check(.modules, reason: { "收尾失败" }, operation: {
            retired = true
            return true
        }) == false)
        #expect(!retired && replies.count == 1)

        var laterReplies = 0
        let retry = ApplicationTerminationPreparation { _ in laterReplies += 1 }
        #expect(await retry.check(.notebook, reason: { "保存失败" }, operation: { true }))
        #expect(retry.commit())
        preparation.refuse(reason: "迟到的旧错误")
        #expect(laterReplies == 0 && retry.committed && replies.count == 1)
    }

    @Test func finalCommitRejectsNewWritingAndLeavesTheNextAttemptIndependent() async throws {
        var replies: [ApplicationTerminationPreparation.Failure] = []
        let attempt = ApplicationTerminationPreparation { replies.append($0) }
        #expect(await attempt.check(.voiceDraft, reason: { "保存失败" }, operation: { true }))
        let late = ApplicationTerminationPreparation.Failure(stage: .voiceDraft, reason: "新草稿尚未保存", timedOut: false)
        let accepted = attempt.commit(finalCheck: { late })
        #expect(!accepted)
        #expect(replies == [late] && !attempt.committed)
        #expect(!attempt.commit())
        let next = ApplicationTerminationPreparation { replies.append($0) }
        let retried = next.commit(finalCheck: { nil })
        #expect(retried)
        #expect(next.committed && replies == [late])
    }

    @Test func aRealFailureNamesItsPhaseAndACommittedAttemptHasNoLateTimeout() async throws {
        var replies: [ApplicationTerminationPreparation.Failure] = []
        let refused = ApplicationTerminationPreparation { replies.append($0) }
        #expect(await refused.check(.windows, reason: { "还有一扇窗口未恢复" }, operation: { false }) == false)
        #expect(replies == [.init(stage: .windows, reason: "还有一扇窗口未恢复", timedOut: false)])
        #expect(!refused.commit())

        let retry = ApplicationTerminationPreparation(timeout: .milliseconds(20)) { replies.append($0) }
        #expect(await retry.check(.windows, reason: { "窗口未恢复" }, operation: { true }))
        #expect(retry.commit())
        try await Task.sleep(for: .milliseconds(40))
        #expect(replies.count == 1 && retry.failure == nil)
    }
}

@Observable @MainActor
private final class RecoveryStatusSample {
    var message = "有一个窗口仍在原生全屏，请先退出这个窗口的全屏状态。"
}

extension ApplicationTerminationPreparationTests {
    @Test func lateWindowRecoveryUpdatesTheRefusedPanelWithoutResumingQuitOrInstall() async throws {
        _ = NSApplication.shared
        for restored in [false, true] {
            let state = RecoveryStatusSample()
            var replies: [ApplicationTerminationPreparation.Failure] = []
            var choices: [WindowRecoveryPanel.Choice] = []
            let preparation = ApplicationTerminationPreparation { replies.append($0) }
            let outcome = preparation.windowResult
            var prompt: WindowRecoveryPanel?
            let timedOut = "等待恢复窗口超时。"
            let ready = await preparation.checkWindows(reason: { state.message }) {
                // Complete the AppKit request while the accepted restore is
                // still running, exactly as the deadline task does.
                preparation.refuse(reason: timedOut, timedOut: true)
                let panel = WindowRecoveryPanel(installing: restored, canResumeInstall: restored,
                    status: { outcome.message(or: timedOut) },
                    completion: { choices.append($0) })
                #expect(panel.displayedStatus == timedOut && !panel.retryButton.isEnabled)
                prompt = panel
                return restored
            }
            let panel = try #require(prompt)
            defer { panel.invalidate() }
            let expected = restored ? "窗口已恢复。" : state.message
            for _ in 0..<100 where panel.displayedStatus != expected { await Task.yield() }
            #expect(panel.displayedStatus == expected && !panel.retryButton.isEnabled)
            #expect(!ready && !preparation.commit() && choices.isEmpty)
            #expect(replies == [.init(stage: .windows, reason: timedOut, timedOut: true)])
            panel.preparationDidFinish()
            #expect(panel.retryButton.isEnabled && choices.isEmpty)
            if !restored {
                state.message = "窗口已恢复。"
                // Ordinary boundary changes cannot alter an independent workgroup refusal.
                await Task.yield()
                #expect(panel.displayedStatus == expected && choices.isEmpty)
            }
            panel.retryButton.performClick(nil)
            panel.retryButton.performClick(nil)
            #expect(choices == [.retry] && replies.count == 1)
        }
    }

    @Test func independentWindowFailureCannotBeOverwrittenByAnOrdinaryRecovery() async {
        let preparation = ApplicationTerminationPreparation { _ in }
        let independent = "工作组窗口尚未恢复。"
        let ready = await preparation.checkWindows(reason: { independent }, operation: { false })
        #expect(!ready && preparation.failure?.reason == independent)
        #expect(preparation.windowResult.message(or: "等待恢复") == independent)
    }

    @Test func recoveryIsIndependentOfSettingsAndRechecksAfterCleanup() async throws {
        _ = NSApplication.shared
        var choices: [WindowRecoveryPanel.Choice] = []
        let state = RecoveryStatusSample()
        let panel = WindowRecoveryPanel(installing: false, canResumeInstall: false,
                                        status: { state.message }, completion: { choices.append($0) })
        #expect(panel.sheetParent == nil && !panel.isSheet && !panel.hidesOnDeactivate)
        #expect(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        #expect(panel.level == .floating && panel.canBecomeKey)
        #expect(panel.styleMask.contains(.nonactivatingPanel))
        if #available(macOS 15.0, *) { #expect(panel.collectionBehavior.contains(.canJoinAllApplications)) }
        #expect(panel.retryButton.accessibilityIdentifier() == "np.quit.window-recovery.retry")
        #expect(panel.displayedStatus == state.message && panel.frame.width >= 400)
        #expect(!panel.retryButton.isEnabled)
        panel.retryButton.performClick(nil)
        #expect(choices.isEmpty)
        state.message = "窗口已恢复，请重试退出 Nearpane。"
        for _ in 0..<100 where panel.displayedStatus != state.message { await Task.yield() }
        #expect(panel.displayedStatus == state.message)
        #expect(!panel.retryButton.isEnabled && choices.isEmpty)
        panel.preparationDidFinish()
        panel.retryButton.performClick(nil)
        panel.retryButton.performClick(nil)
        panel.close()
        #expect(choices == [.retry])
    }

    @Test func changingRecoveryStatusKeepsTheActionRowStableUntilGrowthIsNeeded() async throws {
        _ = NSApplication.shared
        let state = RecoveryStatusSample()
        state.message = "正在恢复窗口。\n还有一扇窗口仍在原生全屏。\n请先返回普通桌面，再重试退出。"
        var choices: [WindowRecoveryPanel.Choice] = []
        let panel = WindowRecoveryPanel(installing: false, canResumeInstall: false,
                                        status: { state.message }, completion: { choices.append($0) })
        defer { panel.close() }
        let content = try #require(panel.contentView)
        content.layoutSubtreeIfNeeded()
        panel.preparationDidFinish()
        let initialFrame = panel.frame
        let initialRetry = panel.retryButton.convert(panel.retryButton.bounds, to: nil)
        let initialSettings = panel.settingsButton.convert(panel.settingsButton.bounds, to: nil)
        #expect(!initialRetry.isEmpty && !initialSettings.isEmpty)
        state.message = "窗口已恢复。"
        for _ in 0..<100 where panel.displayedStatus != state.message { await Task.yield() }
        #expect(panel.displayedStatus == state.message)
        content.layoutSubtreeIfNeeded()
        #expect(panel.frame == initialFrame)
        #expect(panel.retryButton.convert(panel.retryButton.bounds, to: nil) == initialRetry)
        #expect(panel.settingsButton.convert(panel.settingsButton.bounds, to: nil) == initialSettings)
        #expect(panel.retryButton.isEnabled)

        state.message = Array(repeating: "仍有窗口等待恢复，请稍后重试。", count: 8).joined(separator: "\n")
        for _ in 0..<100 where panel.displayedStatus != state.message { await Task.yield() }
        #expect(panel.displayedStatus == state.message)
        content.layoutSubtreeIfNeeded()
        let grownFrame = panel.frame
        let grownRetry = panel.retryButton.convert(panel.retryButton.bounds, to: nil)
        #expect(grownFrame.height > initialFrame.height)
        #expect(grownFrame.width == initialFrame.width)
        state.message = "所有窗口已恢复，请重试退出。"
        for _ in 0..<100 where panel.displayedStatus != state.message { await Task.yield() }
        #expect(panel.displayedStatus == state.message)
        content.layoutSubtreeIfNeeded()
        #expect(panel.frame == grownFrame)
        #expect(panel.retryButton.convert(panel.retryButton.bounds, to: nil) == grownRetry)
        #expect(panel.retryButton.isEnabled && choices.isEmpty)
        panel.retryButton.performClick(nil)
        panel.retryButton.performClick(nil)
        #expect(choices == [.retry])
    }

    @Test func dismissedOrSupersededRecoveryNeverReplaysAnInstall() {
        _ = NSApplication.shared
        for action in ["escape", "close", "superseded", "expired"] {
            var choices: [WindowRecoveryPanel.Choice] = []
            let panel = WindowRecoveryPanel(installing: true, canResumeInstall: action != "expired",
                                            status: { "正在恢复窗口。" }, completion: { choices.append($0) })
            #expect(panel.retryButton.title == (action == "expired" ? "查看更新" : "继续安装"))
            switch action {
            case "escape": panel.cancelOperation(nil)
            case "close": panel.close()
            default: panel.invalidate()
            }
            panel.preparationDidFinish()
            panel.retryButton.performClick(nil)
            panel.present()
            #expect(!panel.isVisible)
            #expect(!panel.retryButton.isEnabled)
            #expect(choices == (action == "escape" || action == "close" ? [.keepWorking] : []))
        }
    }

    @Test func recoveryCanOpenTheAffectedPageWhileAcceptedSavingFinishes() {
        _ = NSApplication.shared
        var choices: [WindowRecoveryPanel.Choice] = []
        let panel = WindowRecoveryPanel(installing: false, canResumeInstall: false,
                                        detailsTitle: "查看记事本", status: { "记事本保存尚未完成。" },
                                        completion: { choices.append($0) })
        #expect(!panel.retryButton.isEnabled && panel.settingsButton.isEnabled)
        #expect(panel.settingsButton.title == "查看记事本")
        panel.settingsButton.performClick(nil)
        panel.preparationDidFinish()
        panel.retryButton.performClick(nil)
        #expect(choices == [.settings] && !panel.retryButton.isEnabled)

        let expired = WindowRecoveryPanel(installing: true, canResumeInstall: false,
                                          detailsTitle: nil, status: { "更新状态已变化。" }, completion: { _ in })
        #expect(expired.settingsButton.superview == nil && expired.retryButton.title == "查看更新")
        expired.invalidate()
    }
}
