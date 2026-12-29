import Foundation
import SQLite3
import Testing
@testable import NearpaneHost
@testable import NearpaneUI

struct ArchiveScopeTests {
    @MainActor @Test(arguments: [false, true])
    func limitedCopiesProjectOnlyReplayedWriting(recovering: Bool) async throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let live = base.appendingPathComponent("live/Nearpane")
        let book = SidebarNotebook(directory: live)
        let day = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        try #require(book.updateContinuousText("前日", at: day, timeZone: zone))
        try #require(book.updateContinuousText("前日次日", at: day.addingTimeInterval(86_400), timeZone: zone))
        let task = try #require(book.appendTaskBlock(body: "待办"))
        try #require(await book.finishSaving())
        var contents = book.contents
        contents.calculation = "private-calculation"
        contents.words = [.init(source: "private-word", translation: "译文", language: "中文")]
        let bytes = try JSONEncoder().encode(contents)
        let primary = live.appendingPathComponent("sidebar-notebook.json")
        try bytes.write(to: primary)
        try bytes.write(to: live.appendingPathComponent("sidebar-notebook.recovery.json"))
        for name in ["sidebar-notebook.unreadable-old.json", "sidebar-notebook.other.json"] {
            try Data("private-unrelated".utf8).write(to: live.appendingPathComponent(name))
        }
        let record = try #require(book.record(task))
        let entry = NotebookJournalEntry(blockID: task,
            change: .init(range: NSRange(location: 2, length: 0), replacement: "续"),
            previousUpdatedAt: record.updatedAt, previousLength: 2,
            updatedAt: record.updatedAt.addingTimeInterval(10))
        let journal = live.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let raw = try JSONEncoder().encode(entry)
        try raw.write(to: journal)
        let archive = PersonalArchive(root: live)
        let transfer: PersonalArchive.Transfer
        if recovering {
            let full = try archive.backup(to: base)
            transfer = try archive.recoverResult(archive.preview(full, to: base, writingOnly: true))
        } else {
            transfer = try archive.backupResult(to: base, writingOnly: true)
        }
        let directory = transfer.folder.appendingPathComponent("Nearpane")
        #expect(try fm.contentsOfDirectory(atPath: directory.path) == ["sidebar-notebook.json"])
        let exported = try Data(contentsOf: directory.appendingPathComponent("sidebar-notebook.json"))
        #expect(!String(decoding: exported, as: UTF8.self).contains("private-"))
        let writing = try archive.verifiedWriting(in: transfer) { try RecoveredWriting(directory: $0) }
        #expect(writing.source.words.isEmpty && writing.source.calculation.isEmpty)
        #expect(writing.source.writingSession == nil)
        let recipient = SidebarNotebook(directory: base.appendingPathComponent("new/Nearpane"))
        let plan = try await recipient.reviewWriting(writing)
        #expect(plan.notes == 2 && plan.tasks == 1)
        try await recipient.addWriting(plan)
        #expect(recipient.continuousText == "前日次日")
        #expect(recipient.record(task)?.body == "待办续")
        #expect(try Data(contentsOf: primary) == bytes)
        #expect(try Data(contentsOf: journal) == raw)
    }

    @MainActor @Test func limitedCopiesOnlyRequireRoomForTheProjectedSnapshot() throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let live = base.appendingPathComponent("live/Nearpane")
        let book = SidebarNotebook(directory: live)
        try #require(book.updateContinuousText("小段文字") && book.retrySave())
        var contents = book.contents
        contents.calculation = String(repeating: "1", count: 200_000)
        try JSONEncoder().encode(contents).write(to: live.appendingPathComponent("sidebar-notebook.json"))
        let full = try PersonalArchive(root: live).backup(to: base)
        let archive = PersonalArchive(root: live) { _ in 64 * 1024 * 1024 + 32 * 1024 }
        #expect(throws: PersonalArchive.Failure.lowSpace) { try archive.backup(to: base) }
        _ = try archive.backup(to: base, writingOnly: true)
        _ = try archive.recover(archive.preview(full, to: base, writingOnly: true))
        let noRoom = PersonalArchive(root: live) { _ in 64 * 1024 * 1024 + 1 }
        #expect(throws: PersonalArchive.Failure.lowSpace) { try noRoom.backup(to: base, writingOnly: true) }
    }

    @MainActor @Test(arguments: ["unreadable", "partial", "newer"])
    func fullBackupKeepsOriginalsAndReportsUnusableWriting(_ damage: String) throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let live = base.appendingPathComponent("live/Nearpane")
        let book = SidebarNotebook(directory: live)
        try #require(book.updateContinuousText("可读原件") && book.retrySave())
        let primary = live.appendingPathComponent("sidebar-notebook.json")
        let mirror = try Data(contentsOf: live.appendingPathComponent("sidebar-notebook.recovery.json"))
        switch damage {
        case "partial": try Data("{".utf8).write(to: live.appendingPathComponent("sidebar-notebook.journal-v2.jsonl"))
        case "newer": try Data(#"{"schemaVersion":999}"#.utf8).write(to: primary)
        default: try Data("damaged".utf8).write(to: primary)
        }
        let bytes = try Data(contentsOf: primary)
        let archive = PersonalArchive(root: live)
        let backup = try archive.backupResult(to: base)
        #expect(backup.notices.health?.rawValue == damage)
        let preview = try archive.preview(backup.folder, to: base)
        #expect(preview.notices.writingNotice != nil)
        let copy = try archive.recoverResult(preview)
        #expect(copy.notices.health?.rawValue == damage)
        #expect(try Data(contentsOf: copy.folder.appendingPathComponent("Nearpane/sidebar-notebook.json")) == bytes)
        #expect(try Data(contentsOf: copy.folder.appendingPathComponent("Nearpane/sidebar-notebook.recovery.json")) == mirror)
        #expect(throws: (any Error).self) { try archive.backup(to: base, writingOnly: true) }
        #expect(try Data(contentsOf: primary) == bytes)
    }

    @Test(arguments: [false, true])
    func pendingCapturesAreDisclosedButNeverCopied(indexed: Bool) throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("live/Riftlet")
        let media = root.appendingPathComponent("media")
        let captures = root.appendingPathComponent("captures")
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        try fm.createDirectory(at: captures, withIntermediateDirectories: false)
        let image = Data("image".utf8)
        try image.write(to: captures.appendingPathComponent("private.png"))
        let archive = PersonalArchive(root: base.appendingPathComponent("live/Nearpane"))
        #expect(throws: PersonalArchive.Failure.pendingOnly) { try archive.backup(to: base) }
        if indexed {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            try #require(sqlite3_open(root.appendingPathComponent("queue.sqlite").path, &db) == SQLITE_OK)
            try #require(sqlite3_exec(db, "CREATE TABLE assets(id TEXT)", nil, nil, nil) == SQLITE_OK)
        }
        try Data("other".utf8).write(to: media.appendingPathComponent("other.png"))
        #expect(try archive.report().captureNotice?.contains("Riftlet/captures") == true)
        let full = try archive.backupResult(to: base)
        #expect(full.notices.omittedCaptures == 1)
        let preview = try archive.preview(full.folder, to: base)
        #expect(preview.notices.omittedCaptures == 1)
        let copy = try archive.recoverResult(preview)
        #expect(copy.notices.omittedCaptures == 1)
        for directory in [full.folder, copy.folder] {
            #expect(!fm.fileExists(atPath: directory.appendingPathComponent("Riftlet/captures").path))
            let index = try Data(contentsOf: directory.appendingPathComponent("Nearpane-Backup.json"))
            #expect(!String(decoding: index, as: UTF8.self).contains("private.png"))
        }
        try image.write(to: media.appendingPathComponent("renamed.png"))
        #expect(try archive.report().captureNotice == nil)
        #expect(try archive.backupResult(to: base).notices.captureNotice == nil)
    }

    @MainActor @Test(arguments: [false, true])
    func repeatedRecoveryPreservesLegacyCreationDate(writingOnly: Bool) throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let live = base.appendingPathComponent("live/Nearpane")
        let book = SidebarNotebook(directory: live)
        try #require(book.updateContinuousText("旧记录") && book.retrySave())
        let archive = PersonalArchive(root: live)
        var copy = try archive.backup(to: base)
        let manifest = copy.appendingPathComponent("Nearpane-Backup.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        let old = Date(timeIntervalSinceReferenceDate: 633_830_400)
        json["created"] = old.timeIntervalSinceReferenceDate
        json.removeValue(forKey: "writingHealth")
        try JSONSerialization.data(withJSONObject: json).write(to: manifest)
        for generation in 0..<3 {
            let preview = try archive.preview(copy, to: base, writingOnly: writingOnly)
            #expect(preview.created == old)
            #expect((preview.recovered == nil) == (generation == 0))
            if let recovered = preview.recovered { #expect(recovered > old) }
            copy = try archive.recover(preview)
        }
    }

#if DEBUG
    @MainActor @Test(arguments: ["missing", "beforeReview", "beforeConfirm"])
    func refreshedStatisticsRetainTheCopyAndRecheckItBeforeAdding(_ swap: String) async throws {
        let fm = FileManager.default, base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let old = base.appendingPathComponent("old/Nearpane")
        let live = base.appendingPathComponent("live/Nearpane")
        let book = SidebarNotebook(directory: old)
        try #require(book.updateContinuousText("旧稿") && book.retrySave())
        let source = try PersonalArchive(root: old).backup(to: base)
        let modules = EmbeddedModules(support: live, testSession: base)
        try #require(modules.notebook.updateContinuousText("本机"))
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.configure(root: live) { true }
        panel.writingModules = modules
        panel.testPicker = { destination, finish in finish(destination ? base : source) }
        func drain() async throws {
            for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
            try #require(!panel.busy)
        }
        panel.recover()
        try await drain()
        panel.confirmRecovery()
        try await drain()
        let copy = try #require(panel.recoveredWriting)
        panel.refresh()
        panel.leavePage()
        #expect(panel.recoveredWriting == copy)
        #if canImport(NearpaneVoice)
        panel.selectSpeech(audio: false)
        try await drain()
        panel.selectSpeech(audio: nil)
        #expect(panel.recoveredWriting == copy)
        #endif
        panel.refresh()
        try await drain()
        #expect(panel.recoveredWriting == copy)
        let link = live.appendingPathComponent("host-configuration.json")
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        panel.refresh()
        try await drain()
        #expect(panel.canBackupWritingOnly && panel.recoveredWriting == copy)
        try fm.removeItem(at: link)
        func replaceCopy() throws {
            try fm.moveItem(at: copy, to: base.appendingPathComponent("moved"))
            guard swap != "missing" else { return }
            // Another complete, internally valid transfer now occupies the
            // same path. Neither the new bytes nor the stale plan may enter.
            try #require(book.updateContinuousText("别的副本") && book.retrySave())
            let archive = PersonalArchive(root: old)
            let replacement = try archive.recover(archive.backup(to: base), to: base)
            try fm.moveItem(at: replacement, to: copy)
        }
        if swap == "beforeReview" { try replaceCopy() }
        panel.reviewRecoveredWriting()
        try await drain()
        if swap == "beforeReview" {
            #expect(panel.writingPlan == nil)
        } else {
            try #require(panel.writingPlan?.canAdd == true)
            try replaceCopy()
            panel.confirmWriting()
            try await drain()
        }
        if swap != "missing" {
            #expect(panel.transferMessage == PersonalArchive.Failure.writingChanged.localizedDescription)
        }
        #expect(modules.notebook.continuousText == "本机")
        #expect(SidebarNotebook(directory: live).continuousText == "本机")
        panel.recover()
        try await drain()
        panel.confirmRecovery()
        try await drain()
        let second = try #require(panel.recoveredWriting)
        #expect(second != copy)
        panel.reviewRecoveredWriting()
        try await drain()
        panel.confirmWriting()
        try await drain()
        #expect(modules.notebook.continuousText == "旧稿\n本机")
    }
#endif
}
