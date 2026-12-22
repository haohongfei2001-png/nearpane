import Foundation
import SQLite3
import Testing
@testable import NearpaneHost

struct ArchiveTransferIntegrityTests {
    private func fixture(_ run: (URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let support = base.appendingPathComponent("source")
        let target = base.appendingPathComponent("destination")
        for dir in [support.appendingPathComponent("Riftlet/media"), target] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try run(support, target)
    }

    @Test func portableSettingsKeepChosenValuesWithoutRestoringMachineState() throws {
        try fixture { source, target in
            let fm = FileManager.default
            let archive = PersonalArchive(root: source.appendingPathComponent("Nearpane"))
            let settings = [
                "Nearpane/PublicBoundary/preferences.json": #"{"format":1,"enabled":false}"#,
                "Riftlet/tray-display-settings.json": #"{"version":1,"screenshotSeconds":300,"fileSeconds":null}"#,
                "Riftlet/capture-entry-settings.json": #"{"version":1,"defaultMode":"region","builtInScreenshotEnabled":false}"#
            ]
            let excluded = ["Nearpane/PublicBoundary/recovery.json", "Nearpane/Dot/session",
                            "Riftlet/nearpane-capture-source.json", "Riftlet/.private-capture-periods.json",
                            "Riftlet/instance.lock", "Nearpane/Usage/events", "Nearpane/Permissions/state"]
            for path in Array(settings.keys) + excluded {
                let url = source.appendingPathComponent(path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data((settings[path] ?? "local-only").utf8).write(to: url)
            }
            #expect(try archive.report().count(.settings) == 3)
            let backup = try archive.backup(to: target)
            let restored = try archive.recover(backup, to: target)
            for folder in [backup, restored] {
                for (path, original) in settings {
                    #expect(try Data(contentsOf: folder.appendingPathComponent(path)) == Data(original.utf8))
                }
                for path in excluded { #expect(!fm.fileExists(atPath: folder.appendingPathComponent(path).path)) }
            }
            let boundary = archive.root.appendingPathComponent("PublicBoundary")
            let saved = archive.root.appendingPathComponent("old")
            try fm.moveItem(at: boundary, to: saved)
            try fm.createSymbolicLink(at: boundary, withDestinationURL: saved)
            #expect(throws: PersonalArchive.Failure.unsafe) { try archive.backup(to: target) }
        }
    }

    @Test func largeCopyRechecksCapacityAndCleansStagingOnBackupAndRecovery() throws {
        try fixture { source, target in
            let fm = FileManager.default
            let root = source.appendingPathComponent("Nearpane")
            let files = (0..<1024).map { "Riftlet/media/截图-\($0).png" }
            for path in files { try Data(path.utf8).write(to: source.appendingPathComponent(path)) }
            let constrained = PersonalArchive(root: root) { destination in
                // Simulate a competing writer taking the free space after the first batch.
                let stage = try FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
                    .first { $0.lastPathComponent.hasPrefix(".nearpane-staging-") }
                guard let stage else { return Int64.max }
                let copied = try FileManager.default.contentsOfDirectory(atPath: stage.appendingPathComponent("Riftlet/media").path)
                #expect(copied.count == 128)
                return 0
            }
            #expect(throws: PersonalArchive.Failure.lowSpace) { try constrained.backup(to: target) }
            #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            let archive = PersonalArchive(root: root)
            let backup = try archive.backup(to: target)
            #expect(throws: PersonalArchive.Failure.lowSpace) { try constrained.recover(backup, to: target) }
            #expect(try fm.contentsOfDirectory(atPath: target.path) == [backup.lastPathComponent])
            let restored = try archive.recover(backup, to: target)
            for path in files {
                let expected = Data(path.utf8)
                #expect(try Data(contentsOf: restored.appendingPathComponent(path)) == expected)
                #expect(try Data(contentsOf: source.appendingPathComponent(path)) == expected)
            }
        }
    }

    @Test func commitAfterIndexCopyInvalidatesBackupEvenWhenOnlyWalChanges() throws {
        try fixture { source, target in
            let path = source.appendingPathComponent("Riftlet/queue.sqlite").path
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            try #require(sqlite3_open(path, &db) == SQLITE_OK)
            let sql = "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE assets(name);"
            try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            let original = try Data(contentsOf: URL(fileURLWithPath: path))
            let root = source.appendingPathComponent("Nearpane")
            let archive = PersonalArchive(root: root) { destination in
                if try !FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty {
                    var writer: OpaquePointer?
                    defer { sqlite3_close(writer) }
                    try #require(sqlite3_open(path, &writer) == SQLITE_OK)
                    try #require(sqlite3_exec(writer, "INSERT INTO assets VALUES('late')", nil, nil, nil) == SQLITE_OK)
                }
                return Int64.max
            }
            #expect(throws: PersonalArchive.Failure.changed) { try archive.backup(to: target) }
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == original)
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
            let backup = try PersonalArchive(root: root).backup(to: target)
            #expect(!FileManager.default.fileExists(atPath: backup.appendingPathComponent("Riftlet/queue.sqlite-wal").path))
        }
    }
}
