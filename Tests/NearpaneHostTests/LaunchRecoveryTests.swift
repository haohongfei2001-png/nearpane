import Foundation
import Testing
@testable import NearpaneHost

struct LaunchRecoveryTests {
    private func isolated(_ test: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: url) }
        try test(url)
    }

    @Test func twoInterruptedStartsOfferRecoveryBeforeThirdAndDismissalIsNotANewFailure() throws {
        try isolated { root in
            var first = LaunchJournal(profileRoot: root, build: 141)
            #expect(!first.needsRecovery)
            first.start()
            first.reached(.host)
            var second = LaunchJournal(profileRoot: root, build: 141)
            #expect(second.lastPhase == .host)
            #expect(second.interruptions == 1 && !second.needsRecovery)
            second.start()
            second.reached(.sidebar)
            for _ in 0..<3 {
                let panel = LaunchJournal(profileRoot: root, build: 141)
                #expect(panel.lastPhase == .sidebar)
                #expect(panel.needsRecovery && panel.interruptions == 2)
            }
            var retry = LaunchJournal(profileRoot: root, build: 141)
            retry.start()
            retry.reached(.running)
            retry.reached(.stopped)
            let next = LaunchJournal(profileRoot: root, build: 141)
            #expect(!next.needsRecovery && next.interruptions == 2)
            #expect(next.lastPhase == .sidebar)
            #expect(!next.summary.contains(root.path))
        }
    }

    @Test func rapidNormalQuitAndLaterFailuresDoNotCauseLaunchLoop() throws {
        try isolated { root in
            for _ in 0..<4 {
                var session = LaunchJournal(profileRoot: root, build: 141)
                session.start()
                session.reached(.stopped)
                session.reached(.running)
            }
            let next = LaunchJournal(profileRoot: root, build: 141)
            #expect(next.interruptions == 0)
            for _ in 0..<4 {
                var session = LaunchJournal(profileRoot: root, build: 141)
                #expect(!session.needsRecovery)
                session.start()
                session.reached(.running)
            }
            let interrupted = LaunchJournal(profileRoot: root, build: 141)
            #expect(interrupted.interruptions == 4 && !interrupted.needsRecovery)
            #expect(interrupted.lastPhase == .running)
        }
    }

    @Test func fixedBuildGetsFreshChanceAndLegacyRequestDoesNotInterruptLaunch() throws {
        try isolated { root in
            for _ in 0..<2 {
                var previous = LaunchJournal(profileRoot: root, build: 141)
                previous.start()
            }
            var update = LaunchJournal(profileRoot: root, build: 142)
            #expect(update.interruptions == 2 && !update.needsRecovery)
            update.start()
            update.reached(.stopped)
            let file = root.appendingPathComponent(".launch-status-v1.json")
            var legacy = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            legacy["manual"] = true
            try JSONSerialization.data(withJSONObject: legacy).write(to: file)
            let next = LaunchJournal(profileRoot: root, build: 142)
            #expect(!next.needsRecovery && next.interruptions == 2)
        }
    }

    @Test func invalidOrOversizedJournalIsNeverTreatedAsFailureEvidence() throws {
        try isolated { root in
            let file = root.appendingPathComponent(".launch-status-v1.json")
            for invalid in [Data("{".utf8), Data(repeating: 0, count: 8000)] {
                try invalid.write(to: file)
                var session = LaunchJournal(profileRoot: root, build: 141)
                #expect(!session.needsRecovery)
                session.start()
                #expect(session.saved)
                #expect(try Data(contentsOf: file).count < 4096)
            }
        }
    }

    @Test func unavailableJournalNeverWritesThroughLinksOrPreventsNormalStart() throws {
        try isolated { root in
            let file = root.appendingPathComponent(".launch-status-v1.json")
            let data = root.appendingPathComponent("unchanged.txt")
            let secret = Data("personal fixture".utf8)
            try secret.write(to: data)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: data)
            var session = LaunchJournal(profileRoot: root, build: 141)
            session.start()
            #expect(!session.saved && !session.needsRecovery)
            #expect(try Data(contentsOf: data) == secret)
            #expect(!session.summary.contains("personal fixture"))
        }
    }

    @Test func selectedReportUsesOnlyValidatedBuildSystemAndExceptionFields() throws {
        try isolated { root in
            let report = root.appendingPathComponent("private-title.ips")
            let example = """
            {"bug_type":"309","bundleID":"com.holdsnow.nearpane.alpha","build_version":"141","timestamp":"private timestamp"}
            {
              "bundleInfo":{"CFBundleIdentifier":"com.holdsnow.nearpane.alpha"},
              "exception":{"type":"EXC_BAD_ACCESS","subtype":"private memory location"},
              "osVersion":{"train":"macOS 27.0.1"},
              "procPath":"/Users/private/Documents/private.app"
            }
            """
            try Data(example.utf8).write(to: report)
            let summary = try #require(SelectedCrashReport.summary(from: report))
            #expect(summary == "所选崩溃报告　EXC_BAD_ACCESS\n报告构建 141 · macOS 27.0.1")
            for (key, invalid) in [
                ("309", "288"), ("com.holdsnow.nearpane.alpha", "com.example.other"),
                ("141", "141 copied metadata"), ("EXC_BAD_ACCESS", "/Users/private"),
                ("27.0.1", "27.0 private"), ("CFBundleIdentifier", "other")
            ] {
                try Data(example.replacingOccurrences(of: key, with: invalid).utf8).write(to: report)
                #expect(SelectedCrashReport.summary(from: report) == nil)
            }
        }
    }

    @Test func malformedOrOversizedReportsAreRejected() throws {
        try isolated { root in
            let report = root.appendingPathComponent("invalid.ips")
            try Data("not a crash".utf8).write(to: report)
            #expect(SelectedCrashReport.summary(from: report) == nil)
            let handle = try FileHandle(forWritingTo: report)
            try handle.truncate(atOffset: 8_388_609)
            try handle.close()
            #expect(SelectedCrashReport.summary(from: report) == nil)
        }
    }
}
