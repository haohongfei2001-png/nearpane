import Foundation
import Testing
@testable import NearpaneHost

@MainActor @Suite struct UpdateRelaunchTests {
    @MainActor private final class Activity { var busy = true }

    @Test func openingTheUpdatePageCanRetireThePreparedHandler() async throws {
        let updater = ApplicationUpdater(allowNetwork: false)
        defer { updater.stop() }
        var calls: [String] = []
        try #require(updater.registerInstallationOnQuit(version: "A") { calls.append("A") })
        updater.openManagement = { [weak updater] in
            updater?.openManagement = nil
            updater?.registerInstallationOnQuit(version: "B") { calls.append("B") }
        }
        updater.installPreparedUpdate()
        #expect(!updater.installationDeferred)
        for _ in 0..<12 { await Task.yield() }
        #expect(calls.isEmpty)
        #expect(updater.canInstallPreparedUpdate)
        updater.installPreparedUpdate()
        for _ in 0..<100 where calls.isEmpty { try await Task.sleep(for: .milliseconds(4)) }
        #expect(calls == ["B"])
    }

    @Test func aRenderedInstallButtonIsSpecificToItsStagedUpdate() async throws {
        let updater = ApplicationUpdater(allowNetwork: false)
        defer { updater.stop() }
        var called = [String]()
        try #require(updater.registerInstallationOnQuit(version: "A") { called.append("A") })
        let old = updater.preparedAction()
        try #require(updater.registerInstallationOnQuit(version: "B") { called.append("B") })
        old()
        #expect(!updater.installationDeferred)
        #expect(updater.canInstallPreparedUpdate)
        let now = updater.preparedAction()
        now()
        now()
        for _ in 0..<100 where called.isEmpty { try await Task.sleep(for: .milliseconds(4)) }
        #expect(called == ["B"])
    }

    @Test func lateRefusalCannotCaptureTheNewInstallersDeferredRetry() async throws {
        let updater = ApplicationUpdater(allowNetwork: false)
        defer { updater.stop() }
        var calls: [String] = []
        #expect(updater.registerInstallationOnQuit(version: "A", install: { calls.append("A") }))
        updater.willRequestInstallation()
        let original = try #require(updater.terminationGeneration)
        // A second cycle supersedes A while the first quit is still saving.
        #expect(updater.registerInstallationOnQuit(version: "B", install: { calls.append("B") }))
        updater.willRequestInstallation()
        let replacement = try #require(updater.terminationGeneration)
        #expect(updater.retryAfterRefusal(of: original, reason: "旧请求") == nil)
        #expect(updater.terminationGeneration == replacement)
        let retry = try #require(updater.retryAfterRefusal(of: replacement, reason: "正在保存"))
        // Neither a late refusal for A nor an ordinary quit may present B's action.
        #expect(updater.retryAfterRefusal(of: original, reason: "旧请求") == nil)
        #expect(updater.retryAfterRefusal(of: nil, reason: "普通退出") == nil)
        #expect(updater.status.contains("正在保存") && calls.isEmpty)
        #expect(retry())
        for _ in 0..<100 where calls.isEmpty { await Task.yield() }
        #expect(calls == ["B"] && !retry())
    }

    @Test func refusalRetryIsBoundToTheOriginalInstallerAndRunsOnce() async throws {
        let updater = ApplicationUpdater(allowNetwork: false)
        var calls = 0
        #expect(updater.registerInstallationOnQuit(version: "A", install: { calls += 1 }))
        updater.willRequestInstallation()
        updater.terminationWasCancelled(reason: "保存中")
        let stale = try #require(updater.installationRetry())
        #expect(updater.registerInstallationOnQuit(version: "B", install: { calls += 10 }))
        #expect(!stale() && calls == 0)
        updater.willRequestInstallation()
        updater.terminationWasCancelled(reason: "恢复中")
        let retry = try #require(updater.installationRetry())
        #expect(retry())
        #expect(!retry())
        for _ in 0..<100 where calls == 0 { await Task.yield() }
        #expect(calls == 10 && updater.terminationGeneration != nil)
        updater.stop()
        #expect(!retry())
    }

    @Test func busyDownloadCanFinishButApplyAndQuitBothNeedFreshAdmission() async throws {
        let activity = Activity()
        var invoked = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: { activity.busy ? "正在录音" : nil })
        // Outside an installer cycle ordinary explicit quits retain their existing semantics.
        #expect(await updater.permitsTermination())
        updater.willRequestInstallation()
        updater.deferInstallation { invoked += 1 }
        for _ in 0..<100 where updater.status != "正在录音" { await Task.yield() }
        #expect(updater.installationDeferred && updater.status == "正在录音" && invoked == 0)
        activity.busy = false
        updater.continueInstallation()
        updater.continueInstallation()
        for _ in 0..<100 where invoked == 0 { await Task.yield() }
        #expect(invoked == 1 && !updater.installationDeferred)
        activity.busy = true
        #expect(await !updater.permitsTermination())
        activity.busy = false
        #expect(await updater.permitsTermination() && invoked == 1)
    }

    @Test func stoppingDuringAnAsynchronousAdmissionDiscardsItsInstallHandler() async throws {
        var suspended: CheckedContinuation<String?, Never>?
        var invoked = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: {
            await withCheckedContinuation { suspended = $0 }
        })
        updater.deferInstallation { invoked += 1 }
        for _ in 0..<100 where suspended == nil { await Task.yield() }
        let release = try #require(suspended)
        updater.stop()
        release.resume(returning: nil)
        await Task.yield()
        #expect(invoked == 0 && !updater.installationDeferred)
    }

    @Test func backgroundStagingNeverRestartsAndExplicitInstallUsesFreshAdmission() async {
        let activity = Activity()
        var installs = 0
        var navigations = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: { activity.busy ? "截图尚未完成" : nil })
        updater.openManagement = { navigations += 1 }
        #expect(updater.registerInstallationOnQuit(version: "0.0.0（102）", install: { installs += 1 }))
        for _ in 0..<10 { await Task.yield() }
        #expect(installs == 0 && navigations == 0 && updater.installOnQuit)
        #expect(updater.canInstallPreparedUpdate && !updater.installationDeferred)
        #expect(!updater.canSwitchProfile)
        // A normal user quit is still owned by the Host's normal save/drain path.
        #expect(await updater.permitsTermination())
        updater.terminationWasCancelled()
        #expect(!updater.installationDeferred && updater.canInstallPreparedUpdate)

        updater.installPreparedUpdate()
        for _ in 0..<100 where updater.status != "截图尚未完成" { await Task.yield() }
        #expect(installs == 0 && navigations == 1 && updater.installationDeferred)
        activity.busy = false
        updater.continueInstallation()
        updater.continueInstallation()
        for _ in 0..<100 where installs == 0 { await Task.yield() }
        #expect(installs == 1 && !updater.installationDeferred)
        #expect(!updater.canInstallPreparedUpdate)

        // A Notebook/feedback refusal can happen before the updater's quit hook.
        updater.terminationWasCancelled()
        for _ in 0..<10 { await Task.yield() }
        #expect(installs == 1 && updater.installationDeferred)
        updater.continueInstallation()
        for _ in 0..<100 where installs == 1 { await Task.yield() }
        #expect(installs == 2 && !updater.installationDeferred)
    }

    @Test func synchronousPostponeCallbackContinuesWithoutAnotherUserClick() async {
        var requests = 0
        var installs = 0
        let updater = ApplicationUpdater(allowNetwork: false)
        let accepted = updater.registerInstallationOnQuit(version: "0.0.0（102）") { [weak updater] in
            requests += 1
            updater?.deferInstallation { installs += 1 }
        }
        #expect(accepted)
        updater.installPreparedUpdate()
        for _ in 0..<100 where installs == 0 { await Task.yield() }
        #expect(requests == 1 && installs == 1 && !updater.installationDeferred)
        updater.stop()
    }

    @Test func postponedRelaunchDoesNotTakeOwnershipOfAnOrdinaryQuit() async throws {
        let activity = Activity()
        var checks = 0
        var installs = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: {
            checks += 1
            return activity.busy ? "正在收尾" : nil
        })
        updater.willRequestInstallation()
        updater.deferInstallation { installs += 1 }
        #expect(updater.terminationGeneration == nil)
        for _ in 0..<100 where updater.status != "正在收尾" { await Task.yield() }
        #expect(updater.installationDeferred && updater.status == "正在收尾")
        #expect(await updater.permitsTermination())
        #expect(checks == 1 && installs == 0)
        activity.busy = false
        let retry = try #require(updater.installationRetry())
        #expect(retry())
        for _ in 0..<100 where installs == 0 { await Task.yield() }
        #expect(checks == 2 && installs == 1 && updater.terminationGeneration != nil)
        #expect(!retry())
        updater.stop()
    }

    @Test func stoppingDiscardsTheAutomaticInstallHandlerWithoutInvokingIt() {
        var installs = 0
        let updater = ApplicationUpdater(allowNetwork: false)
        #expect(updater.registerInstallationOnQuit(version: "0.0.0（102）", install: { installs += 1 }))
        updater.stop()
        updater.installPreparedUpdate()
        updater.continueInstallation()
        updater.terminationWasCancelled()
        #expect(installs == 0 && !updater.installOnQuit && !updater.canInstallPreparedUpdate)
        #expect(!updater.registerInstallationOnQuit(version: "0.0.0（103）", install: { installs += 1 }))
    }

    @Test func refusedInstallationDoesNotMakeALaterOrdinaryQuitUseTheInstallBarrier() async {
        let activity = Activity()
        var checks = 0
        var installs = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: {
            checks += 1
            return activity.busy ? "文件尚未保存" : nil
        })
        #expect(updater.registerInstallationOnQuit(version: "0.0.10（130）", install: { installs += 1 }))
        updater.willRequestInstallation()
        #expect(await updater.permitsTermination() == false)
        updater.terminationWasCancelled(reason: "文件尚未保存")
        let previousChecks = checks
        #expect(updater.installationDeferred && updater.status.contains("文件尚未保存"))
        #expect(await updater.permitsTermination())
        #expect(checks == previousChecks && installs == 0)
        activity.busy = false
        updater.continueInstallation()
        for _ in 0..<100 where installs == 0 { await Task.yield() }
        #expect(installs == 1 && checks == previousChecks + 1)
        updater.stop()
    }

    @Test func anOrdinaryQuitAlreadySavingDoesNotAdoptALaterInstallerRequest() async {
        var checks = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: { checks += 1; return "正在保存" })
        let ordinary = updater.terminationGeneration
        updater.willRequestInstallation()
        let installer = updater.terminationGeneration
        #expect(ordinary == nil && installer != nil)
        #expect(await updater.permitsTermination(for: ordinary))
        #expect(checks == 0 && updater.terminationGeneration == installer)
        #expect(await updater.permitsTermination(for: installer) == false)
        #expect(checks == 1)
        updater.stop()
    }

    @Test func aFinishedCyclesLateAdmissionCannotRunOrUnlockTheNextCyclesHandler() async throws {
        var checks: [CheckedContinuation<String?, Never>] = []
        var oldInstalls = 0
        var newInstalls = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: {
            await withCheckedContinuation { checks.append($0) }
        })
        updater.deferInstallation { oldInstalls += 1 }
        for _ in 0..<100 where checks.count < 1 { await Task.yield() }
        try #require(checks.count == 1)
        updater.finishUpdateCycle()
        #expect(!updater.installOnQuit && !updater.installationDeferred)
        updater.deferInstallation { newInstalls += 1 }
        for _ in 0..<100 where checks.count < 2 { await Task.yield() }
        try #require(checks.count == 2)
        checks[0].resume(returning: nil)
        for _ in 0..<10 { await Task.yield() }
        updater.continueInstallation()
        for _ in 0..<10 { await Task.yield() }
        #expect(checks.count == 2 && oldInstalls == 0 && newInstalls == 0)
        #expect(updater.installationDeferred)
        checks[1].resume(returning: nil)
        for _ in 0..<100 where newInstalls == 0 { await Task.yield() }
        #expect(oldInstalls == 0 && newInstalls == 1 && !updater.installationDeferred)
        updater.stop()
    }

    @Test func aStuckInstallationCheckCanBeRetriedWithoutUsingItsLateResult() async throws {
        var checks: [CheckedContinuation<String?, Never>] = []
        var installs = 0
        let updater = ApplicationUpdater(allowNetwork: false, relaunchCheckTimeout: .milliseconds(40), activityBlock: {
            await withCheckedContinuation { checks.append($0) }
        })
        updater.deferInstallation { installs += 1 }
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while !updater.status.contains("检查仍未完成"), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(checks.count == 1)
        #expect(updater.installationDeferred && installs == 0 && updater.status.contains("检查仍未完成"))
        updater.continueInstallation()
        for _ in 0..<100 where checks.count < 2 { await Task.yield() }
        try #require(checks.count == 2)
        checks[0].resume(returning: nil)
        for _ in 0..<5 { await Task.yield() }
        #expect(installs == 0)
        checks[1].resume(returning: nil)
        for _ in 0..<100 where installs == 0 { await Task.yield() }
        #expect(installs == 1 && !updater.installationDeferred)
        updater.stop()
    }

    @Test func aFinishedInstallerCannotConvertItsPendingTerminationIntoAnOrdinaryQuit() async throws {
        for answer: String? in [nil, "旧的拒绝原因"] {
            var check: CheckedContinuation<String?, Never>?
            let updater = ApplicationUpdater(allowNetwork: false, activityBlock: {
                await withCheckedContinuation { check = $0 }
            })
            updater.willRequestInstallation()
            let pending = Task { await updater.permitsTermination() }
            for _ in 0..<100 where check == nil { await Task.yield() }
            let release = try #require(check)
            updater.finishUpdateCycle()
            release.resume(returning: answer)
            #expect(await pending.value == false)
            #expect(await updater.permitsTermination())
            #expect(updater.status != "旧的拒绝原因")
            updater.stop()
        }
    }

    @Test func expiredInstallRequestCannotCommitOrCancelItsReplacementAfterTheFinalSave() async {
        let updater = ApplicationUpdater(allowNetwork: false)
        updater.willRequestInstallation()
        let request = updater.terminationGeneration
        let current: @MainActor () -> Bool = { request == updater.terminationGeneration }
        var replies: [ApplicationTerminationPreparation.Failure] = []
        let preparation = ApplicationTerminationPreparation(requestIsCurrent: current) { failure in
            replies.append(failure)
            if current() { updater.terminationWasCancelled() }
        }
        #expect(await preparation.check(.update, reason: { "无法更新" }, operation: { await updater.permitsTermination() }))
        updater.finishUpdateCycle()
        updater.willRequestInstallation()
        #expect(!preparation.commit())
        #expect(!preparation.commit())
        #expect(replies.count == 1 && replies.first?.stage == .update)
        #expect(updater.terminationGeneration != nil && updater.terminationGeneration != request)
        updater.stop()
    }

    #if canImport(Sparkle)
    @Test func dismissedInstallerCannotRunItsRetryAfterAnOutstandingSave() async throws {
        var check: CheckedContinuation<String?, Never>?
        var retries = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: {
            if check != nil { return nil }
            return await withCheckedContinuation { check = $0 }
        })
        updater.userDriver.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        updater.userDriver.performPrimary()
        for _ in 0..<100 where check == nil { await Task.yield() }
        let finish = try #require(check)
        #expect(updater.installationDeferred)
        updater.userDriver.dismissUpdateInstallation()
        #expect(!updater.installationDeferred && updater.installationRetry() == nil)
        finish.resume(returning: nil)
        for _ in 0..<10 { await Task.yield() }
        #expect(retries == 0 && updater.terminationGeneration == nil)
        #expect(await updater.permitsTermination())
        updater.stop()
    }

    @Test func newlyStagedInstallationReplacesAnEarlierDriverRetry() async {
        var obsolete = 0
        var installs = 0
        let updater = ApplicationUpdater(allowNetwork: false)
        updater.userDriver.showInstallingUpdate(withApplicationTerminated: false) { obsolete += 1 }
        #expect(updater.registerInstallationOnQuit(version: "B", install: { installs += 1 }))
        #expect(updater.canInstallPreparedUpdate && updater.userDriver.primaryTitle == nil)
        updater.userDriver.performPrimary()
        #expect(obsolete == 0 && installs == 0)
        updater.installPreparedUpdate()
        for _ in 0..<100 where installs == 0 { await Task.yield() }
        #expect(obsolete == 0 && installs == 1)
        updater.stop()
    }

    @Test func aNewOfferOrReadyPromptSupersedesTheDeferredInstallation() {
        for ready in [false, true] {
            var obsolete = 0
            var choices = 0
            let updater = ApplicationUpdater(allowNetwork: false)
            #expect(updater.registerInstallationOnQuit(version: "0.0.10（130）", install: { obsolete += 1 }))
            updater.willRequestInstallation()
            updater.terminationWasCancelled()
            #expect(updater.installationDeferred)
            if ready {
                updater.userDriver.showReady(toInstallAndRelaunch: { _ in choices += 1 })
            } else {
                updater.userDriver.present(.init(version: "0.0.11", build: "131", stage: .notDownloaded,
                    userInitiated: true)) { _ in choices += 1 }
            }
            #expect(!updater.installationDeferred && !updater.canInstallPreparedUpdate)
            #expect(updater.userDriver.primaryTitle != nil && updater.userDriver.secondaryTitle != nil)
            updater.continueInstallation()
            updater.userDriver.performSecondary()
            updater.userDriver.performPrimary()
            #expect(obsolete == 0 && choices == 1)
            updater.stop()
        }
    }

    @Test func userDriverRetryReplacesARefusedOnQuitHandlerAndRechecksCurrentWork() async {
        let activity = Activity()
        var oldInstalls = 0
        var retries = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: { activity.busy ? "仍在保存" : nil })
        #expect(updater.registerInstallationOnQuit(version: "0.0.10（130）", install: { oldInstalls += 1 }))
        updater.willRequestInstallation()
        updater.terminationWasCancelled()
        #expect(updater.installationDeferred)
        updater.userDriver.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        // These are the two conditions the actual settings surface checks.
        // Calling performPrimary directly on a disabled driver hid this bug.
        #expect(!updater.installationDeferred && !updater.canInstallPreparedUpdate)
        #expect(updater.userDriver.primaryTitle == "继续安装")
        updater.continueInstallation()
        updater.installPreparedUpdate()
        #expect(retries == 0 && oldInstalls == 0)
        updater.userDriver.performPrimary()
        for _ in 0..<100 where updater.status != "仍在保存" { await Task.yield() }
        #expect(retries == 0 && oldInstalls == 0 && updater.installationDeferred)
        activity.busy = false
        updater.continueInstallation()
        for _ in 0..<100 where retries == 0 { await Task.yield() }
        #expect(retries == 1 && oldInstalls == 0)
        updater.terminationWasCancelled(reason: "最后一次保存仍未完成")
        #expect(updater.installationDeferred && !updater.canInstallPreparedUpdate)
        updater.continueInstallation()
        for _ in 0..<100 where retries == 1 { await Task.yield() }
        #expect(retries == 2 && oldInstalls == 0)
        updater.finishUpdateCycle()
        #expect(await updater.permitsTermination())
        #expect(!updater.canInstallPreparedUpdate && !updater.installationDeferred && !updater.installOnQuit)
        // A finished Sparkle UI cycle does not prove its external installer has
        // exited. This protection is only for profile replacement, never Quit.
        #expect(!updater.canSwitchProfile)
        updater.userDriver.performPrimary()
        #expect(retries == 2 && oldInstalls == 0)
        updater.stop()
    }

    @Test func refusalSheetCannotInvokeANewerSparkleRetry() async throws {
        let updater = ApplicationUpdater(allowNetwork: false)
        var retries = 0
        updater.willRequestInstallation()
        updater.userDriver.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        updater.terminationWasCancelled()
        let stale = try #require(updater.installationRetry())
        updater.userDriver.showInstallingUpdate(withApplicationTerminated: false) { retries += 10 }
        #expect(!stale() && retries == 0)
        let current = try #require(updater.installationRetry())
        #expect(current())
        for _ in 0..<100 where retries == 0 { await Task.yield() }
        #expect(retries == 10 && !current())
        updater.stop()
    }

    @Test func retryPresentedBeforeAppKitRefusalRemainsTheOnlyInstallationAction() async {
        let updater = ApplicationUpdater(allowNetwork: false)
        var fallback = 0
        var retries = 0
        #expect(updater.registerInstallationOnQuit(version: "0.0.11（131）", install: { fallback += 1 }))
        updater.willRequestInstallation()
        updater.userDriver.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        updater.terminationWasCancelled(reason: "仍在保存")
        #expect(!updater.installationDeferred && !updater.canInstallPreparedUpdate)
        #expect(updater.userDriver.primaryTitle == "继续安装")
        #expect(await updater.permitsTermination())
        updater.installPreparedUpdate()
        updater.continueInstallation()
        for _ in 0..<5 { await Task.yield() }
        #expect(fallback == 0 && retries == 0)
        updater.userDriver.performPrimary()
        for _ in 0..<100 where retries == 0 { await Task.yield() }
        #expect(retries == 1 && fallback == 0)
        updater.stop()
    }

    @Test func newerInstallerRetryRevokesSuspendedAdmissionWithoutRequestingAQuit() async throws {
        var check: CheckedContinuation<String?, Never>?
        var checks = 0
        var fallback = 0
        var retries = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: {
            checks += 1
            if checks == 1 { return await withCheckedContinuation { check = $0 } }
            return nil
        })
        #expect(updater.registerInstallationOnQuit(version: "0.0.11（131）", install: { fallback += 1 }))
        updater.installPreparedUpdate()
        for _ in 0..<100 where check == nil { await Task.yield() }
        let finish = try #require(check)
        updater.userDriver.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        finish.resume(returning: nil)
        for _ in 0..<10 { await Task.yield() }
        #expect(fallback == 0 && checks == 1 && retries == 0)
        #expect(!updater.installationDeferred && !updater.canInstallPreparedUpdate)
        updater.userDriver.performPrimary()
        for _ in 0..<100 where retries == 0 { await Task.yield() }
        #expect(fallback == 0 && checks == 2 && retries == 1)
        updater.stop()
    }

    @Test func terminalErrorLeavesOnlyTheAcknowledgementAndInvalidatesAnOutstandingCheck() async throws {
        var check: CheckedContinuation<String?, Never>?
        var installs = 0
        var acknowledgements = 0
        let updater = ApplicationUpdater(allowNetwork: false, activityBlock: {
            await withCheckedContinuation { check = $0 }
        })
        #expect(updater.registerInstallationOnQuit(version: "0.0.11（131）", install: { installs += 1 }))
        updater.installPreparedUpdate()
        for _ in 0..<100 where check == nil { await Task.yield() }
        let finish = try #require(check)
        updater.userDriver.showUpdaterError(NSError(domain: "test", code: 1)) { acknowledgements += 1 }
        finish.resume(returning: nil)
        for _ in 0..<10 { await Task.yield() }
        #expect(!updater.installationDeferred && !updater.installOnQuit && !updater.canInstallPreparedUpdate)
        #expect(updater.userDriver.primaryTitle == "知道了" && acknowledgements == 0 && installs == 0)
        #expect(!updater.canSwitchProfile)
        updater.userDriver.performPrimary()
        updater.userDriver.performPrimary()
        #expect(acknowledgements == 1 && installs == 0)
        updater.finishUpdateCycle()
        #expect(await updater.permitsTermination())
        updater.stop()
    }
    #endif
}
