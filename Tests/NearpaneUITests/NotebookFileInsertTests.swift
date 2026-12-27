import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct NotebookFileInsertTests {
    @Test func readsOnlyCompletePlainText() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: url) }
        let body = "[2026-12-01]\n🧪 原文\r\n最后一行"
        try (Data([0xEF, 0xBB, 0xBF]) + Data(body.utf8)).write(to: url)
        #expect(try NotebookTextEditor.readPlainText(url) == body)
        for invalid in [Data(), Data([0xFF]), Data([65, 0, 66]), Data(repeating: 65, count: 2_000_001)] {
            try invalid.write(to: url)
            #expect(throws: Error.self) { try NotebookTextEditor.readPlainText(url) }
        }
    }

    @Test func nativeInsertKeepsSelectionContentAndSupportsOneUndoAndRestart() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        try #require(notebook.updateContinuousText("甲🧪乙"))
        let source = directory.appendingPathComponent("插入.txt")
        let bytes = Data("一\n二".utf8)
        try bytes.write(to: source)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes))
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 630, height: 510),
                             styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.center()
        window.orderFront(nil)
        func find(_ view: NSView) -> NotebookTextEditor.TextView? {
            if let editor = view as? NotebookTextEditor.TextView { return editor }
            for child in view.subviews {
                if let editor = find(child) { return editor }
            }
            return nil
        }
        let end = ContinuousClock.now.advanced(by: .seconds(6))
        while find(host) == nil, ContinuousClock.now < end {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(25))
        }
        let editor = try #require(find(host))
        try #require(window.makeFirstResponder(editor))
        let range = NSRange(location: 1, length: 2)
        editor.setSelectedRange(range)
        let revision = notebook.textRevision
        let text = try NotebookTextEditor.readPlainText(source)
        #expect(!editor.insertDocument(text, at: NSRange(location: 0, length: 0), revision: revision, in: notebook))
        #expect(!editor.insertDocument(text, at: range, revision: revision &+ 1, in: notebook))
        try #require(editor.insertDocument(text, at: range, revision: revision, in: notebook))
        #expect(notebook.continuousText == "甲🧪一\n二乙")
        notebook.documentHistory.manager.undo()
        #expect(notebook.continuousText == "甲🧪乙")
        notebook.documentHistory.manager.redo()
        try #require(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).continuousText == "甲🧪一\n二乙")
        #expect(try Data(contentsOf: source) == bytes)
    }
}
