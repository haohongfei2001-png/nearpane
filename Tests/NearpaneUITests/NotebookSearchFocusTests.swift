import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

/// Open the production search button while the document owns native focus.
/// Input is delivered to the window's actual responder, never directly to the
/// expected search field. The window stays outside the visible desktop.
@MainActor @Suite(.serialized)
struct NotebookSearchFocusTests {
    @Test func aMissingDateCannotAcquireTheCaretWhenWritingCreatesThatDay() async throws {
        _ = NSApplication.shared
        var text = "昨日"
        let paper = NotebookTextEditor.TextView(frame: CGRect(x: 0, y: 0, width: 300, height: 180))
        paper.string = text
        let owner = NotebookTextEditor(text: Binding(get: { text }, set: { text = $0 }),
            identifier: "notebook-editor-document").makeCoordinator()
        paper.delegate = owner
        owner.parent.scrollRequest = 1
        owner.parent.scrollRange = nil
        owner.scheduleDocumentNavigation(in: paper)
        #expect(owner.lastScrollRequest == 1)
        paper.setSelectedRange(NSRange(location: 2, length: 0))
        paper.insertText("甲", replacementRange: paper.selectedRange())
        owner.parent.scrollRange = NSRange(location: 2, length: 0)
        owner.scheduleDocumentNavigation(in: paper)
        await nextMainTurn()
        paper.insertText("乙", replacementRange: paper.selectedRange())
        #expect(paper.string == "昨日甲乙")
        owner.parent.scrollRequest = 2
        owner.scheduleDocumentNavigation(in: paper)
        await nextMainTurn()
        #expect(paper.selectedRange() == NSRange(location: 2, length: 0))
    }

    @Test(arguments: [false, true])
    func returningToPaperAfterFindCompletesRetiresOnlyTheQueuedMatch(focusBeforeUpdate: Bool) async throws {
        _ = NSApplication.shared
        var text = "今天明天，继续写"
        // This case exercises a precise interleaving of main-queue turns.
        // Keep the native responder chain but never route the user's physical
        // keyboard into the test while a deferred selection is outstanding.
        let window = SearchHandoffPanel(contentRect: .init(x: 0, y: 0, width: 740, height: 420),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = try #require(window.contentView)
        let paper = NotebookTextEditor.TextView(frame: CGRect(x: 10, y: 10, width: 300, height: 180))
        paper.isRichText = false
        paper.string = text
        let owner = NotebookTextEditor(text: Binding(get: { text }, set: { text = $0 }),
            identifier: "notebook-editor-document").makeCoordinator()
        paper.delegate = owner
        let search = NativeSearchField.Field(frame: CGRect(x: 10, y: 220, width: 180, height: 28))
        host.addSubview(paper)
        host.addSubview(search)
        window.activateForTest()
        try #require(window.makeFirstResponder(search))
        try #require(window.isKeyWindow && !window.isVisible)
        try #require(window.firstResponder !== paper)
        try #require(window.firstResponder === search.currentEditor())

        // The search is complete. Only its deferred AppKit selection remains.
        let match = NSRange(location: 2, length: 2)
        if focusBeforeUpdate { try #require(window.makeFirstResponder(paper)) }
        owner.parent.scrollRequest = 1
        owner.parent.scrollRange = match
        owner.parent.isAutomaticSearch = true
        owner.scheduleDocumentNavigation(in: paper)
        if !focusBeforeUpdate { try #require(window.makeFirstResponder(paper)) }
        let caret = NSRange(location: text.utf16.count, length: 0)
        paper.setSelectedRange(caret)
        await nextMainTurn()
        #expect(paper.selectedRange() == caret)
        #expect(owner.lastScrollRequest == 1 && paper.string == "今天明天，继续写")
        owner.scheduleDocumentNavigation(in: paper)
        await nextMainTurn()
        let receiver = try #require(window.firstResponder as? NSTextView)
        try #require(receiver === paper)
        receiver.insertText("。", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(text == "今天明天，继续写。")

        // A new explicit navigation while the paper has focus still works.
        owner.parent.isAutomaticSearch = false
        owner.parent.scrollRequest = 2
        owner.scheduleDocumentNavigation(in: paper)
        await nextMainTurn()
        #expect(paper.selectedRange() == match)
    }

    @Test(arguments: [false, true])
    func lateSearchCannotReplaceTheCaretAfterReturningToTheDocument(revisitSearch: Bool) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("今天明天，继续写"))
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: book, kind: .notes)
            .environment(\.accessibilityEnabled, true))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await settle(host) { nativeEditor(in: host) != nil }
        let paper = try #require(nativeEditor(in: host))
        let button = try #require(accessibilityNode(host, identifier: "notebook-show-search"))
        _ = performPress(button)
        if !window.isKeyWindow { window.makeKey() }
        try await settle(host) { nativeSearch(in: host)?.currentEditor() != nil }
        let search = try #require(window.firstResponder as? NSTextView)
        search.insertText("明天", replacementRange: NSRange(location: NSNotFound, length: 0))
        try #require(window.makeFirstResponder(paper))
        let caret = NSRange(location: (paper.string as NSString).length, length: 0)
        paper.setSelectedRange(caret)
        if revisitSearch {
            // The user checks the same query again without entering a new term.
            // A result still in flight belongs to the earlier editing session.
            let field = try #require(nativeSearch(in: host))
            try #require(window.makeFirstResponder(field))
            try #require(window.firstResponder !== paper)
        }
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search-count") != nil }
        await nextMainTurn()
        if revisitSearch {
            #expect(paper.selectedRange() == caret)
            try #require(window.makeFirstResponder(paper))
        }
        #expect(window.firstResponder === paper)
        #expect(paper.selectedRange() == caret)
        paper.insertText("。", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(book.continuousText == "今天明天，继续写。")
        try #require(await book.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "今天明天，继续写。")
    }

    @Test(arguments: [false, true])
    func pendingSearchWaitsForItsOwnKeyWindowAndNeverReclaimsACompletedRequest(attachedBeforeRequest: Bool) async throws {
        _ = NSApplication.shared
        let window = makeWindow()
        let other = makeWindow()
        defer { window.close(); other.close() }
        let host = try #require(window.contentView)
        let paper = NSTextView(frame: .init(x: 10, y: 10, width: 300, height: 180))
        paper.string = "不可被首键覆盖"
        host.addSubview(paper)
        try #require(window.makeFirstResponder(paper))
        paper.selectAll(nil)
        let field = NativeSearchField.Field(frame: .init(x: 10, y: 220, width: 180, height: 28))
        if attachedBeforeRequest { host.addSubview(field) }
        field.requestFocusWhenAttached()
        if !attachedBeforeRequest { host.addSubview(field) }
        other.makeKeyAndOrderFront(nil)
        await nextMainTurn()
        #expect(field.currentEditor() == nil)
        window.makeKeyAndOrderFront(nil)
        await nextMainTurn()
        let receiver = try #require(window.firstResponder as? NSTextView)
        try #require(receiver === field.currentEditor())
        receiver.insertText("查", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(field.stringValue == "查" && paper.string == "不可被首键覆盖")
        try #require(window.makeFirstResponder(paper))
        other.makeKeyAndOrderFront(nil)
        window.makeKeyAndOrderFront(nil)
        await nextMainTurn()
        #expect(window.firstResponder === paper)
    }

    @Test(arguments: [false, true])
    func delayedSearchHonorsNewTypingOnlyInItsOwnWindow(typedInOtherWindow: Bool) async throws {
        _ = NSApplication.shared
        let window = makeWindow(), other = makeWindow()
        defer { window.close(); other.close() }
        let host = try #require(window.contentView)
        let paper = NSTextView(frame: .init(x: 10, y: 10, width: 300, height: 180))
        let peer = NSTextView(frame: paper.frame)
        host.addSubview(paper)
        other.contentView?.addSubview(peer)
        let field = NativeSearchField.Field(frame: .init(x: 10, y: 220, width: 180, height: 28))
        field.isEnabled = false
        host.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        try #require(window.makeFirstResponder(paper))
        field.requestFocusWhenAttached()
        if typedInOtherWindow {
            other.makeKeyAndOrderFront(nil)
            try #require(other.makeFirstResponder(peer))
        }
        let target = typedInOtherWindow ? other : window
        let receiver = try #require(target.firstResponder as? NSTextView)
        receiver.insertText("新", replacementRange: NSRange(location: NSNotFound, length: 0))
        try #require(receiver.string == "新")
        if typedInOtherWindow { window.makeKeyAndOrderFront(nil) }
        try #require(window.isKeyWindow)
        field.isEnabled = true
        field.resumePendingFocus()
        await nextMainTurn()
        let recipient = try #require(window.firstResponder as? NSTextView)
        if typedInOtherWindow {
            try #require(recipient === field.currentEditor())
        } else {
            try #require(recipient === paper && field.currentEditor() == nil)
        }
        recipient.insertText("续", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(field.stringValue == (typedInOtherWindow ? "续" : ""))
        #expect(paper.string == (typedInOtherWindow ? "" : "新续"))
        #expect(peer.string == (typedInOtherWindow ? "新" : ""))
    }

    @Test func pendingFindCannotInterruptAnUncommittedCandidateAndANewRequestStillWorks() async throws {
        _ = NSApplication.shared
        let window = makeWindow()
        defer { window.close() }
        let host = try #require(window.contentView)
        let paper = NSTextView(frame: .init(x: 10, y: 10, width: 300, height: 180))
        let field = NativeSearchField.Field(frame: .init(x: 10, y: 220, width: 180, height: 28))
        host.addSubview(paper)
        host.addSubview(field)
        window.makeKeyAndOrderFront(nil)
        try #require(window.makeFirstResponder(paper))
        paper.string = "正文"
        let end = NSRange(location: 2, length: 0)
        paper.setSelectedRange(end)
        paper.setMarkedText("ni", selectedRange: .init(location: 2, length: 0), replacementRange: end)
        try #require(paper.hasMarkedText())
        let marked = paper.markedRange()
        // The field can attach after the candidate has already appeared.
        // No text change is sent between attachment and the deferred retry.
        field.isEnabled = false
        field.requestFocusWhenAttached()
        field.isEnabled = true
        field.resumePendingFocus()
        await nextMainTurn()
        try #require(window.firstResponder === paper && paper.markedRange() == marked)
        paper.insertText("你", replacementRange: marked)
        field.resumePendingFocus()
        #expect(window.firstResponder === paper && paper.string == "正文你")
        field.requestFocusWhenAttached()
        let recipient = try #require(window.firstResponder as? NSTextView)
        try #require(recipient === field.currentEditor())
        recipient.insertText("查", replacementRange: .init(location: NSNotFound, length: 0))
        #expect(field.stringValue == "查" && paper.string == "正文你")
    }

    @Test func closingFindRetiresAnUnappliedMatchButNotADateJump() async throws {
        _ = NSApplication.shared
        var text = "今天明天"
        let session = NotebookTextEditor.Session()
        let host = NSHostingView(rootView: NotebookTextEditor(
            text: Binding(get: { text }, set: { text = $0 }),
            identifier: "notebook-editor-document", session: session))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await settle(host) { nativeEditor(in: host) != nil }
        let paper = try #require(nativeEditor(in: host))
        let owner = try #require(paper.delegate as? NotebookTextEditor.Coordinator)
        try #require(window.makeFirstResponder(paper))
        let caret = NSRange(location: 4, length: 0)
        paper.setSelectedRange(caret)
        owner.parent.scrollRequest = 1
        owner.parent.scrollRange = .init(location: 0, length: 2)
        owner.scheduleDocumentNavigation(in: paper)
        session.clearSearchSelection()
        await nextMainTurn()
        try #require(paper.selectedRange() == caret)
        let recipient = try #require(window.firstResponder as? NSTextView)
        recipient.insertText("。", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(text == "今天明天。")

        owner.parent.scrollRequest = 2
        owner.parent.scrollRange = .init(location: 2, length: 0)
        owner.scheduleDocumentNavigation(in: paper)
        session.clearSearchSelection()
        await nextMainTurn()
        #expect(paper.selectedRange() == NSRange(location: 2, length: 0))
    }

    @Test func navigatingAnInactiveSearchLeavesTheKeyPanelsCompositionIntact() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        try #require(notebook.updateContinuousText("甲乙甲"))
        let navigation = SettingsNavigation()
        navigation.rememberNotebookBookmark(.init(query: "甲", selectedDate: nil, targetBlockID: nil,
            handledLinkRevision: nil), for: .memoArchive)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes,
            navigation: navigation).environment(\.accessibilityEnabled, true))
        let window = makeWindow(), peer = makeWindow()
        defer { window.close(); peer.close() }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        let next = "notebook-search-next"
        try await settle(host) { button(next, in: host)?.window === window }
        let action = try #require(button(next, in: host))
        let paper = try #require(nativeEditor(in: host))
        var other = "另一窗口"
        let composer = NotebookTextEditor.TextView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        composer.string = other
        let owner = NotebookTextEditor(text: Binding(get: { other }, set: { other = $0 }),
            identifier: "notebook-editor-sidebar").makeCoordinator()
        composer.delegate = owner
        defer { withExtendedLifetime(owner) {} }
        peer.contentView?.addSubview(composer)
        peer.makeKeyAndOrderFront(nil)
        try #require(peer.makeFirstResponder(composer))
        composer.setMarkedText("pin", selectedRange: .init(location: 3, length: 0),
                               replacementRange: .init(location: 4, length: 0))
        try #require(composer.hasMarkedText())
        let marked = composer.markedRange()
        try #require(action.accessibilityPerformPress())
        try await settle(host) { paper.selectedRange() == NSRange(location: 2, length: 1) }
        try #require(peer.firstResponder === composer)
        #expect(composer.markedRange() == marked && other == "另一窗口")
        composer.insertText("拼", replacementRange: marked)
        #expect(other == "另一窗口拼" && notebook.continuousText == "甲乙甲")
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "甲乙甲")
    }

    @Test func closingSearchResetsTheNextQueryToItsFirstRealMatch() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notebook = SidebarNotebook(directory: directory)
        try #require(notebook.updateContinuousText("红 红 红 蓝 蓝"))
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes)
            .environment(\.accessibilityEnabled, true))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); try? FileManager.default.removeItem(at: directory) }
        try await settle(host) { nativeEditor(in: host) != nil }
        let paper = try #require(nativeEditor(in: host))
        func press(_ id: String) throws {
            let node = try #require(accessibilityNode(host, identifier: id))
            _ = performPress(node)
        }
        func find(_ term: String) async throws {
            try press("notebook-show-search")
            if !window.isKeyWindow { window.makeKey() }
            try #require(window.isKeyWindow)
            try await settle(host) { nativeSearch(in: host)?.currentEditor() != nil }
            let editor = try #require(window.firstResponder as? NSTextView)
            try #require(editor === nativeSearch(in: host)?.currentEditor())
            editor.insertText(term, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        try await find("红")
        try await settle(host) { paper.selectedRange() == NSRange(location: 0, length: 1) }
        try press("notebook-search-previous")
        try await settle(host) { paper.selectedRange() == NSRange(location: 4, length: 1) }
        try press("notebook-close-search")
        try await settle(host) { nativeSearch(in: host) == nil }
        try await find("蓝")
        try await settle(host) { paper.selectedRange() == NSRange(location: 6, length: 1) }
        try press("notebook-search-next")
        try await settle(host) { paper.selectedRange() == NSRange(location: 8, length: 1) }
        let field = try #require(nativeSearch(in: host)?.currentEditor() as? NSTextView)
        field.insertText("紫", replacementRange: NSRange(location: 1, length: 0))
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search-no-match") != nil }
        #expect(paper.selectedRange() == NSRange(location: 9, length: 0))
        #expect(window.firstResponder === field)
        field.deleteBackward(nil)
        try await settle(host) { paper.selectedRange() == NSRange(location: 6, length: 1) }
        #expect(notebook.continuousText == "红 红 红 蓝 蓝")
    }

    @Test(arguments: ["旧段🧪\n", "旧段🧪", String(repeating: "较长的历史\n", count: 40)])
    func libraryResumesAfterTrailingLegacyDraftWithoutRedatingHistory(history: String) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let book = SidebarNotebook(directory: directory)
        let utc = TimeZone(secondsFromGMT: 0)!
        let first = try #require(ISO8601DateFormatter().date(from: "2020-12-06T08:00:00Z"))
        let draft = first.addingTimeInterval(86_400)
        let lastEdit = first.addingTimeInterval(7 * 86_400)
        let today = SidebarNotebook.localDayKey(for: Date())
        // Legacy profiles can have empty blocks on both sides of the last
        // visible paragraph. Its most recent correction was not a new entry.
        try #require(book.edit { data in
            for (body, date) in [("", first), ("", first), (history, first), ("", draft)] {
                let block = SidebarNotebook.Record(body: body, createdAt: date,
                    updatedAt: body.isEmpty ? date : lastEdit, timeZoneIdentifier: utc.identifier, joinsPrevious: true)
                data.appendForSidebar(block, at: date)
            }
            data.writingSession = .init(startedAt: lastEdit, lastEditedAt: lastEdit,
                localDayKey: "2020-12-13", timeZoneIdentifier: utc.identifier)
        })
        let saved = book.contents
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: book, kind: .notes)
            .environment(\.accessibilityEnabled, true))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); _ = book.finishSavingSynchronously() }
        try await settle(host) { nativeEditor(in: host)?.blankInsertion != nil }
        let paper = try #require(nativeEditor(in: host))
        let entry = try #require(button("notebook-jump-today", in: host))
        let end = NSRange(location: history.utf16.count, length: 0)
        #expect(paper.writingMarker == NotebookTextEditor.DateMarker(offset: end.location, title: today))
        #expect(paper.dateMarkers.map(\.title) == ["2020-12-06"])
        paper.setSelectedRange(NSRange(location: 0, length: 1))
        paper.scrollRangeToVisible(paper.selectedRange())
        try #require(entry.accessibilityPerformPress())
        #expect(window.firstResponder === paper && paper.selectedRange() == end)
        #expect(book.contents == saved && paper.string == history)
        let top = try #require(paper.blankInsertion?.top)
        #expect(paper.visibleRect.minY <= top - NotebookTextEditor.TextView.dateMarkerHeight + 1)
        #expect(paper.visibleRect.maxY > top)
        #expect(paper.characterIndexForInsertion(at: NSPoint(x: 2, y: top + 4)) == end.location)
        // No extra focus click. The first actual commit owns the new day.
        paper.insertText("续写", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle(host) { paper.writingMarker == nil && paper.dateMarkers.count == 2 }
        #expect(book.continuousText == history + "续写")
        #expect(book.days.dropLast().elementsEqual(saved.days))
        #expect(book.documentDateMarkers.map(\.title) == ["2020-12-06", today])
        paper.undo(nil)
        try await settle(host) { paper.writingMarker?.title == today && paper.string == history }
        paper.redo(nil)
        try await settle(host) { paper.writingMarker == nil && paper.string == history + "续写" }
        try #require(entry.accessibilityPerformPress())
        paper.insertText("。", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(await book.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.continuousText == history + "续写。")
        #expect(reopened.documentDateMarkers.map(\.title) == ["2020-12-06", today])
    }

    @Test func dateStaysVisibleAcrossFirstReturnAndComposedInput() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let book = SidebarNotebook(directory: directory)
        let old = Date().addingTimeInterval(-172_800)
        try #require(book.updateContinuousText("昨日", at: old))
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: book, kind: .notes)
            .environment(\.accessibilityEnabled, true))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); _ = book.finishSavingSynchronously() }
        try await settle(host) { nativeEditor(in: host)?.blankInsertion != nil }
        let paper = try #require(nativeEditor(in: host))
        try #require(window.makeFirstResponder(paper))
        let today = SidebarNotebook.localDayKey(for: Date())
        let start = try #require(paper.blankInsertion?.top)
        paper.insertText("\n", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle(host) { paper.writingMarker?.offset == 3 && paper.blankInsertion?.offset == 3 }
        #expect(paper.writingMarker?.title == today && book.continuousText == "昨日\n")
        let position = try #require(paper.blankInsertion?.top)
        #expect(abs(position - start) < 1.5)
        paper.setMarkedText("jin", selectedRange: NSRange(location: 3, length: 0),
                            replacementRange: NSRange(location: 3, length: 0))
        try #require(paper.hasMarkedText())
        #expect(book.continuousText == "昨日\n" && book.documentDateMarkers.count == 2)
        paper.insertText("今天", replacementRange: paper.markedRange())
        try await settle(host) { paper.writingMarker == nil && paper.blankInsertion == nil }
        #expect(paper.dateMarkers.map(\.title) == [SidebarNotebook.localDayKey(for: old), today])
        #expect(book.continuousText == "昨日\n今天")
    }

    @Test func anExplicitEndJumpSurvivesPendingResultsAndTheNextQueryCanNavigateAgain() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notebook = SidebarNotebook(directory: directory)
        let original = "清晨的风，傍晚的灯"
        try #require(notebook.updateContinuousText(original))
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes)
            .environment(\.accessibilityEnabled, true))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); try? FileManager.default.removeItem(at: directory) }
        try await settle(host) { nativeEditor(in: host) != nil }
        let paper = try #require(nativeEditor(in: host))
        let open = try #require(accessibilityNode(host, identifier: "notebook-show-search"))
        _ = performPress(open)
        if !window.isKeyWindow { window.makeKey() }
        try await settle(host) { nativeSearch(in: host)?.currentEditor() != nil }
        let receiver = try #require(window.firstResponder as? NSTextView)
        try #require(receiver === nativeSearch(in: host)?.currentEditor())
        let latest = try #require(accessibilityNode(host, identifier: "notebook-jump-today"))
        paper.setSelectedRange(NSRange(location: 1, length: 0))
        receiver.insertText("清晨", replacementRange: NSRange(location: NSNotFound, length: 0))
        // Issue the command in the same turn, before the asynchronous search
        // can deliver its first result. Wait for both independent effects.
        try #require(performPress(latest))
        #expect(window.firstResponder === paper)
        #expect(paper.selectedRange() == NSRange(location: original.utf16.count, length: 0))
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search-count") != nil }
        await nextMainTurn()
        host.layoutSubtreeIfNeeded()
        await nextMainTurn()
        #expect(paper.selectedRange() == NSRange(location: original.utf16.count, length: 0))
        let field = try #require(nativeSearch(in: host))
        if field.currentEditor() == nil { try #require(window.makeFirstResponder(field)) }
        let input = try #require(field.currentEditor() as? NSTextView)
        input.insertText("傍晚", replacementRange: NSRange(location: 0, length: input.string.utf16.count))
        try await settle(host) { paper.selectedRange() == (original as NSString).range(of: "傍晚") }
        #expect(notebook.continuousText == original)
    }

    @Test func unconfirmedSearchCompositionCannotNavigateOrSubmitTheDocument() async throws {
        _ = NSApplication.shared
        var query = ""
        var submissions = 0
        let host = NSHostingView(rootView: NativeSearchField(
            text: Binding(get: { query }, set: { query = $0 }),
            prompt: "搜索", identifier: "search-pinyin", focusWhenAttached: true,
            onSubmit: { submissions += 1 }))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await settle(host) { nativeSearch(in: host)?.currentEditor() != nil }
        let field = try #require(nativeSearch(in: host))
        let receiver = try #require(field.currentEditor() as? NSTextView)
        let delegate = try #require(field.delegate as? NativeSearchField.Coordinator)
        receiver.insertText("原", replacementRange: .init(location: 0, length: 0))
        try #require(query == "原")
        receiver.setMarkedText("wen", selectedRange: .init(location: 3, length: 0),
                               replacementRange: .init(location: 1, length: 0))
        try #require(receiver.hasMarkedText())
        // Field editors can report a change before the candidate is committed.
        delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        await nextMainTurn()
        #expect(query == "原")
        #expect(!delegate.control(field, textView: receiver, doCommandBy: Selector(("insertNewline:"))))
        #expect(submissions == 0)
        #expect(receiver.hasMarkedText() && window.firstResponder === receiver)
        receiver.insertText("文", replacementRange: receiver.markedRange())
        #expect(query == "原文")
        #expect(delegate.control(field, textView: receiver, doCommandBy: Selector(("insertNewline:"))))
        #expect(submissions == 1)
    }

    @Test func taskComposerKeepsAnUnsentNativeDraftAcrossBoardTeardown() async throws {
        _ = NSApplication.shared
        let session = TaskBoardSession()
        var committed = ""
        var submissions = 0
        func content() -> AnyView {
            AnyView(NativeSearchField(text: Binding(get: { committed }, set: {
                committed = $0
                session.draft = $0
            }), prompt: "添加待办", identifier: "task-draft-retention",
                focusWhenAttached: true, reference: session.composer,
                retainVisibleDraft: { session.draft = $0 }, onSubmit: { submissions += 1 }))
        }
        let host = NSHostingView(rootView: content())
        let panel = SearchHandoffPanel(contentRect: .init(x: 0, y: 0, width: 260, height: 80),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        let field = try #require(nativeSearch(in: host))
        panel.activateForTest()
        let input = try #require(field.currentEditor() as? NSTextView)
        let delegate = try #require(field.delegate as? NativeSearchField.Coordinator)
        input.insertText("原", replacementRange: .init(location: 0, length: 0))
        #expect(committed == "原")
        input.setMarkedText("wen", selectedRange: .init(location: 3, length: 0),
                            replacementRange: .init(location: 1, length: 0))
        try #require(input.hasMarkedText())
        delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        #expect(session.draft == "原wen" && committed == "原")
        #expect(!delegate.control(field, textView: input, doCommandBy: Selector(("insertNewline:"))))
        #expect(submissions == 0)
        // An explicitly discarded marked segment must not be resurrected.
        input.insertText("", replacementRange: input.markedRange())
        delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        #expect(!input.hasMarkedText() && session.draft == "原" && committed == "原")
        input.setMarkedText("wen", selectedRange: .init(location: 3, length: 0),
                            replacementRange: .init(location: 1, length: 0))
        try #require(input.hasMarkedText())
        delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        let visible = input.string
        host.rootView = AnyView(Color.clear)
        try await settle(host) { field.delegate == nil }
        #expect(session.draft == visible && submissions == 0)

        committed = session.draft
        host.rootView = content()
        try await settle(host) { nativeSearch(in: host)?.stringValue == visible }
        #expect(submissions == 0 && !panel.isVisible)
    }

    @Test func rapidReopenKeepsFirstSearchKeystrokesSeparateFromLateDocumentComposition() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notebook = SidebarNotebook(directory: directory)
        let original = "原始正文"
        try #require(notebook.updateContinuousText(original))
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes)
            .environment(\.accessibilityEnabled, true))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); try? FileManager.default.removeItem(at: directory) }
        try await settle(host) { nativeEditor(in: host) != nil }
        let paper = try #require(nativeEditor(in: host))
        var expected = original
        for term in ["原", "始", "文"] {
            try await settle(host) { button("notebook-show-search", in: host) != nil }
            let open = try #require(button("notebook-show-search", in: host))
            if !window.isKeyWindow { window.makeKey() }
            try #require(window.makeFirstResponder(paper))
            let insertion = NSRange(location: expected.utf16.count, length: 0)
            paper.setSelectedRange(insertion)
            paper.setMarkedText("ni hao", selectedRange: .init(location: 6, length: 0), replacementRange: insertion)
            try #require(paper.hasMarkedText())
            try #require(open.accessibilityPerformPress())
            try await settle(host) { nativeSearch(in: host)?.window === window }
            if !window.isKeyWindow { window.makeKey() }
            let field = try #require(nativeSearch(in: host))
            let receiver = try #require(window.firstResponder as? NSTextView)
            try #require(receiver === field.currentEditor() && field.stringValue.isEmpty)
            receiver.insertText(term, replacementRange: .init(location: NSNotFound, length: 0))
            #expect(field.stringValue == term && notebook.continuousText == expected)
            try #require(paper.hasMarkedText())
            paper.insertText("你好", replacementRange: paper.markedRange())
            expected += "你好"
            #expect(window.firstResponder === receiver && field.stringValue == term)
            #expect(notebook.continuousText == expected)
            let close = try #require(button("notebook-close-search", in: host))
            try #require(close.accessibilityPerformPress())
            try await settle(host) { nativeSearch(in: host) == nil }
        }
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).continuousText == expected)
    }

    @Test(arguments: [0, 1, 2])
    func openingSearchProtectsTheDocumentAndRoutesTheFirstKeys(selection: Int) async throws {
        _ = NSApplication.shared
        try await exerciseSearch(selection: selection, window: makeWindow())
    }

    @Test(arguments: [0, 1, 2])
    func unorderedSearchHandoffKeepsTheOriginalPaper(selection: Int) async throws {
        _ = NSApplication.shared
        let panel = SearchHandoffPanel(contentRect: .init(x: 0, y: 0, width: 740, height: 420),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        try await exerciseSearch(selection: selection, window: panel)
        #expect(!panel.isVisible)
    }

    private func exerciseSearch(selection: Int, window: NSPanel) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-search-focus-" + UUID().uuidString)
        let notebook = SidebarNotebook(directory: directory)
        let original = "freshbaseanchor"
        try #require(notebook.updateContinuousText(original))
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.accessibilityEnabled, true))
        window.contentView = host
        if let simulation = window as? SearchHandoffPanel { simulation.activateForTest() }
        else { window.makeKeyAndOrderFront(nil) }
        defer { window.close(); try? FileManager.default.removeItem(at: directory) }
        try await settle(host) { nativeEditor(in: host) != nil }
        let paper = try #require(nativeEditor(in: host))
        try #require(window.isKeyWindow && window.makeFirstResponder(paper))
        let ranges = [NSRange(location: original.utf16.count, length: 0),
                      NSRange(location: 9, length: 6), NSRange(location: 0, length: original.utf16.count)]
        func focusState() -> String {
            let field = nativeSearch(in: host)
            let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
            return "receiver=\(responder) key=\(window.isKeyWindow) mounted=\(field != nil) attached=\(field?.window === window) editor=\(field?.currentEditor() != nil) bounds=\(String(describing: field?.bounds))"
        }
        func checkInputWindow() throws {
            // A nonactivating offscreen panel can lose key status while
            // switching responders. No physical key could reach it then.
            // The document must already be protected, even before reentry.
            #expect(window.firstResponder !== paper, "\(focusState())")
            if !window.isKeyWindow { window.makeKey() }
            try #require(window.isKeyWindow, "\(focusState())")
            // No waiting for a field editor. Check the very first recipient.
        }
        paper.setSelectedRange(ranges[selection])
        let open = try #require(accessibilityNode(host, identifier: "notebook-show-search"))
        _ = performPress(open) // One actual production action; a false AX receipt is not retried.
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search") != nil }
        await nextMainTurn()
        try checkInputWindow()

        for character in "findme" {
            let receiver = try #require(window.firstResponder as? NSTextView, "\(focusState())")
            #expect(receiver === nativeSearch(in: host)?.currentEditor(), "\(focusState())")
            receiver.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let search = try #require(accessibilityNode(host, identifier: "notebook-search"))
        #expect((objectValue(search, "accessibilityValue") as? String ?? legacyValue(search, "AXValue") as? String) == "findme")
        #expect(window.firstResponder !== paper)
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search-no-match") != nil }
        #expect(paper.selectedRange() == ranges[selection], "No match must preserve a manually chosen range or insertion point.")
        #expect(paper.string == original && notebook.continuousText == original)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).continuousText == original)

        let close = try #require(accessibilityNode(host, identifier: "notebook-close-search"))
        _ = performPress(close)
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search") == nil }
        try #require(window.makeFirstResponder(paper))
        let reopen = try #require(accessibilityNode(host, identifier: "notebook-show-search"))
        _ = performPress(reopen)
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search") != nil }
        await nextMainTurn()
        try checkInputWindow()
        let receiver = try #require(window.firstResponder as? NSTextView, "\(focusState())")
        #expect(receiver === nativeSearch(in: host)?.currentEditor(), "\(focusState())")
        #expect(receiver.string.isEmpty, "Closing search must clear the shared field editor.")
        receiver.insertText("again", replacementRange: NSRange(location: NSNotFound, length: 0))
        let edited = receiver.string
        let reopened = try #require(accessibilityNode(host, identifier: "notebook-search"))
        let observed = objectValue(reopened, "accessibilityValue") as? String ?? legacyValue(reopened, "AXValue") as? String
        let field = nativeSearch(in: host)?.stringValue
        #expect(edited == "again", "\(focusState())")
        #expect(field == "again", "\(focusState())")
        #expect(observed == "again", "editor=\(edited.debugDescription) field=\(String(describing: field)) \(focusState())")
        #expect(paper.string == original && notebook.continuousText == original)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).continuousText == original)
    }

    @Test func returningToResultsWaitsForAnExplicitClickBeforeInstallingTheSearchEditor() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notebook = SidebarNotebook(directory: directory)
        let original = "段落一\n段落二\n段落三"
        try #require(notebook.updateContinuousText(original))
        let navigation = SettingsNavigation()
        navigation.rememberNotebookBookmark(.init(query: "段落", selectedDate: nil, targetBlockID: nil,
            handledLinkRevision: nil, searchMatchIndex: 1), for: .memoArchive)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes,
            navigation: navigation).environment(\.accessibilityEnabled, true))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); try? FileManager.default.removeItem(at: directory) }
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search-count") != nil }
        let paper = try #require(nativeEditor(in: host))
        let resume = try #require(accessibilityNode(host, identifier: "notebook-resume-search"))
        let count = try #require(accessibilityNode(host, identifier: "notebook-search-count"))
        let label = objectValue(count, "accessibilityValue") as? String ?? legacyValue(count, "AXValue") as? String
        #expect(label == "2 / 3")
        #expect(nativeSearch(in: host) == nil)
        #expect(paper.selectedRange().length == 0)
        _ = performPress(resume)
        try await settle(host) { nativeSearch(in: host)?.currentEditor() != nil }
        #expect(nativeSearch(in: host)?.stringValue == "段落")
        #expect(window.firstResponder !== paper)
        #expect(notebook.continuousText == original)
    }

    @Test(arguments: [false, true])
    func aSingleSearchPressDuringCompositionKeepsTheLateCommitInTheDocument(restoring: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notebook = SidebarNotebook(directory: directory)
        let original = "已经上屏的中文。"
        try #require(notebook.updateContinuousText(original))
        let navigation = SettingsNavigation()
        let query = restoring ? "保留" : ""
        if restoring {
            navigation.rememberNotebookBookmark(.init(query: query, selectedDate: nil, targetBlockID: nil,
                handledLinkRevision: nil, searchMatchIndex: 0), for: .memoArchive)
        }
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes,
            navigation: navigation).environment(\.accessibilityEnabled, true))
        let window = makeWindow()
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); try? FileManager.default.removeItem(at: directory) }
        let entry = restoring ? "notebook-resume-search" : "notebook-show-search"
        try await settle(host) { nativeEditor(in: host) != nil && accessibilityNode(host, identifier: entry) != nil }
        let paper = try #require(nativeEditor(in: host))
        let action = try #require(accessibilityNode(host, identifier: entry))
        try #require(window.makeFirstResponder(paper))
        let end = NSRange(location: original.utf16.count, length: 0)
        paper.setSelectedRange(end)
        // Direct setMarkedText keeps this client pending past resignation.
        // Simulate the final IME callback separately from the search keystroke.
        paper.setMarkedText("ni hao", selectedRange: .init(location: 6, length: 0), replacementRange: end)
        try #require(paper.hasMarkedText() && notebook.continuousText == original)
        _ = performPress(action)
        try await settle(host) { nativeSearch(in: host)?.window === window }
        await nextMainTurn()
        let field = try #require(nativeSearch(in: host))
        if !window.isKeyWindow { window.makeKey() }
        try #require(window.isKeyWindow)
        let receiver = try #require(window.firstResponder as? NSTextView)
        try #require(receiver === field.currentEditor() && field.stringValue == query)
        try #require(paper.hasMarkedText())
        let marked = paper.markedRange()
        let selection = paper.selectedRange()
        receiver.insertText("查", replacementRange: .init(location: NSNotFound, length: 0))
        #expect(field.stringValue.contains("查"))
        #expect(paper.markedRange() == marked && paper.selectedRange() == selection)
        #expect(notebook.continuousText == original)
        let typedQuery = field.stringValue
        paper.insertText("nihao", replacementRange: marked)
        #expect(!paper.hasMarkedText() && notebook.continuousText == original + "nihao")
        #expect(window.firstResponder === receiver && field.stringValue == typedQuery)

        // Clicking the already editable field still works after committed
        // Chinese input. A no-match search must preserve the selected text.
        try #require(window.makeFirstResponder(paper))
        paper.insertText("你好", replacementRange: NSRange(location: paper.string.utf16.count, length: 0))
        let selected = NSRange(location: 0, length: 2)
        paper.setSelectedRange(selected)
        host.layoutSubtreeIfNeeded()
        let frame = field.convert(field.bounds, to: nil)
        try #require(frame.width > 0 && frame.height > 0)
        try click(CGPoint(x: frame.midX, y: frame.midY), in: window)
        let next = try #require(window.firstResponder as? NSTextView)
        try #require(next === field.currentEditor())
        next.insertText("探", replacementRange: .init(location: NSNotFound, length: 0))
        #expect(field.stringValue.contains("探"))
        try await settle(host) { accessibilityNode(host, identifier: "notebook-search-no-match") != nil }
        #expect(paper.selectedRange() == selected)
        let expected = original + "nihao你好"
        #expect(paper.string == expected && notebook.continuousText == expected)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).continuousText == expected)
    }

    @Test func surroundingClicksOpenProductionSearchWithoutTouchingTheDocument() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notebook = SidebarNotebook(directory: directory)
        try #require(notebook.updateContinuousText("保留正文"))
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes)
            .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
        let window = makeWindow()
        host.sizingOptions = []
        host.frame = window.contentLayoutRect
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); try? FileManager.default.removeItem(at: directory) }
        // The virtual AX element and a native view may have different coordinate
        // conventions offscreen. Use the real view for geometry, dispatch mouse
        // events through its window and independently require the search field.
        for delta in [CGPoint.zero, CGPoint(x: 11, y: 0), CGPoint(x: -11, y: 0),
                      CGPoint(x: 0, y: 11), CGPoint(x: 0, y: -11)] {
            try await settle(host) { button("notebook-show-search", in: host)?.window === window }
            let target = try #require(button("notebook-show-search", in: host))
            let rect = target.convert(target.bounds, to: nil)
            try #require(rect.width >= 28 && rect.height >= 28)
            let point = CGPoint(x: rect.midX + delta.x, y: rect.midY + delta.y)
            let eventPoint = host.convert(point, from: nil)
            let hit = host.hitTest(host.convert(eventPoint, to: host.superview))
            print("NOTE_SEARCH_CLICK rect=\(rect) delta=\(delta) hit=\(String(describing: hit))")
            try #require(hit === target || hit?.isDescendant(of: target) == true)
            try click(point, in: window)
            try await settle(host) { nativeSearch(in: host)?.currentEditor() != nil }
            let close = try #require(button("notebook-close-search", in: host))
            try #require(close.accessibilityPerformPress())
            try await settle(host) { nativeSearch(in: host) == nil }
        }
        #expect(notebook.continuousText == "保留正文")
    }

    @Test func reentrantSearchAttachmentPreservesTheFirstEditAcrossAStaleViewUpdate() async throws {
        _ = NSApplication.shared
        // Deliberately unordered. The panel simulates key transitions without
        // receiving any hardware input or taking over the active application.
        let panel = SearchHandoffPanel(contentRect: .init(x: 0, y: 0, width: 260, height: 80),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        var query = ""
        func content(_ snapshot: String) -> NativeSearchField {
            NativeSearchField(text: Binding(get: { snapshot }, set: { query = $0 }),
                prompt: "Search", identifier: "search-transfer", focusWhenAttached: true)
        }
        let host = NSHostingView(rootView: content(""))
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        let field = try #require(nativeSearch(in: host))
        panel.activateForTest()
        try #require(panel.fieldRequests == 1)
        let editor = try #require(field.currentEditor() as? NSTextView)
        try #require(panel.firstResponder === editor && !panel.isVisible)
        editor.insertText("first", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(query == "first")
        host.rootView = content("stale")
        host.layoutSubtreeIfNeeded()
        await nextMainTurn()
        #expect(editor.string == "first")
        #expect(field.stringValue == "first" && field.accessibilityValue() == "first")
        #expect(panel.firstResponder === editor && panel.fieldRequests == 1)
        try #require(panel.makeFirstResponder(nil))
        host.rootView = content("external")
        host.layoutSubtreeIfNeeded()
        try await settle(host) { field.stringValue == "external" }
        #expect(panel.firstResponder !== editor)
    }

    @Test func aFulfilledSearchRequestDoesNotRecaptureFocusOnUpdatesOrReattachment() async throws {
        _ = NSApplication.shared
        var query = ""
        func content() -> some View {
            NativeSearchField(text: Binding(get: { query }, set: { query = $0 }),
                prompt: "Search", identifier: "native-search-lifecycle", focusWhenAttached: true)
        }
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 740, height: 420))
        let previous = NSTextView(frame: CGRect(x: 0, y: 80, width: 300, height: 100))
        let host = NSHostingView(rootView: content())
        host.frame = CGRect(x: 0, y: 0, width: 260, height: 28)
        container.addSubview(previous); container.addSubview(host)
        let window = makeWindow()
        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await settle(host) {
            guard let search = nativeSearch(in: host), let editor = search.currentEditor() else { return false }
            return editor === window.firstResponder
        }
        let search = try #require(nativeSearch(in: host))
        try #require(window.makeFirstResponder(previous))
        query = "updated"
        host.rootView = content()
        try await settle(host) { search.stringValue == query }
        await nextMainTurn()
        #expect(window.firstResponder === previous)
        host.removeFromSuperview(); container.addSubview(host)
        await nextMainTurn()
        #expect(window.firstResponder === previous)
    }

    @Test func temporarilyDisabledSearchResumesItsPendingRequestExactlyOnce() async throws {
        _ = NSApplication.shared
        var query = "原查询"
        func content(enabled: Bool) -> some View {
            NativeSearchField(text: Binding(get: { query }, set: { query = $0 }),
                prompt: "Search", identifier: "deferred-search-enable", focusWhenAttached: true)
                .disabled(!enabled)
        }
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 740, height: 420))
        let previous = NSTextView(frame: CGRect(x: 0, y: 80, width: 300, height: 100))
        previous.string = "保留正文"
        let host = NSHostingView(rootView: content(enabled: false))
        host.frame = CGRect(x: 0, y: 0, width: 260, height: 28)
        container.addSubview(previous); container.addSubview(host)
        let window = makeWindow()
        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await settle(host) { nativeSearch(in: host)?.isEnabled == false }
        let search = try #require(nativeSearch(in: host))
        try #require(window.makeFirstResponder(previous))
        await nextMainTurn()
        #expect(window.firstResponder === previous && search.currentEditor() == nil)
        host.rootView = content(enabled: true)
        try await settle(host) {
            guard let editor = search.currentEditor() else { return false }
            return editor === window.firstResponder
        }
        #expect(nativeSearch(in: host) === search && search.stringValue == "原查询")
        let receiver = try #require(window.firstResponder as? NSTextView)
        receiver.setSelectedRange(NSRange(location: receiver.string.utf16.count, length: 0))
        receiver.insertText("新", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(query == "原查询新" && previous.string == "保留正文")
        try #require(window.makeFirstResponder(previous))
        host.rootView = content(enabled: false)
        try await settle(host) { !search.isEnabled }
        host.rootView = content(enabled: true)
        try await settle(host) { search.isEnabled }
        await nextMainTurn()
        #expect(window.firstResponder === previous, "A fulfilled request must not reclaim focus.")
    }

    @Test func dismantlingAnUnfulfilledSearchCancelsItsAttachmentRequest() async throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: AnyView(NativeSearchField(text: .constant(""), prompt: "Search",
            identifier: "cancelled-search", focusWhenAttached: true)))
        host.frame = CGRect(x: 0, y: 0, width: 260, height: 28)
        let window = makeWindow()
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        try #require(!window.isKeyWindow)
        try await settle(host) { nativeSearch(in: host) != nil }
        let search = try #require(nativeSearch(in: host))
        await nextMainTurn()
        #expect(search.currentEditor() == nil, "Showing a search in a background window must not activate it.")
        host.rootView = AnyView(Color.clear)
        try await settle(host) { search.delegate == nil && search.window == nil }

        let container = NSView(frame: CGRect(x: 0, y: 0, width: 740, height: 420))
        let previous = NSTextView(frame: CGRect(x: 0, y: 80, width: 300, height: 100))
        container.addSubview(previous)
        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        try #require(window.makeFirstResponder(previous))
        container.addSubview(search)
        await nextMainTurn()
        #expect(window.firstResponder === previous)
    }

    private func click(_ point: CGPoint, in window: NSWindow) throws {
        let now = ProcessInfo.processInfo.systemUptime
        let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: now, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
            timestamp: now + 0.02, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        NSApp.postEvent(up, atStart: true)
        window.sendEvent(down)
        while let event = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
            window.sendEvent(event)
        }
    }

    private func makeWindow() -> NSPanel {
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let window = NotebookSearchPanel(contentRect: CGRect(origin: origin, size: CGSize(width: 740, height: 420)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        return window
    }

    private func button(_ identifier: String, in view: NSView) -> NativeActionButton.Button? {
        if let action = view as? NativeActionButton.Button,
           action.accessibilityIdentifier() == identifier { return action }
        for child in view.subviews {
            if let target = button(identifier, in: child) { return target }
        }
        return nil
    }

    private func nativeEditor(in view: NSView) -> NotebookTextEditor.TextView? {
        if let editor = view as? NotebookTextEditor.TextView { return editor }
        for child in view.subviews { if let editor = nativeEditor(in: child) { return editor } }
        return nil
    }

    private func nativeSearch(in view: NSView) -> NativeSearchField.Field? {
        if let search = view as? NativeSearchField.Field { return search }
        for child in view.subviews { if let search = nativeSearch(in: child) { return search } }
        return nil
    }

    private func settle(_ host: NSView, line: Int = #line, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            host.layoutSubtreeIfNeeded()
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        try #require(condition(), "Search condition from line \(line), key=\(host.window?.isKeyWindow == true), field editor=\(nativeSearch(in: host)?.currentEditor() != nil)")
    }

    private func nextMainTurn() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }

    private func accessibilityNode(_ host: NSView, identifier: String) -> NSObject? {
        var pending: [NSObject] = [host]
        if let window = host.window { pending.append(window) }
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast(), seen.count < 2400 {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item is NSApplication { continue }
            let nativeID = objectValue(item, "accessibilityIdentifier") as? String ?? legacyValue(item, "AXIdentifier") as? String
            if nativeID == identifier { return item }
            if let view = item as? NSView { pending.append(contentsOf: view.subviews) }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                                      ("accessibilityVisibleChildren", "AXVisibleChildren"),
                                      ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                pending.append(contentsOf: objectValue(item, name) as? [NSObject] ?? legacyValue(item, attribute) as? [NSObject] ?? [])
            }
        }
        return nil
    }

    private func objectValue(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    private func legacyValue(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: name)?.takeUnretainedValue()
    }

    private func performPress(_ object: NSObject) -> Bool {
        if let accessible = object as? any NSAccessibilityProtocol { return accessible.accessibilityPerformPress() }
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}

@MainActor private final class NotebookSearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor private final class SearchHandoffPanel: NSPanel {
    private var simulatedKey = false
    private(set) var fieldRequests = 0
    override var isKeyWindow: Bool { simulatedKey }
    override var canBecomeKey: Bool { false }
    func activateForTest() {
        simulatedKey = true
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: self)
    }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if responder is NativeSearchField.Field {
            fieldRequests += 1
            if fieldRequests == 1 { activateForTest() }
        }
        return super.makeFirstResponder(responder)
    }
}
