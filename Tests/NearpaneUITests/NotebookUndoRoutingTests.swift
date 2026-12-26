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

    @Test(arguments: ["deleteBackward:", "deleteForward:", "deleteWordBackward:", "delete:",
                      "deleteWordForward:", "deleteToEndOfLine:", "deleteToEndOfParagraph:"], [false, true])
    func deletionUsesOnlyTheStillSelectedPeerText(command: String, overlap: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        try #require(fixture.window.makeFirstResponder(main))
        let selection = (Fixture.original as NSString).range(of: "base")
        main.setSelectedRange(selection)
        let changed = overlap ? selection : NSRange(location: 0, length: 0)
        sidebar.insertText("更新🧪", replacementRange: changed)
        let expected = overlap ? "fresh更新🧪anchor" : "更新🧪freshanchor"
        // No yield or SwiftUI refresh between the accepted peer edit and
        // the pending native command. Test direct actions and key bindings.
        let action = NSSelectorFromString(command)
        if command == "deleteWordBackward:" || command == "deleteForward:" {
            main.doCommand(by: action)
        } else {
            try #require(main.tryToPerform(action, with: nil))
        }
        #expect(main.string == expected)
        #expect(fixture.notebook.continuousText == expected)
        try #require(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == expected)
    }

    @Test(arguments: [false, true], [false, true])
    func pendingExplicitReplacementFollowsTheEditedDocument(composing: Bool, overlap: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        try #require(fixture.window.makeFirstResponder(main))
        let target = (Fixture.original as NSString).range(of: "base")
        main.setSelectedRange(NSRange(location: Fixture.original.utf16.count, length: 0))
        sidebar.insertText("更新🧪", replacementRange: overlap ? target : NSRange(location: 0, length: 0))
        if composing {
            main.setMarkedText("字", selectedRange: NSRange(location: 1, length: 0), replacementRange: target)
            if main.hasMarkedText() { main.unmarkText() }
        } else {
            main.insertText("字", replacementRange: target)
        }
        let expected = overlap ? "fresh更新🧪anchor" : "更新🧪fresh字anchor"
        #expect(main.string == expected)
        #expect(fixture.notebook.continuousText == expected)
        try #require(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == expected)
    }

    @Test(arguments: [true, false])
    func explicitReplacementCanDistinguishIdenticalAdjacentWords(_ before: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        try #require(fixture.window.makeFirstResponder(main))
        let target = (Fixture.original as NSString).range(of: "base")
        main.setSelectedRange(NSRange(location: Fixture.original.utf16.count, length: 0))
        sidebar.insertText("base", replacementRange: NSRange(location: before ? target.location : NSMaxRange(target), length: 0))
        main.insertText("字", replacementRange: target)
        let expected = before ? "freshbase字anchor" : "fresh字baseanchor"
        #expect(main.string == expected)
        #expect(fixture.notebook.continuousText == expected)
    }

    @Test func inactiveWindowSelectionUpdatesDoNotSplitTheOtherEditorsTyping() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let peer = fixture.detachSidebar()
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

    @Test(arguments: [false, true], [false, true])
    func replayKeepsTheSelectedOccurrenceAcrossIdenticalDays(originalWriterIsMain: Bool,
                                                             deleteFirstDay: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let first = SidebarNotebook.Record(body: "甲", localDayKey: "2026-12-07", joinsPrevious: true)
        let second = SidebarNotebook.Record(body: "甲", localDayKey: "2026-12-08", joinsPrevious: true)
        try #require(fixture.notebook.edit { $0.records = [first, second] })
        let peer = fixture.detachSidebar()
        defer { peer.close() }
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        try await fixture.settle { main.string == "甲甲" && sidebar.string == main.string }
        try #require(fixture.window.makeFirstResponder(main))
        let writer = originalWriterIsMain ? main : sidebar
        if !originalWriterIsMain { try #require(peer.makeFirstResponder(sidebar)) }
        writer.setSelectedRange(NSRange(location: deleteFirstDay ? 1 : 0, length: 0))
        if deleteFirstDay {
            writer.deleteBackward(nil)
        } else {
            writer.insertText("甲", replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        let edited = deleteFirstDay ? "甲" : "甲甲甲"
        try await fixture.settle { main.string == edited && sidebar.string == edited }
        try #require(fixture.notebook.notebookRecords.map(\.body) == [deleteFirstDay ? "" : "甲甲", "甲"])
        peer.makeKeyAndOrderFront(nil)
        try #require(peer.isKeyWindow && peer.makeFirstResponder(sidebar))
        // The inactive window still has a first responder. Its selection
        // belongs to the original remaining text, not the command caret.
        try #require(!fixture.window.isKeyWindow && fixture.window.firstResponder === main)
        let selected = NSRange(location: deleteFirstDay ? 0 : 1, length: 1)
        main.setSelectedRange(selected)
        try #require(sidebar.tryToPerform(Selector(("undo:")), with: nil))
        #expect(main.string == "甲甲" && sidebar.string == main.string)
        #expect(main.selectedRange() == NSRange(location: deleteFirstDay ? 1 : 0, length: 1))
        #expect(sidebar.selectedRange() == NSRange(location: deleteFirstDay ? 1 : 0, length: 0))
        #expect(fixture.notebook.notebookRecords.map(\.id) == [first.id, second.id])
        try #require(sidebar.tryToPerform(Selector(("redo:")), with: nil))
        #expect(main.string == edited && sidebar.string == main.string)
        #expect(main.selectedRange() == selected)
        #expect(sidebar.selectedRange() == NSRange(location: selected.location, length: 0))
        #expect(await fixture.notebook.finishSaving())
    }

    @Test(arguments: [false, true])
    func inactiveWarehousePaintsTheBodyAfterSidebarTyping(dark: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let peer = fixture.detachSidebar()
        defer { peer.close() }
        let appearance = try #require(NSAppearance(named: dark ? .darkAqua : .aqua))
        fixture.window.appearance = appearance
        fixture.main.appearance = appearance
        peer.appearance = appearance
        let main = try await fixture.editor(in: fixture.main)
        let sidebar = try await fixture.editor(in: fixture.sidebar)
        try #require(fixture.window.makeFirstResponder(main))
        peer.makeKeyAndOrderFront(nil)
        try #require(peer.isKeyWindow && peer.makeFirstResponder(sidebar))
        sidebar.setSelectedRange(NSRange(location: Fixture.original.utf16.count, length: 0))
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        try #require(main.dateMarkers.count == 1 && sidebar.dateMarkers.isEmpty)

        // The date and its rule still painted in the reported failure. Sample
        // only the row beneath them, without asking TextKit to lay it out first.
        // cacheDisplay tests AppKit rasterization, not WindowServer frame delivery.
        let row = NSRect(x: main.textContainerOrigin.x,
                         y: main.textContainerOrigin.y + NotebookTextEditor.TextView.dateMarkerHeight,
                         width: 260, height: 26).intersection(main.visibleRect)
        try #require(row.width >= 240 && row.height >= 14)
        func bodyPixels() throws -> Int {
            try #require(!fixture.window.isKeyWindow && fixture.window.firstResponder === main)
            let bitmap = try #require(main.bitmapImageRepForCachingDisplay(in: row))
            appearance.performAsCurrentDrawingAppearance {
                main.cacheDisplay(in: row, to: bitmap)
            }
            var ink = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          pixel.alphaComponent > 0.5 else { continue }
                    let level = (pixel.redComponent + pixel.greenComponent + pixel.blueComponent) / 3
                    if (dark ? level > 0.6 : level < 0.4) { ink += 1 }
                }
            }
            return ink
        }
        let before = try bodyPixels()
        try #require(before > 60)
        for character in "kiwifruit" {
            sidebar.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
            try await fixture.settle { main.string == sidebar.string }
        }
        try #require(main.string == Fixture.original + "kiwifruit")
        let after = try bodyPixels()
        // A stale image of the old text must not pass just because it has ink.
        #expect(after > before + 24)
        #expect(await fixture.notebook.finishSaving())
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
            sidebar = NSHostingView(rootView: AnyView(QuickNotesCard(notebook: notebook, editorSession: sidebarSession)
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

        func detachSidebar() -> NSPanel {
            let peer = NSPanel(contentRect: NSRect(x: -10_000, y: -10_000, width: 260, height: 360),
                               styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
            peer.isReleasedWhenClosed = false
            sidebar.removeFromSuperview()
            peer.contentView = sidebar
            peer.orderFront(nil)
            return peer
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
