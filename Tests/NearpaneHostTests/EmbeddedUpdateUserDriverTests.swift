#if canImport(Sparkle)
import AppKit
import Sparkle
import Testing
@testable import NearpaneHost

@MainActor @Suite struct EmbeddedUpdateUserDriverTests {
    @Test func idleSummaryTracksPreferencesWithoutReplacingResults() {
        for summary in ["每天检查", "已关闭", "每天检查并下载", "已关闭"] {
            #expect(ApplicationUpdater.displayStatus(result: nil, summary: summary) == summary)
            for result in ["正在下载", "已暂存", "已是最新版本"] {
                #expect(ApplicationUpdater.displayStatus(result: result, summary: summary) == result)
            }
        }
    }

    @Test func actionsFromAnOldOfferCannotApproveOrDismissANewerBuild() {
        let driver = EmbeddedUpdateUserDriver()
        var choices = [SPUUserUpdateChoice]()
        driver.present(.init(version: "A", build: "1", stage: .notDownloaded, userInitiated: true)) { _ in }
        let download = driver.buttonAction(.primary)
        let later = driver.buttonAction(.secondary)
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        download()
        #expect(choices.isEmpty)
        driver.showReady(toInstallAndRelaunch: { choices.append($0) })
        later()
        #expect(choices.isEmpty)
        let current = driver.buttonAction(.primary)
        current()
        current()
        #expect(choices == [.install])
    }

    @Test func lateProgressAndReleaseNotesCannotOverwriteTheNewPhase() {
        let driver = EmbeddedUpdateUserDriver()
        driver.showDownloadInitiated {}
        driver.showDownloadDidReceiveExpectedContentLength(100)
        driver.showDownloadDidStartExtractingUpdate()
        driver.showExtractionReceivedProgress(0.75)
        driver.showDownloadDidReceiveData(ofLength: 10)
        #expect(driver.progress == 0.75)
        driver.dismissUpdateInstallation()
        driver.showUserInitiatedUpdateCheck {}
        driver.showExtractionReceivedProgress(0.99)
        driver.showUpdateReleaseNotesFailedToDownloadWithError(CocoaError(.fileReadUnknown))
        #expect(driver.progress == nil)
        #expect(driver.releaseNotes == nil)
        #expect(driver.phase == .checking)
    }

    @Test func noUpdateCompletesImmediatelyWithoutConsumingTheNextCheck() {
        let updater = ApplicationUpdater(allowNetwork: false)
        let driver = updater.userDriver
        let noUpdate = NSError(domain: SUSparkleErrorDomain, code: Int(SUError.noUpdateError.rawValue),
                               userInfo: [NSLocalizedDescriptionKey: "当前已经是可用的最新版本。"])
        var replies = 0, cancellations = 0
        driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        driver.showUpdateNotFoundWithError(noUpdate) { replies += 1 }
        #expect(replies == 1 && driver.phase == .idle)
        #expect(updater.status == noUpdate.localizedDescription)
        #expect(!EmbeddedUpdateProgress.hasContent(driver))
        driver.performPrimary()
        driver.performSecondary()
        #expect(replies == 1 && cancellations == 0)
        driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        driver.showUpdateNotFoundWithError(noUpdate) {
            replies += 1
            driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        }
        #expect(replies == 2 && driver.phase == .checking)
        driver.performSecondary()
        #expect(cancellations == 1)
        driver.showUpdaterError(CocoaError(.fileReadUnknown)) { replies += 1 }
        #expect(driver.phase == .result && replies == 2 && driver.primaryTitle == "知道了")
        driver.performPrimary()
        #expect(replies == 3)
        driver.stop()
        driver.showUpdateNotFoundWithError(noUpdate) { replies += 1 }
        #expect(replies == 4)
    }

    @Test func manualCheckNavigatesOnlyOnceEvenIfResultsArriveAfterLeaving() {
        let driver = EmbeddedUpdateUserDriver()
        var opens = 0
        driver.requestManagement = { opens += 1 }
        driver.showUserInitiatedUpdateCheck {}
        #expect(opens == 1)
        driver.present(.init(version: "0.0.20", build: "141", stage: .notDownloaded,
                             userInitiated: true)) { _ in }
        #expect(opens == 1 && driver.phase == .available)
        driver.showReady(toInstallAndRelaunch: { _ in })
        #expect(opens == 1 && driver.phase == .ready)
        driver.dismissUpdateInstallation()
        driver.showUserInitiatedUpdateCheck {}
        driver.showUpdaterError(CocoaError(.fileReadUnknown), acknowledgement: {})
        #expect(opens == 2 && driver.phase == .result)
        driver.showUpdateInFocus()
        #expect(opens == 3)
    }

    @Test func automaticDownloadStatesStayQuietAndNeverChooseInstallForTheUser() {
        let existing = Set(NSApplication.shared.windows.map(\.windowNumber))
        let driver = EmbeddedUpdateUserDriver()
        var choices: [SPUUserUpdateChoice] = []
        var navigations = 0
        var status = ""
        var offered: String?
        driver.requestManagement = { navigations += 1 }
        driver.reportStatus = { status = $0 }
        driver.reportOffer = { offered = $0 }

        driver.present(.init(version: "0.0.0", build: "102", stage: .notDownloaded, userInitiated: false)) { choices.append($0) }
        #expect(choices == [.dismiss] && driver.phase == .idle && navigations == 0)
        #expect(offered == "0.0.0（102）")
        choices.removeAll()
        driver.present(.init(version: "0.0.0", build: "102", stage: .downloaded, userInitiated: false)) { choices.append($0) }
        #expect(choices.isEmpty && driver.phase == .available && navigations == 0)
        #expect(driver.primaryTitle == "继续安装…" && driver.secondaryTitle == "稍后")
        driver.performSecondary()
        #expect(choices == [.dismiss] && status.contains("尚未安排退出时安装"))

        choices.removeAll()
        driver.present(.init(version: "0.0.0", build: "102", stage: .installing, userInitiated: false)) { choices.append($0) }
        #expect(choices.isEmpty && driver.phase == .ready && navigations == 0)
        #expect(driver.secondaryTitle == "退出时安装")
        driver.performPrimary(); driver.performPrimary()
        #expect(choices == [.install])
        #expect(Set(NSApplication.shared.windows.map(\.windowNumber)) == existing)
    }

    @Test func informationOnlyAndUnsafeLinksCannotStartInstallation() {
        let driver = EmbeddedUpdateUserDriver()
        var choices: [SPUUserUpdateChoice] = []
        driver.present(.init(version: "0.0.0", build: "102", stage: .notDownloaded,
            userInitiated: true, informationOnly: true, informationURL: URL(string: "http://nearpane.com/help"))) { choices.append($0) }
        #expect(driver.primaryTitle == nil && driver.informationURL == nil && choices.isEmpty)
        driver.performPrimary()
        #expect(choices.isEmpty)
        driver.performSecondary()
        #expect(choices == [.dismiss])
    }

    @Test func checkingCancellationAndInstallConfirmationStayInExistingWindow() {
        let existing = Set(NSApplication.shared.windows.map(\.windowNumber))
        let driver = EmbeddedUpdateUserDriver()
        var navigationRequests = 0
        var cancellations = 0
        var installChoices: [SPUUserUpdateChoice] = []
        driver.requestManagement = { navigationRequests += 1 }
        driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        #expect(driver.phase == .checking)
        #expect(navigationRequests == 1 && cancellations == 0)
        driver.performSecondary(); driver.performSecondary()
        #expect(cancellations == 1)
        driver.showReady(toInstallAndRelaunch: { installChoices.append($0) })
        #expect(driver.phase == .ready && installChoices.isEmpty)
        driver.performPrimary(); driver.performPrimary()
        #expect(installChoices == [.install])
        #expect(Set(NSApplication.shared.windows.map(\.windowNumber)) == existing)
    }

    @Test func extractionRevokesDownloadCancellationAndProgressIsBounded() {
        let driver = EmbeddedUpdateUserDriver()
        var cancellations = 0
        driver.showDownloadInitiated { cancellations += 1 }
        driver.showDownloadDidReceiveExpectedContentLength(0)
        driver.showDownloadDidReceiveData(ofLength: UInt64.max)
        #expect(driver.progress == nil)
        driver.showDownloadDidReceiveData(ofLength: UInt64.max)
        driver.showDownloadDidReceiveExpectedContentLength(10)
        #expect(driver.progress == 1)
        driver.showDownloadDidStartExtractingUpdate()
        driver.performSecondary()
        #expect(cancellations == 0)
        driver.showExtractionReceivedProgress(.infinity)
        #expect(driver.progress == nil)
        driver.showExtractionReceivedProgress(-0.5)
        #expect(driver.progress == 0)
        driver.showExtractionReceivedProgress(1.5)
        #expect(driver.progress == 1)
    }

    @Test func dismissalAndStoppingInvalidatePendingActions() {
        let driver = EmbeddedUpdateUserDriver()
        var calls = 0
        driver.showReady(toInstallAndRelaunch: { _ in calls += 1 })
        driver.dismissUpdateInstallation()
        driver.performPrimary()
        #expect(calls == 0 && driver.phase == .idle)
        driver.showDownloadInitiated { calls += 1 }
        driver.stop()
        driver.performSecondary()
        #expect(calls == 0)
    }

    @Test func explicitInstallationRetryWaitsForTheHostsFreshAdmission() throws {
        let driver = EmbeddedUpdateUserDriver()
        var admissions = 0
        var retries = 0
        var admittedRetry: (() -> Void)?
        driver.retryInstallation = { retry in
            admissions += 1
            admittedRetry = retry
        }
        driver.showInstallingUpdate(withApplicationTerminated: false,
            retryTerminatingApplication: { retries += 1 })
        #expect(driver.primaryTitle == "继续安装" && admissions == 0 && retries == 0)

        driver.performPrimary(); driver.performPrimary()
        #expect(admissions == 1 && retries == 0)
        let retry = try #require(admittedRetry)
        retry()
        #expect(retries == 1)

        driver.showInstallingUpdate(withApplicationTerminated: true,
            retryTerminatingApplication: { retries += 1 })
        driver.performPrimary()
        #expect(driver.primaryTitle == nil && admissions == 1 && retries == 1)
    }

    @Test func unboundRetryRemainsExplicitAndDismissalAllowsANewCycle() {
        let driver = EmbeddedUpdateUserDriver()
        var staleRetries = 0
        var newRetries = 0
        driver.showInstallingUpdate(withApplicationTerminated: false,
            retryTerminatingApplication: { staleRetries += 1 })
        driver.dismissUpdateInstallation()
        driver.performPrimary()
        #expect(staleRetries == 0 && driver.phase == .idle)

        driver.showInstallingUpdate(withApplicationTerminated: false,
            retryTerminatingApplication: { newRetries += 1 })
        #expect(newRetries == 0)
        driver.performPrimary(); driver.performPrimary()
        #expect(staleRetries == 0 && newRetries == 1)
        driver.showInstallingUpdate(withApplicationTerminated: false,
            retryTerminatingApplication: { newRetries += 1 })
        driver.stop()
        driver.performPrimary()
        #expect(newRetries == 1)
    }

    @Test func errorAcknowledgementRunsOnceWithoutAnAlert() {
        let existing = Set(NSApplication.shared.windows.map(\.windowNumber))
        let driver = EmbeddedUpdateUserDriver()
        var acknowledgements = 0
        var status = ""
        driver.reportStatus = { status = $0 }
        driver.showUpdaterError(NSError(domain: "native-verification", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Download failed"]), acknowledgement: { acknowledgements += 1 })
        #expect(driver.phase == .result && status.contains("Download failed"))
        driver.performPrimary(); driver.performPrimary()
        #expect(acknowledgements == 1)
        #expect(Set(NSApplication.shared.windows.map(\.windowNumber)) == existing)
    }

    @Test func releaseNotesRemainInertTextAndCannotRunEmbeddedContent() {
        let html = "<h2>New version</h2><script>alert('not a UI')</script><p>Faster &amp; clearer</p><img src='https://example.invalid/tracker'>"
        let plain = UpdateReleaseNotesText.plain(html)
        #expect(plain == "New version\nFaster & clearer")
        #expect(UpdateReleaseNotesText.plain("") == nil)
        #expect(UpdateReleaseNotesText.plain(String(repeating: "a", count: 100_000))?.count == 65_536)
    }
}
#endif
