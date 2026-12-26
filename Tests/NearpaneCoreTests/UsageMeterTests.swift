import Foundation
import Testing
@testable import NearpaneCore

private actor UsageRecorder {
    var received: [UsageWindow.Batch] = []
    func add(_ value: UsageWindow.Batch) { received.append(value) }
}

@MainActor struct UsageMeterTests {
    @Test func sameDayRejoinRespectsTheLimitWithoutRetainingIdentityOrActivity() async throws {
        let suite = "usage-rejoin-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sink = UsageRecorder()
        let firstDay = Date(timeIntervalSince1970: 1_800_000_000)
        let day = UsageWindow.today(firstDay)
        func meter(at date: Date) -> UsageMeter {
            let meter = UsageMeter(now: { date })
            meter.configure(store: defaults, delay: .milliseconds(15), send: { await sink.add($0) })
            return meter
        }
        func waitFor(_ count: Int) async throws {
            let end = ContinuousClock.now + .seconds(3)
            while await sink.received.count < count, ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        let original = meter(at: firstDay)
        original.setEnabled(true)
        original.used(.music)
        try await waitFor(1)
        let first = try #require(await sink.received.first)
        original.stop()
        let rollback = meter(at: firstDay.addingTimeInterval(-86400))
        rollback.setEnabled(false)
        #expect(defaults.persistentDomain(forName: suite) as? [String: Int] == [UsageMeter.nextAllowedDayKey: day + 1])
        rollback.setEnabled(true)
        rollback.used(.music)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await sink.received.count == 1)
        rollback.setEnabled(false)
        #expect(defaults.persistentDomain(forName: suite) as? [String: Int] == [UsageMeter.nextAllowedDayKey: day + 1])
        for _ in 0..<2 {
            let again = meter(at: firstDay)
            again.setEnabled(true)
            again.used(.tasks)
            let current = try JSONDecoder().decode(UsageWindow.self, from: #require(defaults.data(forKey: UsageMeter.key)))
            #expect(current.lastAttempt == day && current.batch.id != first.id)
            #expect(current.batch.days.first?.flags == UsageFeature.tasks.rawValue)
            again.setEnabled(false)
        }
        #expect(await sink.received.count == 1)
        let tomorrow = meter(at: firstDay.addingTimeInterval(86400))
        #expect(defaults.object(forKey: UsageMeter.nextAllowedDayKey) == nil)
        tomorrow.setEnabled(true)
        try await waitFor(2)
        let sent = await sink.received
        #expect(sent.count == 2 && sent.last?.first == day + 1 && sent.last?.id != first.id)
        #expect(sent.last?.days.first?.flags == 0)
        tomorrow.setEnabled(false)
    }

    @Test(arguments: ["id", "channel", "protocol", "empty", "flags", "build",
                      "duplicate", "outOfOrder", "old", "beforeFirst", "lastAttempt"])
    func decodableButInvalidPersistedWindowCannotRestoreConsentOrTransmit(_ fault: String) async throws {
        let suite = "usage-invalid-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sink = UsageRecorder()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let day = UsageWindow.today(date)
        var original = UsageWindow(day: day - 2)
        _ = original.record(.tasks, day: day - 1, build: 141)
        _ = original.record(.notebook, day: day, build: 141)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        var batch = try #require(object["batch"] as? [String: Any])
        var rows = try #require(batch["days"] as? [[String: Int]])
        switch fault {
        case "id": batch["id"] = "not-a-random-id-synthetic-fixture"
        case "channel": batch["channel"] = "unknown"
        case "protocol": batch["v"] = 2
        case "empty": rows = []
        case "flags": rows[0]["flags"] = 32
        case "build": rows[0]["build"] = 0
        case "duplicate": rows[0]["day"] = day
        case "outOfOrder": rows.reverse()
        case "old":
            rows[0]["day"] = day - 7
            batch["first"] = day - 7
        case "beforeFirst": batch["first"] = day
        case "lastAttempt": object["lastAttempt"] = day + 1
        default: Issue.record("Unexpected case")
        }
        batch["days"] = rows
        object["batch"] = batch
        let damaged = try JSONSerialization.data(withJSONObject: object)
        var decoded = try JSONDecoder().decode(UsageWindow.self, from: damaged)
        #expect(!decoded.isValidPersistedConsent)
        #expect(decoded.take(day: day) == nil)
        defaults.set(damaged, forKey: UsageMeter.key)
        let meter = UsageMeter(now: { date })
        meter.configure(store: defaults, delay: .milliseconds(10), send: { await sink.add($0) })
        #expect(meter.available && !meter.enabled)
        meter.resumed()
        meter.used(.music)
        try await Task.sleep(for: .milliseconds(80))
        #expect(await sink.received.isEmpty)
        #expect(defaults.data(forKey: UsageMeter.key) == damaged)
        // Only a new explicit choice recreates consent. No old ID or activity
        // can come along with it, regardless of the corrupted fields.
        meter.setEnabled(true)
        let deadline = ContinuousClock.now + .seconds(3)
        while await sink.received.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        let sent = try #require(await sink.received.first)
        #expect(await sink.received.count == 1)
        #expect(sent.id != original.batch.id && sent.id != decoded.batch.id)
        #expect(sent.channel == "stable" && sent.v == 1 && sent.first == day)
        #expect(sent.days.count == 1 && sent.days[0].flags == 0)
        meter.setEnabled(false)
    }

    @Test func validOlderConsentSurvivesOfflineTimeAndRetainsOnlyCurrentWindow() async throws {
        let suite = "usage-valid-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sink = UsageRecorder()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let day = UsageWindow.today(date)
        var original = UsageWindow(day: day - 30)
        _ = original.record(.music, day: day - 30, build: 140)
        _ = original.take(day: day - 30)
        _ = original.record(.tasks, day: day - 29, build: 141)
        #expect(original.isValidPersistedConsent)
        defaults.set(try JSONEncoder().encode(original), forKey: UsageMeter.key)
        let meter = UsageMeter(now: { date })
        meter.configure(store: defaults, delay: .milliseconds(10), send: { await sink.add($0) })
        #expect(meter.enabled)
        let deadline = ContinuousClock.now + .seconds(3)
        while await sink.received.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        let sent = try #require(await sink.received.first)
        #expect(sent.id == original.batch.id && sent.first == original.batch.first)
        #expect(sent.days.count == 1 && sent.days[0].day == day && sent.days[0].flags == 0)
        meter.setEnabled(false)
    }

    @Test func developmentAndAutomatedInstallsCannotCreateUsage() {
        for env in ["CI", "GITHUB_ACTIONS", "NEARPANE_TRIAL", "XCTestBundlePath", "XCODE_RUNNING_FOR_PREVIEWS"] {
            #expect(!UsageMeter.allowed(distribution: true, installed: true, test: false, environment: [env:"1"]))
        }
        for bits in 0...7 {
            let result = UsageMeter.allowed(distribution: bits&1 != 0, installed: bits&2 != 0,
                                            test: bits&4 != 0, environment: [:])
            #expect(result == (bits == 3))
        }
        let meter = UsageMeter()
        meter.startRelease(exclude: false)
        meter.setEnabled(true)
        meter.used(.notebook)
        #expect(!meter.available && !meter.enabled)
    }

    @Test func oneAttemptAcrossColdStartsAndSevenDayRepair() throws {
        var window = UsageWindow(day: 21000)
        let change1 = window.record(nil, day: 21000, build: 140)
        #expect(change1)
        #expect(window.batch.days.first?.flags == 0)
        let change2 = window.record(.notebook, day: 21000, build: 140)
        #expect(change2)
        let change3 = window.record(.notebook, day: 21000, build: 140)
        #expect(!change3)
        let firstResult = window.take(day: 21000)
        let first = try #require(firstResult)
        #expect(first.days.first?.flags == 2)
        let data = try JSONEncoder().encode(window)
        var next = try JSONDecoder().decode(UsageWindow.self, from: data)
        #expect(next.take(day: 21000) == nil)
        let change4 = next.record(.dot, day: 20999, build: 140)
        #expect(!change4)
        let change5 = next.record(.music, day: 21000, build: 140)
        #expect(change5)
        let change6 = next.record(.screenshot, day: 21001, build: 140)
        #expect(change6)
        let repairedResult = next.take(day: 21001)
        let repaired = try #require(repairedResult)
        #expect(repaired.id == first.id && repaired.days.map(\.flags) == [10,1])
        for d in 21002...21015 { _ = next.record(.tasks, day: d, build: 141) }
        #expect(next.batch.days.map(\.day) == Array(21009...21015))
        #expect(UsageWindow.today(Date(timeIntervalSince1970: 57599)) == 0)
        #expect(UsageWindow.today(Date(timeIntervalSince1970: 57600)) == 1)
        #expect(try JSONEncoder().encode(next.batch).count < 1024)
    }

    @Test func retainedHostCannotUndoWithdrawalOrSendAfterStop() async throws {
        let suite = "usage-retired-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sink = UsageRecorder()
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let old = host.usage
        old.configure(store: defaults, delay: .seconds(60), send: { await sink.add($0) })
        old.setEnabled(true)
        old.used(.notebook)
        let consent = try #require(defaults.data(forKey: UsageMeter.key))
        host.stop()
        #expect(!old.available && !old.enabled)
        #expect(defaults.data(forKey: UsageMeter.key) == consent)

        // Cancelling a late quit restarts the original host. It must
        // restore the user's saved choice, including a later withdrawal.
        await host.start()
        #expect(old.available && old.enabled)
        #expect(defaults.data(forKey: UsageMeter.key) == consent)
        host.stop()
        let current = UsageMeter()
        current.configure(store: defaults, delay: .seconds(60), send: { await sink.add($0) })
        try #require(current.enabled)
        current.setEnabled(false)
        old.setEnabled(true)
        old.used(.tasks)
        old.resumed()
        #expect(defaults.data(forKey: UsageMeter.key) == nil)
        let reopened = UsageMeter()
        reopened.configure(store: defaults, delay: .seconds(60), send: { await sink.add($0) })
        #expect(!reopened.enabled)
        await host.start()
        #expect(old.available && !old.enabled)
        host.stop()
        #expect(await sink.received.isEmpty)
    }

    @Test func consentWithdrawalStopsPendingSendAndResetsIdentity() async throws {
        let suite = "nearpane-test-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sink = UsageRecorder()
        let meter = UsageMeter()
        meter.configure(store: defaults, delay: .milliseconds(35), send: { await sink.add($0) })
        meter.used(.music)
        #expect(defaults.data(forKey: UsageMeter.key) == nil)
        meter.setEnabled(true)
        meter.used(.tasks)
        let old = try JSONDecoder().decode(UsageWindow.self, from: #require(defaults.data(forKey: UsageMeter.key)))
        meter.setEnabled(false)
        #expect(defaults.data(forKey: UsageMeter.key) == nil)
        meter.setEnabled(true)
        for action in [UsageFeature.notebook, .music, .screenshot, .dot] { meter.used(action) }
        let start = ContinuousClock.now
        for _ in 0..<100000 { meter.used(.notebook) }
        print("100k duplicate actions:", start.duration(to: .now))
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while await sink.received.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        let reports = await sink.received
        let batch = try #require(reports.first)
        #expect(reports.count == 1 && batch.id != old.batch.id && batch.days[0].flags == 27)
        let report = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(batch)) as? [String:Any])
        #expect(Set(report.keys) == Set(["days","id","first","v","channel"]))
        meter.setEnabled(false)
    }
}
