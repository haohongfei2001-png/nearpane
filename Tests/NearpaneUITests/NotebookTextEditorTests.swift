import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor struct NotebookTextEditorTests {
    private func nativeEditors(in view: NSView) -> [NSTextView] {
        (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap { nativeEditors(in: $0) }
    }

    @Test func warehouseDatesUseOneNativeBodyAndCrossDateUndoRestoresOriginalMetadata() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-warehouse-" + UUID().uuidString)
        let notebook = SidebarNotebook(directory: root)
        let first = SidebarNotebook.Record(body: "甲🧪乙", createdAt: Date().addingTimeInterval(-172_800))
        let second = SidebarNotebook.Record(body: "丙丁", createdAt: Date().addingTimeInterval(-86_400), joinsPrevious: true)
        #expect(notebook.edit { $0.records = [first, second] })
        let originalRecords = notebook.notebookRecords
        let original = notebook.continuousText
        let content = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes))
        content.frame = NSRect(x: 0, y: 0, width: 900, height: 620)
        let window = NSWindow(contentRect: content.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
            _ = notebook.finishSavingSynchronously()
            try? FileManager.default.removeItem(at: root)
        }
        window.contentView = content
        window.orderFront(nil)
        content.layoutSubtreeIfNeeded()
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while nativeEditors(in: content).allSatisfy({ $0.accessibilityIdentifier() != "notebook-editor-document" }) &&
                ContinuousClock.now < deadline {
            content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let documents = nativeEditors(in: content).filter { $0.accessibilityIdentifier() == "notebook-editor-document" }
        try #require(documents.count == 1)
        let editor = try #require(documents[0] as? NotebookTextEditor.TextView)
        #expect(editor.string == original)
        #expect(editor.enclosingScrollView?.hasVerticalScroller == false)
        let layout = try #require(editor.layoutManager)
        let container = try #require(editor.textContainer)
        layout.ensureLayout(for: container)
        try #require(editor.dateMarkers.count == 2)
        let left = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: 0), effectiveRange: nil)
        let right = layout.lineFragmentUsedRect(forGlyphAt: layout.glyphIndexForCharacter(at: 4), effectiveRange: nil)
        #expect(right.minY >= left.maxY + NotebookTextEditor.TextView.dateMarkerHeight - 0.5)
        #expect(editor.string == "甲🧪乙丙丁") // Layout has not inserted date or newline characters.

        try #require(window.makeFirstResponder(editor))
        let history = try #require(editor.commandUndoManager)
        #expect(history !== window.undoManager)
        history.removeAllActions()
        let crossDate = NSRange(location: 1, length: 4)
        editor.setSelectedRange(crossDate)
        #expect((editor.string as NSString).substring(with: editor.selectedRange()) == "🧪乙丙")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(editor.writeSelection(to: pasteboard, types: editor.writablePasteboardTypes))
        // The document stays continuous. Only exported plain text separates days.
        #expect(pasteboard.string(forType: .string) == "🧪乙\n丙")
        #expect(editor.string == original)
        editor.insertText("新", replacementRange: crossDate)
        #expect(editor.string == "甲新丁" && notebook.continuousText == editor.string)
        editor.undo(nil)
        #expect(editor.string == original && notebook.continuousText == original)
        #expect(notebook.notebookRecords == originalRecords)
        editor.redo(nil)
        #expect(editor.string == "甲新丁" && notebook.continuousText == editor.string)
        editor.undo(nil)
        #expect(notebook.notebookRecords == originalRecords)
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: 4, length: 0))
        let marked = editor.markedRange(), selection = editor.selectedRange(), provisional = editor.string
        try #require(editor.hasMarkedText())
        layout.ensureLayout(for: container)
        #expect(editor.markedRange() == marked && editor.selectedRange() == selection && editor.string == provisional)
        editor.insertText("中文", replacementRange: marked)
        #expect(!editor.hasMarkedText() && notebook.continuousText == editor.string)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == editor.string)
        let firstID = try #require(notebook.notebookRecords.first?.id)
        #expect(notebook.updateRecord(firstID, body: "另一处刚改过的正文"))
        let afterExternalEdit = notebook.notebookRecords
        let refreshDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while editor.string != notebook.continuousText && ContinuousClock.now < refreshDeadline {
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        // A direct record replacement is external to native typing. An old
        // undo command must not overwrite the newer body or its day markers.
        #expect(editor.string == notebook.continuousText)
        editor.undo(nil)
        #expect(notebook.notebookRecords == afterExternalEdit)
        #expect(!history.canUndo && !history.canRedo)
    }


    /// A standalone native editor needs a known undo owner, as a product window
    /// supplies in ordinary use. Its text and input handling remain NSTextView's.
    final class Editor: NSTextView {
        let history = UndoManager()
        override var undoManager: UndoManager? { history }
    }

    /// A deterministic input-client boundary: native focus resignation resolves
    /// the provisional display exactly as an input method's insertText does.
    /// This does not claim to simulate a particular system keyboard.
    final class FinalizingEditor: NSTextView {
        var committedComposition = ""
        override func resignFirstResponder() -> Bool {
            if hasMarkedText() {
                insertText(committedComposition, replacementRange: markedRange())
            }
            return super.resignFirstResponder()
        }
    }

    @Test func externalDocumentEditsPreserveSelectedTextRatherThanOldOffsets() throws {
        let initial = "甲乙丙丁"
        var value = initial
        let coordinator = NotebookTextEditor(text: Binding(get: { value }, set: { value = $0 }),
            identifier: "notebook-editor-document").makeCoordinator()
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        editor.string = initial
        editor.setSelectedRange(NSRange(location: 1, length: 2))
        value = "序甲乙丙丁"
        #expect(coordinator.synchronizeModelText(in: editor))
        #expect(editor.selectedRange() == NSRange(location: 2, length: 2))
        #expect((editor.string as NSString).substring(with: editor.selectedRange()) == "乙丙")
        value = "🧪序甲乙丙丁"
        #expect(coordinator.synchronizeModelText(in: editor))
        #expect(editor.selectedRange() == NSRange(location: 4, length: 2))
        #expect((editor.string as NSString).substring(with: editor.selectedRange()) == "乙丙")
        value = "🧪序甲乙丙丁尾"
        #expect(coordinator.synchronizeModelText(in: editor))
        #expect(editor.selectedRange() == NSRange(location: 4, length: 2))
        value = "🧪序甲新丙丁尾"
        #expect(coordinator.synchronizeModelText(in: editor))
        #expect(editor.selectedRange().length == 0)
        #expect(editor.string == value)
        // An overlapping deletion must also invalidate selection, not change
        // the selected text to the next character.
        #expect(NotebookTextProjection.selection(NSRange(location: 1, length: 2),
            from: initial, to: "甲丙丁").length == 0)
        #expect(NotebookTextProjection.selection(NSRange(location: 2, length: 2),
            from: "序甲乙丙丁", to: initial) == NSRange(location: 1, length: 2))
    }

    @Test func filteredTaskKeepsItsNativeEditorDuringReplacementAndUsesTheActualWindowWidth() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("task-filter-editor-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let id = try #require(notebook.appendTaskBlock(body: "匹配" + String(repeating: "多行待办", count: 10)))
        let navigation = SettingsNavigation()
        navigation.rememberNotebookBookmark(.init(query: "匹配", selectedDate: nil,
            targetBlockID: nil, handledLinkRevision: nil), for: .tasksArchive)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks, navigation: navigation)
            .frame(maxWidth: .infinity, maxHeight: .infinity))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 420),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.orderFront(nil)
        @MainActor func editor(in view: NSView) -> NotebookTextEditor.TextView? {
            guard !view.isHidden else { return nil }
            if let text = view as? NotebookTextEditor.TextView,
               text.accessibilityIdentifier() == "task-board-editor-" + id.uuidString { return text }
            return view.subviews.lazy.compactMap { editor(in: $0) }.first
        }
        @MainActor func settle(_ condition: @MainActor () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !condition(), ContinuousClock.now < deadline {
                host.layoutSubtreeIfNeeded(); window.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(condition())
        }
        try await settle { editor(in: host)?.enclosingScrollView?.bounds.height ?? 0 > 0 }
        let paper = try #require(editor(in: host))
        let scroll = try #require(paper.enclosingScrollView)
        let wideHeight = scroll.bounds.height
        window.setContentSize(NSSize(width: 360, height: 420))
        try await settle { scroll.bounds.height > wideHeight + 4 }
        #expect(editor(in: host) === paper)

        try #require(window.makeFirstResponder(paper))
        let coordinator = try #require(paper.delegate as? NotebookTextEditor.Coordinator)
        paper.insertText("新", replacementRange: NSRange(location: 0, length: (paper.string as NSString).length))
        // Wait for the observed model change to reach the SwiftUI row. Before
        // the fix, filtering dismantled this native editor after the first key.
        try await settle { paper.window == nil || coordinator.parent.revision == notebook.taskRevision }
        try #require(paper.window === window && window.firstResponder === paper && !paper.isHiddenOrHasHiddenAncestor)
        paper.insertText("内容", replacementRange: NSRange(location: 1, length: 0))
        #expect(notebook.record(id)?.body == "新内容")
        try #require(window.makeFirstResponder(nil))
        // LazyVStack may retain a hidden native host after filtering. Its
        // visibility and focus are the product contract, not its cache lifetime.
        try await settle { editor(in: host) == nil }
        #expect(window.firstResponder !== paper)
        #expect(editor(in: host) == nil)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).record(id)?.body == "新内容")
    }

    @Test func nativeResponderHandoffRefreshesBeforeTypingAndDormantTeardownCannotOverwriteIt() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-fast-handoff-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("原文"))
        @MainActor func surface(_ id: String) -> (NotebookTextEditor.TextView, NSScrollView, NSWindow, NotebookTextEditor.Coordinator) {
            let coordinator = NotebookTextEditor(text: Binding(get: { notebook.continuousText },
                set: { _ = notebook.updateContinuousText($0, asynchronously: true) }), identifier: id,
                revision: notebook.textRevision, onTextEdit: { notebook.acceptContinuousEdit($0, text: $1) }).makeCoordinator()
            let editor = NotebookTextEditor.TextView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
            editor.isRichText = false; editor.allowsUndo = true
            editor.string = notebook.continuousText; editor.delegate = coordinator
            let scroll = NSScrollView(frame: editor.frame)
            scroll.documentView = editor
            let window = NSWindow(contentRect: editor.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = scroll
            return (editor, scroll, window, coordinator)
        }
        let (first, _, firstWindow, firstCoordinator) = surface("quick-notes-editor")
        let (second, secondScroll, secondWindow, secondCoordinator) = surface("notebook-editor-document")
        defer { firstWindow.close(); secondWindow.close() }
        // SwiftPM's test helper does not become the active application. Use
        // genuine responder transitions, without claiming a key-window event.
        // No SwiftUI render occurs between these focus changes and text edits.
        try #require(firstWindow.makeFirstResponder(first))
        let firstHistory = try #require(first.undoManager)
        firstHistory.groupsByEvent = false
        firstHistory.beginUndoGrouping(); first.insertText("甲", replacementRange: NSRange(location: 2, length: 0)); firstHistory.endUndoGrouping()
        try #require(firstWindow.makeFirstResponder(nil))
        try #require(secondWindow.makeFirstResponder(second))
        #expect(second.string == "原文甲")
        let secondHistory = try #require(second.undoManager)
        secondHistory.groupsByEvent = false
        secondHistory.beginUndoGrouping(); second.insertText("乙", replacementRange: NSRange(location: 3, length: 0)); secondHistory.endUndoGrouping()
        try #require(firstWindow.makeFirstResponder(first))
        #expect(firstWindow.firstResponder === first && first.string == "原文甲乙")
        firstHistory.beginUndoGrouping(); first.insertText("丙", replacementRange: NSRange(location: 4, length: 0)); firstHistory.endUndoGrouping()
        #expect(second.string == "原文甲乙")
        NotebookTextEditor.dismantleNSView(secondScroll, coordinator: secondCoordinator)
        #expect(notebook.continuousText == "原文甲乙丙")
        #expect(first.delegate === firstCoordinator && firstHistory.canUndo)
        firstHistory.undo()
        #expect(first.string == "原文甲乙" && notebook.continuousText == first.string)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "原文甲乙")
    }

    @Test func dismantlingStoresNativeCommitInsteadOfTheMarkedDisplaySnapshot() throws {
        _ = NSApplication.shared
        var stored = "。"
        let coordinator = NotebookTextEditor(text: Binding(get: { stored }, set: { stored = $0 }),
            identifier: "notebook-editor-document").makeCoordinator()
        let editor = FinalizingEditor(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        editor.isRichText = false
        editor.string = stored
        editor.delegate = coordinator
        editor.setAccessibilityIdentifier("notebook-editor-document")
        let window = NSWindow(contentRect: editor.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scroll = NSScrollView(frame: editor.frame)
        scroll.documentView = editor
        window.contentView = scroll
        try #require(window.makeFirstResponder(editor))
        editor.setMarkedText("ni'hao", selectedRange: NSRange(location: 6, length: 0),
            replacementRange: NSRange(location: 1, length: 0))
        try #require(editor.hasMarkedText())
        coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        #expect(stored == "。")
        editor.committedComposition = "nihao"
        // Run the real teardown boundary while the native input client is
        // still attached. App-level navigation additionally requires a real
        // active/key window and must be exercised by signed-app acceptance.
        NotebookTextEditor.dismantleNSView(scroll, coordinator: coordinator)
        #expect(!editor.hasMarkedText())
        #expect(editor.string == "。nihao" && stored == editor.string)
        #expect(window.firstResponder !== editor)

        editor.delegate = coordinator
        try #require(window.makeFirstResponder(editor))
        editor.insertText("'", replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
        #expect(stored == "。nihao'")
    }

    @Test func typographyPreservesTextSelectionAndUndoAndDefersDuringComposition() throws {
        _ = NSApplication.shared
        let original = "先记下一个想法。\n下一行继续。"
        var stored = original
        let binding = Binding(get: { stored }, set: { stored = $0 })
        let coordinator = NotebookTextEditor(text: binding, identifier: "notebook-typography-test",
            fontSize: 16, lineSpacing: 3).makeCoordinator()
        let editor = Editor(frame: NSRect(x: 0, y: 0, width: 280, height: 180))
        editor.isRichText = false
        editor.allowsUndo = true
        editor.string = original
        editor.delegate = coordinator
        coordinator.applyTypographyIfNeeded(to: editor)
        editor.history.groupsByEvent = false
        editor.history.beginUndoGrouping()
        editor.insertText("继续", replacementRange: NSRange(location: (original as NSString).length, length: 0))
        editor.history.endUndoGrouping()
        let edited = editor.string
        #expect(edited == original + "继续" && editor.history.canUndo)
        editor.setSelectedRange(NSRange(location: 3, length: 0))
        coordinator.parent.fontSize = 18
        coordinator.parent.lineSpacing = 4
        coordinator.parent.foreground = .secondaryLabelColor
        coordinator.applyTypographyIfNeeded(to: editor)
        #expect(editor.string == edited && stored == edited)
        #expect(editor.selectedRange() == NSRange(location: 3, length: 0))
        #expect(editor.history.canUndo && editor.history.groupingLevel == 0)
        editor.history.undo()
        // A typography-only update must not displace the user's text undo step.
        #expect(editor.string == original)

        editor.history.beginUndoGrouping()
        editor.setMarkedText("灵感", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: 0, length: 0))
        let composed = editor.string, marked = editor.markedRange(), selection = editor.selectedRanges
        try #require(editor.hasMarkedText())
        coordinator.parent.fontSize = 20
        coordinator.parent.lineSpacing = 6
        coordinator.applyTypographyIfNeeded(to: editor)
        #expect(editor.hasMarkedText() && editor.markedRange() == marked)
        #expect(editor.string == composed && editor.selectedRanges == selection)
        #expect(editor.font?.pointSize == 18 && editor.defaultParagraphStyle?.lineSpacing == 4)
        editor.unmarkText()
        coordinator.applyTypographyIfNeeded(to: editor)
        editor.history.endUndoGrouping()
        #expect(!editor.hasMarkedText() && editor.string == composed && editor.selectedRanges == selection)
        #expect(editor.font?.pointSize == 20 && editor.defaultParagraphStyle?.lineSpacing == 6)
        let paragraph = editor.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(paragraph?.lineSpacing == 6)
    }
    @Test func nativeTypingUsesItsRangeAndPreservesUndoAndMarkedText() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-native-range-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.updateContinuousText("原文🧪"))
        var exactEdits = 0
        let binding = Binding(get: { notebook.continuousText },
            set: { _ = notebook.updateContinuousText($0, asynchronously: true) })
        let coordinator = NotebookTextEditor(text: binding, identifier: "notebook-range-test",
            revision: notebook.textRevision, onTextEdit: { change, text in
                exactEdits += 1
                return notebook.acceptContinuousEdit(change, text: text)
            }).makeCoordinator()
        // Exercise the real window's undo lifecycle, as production editing does,
        // instead of the standalone typography fixture's custom undo getter.
        let editor = NotebookTextEditor.TextView(frame: NSRect(x: 0, y: 0, width: 280, height: 180))
        editor.isRichText = false
        editor.allowsUndo = true
        editor.string = notebook.continuousText
        editor.delegate = coordinator
        var untouchedText = "另一段已由其他表面更新的正文"
        var untouchedWrites = 0
        let untouchedCoordinator = NotebookTextEditor(text: Binding(get: { untouchedText }, set: {
            untouchedText = $0
            untouchedWrites += 1
        }), identifier: "notebook-other-record").makeCoordinator()
        let untouchedEditor = NotebookTextEditor.TextView(frame: NSRect(x: 280, y: 0, width: 280, height: 180))
        untouchedEditor.allowsUndo = true
        untouchedEditor.string = "未刷新视图中的旧正文"
        untouchedEditor.delegate = untouchedCoordinator
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 180))
        content.addSubview(editor)
        content.addSubview(untouchedEditor)
        let window = NSWindow(contentRect: content.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = content
        window.orderFront(nil)
        try #require(window.makeFirstResponder(editor))
        let history = try #require(editor.undoManager)
        #expect(untouchedEditor.undoManager === history)
        history.groupsByEvent = false
        history.beginUndoGrouping()
        editor.insertText("继续", replacementRange: NSRange(location: 4, length: 0))
        history.endUndoGrouping()
        #expect(exactEdits == 1)
        #expect(notebook.continuousText == "原文🧪继续")
        history.undo()
        #expect(editor.string == "原文🧪" && notebook.continuousText == editor.string)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "原文🧪")
        // Exercise the same responder actions used by native editing menus in
        // addition to the direct UndoManager path above.
        try #require(window.firstResponder?.tryToPerform(Selector(("redo:")), with: nil) == true)
        #expect(editor.string == "原文🧪继续" && notebook.continuousText == editor.string)
        try #require(window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil) == true)
        #expect(editor.string == "原文🧪" && notebook.continuousText == editor.string)
        #expect(untouchedWrites == 0 && untouchedText == "另一段已由其他表面更新的正文")
        #expect(untouchedEditor.delegate === untouchedCoordinator)
        history.beginUndoGrouping()
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: 4, length: 0))
        try #require(editor.hasMarkedText())
        // Input methods own this provisional range until commit; AppKit need
        // not send a textDidChange notification for every composition update.
        #expect(editor.string == "原文🧪拼音")
        editor.insertText("中文", replacementRange: editor.markedRange())
        history.endUndoGrouping()
        #expect(!editor.hasMarkedText())
        #expect(editor.string == "原文🧪中文")
        #expect(notebook.continuousText == editor.string)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == editor.string)
    }

    @Test func oneNativeUndoGroupRestoresDateStructureAfterCrossDateEditAndFurtherTyping() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-grouped-undo-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let now = Date()
        let first = SidebarNotebook.Record(body: "AB", createdAt: now.addingTimeInterval(-172_800))
        let middle = SidebarNotebook.Record(body: "CD", createdAt: now.addingTimeInterval(-86_400), joinsPrevious: true)
        let last = SidebarNotebook.Record(body: "EF", createdAt: now, joinsPrevious: true)
        #expect(notebook.edit { $0.records = [first, middle, last] })
        let coordinator = NotebookTextEditor(text: Binding(get: { notebook.continuousText },
            set: { _ = notebook.updateContinuousText($0, asynchronously: true) }),
            identifier: "notebook-grouped-undo", revision: notebook.textRevision,
            onTextEdit: { notebook.acceptContinuousEdit($0, text: $1) }).makeCoordinator()
        let editor = NotebookTextEditor.TextView(frame: NSRect(x: 0, y: 0, width: 400, height: 240))
        editor.isRichText = false
        editor.allowsUndo = true
        editor.string = notebook.continuousText
        editor.delegate = coordinator
        let window = NSWindow(contentRect: editor.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = editor
        window.orderFront(nil)
        try #require(window.makeFirstResponder(editor))
        let history = try #require(editor.undoManager)
        history.groupsByEvent = false
        history.beginUndoGrouping()
        editor.insertText("X", replacementRange: NSRange(location: 1, length: 4))
        editor.insertText("Y", replacementRange: NSRange(location: 3, length: 0))
        history.endUndoGrouping()
        #expect(editor.string == "AXFY" && notebook.continuousText == "AXFY")
        history.undo()
        #expect(editor.string == "ABCDEF" && notebook.continuousText == "ABCDEF")
        #expect(notebook.notebookRecords.map(\.id) == [first.id, middle.id, last.id])
        #expect(notebook.notebookRecords.map(\.body) == ["AB", "CD", "EF"])
        #expect(notebook.record(middle.id)?.createdAt == middle.createdAt)
        history.redo()
        #expect(editor.string == "AXFY" && notebook.continuousText == "AXFY")
        #expect(notebook.notebookRecords.map(\.id) == [first.id, last.id])
        #expect(notebook.notebookRecords.map(\.body) == ["AX", "FY"])
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == "AXFY")
    }

    @Test func sidebarDomainRemountPreservesNativeUndoCaretAndScrollBesideTheLibraryEditor() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-domain-session-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let now = Date()
        let first = SidebarNotebook.Record(body: "AB", createdAt: now.addingTimeInterval(-172_800))
        let middle = SidebarNotebook.Record(body: "CD", createdAt: now.addingTimeInterval(-86_400), joinsPrevious: true)
        let tail = "EF\n" + (0..<80).map { "连续正文第 \($0) 行。" }.joined(separator: "\n")
        let last = SidebarNotebook.Record(body: tail, createdAt: now, joinsPrevious: true)
        #expect(notebook.edit { $0.records = [first, middle, last] })
        let original = notebook.continuousText
        let session = NotebookTextEditor.Session()
        @MainActor func sidebarView() -> AnyView {
            AnyView(QuickNotesCard(notebook: notebook, editorSession: session)
                .frame(width: 260, height: 230))
        }
        let sidebar = NSHostingView(rootView: sidebarView())
        sidebar.frame = NSRect(x: 0, y: 0, width: 260, height: 230)
        let library = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes)
            .frame(width: 640, height: 230))
        library.frame = NSRect(x: 260, y: 0, width: 640, height: 230)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 230))
        container.addSubview(sidebar); container.addSubview(library)
        let window = NSWindow(contentRect: container.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = container
        window.orderFront(nil)
        @MainActor func editor(in view: NSView, id: String) -> NotebookTextEditor.TextView? {
            if let text = view as? NotebookTextEditor.TextView, text.accessibilityIdentifier() == id { return text }
            return view.subviews.lazy.compactMap { editor(in: $0, id: id) }.first
        }
        @MainActor func settle(_ condition: @MainActor () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !condition(), ContinuousClock.now < deadline {
                container.layoutSubtreeIfNeeded(); window.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(condition())
        }
        try await settle {
            editor(in: sidebar, id: "quick-notes-editor") != nil && editor(in: library, id: "notebook-editor-document") != nil
        }
        let paper = try #require(editor(in: sidebar, id: "quick-notes-editor"))
        let libraryPaper = try #require(editor(in: library, id: "notebook-editor-document"))
        let coordinator = try #require(paper.delegate as? NotebookTextEditor.Coordinator)
        let libraryCoordinator = libraryPaper.delegate
        let scroll = try #require(paper.enclosingScrollView)
        let history = try #require(paper.commandUndoManager)
        #expect(libraryPaper.commandUndoManager === history)
        try #require(window.makeFirstResponder(paper))
        history.groupsByEvent = false
        history.beginUndoGrouping()
        paper.insertText("X", replacementRange: NSRange(location: 1, length: 4))
        history.endUndoGrouping()
        let edited = paper.string
        #expect(notebook.continuousText == edited && notebook.notebookRecords.map(\.id) == [first.id, last.id])
        paper.setSelectedRange(NSRange(location: 3, length: 0))
        scroll.layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 180))
        scroll.reflectScrolledClipView(scroll.contentView)
        let origin = scroll.contentView.bounds.origin, caret = paper.selectedRange()
        try #require(origin.y > 0)
        sidebar.rootView = AnyView(Color.clear.frame(width: 260, height: 230))
        try await settle { editor(in: sidebar, id: "quick-notes-editor") == nil }
        #expect(window.firstResponder !== paper && libraryPaper.delegate === libraryCoordinator)
        sidebar.rootView = sidebarView()
        try await settle { editor(in: sidebar, id: "quick-notes-editor") != nil }
        sidebar.layoutSubtreeIfNeeded(); scroll.layoutSubtreeIfNeeded()
        let returned = try #require(editor(in: sidebar, id: "quick-notes-editor"))
        #expect(returned === paper && returned.delegate === coordinator && returned.commandUndoManager === history)
        #expect(returned.selectedRange() == caret && abs(scroll.contentView.bounds.minY - origin.y) <= 0.5)
        try #require(window.makeFirstResponder(returned))
        history.undo()
        #expect(notebook.continuousText == original && returned.string == original)
        #expect(notebook.notebookRecords.map(\.id) == [first.id, middle.id, last.id])
        #expect(notebook.notebookRecords.map(\.body) == [first.body, middle.body, last.body])
        history.redo()
        #expect(notebook.continuousText == edited && returned.string == edited)
        #expect(notebook.notebookRecords.map(\.id) == [first.id, last.id])
        try await settle { libraryPaper.string == edited }
        #expect(libraryPaper.delegate === libraryCoordinator)
        history.beginUndoGrouping()
        returned.setMarkedText("中文", selectedRange: NSRange(location: 2, length: 0),
                               replacementRange: NSRange(location: (edited as NSString).length, length: 0))
        let composed = returned.string
        try #require(returned.hasMarkedText())
        // Direct setMarkedText has no system input method to resolve it on
        // resignation. A retained session must preserve that provisional input
        // and must not silently persist its display text as a committed edit.
        sidebar.rootView = AnyView(Color.clear.frame(width: 260, height: 230))
        try await settle { editor(in: sidebar, id: "quick-notes-editor") == nil }
        history.endUndoGrouping()
        #expect(returned.hasMarkedText() && notebook.continuousText == edited)
        #expect(window.firstResponder !== returned)
        sidebar.rootView = sidebarView()
        try await settle { editor(in: sidebar, id: "quick-notes-editor") != nil }
        #expect(editor(in: sidebar, id: "quick-notes-editor") === returned && returned.string == composed)
        try #require(window.makeFirstResponder(returned))
        history.beginUndoGrouping()
        returned.insertText("中文", replacementRange: returned.markedRange())
        history.endUndoGrouping()
        #expect(!returned.hasMarkedText() && notebook.continuousText == composed)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == composed)
    }

}
