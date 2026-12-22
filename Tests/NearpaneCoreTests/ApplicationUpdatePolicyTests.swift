import Foundation
import Testing
@testable import NearpaneCore

@Suite("Application update admission")
struct ApplicationUpdatePolicyTests {
    @Test func currentStableBuildCanUpgradePublicAndEngineeringPredecessorsButNeverItself() {
        for (version, build) in [("0.0.7", "127"), ("0.0.9", "129"), ("0.0.10", "130"), ("0.0.11", "131")] {
            for signed in [true, false] {
                let accepted = ApplicationUpdatePolicy.accepts(currentVersion: version, currentBuild: build,
                    candidateVersion: PublicReleasePreset.version, candidateBuild: String(PublicReleasePreset.build),
                    feedSignatureValid: signed)
                #expect(accepted == signed)
            }
        }
        #expect(!ApplicationUpdatePolicy.accepts(currentVersion: PublicReleasePreset.version,
            currentBuild: String(PublicReleasePreset.build), candidateVersion: PublicReleasePreset.version,
            candidateBuild: String(PublicReleasePreset.build), feedSignatureValid: true))
    }

    private var info: [String: Any] {
        ["CFBundleIdentifier": "com.holdsnow.nearpane.alpha",
         "SUFeedURL": ApplicationUpdatePolicy.feedURL,
         "SUPublicEDKey": Data(repeating: 3, count: 32).base64EncodedString(),
         "SURequireSignedFeed": true, "SUVerifyUpdateBeforeExtraction": true,
         "SUSignedFeedFailureExpirationInterval": 0, "SUEnableAutomaticChecks": true,
         "SUAllowsAutomaticUpdates": true, "SUAutomaticallyUpdate": true,
         "SUScheduledCheckInterval": 86_400.0]
    }

    @Test func signedProductConfigurationSuppliesAutomaticDefaults() {
        #expect(ApplicationUpdatePolicy.configurationProblem(info) == nil)
        let changes: [(String, Any)] = [
            ("CFBundleIdentifier", "com.riftlet.app"),
            ("SUFeedURL", "https://riftlet.com/updates/stable.xml"),
            ("SUPublicEDKey", Data(repeating: 0, count: 32).base64EncodedString()),
            ("SURequireSignedFeed", false), ("SUVerifyUpdateBeforeExtraction", false),
            ("SUSignedFeedFailureExpirationInterval", 86400),
            ("SUEnableAutomaticChecks", false),
            ("SUAllowsAutomaticUpdates", false), ("SUAutomaticallyUpdate", false),
            ("SUScheduledCheckInterval", 3600.0)
        ]
        for (key, value) in changes {
            var invalid = info; invalid[key] = value
            #expect(ApplicationUpdatePolicy.configurationProblem(invalid) != nil)
        }
        var missing = info; missing.removeValue(forKey: "SUPublicEDKey")
        #expect(ApplicationUpdatePolicy.configurationProblem(missing) != nil)
    }

    @Test func signedBuildAdvancesWithoutDowngradingMarketingVersion() {
        #expect(ApplicationUpdatePolicy.accepts(currentVersion: "5.9", currentBuild: "59",
            candidateVersion: "5.10", candidateBuild: "60", feedSignatureValid: true))
        #expect(ApplicationUpdatePolicy.accepts(currentVersion: "5.9", currentBuild: "59",
            candidateVersion: "5.9.1", candidateBuild: "60", feedSignatureValid: true))
        #expect(ApplicationUpdatePolicy.accepts(currentVersion: "0.0.0", currentBuild: "100",
            candidateVersion: "0.0.0", candidateBuild: "101", feedSignatureValid: true))
        #expect(ApplicationUpdatePolicy.accepts(currentVersion: "5.9", currentBuild: "59",
            candidateVersion: "5.9.0", candidateBuild: "60", feedSignatureValid: true))
        for (version, build, signed) in [("5.10", "60", false), ("5.9", "59", true),
            ("5.9", "58", true),
            ("5.8.9", "100", true), ("5.10", "59", true), ("05.10", "60", true),
            ("5.10", "060", true), ("5.10-beta", "60", true), ("5.10.0.1", "60", true)] {
            #expect(!ApplicationUpdatePolicy.accepts(currentVersion: "5.9", currentBuild: "59",
                candidateVersion: version, candidateBuild: build, feedSignatureValid: signed))
        }
    }

    @Test func betaUsesItsSignedChannelWithoutRedirectingStable() {
        var beta = info
        beta["NearpaneReleasePreset"] = PublicReleasePreset.r4Version
        beta["NearpaneUpdateChannel"] = "beta"
        beta["SUFeedURL"] = ApplicationUpdatePolicy.betaFeedURL
        #expect(ApplicationUpdatePolicy.configurationProblem(beta) == nil)
        #expect(ApplicationUpdatePolicy.feedURL(for: beta) == ApplicationUpdatePolicy.betaFeedURL)
        #expect(ApplicationUpdatePolicy.feedURL(for: info) == ApplicationUpdatePolicy.feedURL)
        #expect(ApplicationUpdatePolicy.configurationProblem(info) == nil)
        beta["SUFeedURL"] = ApplicationUpdatePolicy.feedURL
        #expect(ApplicationUpdatePolicy.configurationProblem(beta) != nil)
        beta.removeValue(forKey: "NearpaneUpdateChannel")
        #expect(ApplicationUpdatePolicy.configurationProblem(beta) != nil)
        var stable = info
        stable["NearpaneUpdateChannel"] = "beta"
        stable["SUFeedURL"] = ApplicationUpdatePolicy.betaFeedURL
        #expect(ApplicationUpdatePolicy.configurationProblem(stable) != nil)
        stable["NearpaneUpdateChannel"] = "unreviewed"
        #expect(ApplicationUpdatePolicy.configurationProblem(stable) != nil)
        #expect(ApplicationUpdatePolicy.accepts(currentVersion: "0.0.5", currentBuild: "123",
            candidateVersion: PublicReleasePreset.r4Version, candidateBuild: String(PublicReleasePreset.r4Build),
            feedSignatureValid: true))
    }

    @Test func updateLinksRequireAnAbsoluteHTTPSOrigin() {
        #expect(ApplicationUpdatePolicy.isSecureUpdateURL(URL(string: "https://nearpane.com/updates/nearpane/Nearpane.zip")))
        #expect(!ApplicationUpdatePolicy.isSecureUpdateURL(nil))
        for text in ["http://nearpane.com/Nearpane.zip", "file:///tmp/Nearpane.zip", "/Nearpane.zip",
                     "https:Nearpane.zip", "https://user:password@nearpane.com/Nearpane.zip"] {
            #expect(!ApplicationUpdatePolicy.isSecureUpdateURL(URL(string: text)))
        }
    }

    @Test func installerOutlivesTheUIAndDownloadCancellation() {
        var admission = UpdateInstallationAdmission()
        #expect(admission.permitsProfileSwitch(sessionInProgress: false, installationDeferred: false))
        #expect(!admission.permitsProfileSwitch(sessionInProgress: true, installationDeferred: false))
        admission.acceptDownload()
        #expect(!admission.permitsProfileSwitch(sessionInProgress: false, installationDeferred: false))
        admission.cancelDownload()
        #expect(admission.permitsProfileSwitch(sessionInProgress: false, installationDeferred: false))
        admission.acceptDownload()
        admission.acceptInstallation()
        admission.cancelDownload()
        #expect(admission.phase == .installerAccepted)
        #expect(!admission.permitsProfileSwitch(sessionInProgress: false, installationDeferred: false))
        #expect(!UpdateInstallationAdmission().permitsProfileSwitch(sessionInProgress: false, installationDeferred: true))
    }
}
