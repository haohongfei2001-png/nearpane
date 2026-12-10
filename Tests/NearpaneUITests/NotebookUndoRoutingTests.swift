import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

/// Product text views must handle standard responder actions with their shared
/// document history. A direct UndoManager call misses this routing boundary.
@MainActor @Suite(.serialized)
struct NotebookUndoRoutingTests {
    @Test func responderUndoUsesTheDocumentHistoryAndPublishesUndoAndRedo() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        for (paper, text) in [(main, "alpha"), (sidebar, "bravo")] {
            try #require(fixture.window.makeFirstResponder(paper))
            let original = fixture.notebook.continuousText
            let history = try #require(paper.commandUndoManager)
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

    @Test func editingBothSurfacesThenReturningUndoesTheLatestDocumentEdit() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        let history = try #require(main.commandUndoManager)
        try #require(sidebar.commandUndoManager === history)
        #expect(main.undoManager !== history && sidebar.undoManager !== history)
        for (paper, text) in [(sidebar, "alpha"), (main, "bravo")] {
            try #require(fixture.window.makeFirstResponder(paper))
            paper.setSelectedRange(NSRange(location: (paper.string as NSString).length, length: 0))
            for character in text {
                paper.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
        }
        try #require(fixture.notebook.continuousText == Fixture.original + "alphabravo")
        try #require(fixture.window.makeFirstResponder(sidebar))
        let undo = Selector(("undo:")), redo = Selector(("redo:"))
        #expect(sidebar.validateMenuItem(NSMenuItem(title: "撤销", action: undo, keyEquivalent: "z")))
        #expect(sidebar.tryToPerform(undo, with: nil))
        #expect(fixture.notebook.continuousText == Fixture.original + "alpha")
        #expect(main.string == fixture.notebook.continuousText && sidebar.string == main.string)
        #expect(sidebar.tryToPerform(undo, with: nil))
        #expect(fixture.notebook.continuousText == Fixture.original)
        try #require(fixture.window.makeFirstResponder(main))
        #expect(main.tryToPerform(redo, with: nil))
        #expect(fixture.notebook.continuousText == Fixture.original + "alpha")
        #expect(main.tryToPerform(redo, with: nil))
        #expect(fixture.notebook.continuousText == Fixture.original + "alphabravo")
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == Fixture.original + "alphabravo")
    }

    @Test func inactiveWindowSelectionUpdatesDoNotSplitTheOtherEditorsTyping() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let peer = NSPanel(contentRect: NSRect(x: -10_000, y: -10_000, width: 260, height: 360),
                           styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        peer.isReleasedWhenClosed = false
        fixture.sidebar.removeFromSuperview()
        peer.contentView = fixture.sidebar
        peer.orderFront(nil)
        defer { peer.close() }
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        try #require(fixture.window.makeFirstResponder(main))
        try #require(peer.makeFirstResponder(sidebar))
        for (paper, other) in [(sidebar, main), (main, sidebar)] {
            let start = fixture.notebook.continuousText
            paper.setSelectedRange(NSRange(location: start.utf16.count, length: 0))
            for (offset, character) in "bravo".enumerated() {
                paper.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
                try await fixture.settle { other.string == paper.string }
                other.setSelectedRange(NSRange(location: offset, length: 0))
            }
            try #require(paper.string == start + "bravo")
            try #require(paper.tryToPerform(Selector(("undo:")), with: nil))
            #expect(fixture.notebook.continuousText == start && other.string == start)
            try #require(paper.tryToPerform(Selector(("redo:")), with: nil))
            #expect(fixture.notebook.continuousText == start + "bravo")
        }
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

        func editor(in host: NSView) async throws -> NotebookTextEditor.TextView {
            try await settle { self.nativeViews(host).contains { $0 is NotebookTextEditor.TextView } }
            return try #require(nativeViews(host).compactMap { $0 as? NotebookTextEditor.TextView }.first)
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

        func close() {
            window.close()
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
