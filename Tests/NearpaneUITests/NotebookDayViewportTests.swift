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

    @Test func repeatingTheSameGlyphInsideHistoryDoesNotCreateATodaySection() async throws {
        let fixture = try Fixture("哈哈", at: Date().addingTimeInterval(-172_800))
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let notebook = fixture.notebook
        let original = try #require(notebook.notebookRecords.first)
        try await fixture.settle { paper.blankInsertion != nil }
        try #require(fixture.window.makeFirstResponder(paper))
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        let middle = NSRange(location: 1, length: 0)
        paper.setSelectedRange(middle)
        paper.setMarkedText("ha", selectedRange: NSRange(location: 2, length: 0), replacementRange: middle)
        try #require(paper.hasMarkedText())
        paper.insertText("哈", replacementRange: paper.markedRange())
        #expect(paper.selectedRange() == NSRange(location: 2, length: 0))
        #expect(notebook.notebookRecords.map(\.body) == ["哈哈哈"])
        #expect(notebook.notebookRecords.first?.localDayKey == original.localDayKey)
        paper.undo(nil)
        try await fixture.settle { paper.string == "哈哈" && notebook.continuousText == "哈哈" }
        paper.redo(nil)
        try await fixture.settle { paper.string == "哈哈哈" }
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: fixture.directory)
        #expect(reopened.notebookRecords.map(\.id) == [original.id])
        #expect(reopened.documentDateMarkers.map(\.offset) == [0])
        #expect(reopened.continuousText == "哈哈哈")
    }

    @Test func aCompoundEditOrInvalidAnchorStillUsesTheScalarSafeDiff() {
        let old = "🧪哈哈"
        let new = "🧪哈哈哈"
        let insertion = NSRange(location: 3, length: 0)
        let exact = NotebookTextProjection.difference(from: old, to: new, replacing: insertion)
        #expect(exact.range == insertion && exact.replacement == "哈")
        let invalid = NotebookTextProjection.difference(from: old, to: new, replacing: NSRange(location: 1, length: 0))
        #expect(invalid.range == NSRange(location: 4, length: 0))
        let moved = NotebookTextProjection.difference(from: old, to: "🧪啊哈", replacing: insertion)
        #expect(moved.range == NSRange(location: 2, length: 1) && moved.replacement == "啊")
    }

    @Test func nativeCopySeparatesOnlyCrossedDaysWithoutChangingStorageOrSelection() async throws {
        for (yesterday, today, expected) in [
            ("到账500🧪", "下午开会", "500🧪\n下午"),
            ("到账500🧪\r\n", "下午开会", "500🧪\r\n下午"),
            ("到账500🧪", "\n下午开会", "500🧪\n下午")
        ] {
            let fixture = try Fixture(yesterday, at: Date().addingTimeInterval(-172_800))
            defer { fixture.close() }
            let (paper, _) = try await fixture.editor()
            try await fixture.settle { paper.blankInsertion != nil }
            try #require(fixture.window.makeFirstResponder(paper))
            let boundary = (yesterday as NSString).length
            paper.insertText(today, replacementRange: NSRange(location: boundary, length: 0))
            try await fixture.settle { fixture.notebook.days.count == 2 }
            let revision = fixture.notebook.textRevision
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let end = ((yesterday + today) as NSString).range(of: "开会").location
            for (selection, value) in [
                (NSRange(location: 2, length: end - 2), expected),
                (NSRange(location: 0, length: boundary), yesterday),
                (NSRange(location: boundary, length: (today as NSString).length), today)
            ] {
                paper.setSelectedRange(selection)
                try #require(paper.writeSelection(to: board, types: paper.writablePasteboardTypes))
                let copied = try #require(board.string(forType: .string))
                #expect(copied == value)
                if selection.location < boundary, NSMaxRange(selection) > boundary {
                    let projection = fixture.notebook.continuousProjection
                    #expect(NotebookTextSearch.ranges(in: projection.text, query: copied,
                                                      dayBreaks: projection.dayBreaks) == [selection])
                    #expect(fixture.notebook.search(copied).map { $0.block.id } == fixture.notebook.notebookRecords.map(\.id))
                }
                #expect(paper.selectedRange() == selection)
            }
            #expect(fixture.notebook.textRevision == revision)
            #expect(fixture.notebook.continuousText == yesterday + today)
            #expect(fixture.notebook.notebookRecords.map(\.body) == [yesterday, today])
        }
    }

    @Test func deletionOnWrittenPaperRevealsHistoryBeforeEditingIt() async throws {
        let fixture = try Fixture("到账500", at: Date().addingTimeInterval(-172_800))
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let page = try #require(scroll.writingPage)
        try await fixture.settle { paper.blankInsertion != nil && page.paperTop > 0 }
        try #require(fixture.window.makeFirstResponder(paper))
        let boundary = NSRange(location: 5, length: 0)
        paper.insertText("下午开会", replacementRange: boundary)
        try await fixture.settle { paper.blankInsertion == nil && fixture.notebook.days.count == 2 }
        paper.setSelectedRange(boundary)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: page.paperTop))
        scroll.reflectScrolledClipView(scroll.contentView)
        try #require(paper.visibleRect.minY >= page.paperTop - 1)
        let revision = fixture.notebook.textRevision
        paper.deleteBackward(nil)
        #expect(paper.visibleRect.minY < page.paperTop - 1)
        #expect(paper.string == "到账500下午开会" && paper.selectedRange() == boundary)
        #expect(fixture.notebook.textRevision == revision)
        #expect(page.revealPreviousLineIfNeeded(in: paper, repeating: true))
        paper.deleteBackward(nil)
        #expect(fixture.notebook.notebookRecords.map(\.body) == ["到账50", "下午开会"])
        paper.undo(nil)
        try await fixture.settle { paper.string == "到账500下午开会" }
        // Simulate the range AppKit proposes for delete-to-paragraph-start
        // in the single underlying paragraph, before it changes storage.
        paper.setSelectedRange(NSRange(location: 7, length: 0))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: page.paperTop))
        scroll.reflectScrolledClipView(scroll.contentView)
        let owner = try #require(paper.delegate as? NotebookTextEditor.Coordinator)
        #expect(!owner.textView(paper, shouldChangeTextIn: NSRange(location: 0, length: 7),
                                replacementString: ""))
        #expect(paper.visibleRect.minY < page.paperTop - 1)
        #expect(fixture.notebook.continuousText == "到账500下午开会")
        paper.setSelectedRange(NSRange(location: 4, length: 2))
        paper.deleteBackward(nil)
        #expect(fixture.notebook.continuousText == "到账50午开会")
    }

    @Test(arguments: [0, 2])
    func deletingToParagraphStartRevealsTheFirstAffectedLineOfWrappedHistory(todayOffset: Int) async throws {
        let history = String(repeating: "昨日记录尚未换行", count: 12)
        let fixture = try Fixture(history, at: Date().addingTimeInterval(-172_800))
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let page = try #require(scroll.writingPage)
        try await fixture.settle { paper.blankInsertion != nil && page.paperTop > 0 }
        try #require(fixture.window.makeFirstResponder(paper))
        let start = history.utf16.count
        paper.insertText("今天", replacementRange: NSRange(location: start, length: 0))
        try await fixture.settle { paper.blankInsertion == nil && fixture.notebook.days.count == 2 }
        let manager = try #require(paper.layoutManager)
        func lineTop(_ character: Int) -> CGFloat {
            let glyph = manager.glyphIndexForCharacter(at: character)
            return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + paper.textContainerOrigin.y
        }
        let firstLine = lineTop(0), lastLine = lineTop(start - 1)
        let caret = NSRange(location: start + todayOffset, length: 0)
        paper.setSelectedRange(caret)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: lastLine))
        scroll.reflectScrolledClipView(scroll.contentView)
        try #require(paper.visibleRect.minY > firstLine + 1 && abs(paper.visibleRect.minY - lastLine) <= 1)
        let owner = try #require(paper.delegate as? NotebookTextEditor.Coordinator)
        let proposed = NSRange(location: 0, length: caret.location)
        let revision = fixture.notebook.textRevision
        #expect(!owner.textView(paper, shouldChangeTextIn: proposed, replacementString: ""))
        #expect(paper.visibleRect.minY <= firstLine + 1)
        #expect(paper.selectedRange() == caret && fixture.notebook.textRevision == revision)
        #expect(fixture.notebook.notebookRecords.map(\.body) == [history, "今天"])
        #expect(page.revealPreviousLineIfNeeded(in: paper, repeating: true, proposedDeletion: proposed))
        #expect(!page.revealPreviousLineIfNeeded(in: paper, repeating: false, proposedDeletion: proposed))
    }

    @Test func backwardDeletionOnBlankPaperCannotEraseOffscreenHistory() async throws {
        let history = "第一行\n历史文字 last cafe\u{301}"
        let fixture = try Fixture(history, at: Date().addingTimeInterval(-172_800))
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let page = try #require(scroll.writingPage)
        let end = NSRange(location: history.utf16.count, length: 0)
        try await fixture.settle { page.paperTop > 0 && abs(scroll.contentView.bounds.minY - page.paperTop) <= 1 }
        try #require(fixture.window.makeFirstResponder(paper))
        let revision = fixture.notebook.textRevision
        let actions: [() -> Void] = [
            { paper.deleteWordBackward(nil) }, { paper.deleteToBeginningOfLine(nil) },
            { paper.deleteToBeginningOfParagraph(nil) }, { paper.deleteBackwardByDecomposingPreviousCharacter(nil) }
        ]
        for action in actions {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: page.paperTop))
            scroll.reflectScrolledClipView(scroll.contentView)
            action()
            #expect(paper.visibleRect.minY < page.paperTop - 1)
        }
        #expect(paper.selectedRange() == end)
        #expect(paper.string.utf16.elementsEqual(history.utf16))
        #expect(fixture.notebook.textRevision == revision && !fixture.notebook.hasUnsavedChanges)

        // An explicit selection in the visible history is still editable.
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        paper.setSelectedRange(NSRange(location: 0, length: 3))
        paper.deleteBackward(nil)
        let revised = String(history.dropFirst(3))
        #expect(paper.string == revised && fixture.notebook.continuousText == revised)
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == revised)
    }

    @Test func switchingBoardsOnABlankDayKeepsTheHistoryCaretAndVisiblePage() async throws {
        let history = String(repeating: "回看旧笔记\n", count: 85)
        let fixture = try Fixture(history, at: Date().addingTimeInterval(-172800))
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        try await fixture.settle { scroll.contentView.bounds.minY > 300 }
        let cursor = NSRange(location: 3, length: 0)
        paper.setSelectedRange(cursor)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        fixture.hosting.rootView = AnyView(Color.clear)
        try await fixture.settle { paper.window == nil }
        fixture.resize(width: 256, height: 196)
        let (restored, viewport) = try await fixture.editor()
        try await fixture.settle { viewport.restoredOrigin == nil }
        #expect(restored === paper && viewport === scroll)
        #expect(restored.selectedRange() == cursor)
        #expect(viewport.contentView.bounds.minY <= 1)
        #expect(fixture.notebook.days.count == 1 && fixture.notebook.continuousText == history)
    }

    @Test(arguments: [false, true])
    func switchingBoardsWhileWidthChangesKeepsTheVisibleLineOrBlankWritingEnd(atEnd: Bool) async throws {
        let history = String(repeating: "调整板幅后仍能顺着刚才阅读的这一段继续。", count: 100)
        let fixture = try Fixture(history, at: Date().addingTimeInterval(-36 * 3_600))
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let page = try #require(scroll.writingPage)
        fixture.resize(width: 360, height: 196)
        try await fixture.settle { scroll.contentSize.width > 300 && page.paperTop > 300 &&
            abs(scroll.contentView.bounds.minY - page.paperTop) <= 1 }
        let manager = try #require(paper.layoutManager)
        let selection: NSRange
        if atEnd {
            selection = NSRange(location: history.utf16.count, length: 0)
        } else {
            selection = NSRange(location: history.utf16.count / 2, length: 3)
            let glyph = manager.glyphIndexForCharacter(at: selection.location)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: line.minY + paper.textContainerOrigin.y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        paper.setSelectedRange(selection)
        let oldOrigin = scroll.contentView.bounds.minY
        fixture.hosting.rootView = AnyView(Color.clear)
        try await fixture.settle { paper.window == nil }
        fixture.resize(width: 208, height: 196)
        let (restored, viewport) = try await fixture.editor()
        try await fixture.settle { viewport.restoredOrigin == nil && viewport.contentSize.width < 200 }
        #expect(restored === paper && viewport === scroll)
        #expect(restored.selectedRange() == selection)
        #expect(viewport.contentView.bounds.minY > oldOrigin + 50)
        if atEnd {
            #expect(abs(viewport.contentView.bounds.minY - page.paperTop) <= 1)
            let cursor = restored.firstRect(forCharacterRange: selection, actualRange: nil)
            let visible = fixture.window.convertToScreen(restored.convert(restored.visibleRect, to: nil))
            #expect(visible.intersects(cursor))
        } else {
            let glyph = manager.glyphIndexForCharacter(at: selection.location)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            #expect(restored.visibleRect.intersects(line.offsetBy(dx: 0, dy: restored.textContainerOrigin.y)))
        }
        #expect(fixture.notebook.continuousText == history && fixture.notebook.days.count == 1)
    }

    @Test func changingOnlyHeightWhileAnotherBoardIsOpenKeepsTheWritingCaretVisible() async throws {
        let text = String(repeating: "连续书写不改变用户设置的板高。", count: 120)
        let fixture = try Fixture(text, at: Date())
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let end = NSRange(location: text.utf16.count, length: 0)
        paper.setSelectedRange(end)
        paper.scrollRangeToVisible(end)
        try await fixture.settle { scroll.contentView.bounds.maxY >= paper.bounds.maxY - 1 }
        let previous = scroll.contentView.bounds.minY
        fixture.hosting.rootView = AnyView(Color.clear)
        try await fixture.settle { paper.window == nil }
        fixture.resize(width: 256, height: 100)
        let (restored, viewport) = try await fixture.editor()
        try await fixture.settle { viewport.restoredOrigin == nil && viewport.contentSize.height < 100 }
        #expect(restored === paper && restored.selectedRange() == end)
        #expect(viewport.contentView.bounds.minY > previous + 50)
        #expect(viewport.contentView.bounds.maxY >= restored.bounds.maxY - 1)
        #expect(fixture.notebook.continuousText == text)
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

    @Test func nativeDownwardGestureRevealsHistoryAndItsCaretSurvivesRollover() async throws {
        let history = String(repeating: "旧段落🧪\n", count: 60)
        let fixture = try Fixture(history, at: Date())
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let page = try #require(scroll.writingPage)
        try #require(fixture.window.makeFirstResponder(paper))
        try await fixture.settle { paper.visibleRect.minY > 300 }
        func wheel(_ delta: Int32) throws {
            // Feed a precise wheel event to this editor only. Nothing is
            // posted to the user's desktop or to any other application.
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: delta, wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            let event = try #require(NSEvent(cgEvent: cg))
            try #require(event.hasPreciseScrollingDeltas)
            paper.scrollWheel(with: event)
        }

        let start = paper.visibleRect.minY
        try wheel(112)
        try await fixture.settle { paper.visibleRect.minY < start - 40 }
        let caret = paper.characterIndexForInsertion(at: CGPoint(x: 10, y: paper.visibleRect.midY))
        try #require(caret < history.utf16.count)
        paper.setSelectedRange(NSRange(location: caret, length: 0))
        let position = paper.visibleRect.minY
        page.refresh(at: Date().addingTimeInterval(36 * 3_600))
        try await fixture.settle { paper.blankInsertion != nil }
        #expect(abs(paper.visibleRect.minY - position) <= 1)
        #expect(paper.selectedRange() == NSRange(location: caret, length: 0))
        for _ in 0..<6 {
            try wheel(-92)
            try await Task.sleep(for: .milliseconds(20))
        }
        try await fixture.settle { abs(paper.visibleRect.minY - page.paperTop) <= 1 }
        #expect(paper.selectedRange() == NSRange(location: history.utf16.count, length: 0))
        #expect(fixture.notebook.continuousText == history && fixture.window.firstResponder === paper)
    }

    private func beforeDeadline() throws -> (Fixture, Date) {
        // Capture a session in a zone with a different local day, then let
        // the real run-loop timer reach 30 minutes of inactivity on this Mac.
        let now = Date()
        let start = now.addingTimeInterval(-SidebarNotebook.WritingSession.idleInterval + 2)
        let today = SidebarNotebook.localDayKey(for: now)
        let zone = try #require([14, -10].compactMap { TimeZone(secondsFromGMT: $0 * 3_600) }
            .first { SidebarNotebook.localDayKey(for: start, timeZone: $0) != today })
        return (try Fixture("跨日", at: start, timeZone: zone),
                start.addingTimeInterval(SidebarNotebook.WritingSession.idleInterval))
    }

    @Test func liveCompositionDefersRolloverUntilTheNativeClientCancelsIt() async throws {
        let (fixture, due) = try beforeDeadline()
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        try #require(fixture.window.makeFirstResponder(paper))
        let old = fixture.notebook.contents
        let end = NSRange(location: 2, length: 0)
        paper.setMarkedText("hao", selectedRange: NSRange(location: 3, length: 0), replacementRange: end)
        try #require(paper.hasMarkedText() && paper.blankInsertion == nil && Date() < due)
        let origin = scroll.contentView.bounds.origin
        try await fixture.settle { Date() >= due.addingTimeInterval(0.15) }
        #expect(paper.hasMarkedText() && paper.markedRange() == NSRange(location: 2, length: 3))
        #expect(fixture.notebook.contents == old && paper.blankInsertion == nil)
        #expect(scroll.contentView.bounds.origin == origin && fixture.window.firstResponder === paper)
        paper.setMarkedText("", selectedRange: .init(location: 0, length: 0), replacementRange: paper.markedRange())
        try await fixture.settle { !paper.hasMarkedText() && paper.blankInsertion != nil && scroll.contentView.bounds.minY > 0 }
        #expect(paper.string == "跨日" && paper.selectedRange() == end)
        #expect(fixture.notebook.contents == old && !fixture.notebook.documentHistory.manager.canUndo)
    }

    @Test func mountedPaperRefreshesAtThePersistedDeadlineWithoutTypingOrReopening() async throws {
        let (fixture, _) = try beforeDeadline()
        defer { fixture.close() }
        let (paper, scroll) = try await fixture.editor()
        let old = fixture.notebook.contents
        try #require(paper.blankInsertion == nil)
        try await fixture.settle { paper.blankInsertion != nil && scroll.contentView.bounds.minY > 0 }
        #expect(fixture.notebook.contents == old && fixture.notebook.continuousText == "跨日")
        #expect(fixture.notebook.days.count == 1 && paper.string == "跨日")
    }
}
