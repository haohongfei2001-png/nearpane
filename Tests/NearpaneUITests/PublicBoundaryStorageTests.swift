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

    @Test(arguments: [false, true])
    func blockedPreferenceInputCannotHoldLaunchOrOptInToWindowChanges(legacy: Bool) async throws {
        let root = try temporaryRoot(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let support = root.appendingPathComponent("Nearpane")
        let file = root.appendingPathComponent(legacy ? "WorkRect/management.json" : "Nearpane/PublicBoundary/preferences.json")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(mkfifo(file.path, 0o600) == 0)
        let fd = open(file.path, O_RDWR | O_NONBLOCK)
        try #require(fd >= 0)
        let closed = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(750)) {
            Darwin.close(fd)
            closed.signal()
        }
        let service = PublicBoundaryAvoidance(support: support)
        func waitingForWriter() -> Bool { closed.wait(timeout: .now()) == .success }
        #expect(!waitingForWriter())
        #expect(!service.enabled && service.settingsIssue != nil)
        service.refreshPermissions()
        #expect(!service.needsPermission)
        #expect(await service.finish())
        var info = stat()
        #expect(lstat(file.path, &info) == 0 && info.st_mode & S_IFMT == S_IFIFO)
    }

    @Test(arguments: [false, true])
    func missingPreferenceBehindRedirectedDirectoryCannotOptIn(legacy: Bool) async throws {
        let root = try temporaryRoot(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let support = root.appendingPathComponent("Nearpane")
        let folder = root.appendingPathComponent(legacy ? "WorkRect" : "Nearpane/PublicBoundary")
        try fm.createDirectory(at: support, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: folder, withDestinationURL: root.appendingPathComponent("offline"))
        let service = PublicBoundaryAvoidance(support: support)
        #expect(!service.enabled && service.settingsIssue != nil)
        #expect(!service.needsPermission)
        #expect(await service.finish())
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("offline").path))
    }

    @Test(arguments: ["bad", "future", "link", "dangling", "hard", "oversize"])
    func unavailablePreferenceNeverFallsBackToAnOldEnabledChoice(kind: String) async throws {
        let root = try temporaryRoot(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let support = root.appendingPathComponent("Nearpane")
        let file = support.appendingPathComponent("PublicBoundary/preferences.json")
        let legacy = root.appendingPathComponent("WorkRect/management.json")
        for url in [file, legacy] {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let prior = Data(#"{"mode":"active"}"#.utf8)
        try prior.write(to: legacy)
        let other = root.appendingPathComponent("other.json")
        let valid = Data(#"{"format":1,"enabled":true}"#.utf8)
        try valid.write(to: other)
        switch kind {
        case "link", "dangling":
            try fm.createSymbolicLink(at: file, withDestinationURL: kind == "link" ? other : root.appendingPathComponent("missing"))
        case "hard": try fm.linkItem(at: other, to: file)
        case "future": try Data(#"{"format":2,"enabled":false}"#.utf8).write(to: file)
        case "oversize": try Data(repeating: 32, count: 4097).write(to: file)
        default: try Data("{".utf8).write(to: file)
        }
        var initial = stat(), current = stat()
        try #require(lstat(file.path, &initial) == 0)
        let service = PublicBoundaryAvoidance(support: support)
        #expect(!service.enabled && service.settingsIssue != nil)
        service.setUserPaused(true)
        service.setUserPaused(false)
        #expect(!service.enabled && !service.needsPermission)
        #expect(lstat(file.path, &current) == 0 && current.st_ino == initial.st_ino)
        if kind == "bad" {
            service.setEnabled(true)
            #expect(service.enabled && service.settingsIssue == nil)
            let names = try fm.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
            let backup = try #require(names.first { $0.hasPrefix("preferences-recovery-") })
            #expect(try Data(contentsOf: file.deletingLastPathComponent().appendingPathComponent(backup)) == Data("{".utf8))
        } else {
            service.setEnabled(true)
            #expect(!service.enabled && service.settingsIssue != nil)
            #expect(lstat(file.path, &current) == 0 && current.st_ino == initial.st_ino)
        }
        #expect(try Data(contentsOf: other) == valid)
        #expect(try Data(contentsOf: legacy) == prior)
        #expect(await service.finish())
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
    func legacyRecordsAreInertEvenOnReadOnlyStorage(count: Int) async throws {
        let root = try temporaryRoot()
        let journal = try prepare(root, count: count)
        let directory = journal.deletingLastPathComponent()
        let bytes = try Data(contentsOf: journal)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        for trusted in [true, false] {
            let service = PublicBoundaryAvoidance(support: root)
            await service.refresh(processes: [], reservations: [], visibleAreas: [], trusted: trusted)
            service.setUserPaused(true)
            #expect(await service.finish())
            #expect(try Data(contentsOf: journal) == bytes)
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["recovery.json"])
        }
    }

    @Test(arguments: [false, true])
    func unreadableOrLiveLegacyEntryCannotBlockExitOrDriveTheNextSession(corrupt: Bool) async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = try prepare(root, count: 0)
        let me = try OrdinaryProcessImage.read(getpid())
        let live = PublicBoundaryRecord(pid: me.pid, launch: me.launch, window: 99, bundle: "test.old-path",
            original: .init(width: 900, height: 640), applied: .init(width: 700, height: 640),
            pendingFrames: [.init(width: 820, height: 640)])
        let data = try corrupt ? Data("invalid".utf8) : JSONEncoder().encode(Fixture(format: 1, windows: [live]))
        try data.write(to: journal)
        for trusted in [false, true] {
            let service = PublicBoundaryAvoidance(support: root)
            await service.refresh(processes: [.init(pid: me.pid, bundle: live.bundle)], reservations: [], visibleAreas: [], trusted: trusted)
            service.setEnabled(false)
            #expect(await service.finish())
            #expect(service.managedCount == 0 && service.settingsIssue == nil)
            #expect(try Data(contentsOf: journal) == data)
        }
    }

    @Test func aFreshProfileCanFinishWithNoRecoveryDirectoryOrAccessibilityGrant() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("PublicBoundary", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        let boundary = PublicBoundaryAvoidance(support: root)
        #expect(await boundary.finish())
        #expect(boundary.managedCount == 0 && !boundary.needsPermission)
        // No recovery obligation exists, so quitting must not create one.
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("recovery.json").path))
        #expect(await boundary.finish())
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
    func legacyLinksAreNeverFollowedOrUsedToDenyExit(linkDirectory: Bool) async throws {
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
            // A redirected preferences directory cannot authorize window moves.
            #expect(!boundary.enabled && boundary.settingsIssue != nil)
            boundary.setEnabled(true)
            #expect(!boundary.enabled && boundary.settingsIssue != nil)
            boundary.setEnabled(false)
            #expect(!boundary.enabled && boundary.settingsIssue != nil)
        } else {
            // An unrelated retired journal alone must not change fresh defaults.
            #expect(boundary.enabled && boundary.settingsIssue == nil)
        }
        #expect(await boundary.finish())
        #expect(!boundary.status.contains("恢复记录"))
        #expect(try Data(contentsOf: target) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path) == ["recovery.json"])
        #expect(try link.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
    }
}
