import Foundation
import Testing
@testable import SaytileKit
@testable import NearpaneVoice

@MainActor @Suite struct VoiceBrowserTests {
    private func append(_ store: SaytileStore, _ second: Int, _ text: String) async throws -> UUID {
        let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(second)))
        let ticket = try await store.beginRecognition(recordingID: row.id)
        _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
        try await store.finishRecording(id: row.id)
        return row.id
    }

    @Test func currentBodyExcludesRevisionsAndDraftsIncludingSingleCharactersAndJoinedWords() async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let id = try await append(store, 100, "旧词")
        _ = try await store.saveEdit(recordingID: id, text: "First")
        _ = try await append(store, 101, "second")
        try await store.saveDraft(recordingID: id, text: "草稿")
        try await store.setPinned(recordingID: id, pinned: true)
        try await store.close()
        let module = VoiceModule(directory: root)
        #expect(!module.archiveLocation.includeHistory)
        for query in ["旧", "旧词", "草稿"] {
            let body = try await module.archivePage(.latest, query: query, includeHistory: false)
            #expect(body.rows.isEmpty)
            let history = try await module.archivePage(.latest, query: query, includeHistory: true)
            #expect(history.rows.count == 1 && history.rows.first?.matchedHistoricalText == true)
            #expect(VoiceArchiveHit.next(in: history, after: nil, backwards: false) == nil)
        }
        for query in ["F", "  Ｆ\t", "rst Sec", "rＳＴ　Ｓｅc"] {
            let joined = try await module.archivePage(.latest, query: query, pinnedOnly: true, includeHistory: false)
            let row = try #require(joined.rows.first)
            #expect(!row.matchedHistoricalText && row.document.text == "First second")
            #expect(VoiceArchiveHit.next(in: joined, after: nil, backwards: false)?.id == row.id)
        }
    }

    @Test func foldedSearchPreservesOriginalWidthsRangesAndHistoryScope() async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let id = try await append(store, 100, "ＯｌＤ版本")
        _ = try await store.saveEdit(recordingID: id, text: "🪴ＭiＸ１　mix1")
        try await store.saveDraft(recordingID: id, text: "ＤＲＡＦＴ％_")
        try await store.close()
        let module = VoiceModule(directory: root)
        module.archiveLocation.query = " \n Ｍix１\t"
        let body = try await module.archivePage(.latest, query: module.archiveLocation.query, includeHistory: false)
        #expect(body.query == module.archiveLocation.searchText && body.query == "Mix1")
        #expect(body.rows.first?.document.text == "🪴ＭiＸ１　mix1")
        let first = try #require(VoiceArchiveHit.next(in: body, after: nil, backwards: false))
        #expect(first.range == NSRange(location: 2, length: 4))
        let next = try #require(VoiceArchiveHit.next(in: body, after: first, backwards: false))
        #expect(next.range == NSRange(location: 7, length: 4))
        #expect(VoiceArchiveHit.next(in: body, after: next, backwards: true) == first)
        let spaced = try await module.archivePage(.latest, query: "1 mix", includeHistory: false)
        #expect(VoiceArchiveHit.next(in: spaced, after: nil, backwards: false)?.range.location == 5)
        for query in [" old版本\n", "draft%_　"] {
            let history = try await module.archivePage(.latest, query: query, includeHistory: true)
            #expect(history.rows.first?.matchedHistoricalText == true)
            let current = try await module.archivePage(.latest, query: query, includeHistory: false)
            #expect(current.rows.isEmpty)
        }
        module.archiveLocation.query = " \t　"
        #expect(module.archiveLocation.searchText.isEmpty)
    }

    @Test func searchWalksUTF16RangesInsideLongParagraphsAndSkipsEarlierHistoryOnlyRows() async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        _ = try await append(store, 100, "查找")
        let before = String(repeating: "🪴前文", count: 450)
        _ = try await append(store, 300, before + "查找甲查找乙")
        let edited = try await append(store, 500, "查找")
        _ = try await store.saveEdit(recordingID: edited, text: "修订")
        try await store.close()
        let module = VoiceModule(directory: root)
        let page = try await module.archivePage(.latest, query: "查找", includeHistory: true)
        try #require(page.rows.count == 3)
        let first = try #require(VoiceArchiveHit.next(in: page, after: nil, backwards: false))
        #expect(first.id == page.rows[1].id && first.range == NSRange(location: before.utf16.count, length: 2))
        let second = try #require(VoiceArchiveHit.next(in: page, after: first, backwards: false))
        #expect(second.id == first.id && second.range.location == first.range.location + 3)
        let third = try #require(VoiceArchiveHit.next(in: page, after: second, backwards: false))
        #expect(third.id == page.rows[2].id)
        #expect(VoiceArchiveHit.next(in: page, after: third, backwards: true) == second)
        #expect(VoiceArchiveHit.next(in: page, after: second, backwards: true) == first)
        #expect(VoiceArchiveHit.next(in: page, after: first, backwards: true) == nil)
    }

    @Test func scrollBatchesKeepOverlapPreserveTheBookmarkAndRetainOnlyMissingEditors() async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        for index in 1...104 {
            _ = try await append(store, index * 100, "语音 \(index)")
        }
        try await store.close()
        let module = VoiceModule(directory: root)
        var location = VoiceArchiveLocation()
        let all = try await module.archivePage(.latest, query: "", limit: 128).rows
        try #require(all.count == 104)
        var page = try await module.archivePage(.latest, query: "")
        #expect(page.rows.map(\.id) == all.prefix(24).map(\.id))
        for older in [true, true, true, true, false, false] {
            let anchor = try #require(older ? page.rows.last : page.rows.first)
            location.remember(anchor.id, inset: 2.75)
            location.extend(page, older: older)
            let next = try await module.archivePage(location.window, query: "", limit: location.limit)
            location.reconcile(next)
            #expect(location.anchor == anchor.id && location.inset == 2.75)
            #expect(next.rows.count <= 72 && next.rows != page.rows)
            let ids = next.rows.map(\.id)
            let start = try #require(all.firstIndex { $0.id == ids.first })
            #expect(ids == all.dropFirst(start).prefix(ids.count).map(\.id))
            if !next.hasOlder {
                let retained = next.retaining([all[0], all[1], all[0], anchor])
                #expect(retained.map(\.id) == [all[0].id, all[1].id] + ids)
            }
            page = next
        }
        #expect(!page.hasNewer)
        let saved = location
        location.query = "语音"
        location.query = ""
        #expect(location == saved)
    }
}
