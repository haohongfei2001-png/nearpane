import Foundation
import ApplicationServices
import Security
import NearpaneCore
@testable import NearpaneUI
import Testing

struct MissionControlReaderSchedulingTests {
    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var active = 0, calls = 0, maximum = 0
        private var usedMain = false

        func sample() -> (MissionControlVisibility, String) {
            lock.lock()
            active += 1; calls += 1; maximum = max(maximum, active)
            usedMain = usedMain || Thread.isMainThread
            lock.unlock()
            // Represent bounded synchronous AX IPC. Concurrent callers must
            // suspend without sending simultaneous reads through the Dock state.
            Thread.sleep(forTimeInterval: 0.01)
            lock.lock(); active -= 1; lock.unlock()
            return (.ordinary, "test-observation")
        }

        func result() -> (calls: Int, maximum: Int, usedMain: Bool) {
            lock.lock(); defer { lock.unlock() }
            return (calls, maximum, usedMain)
        }
    }

    @Test func aRegistrationRecheckIsRestrictedToTheOriginalDock() {
        #expect(MissionControlVisibilityReader.mayRecheck([], original: 88))
        #expect(MissionControlVisibilityReader.mayRecheck([88], original: 88))
        #expect(!MissionControlVisibilityReader.mayRecheck([99], original: 88))
        #expect(!MissionControlVisibilityReader.mayRecheck([88, 99], original: 88))
        #expect(!MissionControlVisibilityReader.mayRecheck([], original: 0))
    }

    @Test func onlyTheDoubleEmptyLookupOnTheOriginalRootCanStartIndependentConfirmation() {
        let read = MissionControlVisibilityReader.isOriginalRegistrationGap
        #expect(read([], [], true))
        #expect(!read([], [], false))
        for positive: [pid_t] in [[88], [99], [88, 99]] {
            #expect(!read(positive, [], true))
            #expect(!read([], positive, true))
        }
    }

    @Test(arguments: ["confirmed", "replaced-image", "signature", "census-empty", "census-conflict", "uncertain-census",
                      "registry-empty", "registry-replaced", "closing-duplicate", "closing-root", "closing-root-error",
                      "closing-image", "opening-deadline", "closing-deadline"])
    func doubleEmptyRegistrationRequiresNewUniqueRegistrationAndTheOriginalLiveSignedDock(_ scenario: String) {
        let path = URL(fileURLWithPath: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")
        let original = OrdinaryProcessImage(pid: 88, launch: 900, executable: path, device: 5, inode: 2)
        let replacement = OrdinaryProcessImage(pid: 88, launch: 1000, executable: path, device: 5, inode: 2)
        var clock = 0.0, openingReads = 0, closingReads = 0
        var probe = MissionControlVisibilityReader.RegistrationGap(prior: original, pollBegan: clock)
        probe.checkOpening(now: { clock }, readImage: { _ in scenario == "replaced-image" ? replacement : original },
            signature: { _ in scenario == "signature" ? errSecCSUnsigned : errSecSuccess }, census: {
                if scenario == "census-empty" { return [] }
                if scenario == "census-conflict" { return [88, 99] }
                if scenario == "uncertain-census" { return nil }
                if scenario == "opening-deadline" { clock = 0.300 }
                return [88]
            }, registered: {
                openingReads += 1
                if scenario == "registry-empty" { return [] }
                return scenario == "registry-replaced" ? [99] : [88]
            })
        let passedOpening = scenario == "confirmed" || scenario.hasPrefix("closing-")
        #expect(probe.openingConfirmed == passedOpening)
        #expect(openingReads == (passedOpening || scenario.hasPrefix("registry-") ? 1 : 0))
        if passedOpening {
            probe.checkClosing(now: { clock }, rootError: scenario == "closing-root-error" ? AXError.cannotComplete.rawValue : 0,
                rootPID: original.pid, sameRoot: scenario != "closing-root", registered: {
                    closingReads += 1
                    return scenario == "closing-duplicate" ? [88, 99] : [88]
                }, readImage: { _ in
                    if scenario == "closing-deadline" { clock = 0.301 }
                    return scenario == "closing-image" ? replacement : original
                })
        }
        #expect((probe.stage == "complete") == (scenario == "confirmed"))
        #expect(closingReads == (passedOpening && !scenario.hasPrefix("closing-root") ? 1 : 0))
    }

    @Test(.timeLimit(.minutes(1))) @MainActor
    func concurrentReadersRunFreshSerialSamplesOffMain() async {
        let probe = Probe(), reader = MissionControlVisibilityReader(sample: { probe.sample() })
        let readings = await withTaskGroup(of: MissionControlVisibilityReader.Reading.self) { group in
            for _ in 0..<6 { group.addTask { await reader.read() } }
            var values = [MissionControlVisibilityReader.Reading]()
            for await value in group { values.append(value) }
            return values.sorted { $0.startUptime < $1.startUptime }
        }
        let result = probe.result()
        #expect(result.calls == 6)
        #expect(result.maximum == 1)
        #expect(!result.usedMain)
        #expect(readings.allSatisfy { $0.visibility == .ordinary && $0.evidence == "test-observation" && $0.endUptime > $0.startUptime })
        for index in readings.indices.dropFirst() {
            #expect(readings[index].startUptime >= readings[index - 1].endUptime)
        }
    }
}
