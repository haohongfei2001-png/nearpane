import Foundation
import Testing
import SaytileKit
@testable import NearpaneVoice

@MainActor @Suite struct VoiceFavoriteSearchTests {
    @Test func combiningMarksCannotConsumeAnEntireSearchPage() async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        func append(_ index: Int, _ text: String) async throws -> UUID {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(index * 180)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            try await store.setPinned(recordingID: row.id, pinned: true)
            return row.id
        }
        let first = try await append(1, "cafe")
        for index in 2...35 { _ = try await append(index, "cafe\u{0301}") }
        let old = try await append(36, "cafe")
        _ = try await store.saveEdit(recordingID: old, text: "新版本")
        let last = try await append(37, "CAFE")
        try await store.close()
        let module = VoiceModule(directory: root)
        let page = try await module.archivePage(.latest, query: "cafe", pinnedOnly: true, includeHistory: false)
        #expect(page.rows.map(\.paragraph.firstRecordingID) == [last, first])
        #expect(!page.hasOlder && !page.hasNewer)
        let newer = try #require(page.rows.first)
        let older = try #require(page.rows.last)
        let before = try await module.archivePage(.ending(at: newer.id - 1), query: "cafe", limit: 1,
                                                  pinnedOnly: true, includeHistory: false)
        #expect(before.rows.map(\.id) == [older.id] && before.hasNewer && !before.hasOlder)
        let after = try await module.archivePage(.starting(at: older.id + 1), query: "cafe", limit: 1,
                                                 pinnedOnly: true, includeHistory: false)
        #expect(after.rows.map(\.id) == [newer.id] && after.hasOlder && !after.hasNewer)
        let historical = try await module.archivePage(.latest, query: "cafe", includeHistory: true)
        #expect(historical.rows.map(\.paragraph.firstRecordingID) == [last, old, first])
        #expect(historical.rows.map(\.matchedHistoricalText) == [false, true, false])
        let accented = try await module.archivePage(.latest, query: "café", limit: 48, includeHistory: false)
        #expect(accented.rows.count == 34)
    }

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

    @Test func searchesTheVisibleTextAcrossRecordingsAndGeneratedSpaces() async throws {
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
        _ = try await append(0, "春天")
        _ = try await append(1, "去看海")
        let punctuation = try await append(2, "。")
        try await store.setPinned(recordingID: punctuation, pinned: true)
        _ = try await append(180, "hello")
        _ = try await append(181, "World")
        _ = try await append(182, "now")
        _ = try await append(360, "尾巴")
        _ = try await append(540, "开头")
        try await store.close()

        let module = VoiceModule(directory: root)
        let chinese = try await module.archivePage(.latest, query: "天去", pinnedOnly: true)
        let hit = try #require(chinese.rows.first)
        #expect(hit.document.text == "春天去看海。")
        #expect(hit.matchPosition == hit.paragraph.firstPosition && !hit.matchedHistoricalText)
        let copied = try await module.archivePage(.latest, query: hit.document.text)
        #expect(copied.rows.map(\.id) == [hit.id])
        let english = try await module.archivePage(.latest, query: "Lo woRLD n")
        let words = try #require(english.rows.first)
        #expect(words.document.text == "hello World now")
        #expect(words.matchPosition == words.paragraph.firstPosition && !words.matchedHistoricalText)
        let space = try await module.archivePage(.latest, query: " World")
        #expect(space.rows.first?.matchPosition == words.document.entries[1].position)
        let fused = try await module.archivePage(.latest, query: "oWorld")
        let across = try await module.archivePage(.latest, query: "巴开")
        #expect(fused.rows.isEmpty && across.rows.isEmpty)
    }

    @Test func joinedHitsPrecedeHistoryAndPagePastFalseCandidatesInBothDirections() async throws {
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
        let historical = try await append(0, "旧稿天去")
        _ = try await store.saveEdit(recordingID: historical, text: "修订稿")
        try await store.setPinned(recordingID: historical, pinned: true)
        // Both letters occur in each paragraph, but never as the displayed phrase.
        for index in 1...33 {
            let first = try await append(index * 60, "天南")
            _ = try await append(index * 60 + 1, "后去")
            try await store.setPinned(recordingID: first, pinned: true)
        }
        _ = try await append(2100, "未收藏天")
        _ = try await append(2101, "去")
        _ = try await append(2200, "春天")
        let edited = try await append(2201, "天去旧版")
        _ = try await store.saveEdit(recordingID: edited, text: "去看海")
        try await store.setPinned(recordingID: edited, pinned: true)
        try await store.close()

        let module = VoiceModule(directory: root)
        let latest = try await module.archivePage(.latest, query: "天去", limit: 1, pinnedOnly: true)
        let current = try #require(latest.rows.first)
        #expect(current.document.text == "春天去看海" && !current.matchedHistoricalText)
        #expect(current.matchPosition == current.paragraph.firstPosition)
        #expect(latest.hasOlder && !latest.hasNewer)
        let older = try await module.archivePage(.ending(at: current.id - 1), query: "天去", limit: 1, pinnedOnly: true)
        let old = try #require(older.rows.first)
        #expect(old.document.text == "修订稿" && old.matchedHistoricalText)
        #expect(!older.hasOlder && older.hasNewer)
        let newer = try await module.archivePage(.starting(at: old.id + 1), query: "天去", limit: 1, pinnedOnly: true)
        #expect(newer.rows.map(\.id) == [current.id] && newer.hasOlder && !newer.hasNewer)
        let all = try await module.archivePage(.starting(at: old.id), query: "天去")
        #expect(all.rows.map { $0.document.text } == ["春天去看海", "未收藏天去", "修订稿"])
    }
}
