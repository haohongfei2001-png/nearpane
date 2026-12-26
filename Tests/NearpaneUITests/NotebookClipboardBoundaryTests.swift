import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct NotebookClipboardBoundaryTests {
    @MainActor private struct Fixture {
        let directory: URL
        let notebook: SidebarNotebook
        let board = NSPasteboard.withUniqueName()
        let window: NSWindow
        let host: NSHostingView<AnyView>

        init() {
            _ = NSApplication.shared
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            notebook = SidebarNotebook(directory: directory)
            host = NSHostingView(rootView: AnyView(EmptyView()))
            window = NSWindow(contentRect: NSRect(x: 10000, y: 10000, width: 640, height: 360),
                              styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
        }

        func open() async throws -> NotebookTextEditor.TextView {
            host.rootView = AnyView(NotebookLibraryView(notebook: notebook, kind: .notes)
                .frame(width: 640, height: 360))
            window.orderFront(nil)
            func find(_ view: NSView) -> NotebookTextEditor.TextView? {
                if let text = view as? NotebookTextEditor.TextView,
                   text.accessibilityIdentifier() == "notebook-editor-document" { return text }
                for child in view.subviews {
                    if let value = find(child) { return value }
                }
                return nil
            }
            for _ in 0..<150 {
                host.layoutSubtreeIfNeeded()
                if let text = find(host), text.string == notebook.continuousText,
                   text.commandUndoManager === notebook.documentHistory.manager {
                    try #require(window.makeFirstResponder(text))
                    return text
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw CocoaError(.fileReadUnknown)
        }

        func close() {
            window.close()
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @Test(arguments: [false, true])
    func pasteSameDatedSelectionPreservesSessionUndoAndReload(partial: Bool) async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let book = fixture.notebook
        let day = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let zone = try #require(TimeZone(secondsFromGMT: 0))
        try #require(book.updateContinuousText("甲乙", at: day, timeZone: zone))
        try #require(book.updateContinuousText("甲乙丙戊", at: day.addingTimeInterval(86_400), timeZone: zone))
        let editor = try await fixture.open()
        editor.insertText("丁", replacementRange: NSRange(location: 3, length: 1))
        try #require(book.continuousText == "甲乙丙丁" && book.documentHistory.manager.canUndo)
        try #require(await book.finishSaving())
        let original = book.contents, revision = book.textRevision
        let range = partial ? NSRange(location: 1, length: 2) : NSRange(location: 0, length: 4)
        editor.setSelectedRange(range)
        let board = fixture.board
        try #require(editor.writeSelection(to: board, types: editor.writablePasteboardTypes))
        let plain = try #require(board.string(forType: .string))
        #expect(plain == (partial ? "乙\n丙" : "甲乙\n丙丁"))
        try #require(editor.readSelection(from: board))
        #expect(editor.string == "甲乙丙丁")
        #expect(book.textRevision == revision && book.contents == original)
        #expect(book.documentDateMarkers.count == 2 && !book.hasUnsavedChanges)
        try #require(await book.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).contents == original)
        book.documentHistory.manager.undo()
        #expect(book.continuousText == "甲乙丙戊")
        book.documentHistory.manager.redo()
        #expect(book.continuousText == "甲乙丙丁")

        // Identical bytes from a new pasteboard owner are intentional input.
        editor.setSelectedRange(range)
        try #require(editor.writeSelection(to: board, types: editor.writablePasteboardTypes))
        board.clearContents()
        try #require(board.setString(plain, forType: .string))
        try #require(editor.readSelection(from: board, type: .string))
        #expect(editor.string == "甲乙\n丙丁")
        try #require(await book.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "甲乙\n丙丁")
    }

    @Test(arguments: [false, true])
    func erasedDayKeepsOnlyRealNewlinesAcrossCopyFindUndoAndReload(realBreak: Bool) async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        let book = fixture.notebook
        let head = realBreak ? "甲\n" : "甲"
        let expected = head + "丙"
        let a = SidebarNotebook.Record(body: head, localDayKey: "2026-12-07", joinsPrevious: true)
        let b = SidebarNotebook.Record(body: "乙", localDayKey: "2026-12-06", joinsPrevious: true)
        let c = SidebarNotebook.Record(body: "丙", localDayKey: "2026-12-07", joinsPrevious: true)
        try #require(book.edit { $0.records = [a, b, c] })
        let editor = try await fixture.open()
        editor.setSelectedRange(NSRange(location: head.utf16.count, length: 1))
        editor.delete(nil)
        try #require(book.continuousText == expected)
        #expect(book.record(b.id)?.body == "")
        #expect(book.continuousProjection.dayBreaks.isEmpty && book.documentDateMarkers.count == 1)
        editor.setSelectedRange(NSRange(location: 0, length: expected.utf16.count))
        try #require(editor.writeSelection(to: fixture.board, types: editor.writablePasteboardTypes))
        #expect(fixture.board.string(forType: .string) == expected)
        let multiline = NotebookTextSearch.ranges(in: expected, query: "甲\n丙", dayBreaks: book.continuousProjection.dayBreaks)
        #expect(multiline?.count == (realBreak ? 1 : 0))
        book.documentHistory.manager.undo()
        #expect(book.continuousText == head + "乙丙")
        #expect(book.continuousProjection.dayBreaks.count == 2)
        book.documentHistory.manager.redo()
        try #require(await book.finishSaving())
        let reopened = SidebarNotebook(directory: fixture.directory)
        #expect(reopened.continuousText == expected)
        #expect(reopened.continuousProjection.dayBreaks.isEmpty && reopened.documentDateMarkers.count == 1)
        #expect(reopened.record(b.id)?.body == "")
        let exported = NotebookExport.Snapshot(notebook: reopened).plainText
        #expect(exported == "[2026-12-07]\n" + expected)
        #expect(try NotebookRecoveryText.read(in: fixture.directory) == exported + "\n")
    }
}
