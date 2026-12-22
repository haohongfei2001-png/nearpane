import Foundation
import Testing
@testable import NearpaneTray

struct FileOriginTests {
    @Test func collectionTimeIdentifiesDifferentYearsWithoutChangingTheRecord() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = SavedTrayFile(id: UUID(), url: URL(fileURLWithPath: "/saved/report.txt"), savedAt: date)
        let nextYear = SavedTrayFile(id: UUID(), url: first.url, savedAt: date.addingTimeInterval(366 * 24 * 60 * 60))
        #expect(first.boardImportTime(precise: false) != nextYear.boardImportTime(precise: false))
        #expect(first.collectionDescription.hasPrefix("收录时间："))
        #expect(first.savedAt == date && first.importedFrom == nil)
    }

    @Test func sameSecondVersionsKeepTheirDistinctCodesBesideHumanMetadata() async throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let source = URL(fileURLWithPath: "/source/report.txt")
        let files = [0.1, 0.8, 2.0].map {
            SavedTrayFile(id: UUID(), url: source, savedAt: date.addingTimeInterval($0), importedFrom: source)
        }
        let snapshot = try await FileArchiveIndex().snapshot(files: files, revision: 1, query: "")
        #expect(snapshot.preciseTimestampIDs == Set(files.map(\.id)))
        #expect(snapshot.ambiguousTimestampIDs == [files[0].id, files[1].id])
        #expect(files[0].boardImportTime(precise: true) != files[2].boardImportTime(precise: true))
        let codes = files.compactMap { $0.visibleRecordCode(in: snapshot.originHints[$0.id]) }
        #expect(Set(codes).count == 3)
    }

    @Test func compactOriginSeparatesTheExactDisplayedCodeFromDirectoryText() throws {
        let id = try #require(UUID(uuidString: "A8F40000-0000-0000-0000-0000000000B3"))
        let file = SavedTrayFile(id: id, url: URL(fileURLWithPath: "/saved/report.txt"),
            savedAt: .distantPast, importedFrom: URL(fileURLWithPath: "/work/Reports/report.txt"))
        #expect(file.boardOrigin(in: "#A8F0B3 · Very long directory/Reports") ==
            FileBoardOrigin(code: "#A8F0B3", source: "Very long directory/Reports"))
        #expect(file.boardOrigin(in: "#" + id.uuidString + " · Reports") ==
            FileBoardOrigin(code: "#" + id.uuidString, source: "Reports"))
        #expect(file.boardOrigin(in: "#not-a-record-code") ==
            FileBoardOrigin(code: nil, source: "#not-a-record-code"))
        #expect(file.boardOrigin(in: "客户甲/资料") ==
            FileBoardOrigin(code: nil, source: "客户甲/资料"))
    }

    @Test func removingOnePrefixCollisionDoesNotRelabelOtherVersions() {
        let url = URL(fileURLWithPath: "/work/季度报告.txt")
        let files = ["11111AAA-0000-0000-0000-000000000001", "11111BBB-0000-0000-0000-000000000002",
                     "22222CCC-0000-0000-0000-000000000003"].map {
            SavedTrayFile(id: UUID(uuidString: $0)!, url: url, savedAt: .distantPast, importedFrom: url)
        }
        let before = SavedTrayFile.originHints(in: files)
        let after = SavedTrayFile.originHints(in: Array(files.dropFirst()))
        #expect(Set(before.values).count == 3 && Set(after.values).count == 2)
        for item in files.dropFirst() { #expect(after[item.id] == before[item.id]) }
    }

    @Test func samePathAndTimestampHaveStableDistinctVersionHintsEvenWithAPrefixCollision() async throws {
        let source = URL(fileURLWithPath: "/work/季度报告.txt")
        let records = ["11111111-0000-0000-0000-000000000001", "11111111-0000-0000-0000-000000000002"]
            .map { SavedTrayFile(id: UUID(uuidString: $0)!, url: source, savedAt: .distantPast, importedFrom: source) }
        let hints = SavedTrayFile.originHints(in: records)
        #expect(Set(hints.values).count == 2)
        #expect(SavedTrayFile.originHints(in: Array(records.reversed())) == hints)
        let snapshot = try await FileArchiveIndex().snapshot(files: records, revision: 1, query: "季度")
        #expect(snapshot.originHints == hints)
        let labels = records.compactMap { file in hints[file.id].map { file.accessibleOrigin($0) } }
        #expect(Set(labels).count == 2 && labels.allSatisfy { $0.contains(source.path) })
    }

    @Test func fiveVersionsKeepTheirLabelsAcrossFilteringRestartAndRemovingOneCopy() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("report.txt")
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        var records: [SavedTrayFile] = []
        for version in 1...5 {
            try Data("v\(version)".utf8).write(to: source)
            records.append(try await store.save(source))
        }
        let hints = SavedTrayFile.originHints(in: records)
        #expect(Set(hints.values).count == 5)
        let reopened = TrayFileStore(root: store.root)
        let files = try await reopened.recent()
        let filtered = try await FileArchiveIndex().snapshot(files: files, revision: 1, query: "report")
        #expect(filtered.originHints == hints && filtered.files.count == 5)
        let removed = records[2]
        let outside = root.appendingPathComponent("moved.txt")
        try await reopened.trash(removed) { try FileManager.default.moveItem(at: $0, to: outside) }
        let remaining = try await reopened.recent()
        let reduced = SavedTrayFile.originHints(in: remaining)
        #expect(remaining.count == 4 && reduced[removed.id] == nil)
        for file in remaining { #expect(reduced[file.id] == hints[file.id]) }
        #expect(try Data(contentsOf: source) == Data("v5".utf8))
    }

    @Test func equalSizeSameNamedImportsRetainDistinctRealOriginsAcrossRestartAndRename() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = ["客户甲/资料", "客户乙/资料"].map {
            root.appendingPathComponent($0, isDirectory: true).appendingPathComponent("报告.txt")
        }
        let payloads = [Data("first record".utf8), Data("other record".utf8)]
        #expect(payloads[0].count == payloads[1].count)
        for (source, payload) in zip(sources, payloads) {
            try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
            try payload.write(to: source)
        }
        let directory = root.appendingPathComponent("files")
        let store = TrayFileStore(root: directory)
        let first = try await store.save(sources[0]), second = try await store.save(sources[1])
        #expect(first.id != second.id && first.url.lastPathComponent == second.url.lastPathComponent)
        let records = try await TrayFileStore(root: directory).recent()
        let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        #expect(byID[first.id]?.importedFrom == sources[0].standardizedFileURL)
        #expect(byID[second.id]?.importedFrom == sources[1].standardizedFileURL)
        let hints = SavedTrayFile.originHints(in: records)
        #expect(hints[first.id] == "客户甲/资料")
        #expect(hints[second.id] == "客户乙/资料")
        #expect(try Data(contentsOf: first.url) == payloads[0])
        #expect(try Data(contentsOf: second.url) == payloads[1])

        let renamed = try await store.rename(first, to: "修订报告.txt")
        #expect(renamed.importedFrom == sources[0].standardizedFileURL)
        try FileManager.default.removeItem(at: sources[0])
        let afterSourceRemoval = try await TrayFileStore(root: directory).inventory()
        let reopened = try #require(afterSourceRemoval.files.first { $0.id == first.id })
        #expect(!afterSourceRemoval.incomplete && reopened.importedFrom == sources[0].standardizedFileURL)
        #expect(reopened.url.lastPathComponent == "修订报告.txt" && reopened.savedAt == first.savedAt)
        #expect(try Data(contentsOf: reopened.url) == payloads[0])
    }

    @Test func oldRecordsWithAndWithoutSidecarsRemainReadableWithoutInventedOrigins() async throws {
        struct LegacyMetadata: Encodable { let name: String; let savedAt: Date }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ids = [UUID(), UUID()], date = Date(timeIntervalSince1970: 1_700_000_000)
        for id in ids {
            let directory = root.appendingPathComponent(id.uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("retained legacy copy".utf8).write(to: directory.appendingPathComponent("资料.txt"))
        }
        try JSONEncoder().encode(LegacyMetadata(name: "资料.txt", savedAt: date))
            .write(to: root.appendingPathComponent(".nearpane-record-" + ids[0].uuidString + ".json"))
        let store = TrayFileStore(root: root)
        let inventory = try await store.inventory()
        #expect(!inventory.incomplete && inventory.files.count == 2)
        #expect(inventory.files.allSatisfy { $0.importedFrom == nil && $0.originDescription == nil })
        #expect(inventory.files.first { $0.id == ids[0] }?.savedAt == date)
        let legacyHints = Set(SavedTrayFile.originHints(in: inventory.files).values)
        #expect(legacyHints.count == 2 && legacyHints.allSatisfy { $0.contains("来源未记录") })
        let old = try #require(inventory.files.first { $0.id == ids[0] })
        _ = try await store.rename(old, to: "旧资料.txt")
        #expect(try await store.recent().first { $0.id == ids[0] }?.importedFrom == nil)
    }

    @Test func originHintsOnlyDisambiguateCollidingNamesAndPreserveOriginalNameAfterRename() {
        func record(_ savedName: String, from path: String?) -> SavedTrayFile {
            .init(id: UUID(), url: URL(fileURLWithPath: "/saved/" + savedName), savedAt: .distantPast,
                importedFrom: path.map { URL(fileURLWithPath: $0) })
        }
        let first = record("计划.pdf", from: "/Users/person/Work/客户甲/资料/初稿.pdf")
        let second = record("计划.pdf", from: "/Users/person/Work/客户乙/资料/计划.pdf")
        let legacy = record("计划.pdf", from: nil)
        let single = record("unique.pdf", from: "/Users/person/Downloads/unique.pdf")
        let hints = SavedTrayFile.originHints(in: [first, second, legacy, single])
        #expect(hints[first.id] == "客户甲/资料/初稿.pdf")
        #expect(hints[second.id] == "客户乙/资料" && hints[legacy.id] == "来源未记录")
        #expect(hints[single.id] == nil)
    }
}
