import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct NotebookFileInsertTests {
    @Test func systemPasteReplacesSelectionAndSupportsOneUndoAndRestart() async throws {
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
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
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
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        try #require(pasteboard.setString("一\n二", forType: .string))
        try #require(editor.readSelection(from: pasteboard, type: .string))
        #expect(notebook.continuousText == "甲一\n二乙")
        notebook.documentHistory.manager.undo()
        #expect(notebook.continuousText == "甲🧪乙")
        notebook.documentHistory.manager.redo()
        try #require(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).continuousText == "甲一\n二乙")
        #expect(try Data(contentsOf: source) == bytes)
    }
}
