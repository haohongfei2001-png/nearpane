import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct RetainedHistoryAvailabilityTests {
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
