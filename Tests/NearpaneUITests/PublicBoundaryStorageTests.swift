import Foundation
import Darwin
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor
struct PublicBoundaryStorageTests {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("boundary-storage-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.resolvingSymlinksInPath().standardizedFileURL
    }

    @Test func aCommittedEmptyJournalDoesNotRequireAnotherWriteToFinish() async throws {
        let root = try temporaryRoot()
        let directory = root.appendingPathComponent("PublicBoundary", isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let journal = directory.appendingPathComponent("recovery.json")
        let bytes = Data(#"{"format":1,"windows":[]}"#.utf8)
        try bytes.write(to: journal)
        let boundary = PublicBoundaryAvoidance(support: root)
        await boundary.refresh(processes: [], reservations: [], visibleAreas: [], trusted: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: false))
        #expect(boundary.pendingRecoveryCount == 0 && !boundary.needsPermission)
        #expect(try Data(contentsOf: journal) == bytes)
    }

    @Test func aProvenExitedProcessDoesNotRequireAccessibilityToFinish() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("PublicBoundary", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        let pid = process.processIdentifier
        process.waitUntilExit()
        try #require(Darwin.kill(pid, 0) != 0 && errno == ESRCH)
        let record = PublicBoundaryRecord(pid: pid, launch: 123456, window: 101, bundle: "test.boundary",
            original: .init(x: 0, y: 33, width: 1470, height: 923),
            applied: .init(x: 0, y: 33, width: 1224, height: 923))
        struct Fixture: Encodable {
            let format = 1
            let windows: [PublicBoundaryRecord]
        }
        let journal = directory.appendingPathComponent("recovery.json")
        try JSONEncoder().encode(Fixture(windows: [record])).write(to: journal)
        let boundary = PublicBoundaryAvoidance(support: root)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: false))
        #expect(boundary.pendingRecoveryCount == 0 && !boundary.needsPermission)
        let saved = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: journal)) as? [String: Any])
        #expect((saved["windows"] as? [Any])?.isEmpty == true)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: false))
    }

    private struct Fixture: Codable {
        let format: Int
        let windows: [PublicBoundaryRecord]
    }

    private func prepare(_ root: URL, count: Int) throws -> URL {
        let dir = root.appendingPathComponent("PublicBoundary", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("recovery.json")
        let dead = Int32.max
        guard Darwin.kill(dead, 0) == -1 && errno == ESRCH else { throw CocoaError(.featureUnsupported) }
        let records = (0..<count).map { index in
            PublicBoundaryRecord(pid: dead, launch: 1, window: UInt32(index + 1), bundle: "test.original",
                original: .init(width: 500, height: 300), applied: .init(width: 400, height: 300))
        }
        try JSONEncoder().encode(Fixture(format: 1, windows: records)).write(to: url)
        return url
    }

    @Test(arguments: [0, 1, 512, 513, 4096])
    func staleOwnersAreRetiredWithoutAXAndReopenCleanly(count: Int) async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try prepare(root, count: count)
        if count == 4096 { #expect(try Data(contentsOf: journal).count > 512 * 1024) }
        for _ in 0..<2 {
            let service = PublicBoundaryAvoidance(support: root)
            #expect(await service.finish(processes: [], visibleAreas: [], trusted: false))
            #expect(service.pendingRecoveryCount == 0 && !service.needsPermission)
            #expect(try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: journal)).windows.isEmpty)
        }
    }

    @Test func mixedJournalKeepsLiveOwnerAcrossRepeatedUntrustedQuits() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try prepare(root, count: 2)
        let prior = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: journal))
        let me = try OrdinaryProcessImage.read(getpid())
        let live = PublicBoundaryRecord(pid: me.pid, launch: me.launch, window: 41,
            bundle: "test.live", original: .init(width: 900, height: 640), applied: .init(width: 700, height: 640))
        let reused = PublicBoundaryRecord(pid: me.pid, launch: me.launch + 1, window: 42,
            bundle: "test.old", original: live.original, applied: live.applied)
        try JSONEncoder().encode(Fixture(format: 1, windows: prior.windows + [live, reused])).write(to: journal)
        let service = PublicBoundaryAvoidance(support: root)
        for _ in 0..<2 {
            #expect(await service.finish(processes: [], visibleAreas: [], trusted: false) == false)
            #expect(service.pendingRecoveryCount == 1 && service.needsPermission)
            let after = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: journal))
            #expect(after.windows == [live])
        }
    }

    @Test func noLiveInventoryDoesNotProveThatAWindowIsGone() {
        #expect(!PublicBoundaryProcessState.unknown.hasEnded(100))
        #expect(!PublicBoundaryProcessState.running(100).hasEnded(100))
        #expect(PublicBoundaryProcessState.running(101).hasEnded(100))
        #expect(PublicBoundaryProcessState.ended.hasEnded(100))
    }

    @Test func aCleanWorkerCanQuitAfterItsProfileMovesWithoutTouchingTheNewJournal() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try prepare(root, count: 0)
        let directory = journal.deletingLastPathComponent()
        let service = PublicBoundaryAvoidance(support: root)
        await service.refresh(processes: [], reservations: [], visibleAreas: [], trusted: false)
        try #require(FileManager.default.fileExists(atPath: directory.appendingPathComponent("owner.lock").path))
        try FileManager.default.moveItem(at: directory, to: root.appendingPathComponent("PreviousBoundary"))
        _ = try prepare(root, count: 2)
        let replacement = try Data(contentsOf: journal)
        #expect(await service.finish(processes: [], visibleAreas: [], trusted: false))
        #expect(try Data(contentsOf: journal) == replacement)
    }

    @Test func retryAfterFailureCannotOverwriteAReplacementProfilesJournal() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try prepare(root, count: 1)
        let directory = journal.deletingLastPathComponent()
        let original = root.appendingPathComponent("PreviousBoundary", isDirectory: true)
        let lock = directory.appendingPathComponent("owner.lock")
        try Data().write(to: lock)
        let service = PublicBoundaryAvoidance(support: root)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        // An outstanding retirement failed to persist, retaining the first
        // directory's lock and recovery obligation for the next attempt.
        #expect(await service.finish(processes: [], visibleAreas: [], trusted: false) == false)
        try #require(service.pendingRecoveryCount == 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try FileManager.default.moveItem(at: directory, to: original)
        _ = try prepare(root, count: 2)
        try Data().write(to: lock)
        let replacement = try Data(contentsOf: journal)
        #expect(await service.finish(processes: [], visibleAreas: [], trusted: false) == false)
        #expect(service.pendingRecoveryCount == 1)
        #expect(try Data(contentsOf: journal) == replacement)
        try FileManager.default.moveItem(at: directory, to: root.appendingPathComponent("OtherBoundary"))
        try FileManager.default.moveItem(at: original, to: directory)
        #expect(await service.finish(processes: [], visibleAreas: [], trusted: false))
        #expect(try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: journal)).windows.isEmpty)
    }

    @Test func anInterruptedFourStepRestoreSurvivesReopenAndPruningWhileIdentityIsUnavailable() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try prepare(root, count: 1)
        let old = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: journal))
        let me = try OrdinaryProcessImage.read(getpid())
        let applied = SurfaceRect(x: 300, y: 50, width: 700, height: 500)
        let original = SurfaceRect(x: 40, y: 110, width: 900, height: 700)
        var live = PublicBoundaryRecord(pid: me.pid, launch: me.launch, window: 101, bundle: "test.live",
                                        original: original, applied: applied)
        live.prepareRecovery(from: applied, to: original)
        try #require(live.pendingFrames.count == 4)
        try JSONEncoder().encode(Fixture(format: 1, windows: old.windows + [live])).write(to: journal)
        for _ in 0..<2 {
            let service = PublicBoundaryAvoidance(support: root)
            #expect(await service.finish(processes: [], visibleAreas: [], trusted: false) == false)
            #expect(service.pendingRecoveryCount == 1 && service.needsPermission)
            let saved = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: journal))
            #expect(saved.windows == [live])
            for frame in live.pendingFrames { #expect(saved.windows.first?.owns(frame) == true) }
        }
    }

    @Test(arguments: [false, true])
    func neverStartedWorkerDoesNotNeedToCreateALockToQuit(existingJournal: Bool) async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try prepare(root, count: 0)
        if !existingJournal { try FileManager.default.removeItem(at: journal) }
        let dir = journal.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
        let service = PublicBoundaryAvoidance(support: root)
        #expect(await service.finish(processes: [], visibleAreas: [], trusted: false))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("owner.lock").path))
    }

    @Test(arguments: [0, 1])
    func readOnlyDirectoryOnlyBlocksOutstandingWrites(count: Int) async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try prepare(root, count: count)
        let dir = journal.deletingLastPathComponent()
        let lock = dir.appendingPathComponent("owner.lock")
        try Data().write(to: lock)
        let service = PublicBoundaryAvoidance(support: root)
        let before = try Data(contentsOf: journal)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path) }
        let finished = await service.finish(processes: [], visibleAreas: [], trusted: false)
        #expect(finished == (count == 0))
        #expect(try Data(contentsOf: journal) == before)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        #expect(await service.finish(processes: [], visibleAreas: [], trusted: false))
        #expect(try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: journal)).windows.isEmpty)
    }

    @Test func aFreshProfileCanFinishWithNoRecoveryDirectoryOrAccessibilityGrant() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("PublicBoundary", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        let boundary = PublicBoundaryAvoidance(support: root)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: false))
        #expect(boundary.pendingRecoveryCount == 0 && !boundary.needsPermission)
        // No recovery obligation exists, so quitting must not create one.
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("recovery.json").path))
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: false))
    }

    @Test(arguments: [false, true])
    func firstPreferenceAndLegacyMigrationCreateTheirMissingDirectory(migrating: Bool) throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Nearpane", isDirectory: true)
        let directory = support.appendingPathComponent("PublicBoundary", isDirectory: true)
        let legacy = root.appendingPathComponent("WorkRect/management.json")
        let original = Data(#"{"mode":"paused"}"#.utf8)
        if migrating {
            try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try original.write(to: legacy)
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        let boundary = PublicBoundaryAvoidance(support: support)
        if !migrating { boundary.setEnabled(false) }
        #expect(!boundary.enabled && boundary.settingsIssue == nil)
        let saved = try #require(try JSONSerialization.jsonObject(with:
            Data(contentsOf: directory.appendingPathComponent("preferences.json"))) as? [String: Any])
        #expect(saved["enabled"] as? Bool == false)
        if migrating {
            #expect(saved["migratedFrom"] as? String == "WorkRect/management.json")
            #expect(try Data(contentsOf: legacy) == original)
        }
    }

    @Test(arguments: [false, true])
    func aRealRecoveryDirectoryOrJournalLinkRemainsRejected(linkDirectory: Bool) async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let original = Data(#"{"format":1,"windows":[]}"#.utf8)
        let target = outside.appendingPathComponent("recovery.json")
        try original.write(to: target)
        let directory = root.appendingPathComponent("PublicBoundary", isDirectory: true)
        let link: URL
        if linkDirectory {
            link = directory
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        } else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            link = directory.appendingPathComponent("recovery.json")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        }
        let boundary = PublicBoundaryAvoidance(support: root)
        if linkDirectory {
            boundary.setEnabled(false)
            #expect(boundary.enabled && boundary.settingsIssue != nil)
        }
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: false) == false)
        #expect(boundary.status.contains("恢复记录"))
        #expect(try Data(contentsOf: target) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path) == ["recovery.json"])
        #expect(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
    }
}
