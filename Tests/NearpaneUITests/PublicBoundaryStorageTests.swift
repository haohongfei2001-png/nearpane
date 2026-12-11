import Darwin
import Foundation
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

    @Test func aFreshProfileCanFinishWithNoRecoveryDirectoryOrAccessibilityGrant() async throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("PublicBoundary", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        let boundary = PublicBoundaryAvoidance(support: root)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: false))
        #expect(boundary.pendingRecoveryCount == 0 && !boundary.needsPermission)
        let saved = try #require(try JSONSerialization.jsonObject(with:
            Data(contentsOf: directory.appendingPathComponent("recovery.json"))) as? [String: Any])
        #expect(saved["format"] as? Int == 1)
        #expect((saved["windows"] as? [Any])?.isEmpty == true)
        #expect(await boundary.finish(processes: [], visibleAreas: [], trusted: false))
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
