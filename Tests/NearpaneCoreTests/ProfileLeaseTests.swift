import Foundation
import Darwin
import Testing
@testable import NearpaneCore

struct ProfileLeaseTests {
    private func fixture(publicRelease: Bool = false) throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let generation = root.appendingPathComponent("generations/" + UUID().uuidString.lowercased())
        for leaf in ["Nearpane/Voice/Saytile.sqlite", "Nearpane/Voice/.writer-lock", "Nearpane/host-configuration.json",
                     "Riftlet/instance.lock", "Riftlet/queue.sqlite", "profile.version"] {
            if publicRelease && ["Nearpane/Voice/Saytile.sqlite", "Nearpane/Voice/.writer-lock", "Riftlet/queue.sqlite"].contains(leaf) { continue }
            let file = generation.appendingPathComponent(leaf)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = leaf == "profile.version" ? ProfileLease.marker
                : (leaf == "Nearpane/host-configuration.json" ? try JSONEncoder().encode(HostConfiguration()) : Data())
            try data.write(to: file)
        }
        try index(root, generation.lastPathComponent)
        return (root, generation)
    }

    private func index(_ root: URL, _ active: String, format: Int = 1) throws {
        let obj: [String: Any] = ["format": format, "active": active, "previous": NSNull(), "imports": [String: String]()]
        try JSONSerialization.data(withJSONObject: obj).write(to: root.appendingPathComponent("profile-index.json"), options: .atomic)
    }

    @Test func firstRunCreatesMissingApplicationSupportParentAndLeavesExistingDataIntact() throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: home) }
        let parent = home.appendingPathComponent("Library/Application Support")
        #expect(!fm.fileExists(atPath: parent.path))
        try ProfileLease.ensureProfileParent(parent)
        var isDirectory: ObjCBool = false
        #expect(fm.fileExists(atPath: parent.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
        let marker = parent.appendingPathComponent("existing-data")
        let data = Data("preserved".utf8)
        try data.write(to: marker)
        try ProfileLease.ensureProfileParent(parent)
        #expect(try Data(contentsOf: marker) == data)
        #expect(throws: (any Error).self) { try ProfileLease.ensureProfileParent(marker) }
        let redirected = home.appendingPathComponent("redirected")
        try fm.createSymbolicLink(at: redirected, withDestinationURL: parent)
        #expect(throws: (any Error).self) { try ProfileLease.ensureProfileParent(redirected) }
    }

    @Test func anotherHostCanOpenOnlyAfterTheFirstLeaseEnds() throws {
        let (root, generation) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let first = try ProfileLease(root: root)
            let opened = try first.activeGeneration()
            withExtendedLifetime(first) {
                #expect(opened.path == generation.path)
                #expect(throws: (any Error).self) { try ProfileLease(root: root) }
            }
        }
        let second = try ProfileLease(root: root)
        #expect(try second.activeGeneration().path == generation.path)
    }

    @Test func invalidLockIsDistinctFromAnotherRunningHost() throws {
        let (root, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let lock = root.appendingPathComponent("writer.lock")
        try #require(mkfifo(lock.path, 0o600) == 0)
        #expect(throws: CocoaError.self) { try ProfileLease(root: root) }
        try FileManager.default.removeItem(at: lock)
        let owner = try ProfileLease(root: root)
        withExtendedLifetime(owner) {
            do {
                _ = try ProfileLease(root: root)
                Issue.record("Two hosts obtained a writer lease")
            } catch let error as NSError {
                #expect(error.domain == "Nearpane.Profile" && error.code == 1)
            }
        }
    }

    @Test func malformedProfileMetadataFailsClosedWithoutReplacingUserFiles() throws {
        let (root, generation) = try fixture(publicRelease: true)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let pointer = root.appendingPathComponent("profile-index.json")
        let config = generation.appendingPathComponent("Nearpane/host-configuration.json")
        let bad = Data("{truncated".utf8)
        try bad.write(to: config)
        let lease = try ProfileLease(root: root)
        let index = try Data(contentsOf: pointer)
        try fm.removeItem(at: pointer)
        try #require(mkfifo(pointer.path, 0o600) == 0)
        #expect(throws: CocoaError.self) { try lease.activeGeneration(publicRelease: true) }
        try fm.removeItem(at: pointer)
        for data in [bad, Data(repeating: 65, count: 1024 * 1024 + 1)] {
            try data.write(to: pointer)
            #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
            #expect(try Data(contentsOf: pointer) == data)
        }
        try index.write(to: pointer)
        let version = generation.appendingPathComponent("profile.version")
        try (ProfileLease.marker + Data([0])).write(to: version)
        #expect(throws: CocoaError.self) { try lease.activeGeneration(publicRelease: true) }
        try ProfileLease.marker.write(to: version)
        #expect(try lease.activeGeneration(publicRelease: true).path == generation.path)
        #expect(try Data(contentsOf: config) == bad)
    }

    @Test func drainedOwnerReleasesLockEvenWithInheritedDescriptionAwaitingExec() throws {
        let (root, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var first: ProfileLease? = try ProfileLease(root: root)
        let lock = root.appendingPathComponent("writer.lock")
        var identity = stat()
        #expect(stat(lock.path, &identity) == 0)
        let inherited = try withExtendedLifetime(first) {
            let fd = try #require((3..<getdtablesize()).first { descriptor in
                var current = stat()
                return fstat(descriptor, &current) == 0 && current.st_dev == identity.st_dev && current.st_ino == identity.st_ino
            })
            return fcntl(fd, F_DUPFD_CLOEXEC, 3)
        }
        try #require(inherited >= 0)
        defer { close(inherited) }
        #expect(throws: (any Error).self) { try ProfileLease(root: root) }
        first = nil
        let restarted = try ProfileLease(root: root)
        withExtendedLifetime(restarted) {
            #expect(throws: (any Error).self) { try ProfileLease(root: root) }
        }
    }

    @Test func unresolvedTransactionsUnknownFormatAndReplacedStoresRefuseOpen() throws {
        let (root, generation) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let lease = try ProfileLease(root: root)
        let pending = root.appendingPathComponent("transaction.json")
        try Data().write(to: pending)
        #expect(throws: (any Error).self) { try lease.activeGeneration() }
        try FileManager.default.removeItem(at: pending)
        try index(root, generation.lastPathComponent, format: 2)
        #expect(throws: (any Error).self) { try lease.activeGeneration() }
        try index(root, "../other")
        #expect(throws: (any Error).self) { try lease.activeGeneration() }
        try index(root, generation.lastPathComponent)
        let database = generation.appendingPathComponent("Riftlet/queue.sqlite")
        try FileManager.default.removeItem(at: database)
        #expect(throws: (any Error).self) { try lease.activeGeneration() }
        try FileManager.default.createSymbolicLink(at: database, withDestinationURL: generation.appendingPathComponent("profile.version"))
        #expect(throws: (any Error).self) { try lease.activeGeneration() }
    }

    @Test func publicFirstRunOpensAndReopensWithoutUnshippedOrUninstalledStores() throws {
        // This is the file set produced by CandidateProfile.seed for the signed
        // public preset: host configuration, marker and Riftlet instance lock.
        let (root, generation) = try fixture(publicRelease: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let first = try ProfileLease(root: root)
            #expect(try first.activeGeneration(publicRelease: true).path == generation.path)
            #expect(throws: (any Error).self) { try first.activeGeneration(publicRelease: false) }
            #expect(throws: (any Error).self) { try ProfileLease(root: root) }
        }
        let reopened = try ProfileLease(root: root)
        #expect(try reopened.activeGeneration(publicRelease: true).path == generation.path)
        #expect(!FileManager.default.fileExists(atPath: generation.appendingPathComponent("Nearpane/Voice").path))
        #expect(!FileManager.default.fileExists(atPath: generation.appendingPathComponent("Riftlet/queue.sqlite").path))
    }

    @Test(arguments: ["Nearpane/Voice/Saytile.sqlite", "Nearpane/Voice/.writer-lock", "Riftlet/queue.sqlite"])
    func publicExistingOptionalFilesMustRemainRegularAndUnlinked(_ path: String) throws {
        let (root, generation) = try fixture(publicRelease: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let lease = try ProfileLease(root: root)
        let file = generation.appendingPathComponent(path), fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: file)
        #expect(try lease.activeGeneration(publicRelease: true).path == generation.path)
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: generation.appendingPathComponent("profile.version"))
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: generation.appendingPathComponent("absent"))
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
        try fm.removeItem(at: file)
        let other = root.appendingPathComponent("other-file")
        try Data().write(to: other)
        try fm.linkItem(at: other, to: file)
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
    }

    @Test(arguments: ["profile.version", "Nearpane/host-configuration.json", "Riftlet/instance.lock"])
    func publicFirstRunStillRequiresHostAndLibraryIdentity(_ path: String) throws {
        let (root, generation) = try fixture(publicRelease: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let lease = try ProfileLease(root: root)
        try FileManager.default.removeItem(at: generation.appendingPathComponent(path))
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
    }

    @Test(arguments: ["-wal", "-shm", "-journal"])
    func publicProfileLeavesIsolatedVoiceRecoveryFilesUntouched(_ suffix: String) throws {
        let (root, generation) = try fixture(publicRelease: true)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let lease = try ProfileLease(root: root)
        let voice = generation.appendingPathComponent("Nearpane/Voice")
        try fm.createDirectory(at: voice, withIntermediateDirectories: false)
        let file = voice.appendingPathComponent("Saytile.sqlite" + suffix)
        let bytes = Data("untouched legacy voice data".utf8)
        try bytes.write(to: file)
        #expect(try lease.activeGeneration(publicRelease: true).path == generation.path)
        #expect(try fm.contentsOfDirectory(atPath: voice.path) == [file.lastPathComponent])
        #expect(try Data(contentsOf: file) == bytes)
        let other = root.appendingPathComponent("shared")
        try fm.linkItem(at: file, to: other)
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: other)
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
        #expect(try Data(contentsOf: other) == bytes)
    }

    @Test func publicMissingStoreDoesNotHideLinkedAncestorsOrOrphanedJournal() throws {
        let (root, generation) = try fixture(publicRelease: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let lease = try ProfileLease(root: root), fm = FileManager.default
        let voice = generation.appendingPathComponent("Nearpane/Voice")
        let target = root.appendingPathComponent("absent-voice")
        try fm.createSymbolicLink(at: voice, withDestinationURL: target)
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
        try fm.removeItem(at: voice)
        for suffix in ["-wal", "-shm", "-journal"] {
            let companion = generation.appendingPathComponent("Riftlet/queue.sqlite" + suffix)
            try Data().write(to: companion)
            #expect(throws: (any Error).self) { try lease.activeGeneration(publicRelease: true) }
            try fm.removeItem(at: companion)
        }
        #expect(try lease.activeGeneration(publicRelease: true).path == generation.path)
    }
}
