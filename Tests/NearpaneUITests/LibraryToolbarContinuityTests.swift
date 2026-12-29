import AppKit
import NearpaneCore
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct LibraryToolbarContinuityTests {
    @Test(arguments: ["notes", "immediate", "manual-scroll", "vocabulary"])
    func compactSearchOwnsInputWithoutMovingOrEditingTheDocument(mode: String) async throws {
        let vocabulary = mode == "vocabulary"
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let book = SidebarNotebook(directory: directory)
        let original = "清晨和傍晚，清晨再见" + String(repeating: "\n下一段文字", count: 200)
        try #require(book.updateContinuousText(original))
        try #require(book.edit { $0.words.append(.init(source: "Coffee", translation: "咖啡", language: "zh-Hans")) })
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: book, kind: vocabulary ? .vocabulary : .notes)
            .environment(\.workbenchLayout, WorkbenchLayout(size: CGSize(width: 740, height: 520)))
            .environment(\.accessibilityEnabled, true))
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = LibraryToolbarPanel(contentRect: CGRect(origin: origin, size: CGSize(width: 575, height: 520)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        host.sizingOptions = []
        host.frame = panel.contentLayoutRect
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        defer { panel.close() }

        let fieldID = vocabulary ? "wordbook-search" : "notebook-search"
        var paperFrame: CGRect?
        var readingOrigin = CGPoint.zero
        if vocabulary {
            try await settle(host) { element(fieldID, as: NSTextField.self, in: host) != nil }
            let search = try #require(element(fieldID, as: NSTextField.self, in: host))
            try #require(panel.makeFirstResponder(search))
        } else {
            try await settle(host) { element("notebook-show-search", as: NativeActionButton.Button.self, in: host) != nil }
            let open = try #require(element("notebook-show-search", as: NativeActionButton.Button.self, in: host))
            let paper = try #require(element("notebook-editor-document", as: NotebookTextEditor.TextView.self, in: host))
            let viewport = try #require(paper.enclosingScrollView)
            paperFrame = viewport.convert(viewport.bounds, to: nil)
            try #require(panel.makeFirstResponder(paper))
            if let container = paper.textContainer { paper.layoutManager?.ensureLayout(for: container) }
            if mode != "immediate" {
                await withCheckedContinuation { continuation in
                    DispatchQueue.main.async { continuation.resume() }
                }
                host.layoutSubtreeIfNeeded()
            }
            viewport.contentView.scroll(to: CGPoint(x: 0, y: 720))
            viewport.reflectScrolledClipView(viewport.contentView)
            try #require(open.accessibilityPerformPress())
        }
        if !panel.isKeyWindow { panel.makeKey() }
        try await settle(host) { element(fieldID, as: NSTextField.self, in: host)?.currentEditor() != nil }
        let field = try #require(element(fieldID, as: NSTextField.self, in: host))
        let receiver = try #require(panel.firstResponder as? NSTextView)
        try #require(field.currentEditor() === receiver)
        if let paper = element("notebook-editor-document", as: NotebookTextEditor.TextView.self, in: host) {
            let viewport = try #require(paper.enclosingScrollView)
            readingOrigin = viewport.contentView.bounds.origin
            try #require(abs(readingOrigin.y - 720) < 1, "Before find: \(readingOrigin)")
        }
        let query = vocabulary ? "咖啡" : "清晨"
        receiver.insertText(query, replacementRange: NSRange(location: NSNotFound, length: 0))
        let actionID = vocabulary ? "wordbook-search-clear" : "notebook-search-next"
        try await settle(host) { element(actionID, as: NativeActionButton.Button.self, in: host) != nil }
        #expect(field.currentEditor() === receiver)
        #expect(receiver.string == query)
        if let before = paperFrame {
            let paper = try #require(element("notebook-editor-document", as: NotebookTextEditor.TextView.self, in: host))
            let viewport = try #require(paper.enclosingScrollView)
            let after = viewport.convert(viewport.bounds, to: nil)
            #expect(abs(after.minY - before.minY) < 1)
            #expect(abs(after.height - before.height) < 1)
            try await settle(host) { paper.selectedRange().length == 2 && viewport.contentView.bounds.minY < 100 }
            if mode == "manual-scroll" {
                viewport.contentView.scroll(to: CGPoint(x: 0, y: 350))
                viewport.reflectScrolledClipView(viewport.contentView)
                readingOrigin = viewport.contentView.bounds.origin
            }
            let close = try #require(element("notebook-close-search", as: NativeActionButton.Button.self, in: host))
            try #require(close.accessibilityPerformPress())
            try await settle(host) { element("notebook-show-search", as: NativeActionButton.Button.self, in: host) != nil }
            let offset = viewport.contentView.bounds.minY - readingOrigin.y
            #expect(abs(offset) < 1, "Expected \(readingOrigin.y), got \(viewport.contentView.bounds.minY)")
        } else {
            #expect(book.words(matching: receiver.string).map(\.source) == ["Coffee"])
            let clear = try #require(element(actionID, as: NativeActionButton.Button.self, in: host))
            try #require(clear.accessibilityPerformPress())
            try await settle(host) { field.stringValue.isEmpty && receiver.string.isEmpty }
        }
        #expect(book.continuousText == original)
        #expect(book.contents.words.count == 1)
    }

    @Test func switchingArchivesKeepsWordAndPaperBookmarksIndependent() {
        let navigation = SettingsNavigation()
        let word = UUID()
        navigation.rememberNotebookBookmark(.init(query: "清晨"), for: .memoArchive)
        navigation.rememberNotebookBookmark(.init(query: "咖啡", wordScrollID: word), for: .wordArchive)
        navigation.showGeneral()
        navigation.showNotebookLibrary("vocabulary")
        #expect(navigation.notebookBookmark(for: .wordArchive)?.query == "咖啡")
        #expect(navigation.notebookBookmark(for: .wordArchive)?.wordScrollID == word)
        #expect(navigation.notebookBookmark(for: .memoArchive)?.query == "清晨")
        #expect(navigation.notebookBookmark(for: .tasksArchive) == nil)
    }

    private func element<T: NSView>(_ id: String, as type: T.Type, in root: NSView) -> T? {
        if let node = root as? T, node.accessibilityIdentifier() == id { return node }
        for child in root.subviews {
            if let node = element(id, as: type, in: child) { return node }
        }
        return nil
    }

    private func settle(_ host: NSView, line: Int = #line, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            host.layoutSubtreeIfNeeded()
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        try #require(condition(), "Library toolbar condition from line \(line)")
    }
}

@MainActor private final class LibraryToolbarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
