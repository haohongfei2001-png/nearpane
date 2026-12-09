import Foundation
import Testing
@testable import NearpaneUI

struct NotebookCompositionRebaseTests {
    @Test func originalCompositionPreservesConcurrentInsertionsAndReplacements() throws {
        let cases: [(String, NSRange, String, String, String)] = [
            ("AB", NSRange(location: 2, length: 0), "甲", "乙AB", "乙AB甲"),
            ("AB", NSRange(location: 0, length: 0), "甲", "AB乙", "甲AB乙"),
            ("AB", NSRange(location: 1, length: 0), "甲", "A乙B", "A乙甲B"),
            ("A😀BC", NSRange(location: 4, length: 1), "甲", "😀BC", "😀B甲"),
            ("éB", NSRange(location: 2, length: 0), "甲", "e\u{301}B", "e\u{301}B甲"),
            ("abcdef", NSRange(location: 1, length: 4), "本地", "ab外部ef", "a本地外部f"),
            ("abcdef", NSRange(location: 2, length: 2), "本地", "a外部f", "a外部本地f"),
            ("abcd", NSRange(location: 1, length: 2), "", "ab乙cd", "a乙d"),
            ("abcd", NSRange(location: 2, length: 0), "甲", "ad", "a甲d"),
            ("ABCDE", NSRange(location: 2, length: 1), "甲", "前ABCDE后", "前AB甲DE后"),
            ("abc", NSRange(location: 3, length: 0), "", "乙abc", "乙abc")
        ]
        for (base, range, replacement, current, expected) in cases {
            let change = NotebookTextChange(range: range, replacement: replacement, baseText: base)
            let resolved = try #require(change.rebased(onto: current))
            try #require(resolved.isValid(in: current))
            #expect((current as NSString).replacingCharacters(in: resolved.range, with: resolved.replacement) == expected)
            #expect(resolved.baseText == nil)
        }
        #expect(NotebookTextChange(range: NSRange(location: 1, length: 1), replacement: "甲", baseText: "😀")
            .rebased(onto: "乙😀") == nil)
    }

    @Test @MainActor func taskCompositionUsesTheSameBaseWithoutReplacingAnotherRecord() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("task-composition-rebase-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: "AB"))
        let other = try #require(notebook.appendTaskBlock(body: "保留的另一条待办"))
        try #require(notebook.updateSidebarBody(id, body: "乙AB", asynchronously: true))
        let change = NotebookTextChange(range: NSRange(location: 2, length: 0), replacement: "甲", baseText: "AB")
        let acceptance = try #require(notebook.acceptRecordEdit(id, change: change, body: "AB甲"))
        #expect(acceptance.revision == nil)
        #expect(notebook.record(id)?.body == "乙AB甲")
        #expect(notebook.record(other)?.body == "保留的另一条待办")
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).record(id)?.body == "乙AB甲")
    }

    @Test func largeConcurrentReplacementRetainsBothInputsWithoutUnboundedAlignment() throws {
        let base = String(repeating: "abcdefgh ", count: 1_800)
        let current = String(repeating: "UVWXYZ01 ", count: 1_800)
        let change = NotebookTextChange(range: NSRange(location: 8_100, length: 0), replacement: "输入", baseText: base)
        let started = ContinuousClock.now
        let resolved = try #require(change.rebased(onto: current))
        let elapsed = started.duration(to: .now)
        let merged = (current as NSString).replacingCharacters(in: resolved.range, with: resolved.replacement)
        #expect(merged.replacingOccurrences(of: "输入", with: "") == current)
        #expect(merged.hasSuffix("输入 "))
        print("Notebook concurrent replacement: 16,200 scalars, \(elapsed)")
    }
}
