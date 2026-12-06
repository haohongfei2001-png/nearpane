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
        while nativeEditors(in: content).allSatisfy({ $0.accessibilityIdentifier() != "notebook-document-editor" }) &&
                ContinuousClock.now < deadline {
            content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let documents = nativeEditors(in: content).filter { $0.accessibilityIdentifier() == "notebook-document-editor" }
        try #require(documents.count == 1)
        let editor = documents[0]
        #expect(editor.string == original)
        #expect(editor.enclosingScrollView?.hasVerticalScroller == false)
        let layout = try #require(editor.layoutManager as? NotebookTextEditor.DateLayoutManager)
        let container = try #require(editor.textContainer)
        layout.ensureLayout(for: container)
        try #require(layout.dividers.count == 2)
        let left = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: 0), effectiveRange: nil)
        let right = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: 4), effectiveRange: nil)
        #expect(right.minY >= left.maxY + NotebookTextEditor.DateTypesetter.dividerHeight - 0.5)
        #expect(editor.string == "甲🧪乙丙丁") // Layout has not inserted date or newline characters.

        try #require(window.makeFirstResponder(editor))
        let history = try #require(editor.undoManager)
        #expect(history !== window.undoManager)
        history.removeAllActions()
        history.groupsByEvent = false
        let crossDate = NSRange(location: 1, length: 4)
        editor.setSelectedRange(crossDate)
        #expect((editor.string as NSString).substring(with: editor.selectedRange()) == "🧪乙丙")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(editor.writeSelection(to: pasteboard, types: editor.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == "🧪乙丙")
        history.beginUndoGrouping()
        editor.insertText("新", replacementRange: crossDate)
        history.endUndoGrouping()
        #expect(editor.string == "甲新丁" && notebook.continuousText == editor.string)
        history.undo()
        #expect(editor.string == original && notebook.continuousText == original)
        #expect(notebook.notebookRecords == originalRecords)
        history.redo()
        #expect(editor.string == "甲新丁" && notebook.continuousText == editor.string)
        history.undo()
        #expect(notebook.notebookRecords == originalRecords)
        history.beginUndoGrouping()
        editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: 4, length: 0))
        let marked = editor.markedRange(), selection = editor.selectedRange(), provisional = editor.string
        try #require(editor.hasMarkedText())
        (editor.delegate as? NotebookTextEditor.Coordinator)?.applyDateDividers(to: editor)
        #expect(editor.markedRange() == marked && editor.selectedRange() == selection && editor.string == provisional)
        editor.insertText("中文", replacementRange: marked)
        history.endUndoGrouping()
        #expect(!editor.hasMarkedText() && notebook.continuousText == editor.string)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == editor.string)
        let firstID = try #require(notebook.notebookRecords.first?.id)
        #expect(notebook.updateRecord(firstID, body: "另一处刚改过的正文"))
        let refreshDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while editor.string != notebook.continuousText && ContinuousClock.now < refreshDeadline {
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(editor.string == notebook.continuousText && !history.canUndo)
    }

    /// A standalone native editor needs a known undo owner, as a product window
    /// supplies in ordinary use. Its text and input handling remain NSTextView's.
    final class Editor: NSTextView {
        let history = UndoManager()
        override var undoManager: UndoManager? { history }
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
            revision: notebook.textRevision, onTextEdit: { change, text, undo in
                exactEdits += 1
                return notebook.acceptContinuousEdit(change, text: text, undoManager: undo)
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
        window.makeKeyAndOrderFront(nil)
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

}
