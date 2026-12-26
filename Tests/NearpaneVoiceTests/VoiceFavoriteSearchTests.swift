import Foundation
import Testing
import SaytileKit
@testable import NearpaneVoice

@MainActor @Suite struct VoiceFavoriteSearchTests {
    @Test func partialStarsFilterParagraphsBeforeSearchingAndPaging() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        func append(_ seconds: Int, _ text: String) async throws -> UUID {
            let row = try await store.createRecording(createdAt: day.addingTimeInterval(Double(seconds)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            return row.id
        }
        // Pin after recording so the sibling has no star of its own.
        let first = try await append(0, "旧段开头")
        let edited = try await append(1, "关键字%_旧稿")
        try await store.setPinned(recordingID: first, pinned: true)
        _ = try await store.saveEdit(recordingID: edited, text: "修订正文")
        _ = try await append(180, "关键字%_未收藏")
        _ = try await append(360, "关键字%_新段")
        let last = try await append(361, "新段结尾")
        try await store.setPinned(recordingID: last, pinned: true)
        try await store.close()

        let module = VoiceModule(directory: root)
        let newest = try await module.archivePage(.latest, query: "关键字%_", limit: 1, pinnedOnly: true)
        let current = try #require(newest.rows.first)
        #expect(current.document.text == "关键字%_新段新段结尾" && !current.matchedHistoricalText)
        #expect(newest.hasOlder && !newest.hasNewer)
        let older = try await module.archivePage(.ending(at: current.id - 1), query: "关键字%_", limit: 1, pinnedOnly: true)
        let historical = try #require(older.rows.first)
        #expect(historical.document.text == "旧段开头修订正文" && historical.matchedHistoricalText)
        #expect(!older.hasOlder && older.hasNewer)
        let back = try await module.archivePage(.starting(at: historical.id + 1), query: "关键字%_", limit: 1, pinnedOnly: true)
        #expect(back.rows.map(\.id) == [current.id])
        let revision = try await module.archivePage(.latest, query: "修订正文", pinnedOnly: true)
        #expect(revision.rows.map(\.id) == [historical.id])
        #expect(revision.rows.first?.matchedHistoricalText == false)
        let favorites = try await module.archivePage(.latest, query: "", pinnedOnly: true)
        #expect(favorites.rows.map(\.id) == [current.id, historical.id])
        let all = try await module.archivePage(.latest, query: "关键字%_")
        #expect(all.rows.count == 3)
    }
}
