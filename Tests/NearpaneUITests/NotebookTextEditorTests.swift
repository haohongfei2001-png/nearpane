import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor struct NotebookTextEditorTests {
    /// A standalone native editor needs a known undo owner, as a product window
    /// supplies in ordinary use. Its text and input handling remain NSTextView's.
    final class Editor: NSTextView {
        let history = UndoManager()
        override var undoManager: UndoManager? { history }
    }

    @Test func standardEditingKeyEquivalentsReachTheNativeFirstResponder() throws {
        let application = NSApplication.shared
        let previousMenu = application.mainMenu
        let previousWindow = application.keyWindow
        let menu = NativeEditingMenu.install(on: application)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 180),
            styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
            application.mainMenu = previousMenu
            previousWindow?.makeKey()
        }
        let original = "原生连续正文"
        var stored = original
        let coordinator = NotebookTextEditor(text: Binding(get: { stored }, set: { stored = $0 }),
            identifier: "native-edit-shortcuts").makeCoordinator()
        let editor = NSTextView(frame: window.contentView!.bounds)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.string = original
        editor.delegate = coordinator
        window.contentView = editor
        window.makeKeyAndOrderFront(nil)
        try #require(window.makeFirstResponder(editor))
        try #require(application.keyWindow === window)
        let undo = try #require(editor.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        editor.insertText("继续", replacementRange: NSRange(location: (original as NSString).length, length: 0))
        undo.endUndoGrouping()
        #expect(undo.canUndo)

        func key(_ character: String, code: UInt16, flags: NSEvent.ModifierFlags = .command) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
        }
        #expect(menu.performKeyEquivalent(with: try key("a", code: 0)))
        #expect(editor.selectedRange() == NSRange(location: 0, length: (editor.string as NSString).length))
        #expect(menu.performKeyEquivalent(with: try key("z", code: 6)))
        #expect(editor.string == original && stored == original)
        #expect(menu.performKeyEquivalent(with: try key("Z", code: 6, flags: [.command, .shift])))
        #expect(editor.string == original + "继续" && stored == original + "继续")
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
}
