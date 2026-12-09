import Foundation
import Testing
@testable import NearpaneTray

struct FileArchiveIndexTests {
    private func file(_ name: String, from origin: String? = nil, id: UUID = UUID()) -> SavedTrayFile {
        .init(id: id, url: URL(fileURLWithPath: "/saved/" + id.uuidString + "/" + name),
            savedAt: .distantPast, importedFrom: origin.map { URL(fileURLWithPath: $0) })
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
