import Darwin
import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookIncrementalPersistenceTests {
    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("notebook-incremental-" + UUID().uuidString)
    }

    private func readSnapshot(at url: URL) throws -> [String: Any] {
        let value = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        return try #require(value as? [String: Any])
    }

    @Test(arguments: [false, true])
    func linkedNotebookDoesNotBecomeAnEditableCopy(hard: Bool) throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.ensureCurrentWritingBlock())
        try #require(notebook.updateRecord(id, body: "已有正文"))
        try #require(notebook.retrySave())
        let file = root.appendingPathComponent("sidebar-notebook.json")
        let other = root.appendingPathComponent("kept.json")
        let bytes = try Data(contentsOf: file)
        let fm = FileManager.default
        try fm.moveItem(at: file, to: other)
        if hard { try fm.linkItem(at: other, to: file) }
        else { try fm.createSymbolicLink(at: file, withDestinationURL: other) }
        let reopened = SidebarNotebook(directory: root)
        #expect(!reopened.readable)
        #expect(!reopened.recoveryAvailable)
        #expect(reopened.isolatedNotes == nil)
        #expect(throws: (any Error).self) { try SidebarNotebook.retainedContents(in: root) }
        #expect(try Data(contentsOf: other) == bytes)
        try fm.removeItem(at: file)
        try fm.moveItem(at: other, to: file)
        #expect(SidebarNotebook(directory: root).continuousText == "已有正文")
    }

    @Test func aSharedJournalCannotReceiveNewEditsOrBeRetiredOnRetry() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.ensureCurrentWritingBlock())
        try #require(notebook.updateRecord(id, body: "已有正文"))
        try #require(notebook.retrySave())
        let file = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let other = root.appendingPathComponent("kept.jsonl")
        try Data().write(to: other)
        try FileManager.default.linkItem(at: other, to: file)
        try #require(notebook.acceptContinuousEdit(.init(range: NSRange(location: 0, length: 4),
            replacement: "新正文"), text: "新正文") != nil)
        #expect(!(await notebook.finishSaving()))
        #expect(try Data(contentsOf: other).isEmpty)
        #expect(notebook.hasUnsavedChanges)
        try FileManager.default.removeItem(at: file)
        #expect(notebook.retrySave())
        #expect(SidebarNotebook(directory: root).continuousText == "新正文")
    }

    @Test(arguments: ["sidebar-notebook.json", "sidebar-notebook.v1-backup.json"])
    func unreadableSpecialFileCannotHoldLaunchUntilAnotherProcessResponds(_ name: String) throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = SidebarNotebook(directory: root)
        try #require(original.updateContinuousText("文字"))
        try #require(original.retrySave())
        let file = root.appendingPathComponent(name)
        if name == "sidebar-notebook.json" { try FileManager.default.removeItem(at: file) }
        try #require(mkfifo(file.path, 0o600) == 0)
        let fd = open(file.path, O_RDWR | O_NONBLOCK)
        try #require(fd >= 0)
        // Guarantee EOF even on an old reader that would otherwise wait forever.
        let closed = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(650)) {
            Darwin.close(fd)
            closed.signal()
        }
        let reopened = SidebarNotebook(directory: root)
        #expect(closed.wait(timeout: .now()) == .timedOut)
        if name == "sidebar-notebook.json" { #expect(!reopened.readable) }
        else { #expect(reopened.readable && reopened.continuousText == "文字") }
    }

    @Test(arguments: ["structural", "delta", "shutdown", "replaced", "mirror"])
    func externallyRestoredLegacyJournalCannotBeRetiredWithoutPreservingItsBytes(_ scenario: String) async throws {
        let root = directory(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let initial = SidebarNotebook(directory: root)
        try #require(initial.updateContinuousText("当前正文"))
        try #require(await initial.finishSaving())
        let record = try #require(initial.activeRecord)
        let legacy = root.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")

        func oldEntry(_ text: String, offset: Double) throws -> Data {
            var bytes = try JSONSerialization.data(withJSONObject: [
                "blockID": record.id.uuidString, "body": text,
                "updatedAt": record.updatedAt.addingTimeInterval(offset).timeIntervalSinceReferenceDate
            ])
            bytes.append(0x0A)
            return bytes
        }
        let book: SidebarNotebook
        if scenario == "replaced" {
            let previouslySeen = try oldEntry("旧版已读取", offset: 10)
            try previouslySeen.write(to: legacy)
            book = SidebarNotebook(directory: root, migrateOnLoad: false)
            try #require(book.continuousText == "旧版已读取")
        } else {
            book = initial
        }
        // A valid full-body v1 entry with a newer timestamp can override the
        // active primary after restart. It was not observed by the editor.
        let foreign = try oldEntry("外部恢复稿", offset: 20)
        try foreign.write(to: legacy, options: scenario == "replaced" ? [] : .atomic)
        let expected: String
        var task: UUID?
        switch scenario {
        case "structural", "replaced":
            task = try #require(book.appendTaskBlock(body: "仍须保留"))
            expected = scenario == "replaced" ? "旧版已读取" : "当前正文"
        case "delta", "mirror":
            if scenario == "mirror" {
                try fm.removeItem(at: recovery)
                try fm.createDirectory(at: recovery, withIntermediateDirectories: false)
            }
            expected = "当前正文续"
            try #require(book.acceptContinuousEdit(.init(range: NSRange(location: 4, length: 0),
                replacement: "续"), text: expected) != nil)
        default:
            // The earlier structural checkpoint must not let a late v1
            // bypass the final disk witness on an otherwise clean exit.
            expected = "当前正文"
        }
        if scenario == "mirror" {
            #expect(!(await book.finishSaving()))
            #expect(book.continuousText == expected && book.hasUnsavedChanges)
            #expect(try Data(contentsOf: legacy) == foreign)
            #expect(SidebarNotebook(directory: root, migrateOnLoad: false).continuousText == expected)
            try fm.removeItem(at: recovery)
        }
        #expect(await book.finishSaving())
        #expect(!book.hasUnsavedChanges)
        #expect(!fm.fileExists(atPath: legacy.path))
        let preserved = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try preserved.contains { try Data(contentsOf: $0) == foreign })
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == expected)
        if let task { #expect(reopened.record(task)?.body == "仍须保留") }
    }

    @Test(arguments: [false, true])
    func foreignDeltaCannotOverrideAnUnchangedBlockAfterMirrorFailure(editTask: Bool) async throws {
        let root = directory(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("正文"))
        let taskID = try #require(book.appendTaskBlock(body: "待办"))
        let record = try #require(editTask ? book.activeRecord : book.record(taskID))
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let mirror = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let foreign = NotebookJournalEntry(blockID: record.id,
            change: .init(range: NSRange(location: 0, length: 2), replacement: "外部稿"),
            previousUpdatedAt: record.updatedAt, previousLength: 2,
            updatedAt: record.updatedAt.addingTimeInterval(20))
        var bytes = try JSONEncoder().encode(foreign)
        bytes.append(0x0A)
        try bytes.write(to: journal, options: .atomic)
        try fm.removeItem(at: mirror)
        try fm.createDirectory(at: mirror, withIntermediateDirectories: false)
        if editTask {
            try #require(book.setCompleted(taskID, completed: true, asynchronously: true))
        } else {
            try #require(book.updateContinuousText("正文续", asynchronously: true))
        }
        // The checkpoint alone leaves the untouched block eligible for replay.
        // Neither retry nor a restart before mirror repair may adopt the delta.
        #expect(!(await book.finishSaving()))
        #expect(!book.finishSavingSynchronously())
        #expect(book.hasUnsavedChanges)
        #expect(try Data(contentsOf: journal) == bytes)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let guarded = try readSnapshot(at: primary)
        // The 140/141 readers accept schemas 1...6 and silently ignore extra keys.
        #expect(guarded["schemaVersion"] as? Int == 7)
        var checkpoint = try JSONDecoder().decode(SidebarNotebook.Contents.self, from: Data(contentsOf: primary))
        #expect(NotebookPersistence.replay(bytes, into: &checkpoint).excluded)
        checkpoint.excludedJournalDigests = []
        #expect(NotebookPersistence.replay(bytes, into: &checkpoint).applied)
        let cold = try SidebarNotebook.retainedContents(in: root)
        #expect(cold.records == book.contents.records)
        // Rescue just the intact collection from a damaged checkpoint. Its
        // matching foreign journal must not replace the unchanged text.
        var damaged = guarded
        damaged[editTask ? "taskRecords" : "days"] = "damaged"
        let copy = root.appendingPathComponent("damaged.json")
        let source = try JSONSerialization.data(withJSONObject: damaged)
        try source.write(to: copy)
        let isolated = try #require(try NotebookExport.isolated(from: copy, journals: [journal]))
        #expect(isolated.notesVerified == editTask)
        #expect(isolated.tasksVerified == !editTask)
        if editTask { #expect(isolated.notes?.body == "正文") }
        else { #expect(isolated.taskRecords.first?.body == "待办") }
        #expect(try Data(contentsOf: copy) == source)
        #expect(try Data(contentsOf: journal) == bytes)
        let resumed = SidebarNotebook(directory: root)
        #expect(resumed.contents.records == book.contents.records)
        #expect(resumed.hasUnsavedChanges && !resumed.finishSavingSynchronously())
        #expect(try Data(contentsOf: journal) == bytes)
        try fm.removeItem(at: mirror)
        try #require(await resumed.finishSaving())
        #expect(!resumed.hasUnsavedChanges && !fm.fileExists(atPath: journal.path))
        let repaired = try readSnapshot(at: mirror)
        let mirroredBytes = try Data(contentsOf: mirror)
        #expect(repaired["schemaVersion"] as? Int == 7)
        #expect(try Data(contentsOf: primary) == mirroredBytes)
        #expect(resumed.hasPreservedExternalEdit && resumed.issue?.contains("未自动合并") == true)
        #expect(resumed.acknowledgePartialJournalRecovery())
        #expect(await resumed.finishSaving())
        #expect(resumed.issue == nil)
        for url in [primary, mirror] {
            let clean = try readSnapshot(at: url)
            #expect(clean["schemaVersion"] as? Int == 6)
            #expect(clean["excludedJournalDigests"] == nil && clean["excludedJournalLengths"] == nil)
        }
        let originals = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(originals.count == 1)
        #expect(try originals.contains { try Data(contentsOf: $0) == bytes })
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == (editTask ? "正文" : "正文续"))
        #expect(reopened.record(taskID)?.body == "待办")
        #expect(reopened.record(taskID)?.isCompleted == editTask)
    }

    @Test(arguments: [false, true])
    func restoringAnOlderMirrorHonorsTheDamagedPrimarysQuarantine(independent: Bool) async throws {
        let root = directory(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("正文"))
        let task = try #require(book.appendTaskBlock(body: "待办"))
        let record = try #require(book.activeRecord)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let mirror = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let previous = try Data(contentsOf: mirror)
        func delta(_ text: String) throws -> Data {
            try JSONEncoder().encode(NotebookJournalEntry(blockID: record.id,
                change: .init(range: NSRange(location: 0, length: 2), replacement: text),
                previousUpdatedAt: record.updatedAt, previousLength: 2,
                updatedAt: record.updatedAt.addingTimeInterval(20)))
        }
        let foreign = try delta("外部稿")
        try foreign.write(to: journal)
        try fm.removeItem(at: mirror)
        try fm.createDirectory(at: mirror, withIntermediateDirectories: false)
        try #require(book.setCompleted(task, completed: true, asynchronously: true))
        try #require(!(await book.finishSaving()))
        var damaged = try readSnapshot(at: primary)
        try #require(damaged["schemaVersion"] as? Int == 7)
        damaged["calculation"] = 42
        let original = try JSONSerialization.data(withJSONObject: damaged)
        try original.write(to: primary, options: .atomic)
        try fm.removeItem(at: mirror)
        try previous.write(to: mirror)
        if independent { try delta("新修改").write(to: journal, options: .atomic) }

        let restored = SidebarNotebook(directory: root)
        let expected = independent ? "新修改" : "正文"
        try #require(!restored.readable && restored.recoveryAvailable)
        #expect(restored.isolatedNotes?.body == expected)
        #expect(try Data(contentsOf: primary) == original)
        try #require(restored.recoverLastSavedCopy())
        #expect(restored.continuousText == expected)
        #expect(SidebarNotebook(directory: root).continuousText == expected)
        if !independent { #expect(restored.hasPreservedExternalEdit) }
        #expect(!fm.fileExists(atPath: journal.path))
    }

    @Test(arguments: [false, true])
    func recoveringOlderMirrorPreservesCompletedPartialJournal(applicable: Bool) async throws {
        let root = directory(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("正文"))
        let task = try #require(book.appendTaskBlock(body: "待办"))
        let record = try #require(book.activeRecord)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let mirror = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let previous = try Data(contentsOf: mirror)
        func delta(_ text: String) throws -> Data {
            try JSONEncoder().encode(NotebookJournalEntry(blockID: record.id,
                change: .init(range: NSRange(location: 0, length: 2), replacement: text),
                previousUpdatedAt: record.updatedAt, previousLength: applicable ? 2 : 3,
                updatedAt: record.updatedAt.addingTimeInterval(20)))
        }
        let foreign = try delta("外部稿")
        let partial = Data(foreign.dropLast(3))
        try partial.write(to: journal)
        try fm.removeItem(at: mirror)
        try fm.createDirectory(at: mirror, withIntermediateDirectories: false)
        try #require(book.setCompleted(task, completed: true, asynchronously: true))
        try #require(!(await book.finishSaving()))
        var damaged = try readSnapshot(at: primary)
        try #require(damaged["schemaVersion"] as? Int == 7)
        damaged["calculation"] = 42
        let original = try JSONSerialization.data(withJSONObject: damaged)
        try original.write(to: primary, options: .atomic)
        try fm.removeItem(at: mirror)
        try previous.write(to: mirror)
        try foreign.write(to: journal, options: .atomic)

        let restored = SidebarNotebook(directory: root)
        let expected = "正文"
        try #require(!restored.readable && restored.recoveryAvailable)
        #expect(restored.isolatedNotes?.body == expected)
        #expect(try Data(contentsOf: primary) == original)
        try #require(restored.recoverLastSavedCopy())
        #expect(restored.continuousText == expected)
        #expect(SidebarNotebook(directory: root).continuousText == expected)
        #expect(restored.hasPreservedExternalEdit == applicable)
        let copies = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try copies.contains { try Data(contentsOf: $0) == partial })
        #expect(try copies.contains { try Data(contentsOf: $0) == foreign })
        #expect(!fm.fileExists(atPath: journal.path))
    }

    @Test(arguments: ["missing", "digestOnly", "malformed", "short", "empty", "mismatch", "excess", "future"])
    func unsupportedProtectedSnapshotCannotFallBackToAnOlderMirror(_ mode: String) throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("已有正文") && book.retrySave())
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let mirror = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let original = try Data(contentsOf: mirror)
        var document = try readSnapshot(at: primary)
        try #require(document["schemaVersion"] as? Int == 6)
        let digest = Data(repeating: 1, count: 32).base64EncodedString()
        document["schemaVersion"] = mode == "future" ? 8 : 7
        if mode != "missing" { document["excludedJournalDigests"] = [digest] }
        if !["missing", "digestOnly"].contains(mode) { document["excludedJournalLengths"] = [10] }
        switch mode {
        case "malformed": document["excludedJournalLengths"] = "ten"
        case "short": document["excludedJournalDigests"] = ["AQ=="]
        case "empty": document["excludedJournalLengths"] = [0]
        case "mismatch": document["excludedJournalLengths"] = [10, 20]
        case "excess":
            document["excludedJournalDigests"] = [digest, digest, digest]
            document["excludedJournalLengths"] = [10, 10, 10]
        default: break
        }
        let data = try JSONSerialization.data(withJSONObject: document)
        try data.write(to: primary, options: .atomic)
        let reopened = SidebarNotebook(directory: root)
        #expect(!reopened.readable && !reopened.recoveryAvailable)
        #expect(!reopened.recoverLastSavedCopy() && !reopened.retrySave())
        #expect(throws: (any Error).self) { try NotebookExport.isolated(from: primary, journals: []) }
        #expect(try Data(contentsOf: primary) == data)
        #expect(try Data(contentsOf: mirror) == original)
    }

    @Test(arguments: [false, true])
    func coldReadRejectsAChangedJournalSetRatherThanReturningAStaleCheckpoint(newLegacy: Bool) async throws {
        let root = directory(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        try #require(notebook.updateContinuousText("甲"))
        try #require(notebook.acceptContinuousEdit(.init(range: NSRange(location: 1, length: 0),
            replacement: "乙"), text: "甲乙") != nil)
        try #require(await notebook.finishSaving())
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let delta = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let legacy = root.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        let before = try Data(contentsOf: primary)
        // Deterministically interleave a real checkpoint or a newly restored
        // old log after the primary read, before the cold-read transaction ends.
        #expect(throws: (any Error).self) {
            _ = try NotebookPersistence.withUnchangedFiles([primary, legacy, delta]) {
                let old = try NotebookPersistence.read(primary)
                #expect(old == before)
                if newLegacy { try Data().write(to: legacy, options: .withoutOverwriting) }
                else { try #require(notebook.retrySave()) }
                return old
            }
        }
        if newLegacy { try fm.removeItem(at: legacy) }
        let snapshot = try SidebarNotebook.retainedContents(in: root)
        #expect(snapshot.memo == "甲乙" && !snapshot.partialJournalRecovery)
        #expect(try NotebookRecoveryText.read(in: root).contains("甲乙"))
    }

    @Test(arguments: ["missing", "truncated", "same-size", "replaced"])
    func changedJournalCannotSilentlyDropAnEarlierAcceptedEdit(_ damage: String) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        try #require(notebook.updateContinuousText("旧稿"))
        try #require(notebook.acceptContinuousEdit(.init(range: NSRange(location: 0, length: 1),
            replacement: "甲"), text: "甲稿") != nil)
        try #require(await notebook.finishSaving())
        let file = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let original = try Data(contentsOf: file)
        let fm = FileManager.default
        let date = try #require(fm.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        var damaged: Data?
        switch damage {
        case "missing": try fm.removeItem(at: file)
        case "truncated":
            damaged = Data()
            try Data().write(to: file)
        default:
            let text = String(decoding: original, as: UTF8.self)
            let changed = Data(text.replacingOccurrences(of: "甲", with: "丙").utf8)
            try #require(changed != original && changed.count == original.count)
            damaged = changed
            try changed.write(to: file, options: damage == "replaced" ? .atomic : [])
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        try #require(notebook.acceptContinuousEdit(.init(range: NSRange(location: 1, length: 1),
            replacement: "乙"), text: "甲乙") != nil)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while notebook.hasUnsavedChanges, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!notebook.hasUnsavedChanges)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == "甲乙")
        if let damaged {
            let copies = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
            #expect(try copies.contains { try Data(contentsOf: $0) == damaged })
        }
    }

    @Test(arguments: [false, true])
    func missingJournalAtShutdownRestoresTheLatestText(sync: Bool) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("初稿"))
        try #require(book.updateContinuousText("定稿"))
        try #require(await book.finishSaving())
        try FileManager.default.removeItem(at: root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl"))
        if sync { #expect(book.finishSavingSynchronously()) }
        else { #expect(await book.finishSaving()) }
        #expect(SidebarNotebook(directory: root).continuousText == "定稿")
    }

    @Test(arguments: ["append", "snapshot", "journal"])
    func missingPrimaryCannotStrandTheSavedDocument(_ when: String) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("甲"))
        let task = try #require(book.appendTaskBlock(body: "仍在"))
        try #require(await book.finishSaving())
        let file = root.appendingPathComponent("sidebar-notebook.json")
        if when == "append" { try FileManager.default.removeItem(at: file) }
        if when != "snapshot" {
            try #require(book.acceptContinuousEdit(.init(range: NSRange(location: 1, length: 0),
                replacement: "乙"), text: "甲乙") != nil)
            try #require(await book.finishSaving())
        }
        if when != "append" { try FileManager.default.removeItem(at: file) }
        if when == "snapshot" { #expect(book.finishSavingSynchronously()) }
        else { #expect(await book.finishSaving()) }
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == (when == "snapshot" ? "甲" : "甲乙"))
        #expect(reopened.record(task)?.body == "仍在")
    }

    @Test(arguments: ["append", "retry", "drain", "future"])
    func rangesCannotBeSavedAgainstAReplacedPrimary(_ when: String) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try #require(SidebarNotebook(directory: root).updateContinuousText("甲"))
        let book = SidebarNotebook(directory: root)
        let file = root.appendingPathComponent("sidebar-notebook.json")
        let log = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let original = try Data(contentsOf: file)
        var foreign = Data(String(decoding: original, as: UTF8.self).replacingOccurrences(of: "甲", with: "丙").utf8)
        try #require(foreign != original && foreign.count == original.count)
        if when == "future" { foreign = Data(#"{"schemaVersion":999}"#.utf8) }
        if when == "drain" {
            try #require(book.acceptContinuousEdit(.init(range: NSRange(location: 1, length: 0),
                replacement: "乙"), text: "甲乙") != nil)
            try #require(await book.finishSaving())
        }
        let saved = try? Data(contentsOf: log)
        try foreign.write(to: file, options: when == "append" ? [] : .atomic)
        if when == "retry" {
            #expect(!book.retrySave())
        } else if when != "drain" {
            try #require(book.acceptContinuousEdit(.init(range: NSRange(location: 1, length: 0),
                replacement: "乙"), text: "甲乙") != nil)
        }
        #expect(!(await book.finishSaving()))
        #expect(book.hasUnsavedChanges && book.issue != nil)
        #expect(try Data(contentsOf: file) == foreign)
        #expect((try? Data(contentsOf: log)) == saved)
        try original.write(to: file, options: .atomic)
        #expect(await book.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == (when == "retry" ? "甲" : "甲乙"))
    }

    @Test(arguments: [false, true], [false, true])
    func retiredJournalRequiresAnExactReplayOfNotesAndTasks(otherWriterEdited: Bool, afterConflict: Bool) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("甲"))
        let task = try #require(book.appendTaskBlock(body: "初始"))
        if afterConflict {
            let record = try #require(book.record(task))
            let foreign = NotebookJournalEntry(blockID: task,
                change: .init(range: NSRange(location: 0, length: 2), replacement: "另存"),
                previousUpdatedAt: record.updatedAt, previousLength: 2,
                updatedAt: record.updatedAt.addingTimeInterval(20))
            let log = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
            try JSONEncoder().encode(foreign).write(to: log, options: .atomic)
            try #require(book.retrySave())
            #expect(book.hasPreservedExternalEdit && book.record(task)?.body == "初始")
        }
        try #require(book.acceptContinuousEdit(.init(range: NSRange(location: 1, length: 0),
            replacement: "乙"), text: "甲乙") != nil)
        try #require(await book.finishSaving())
        let reader = SidebarNotebook(directory: root)
        try #require(reader.continuousText == "甲乙")
        if afterConflict {
            let copies = try FileManager.default.contentsOfDirectory(atPath: root.path)
                .filter { $0.hasPrefix("sidebar-notebook.journal-preserved-") }
            #expect(copies.count == 1)
        }
        if otherWriterEdited { try #require(reader.updateRecord(task, body: "修改") && reader.retrySave()) }
        try #require(book.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0),
            replacement: "丙"), text: "甲乙丙") != nil)
        let saved = await book.finishSaving()
        #expect(saved == !otherWriterEdited)
        #expect(book.hasUnsavedChanges == otherWriterEdited)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == (otherWriterEdited ? "甲乙" : "甲乙丙"))
        #expect(reopened.record(task)?.body == (otherWriterEdited ? "修改" : "初始"))
    }

    @Test(arguments: [false, true], ["追加", "无换行", "半行", "移除换行", "换成CRLF并追加", "移除CRLF",
                                      "多行转LF", "多行转CRLF", "多行补完"])
    func interruptedForeignJournalCannotReenterAfterAppend(editTask: Bool, mode: String) async throws {
        let root = directory(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("正文"))
        let task = try #require(book.appendTaskBlock(body: "待办"))
        let record = try #require(editTask ? book.activeRecord : book.record(task))
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let mirror = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let delta = NotebookJournalEntry(blockID: record.id,
            change: .init(range: NSRange(location: 0, length: 2), replacement: "外部稿"),
            previousUpdatedAt: record.updatedAt, previousLength: 2,
            updatedAt: record.updatedAt.addingTimeInterval(20))
        let line = try JSONEncoder().encode(delta)
        var initial = line
        if ["追加", "移除换行", "换成CRLF并追加"].contains(mode) { initial.append(0x0A) }
        if mode == "移除CRLF" { initial.append(contentsOf: [0x0D, 0x0A]) }
        if mode == "半行" { initial.removeLast(3) }
        if mode.hasPrefix("多行") {
            let separator = mode == "多行转LF" ? Data([13, 10]) : Data([10])
            initial = line + separator + line + separator
            if mode == "多行补完" { initial.removeLast(separator.count + 3) }
        }
        try initial.write(to: journal, options: .atomic)
        try fm.removeItem(at: mirror)
        try fm.createDirectory(at: mirror, withIntermediateDirectories: false)
        if editTask {
            try #require(book.setCompleted(task, completed: true, asynchronously: true))
        } else {
            try #require(book.updateContinuousText("正文续", asynchronously: true))
        }
        try #require(!(await book.finishSaving()))
        let snapshot = try Data(contentsOf: primary)
        let extended: Data
        switch mode {
        case "多行转LF", "多行转CRLF", "多行补完":
            let separator = mode == "多行转LF" ? Data([10]) : Data([13, 10])
            extended = line + separator + line + separator + line
        case "移除换行", "移除CRLF": extended = line
        case "换成CRLF并追加": extended = line + Data([0x0D, 0x0A]) + line + Data([0x0A])
        default: extended = line + Data([0x0A]) + line + Data([0x0A])
        }
        try extended.write(to: journal, options: .atomic)
        let cold = try SidebarNotebook.retainedContents(in: root)
        #expect(cold.records == book.contents.records)
        var earlier = try JSONDecoder().decode(SidebarNotebook.Contents.self, from: snapshot)
        #expect(earlier.excludedJournalLengths == [initial.count])
        // Load both forms written during 022 development, including the
        // digest-only v6 checkpoints that preceded partial-line protection.
        var legacy = try readSnapshot(at: primary)
        legacy["schemaVersion"] = 6
        if mode != "半行", mode != "多行补完" { legacy.removeValue(forKey: "excludedJournalLengths") }
        earlier = try JSONDecoder().decode(SidebarNotebook.Contents.self,
            from: JSONSerialization.data(withJSONObject: legacy))
        let legacyReplay = NotebookPersistence.replay(extended, into: &earlier)
        #expect(legacyReplay.excluded && !legacyReplay.applied)
        // A new, independent edit to the very same record must still replay.
        let fresh = NotebookJournalEntry(blockID: record.id,
            change: .init(range: NSRange(location: 0, length: 2), replacement: "正常续写"),
            previousUpdatedAt: record.updatedAt, previousLength: 2,
            updatedAt: record.updatedAt.addingTimeInterval(21))
        var freshSnapshot = try JSONDecoder().decode(SidebarNotebook.Contents.self, from: snapshot)
        let accepted = NotebookPersistence.replay(try JSONEncoder().encode(fresh), into: &freshSnapshot)
        #expect(accepted.applied && !accepted.excluded)
        #expect(freshSnapshot.records.first { $0.id == record.id }?.body == "正常续写")
        let isolated = try #require(try NotebookExport.isolated(from: primary, journals: [journal]))
        #expect(isolated.notes?.body == book.continuousText)
        #expect(isolated.tasks?.body.contains("待办") == true)
        #expect(try Data(contentsOf: primary) == snapshot)
        let resumed = SidebarNotebook(directory: root)
        #expect(resumed.contents.records == book.contents.records)
        #expect(resumed.hasUnsavedChanges && !resumed.finishSavingSynchronously())
        #expect(try Data(contentsOf: journal) == extended)
        try fm.removeItem(at: mirror)
        try #require(await resumed.finishSaving())
        let copies = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try copies.contains { try Data(contentsOf: $0) == initial })
        #expect(try copies.contains { try Data(contentsOf: $0) == extended })
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.contents.records == book.contents.records)
        #expect(reopened.hasPreservedExternalEdit)
        #expect(reopened.acknowledgePartialJournalRecovery())
        #expect(await reopened.finishSaving())
        #expect(!SidebarNotebook(directory: root).hasPreservedExternalEdit)
    }

    @Test(arguments: ["\u{e9}", "a\u{301}\u{323}"])
    func retiredJournalMustProveExactUTF16(_ text: String) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("甲"))
        try #require(book.retrySave())
        let value = "甲" + text
        try #require(book.acceptContinuousEdit(.init(range: NSRange(location: 1, length: 0),
            replacement: text), text: value) != nil)
        try #require(await book.finishSaving())
        let other = SidebarNotebook(directory: root)
        try #require(other.continuousText == value)
        let file = root.appendingPathComponent("sidebar-notebook.json")
        var replaced = try JSONDecoder().decode(SidebarNotebook.Contents.self, from: Data(contentsOf: file))
        let id = try #require(replaced.activeRecordID)
        let equivalent = value.decomposedStringWithCanonicalMapping
        try #require(value == equivalent && !value.utf16.elementsEqual(equivalent.utf16))
        let location = try #require(replaced.locationForSidebar(id))
        replaced.mutateForSidebar(location) { $0.body = equivalent }
        let changed = try JSONEncoder().encode(replaced)
        try changed.write(to: file, options: .atomic)
        try #require(book.acceptContinuousEdit(.init(range: NSRange(location: value.utf16.count, length: 0),
            replacement: "丙"), text: value + "丙") != nil)
        #expect(!(await book.finishSaving()))
        #expect(book.hasUnsavedChanges)
        #expect(try Data(contentsOf: file) == changed)
        #expect(book.continuousText == value + "丙")
    }

    @Test func preservedEditNoticeSurvivesAQueuedSaveAndImmediateRetry() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("原稿"))
        let task = try #require(book.appendTaskBlock(body: "任务"))
        let record = try #require(book.activeRecord)
        let delta = NotebookJournalEntry(blockID: record.id,
            change: .init(range: NSRange(location: 0, length: 2), replacement: "另一稿"),
            previousUpdatedAt: record.updatedAt, previousLength: 2,
            updatedAt: record.updatedAt.addingTimeInterval(20))
        let file = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        try JSONEncoder().encode(delta).write(to: file, options: .atomic)
        try #require(book.setCompleted(task, completed: true, asynchronously: true))
        try #require(book.retrySave())
        #expect(book.hasPreservedExternalEdit)
        #expect(SidebarNotebook(directory: root).hasPreservedExternalEdit)
        #expect(book.acknowledgePartialJournalRecovery())
        #expect(await book.finishSaving())
        #expect(!book.hasPreservedExternalEdit)
        #expect(!SidebarNotebook(directory: root).hasPreservedExternalEdit)
    }

    @Test func longTextWritesOnlyReplacementBytesAndDrainsBeforeRelease() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.ensureCurrentWritingBlock())
        var text = String(repeating: "一段已有正文🧪。", count: 30_000)
        #expect(notebook.updateRecord(id, body: text))
        // Establish the checkpoint so the measured log is only new edits.
        #expect(notebook.retrySave())
        let file = root.appendingPathComponent("sidebar-notebook.json")
        let before = try Data(contentsOf: file)
        let inputStarted = ContinuousClock.now
        for index in 0..<120 {
            // The first two appends cross a grapheme boundary in separate entries.
            let insertion = index == 0 ? "e" : (index == 1 ? "\u{301}🧪" : "\(index)继续")
            let change = NotebookTextChange(range: NSRange(location: (text as NSString).length, length: 0),
                                            replacement: insertion)
            text += insertion
            #expect(notebook.acceptContinuousEdit(change, text: text) != nil)
            // Returning to either surface while a write is pending must not
            // turn small ordered edits into synchronous full-document saves.
            #expect(notebook.activate(asynchronously: true))
        }
        let inputDuration = inputStarted.duration(to: .now)
        #expect(await notebook.finishSaving())
        #expect(!notebook.hasUnsavedChanges)
        #expect(try Data(contentsOf: file) == before)
        let journal = try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl"))
        #expect(journal.count < 100_000)
        #expect(journal.split(separator: 0x0A).count == 120)
        print("Notebook native-range submission: 120 edits, \(inputDuration), journal \(journal.count) bytes, checkpoint \(before.count) bytes")
        let restored = SidebarNotebook(directory: root).continuousText
        #expect(restored == text)
        #expect(restored.utf8.elementsEqual(text.utf8))
    }

    @Test(arguments: ["blocked", "interrupted", "editOtherDay", "editSameDay"])
    func undoneDeletionAtJoinedDayCannotReplayAfterCheckpoint(_ mode: String) async throws {
        let root = directory(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let mirror = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let day = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        try #require(book.updateContinuousText("甲乙", at: day, timeZone: zone))
        try #require(book.updateContinuousText("甲乙丙", at: day.addingTimeInterval(86_400), timeZone: zone))
        let before = book.notebookRecords
        try #require(before.map(\.body) == ["甲乙", "丙"])
        if mode != "interrupted" {
            try fm.removeItem(at: mirror)
            try fm.createDirectory(at: mirror, withIntermediateDirectories: false)
        }
        let deletion = NotebookTextChange(range: NSRange(location: 1, length: 1), replacement: "")
        let undo = try #require(book.acceptContinuousEdit(deletion, text: "甲丙")?.undo)
        try #require(await book.finishSaving())
        let original = try Data(contentsOf: journal)
        undo.undo("甲乙丙")
        let saved = await book.finishSaving()
        #expect(book.notebookRecords == before)
        #expect(!book.hasPreservedExternalEdit)
        if mode == "interrupted" {
            try #require(saved && !fm.fileExists(atPath: journal.path))
            // Recreate the crash point after both renames but before unlink.
            try original.write(to: journal)
        } else {
            #expect(!saved && book.hasUnsavedChanges)
            #expect(try Data(contentsOf: journal) == original)
        }
        var snapshot = try JSONDecoder().decode(SidebarNotebook.Contents.self, from: Data(contentsOf: primary))
        #expect(NotebookPersistence.replay(original, into: &snapshot).excluded)
        snapshot.clearJournalExclusions()
        #expect(NotebookPersistence.replay(original, into: &snapshot).applied)
        var expected = "甲乙丙"
        if mode == "editOtherDay" || mode == "editSameDay" {
            expected = mode == "editOtherDay" ? "甲乙丁" : "甲丁丙"
            try #require(book.updateContinuousText(expected, asynchronously: true))
            _ = await book.finishSaving()
        }
        let cold = try SidebarNotebook.retainedContents(in: root)
        #expect(cold.records == book.contents.records)
        let isolated = try #require(try NotebookExport.isolated(from: primary, journals: [journal]))
        #expect(isolated.notesVerified && isolated.notes?.body == expected)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == expected)
        #expect(!reopened.hasPreservedExternalEdit && !reopened.hasPartialJournalRecovery)
        if mode != "interrupted" { try fm.removeItem(at: mirror) }
        try #require(reopened.retrySave())
        #expect(!fm.fileExists(atPath: journal.path))
        #expect(try Data(contentsOf: primary) == Data(contentsOf: mirror))
        #expect(reopened.updateContinuousText(expected + "戊"))
        #expect(SidebarNotebook(directory: root).continuousText == expected + "戊")
    }

    @Test func queuedRangeEditsKeepOrderAcrossUnicodeUndoAndStructuralSave() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("甲🧪乙"))
        let changes: [(NotebookTextChange, String)] = [
            (.init(range: NSRange(location: 1, length: 2), replacement: "🧬"), "甲🧬乙"),
            (.init(range: NSRange(location: 3, length: 0), replacement: "中文"), "甲🧬中文乙"),
            (.init(range: NSRange(location: 3, length: 2), replacement: ""), "甲🧬乙"),
            (.init(range: NSRange(location: 1, length: 2), replacement: "🧪"), "甲🧪乙")
        ]
        for (change, text) in changes { #expect(notebook.acceptContinuousEdit(change, text: text) != nil) }
        let task = try #require(notebook.appendTaskBlock(body: "独立待办"))
        #expect(notebook.setCompleted(task, completed: true))
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == "甲🧪乙")
        #expect(reopened.record(task)?.isCompleted == true)
    }

    @Test func taskInputAndManagementDrainInOrderBesideQueuedNotebookEdits() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let original = String(repeating: "已经保存的记事🧪。", count: 20_000)
        #expect(notebook.updateContinuousText(original))
        let removed = try #require(notebook.appendTaskBlock(body: "即将删除的待办"))
        #expect(notebook.updateContinuousText(original + "继续", asynchronously: true))
        let id = try #require(notebook.appendTaskBlock(asynchronously: true))
        var taskText = ""
        for insertion in ["中", "文", "🧪", "输入", "与保存"] {
            let change = NotebookTextChange(range: NSRange(location: (taskText as NSString).length, length: 0),
                replacement: insertion)
            taskText += insertion
            #expect(notebook.acceptRecordEdit(id, change: change, body: taskText) != nil)
        }
        #expect(notebook.setCompleted(id, completed: true, asynchronously: true))
        #expect(notebook.deleteRecord(removed, asynchronously: true))
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == original + "继续")
        #expect(reopened.taskRecords.map(\.id) == [id])
        #expect(reopened.record(id)?.body == taskText && reopened.record(id)?.isCompleted == true)
    }

    @Test func failedQueuedEditsStayInMemoryUntilAnOrderedSnapshotRetrySucceeds() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("原文"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "甲"),
                                              text: "原文甲") != nil)
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 3, length: 0), replacement: "乙"),
                                              text: "原文甲乙") != nil)
        #expect(!(await notebook.finishSaving()))
        #expect(notebook.hasUnsavedChanges && notebook.issue != nil)
        #expect(notebook.continuousText == "原文甲乙")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.removeItem(at: journal)
        #expect(await notebook.finishSaving())
        #expect(!notebook.hasUnsavedChanges)
        #expect(SidebarNotebook(directory: root).continuousText == "原文甲乙")
    }

    @Test func truncatedDeltaCannotApplyItsDependentSuccessorAndOriginalBytesArePreserved() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("原文"))
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "甲"),
                                              text: "原文甲") != nil)
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 3, length: 0), replacement: "乙"),
                                              text: "原文甲乙") != nil)
        #expect(await notebook.finishSaving())
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let lines = try Data(contentsOf: journal).split(separator: 0x0A)
        try #require(lines.count == 2)
        var broken = Data("{ truncated predecessor\n".utf8)
        broken.append(contentsOf: lines[1])
        broken.append(0x0A)
        try broken.write(to: journal)
        let reopened = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(reopened.continuousText == "原文")
        #expect(reopened.hasPartialJournalRecovery && reopened.issue?.contains("正文可能不完整") == true)
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try preserved.contains { try Data(contentsOf: $0) == broken })
        #expect(reopened.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "新"),
                                              text: "原文新") != nil)
        #expect(await reopened.finishSaving())
        let recovered = SidebarNotebook(directory: root)
        #expect(recovered.continuousText == "原文新")
        #expect(recovered.hasPartialJournalRecovery && recovered.issue?.contains("正文可能不完整") == true)
        #expect(recovered.acknowledgePartialJournalRecovery())
        #expect(await recovered.finishSaving())
        let acknowledged = SidebarNotebook(directory: root)
        #expect(acknowledged.continuousText == "原文新")
        #expect(!acknowledged.hasPartialJournalRecovery && acknowledged.issue == nil)
        #expect(try preserved.contains { try Data(contentsOf: $0) == broken })
    }

    @Test func backgroundCompactionKeepsBothSnapshotsAndFollowingDeltasRecoverable() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("起点"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let before = try Data(contentsOf: primary)
        var text = "起点"
        let insertion = String(repeating: "a", count: 16_384)
        for _ in 0..<70 {
            let change = NotebookTextChange(range: NSRange(location: (text as NSString).length, length: 0),
                                            replacement: insertion)
            text += insertion
            #expect(notebook.acceptContinuousEdit(change, text: text) != nil)
        }
        #expect(await notebook.finishSaving())
        #expect(try Data(contentsOf: primary) != before)
        #expect(try Data(contentsOf: primary) == Data(contentsOf: root.appendingPathComponent("sidebar-notebook.recovery.json")))
        #expect(SidebarNotebook(directory: root).continuousText == text)
    }

    @Test func corruptedLiveJournalCannotReplaceCompleteNotebookDuringCompaction() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("起点"))
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 2, length: 0), replacement: "甲"),
                                              text: "起点甲") != nil)
        #expect(await notebook.finishSaving())
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let invalid = Data("{ damaged live predecessor\n".utf8)
        try invalid.write(to: journal)
        let addition = String(repeating: "a", count: 1_048_576)
        let expected = "起点甲" + addition
        #expect(notebook.acceptContinuousEdit(.init(range: NSRange(location: 3, length: 0), replacement: addition),
                                              text: expected) != nil)
        // Do not type another character or manually retry. The compaction
        // failure must trigger an authoritative checkpoint automatically.
        let deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while notebook.hasUnsavedChanges, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!notebook.hasUnsavedChanges && notebook.issue == nil)
        #expect(notebook.continuousText == expected)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        #expect(try Data(contentsOf: primary) == Data(contentsOf: recovery))
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try preserved.contains { try Data(contentsOf: $0).starts(with: invalid) })
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == expected)
        #expect(!reopened.hasPartialJournalRecovery)
        #expect(reopened.updateContinuousText(expected + "乙"))
        #expect(SidebarNotebook(directory: root).continuousText == expected + "乙")
    }

    @Test func editsAfterAPartialJournalAndFailedRecoveryMirrorRemainReplayable() async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(SidebarNotebook(directory: root).updateContinuousText("原文"))
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let interrupted = Data("{\"schemaVersion\":2,\"blockID\":\"".utf8)
        try interrupted.write(to: journal)
        try FileManager.default.removeItem(at: recovery)
        try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: false)

        let notebook = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(notebook.readable && notebook.continuousText == "原文")
        // The primary checkpoint succeeds; the unreadable mirror means the old
        // partial log must remain available instead of being cleared.
        #expect(notebook.updateContinuousText("原文甲", asynchronously: true))
        #expect(await notebook.finishSaving())
        #expect(notebook.issue?.contains("恢复副本") == true)
        #expect(notebook.issue?.contains("正文可能不完整") == true)
        #expect(try Data(contentsOf: journal) == interrupted)
        for suffix in ["乙", "丙"] {
            let before = notebook.continuousText
            let edit = NotebookTextChange(range: NSRange(location: (before as NSString).length, length: 0),
                replacement: suffix)
            #expect(notebook.acceptContinuousEdit(edit, text: before + suffix) != nil)
        }
        #expect(await notebook.finishSaving())
        #expect(!notebook.hasUnsavedChanges && notebook.continuousText == "原文甲乙丙")

        let reopened = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(reopened.continuousText == "原文甲乙丙")
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        #expect(try preserved.contains { try Data(contentsOf: $0) == interrupted })
        try FileManager.default.removeItem(at: recovery)
        #expect(await reopened.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "原文甲乙丙")
    }

    @Test(arguments: [false, true])
    func v1JournalUpgradeEstablishesV5BeforeDeltaAndReplaysInterruptedMirrorsOnce(blockRecovery: Bool) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let now = Date()
        let record = SidebarNotebook.Record(body: "旧正文", createdAt: now,
            localDayKey: SidebarNotebook.localDayKey(for: now), timeZoneIdentifier: TimeZone.current.identifier)
        var old = SidebarNotebook.Contents()
        old.records = [record]
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        object["schemaVersion"] = 4 // Actual Stable 0.0.5 checkpoint format.
        let original = try JSONSerialization.data(withJSONObject: object)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let v1 = root.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        let v2 = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        try original.write(to: primary)
        if blockRecovery { try FileManager.default.createDirectory(at: recovery, withIntermediateDirectories: false) }
        else { try original.write(to: recovery) }
        let legacyEntry: [String: Any] = ["blockID": record.id.uuidString, "body": "旧正文已恢复",
            "updatedAt": now.addingTimeInterval(1).timeIntervalSinceReferenceDate]
        var oldLog = try JSONSerialization.data(withJSONObject: legacyEntry)
        oldLog.append(0x0A)
        try oldLog.write(to: v1)
        let notebook = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(notebook.continuousText == "旧正文已恢复")
        #expect(try Data(contentsOf: primary) == original)
        var text = notebook.continuousText
        for suffix in ["甲", "乙"] {
            let change = NotebookTextChange(range: NSRange(location: (text as NSString).length, length: 0), replacement: suffix)
            text += suffix
            #expect(notebook.acceptContinuousEdit(change, text: text) != nil)
        }
        #expect(await notebook.finishSaving())
        let current = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: primary)) as? [String: Any])
        // The old reader's existing 1...4 gate refuses this rather than silently
        // ignoring v2 edits and later overwriting their checkpoint.
        #expect(current["schemaVersion"] as? Int == 6)
        #expect(try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.v4-backup.json")) == original)
        let lines = try Data(contentsOf: v2).split(separator: 0x0A)
        try #require(lines.count == 1)
        let delta = try #require(JSONSerialization.jsonObject(with: Data(lines[0])) as? [String: Any])
        #expect(delta["schemaVersion"] as? Int == 2 && delta["body"] == nil)
        if blockRecovery {
            #expect(try Data(contentsOf: v1) == oldLog)
            #expect(notebook.issue?.contains("恢复副本") == true)
            try FileManager.default.removeItem(at: recovery)
        } else { #expect(!FileManager.default.fileExists(atPath: v1.path)) }
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.continuousText == "旧正文已恢复甲乙")
        #expect(!reopened.hasUnsavedChanges)
        #expect(!FileManager.default.fileExists(atPath: v1.path))
        #expect(!FileManager.default.fileExists(atPath: v2.path))
        #expect(try Data(contentsOf: primary) == Data(contentsOf: recovery))
        #expect(SidebarNotebook(directory: root).continuousText == "旧正文已恢复甲乙")
    }

}
