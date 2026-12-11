import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct NotebookDayViewportTests {
    @MainActor private final class Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notebook: SidebarNotebook
        let window: NSWindow
        let hosting: NSHostingView<AnyView>
        let session = NotebookTextEditor.Session()

        init(_ text: String, at date: Date, timeZone: TimeZone = .current) throws {
            _ = NSApplication.shared
            let notebook = SidebarNotebook(directory: directory)
            self.notebook = notebook
            try #require(notebook.updateContinuousText(text, at: date, timeZone: timeZone))
            hosting = NSHostingView(rootView: AnyView(QuickNotesCard(notebook: notebook, editorSession: session)
                .frame(width: 256, height: 196)))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 256, height: 196),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            window.orderFront(nil)
        }

        func resize(width: CGFloat, height: CGFloat) {
            hosting.rootView = AnyView(QuickNotesCard(notebook: notebook, editorSession: session)
                .frame(width: width, height: height))
            window.setContentSize(NSSize(width: width, height: height))
        }

        func close() {
            window.close()
            _ = notebook.finishSavingSynchronously()
            try? FileManager.default.removeItem(at: directory)
        }

        func settle(_ predicate: () -> Bool) async throws {
            let limit = ContinuousClock.now.advanced(by: .seconds(5))
            repeat {
                hosting.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(20))
            } while ContinuousClock.now < limit
            try #require(predicate())
        }

        func editor() async throws -> (NotebookTextEditor.TextView, NotebookTextEditor.PaperScrollView) {
            func find(_ view: NSView) -> NotebookTextEditor.TextView? {
                (view as? NotebookTextEditor.TextView) ?? view.subviews.lazy.compactMap { find($0) }.first
            }
            try await settle { find(hosting)?.visibleRect.height ?? 0 > 0 }
            let paper = try #require(find(hosting))
            let scroll = try #require(paper.enclosingScrollView as? NotebookTextEditor.PaperScrollView)
            return (paper, scroll)
        }
    }

    @Test(arguments: ["昨日没有换行🧪", "昨天\n", String(repeating: "历史正文。\n", count: 48)])
    func blankIsTheRealEndAndHistoryRemainsReachableAndEditable(history: String) async throws {
        let fixture = try Fixture(history, at: Date().addingTimeInterval(-36 * 3_600))
        defer { fixture.close() }
        let notebook = fixture.notebook
        let prior = try #require(notebook.days.last?.dateKey)
        let (paper, scroll) = try await fixture.editor()
        let page = try #require(scroll.writingPage)
        let end = NSRange(location: history.utf16.count, length: 0)
        try await fixture.settle { page.paperTop > 0 && abs(scroll.contentView.bounds.minY - page.paperTop) <= 1 }
        #expect(paper.frame.origin == .zero)
        #expect(paper.selectedRange() == end && paper.string == history)
        #expect(paper.dateMarkers.isEmpty && notebook.days.count == 1)
        #expect(notebook.continuousText == history && notebook.documentDateMarkers.count == 1)
        let manager = try #require(paper.layoutManager)
        let glyph = manager.glyphIndexForCharacter(at: end.location - 1)
        let historyBottom = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).maxY + paper.textContainerOrigin.y
        #expect(paper.visibleRect.minY >= historyBottom - 1)
        let cursor = paper.firstRect(forCharacterRange: end, actualRange: nil)
        let visible = fixture.window.convertToScreen(paper.convert(paper.visibleRect, to: nil))
        #expect(visible.intersects(cursor), "cursor=\(cursor), visible=\(visible), paper=\(paper.visibleRect), clip=\(scroll.contentView.bounds), scroll=\(scroll.frame), host=\(fixture.hosting.bounds)")
        try #require(fixture.window.makeFirstResponder(paper))
        paper.deleteBackward(nil)
        #expect(paper.string == history)
        paper.setMarkedText("jin", selectedRange: NSRange(location: 3, length: 0), replacementRange: end)
        #expect(paper.hasMarkedText() && notebook.continuousText == history)
        page.refresh()
        #expect(paper.hasMarkedText() && paper.markedRange().location == end.location)
        paper.insertText("今天", replacementRange: paper.markedRange())
        try await fixture.settle { paper.blankInsertion == nil && notebook.days.count == 2 }
        #expect(notebook.continuousText == history + "今天" && paper.string == notebook.continuousText)
        #expect(notebook.notebookRecords.map(\.body) == [history, "今天"])
        #expect(notebook.documentDateMarkers.map(\.offset) == [0, end.location])
        let firstToday = manager.glyphIndexForCharacter(at: end.location)
        let line = manager.lineFragmentRect(forGlyphAt: firstToday, effectiveRange: nil)
        #expect(line.minY + paper.textContainerOrigin.y >= historyBottom - 1)
        #expect(paper.visibleRect.intersects(line.offsetBy(dx: 0, dy: paper.textContainerOrigin.y)))
        paper.undo(nil)
        try await fixture.settle { paper.string == history && paper.blankInsertion != nil }
        #expect(notebook.notebookRecords.map(\.body) == [history])
        paper.redo(nil)
        try await fixture.settle { paper.string == history + "今天" && paper.blankInsertion == nil }

        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        #expect(scroll.contentView.bounds.minY <= 1)
        #expect(paper.visibleRect.minY <= 1, "paper=\(paper.visibleRect), clip=\(scroll.contentView.bounds), paperFrame=\(paper.frame), scroll=\(scroll.frame)")
        let first = NSRange(location: 0, length: 1)
        paper.setSelectedRange(first)
        paper.insertText("改", replacementRange: first)
        #expect(notebook.days.first?.dateKey == prior)
        #expect(notebook.notebookRecords.first?.body == "改" + String(history.dropFirst()))
        #expect(notebook.notebookRecords.last?.body == "今天")
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == paper.string)
    }

    @Test func selectionAndHistoryViewportSurviveAVisibleDayChange() async throws {
        let history = String(repeating: "旧段落\n", count: 60)
        let fixture = try Fixture(history, at: Date())
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let page = try #require(scroll.writingPage)
        try #require(fixture.window.makeFirstResponder(paper))
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        let selection = NSRange(location: 1, length: 2)
        paper.setSelectedRange(selection)
        page.refresh(at: Date().addingTimeInterval(36 * 3_600))
        try await fixture.settle { paper.blankInsertion != nil }
        #expect(paper.selectedRange() == selection)
        #expect(scroll.contentView.bounds.minY <= 1)
        #expect(paper.visibleRect.minY <= 1, "paper=\(paper.visibleRect), clip=\(scroll.contentView.bounds), paperFrame=\(paper.frame), scroll=\(scroll.frame)")
        #expect(fixture.window.firstResponder === paper && fixture.notebook.continuousText == history)
        paper.setSelectedRange(NSRange(location: 3, length: 0))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: page.paperTop))
        scroll.reflectScrolledClipView(scroll.contentView)
        page.returnedToEnd(in: scroll)
        #expect(paper.selectedRange() == NSRange(location: history.utf16.count, length: 0))
    }

    @Test func reflowKeepsTheWritingEndAndTheVisibleHistoryLineInTheSameEditor() async throws {
        let history = String(repeating: "跨屏调整宽度时应保留当前段落的位置。", count: 40)
        let fixture = try Fixture(history, at: Date().addingTimeInterval(-36 * 3_600))
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let page = try #require(scroll.writingPage)
        try await fixture.settle { page.paperTop > 0 && abs(scroll.contentView.bounds.minY - page.paperTop) <= 1 }
        try #require(fixture.window.makeFirstResponder(paper))
        fixture.resize(width: 360, height: 252)
        try await fixture.settle { scroll.contentSize.width > 300 && scroll.contentSize.height > 200 }
        #expect(abs(paper.visibleRect.minY - page.paperTop) <= 1)
        #expect(paper.selectedRange() == NSRange(location: history.utf16.count, length: 0))
        let manager = try #require(paper.layoutManager)
        let glyph = manager.glyphIndexForCharacter(at: history.utf16.count / 2)
        let rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: rect.minY + paper.textContainerOrigin.y))
        scroll.reflectScrolledClipView(scroll.contentView)
        let selected = NSRange(location: history.utf16.count / 2, length: 3)
        paper.setSelectedRange(selected)
        fixture.resize(width: 208, height: 158)
        try await fixture.settle { scroll.contentSize.width < 200 && scroll.contentSize.height < 160 }
        let updated = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        #expect(paper.visibleRect.intersects(updated.offsetBy(dx: 0, dy: paper.textContainerOrigin.y)))
        #expect(paper.selectedRange() == selected && fixture.window.firstResponder === paper)
        #expect(fixture.notebook.continuousText == history && fixture.notebook.days.count == 1)
    }

    @Test func mountedPaperRefreshesAtThePersistedDeadlineWithoutTypingOrReopening() async throws {
        // Capture a session in a zone with a different local day, then let
        // the real run-loop timer reach 30 minutes of inactivity on this Mac.
        let now = Date()
        let start = now.addingTimeInterval(-SidebarNotebook.WritingSession.idleInterval + 2)
        let today = SidebarNotebook.localDayKey(for: now)
        let zone = try #require([14, -10].compactMap { TimeZone(secondsFromGMT: $0 * 3_600) }
            .first { SidebarNotebook.localDayKey(for: start, timeZone: $0) != today })
        let fixture = try Fixture("跨日", at: start, timeZone: zone)
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let old = fixture.notebook.contents
        try #require(paper.blankInsertion == nil)
        try await fixture.settle { paper.blankInsertion != nil && scroll.contentView.bounds.minY > 0 }
        #expect(fixture.notebook.contents == old && fixture.notebook.continuousText == "跨日")
        #expect(fixture.notebook.days.count == 1 && paper.string == "跨日")
    }
}
