import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

/// Real product views and AppKit input clients, in an owned offscreen panel.
/// Physical key dispatch and the active application still need app acceptance.
@MainActor @Suite(.serialized)
struct NotebookInputRoutingTests {
    @Test(arguments: [NSRange(location: 15, length: 0),
                      NSRange(location: 9, length: 6), NSRange(location: 0, length: 15)])
    func openingSearchTakesInputAwayFromEveryDocumentSelection(selection: NSRange) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let paper = try await fixture.editor(in: fixture.main)
        try #require(fixture.window.makeFirstResponder(paper))
        paper.setSelectedRange(selection)
        try await fixture.openSearch()
        let search = try #require(fixture.searchField)
        let focused = fixture.window.firstResponder as? NSTextView
        let documentStillFocused = focused === paper
        let searchFocused = search.currentEditor() === focused
        #expect(!documentStillFocused)
        #expect(searchFocused)
        let client = try #require(focused)
        for character in "findme" {
            client.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        try await fixture.settle { search.stringValue == "findme" || fixture.notebook.continuousText != Fixture.original }
        #expect(search.stringValue == "findme")
        #expect(fixture.notebook.continuousText == Fixture.original)
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == Fixture.original)
    }

    @Test func responderUndoUsesTheFocusedSurfaceHistoryAndPublishesUndoAndRedo() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        for (paper, text) in [(main, "alpha"), (sidebar, "bravo")] {
            try #require(fixture.window.makeFirstResponder(paper))
            let original = fixture.notebook.continuousText
            let history = try #require(paper.undoManager)
            try #require(history !== fixture.window.undoManager)
            history.groupsByEvent = false
            history.beginUndoGrouping()
            paper.setSelectedRange(NSRange(location: (paper.string as NSString).length, length: 0))
            for character in text {
                paper.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            history.endUndoGrouping()
            try #require(history.canUndo && fixture.notebook.continuousText == original + text)
            let undoItem = NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
            let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
            #expect(paper.validateMenuItem(undoItem))
            #expect(!paper.validateMenuItem(redoItem))

            // A nil-target Edit menu command follows this same responder chain.
            // Calling history.undo() directly would conceal the product defect.
            #expect(fixture.window.firstResponder?.tryToPerform(Selector(("undo:")), with: nil) == true)
            #expect(paper.string == original && fixture.notebook.continuousText == original)
            #expect(history.canRedo)
            #expect(paper.validateMenuItem(redoItem))
            #expect(fixture.window.firstResponder?.tryToPerform(Selector(("redo:")), with: nil) == true)
            #expect(paper.string == original + text && fixture.notebook.continuousText == original + text)
            try await fixture.settle { main.string == fixture.notebook.continuousText && sidebar.string == fixture.notebook.continuousText }
        }
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == Fixture.original + "alphabravo")
    }

    @Test func searchFocusKeepsLateNativeCompositionConnected() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let paper = try await fixture.editor(in: fixture.main)
        try #require(fixture.window.makeFirstResponder(paper))
        paper.setMarkedText("ni'hao", selectedRange: NSRange(location: 6, length: 0),
            replacementRange: NSRange(location: (paper.string as NSString).length, length: 0))
        try #require(paper.hasMarkedText())
        try await fixture.openSearch()
        let search = try #require(fixture.searchField)
        let searchFocused = search.currentEditor() === fixture.window.firstResponder
        #expect(searchFocused)
        // A controlled late native callback, not an input-method simulation.
        paper.insertText("nihao", replacementRange: paper.markedRange())
        try #require(!paper.hasMarkedText())
        #expect(fixture.notebook.continuousText == Fixture.original + "nihao")
        #expect(search.stringValue.isEmpty)
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == Fixture.original + "nihao")
    }

    @MainActor private final class Fixture {
        static let original = "freshbaseanchor"
        let directory: URL
        let notebook: SidebarNotebook
        let sidebarSession = NotebookTextEditor.Session()
        let window: NSPanel
        let main: NSHostingView<AnyView>
        let sidebar: NSHostingView<AnyView>

        init() throws {
            _ = NSApplication.shared
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-input-routing-" + UUID().uuidString)
            notebook = SidebarNotebook(directory: directory)
            try #require(notebook.updateContinuousText(Self.original))
            main = NSHostingView(rootView: AnyView(NotebookLibraryView(notebook: notebook, kind: .notes)
                .frame(width: 680, height: 360).environment(\.accessibilityEnabled, true)))
            sidebar = NSHostingView(rootView: AnyView(QuickNotesCard(notebook: notebook, editorSession: sidebarSession, openLibrary: { _ in })
                .frame(width: 260, height: 360).environment(\.accessibilityEnabled, true)))
            main.frame = NSRect(x: 0, y: 0, width: 680, height: 360)
            sidebar.frame = NSRect(x: 680, y: 0, width: 260, height: 360)
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 940, height: 360))
            container.addSubview(main); container.addSubview(sidebar)
            window = NSPanel(contentRect: NSRect(x: -10_000, y: -10_000, width: 940, height: 360),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = container
            window.orderFront(nil)
        }

        var searchField: NSTextField? {
            nativeViews(main).compactMap { $0 as? NSTextField }.first { $0.placeholderString == "搜索记事本" }
        }

        func editor(in host: NSView) async throws -> NotebookTextEditor.TextView {
            try await settle { self.nativeViews(host).contains { $0 is NotebookTextEditor.TextView } }
            return try #require(nativeViews(host).compactMap { $0 as? NotebookTextEditor.TextView }.first)
        }

        func openSearch() async throws {
            try await settle { self.node("notebook-show-search") != nil }
            let button = try #require(node("notebook-show-search"))
            let selector = NSSelectorFromString("accessibilityPerformPress")
            try #require(button.responds(to: selector))
            typealias Press = @convention(c) (AnyObject, Selector) -> Bool
            _ = unsafeBitCast(button.method(for: selector), to: Press.self)(button, selector)
            try await settle { self.searchField != nil }
            // Allow the newly mounted field's focus request to be delivered.
            await Task.yield()
            window.contentView?.layoutSubtreeIfNeeded()
        }

        func settle(_ condition: @MainActor () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !condition(), ContinuousClock.now < deadline {
                window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(condition())
        }

        private func nativeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nativeViews) }

        private func node(_ identifier: String) -> NSObject? {
            main.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = nativeViews(main)
            for y in stride(from: 12.0, to: main.bounds.height, by: 24) {
                for x in stride(from: 12.0, to: main.bounds.width, by: 24) {
                    let point = window.convertPoint(toScreen: main.convert(CGPoint(x: x, y: y), to: nil))
                    if let hit = main.accessibilityHitTest(point) { pending.append(hit as AnyObject) }
                }
            }
            var visited = Set<ObjectIdentifier>()
            while let object = pending.popLast(), visited.count < 1000 {
                guard !(object is NSApplication), visited.insert(ObjectIdentifier(object)).inserted,
                      let value = object as? NSObject else { continue }
                if property(value, "accessibilityIdentifier") as? String == identifier { return value }
                for name in ["accessibilityChildren", "accessibilityContents", "accessibilityChildrenInNavigationOrder"] {
                    if let children = property(value, name) as? [AnyObject] { pending.append(contentsOf: children) }
                }
            }
            return nil
        }

        private func property(_ object: NSObject, _ name: String) -> AnyObject? {
            let selector = NSSelectorFromString(name)
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }

        func close() {
            window.close()
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
