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

    @Test func taskScanKeepsNativeRangesAndRejectsChangedRequestsOrCancelledResults() async throws {
        let owner = NSObject(), other = NSObject()
        let first = SidebarNotebook.Record(body: "🧪周报周报", kind: .task)
        let done = SidebarNotebook.Record(body: "周报已交", kind: .task, isCompleted: true, completedAt: Date())
        let latest = SidebarNotebook.Record(body: "本周报告", kind: .task)
        let rows = [first, done, latest]
        let request = NotebookTaskSearch.Request(owner: ObjectIdentifier(owner), query: "周报", revision: 7, filter: .all)
        let worker = Task.detached {
            NotebookTaskSearch.scan(rows, request: request, isCancelled: { Task.isCancelled })
        }
        let result = try #require(await worker.value)
        #expect(result.hits.map { $0.id } == [latest.id, first.id, first.id, done.id])
        #expect(result.ranges[first.id] == [NSRange(location: 2, length: 2), NSRange(location: 4, length: 2)])
        #expect(result.request == request)
        let filtered = NotebookTaskSearch.Request(owner: request.owner, query: "周报", revision: 7, filter: .completed)
        #expect(NotebookTaskSearch.scan(rows, request: filtered)?.hits.map { $0.id } == [done.id])
        for changed in [filtered,
                        .init(owner: request.owner, query: "月报", revision: 7, filter: .all),
                        .init(owner: request.owner, query: "周报", revision: 8, filter: .all),
                        .init(owner: ObjectIdentifier(other), query: "周报", revision: 7, filter: .all)] {
            #expect(result.request != changed)
        }
        var ticks = 0
        let cancelled = NotebookTaskSearch.scan(rows, request: request) {
            ticks += 1
            return ticks > 5
        }
        #expect(cancelled == nil && ticks == 6)
    }
}
