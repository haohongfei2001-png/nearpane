import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct RetainedHistoryAvailabilityTests {
    @Test func oneMultilineTaskCannotImpersonateAnotherCompletedTask() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        _ = try #require(book.appendTaskBlock(body: "买米\n\n✓ 交费"))
        let snapshot = RetainedWritingReadback(contents: book.contents, tasks: true)
        #expect(snapshot.text == "○ 买米\n    \n    ✓ 交费")
    }

    @Test(arguments: ["", "\n", "\r\n", "\u{2028}"])
    func disabledNotesSeparateDaysForReadingCopyAndSearch(_ ending: String) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        var contents = SidebarNotebook.Contents()
        let first = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        contents.records = ["到款 10" + ending, "", "20 元待核"].enumerated().map { index, text in
            let date = first.addingTimeInterval(Double(index) * 86_400)
            return SidebarNotebook.Record(body: text, createdAt: date,
                localDayKey: SidebarNotebook.localDayKey(for: date, timeZone: zone),
                timeZoneIdentifier: zone.identifier, joinsPrevious: true)
        }
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        let bytes = try JSONEncoder().encode(contents)
        try bytes.write(to: primary)
        let ordinary = RetainedWritingReadback(contents: contents, tasks: false)
        let isolated = try RetainedWritingReadback(isolated: NotebookExport.isolated(from: primary, journals: []),
                                                    tasks: false)
        for item in [ordinary, isolated] {
            #expect(item.text == "到款 10" + (ending.isEmpty ? "\n" : ending) + "20 元待核")
            #expect(NotebookTextSearch.ranges(in: item.text, query: "1020")?.isEmpty == true)
            if ending != "\u{2028}" {
                #expect(NotebookTextSearch.ranges(in: item.text, query: "10\n20")?.count == 1)
            }
        }
        #expect(try Data(contentsOf: primary) == bytes)
    }

    @Test(arguments: ["clean", "badTasks", "badNotes", "retiredField", "ambiguous", "verifiedEmptyNotes"], [false, true])
    func disabledWritingHistoryShowsOnlyTheCompleteHealthyCollection(_ damage: String, alreadyLoaded: Bool) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let source = SidebarNotebook(directory: root)
        try #require(source.updateContinuousText("独立健康笔记"))
        _ = try #require(source.appendTaskBlock(body: "未完成任务"))
        let completed = try #require(source.appendTaskBlock(body: "已完成任务"))
        try #require(source.setCompleted(completed, completed: true))
        try #require(source.retrySave())
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: primary)) as? [String: Any])
        switch damage {
        case "badTasks": json["taskRecords"] = "cannot decode the entire task collection"
        case "badNotes": json["days"] = "cannot decode the entire notes collection"
        case "retiredField": json["calculation"] = ["invalid retired value"]
        case "ambiguous":
            let days = try #require(json["days"] as? [[String: Any]])
            let blocks = try #require(days.first?["blocks"] as? [[String: Any]])
            let id = try #require(blocks.first?["id"] as? String)
            var tasks = try #require(json["taskRecords"] as? [[String: Any]])
            tasks[0]["id"] = id
            json["taskRecords"] = tasks
        case "verifiedEmptyNotes":
            json["days"] = []
            json["undatedBlocks"] = []
            json["taskRecords"] = "bad tasks"
        default: break
        }
        let bytes = try JSONSerialization.data(withJSONObject: json)
        try bytes.write(to: primary, options: .atomic)
        let modules = EmbeddedModules(support: root, testSession: root)
        if alreadyLoaded {
            // Another writing surface may already own the (protected) model.
            // Opening disabled history may not recreate or enable it.
            #expect(modules.notebook.readable == (damage == "clean"))
        }
        let names = Set(try fm.contentsOfDirectory(atPath: root.path))
        let requested: Set<String> = [BuiltinCatalog.memo, BuiltinCatalog.tasks]
        #expect(await RetainedModuleHistory.available(in: modules, disabled: requested) == requested)
        if ["badNotes", "ambiguous"].contains(damage) {
            await #expect(throws: (any Error).self) { _ = try await modules.retainedWritingHistory(tasks: false) }
        } else {
            let notes = try await modules.retainedWritingHistory(tasks: false)
            #expect(notes.text == (damage == "verifiedEmptyNotes" ? "" : "独立健康笔记"))
            #expect(notes.incomplete == (damage != "clean"))
            if damage != "clean" { #expect(notes.warning?.contains("完整核验") == true) }
        }
        if ["badTasks", "ambiguous", "verifiedEmptyNotes"].contains(damage) {
            await #expect(throws: (any Error).self) { _ = try await modules.retainedWritingHistory(tasks: true) }
        } else {
            let tasks = try await modules.retainedWritingHistory(tasks: true)
            #expect(tasks.text == "○ 未完成任务\n\n✓ 已完成任务")
            #expect(tasks.incomplete == (damage != "clean"))
            if damage != "clean" { #expect(tasks.warning?.contains("完整核验") == true) }
        }
        #expect(try Data(contentsOf: primary) == bytes)
        #expect(try Set(fm.contentsOfDirectory(atPath: root.path)) == names)
        #expect(!modules.hasPendingWriting)
    }

    @Test(arguments: ["clean", "damagedJournal", "partialCheckpoint"])
    func incompleteEmptyWritingHistoryKeepsItsWarningReachableWithoutChangingFiles(_ scenario: String) async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("retained-history-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }

        var contents = SidebarNotebook.Contents()
        contents.partialJournalRecovery = scenario == "partialCheckpoint"
        let primary = directory.appendingPathComponent("sidebar-notebook.json")
        let journal = directory.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let primaryBytes = try JSONEncoder().encode(contents)
        let journalBytes = scenario == "damagedJournal" ? Data("{ unfinished journal entry".utf8) : Data()
        try primaryBytes.write(to: primary)
        try journalBytes.write(to: journal)

        let modules = EmbeddedModules(support: directory, testSession: directory)
        let originalNames = Set(try manager.contentsOfDirectory(atPath: directory.path))
        let saved = try await modules.retainedNotebookContents()
        let partial = scenario != "clean"
        #expect(saved.records.isEmpty && saved.partialJournalRecovery == partial)

        // Show only the disabled modules requested by the management page.
        // Neither probing nor opening the read-only data needs a live writer.
        let requestedSets: [Set<String>] = [[], [BuiltinCatalog.memo], [BuiltinCatalog.tasks],
                                           [BuiltinCatalog.memo, BuiltinCatalog.tasks]]
        for requested in requestedSets {
            let available = await RetainedModuleHistory.available(in: modules, disabled: requested)
            #expect(available == (partial ? requested : []))
        }
        #expect(try Data(contentsOf: primary) == primaryBytes)
        #expect(try Data(contentsOf: journal) == journalBytes)
        #expect(try Set(manager.contentsOfDirectory(atPath: directory.path)) == originalNames)
    }
}
