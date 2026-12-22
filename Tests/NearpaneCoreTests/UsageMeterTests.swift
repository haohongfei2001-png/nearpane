import Foundation
import Testing
@testable import NearpaneCore

private actor UsageRecorder {
    var received: [UsageWindow.Batch] = []
    func add(_ value: UsageWindow.Batch) { received.append(value) }
}

@MainActor struct UsageMeterTests {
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
