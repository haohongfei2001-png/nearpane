import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookLineEndingTests {
    @Test func fullWidthSpacesMatchWithoutShiftingEmojiOrEditingTheDocument() {
        let text = "📝Ａ　Ｂ\nA B"
        let ranges = [NSRange(location: 2, length: 3), NSRange(location: 6, length: 3)]
        for query in [" a b ", "　Ａ　Ｂ　", "A　b"] {
            #expect(NotebookTextSearch.ranges(in: text, query: query) == ranges)
        }
    }

    @Test func mixedLineEndingsKeepNativeSelectionOffsets() throws {
        let text = "🧪\r\n前缀\r\nＡ\r\n行\nA\r行\na\n行"
        let expected = ["Ａ\r\n行", "A\r行", "a\n行"]
        let native = text as NSString
        for term in ["a\n行", "a\r\n行", "a\r行"] {
            let hits = try #require(NotebookTextSearch.ranges(in: text, query: term))
            #expect(hits.map { native.substring(with: $0) } == expected)
        }
        #expect(NotebookTextSearch.ranges(in: text, query: "a行") == [])
        #expect(NotebookTextSearch.ranges(in: text, query: "a 行") == [])
    }

    @Test func copiedDayBreaksAndRealReturnsResolveToDistinctNativeSelections() throws {
        let text = "前\r\n🧪甲乙\r\n甲\r\n乙\n甲乙"
        let native = text as NSString
        let first = native.range(of: "甲乙")
        let middle = native.range(of: "甲\r\n乙")
        let last = native.range(of: "甲乙", options: .backwards)
        let breaks = [first.location + 1, first.location + 1, middle.location + 1, last.location + 1]
        for query in ["甲\n乙", "甲\r\n乙"] {
            #expect(NotebookTextSearch.ranges(in: text, query: query, dayBreaks: breaks) == [first, middle, last])
        }
        #expect(NotebookTextSearch.ranges(in: text, query: "甲乙", dayBreaks: breaks) == [first, last])
        #expect(NotebookTextSearch.ranges(in: text, query: "甲乙\n甲", dayBreaks: breaks) ==
                [native.range(of: "甲乙\r\n甲")])
        #expect(NotebookTextSearch.ranges(in: text, query: "甲\n乙") == [middle])
    }

    @Test func multilineCancellationNeverPublishesIncompleteMatches() {
        let text = String(repeating: "甲\r\n\r\n乙\n", count: 10_000)
        var calls = 0
        #expect(NotebookTextSearch.ranges(in: text, query: "甲\n\n乙", isCancelled: {
            calls += 1
            return calls > 2
        }) == nil)
    }
}
