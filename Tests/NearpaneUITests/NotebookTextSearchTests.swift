import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookTextSearchTests {
    @Test func everyOccurrenceHasItsOwnNativeRangeIncludingOneCrossingADateBoundary() throws {
        let text = "关键词 关键词 关键词"
        #expect(NotebookTextSearch.ranges(in: text, query: " 关键词\n") == [
            NSRange(location: 0, length: 3), NSRange(location: 4, length: 3), NSRange(location: 8, length: 3)])
        let first = SidebarNotebook.Record(body: "🧪甲关键")
        let second = SidebarNotebook.Record(body: "词乙", joinsPrevious: true)
        let projection = NotebookTextProjection([first, second])
        let ranges = try #require(NotebookTextSearch.ranges(in: projection.text, query: "关键词"))
        #expect(ranges == [NSRange(location: 3, length: 3)])
        #expect((projection.text as NSString).substring(with: ranges[0]) == "关键词")
    }

    @Test func matchingAndSelectionUseOneCaseWidthDiacriticAndUnicodeRule() throws {
        let text = "🧪ＡbＣ abc Café CAFE\u{301} 中文🧪中文"
        let source = text as NSString
        let latin = try #require(NotebookTextSearch.ranges(in: text, query: "abc", locale: Locale(identifier: "en_US")))
        #expect(latin.map { source.substring(with: $0) } == ["ＡbＣ", "abc"])
        let accents = try #require(NotebookTextSearch.ranges(in: text, query: " cafe ", locale: Locale(identifier: "en_US")))
        #expect(accents.map { source.substring(with: $0) } == ["Café", "CAFE\u{301}"])
        let chinese = try #require(NotebookTextSearch.ranges(in: text, query: "中文"))
        #expect(chinese.count == 2 && chinese.map { source.substring(with: $0) } == ["中文", "中文"])
        #expect(NotebookTextSearch.ranges(in: text, query: " \n\t") == [])
    }

    @Test func cancelledLongSearchDoesNotPublishAPartialResult() {
        let text = String(repeating: "甲🧪乙 ", count: 50_000)
        var checked = 0
        let matches = NotebookTextSearch.ranges(in: text, query: "🧪", isCancelled: {
            checked += 1
            return checked > 4
        })
        #expect(matches == nil && checked == 5)
    }
}
