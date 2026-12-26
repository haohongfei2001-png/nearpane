import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct QuickNotesPersistenceTests {
    @Test(arguments: ["calculation", "words", "badWords", "badCalculation", "taskID", "days"])
    func isolatedExportKeepsOnlyCompleteCollectionsAndTheirEdits(_ damage: String) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = SidebarNotebook(directory: root)
        try #require(writer.updateContinuousText("原始笔记"))
        let note = try #require(writer.notebookRecords.first?.id)
        let task = try #require(writer.appendTaskBlock(body: "原始待办"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        var object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: primary)) as? [String: Any])
        switch damage {
        case "taskID":
            var tasks = try #require(object["taskRecords"] as? [[String: Any]])
            tasks[0]["id"] = "invalid"
            object["taskRecords"] = tasks
        case "days": object["days"] = "invalid"
        case "badWords": object["words"] = [42]
        case "badCalculation": object["calculation"] = false
        default: object.removeValue(forKey: damage)
        }
        if damage != "days" { try #require(writer.updateRecord(note, body: "笔记增量")) }
        if damage != "taskID" { try #require(writer.updateRecord(task, body: "待办增量")) }
        try #require(await writer.finishSaving())
        let original = try JSONSerialization.data(withJSONObject: object)
        try original.write(to: primary, options: .atomic)
        let log = try Data(contentsOf: journal)
        for _ in 0..<2 {
            let opened = SidebarNotebook(directory: root)
            #expect(!opened.readable && !opened.hasUnsavedChanges)
            #expect(opened.appendTaskBlock(body: "不可写") == nil)
            if damage == "days" { #expect(opened.isolatedNotes == nil) }
            else { #expect(opened.isolatedNotes?.body == "笔记增量") }
            if damage == "taskID" { #expect(opened.isolatedTasks == nil) }
            else {
                let snapshot = try #require(opened.isolatedTasks)
                let destination = root.appendingPathComponent(UUID().uuidString + ".txt")
                opened.exportWriter.enqueue(snapshot, to: destination, newFileOnly: true) { _ in Issue.record("Export failed") }
                await opened.exportWriter.finish()
                #expect(try String(contentsOf: destination, encoding: .utf8) == "[ ] 待办增量")
            }
            #expect(try Data(contentsOf: primary) == original)
            #expect(try Data(contentsOf: journal) == log)
        }
        try (log + Data("\nbroken".utf8)).write(to: journal)
        let blocked = SidebarNotebook(directory: root)
        #expect(blocked.isolatedNotes == nil && blocked.isolatedTasks == nil)
    }

    private func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-continuous-notebook-" + UUID().uuidString)
    }

    private func currentKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    @Test func openingTheBoardWithoutTypingDoesNotPersistAnEmptyPlaceholder() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.ensureCurrentWritingBlock())
        #expect(notebook.record(id)?.body == "")
        #expect(!notebook.hasUnsavedChanges)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("sidebar-notebook.json").path))
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.days.isEmpty)
        #expect(reopened.records.isEmpty)
    }

    @Test func reopeningTodayContinuesExistingParagraphWithoutAddingARecord() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.ensureCurrentWritingBlock())
        #expect(notebook.updateRecord(id, body: "同一天继续书写。"))
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.ensureCurrentWritingBlock() == id)
        #expect(reopened.records.map(\.id) == [id])
        #expect(reopened.updateRecord(id, body: "同一天继续书写。第二段。"))
        #expect(SidebarNotebook(directory: root).record(id)?.body == "同一天继续书写。第二段。")
    }

    @Test func notebookParagraphsAndTasksKeepIndependentOrder() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let first = try #require(notebook.ensureCurrentWritingBlock())
        let firstTime = try #require(notebook.record(first)?.createdAt)
        #expect(notebook.updateRecord(first, body: "今天先记下第一段。\n第二行仍属于同一段正文。"))

        let task = try #require(notebook.appendTaskBlock(body: "检查截图板"))
        #expect(notebook.ensureCurrentWritingBlock() == first)
        let second = try #require(notebook.appendTextBlock())
        #expect(second != first)
        #expect(notebook.updateRecord(second, body: "后来又想到一件事。"))

        let day = try #require(notebook.days.last)
        #expect(day.dateKey == currentKey(Date()))
        #expect(day.blocks.map(\.id) == [first, second])
        #expect(day.blocks.map(\.kind) == [.note, .note])
        #expect(notebook.setCompleted(task, completed: true))
        #expect(notebook.days.last?.blocks.map(\.id) == [first, second])
        #expect(notebook.record(first)?.createdAt == firstTime)

        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.days.last?.blocks.map(\.id) == [first, second])
        #expect(reopened.record(task)?.isCompleted == true)
        #expect(reopened.record(task)?.completedAt != nil)
        #expect(reopened.record(first)?.body == "今天先记下第一段。\n第二行仍属于同一段正文。")
        #expect(reopened.record(second)?.body == "后来又想到一件事。")
    }

    @Test func editingOldContentNeverChangesItsOriginalDateOrPosition() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let a = try #require(notebook.ensureCurrentWritingBlock())
        #expect(notebook.updateRecord(a, body: "旧段落"))
        let b = try #require(notebook.appendTaskBlock(body: "旧待办"))
        let before = try #require(notebook.record(a))
        let order = notebook.days.last?.blocks.map(\.id)
        #expect(notebook.updateRecord(a, body: "编辑过的历史段落"))
        #expect(notebook.setCompleted(b, completed: true))
        let after = try #require(notebook.record(a))
        #expect(after.createdAt == before.createdAt)
        #expect(after.localDayKey == before.localDayKey)
        #expect(after.timeZoneIdentifier == before.timeZoneIdentifier)
        #expect(notebook.days.last?.blocks.map(\.id) == order)
        #expect(after.updatedAt >= before.updatedAt)
    }

    @Test func firstAppendAfterLocalMidnightStartsANewDayWithoutRedatingYesterday() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let yesterday = try #require(Calendar.current.date(byAdding: .day, value: -1, to: Date()))
        let yesterdayKey = SidebarNotebook.localDayKey(for: yesterday)
        let todayKey = SidebarNotebook.localDayKey(for: Date())
        let old = SidebarNotebook.Record(body: "昨天写下的正文", createdAt: yesterday,
            dateOrigin: .captured, localDayKey: yesterdayKey,
            timeZoneIdentifier: TimeZone.current.identifier)
        var contents = SidebarNotebook.Contents()
        contents.records = [old]
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(contents).write(to: root.appendingPathComponent("sidebar-notebook.json"))

        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateSidebarBody(old.id, body: "昨天写下的正文今天继续写"))
        #expect(notebook.record(old.id)?.body == "昨天写下的正文")
        #expect(notebook.record(old.id)?.localDayKey == yesterdayKey)
        let todayBlock = try #require(notebook.days.first(where: { $0.dateKey == todayKey })?.blocks.last)
        #expect(todayBlock.body == "今天继续写")
        #expect(todayBlock.localDayKey == todayKey)
        #expect(notebook.days.map(\.dateKey) == [yesterdayKey, todayKey].sorted())
    }

    @Test func textChangesAreJournaledIncrementallyAndReplayedAfterRestart() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.ensureCurrentWritingBlock())
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")

        #expect(notebook.updateRecord(id, body: "输入中的第一版"))
        let before = try Data(contentsOf: primary)
        #expect(notebook.updateRecord(id, body: "输入中的最终版本，必须在进程退出后恢复。"))
        #expect(try Data(contentsOf: primary) == before)
        #expect(FileManager.default.fileExists(atPath: journal.path))
        #expect(notebook.record(id)?.body == "输入中的最终版本，必须在进程退出后恢复。")
        #expect(!notebook.hasUnsavedChanges) // synchronised journal is already durable

        // A fresh process sees the last journal entry, replays it, then compacts the snapshot.
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.readable)
        #expect(reopened.record(id)?.body == "输入中的最终版本，必须在进程退出后恢复。")
        #expect(!FileManager.default.fileExists(atPath: journal.path))
        #expect(SidebarNotebook(directory: root).record(id)?.body == "输入中的最终版本，必须在进程退出后恢复。")
    }

    @Test(arguments: [false, true])
    func deferredJournalReplayCommitsOnActivationAndRetainsDataAfterWriteFailure(blockPrimaryWrite: Bool) throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let firstDate = Date(timeIntervalSince1970: 1_735_689_600)
        let secondDate = firstDate.addingTimeInterval(86_400)
        let first = SidebarNotebook.Record(body: "第一天原正文", createdAt: firstDate,
            localDayKey: "2025-01-01", timeZoneIdentifier: "UTC")
        let second = SidebarNotebook.Record(body: "第二天原正文", createdAt: secondDate,
            localDayKey: "2025-01-02", timeZoneIdentifier: "UTC", joinsPrevious: true)
        let undated = SidebarNotebook.Record(body: "旧无日期正文", createdAt: firstDate,
            dateOrigin: .unknownLegacyDate)
        let task = SidebarNotebook.Record(body: "已完成的独立待办", kind: .task, createdAt: firstDate,
            isCompleted: true, completedAt: firstDate.addingTimeInterval(60),
            localDayKey: "2025-01-01", timeZoneIdentifier: "UTC")
        let writer = SidebarNotebook(directory: root)
        #expect(writer.edit { contents in
            contents.days = [
                .init(dateKey: "2025-01-01", timeZoneIdentifier: "UTC", firstEntryAt: firstDate, blocks: [first]),
                .init(dateKey: "2025-01-02", timeZoneIdentifier: "UTC", firstEntryAt: secondDate, blocks: [second])
            ]
            contents.undatedBlocks = [undated]
            contents.taskRecords = [task]
            contents.calculation = "2 + 3"
            contents.words = [.init(source: "paper", translation: "纸", language: "zh-Hans")]
        })
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let primaryBefore = try Data(contentsOf: primary)
        let recoveryBefore = try Data(contentsOf: recovery)
        for (id, text) in [(first.id, "第一天恢复的完整正文"), (second.id, "第二天最后输入的正文"),
                           (undated.id, "恢复后仍无日期的正文"), (task.id, "保留完成状态的待办新正文")] {
            #expect(writer.updateRecord(id, body: text))
        }
        let expected = writer.contents
        #expect(!writer.hasUnsavedChanges)
        let journalBefore = try Data(contentsOf: journal)
        let filesBefore = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()

        let reopened = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(reopened.readable && reopened.hasUnsavedChanges)
        #expect(reopened.contents == expected)
        #expect(try Data(contentsOf: primary) == primaryBefore)
        #expect(try Data(contentsOf: recovery) == recoveryBefore)
        #expect(try Data(contentsOf: journal) == journalBefore)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == filesBefore)

        if blockPrimaryWrite {
            let preserved = root.appendingPathComponent("primary-before-blocked-write.json")
            try FileManager.default.moveItem(at: primary, to: preserved)
            try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
            #expect(!reopened.activate())
            #expect(reopened.hasUnsavedChanges && reopened.issue != nil)
            #expect(reopened.contents == expected)
            #expect(try Data(contentsOf: journal) == journalBefore)
            #expect(try Data(contentsOf: recovery) == recoveryBefore)
            try FileManager.default.removeItem(at: primary)
            try FileManager.default.moveItem(at: preserved, to: primary)
        }

        #expect(reopened.activate())
        #expect(!reopened.hasUnsavedChanges && reopened.issue == nil)
        #expect(reopened.contents == expected)
        #expect(try JSONDecoder().decode(SidebarNotebook.Contents.self, from: Data(contentsOf: primary)) == expected)
        #expect(try JSONDecoder().decode(SidebarNotebook.Contents.self, from: Data(contentsOf: recovery)) == expected)
        #expect(!FileManager.default.fileExists(atPath: journal.path))
        let nextOpen = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(nextOpen.readable && !nextOpen.hasUnsavedChanges)
        #expect(nextOpen.contents == expected)
    }

    @Test func schemaOneMigrationKeepsUndatedSourceOrderAndOriginalBytes() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let openID = UUID(), doneID = UUID(), wordID = UUID()
        let legacy: [String: Any] = [
            "memo": "旧便签的完整正文\n第二行",
            "calculation": "(7 − 2) × 3 ÷ 2",
            "tasks": [
                ["id": openID.uuidString, "title": "未完成任务", "done": false],
                ["id": doneID.uuidString, "title": "已完成任务", "done": true]
            ],
            "words": [[
                "id": wordID.uuidString, "source": "rail", "translation": "栏杆",
                "language": "zh-Hans"
            ]]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: legacy, options: [.sortedKeys, .prettyPrinted])
        try bytes.write(to: root.appendingPathComponent("sidebar-notebook.json"))

        let migrated = SidebarNotebook(directory: root)
        #expect(migrated.readable && !migrated.hasUnsavedChanges)
        #expect(migrated.contents.undatedBlocks.map(\.body) == ["旧便签的完整正文\n第二行"])
        #expect(migrated.contents.undatedBlocks.allSatisfy { $0.dateOrigin == .unknownLegacyDate && $0.localDayKey == nil })
        #expect(migrated.record(openID)?.isCompleted == false)
        #expect(migrated.record(doneID)?.isCompleted == true)
        #expect(migrated.record(doneID)?.completedAt != nil)
        #expect(migrated.contents.calculation == "(7 − 2) × 3 ÷ 2")
        #expect(migrated.contents.words.first?.id == wordID)
        #expect(try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.v1-backup.json")) == bytes)

        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let converted = try Data(contentsOf: primary)
        let object = try #require(JSONSerialization.jsonObject(with: converted) as? [String: Any])
        #expect(object["schemaVersion"] as? Int == 6)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.contents.undatedBlocks.map(\.id) == migrated.contents.undatedBlocks.map(\.id))
        #expect(reopened.contents.calculation == migrated.contents.calculation)
        #expect(reopened.contents.words == migrated.contents.words)
        #expect(reopened.updateRecord(doneID, body: "修改后的旧待办"))
        #expect(reopened.setCompleted(doneID, completed: false))
        #expect(reopened.record(doneID)?.body == "修改后的旧待办")
        #expect(reopened.record(doneID)?.isCompleted == false)
        let afterLegacyEdit = SidebarNotebook(directory: root)
        #expect(afterLegacyEdit.record(doneID)?.body == "修改后的旧待办")
        #expect(afterLegacyEdit.record(doneID)?.isCompleted == false)
        #expect(try Data(contentsOf: primary) != converted)
    }

    @Test func schemaTwoMigrationSortsByCreationNotEditTimeAndUsesBackupToMarkUnknownDates() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let uncertainNoteID = UUID(), uncertainTaskID = UUID()
        let firstID = UUID(), secondID = UUID(), modernTaskID = UUID()
        let dayStart = Date(timeIntervalSince1970: 1_735_776_000) // 2025-01-01 UTC
        func row(_ id: UUID, _ body: String, _ kind: String, _ created: Date,
                 _ edited: Date, _ done: Bool = false) -> [String: Any] {
            [
                "id": id.uuidString, "body": body, "kind": kind,
                "createdAt": created.timeIntervalSinceReferenceDate,
                "updatedAt": edited.timeIntervalSinceReferenceDate,
                "isCompleted": done,
                "completedAt": done ? edited.timeIntervalSinceReferenceDate : NSNull()
            ]
        }
        let backup: [String: Any] = [
            "memo": "来自 V1 的旧正文",
            "tasks": [["id": uncertainTaskID.uuidString, "title": "来自 V1 的旧待办", "done": true]]
        ]
        let backupBytes = try JSONSerialization.data(withJSONObject: backup, options: [.sortedKeys])
        try backupBytes.write(to: root.appendingPathComponent("sidebar-notebook.v1-backup.json"))

        let source: [String: Any] = [
            "schemaVersion": 2,
            "activeRecordID": secondID.uuidString,
            "calculation": "保留计算草稿",
            "words": [[
                "id": UUID().uuidString, "source": "notebook", "translation": "记事本",
                "language": "zh-Hans"
            ]],
            "records": [
                row(secondID, "第二段", "note", dayStart.addingTimeInterval(7200), dayStart.addingTimeInterval(99_000)),
                row(uncertainTaskID, "来自 V1 的旧待办", "task", dayStart, dayStart, true),
                row(firstID, "第一段", "note", dayStart.addingTimeInterval(3600), dayStart.addingTimeInterval(100_000)),
                row(uncertainNoteID, "来自 V1 的旧正文", "note", dayStart, dayStart),
                row(modernTaskID, "新的待办", "task", dayStart.addingTimeInterval(3600), dayStart.addingTimeInterval(50_000))
            ]
        ]
        let bytes = try JSONSerialization.data(withJSONObject: source, options: [.sortedKeys])
        try bytes.write(to: root.appendingPathComponent("sidebar-notebook.json"))

        // A temporarily unreadable provenance file is not evidence that
        // the timestamp on a v2 record was captured when the text was written.
        let reference = root.appendingPathComponent("sidebar-notebook.v1-backup.json")
        let other = root.appendingPathComponent("shared")
        try FileManager.default.linkItem(at: reference, to: other)
        #expect(!SidebarNotebook(directory: root).readable)
        #expect(try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.json")) == bytes)
        try FileManager.default.removeItem(at: other)

        let migrated = SidebarNotebook(directory: root)
        #expect(migrated.readable)
        #expect(migrated.contents.undatedBlocks.map(\.id) == [uncertainNoteID])
        let dated = try #require(migrated.days.first)
        #expect(dated.blocks.map(\.id) == [firstID, secondID])
        #expect(dated.blocks.allSatisfy { $0.dateOrigin == .inferredFromTimestamp })
        #expect(migrated.record(uncertainTaskID)?.isCompleted == true)
        #expect(migrated.contents.calculation == "保留计算草稿")
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.v2-backup") }
        #expect(preserved.contains { (try? Data(contentsOf: $0)) == bytes })
        try FileManager.default.linkItem(at: reference, to: other)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.readable)
        #expect(reopened.contents.records.count == 5)
        #expect(reopened.days.first?.blocks.map(\.id) == [firstID, secondID])
    }

    @Test func dateAndTimezoneAreCapturedAndNeverRecomputedOnDecode() throws {
        let dayKey = "2025-01-01"
        let instant = Date(timeIntervalSince1970: 1_735_819_200)
        var contents = SidebarNotebook.Contents()
        contents.records = [
            SidebarNotebook.Record(body: "旅途中写下的内容", createdAt: instant,
                dateOrigin: .captured, localDayKey: dayKey, timeZoneIdentifier: "America/Los_Angeles")
        ]
        let data = try JSONEncoder().encode(contents)
        let decoded = try JSONDecoder().decode(SidebarNotebook.Contents.self, from: data)
        #expect(decoded.days.count == 1)
        #expect(decoded.days[0].dateKey == dayKey)
        #expect(decoded.days[0].timeZoneIdentifier == "America/Los_Angeles")
        #expect(decoded.days[0].blocks[0].localDayKey == dayKey)
        #expect(decoded.days[0].blocks[0].timeZoneIdentifier == "America/Los_Angeles")
    }

    @Test func changingTimeZoneWithoutChangingTheDateKeepsOneDateMarker() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let key = SidebarNotebook.localDayKey(for: now)
        let alternateZone = TimeZone.current.identifier == "America/Los_Angeles" ? "Asia/Shanghai" : "America/Los_Angeles"
        let old = SidebarNotebook.Record(body: "原时区的正文", createdAt: now.addingTimeInterval(-60),
            localDayKey: key, timeZoneIdentifier: alternateZone)
        var contents = SidebarNotebook.Contents()
        contents.records = [old]
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(contents).write(to: root.appendingPathComponent("sidebar-notebook.json"))
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateSidebarBody(old.id, body: "原时区的正文，新时区继续写"))
        #expect(notebook.record(old.id)?.body == "原时区的正文，新时区继续写")
        let today = notebook.days.filter { $0.dateKey == key }
        #expect(today.count == 1)
        #expect(today[0].timeZoneIdentifier == alternateZone)
        #expect(notebook.contents.writingSession?.timeZoneIdentifier == TimeZone.current.identifier)
    }

    @Test func travelAcrossDateLineKeepsCapturedLocalDatesAndChronologicalOrder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var components = DateComponents()
        components.year = 2025; components.month = 1; components.day = 2
        components.hour = 1
        let firstInstant = try #require(calendar.date(from: components))
        let secondInstant = firstInstant.addingTimeInterval(3600)
        let first = SidebarNotebook.Record(body: "UTC 日期", createdAt: firstInstant,
            localDayKey: "2025-01-02", timeZoneIdentifier: "UTC")
        let second = SidebarNotebook.Record(body: "旅行后的当地日期", createdAt: secondInstant,
            localDayKey: "2025-01-01", timeZoneIdentifier: "America/Los_Angeles")
        var contents = SidebarNotebook.Contents()
        contents.records = [first, second]
        try contents.validate()
        #expect(contents.days.map(\.dateKey) == ["2025-01-02", "2025-01-01"])
        #expect(contents.days.map(\.firstEntryAt) == [firstInstant, secondInstant])
        #expect(contents.days[0].blocks.first?.localDayKey == "2025-01-02")
        #expect(contents.days[1].blocks.first?.localDayKey == "2025-01-01")
    }

    @Test func searchCoversTheWholeTimelineAndDateBucketsStayOrderedAtScale() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        var contents = SidebarNotebook.Contents()
        var records: [SidebarNotebook.Record] = []
        let start = Date(timeIntervalSince1970: 1_735_689_600)
        for index in 0..<2_000 {
            let date = start.addingTimeInterval(Double(index / 2) * 86_400)
            let key = currentKey(date)
            records.append(.init(body: index == 1_997 ? "唯一检索词 Nearpane" : "历史段落 \(index)",
                createdAt: date, localDayKey: key, timeZoneIdentifier: TimeZone.current.identifier))
        }
        contents.records = records
        try contents.validate()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(contents).write(to: root.appendingPathComponent("sidebar-notebook.json"))
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.days.count == 1_000)
        #expect(notebook.days.map(\.dateKey) == notebook.days.map(\.dateKey).sorted())
        #expect(notebook.search("唯一检索词").map { $0.block.id } == [records[1_997].id])
        #expect(notebook.records.count == 2_000)
    }

    @Test func saveFailureKeepsInMemoryTextAndRetryRestoresDurableContent() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.ensureCurrentWritingBlock())
        #expect(notebook.updateRecord(id, body: "原先保存的正文"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        if FileManager.default.fileExists(atPath: journal.path) {
            try FileManager.default.removeItem(at: journal)
        }
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: false)
        #expect(!notebook.updateRecord(id, body: "保存失败期间的新文字也必须留在内存"))
        #expect(notebook.record(id)?.body == "保存失败期间的新文字也必须留在内存")
        #expect(notebook.hasUnsavedChanges && notebook.issue != nil)
        #expect(notebook.ensureCurrentWritingBlock() == id)
        #expect(notebook.hasUnsavedChanges && notebook.issue != nil)
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.removeItem(at: journal)
        #expect(notebook.retrySave())
        #expect(SidebarNotebook(directory: root).record(id)?.body == "保存失败期间的新文字也必须留在内存")
    }

    @Test(arguments: [false, true])
    func invalidTaskOffersOnlyVerifiedNotesWithoutChangingAnyProfileFile(hasBackup: Bool) async throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = SidebarNotebook(directory: root)
        try #require(writer.updateContinuousText("一段正文"))
        let id = try #require(writer.notebookRecords.first?.id)
        _ = try #require(writer.appendTaskBlock(body: "保密待办"))
        var broken = writer.contents
        broken.taskRecords[0].isCompleted = true
        try #require(writer.updateRecord(id, body: "一段正文及增量"))
        let expected = NotebookExport.Snapshot(notebook: writer).plainText
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let backup = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        try JSONEncoder().encode(broken).write(to: primary, options: .atomic)
        if !hasBackup { try FileManager.default.removeItem(at: backup) }
        let original = try Data(contentsOf: primary)
        let log = try Data(contentsOf: journal)
        let mirror = try? Data(contentsOf: backup)
        let before = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        let opened = SidebarNotebook(directory: root)
        #expect(!opened.readable && opened.recoveryAvailable == hasBackup)
        let isolated = try #require(opened.isolatedNotes)
        #expect(isolated.plainText == expected && !isolated.plainText.contains("保密待办"))
        #expect(!opened.updateContinuousText("不能写回"))
        if hasBackup {
            let scope = try #require(opened.recoveryScope)
            #expect(scope.contains("记事本（1 段）") && scope.contains("待办（1 项）"))
        }
        var refused = false
        opened.exportWriter.enqueue(isolated, to: primary, newFileOnly: true) { _ in refused = true }
        await opened.exportWriter.finish()
        #expect(refused)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == before)
        #expect(try Data(contentsOf: primary) == original)
        #expect(try Data(contentsOf: journal) == log)
        #expect((try? Data(contentsOf: backup)) == mirror)
        let destination = root.appendingPathComponent("导出.txt")
        opened.exportWriter.enqueue(isolated, to: destination, newFileOnly: true) { _ in Issue.record("Export failed") }
        await opened.exportWriter.finish()
        #expect(try String(contentsOf: destination, encoding: .utf8) == expected)
        if hasBackup {
            #expect(opened.recoverLastSavedCopy())
            #expect(opened.isolatedNotes == nil && opened.recoveryScope == nil)
            #expect(opened.continuousText == "一段正文及增量")
        }
    }

    @Test func ambiguousIDsInvalidNotesOrDamagedJournalSuppressPartialExport() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = SidebarNotebook(directory: root)
        try #require(writer.updateContinuousText("一段正文"))
        _ = try #require(writer.appendTaskBlock(body: "待办"))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        var broken = writer.contents
        broken.taskRecords[0].isCompleted = true
        var duplicate = broken
        duplicate.taskRecords[0].id = broken.days[0].blocks[0].id
        var badNotes = broken
        badNotes.days[0].blocks[0].isCompleted = true
        for uncertain in [duplicate, badNotes] {
            try JSONEncoder().encode(uncertain).write(to: primary, options: .atomic)
            #expect(SidebarNotebook(directory: root).isolatedNotes == nil)
        }
        try JSONEncoder().encode(broken).write(to: primary, options: .atomic)
        try Data("damaged journal".utf8).write(to: journal)
        #expect(SidebarNotebook(directory: root).isolatedNotes == nil)
    }

    @Test func recoveryIsExplicitAndNeverOverwritesTheUnreadableOriginal() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("恢复副本里的连续记事"))
        let id = try #require(notebook.appendTaskBlock(body: "恢复副本里的待办"))
        #expect(notebook.setCompleted(id, completed: true))
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let corrupt = Data("{ broken original bytes".utf8)
        try corrupt.write(to: primary, options: .atomic)

        let reopened = SidebarNotebook(directory: root)
        #expect(!reopened.readable && reopened.recoveryAvailable)
        #expect(reopened.recoverLastSavedCopy())
        #expect(reopened.continuousText == "恢复副本里的连续记事")
        #expect(reopened.record(id)?.body == "恢复副本里的待办")
        #expect(reopened.record(id)?.isCompleted == true)
        let preserved = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.unreadable-") }
        #expect(preserved.count == 1)
        #expect(try Data(contentsOf: try #require(preserved.first)) == corrupt)
        let nextLaunch = SidebarNotebook(directory: root)
        #expect(nextLaunch.record(id)?.body == "恢复副本里的待办")
        #expect(nextLaunch.continuousText == "恢复副本里的连续记事")
    }

    @Test(arguments: [false, true])
    func olderRecoveryKeepsUnmatchedNewDayEditsAndStillReplaysKnownText(missingPrimary: Bool) throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = SidebarNotebook(directory: root)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let backup = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let now = Date()
        try #require(writer.updateContinuousText("昨天", at: now.addingTimeInterval(-172_800)))
        let previous = try #require(writer.notebookRecords.first?.id)
        let staleBackup = try Data(contentsOf: backup)
        try #require(writer.updateContinuousText("昨天今天", at: now))
        let latest = try #require(writer.notebookRecords.last?.id)
        try #require(previous != latest)
        try #require(writer.updateRecord(previous, body: "昨天修订"))
        try #require(writer.updateRecord(latest, body: "今天晚些时候写下的正文"))
        let raw = try Data(contentsOf: journal)

        // Simulate a failed refresh of the recovery file followed by loss
        // of the primary. The new block reference has no base in the backup.
        try staleBackup.write(to: backup, options: .atomic)
        if missingPrimary { try FileManager.default.removeItem(at: primary) }
        else { try Data("{broken".utf8).write(to: primary, options: .atomic) }
        let before = try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
        let opened = SidebarNotebook(directory: root)
        try #require(!opened.readable && opened.recoveryAvailable)
        #expect(opened.issue?.contains("部分") == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == before)
        #expect(try Data(contentsOf: journal) == raw)
        #expect(try Data(contentsOf: backup) == staleBackup)

        try #require(opened.recoverLastSavedCopy())
        #expect(opened.hasPartialJournalRecovery && opened.continuousText == "昨天修订")
        #expect(opened.record(latest) == nil)
        let copies = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("sidebar-notebook.journal-preserved-") }
        let preserved = try #require(copies.first)
        #expect(copies.count == 1)
        #expect(try Data(contentsOf: preserved) == raw)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.hasPartialJournalRecovery && reopened.continuousText == "昨天修订")
        #expect(reopened.record(latest) == nil)
    }

    @Test func anOldRecoveryPromptCannotRollBackARepairedFileOrDiscardALaterJournal() throws {
        for changed in ["sidebar-notebook.json", "sidebar-notebook.recovery.json", "sidebar-notebook.journal-v2.jsonl"] {
            let root = directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let original = SidebarNotebook(directory: root)
            try #require(original.updateContinuousText("旧副本"))
            let primary = root.appendingPathComponent("sidebar-notebook.json")
            let valid = try Data(contentsOf: primary)
            try Data("{broken".utf8).write(to: primary, options: .atomic)
            let opened = SidebarNotebook(directory: root)
            try #require(opened.recoveryAvailable && !opened.readable)
            let source = root.appendingPathComponent(changed)
            let next = changed.hasSuffix(".jsonl") ? Data("later edit".utf8) : valid + Data(" ".utf8)
            try next.write(to: source, options: .atomic)
            #expect(!opened.recoverLastSavedCopy())
            #expect(!opened.readable)
            #expect(try Data(contentsOf: source) == next)
        }
    }

    @Test func anUnavailableJournalMustNotOpenAnOlderSnapshotForEditing() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = SidebarNotebook(directory: root)
        try #require(writer.updateContinuousText("已保存的记录"))
        let journal = root.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let target = root.appendingPathComponent("unavailable")
        try FileManager.default.createSymbolicLink(at: journal, withDestinationURL: target)
        let opened = SidebarNotebook(directory: root)
        #expect(!opened.readable && !opened.recoveryAvailable)
        #expect(!opened.updateContinuousText("不要覆盖"))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: journal.path) == target.path)
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func invalidRecoveryCopyDoesNotOfferOrPerformRecovery() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let recovery = root.appendingPathComponent("sidebar-notebook.recovery.json")
        let damagedPrimary = Data("{ original unreadable notebook".utf8)
        let damagedRecovery = Data("{ unreadable saved copy".utf8)
        try damagedPrimary.write(to: primary)
        try damagedRecovery.write(to: recovery)
        let notebook = SidebarNotebook(directory: root)
        #expect(!notebook.readable && !notebook.recoveryAvailable)
        #expect(!notebook.recoverLastSavedCopy())
        #expect(try Data(contentsOf: primary) == damagedPrimary)
        #expect(try Data(contentsOf: recovery) == damagedRecovery)
    }

    @Test func futureSchemaIsReadOnlyAndDoesNotDowngradeThePrimary() throws {
        let root = directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let future = Data(#"{"schemaVersion":99,"futureData":"keep exactly"}"#.utf8)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        try future.write(to: primary)
        let reopened = SidebarNotebook(directory: root)
        #expect(!reopened.readable)
        #expect(reopened.issue?.contains("更新版本") == true)
        #expect(try Data(contentsOf: primary) == future)
    }
    @Test func schemaThreeTasksMoveOnceWithIdentityMetadataAndOriginalBytesPreserved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-v3-split-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let instant = Date(timeIntervalSince1970: 1_770_000_000)
        let key = currentKey(instant)
        let note = SidebarNotebook.Record(body: "原有正文", createdAt: instant,
            localDayKey: key, timeZoneIdentifier: TimeZone.current.identifier)
        let task = SidebarNotebook.Record(body: "原有待办", kind: .task, createdAt: instant,
            isCompleted: true, completedAt: instant.addingTimeInterval(60),
            localDayKey: key, timeZoneIdentifier: TimeZone.current.identifier)
        let identity = UUID()
        let day = SidebarNotebook.Day(dateKey: key, timeZoneIdentifier: TimeZone.current.identifier,
            firstEntryAt: instant, blocks: [note, task])
        let dayObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode([day]))
        let legacy: [String: Any] = ["schemaVersion": 3, "notebookID": identity.uuidString,
            "days": dayObject, "undatedBlocks": [], "calculation": "2+3", "words": []]
        let bytes = try JSONSerialization.data(withJSONObject: legacy, options: [.sortedKeys])
        let file = root.appendingPathComponent("sidebar-notebook.json")
        try bytes.write(to: file)
        let preview = SidebarNotebook(directory: root, migrateOnLoad: false)
        #expect(preview.readable)
        #expect(try Data(contentsOf: file) == bytes)
        #expect(preview.notebookRecords.map(\.id) == [note.id])
        #expect(preview.taskRecords == [task])
        #expect(preview.activate())
        #expect(try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.v3-backup.json")) == bytes)
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.contents.notebookID == identity)
        #expect(reopened.notebookRecords == [note])
        #expect(reopened.taskRecords == [task])
        #expect(reopened.contents.calculation == "2+3")
        #expect(reopened.updateRecord(task.id, body: "任务正文单独更新"))
        #expect(SidebarNotebook(directory: root).record(task.id)?.body == "任务正文单独更新")
        #expect(reopened.notebookRecords == [note])
    }

}
