import Foundation
import Testing
@testable import NearpaneTray

struct FileArchiveIndexTests {
    private func file(_ name: String, from origin: String? = nil, id: UUID = UUID(),
                      savedAt: Date = .distantPast) -> SavedTrayFile {
        .init(id: id, url: URL(fileURLWithPath: "/saved/" + id.uuidString + "/" + name),
            savedAt: savedAt, importedFrom: origin.map { URL(fileURLWithPath: $0) })
    }

    @Test func delayedRetainedSearchCannotLabelOlderFilesWithTheNewReadRevision() async throws {
        let index = FileArchiveIndex()
        let oldFile = file("old report.txt"), newFile = file("new report.txt")
        let old = RetainedFileHistoryRead(revision: 1, inventory: .init(files: [oldFile], incomplete: true))
        let current = RetainedFileHistoryRead(revision: 2, inventory: .init(files: [newFile], incomplete: false))
        #expect(old.search("report") != current.search("report"))
        let first = try await current.snapshot(matching: "report", index: index)
        let delayed = try await old.snapshot(matching: "report", index: index)
        let repeated = try await current.snapshot(matching: "report", index: index)
        #expect(first.files == [newFile] && delayed.files == [oldFile] && repeated.files == [newFile])
        #expect(repeated.allIDs == [newFile.id])
    }

    @Test func searchKeepsInventoryOrderAndHiddenSelectionIdentities() async throws {
        let records = [file("报告 12.PDF"), file("notes.txt"), file("报告 2.pdf"), file("café.txt")]
        let index = FileArchiveIndex()
        let result = try await index.snapshot(files: records, revision: 1, query: "  报告 \n")
        #expect(result.files == [records[0], records[2]])
        #expect(result.order == [records[0].id, records[2].id])
        #expect(result.allIDs == Set(records.map(\.id)))
        let folded = try await index.snapshot(files: records, revision: 1, query: "CAFE")
        #expect(folded.files == [records[3]])
        let cleared = try await index.snapshot(files: records, revision: 1, query: " \n")
        #expect(cleared.files == records && cleared.order == records.map(\.id))
    }

    @Test func deletingRenamingAndChangingOriginsInvalidateOnlyTheCurrentInventory() async throws {
        let first = file("报告.pdf", from: "/Users/person/甲/资料/报告.pdf")
        let second = file("报告.pdf", from: "/Users/person/乙/资料/报告.pdf")
        let index = FileArchiveIndex()
        let before = try await index.snapshot(files: [first, second], revision: 1, query: "报告")
        #expect(before.originHints[first.id] == "甲/资料")
        #expect(before.originHints[second.id] == "乙/资料")

        let renamed = file("修订.pdf", from: first.importedFrom?.path, id: first.id)
        let afterRename = try await index.snapshot(files: [renamed, second], revision: 2, query: "报告")
        #expect(afterRename.files == [second] && afterRename.originHints.isEmpty)
        let afterDelete = try await index.snapshot(files: [renamed], revision: 3, query: "报告")
        #expect(afterDelete.files.isEmpty && afterDelete.allIDs == [first.id])
        let restored = file("修订.pdf", from: "/Users/person/丙/资料/报告.pdf", id: second.id)
        let withNewOrigin = try await index.snapshot(files: [renamed, restored], revision: 4, query: "")
        #expect(withNewOrigin.originHints[first.id] == "甲/资料/报告.pdf")
        #expect(withNewOrigin.originHints[second.id] == "丙/资料/报告.pdf")
    }

    @Test func visibleVersionCodeAndSourceSearchPreserveOrderAndIdentity() async throws {
        let source = "/Users/person/Work/Reports/report.txt"
        let first = file("report.txt", from: source, id: UUID(uuidString: "A6D10000-0000-0000-0000-000000000014")!)
        let second = file("report.txt", from: source, id: UUID(uuidString: "B7E10000-0000-0000-0000-000000000025")!)
        let third = file("report.txt", from: "/Users/person/Work/Other/report.txt")
        let unrelated = file("A6D014.txt", from: "/Users/person/Work/Other/A6D014.txt")
        let unique = file("notes.txt", from: "/Users/person/Work/Reports/notes.txt")
        let legacy = file("legacy.txt")
        let records = [third, second, unrelated, first, unique, legacy]
        let index = FileArchiveIndex()
        for query in ["#A6D014", "a6d014", "  #a6d014  "] {
            let result = try await index.snapshot(files: records, revision: 1, query: query)
            #expect(result.order == [first.id])
            #expect(result.allIDs == Set(records.map(\.id)))
            #expect(result.originHints[first.id]?.hasPrefix("#A6D014 · ") == true)
        }
        let directory = try await index.snapshot(files: records, revision: 1, query: "Reports")
        #expect(directory.order == [second.id, first.id, unique.id])
        let path = try await index.snapshot(files: records, revision: 1, query: "/Users/person/Work/Other")
        #expect(path.order == [third.id, unrelated.id])
        let missing = try await index.snapshot(files: records, revision: 1, query: "/saved/")
        #expect(missing.files.isEmpty)
        let renamed = file("renamed.txt", from: source, id: first.id)
        let changed = [third, second, unrelated, renamed, unique, legacy]
        let refreshed = try await index.snapshot(files: changed, revision: 2, query: "#A6D014")
        #expect(refreshed.files.isEmpty)
        let cleared = try await index.snapshot(files: changed, revision: 2, query: "")
        #expect(cleared.files == changed && cleared.order == changed.map(\.id))
    }

    @Test func completeUUIDFallbackAndShortCodeCollisionNeverSelectAnArbitraryRecord() async throws {
        let a = file("report.txt", from: "/Work/Reports/report.txt", id: UUID(uuidString: "ABC10000-0000-0000-0000-000000000123")!)
        let b = file("report.txt", from: "/Work/Reports/report.txt", id: UUID(uuidString: "ABC20000-0000-0000-0000-000000000123")!)
        let c = file("other.txt", from: "/Work/Notes/other.txt", id: UUID(uuidString: "ABC30000-0000-0000-0000-000000000123")!)
        let d = file("other.txt", from: "/Work/Notes/other.txt")
        let e = file("third.txt", from: "/Work/Third/third.txt", id: UUID(uuidString: "ABC40000-0000-0000-0000-000000000123")!)
        let f = file("third.txt", from: "/Work/Third/third.txt")
        let records = [c, b, f, a, d, e]
        let index = FileArchiveIndex()
        let full = try await index.snapshot(files: records, revision: 1, query: "#" + a.id.uuidString.lowercased())
        #expect(full.order == [a.id])
        let short = try await index.snapshot(files: records, revision: 1, query: "#ABC123")
        #expect(short.order == [c.id, e.id])
        #expect(short.allIDs == Set(records.map(\.id)))
    }

    @Test func sameSourceVersionsExposeTheLatestCopyAndSecondPrecisionOnlyForMinuteCollisions() async throws {
        let minute = Date(timeIntervalSince1970: 1_700_000_000)
        let source = "/work/Reports/report.txt"
        let newestSameMinute = file("report.txt", from: source,
            id: UUID(uuidString: "A0000000-0000-0000-0000-000000000001")!, savedAt: minute.addingTimeInterval(30))
        let middle = file("report.txt", from: source,
            id: UUID(uuidString: "B0000000-0000-0000-0000-000000000002")!, savedAt: minute.addingTimeInterval(20))
        let oldest = file("report.txt", from: source,
            id: UUID(uuidString: "C0000000-0000-0000-0000-000000000003")!, savedAt: minute.addingTimeInterval(5))
        let newestNextMinute = file("report.txt", from: source,
            id: UUID(uuidString: "D0000000-0000-0000-0000-000000000004")!, savedAt: minute.addingTimeInterval(65))
        let otherSource = file("report.txt", from: "/work/Other/report.txt",
            id: UUID(uuidString: "E0000000-0000-0000-0000-000000000005")!, savedAt: minute.addingTimeInterval(80))
        let records = [otherSource, newestNextMinute, newestSameMinute, middle, oldest]
        let index = FileArchiveIndex()
        let snapshot = try await index.snapshot(files: records, revision: 1, query: "report.txt")
        #expect(snapshot.latestVersionIDs == [newestNextMinute.id])
        #expect(snapshot.preciseTimestampIDs == Set([newestSameMinute.id, middle.id, oldest.id]))
        let olderOnly = try await index.snapshot(files: records, revision: 1, query: "#B00002")
        #expect(olderOnly.files == [middle])
        #expect(olderOnly.latestVersionIDs == [newestNextMinute.id])
        #expect(olderOnly.preciseTimestampIDs == Set([newestSameMinute.id, middle.id, oldest.id]))
    }

    @Test func latestRequiresKnownSharedOriginAndUniqueLatestTimestamp() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let same = "/Work/Reports/report.txt"
        let a = file("report.txt", from: same, savedAt: date)
        let b = file("report.txt", from: same, savedAt: date)
        let renamed = file("report.txt", from: "/Work/Reports/other.txt", savedAt: date.addingTimeInterval(30))
        let legacyA = file("report.txt", savedAt: date)
        let legacyB = file("report.txt", savedAt: date.addingTimeInterval(45))
        let index = FileArchiveIndex()
        let tied = try await index.snapshot(files: [legacyB, renamed, b, a, legacyA], revision: 1, query: "")
        #expect(tied.latestVersionIDs.isEmpty)
        #expect(tied.preciseTimestampIDs == [a.id, b.id])
        let latest = file("report.txt", from: same, savedAt: date.addingTimeInterval(10))
        let resolved = try await index.snapshot(files: [legacyB, renamed, latest, b, a, legacyA], revision: 2, query: "")
        #expect(resolved.latestVersionIDs == [latest.id])
        #expect(resolved.allIDs.count == 6)
    }

    @Test func refreshWithUnchangedRecordsAndRepeatedQueriesPreservesEveryResult() async throws {
        let records = [file("report.pdf", from: "/work/A/report.pdf"),
                       file("report.pdf", from: nil), file("other.txt")]
        let index = FileArchiveIndex()
        let first = try await index.snapshot(files: records, revision: 1, query: "REPORT")
        for revision in 1...5 {
            let result = try await index.snapshot(files: records, revision: UInt64(revision), query: " REPORT ")
            #expect(result.files == first.files && result.order == first.order)
            #expect(result.originHints == first.originHints && result.allIDs == first.allIDs)
        }
    }

    @Test @MainActor func unchangedInventoryRefreshRetainsItsRevisionWhileDiagnosticsAndChangesStillPublish() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("Alpha.txt")
        let bytes = Data("unchanged original".utf8)
        try bytes.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let module = FileTrayModule(store: store)
        await module.refresh()
        #expect(module.archiveRevision == 0)

        let saved = try await store.save(source)
        await module.refresh()
        let revision = module.archiveRevision
        let original = try await module.archiveSnapshot(matching: "Alpha")
        #expect(revision > 0 && original.order == [saved.id])
        for _ in 0..<3 { await module.refresh() }
        #expect(module.archiveRevision == revision)
        #expect(try await module.archiveSnapshot(matching: "Alpha").files == original.files)

        // A malformed additional directory changes the warning, not the
        // healthy inventory. Clearing that warning must also remain visible.
        let malformed = store.root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: malformed, withIntermediateDirectories: false)
        try Data("one".utf8).write(to: malformed.appendingPathComponent("one.txt"))
        try Data("two".utf8).write(to: malformed.appendingPathComponent("two.txt"))
        await module.refresh()
        #expect(module.readIssue != nil && module.archiveRevision == revision)
        #expect(module.archivedFiles == original.files)
        try fm.removeItem(at: malformed)
        await module.refresh()
        #expect(module.readIssue == nil && module.archiveRevision == revision)

        let renamed = try await store.rename(saved, to: "Beta.txt")
        await module.refresh()
        #expect(module.archiveRevision == revision + 1)
        #expect(try await module.archiveSnapshot(matching: "Alpha").files.isEmpty)
        #expect(try await module.archiveSnapshot(matching: "Beta").order == [renamed.id])
        await module.refresh()
        #expect(module.archiveRevision == revision + 1)
        #expect(try Data(contentsOf: source) == bytes)
    }

    @Test func cancelledSearchCannotReplaceOrPoisonTheNextSearch() async throws {
        let records = [file("first.txt"), file("next.txt")]
        let index = FileArchiveIndex()
        _ = try await index.snapshot(files: records, revision: 1, query: "first")
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await index.snapshot(files: [], revision: 2, query: "missing")
        }
        do { _ = try await cancelled.value; Issue.record("A cancelled search produced content") }
        catch is CancellationError { }
        let next = try await index.snapshot(files: records, revision: 1, query: "next")
        #expect(next.files == [records[1]])
        #expect(next.allIDs == Set(records.map(\.id)))
    }
}
