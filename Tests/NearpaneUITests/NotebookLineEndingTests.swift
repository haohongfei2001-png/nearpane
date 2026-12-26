import Foundation
import Testing
@testable import NearpaneUI

@MainActor struct NotebookLineEndingTests {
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

    @Test func multilineCancellationNeverPublishesIncompleteMatches() {
        let text = String(repeating: "甲\r\n\r\n乙\n", count: 10_000)
        var calls = 0
        #expect(NotebookTextSearch.ranges(in: text, query: "甲\n\n乙", isCancelled: {
            calls += 1
            return calls > 2
        }) == nil)
    }
}
