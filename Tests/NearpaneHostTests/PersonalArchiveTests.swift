import Foundation
import SQLite3
import Testing
@testable import NearpaneHost

struct PersonalArchiveTests {
    @MainActor @Test func refreshIsReadOnlyEvenBeforeTheWorkerFinishes() throws {
        try fixture { _, archive in
            let panel = NearpaneDataPanel()
            panel.configure(root: archive.root, prepare: { false })
            panel.refresh()
            #expect(panel.busy)
            #expect(!panel.isTransferring)
            panel.leavePage()
            #expect(!panel.busy)
            panel.refresh()
            #expect(panel.busy)
            panel.concealForPresentation()
            #expect(!panel.busy && !panel.isTransferring)
            panel.hide()
        }
    }

    private func fixture(_ run: (URL, PersonalArchive) throws -> Void) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("support/Nearpane", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try run(base, PersonalArchive(root: root))
    }

    private func put(_ string: String, _ relative: String, in base: URL) throws {
        let url = base.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(string.utf8).write(to: url)
    }

    @Test func pausedHistoryCanBeDisabledWithoutTouchingExposedFiles() throws {
        try fixture { _, archive in
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            try archive.checkpoint { _ in "原件" }
            let fm = FileManager.default
            let path = archive.history.path
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
            #expect(!archive.historyEnabled)
            #expect(try archive.historyOptIn())
            try archive.setHistory(false)
            #expect(try !archive.historyOptIn())
            #expect(try fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o755)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
            let reopened = PersonalArchive(root: archive.root)
            #expect(!reopened.historyEnabled)
            try reopened.checkpoint(now: Date().addingTimeInterval(86400)) { _ in
                Issue.record("Disabled history read the notebook"); return "后续"
            }
            #expect(try fm.contentsOfDirectory(atPath: path).count == 1)
        }
    }

    @Test(arguments: [false, true])
    func unrelatedHistoryMarkerNeverOptsInOrGetsRemoved(hardLink: Bool) throws {
        try fixture { base, archive in
            let fm = FileManager.default
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            let now = Date()
            try archive.checkpoint(now: now.addingTimeInterval(-9 * 86400)) { _ in "要保留的原副本" }
            try archive.setHistory(false)
            let marker = archive.history.appendingPathComponent(".enabled-v1")
            let other = base.appendingPathComponent("other")
            let content = Data((hardLink ? "" : "手动保存的内容").utf8)
            if hardLink {
                try content.write(to: other)
                try fm.linkItem(at: other, to: marker)
            } else {
                try content.write(to: marker)
            }
            let before = try fm.contentsOfDirectory(atPath: archive.history.path).sorted()
            let reopened = PersonalArchive(root: archive.root)
            #expect(!reopened.historyEnabled)
            try reopened.checkpoint(now: now) { _ in
                Issue.record("An unrecognized marker must not allow reading notes")
                return "新正文"
            }
            #expect(throws: PersonalArchive.Failure.self) { try reopened.setHistory(true) }
            #expect(throws: PersonalArchive.Failure.self) { try reopened.setHistory(false) }
            #expect(try fm.contentsOfDirectory(atPath: archive.history.path).sorted() == before)
            #expect(try Data(contentsOf: marker) == content)
            try fm.removeItem(at: marker)
            try reopened.setHistory(true)
            #expect(reopened.historyEnabled)
            try reopened.setHistory(false)
            #expect(!reopened.historyEnabled)
        }
    }

    @Test func editedHistoryDoesNotReplaceOrSuppressVerifiedCopy() throws {
        try fixture { _, archive in
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            let now = Date(timeIntervalSince1970: 1_767_225_600)
            try archive.checkpoint(now: now) { _ in "原文" }
            func files() throws -> [URL] {
                try FileManager.default.contentsOfDirectory(at: archive.history,
                    includingPropertiesForKeys: nil).filter { $0.pathExtension == "txt" }
            }
            let edited = try #require(files().first)
            try Data("手改".utf8).write(to: edited)
            #expect(throws: CocoaError.self) { try archive.checkpoint(now: now) { _ in "原文" } }
            for day in [1, 7, 8, 10] {
                let reopened = PersonalArchive(root: archive.root)
                try reopened.checkpoint(now: now.addingTimeInterval(Double(day) * 86400)) { _ in "原文" }
                let texts = try files().map { try String(contentsOf: $0, encoding: .utf8) }
                #expect(texts.sorted() == ["原文", "手改"].sorted())
                #expect(try Data(contentsOf: edited) == Data("手改".utf8))
            }
        }
    }

    @Test func historyUsesUTCDaysAcrossLocalMidnightAndTimeZones() throws {
        try fixture { _, archive in
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            for (time, count) in [("2026-12-22T07:55:00+08:00", 1), ("2026-12-22T08:05:00+08:00", 2),
                                  ("2026-12-23T00:15:00+08:00", 2), ("2026-12-22T09:15:00-08:00", 2)] {
                try archive.checkpoint(now: Date(time, strategy: .iso8601)) { _ in time }
                let names = try FileManager.default.contentsOfDirectory(atPath: archive.history.path)
                    .filter { $0.hasSuffix(".txt") }.sorted()
                #expect(names.count == count)
                #expect(names.first?.hasPrefix("Nearpane-2026-12-21-") == true)
                if count == 2 { #expect(names.last?.hasPrefix("Nearpane-2026-12-22-") == true) }
            }
        }
    }

    @Test func copyAllOwnedFilesWithoutIncludingAccountsOrOverwritingLiveNotes() throws {
        try fixture { base, archive in
            let support = base.appendingPathComponent("support")
            let paths = ["Nearpane/sidebar-notebook.json", "Nearpane/sidebar-notebook.journal-v2.jsonl",
                         "Nearpane/Lyrics/Bindings/自选.lrc", "Nearpane/host-configuration.json",
                         "Riftlet/media/shot.png", "Riftlet/files/A/同名.pdf", "Riftlet/files/B/同名.pdf",
                         "Riftlet/files/.nearpane-record-A.json"]
            for path in paths { try put(path, path, in: support) }
            for path in ["Nearpane/Dot/session", "Nearpane/Usage/events", "Nearpane/Modules/Setup", "OtherApp/notes"] {
                try put("excluded", path, in: support)
            }
            let report = try archive.report()
            #expect(report.items.count == paths.count)
            #expect(report.count(.previous) == 3)
            #expect(report.bytes(.notes) == Int64(paths[0].utf8.count + paths[1].utf8.count))
            #expect(try archive.folder(.previous)?.lastPathComponent == "files")
            let backup = try archive.backup(to: base)
            #expect(!FileManager.default.fileExists(atPath: backup.appendingPathComponent("Nearpane/Dot").path))
            try put("changed", paths[0], in: support)
            let first = try archive.recover(backup, to: base)
            let second = try archive.recover(backup, to: base)
            #expect(first != second)
            for path in paths {
                #expect(try Data(contentsOf: first.appendingPathComponent(path)) == Data(path.utf8))
            }
            #expect(try Data(contentsOf: support.appendingPathComponent(paths[0])) == Data("changed".utf8))
        }
    }

    @Test func corruptionMissingFileAndRecursiveCopiesFailWithoutPartialPublication() throws {
        try fixture { base, archive in
            let name = "sidebar-notebook.json"
            try put("saved", name, in: archive.root)
            #expect(throws: PersonalArchive.Failure.recursive) { try archive.backup(to: archive.root) }
            let backup = try archive.backup(to: base)
            let expected = Set(try FileManager.default.contentsOfDirectory(atPath: base.path))
            try put("wrong", "Nearpane/" + name, in: backup)
            #expect(throws: PersonalArchive.Failure.invalid) { try archive.recover(backup, to: base) }
            try FileManager.default.removeItem(at: backup.appendingPathComponent("Nearpane/" + name))
            #expect(throws: (any Error).self) { try archive.recover(backup, to: base) }
            #expect(try Set(FileManager.default.contentsOfDirectory(atPath: base.path)) == expected)
        }
    }

    @Test func unavailableDiskAndSymlinkedRootsAreNeverTreatedAsSuccessfulCopies() throws {
        #expect(throws: PersonalArchive.Failure.lowSpace) {
            try PersonalArchive.checkSpace(required: 1_024, available: 1_023)
        }
        try fixture { base, archive in
            let fm = FileManager.default
            try fm.createSymbolicLink(at: base.appendingPathComponent("support/Riftlet"), withDestinationURL: base)
            #expect(throws: PersonalArchive.Failure.unsafe) { try archive.report() }
            try fm.removeItem(at: base.appendingPathComponent("support/Riftlet"))
            try fm.createSymbolicLink(at: archive.root.appendingPathComponent("sidebar-notebook.json"),
                                      withDestinationURL: base.appendingPathComponent("missing"))
            #expect(throws: PersonalArchive.Failure.unsafe) { try archive.backup(to: base) }
        }
    }

    @Test func screenshotIndexIncludesCommittedWalWithoutCopyingSidecars() throws {
        try fixture { base, archive in
            try put("picture", "support/Riftlet/media/a.png", in: base)
            let path = "Riftlet/queue.sqlite"
            let input = base.appendingPathComponent("support/" + path)
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            try #require(sqlite3_open(input.path, &db) == SQLITE_OK)
            let sql = "PRAGMA journal_mode=WAL; CREATE TABLE assets(name); INSERT INTO assets VALUES('a.png');"
            try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            let backup = try archive.backup(to: base)
            let copy = try archive.recover(backup, to: base)
            let output = copy.appendingPathComponent(path)
            #expect(!FileManager.default.fileExists(atPath: output.path + "-wal"))
            var reader: OpaquePointer?, query: OpaquePointer?
            defer { sqlite3_finalize(query); sqlite3_close(reader) }
            try #require(sqlite3_open_v2(output.path, &reader, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
            try #require(sqlite3_prepare_v2(reader, "SELECT count(*) FROM assets", -1, &query, nil) == SQLITE_OK)
            try #require(sqlite3_step(query) == SQLITE_ROW)
            #expect(sqlite3_column_int(query, 0) == 1)
        }
    }

    @Test func privateHistoryDefaultsOffKeepsThreeDaysSkipsDuplicatesAndCleansOnlyGeneratedCopies() throws {
        try fixture { _, archive in
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            #expect(!archive.historyEnabled)
            try archive.checkpoint { _ in Issue.record("Opt-out cannot read text"); return "" }
            try archive.setHistory(true)
            #expect(archive.historyEnabled)
            let now = Date(timeIntervalSince1970: 1_767_225_600)
            let fm = FileManager.default
            func entries() throws -> [String] {
                try fm.contentsOfDirectory(atPath: archive.history.path).filter { $0.hasSuffix(".txt") }.sorted()
            }
            for i in 0...4 {
                let day = now.addingTimeInterval(TimeInterval(i * 86400))
                try archive.checkpoint(now: day) { _ in "第 \(i) 天" }
                try archive.checkpoint(now: day) { _ in Issue.record("Same day must not reread notes"); return "" }
            }
            #expect(try entries().count == 3)
            try archive.checkpoint(now: now.addingTimeInterval(5 * 86400)) { _ in "第 4 天" }
            let names = try entries()
            #expect(names.count == 3)
            let edited = try #require(names.first)
            try put("改过的内容", edited, in: archive.history)
            try put("保留", "keep.txt", in: archive.history)
            try archive.checkpoint(now: now.addingTimeInterval(14 * 86400)) { _ in "下一周" }
            #expect(try entries().count == 3)
            try archive.setHistory(false)
            #expect(!archive.historyEnabled && archive.hasHistoryFolder)
            #expect(try entries().count == 3)
            try archive.clearHistory()
            #expect(try Set(entries()) == Set([edited, "keep.txt"]))
        }
    }
}
