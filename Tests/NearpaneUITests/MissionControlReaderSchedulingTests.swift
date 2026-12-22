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

    @Test(arguments: ["confirmed", "registry-empty", "closing-empty", "replaced-image", "image-unavailable", "signature",
                      "registry-replaced", "registry-duplicate", "closing-duplicate", "closing-root", "closing-root-error",
                      "closing-pid", "closing-image", "opening-deadline", "closing-deadline"])
    func doubleEmptyRegistrationStillRequiresTheOriginalLiveSignedDockAndCurrentChildren(_ scenario: String) {
        let path = URL(fileURLWithPath: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")
        let original = OrdinaryProcessImage(pid: 88, launch: 900, executable: path, device: 5, inode: 2)
        let replacement = OrdinaryProcessImage(pid: 88, launch: 1000, executable: path, device: 5, inode: 2)
        var clock = 0.0, openingReads = 0, closingReads = 0, childReads = 0
        var probe = MissionControlVisibilityReader.RegistrationGap(prior: original, pollBegan: clock)
        probe.checkOpening(now: { clock }, readImage: { _ in
                if scenario == "image-unavailable" { throw StageSwitchError.ownership }
                return scenario == "replaced-image" ? replacement : original
            }, signature: { _ in
                if scenario == "opening-deadline" { clock = 0.300 }
                return scenario == "signature" ? errSecCSUnsigned : errSecSuccess
            }, registered: {
                openingReads += 1
                if scenario == "registry-empty" { return [] }
                if scenario == "registry-duplicate" { return [88, 88] }
                return scenario == "registry-replaced" ? [99] : [88]
            })
        let passedOpening = scenario == "confirmed" || scenario == "registry-empty" || scenario.hasPrefix("closing-")
        let reachesRegistration = !["replaced-image", "image-unavailable", "signature", "opening-deadline"].contains(scenario)
        #expect(probe.openingConfirmed == passedOpening)
        #expect(openingReads == (reachesRegistration ? 1 : 0))
        let observation = probe.observeChildren({
            childReads += 1
            return (MissionControlVisibility.classify([.dockList]), "freshAXChildren")
        }, closing: { proof in
            proof.checkClosing(now: { clock }, rootError: scenario == "closing-root-error" ? AXError.cannotComplete.rawValue : 0,
                rootPID: scenario == "closing-pid" ? 99 : original.pid, sameRoot: scenario != "closing-root", registered: {
                    closingReads += 1
                    if scenario == "registry-empty" || scenario == "closing-empty" { return [] }
                    return scenario == "closing-duplicate" ? [88, 99] : [88]
                }, readImage: { _ in
                    if scenario == "closing-deadline" { clock = 0.301 }
                    return scenario == "closing-image" ? replacement : original
                })
        })
        let confirmed = ["confirmed", "registry-empty", "closing-empty"].contains(scenario)
        #expect((probe.stage == "complete") == confirmed)
        #expect(observation.visibility == (confirmed ? .ordinary : .unknown))
        #expect(childReads == (passedOpening ? 1 : 0))
        #expect(closingReads == (passedOpening && !scenario.hasPrefix("closing-root") && scenario != "closing-pid" ? 1 : 0))
    }

    @Test(arguments: ["ordinary", "mc", "appexpose", "unreadable"])
    func absentRegistrationNeverSubstitutesForTheCurrentAXTree(_ tree: String) throws {
        let path = URL(fileURLWithPath: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock")
        let original = OrdinaryProcessImage(pid: 88, launch: 900, executable: path, device: 5, inode: 2)
        var probe = MissionControlVisibilityReader.RegistrationGap(prior: original, pollBegan: 0)
        probe.checkOpening(now: { 0 }, readImage: { _ in original }, signature: { _ in errSecSuccess }, registered: { [] })
        var childReads = 0, closingReads = 0
        var children: [MissionControlVisibility.Child] = [.dockList]
        if tree == "mc" || tree == "appexpose" {
            let child = try #require(MissionControlVisibility.overviewChild(identifier: tree))
            children.append(child)
        }
        let observation = probe.observeChildren({
            childReads += 1
            return (tree == "unreadable" ? .unknown : MissionControlVisibility.classify(children), "freshAXChildren")
        }, closing: { proof in
            closingReads += 1
            proof.checkClosing(now: { 0 }, rootError: 0, rootPID: original.pid, sameRoot: true,
                registered: { [] }, readImage: { _ in original })
        })
        let expected: MissionControlVisibility = tree == "ordinary" ? .ordinary : (tree == "unreadable" ? .unknown : .exposed)
        #expect(childReads == 1 && observation.visibility == expected)
        #expect(closingReads == (tree == "unreadable" ? 0 : 1))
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
