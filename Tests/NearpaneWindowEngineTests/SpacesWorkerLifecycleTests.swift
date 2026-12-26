import Darwin
import Foundation
import NearpaneCore
import Testing
@testable import NearpaneWindowEngine

struct SpacesWorkerLifecycleTests {
    private typealias Lifecycle = SpacesWorkerLifecycle

    @Test func cancellationNotifiesOnceAndStillDrainsTheAcceptedTicket() async throws {
        let (changes, events) = AsyncStream<String>.makeStream()
        let cancelled = DispatchSemaphore(value: 0)
        let task = Task {
            await SpacesEngineWorker.drain(priority: .userInitiated, tracing: true,
                onCancel: { events.yield("cancel"); cancelled.signal() }) { attempt, _, _ -> Int? in
                if attempt == 1 { events.yield("started") }
                #expect(!Task.isCancelled)
                // The final reply is unavailable until the control message.
                // A busy test runner cannot finish this ticket before cancel.
                guard attempt < 1500 else { throw CancellationError() }
                return attempt >= 4 && cancelled.wait(timeout: .now()) == .success ? 47 : nil
            }
        }
        var iterator = changes.makeAsyncIterator()
        let first = await iterator.next()
        #expect(first == "started")
        task.cancel()
        let (result, stats) = await task.value
        events.finish()
        let cancel = await iterator.next(), extra = await iterator.next()
        #expect(cancel == "cancel" && extra == nil)
        #expect(try result.get() == 47)
        #expect(stats.attempts >= 4 && stats.completed == stats.attempts)
        #expect(!stats.waitPriorities.isEmpty && !stats.priorities.isEmpty)
    }

    @Test func pollTransportFailureNeverResubmitsOrReturnsAPartialReceipt() async {
        struct BrokenPipe: Error {}
        let (result, stats) = await SpacesEngineWorker.drain(priority: .utility, tracing: false,
            onCancel: { Issue.record("unexpected cancellation") }) { attempt, _, _ -> Int? in
            if attempt == 1 { return nil }
            throw BrokenPipe()
        }
        #expect(throws: BrokenPipe.self) { try result.get() }
        #expect(stats.attempts == 2 && stats.completed == 1)
        #expect(stats.priorities.isEmpty && stats.waitPriorities.isEmpty)
    }

    @Test func candidateProfileAcceptsSystemTemporaryPathAliasesWithoutWeakeningInstalledPaths() throws {
        let name = "nearpane-worker-profile-" + UUID().uuidString.lowercased()
        let profile = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(name)
        let fm = FileManager.default
        try fm.createDirectory(at: profile, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: profile) }
        // The acceptance runner uses POSIX realpath (/private/tmp), while
        // Foundation reports its standardized /tmp spelling. Both name the
        // same real, current-user-owned candidate directory.
        let alias = URL(fileURLWithPath: "/tmp").appendingPathComponent(name)
        #expect(SpacesEngineWorker.validProfileDirectory(profile, installed: false))
        #expect(SpacesEngineWorker.validProfileDirectory(alias, installed: false))
        #expect(SpacesEngineWorker.validProfileDirectory(URL(fileURLWithPath: profile.path, isDirectory: false), installed: false))
        #expect(SpacesEngineWorker.validProfileDirectory(profile, installed: true))
        #expect(!SpacesEngineWorker.validProfileDirectory(alias, installed: true))
    }

    @Test func workerProfileStillRefusesRedirectedMissingAndNonDirectoryPaths() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let profile = root.appendingPathComponent("profile"), fm = FileManager.default
        try fm.createDirectory(at: profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let leafLink = root.appendingPathComponent("redirected-profile")
        try fm.createSymbolicLink(at: leafLink, withDestinationURL: profile)
        let parentLink = root.appendingPathComponent("redirected-parent")
        try fm.createSymbolicLink(at: parentLink, withDestinationURL: root)
        let file = root.appendingPathComponent("file")
        try Data([1]).write(to: file)
        for installed in [false, true] {
            for path in [leafLink, parentLink.appendingPathComponent("profile"), file, root.appendingPathComponent("missing")] {
                #expect(!SpacesEngineWorker.validProfileDirectory(path, installed: installed))
            }
        }
    }

    private func owner() -> StageEngineOwner {
        .init(spacesCandidate: .init(osBuild: "26A428", engineRevision: String(repeating: "1", count: 40),
            hostCDHash: String(repeating: "2", count: 40), hardware: "fixture", topology: "fixture",
            windowClass: "ordinary-standard", sipEnabled: true), generation: UUID(), evidence: UUID())
    }

    private func record(owner: StageEngineOwner, boot: UUID = UUID()) -> Lifecycle.Record {
        let nonce = UUID()
        return .init(schema: 1, owner: owner, nonce: nonce, bootID: boot,
            host: .init(pid: 700_001, birth: 101, executable: "/fixture/Nearpane.app/Contents/MacOS/NearpaneHost"),
            worker: .init(pid: 700_002, birth: 102, executable: "/fixture/Nearpane.app/Contents/Helpers/NearpaneSpacesEngine"),
            diagnostic: "spaces-worker-" + nonce.uuidString.lowercased() + ".jsonl")
    }

    private func terminal(_ record: Lifecycle.Record, replacing: [String: Any] = [:]) throws -> Data {
        var row: [String: Any] = ["event": "spacesWorker", "phase": "released", "lifecycleNonce": record.nonce.uuidString,
            "pid": record.worker.pid, "birth": record.worker.birth, "parentPID": record.host.pid,
            "parentBirth": record.host.birth, "transport": 0, "owned": 0, "flags": 0,
            "engineDestroyed": true, "pendingDrained": true]
        row.merge(replacing) { _, new in new }
        var data = try JSONSerialization.data(withJSONObject: row); data.append(10)
        return data
    }

    @Test func firstFixtureSessionIsOneBoundedSequence() throws {
        var sequence = EnrolledSpacesTrial.Sequence()
        #expect(throws: StageSwitchError.ownership) { try sequence.take(.hide) }
        try sequence.take(.launch)
        #expect(throws: StageSwitchError.ownership) { try sequence.take(.launch) }
        sequence.received(0)
        try sequence.take(.hide)
        #expect(throws: StageSwitchError.ownership) { try sequence.take(.read) }
        sequence.received(0)
        #expect(throws: StageSwitchError.ownership) { try sequence.take(.show) }
        for operation: EnrolledSpacesTrial.Sequence.Operation in [.read, .read, .show, .read, .read] {
            try sequence.take(operation)
            sequence.received(0)
        }
        #expect(throws: StageSwitchError.ownership) { try sequence.take(.hide) }
        var refused = EnrolledSpacesTrial.Sequence()
        try refused.take(.launch)
        refused.received(2)
        #expect(throws: StageSwitchError.ownership) { try refused.take(.hide) }
        refused.stop()
        #expect(throws: StageSwitchError.ownership) { try refused.take(.launch) }
    }

    @Test func aHomeWindowAndAnEmptyWALCannotSubstituteForTheExactWorkerTerminal() throws {
        let record = record(owner: owner()), good = try terminal(record)
        #expect(Lifecycle.terminal(good, for: record))
        let replacements: [[String: Any]] = [
            ["phase": "release-pending"], ["lifecycleNonce": UUID().uuidString], ["birth": record.worker.birth + 1],
            ["parentBirth": record.host.birth + 1], ["engineDestroyed": false], ["pendingDrained": false],
            ["transport": 2], ["owned": 1], ["flags": 128], ["engineDestroyed": 1]
        ]
        for replacement in replacements {
            #expect(!Lifecycle.terminal(try terminal(record, replacing: replacement), for: record))
        }
        #expect(!Lifecycle.terminal(Data(good.dropLast()), for: record))
        #expect(!Lifecycle.terminal(good + (try terminal(record, replacing: ["phase": "release-pending"])), for: record))
    }

    @Test func installedWorkerReceiptBelongsToItsOriginalProfileAndHost() {
        let owner = owner(), profile = URL(fileURLWithPath: "/fixture/original/Nearpane")
        let prior = record(owner: owner), path = Lifecycle.installedWorker(in: profile).path
        let seal = String(repeating: "a", count: 64)
        func installed(_ host: String = "/Applications/Nearpane.app/Contents/MacOS/NearpaneHost",
                       worker: String = "", digest: String? = nil, schema: Int = 2) -> Lifecycle.Record {
            .init(schema: schema, owner: owner, nonce: prior.nonce, bootID: prior.bootID,
                  host: .init(pid: prior.host.pid, birth: prior.host.birth, executable: host),
                  worker: .init(pid: prior.worker.pid, birth: prior.worker.birth, executable: worker.isEmpty ? path : worker),
                  diagnostic: prior.diagnostic, installedWorkerSHA256: digest)
        }
        for host in ["/Applications/Nearpane.app/Contents/MacOS/NearpaneHost", prior.host.executable,
                     "/Users/test/Applications/Nearpane Beta.app/Contents/MacOS/NearpaneHost"] {
            #expect(Lifecycle.valid(installed(host, digest: seal), owner: owner, profile: profile))
        }
        #expect(!Lifecycle.valid(installed(digest: seal), owner: owner, profile: profile.deletingLastPathComponent()))
        for host in ["/Applications/Nearpane.app/Contents/Helpers/NearpaneHost",
                     "/Applications/Nearpane.app/Contents/MacOS/OtherHost", "/Applications/Nearpane/Contents/MacOS/NearpaneHost",
                     "/Applications/../Nearpane.app/Contents/MacOS/NearpaneHost", "Nearpane.app/Contents/MacOS/NearpaneHost"] {
            #expect(!Lifecycle.valid(installed(host, digest: seal), owner: owner, profile: profile))
        }
        #expect(!Lifecycle.valid(installed(worker: prior.worker.executable, digest: seal), owner: owner, profile: profile))
        #expect(!Lifecycle.valid(installed(), owner: owner, profile: profile))
        #expect(!Lifecycle.valid(installed(digest: seal.uppercased()), owner: owner, profile: profile))
        #expect(!Lifecycle.valid(installed(digest: seal, schema: 1), owner: owner, profile: profile))
    }

    @Test func verifiedColdReturnDoesNotRequireTheFormerAppToRemainInstalled() throws {
        let profile = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: profile) }
        let owner = owner(), prior = record(owner: owner, boot: try #require(Lifecycle.bootID()))
        let host = profile.appendingPathComponent("Removed Beta.app/Contents/MacOS/NearpaneHost")
        #expect(!FileManager.default.fileExists(atPath: host.path))
        let original = Lifecycle.Record(schema: 2, owner: owner, nonce: prior.nonce, bootID: prior.bootID,
            host: .init(pid: prior.host.pid, birth: prior.host.birth, executable: host.path),
            worker: .init(pid: prior.worker.pid, birth: prior.worker.birth, executable: Lifecycle.installedWorker(in: profile).path),
            diagnostic: prior.diagnostic, installedWorkerSHA256: String(repeating: "a", count: 64))
        let association = Lifecycle.location(owner: owner, profile: profile), log = profile.appendingPathComponent(original.diagnostic)
        try JSONEncoder().encode(original).write(to: association)
        #expect(chmod(association.path, 0o600) == 0)
        #expect(Lifecycle.completed(owner: owner, profile: profile) == nil)
        try terminal(original).write(to: log)
        #expect(chmod(log.path, 0o600) == 0)
        #expect(Lifecycle.completed(owner: owner, profile: profile)?.previousBoot == false)
        try terminal(original, replacing: ["parentBirth": original.host.birth + 1]).write(to: log)
        #expect(Lifecycle.completed(owner: owner, profile: profile) == nil)
    }

    @Test func coldTerminalCannotDisposeOfTheOriginalOwnersVisibilityMarker() throws {
        let profile = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: profile) }
        let owner = owner(), boot = try #require(Lifecycle.bootID()), record = record(owner: owner, boot: boot)
        let association = Lifecycle.location(owner: owner, profile: profile), log = profile.appendingPathComponent(record.diagnostic)
        try JSONEncoder().encode(record).write(to: association)
        try terminal(record).write(to: log)
        for file in [association, log] { #expect(chmod(file.path, 0o600) == 0) }
        #expect(Lifecycle.completed(owner: owner, profile: profile) != nil)
        let marker = profile.appendingPathComponent("spaces-owner-visibility-" + record.nonce.uuidString.lowercased() + ".jsonl")
        try Data().write(to: marker)
        #expect(Lifecycle.completed(owner: owner, profile: profile) == nil)
        try FileManager.default.removeItem(at: marker)
        try FileManager.default.createSymbolicLink(at: marker, withDestinationURL: profile.appendingPathComponent("missing"))
        #expect(Lifecycle.completed(owner: owner, profile: profile) == nil)
        try FileManager.default.removeItem(at: marker)
        #expect(Lifecycle.completed(owner: owner, profile: profile) != nil)
    }

    @Test func currentWorkerCannotBeMistakenForAnExitedGeneration() throws {
        let live = try Lifecycle.ProcessStamp.read(getpid())
        #expect(!Lifecycle.exited(live))
        let older = Lifecycle.ProcessStamp(pid: live.pid, birth: live.birth - 1, executable: live.executable)
        #expect(Lifecycle.exited(older))
    }

    @Test func differentBootRetiresOnlyTheMatchingPrivateOwnerAssociation() throws {
        let profile = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: profile) }
        let owner = owner(), current = try #require(Lifecycle.bootID()), previous = UUID()
        #expect(previous != current)
        let original = record(owner: owner, boot: previous)
        let file = Lifecycle.location(owner: owner, profile: profile)
        func save(_ record: Lifecycle.Record) throws {
            try JSONEncoder().encode(record).write(to: file)
            #expect(chmod(file.path, 0o600) == 0)
        }
        try save(original)
        #expect(Lifecycle.completed(owner: owner, profile: profile)?.previousBoot == true)
        let wrong = StageEngineOwner(spacesCandidate: owner.environment, generation: owner.generation, evidence: UUID())
        #expect(Lifecycle.completed(owner: wrong, profile: profile) == nil)
        // On the same boot an absent terminal is still unknown, even when the
        // recorded PIDs no longer exist and the window requirements are empty.
        try save(record(owner: owner, boot: current))
        #expect(Lifecycle.completed(owner: owner, profile: profile) == nil)
        try Data("{\"schema\":1}".utf8).write(to: file)
        #expect(Lifecycle.completed(owner: owner, profile: profile) == nil)
    }
}
