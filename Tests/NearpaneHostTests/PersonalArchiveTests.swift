import Foundation
import SQLite3
import Testing
#if canImport(SaytileKit)
import NearpaneUI
import SaytileKit
#endif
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

#if canImport(SaytileKit)
    @MainActor @Test func storagePanelExportsOnlyExplicitSpeechOnceWithoutStartingCapture() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("support/Nearpane")
        try put("{}", "host-configuration.json", in: root)
        let voice = root.appendingPathComponent("Voice")
        let modules = EmbeddedModules(support: root, testSession: base)
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.writingModules = modules
        panel.configure(root: root) { true }
        panel.testDestination = base
        func complete() async throws {
            for _ in 0..<600 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
            try #require(!panel.busy)
        }
        panel.selectSpeech(audio: true)
        try await complete()
        #expect(panel.voicePlan == nil && !fm.fileExists(atPath: voice.path))
        let seed = try SaytileStore(directory: voice)
        let record = try await seed.createRecording()
        let ticket = try await seed.beginRecognition(recordingID: record.id)
        _ = try await seed.applyRecognition(ticket: ticket, text: "只带走已保存的内容", isFinal: true)
        try await seed.finishRecording(id: record.id)
        try await seed.saveDraft(recordingID: record.id, text: "不带走")
        try await seed.close()
        panel.selectSpeech(audio: true)
        try await complete()
        try #require(panel.voicePlan?.summary.contains("原音缺失") == true)
        panel.leavePage()
        #expect(panel.voicePlan == nil)
        panel.selectSpeech(audio: false)
        try await complete()
        try #require(panel.voicePlan?.includeAudio == false)
        panel.backup()
        try await complete()
        #expect(panel.voicePlan == nil && panel.transferMessage.contains("不含原音"))
        #expect(!modules.voice.active && !modules.voice.isListening)
        let first = try #require(fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("Nearpane Backup ") })
        let restored = try PersonalArchive(root: root).recover(first, to: base)
        let directory = restored.appendingPathComponent("VoiceExport")
        let entry = try #require(fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let body = try String(contentsOf: entry.appendingPathComponent("语音转写.txt"), encoding: .utf8)
        #expect(body.contains("只带走已保存的内容") && !body.contains("不带走"))
        panel.backup()
        try await complete()
        let second = try #require(fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("Nearpane Backup ") && $0.path != first.path })
        #expect(!fm.fileExists(atPath: second.appendingPathComponent("VoiceExport").path))
        let check = try SaytileStore(directory: voice)
        #expect(try await check.loadDraft(recordingID: record.id) == "不带走")
        try await check.close()
        await modules.finishStopping()
    }
#endif

    @Test func cancellationAfterSpeechFolderReplacementNeverRemovesItsNewOwner() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("support/Nearpane")
        try put("private", "Voice/Saytile.sqlite", in: root)
        let target = base.appendingPathComponent("copies")
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        let moved = target.appendingPathComponent("moved")
        await #expect(throws: PersonalArchive.Failure.incomplete) {
            _ = try await PersonalArchive(root: root).backup(to: target, voiceBytes: 1) { speech in
                let fm = FileManager.default
                let original = speech.deletingLastPathComponent()
                try Data([1]).write(to: speech.appendingPathComponent("part"))
                try fm.moveItem(at: original, to: moved)
                try fm.createDirectory(at: original, withIntermediateDirectories: false)
                try Data([2]).write(to: original.appendingPathComponent("keep"))
                throw CancellationError()
            }
        }
        let folders = try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
        try #require(folders.count == 2)
        let other = try #require(folders.first { $0.lastPathComponent.hasPrefix("Nearpane Incomplete ") })
        #expect(try Data(contentsOf: other.appendingPathComponent("keep")) == Data([2]))
        #expect(try Data(contentsOf: moved.appendingPathComponent("VoiceExport/part")) == Data([1]))
    }

    @Test(arguments: ["text", "wave", "bad", "link", "stop", "space", "edit"])
    func speechSupplementHasItsOwnVerifiedNamespace(_ scenario: String) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("support/Nearpane")
        try put("saved", "host-configuration.json", in: root)
        try put("private", "Voice/Saytile.sqlite", in: root)
        let archive = PersonalArchive(root: root)
        let destination = base.appendingPathComponent("copies")
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        let words = Data("段落与时间".utf8), wave = Data(repeating: 7, count: 512)
        let size = words.count + (scenario == "text" ? 0 : wave.count)
        let final: URL
        do {
            final = try await archive.backup(to: destination, voiceBytes: Int64(size)) { stage in
                let fm = FileManager.default
                let d = stage.appendingPathComponent("17")
                try fm.createDirectory(at: d, withIntermediateDirectories: false)
                try words.write(to: d.appendingPathComponent("语音转写.txt"))
                let clip = d.appendingPathComponent("0001-001.wav")
                if scenario != "text" { try wave.write(to: clip) }
                switch scenario {
                case "bad": try wave.write(to: d.appendingPathComponent("private.sqlite"))
                case "link": try fm.createSymbolicLink(at: d.appendingPathComponent("0002-001.wav"), withDestinationURL: clip)
                case "stop": throw CancellationError()
                case "space": throw CocoaError(.fileWriteOutOfSpace)
                case "edit": try words.write(to: root.appendingPathComponent("host-configuration.json"))
                default: break
                }
            }
        } catch {
            #expect(!["text", "wave"].contains(scenario))
            #expect(try fm.contentsOfDirectory(atPath: destination.path).isEmpty)
            return
        }
        try #require(["text", "wave"].contains(scenario))
        // Browsing the portable folders in Finder must not invalidate the archive.
        try put("finder", "VoiceExport/.DS_Store", in: final)
        try put("finder", "VoiceExport/17/.DS_Store", in: final)
        let restore = try archive.recover(final, to: destination)
        #expect(!fm.fileExists(atPath: restore.appendingPathComponent("VoiceExport/.DS_Store").path))
        let relative = "VoiceExport/17/"
        for folder in [final, restore] {
            #expect(!fm.fileExists(atPath: folder.appendingPathComponent("Nearpane/Voice").path))
            #expect(try Data(contentsOf: folder.appendingPathComponent(relative + "语音转写.txt")) == words)
            let clip = folder.appendingPathComponent(relative + "0001-001.wav")
            if scenario == "wave" { #expect(try Data(contentsOf: clip) == wave) }
            else { #expect(!fm.fileExists(atPath: clip.path)) }
        }
        let damaged = final.appendingPathComponent(relative + (scenario == "wave" ? "0001-001.wav" : "语音转写.txt"))
        try Data("changed".utf8).write(to: damaged)
        #expect(throws: PersonalArchive.Failure.invalid) { _ = try archive.recover(final, to: destination) }
        #expect(try fm.contentsOfDirectory(atPath: destination.path).count == 2)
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

    @Test(arguments: ["Nearpane/host-configuration.json", "Nearpane/sidebar-notebook.json",
                      "Riftlet/media/photo.png", "Riftlet/queue.sqlite-wal"])
    func portableCopiesRejectFilesSharedWithExcludedData(_ path: String) throws {
        try fixture { base, archive in
            let fm = FileManager.default
            let support = base.appendingPathComponent("support")
            let other = support.appendingPathComponent("Nearpane/Dot/excluded")
            let linked = support.appendingPathComponent(path)
            try put("synthetic-session", "Nearpane/Dot/excluded", in: support)
            try put("owned", "Nearpane/Lyrics/song.lrc", in: support)
            try fm.createDirectory(at: linked.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.linkItem(at: other, to: linked)
            #expect(throws: PersonalArchive.Failure.unsafe) { try archive.backup(to: base) }
            #expect(try fm.contentsOfDirectory(atPath: base.path) == ["support"])
            try fm.removeItem(at: linked)
            let backup = try archive.backup(to: base)
            #expect(try Data(contentsOf: other) == Data("synthetic-session".utf8))
            #expect(!fm.fileExists(atPath: backup.appendingPathComponent(path).path))
            let copy = backup.appendingPathComponent("Nearpane/Lyrics/song.lrc")
            try fm.linkItem(at: copy, to: base.appendingPathComponent("shared"))
            #expect(throws: PersonalArchive.Failure.unsafe) { try archive.recover(backup, to: base) }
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

    @Test(arguments: ["healthy", "missing", "mismatch", "retired"])
    func backupAndRecoveryCompareLiveIndexAgainstStagedOriginals(state: String) throws {
        try fixture { base, archive in
            let first = UUID(), second = UUID()
            let root = base.appendingPathComponent("support/Riftlet")
            try put("image", "media/a.png", in: root)
            if state == "healthy" || state == "mismatch" {
                try put(state == "healthy" ? "image" : "other", "media/b.png", in: root)
            }
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            try #require(sqlite3_open(root.appendingPathComponent("queue.sqlite").path, &db) == SQLITE_OK)
            var sql = "PRAGMA journal_mode=WAL; CREATE TABLE assets(id,file_name,source_key,image_json); CREATE TABLE retired_media(asset_id);"
            for (id, name) in [(first, "a.png"), (second, "b.png")] {
                let image = #"{"id":"\#(id.uuidString)","fileName":"\#(name)","sourceKey":"\#(name)","byteCount":5,"sha256":"6105d6cc76af400325e94d588ce511be5bfdbb73b437dc51eca43917d7a43e3d"}"#
                sql += "INSERT INTO assets VALUES('\(id.uuidString)','\(name)','\(name)','\(image)');"
            }
            if state == "retired" { sql += "INSERT INTO retired_media VALUES('\(second.uuidString)');" }
            try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            let saved = try archive.backupResult(to: base)
            let preview = try archive.preview(saved.folder, to: base)
            let restored = try archive.recoverResult(preview)
            for check in [saved.notices, preview.notices, restored.notices] {
                #expect((check.mediaNotice != nil) == (state == "missing" || state == "mismatch"))
                if state == "missing" { #expect(check.media?.missing == [second]) }
                if state == "mismatch" { #expect(check.media?.changed == [second]) }
            }
            #expect(try Data(contentsOf: restored.folder.appendingPathComponent("Riftlet/media/a.png")) == Data("image".utf8))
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

    @Test func completedDailyHistoryOnlyReadsTodayAndStillVerifiesExpiredOrNewCopies() throws {
        try fixture { _, archive in
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            let now = Date(timeIntervalSince1970: 1_767_225_600)
            let fm = FileManager.default
            func snapshots() throws -> [URL] {
                try fm.contentsOfDirectory(at: archive.history, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            }
            func payload(_ label: String) -> String {
                label + String(repeating: "字", count: 64_000)
            }
            // Save two genuine older copies before rolling the clock forward.
            // Reintroduce them later as a user-restored history folder might.
            try archive.checkpoint(now: now.addingTimeInterval(-9 * 86400)) { _ in payload("过期修改") }
            try archive.checkpoint(now: now.addingTimeInterval(-8 * 86400)) { _ in payload("过期未动") }
            let expired = try snapshots()
            try #require(expired.count == 2)
            let expiredEdited = expired[0], expiredValid = expired[1]
            let expiredValidBytes = try Data(contentsOf: expiredValid)
            for offset in [-2, -1, 0] {
                try archive.checkpoint(now: now.addingTimeInterval(Double(offset) * 86400)) { _ in
                    payload("当前 \(offset)")
                }
            }
            let recent = try snapshots()
            try #require(recent.count == 3)
            let today = recent[2]
            let initialRecent = try recent.map { try Data(contentsOf: $0) }
            // A normal hourly pass after a successful daily copy must not
            // even read/hash the other two (roughly 384 KB for this fixture).
            var inspected: [URL: Int] = [:]
            func record(_ file: URL, _ bytes: Int) {
                inspected[file, default: 0] += bytes
            }
            for hours in [1, 2, 3] {
                inspected.removeAll()
                try archive.checkpoint(now: now.addingTimeInterval(Double(hours) * 3600), inspected: record) { _ in
                    Issue.record("Existing verified daily copy must not read live notes"); return ""
                }
                #expect(inspected == [today: initialRecent[2].count])
            }
            // Late copies must never be discarded solely by name. A real
            // expired copy is removed after checking its bytes; an edited one
            // is checked and retained. No remaining fresh historical copy is read.
            let modified = Data("用户修改保留".utf8)
            try modified.write(to: expiredEdited)
            try expiredValidBytes.write(to: expiredValid)
            inspected.removeAll()
            try archive.checkpoint(now: now.addingTimeInterval(4 * 3600), inspected: record) { _ in
                Issue.record("Verified today still suppresses new copy"); return ""
            }
            #expect(inspected == [today: initialRecent[2].count,
                                  expiredEdited: modified.count, expiredValid: expiredValidBytes.count])
            #expect(!fm.fileExists(atPath: expiredValid.path))
            #expect(try Data(contentsOf: expiredEdited) == modified)
            for (url, bytes) in zip(recent, initialRecent) { #expect(try Data(contentsOf: url) == bytes) }

            // A later modification of today's own copy is not hidden by a
            // cache. The next pass checks it again, fully inspects the recent
            // copies for deduplication/pruning, and saves new text independently.
            try modified.write(to: today)
            inspected.removeAll()
            let replacement = payload("当天新救援文字")
            try archive.checkpoint(now: now.addingTimeInterval(5 * 3600), inspected: record) { _ in replacement }
            #expect(inspected[today] == modified.count)
            #expect(inspected[recent[0]] == initialRecent[0].count)
            #expect(inspected[recent[1]] == initialRecent[1].count)
            #expect(try Data(contentsOf: today) == modified)
            #expect(try Data(contentsOf: expiredEdited) == modified)
            let outputs = try snapshots()
            #expect(outputs.count == 5)
            #expect(try outputs.contains { try Data(contentsOf: $0) == Data(replacement.utf8) })
            // And the newly generated copy again suppresses older reads.
            inspected.removeAll()
            try archive.checkpoint(now: now.addingTimeInterval(6 * 3600), inspected: record) { _ in
                Issue.record("New daily copy must now be recognized"); return ""
            }
            #expect(inspected[recent[0]] == nil && inspected[recent[1]] == nil)
            #expect(try Data(contentsOf: today) == modified)
        }
    }

    @Test func replacingTodaysCopyDuringVerificationDoesNotSuppressANewCheckpoint() throws {
        try fixture { _, archive in
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            let now = Date(timeIntervalSince1970: 1_767_225_600)
            try archive.checkpoint(now: now) { _ in "早先副本" }
            let fm = FileManager.default
            let prior = try #require(fm.contentsOfDirectory(at: archive.history, includingPropertiesForKeys: nil)
                .first { $0.pathExtension == "txt" })
            let replacement = Data("用户另存原文件".utf8)
            var replaced = false
            try archive.checkpoint(now: now, inspected: { url, _ in
                guard url == prior, !replaced else { return }
                // The observer runs after the real bytes were read, before the
                // existing identity/metadata check. Simulate a concurrent
                // replacement rather than altering the original fd's bytes.
                do { try replacement.write(to: prior, options: .atomic); replaced = true }
                catch { Issue.record("Could not replace synthetic snapshot: \(error)") }
            }) { _ in "最新有效文字" }
            #expect(replaced)
            #expect(try Data(contentsOf: prior) == replacement)
            let output = try fm.contentsOfDirectory(at: archive.history, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "txt" }
            #expect(output.count == 2)
            #expect(try output.contains { try Data(contentsOf: $0) == Data("最新有效文字".utf8) })
        }
    }

    @Test(arguments: [0, 8])
    func inPlaceHistoryEditWithRestoredModificationTimeIsNeverRetiredOrReused(days: Int) throws {
        try fixture { _, archive in
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            let day = Date(timeIntervalSince1970: 1_767_225_600)
            try archive.checkpoint(now: day) { _ in "旧稿" }
            let fm = FileManager.default
            let prior = try #require(fm.contentsOfDirectory(at: archive.history, includingPropertiesForKeys: nil)
                .first { $0.pathExtension == "txt" })
            try fm.setAttributes([.modificationDate: day], ofItemAtPath: prior.path)
            let edited = Data("新稿".utf8)
            var changed = false
            try archive.checkpoint(now: day.addingTimeInterval(Double(days) * 86400), inspected: { url, _ in
                guard url == prior, !changed else { return }
                // A sync provider can update the existing inode after the read
                // and restore its mtime. Both versions have the same byte count.
                do {
                    let handle = try FileHandle(forWritingTo: prior)
                    try handle.write(contentsOf: edited)
                    try handle.close()
                    try fm.setAttributes([.modificationDate: day], ofItemAtPath: prior.path)
                    changed = true
                } catch { Issue.record("Could not edit synthetic snapshot: \(error)") }
            }) { _ in "新副本" }
            #expect(changed)
            #expect((try? Data(contentsOf: prior)) == edited)
            let outputs = try fm.contentsOfDirectory(at: archive.history, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "txt" }
            #expect(try outputs.contains { try Data(contentsOf: $0) == Data("新副本".utf8) })
            try PersonalArchive(root: archive.root).clearHistory()
            #expect((try? Data(contentsOf: prior)) == edited)
        }
    }

    @Test func pausingHistoryDuringVerificationPreservesExistingCopies() throws {
        try fixture { _, archive in
            try put("persisted", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            let now = Date(timeIntervalSince1970: 1_767_225_600)
            try archive.checkpoint(now: now.addingTimeInterval(-8 * 86400)) { _ in "保留的副本" }
            let file = try #require(FileManager.default.contentsOfDirectory(at: archive.history,
                includingPropertiesForKeys: nil).first { $0.pathExtension == "txt" })
            try archive.checkpoint(now: now, inspected: { _, _ in
                do { try archive.setHistory(false) } catch { Issue.record("Cannot pause history") }
            }) { _ in Issue.record("Paused history must stop reading"); return "" }
            #expect(!archive.historyEnabled)
            #expect((try? Data(contentsOf: file)) == Data("保留的副本".utf8))
            try archive.clearHistory()
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test(arguments: [false, true])
    func interruptedHistoryRepairsBoundBeforeDeduplication(sameDay: Bool) throws {
        try fixture { _, archive in
            try put("saved", "sidebar-notebook.json", in: archive.root)
            try archive.setHistory(true)
            let fm = FileManager.default, start = Date(timeIntervalSince1970: 1_767_225_600)
            func files() throws -> [URL] {
                try fm.contentsOfDirectory(at: archive.history, includingPropertiesForKeys: nil)
                    .filter { $0.lastPathComponent.hasPrefix("Nearpane-") }.sorted { $0.path < $1.path }
            }
            try archive.checkpoint(now: start) { _ in "0" }
            let old = try #require(try files().first), bytes = try Data(contentsOf: old)
            for i in 1...3 { try archive.checkpoint(now: start.addingTimeInterval(Double(i * 86400))) { _ in String(i) } }
            try bytes.write(to: old)
            let partial = archive.history.appendingPathComponent(".partial-" + old.lastPathComponent)
            try bytes.write(to: partial)
            try put("无关", ".partial-keep", in: archive.history)
            try archive.checkpoint(now: start.addingTimeInterval(sameDay ? 259200 : 345600)) { _ in "3" }
            #expect(try files().count == 3)
            #expect(!fm.fileExists(atPath: partial.path) && !fm.fileExists(atPath: old.path))
            try bytes.write(to: partial)
            try archive.clearHistory()
            #expect(!fm.fileExists(atPath: partial.path))
            #expect(fm.fileExists(atPath: archive.history.appendingPathComponent(".partial-keep").path))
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
