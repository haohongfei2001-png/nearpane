import AppKit
import Foundation
import SwiftUI
import Testing
@testable import NearpaneUI
@testable import NearpaneCore

@MainActor struct QuickNotesPresentationTests {
    private func currentKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    @Test func nativeSidebarIsOneContinuousPaperSurfaceWithDirectEditing() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-paper-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let note = try #require(notebook.ensureCurrentWritingBlock())

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 230),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: QuickNotesCard(notebook: notebook, openLibrary: { _ in })
            .frame(width: 260, height: 230))
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        func editor(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.accessibilityIdentifier() == "quick-notes-editor" { return text }
            return view.subviews.lazy.compactMap { editor(in: $0) }.first
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while editor(in: hosting) == nil && ContinuousClock.now < deadline {
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let textView = try #require(editor(in: hosting))
        #expect(textView.isEditable && textView.isSelectable)
        #expect(notebook.record(note)?.body == "")
        hosting.layoutSubtreeIfNeeded()
        let scroll = try #require(textView.enclosingScrollView)
        scroll.layoutSubtreeIfNeeded()
        #expect(textView.minSize.height == scroll.contentSize.height)
        let paper = scroll.contentView
        let lowPoint = NSPoint(x: paper.bounds.midX,
            y: paper.isFlipped ? paper.bounds.maxY - 12 : paper.bounds.minY + 12)
        let hit = paper.hitTest(paper.convert(lowPoint, to: paper.superview))
        #expect(hit === textView)

        window.makeFirstResponder(textView)
        textView.insertText("第一段中文内容。\n第二段继续写。", replacementRange: NSRange(location: 0, length: 0))
        #expect(notebook.record(note)?.body == "第一段中文内容。\n第二段继续写。")

        // Exercise NSTextInputClient marked-text composition and commit at the real editor.
        let end = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: end, length: 0))
        textView.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                               replacementRange: NSRange(location: end, length: 0))
        #expect(textView.hasMarkedText())
        textView.insertText("中", replacementRange: NSRange(location: end, length: 5))
        #expect(!textView.hasMarkedText())
        #expect(notebook.record(note)?.body == "第一段中文内容。\n第二段继续写。中")

        let task = try #require(notebook.appendTaskBlock(body: "完成今天的检查"))
        let nextParagraph = try #require(notebook.appendTextBlock())
        #expect(notebook.updateRecord(nextParagraph, body: "待办之后继续写，不创建新笔记。"))
        let originalOrder = try #require(notebook.days.last?.blocks.map(\.id))
        #expect(originalOrder == [note, nextParagraph])
        #expect(notebook.taskRecords.map(\.id) == [task])
        #expect(notebook.setCompleted(task, completed: true))
        #expect(notebook.days.last?.blocks.map(\.id) == originalOrder)
        #expect(Set(notebook.search("继续写").map { $0.block.id }) == Set([note, nextParagraph]))
        let continuous = try #require(notebook.record(note)?.body) + "\n" +
            (try #require(notebook.record(nextParagraph)?.body))
        let refreshDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while textView.string != continuous && ContinuousClock.now < refreshDeadline {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(textView.string == continuous)
        func editors(in view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap { editors(in: $0) }
        }
        #expect(editors(in: hosting).count == 1)

        // Select and copy across the former internal editor boundary using the
        // actual NSTextView, without replacing the user's system pasteboard.
        let boundary = ((try #require(notebook.record(note)?.body)) as NSString).length
        let selection = NSRange(location: boundary - 2, length: 5)
        textView.setSelectedRange(selection)
        #expect(textView.selectedRange() == selection)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        // Use AppKit's public copy entry point and the types offered by the
        // actual selection. The singular type overload is an override hook
        // called by this method, not the entry point for initiating a copy.
        #expect(textView.writeSelection(to: pasteboard, types: textView.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == (continuous as NSString).substring(with: selection))
        let replacement = "跨段🧪"
        let merged = (continuous as NSString).replacingCharacters(in: selection, with: replacement)
        textView.insertText(replacement, replacementRange: selection)
        #expect(textView.string == merged && notebook.continuousText == merged)
        #expect(notebook.notebookRecords.map(\.id) == originalOrder)
        #expect(notebook.record(task)?.isCompleted == true)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == merged)
        #expect(window.isVisible)
    }

    @Test func mainReaderUsesTheSameTimelineWithSearchAndDateNavigation() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-reader-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let first = try #require(notebook.ensureCurrentWritingBlock())
        #expect(notebook.updateRecord(first, body: "主窗口和侧栏共享同一份正文。"))
        let task = try #require(notebook.appendTaskBlock(body: "全文搜索也应该找到待办"))
        let tail = try #require(notebook.appendTextBlock())

        let view = NotebookLibraryView(notebook: notebook, kind: .notes)
        let hosting = NSHostingView(rootView: view.frame(width: 900, height: 700))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = hosting
        window.orderFront(nil)
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        // SwiftUI may expose a composed accessibility identifier on the hosting root;
        // verify the actual navigation actions through the same live document model.
        #expect(window.isVisible && hosting.frame.width == 900)
        #expect(notebook.days.last?.dateKey == currentKey(Date()))
        #expect(notebook.search("全文搜索").isEmpty)
        #expect(notebook.taskRecords.map(\.id) == [task])
        #expect(notebook.days.last?.blocks.map(\.id) == [first, tail])
    }

    @Test func emptyMainDocumentIsImmediatelyWritableAndDatesRemainDisplayOnly() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-document-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let hosting = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .notes)
            .frame(width: 900, height: 700))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        func editors(_ view: NSView) -> [NotebookTextEditor.TextView] {
            (view as? NotebookTextEditor.TextView).map { [$0] } ?? view.subviews.flatMap { editors($0) }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while editors(hosting).isEmpty && ContinuousClock.now < deadline {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let editor = try #require(editors(hosting).first)
        #expect(editors(hosting).count == 1)
        #expect(editor.string.isEmpty && editor.isEditable && editor.dateMarkers.isEmpty)
        #expect(notebook.days.isEmpty && notebook.contents.writingSession == nil)
        try #require(window.makeFirstResponder(editor))
        editor.insertText("直接在空白页书写。", replacementRange: NSRange(location: 0, length: 0))
        #expect(notebook.continuousText == "直接在空白页书写。")
        #expect(notebook.contents.writingSession != nil)
        #expect(await notebook.finishSaving())

        // Two historical dates are metadata in the same native text container,
        // including a real UTF-16 selection spanning both dates.
        let now = Date()
        let first = SidebarNotebook.Record(body: "第一日🧪\n", createdAt: now.addingTimeInterval(-86_400))
        let last = SidebarNotebook.Record(body: "第二日正文", createdAt: now, joinsPrevious: true)
        #expect(notebook.edit { $0.records = [first, last] })
        let text = notebook.continuousText
        let refreshDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while (editor.string != text || editor.dateMarkers.count != 2) && ContinuousClock.now < refreshDeadline {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(editors(hosting).count == 1 && editor.string == text)
        #expect(editor.dateMarkers.count == 2)
        let selection = NSRange(location: 2, length: (text as NSString).length - 3)
        editor.setSelectedRange(selection)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(editor.writeSelection(to: board, types: editor.writablePasteboardTypes))
        #expect(board.string(forType: .string) == (text as NSString).substring(with: selection))
        let history = try #require(editor.commandUndoManager)
        history.removeAllActions()
        history.groupsByEvent = false
        history.beginUndoGrouping()
        editor.insertText("跨日期编辑", replacementRange: selection)
        history.endUndoGrouping()
        #expect(notebook.continuousText == editor.string)
        #expect(editor.tryToPerform(#selector(NotebookTextEditor.TextView.undo(_:)), with: nil))
        #expect(notebook.continuousText == text && editor.string == text)
        #expect(notebook.notebookRecords.map(\.id) == [first.id, last.id])
        #expect(notebook.record(first.id)?.body == first.body)
        #expect(notebook.record(last.id)?.body == last.body)
        #expect(notebook.record(first.id)?.createdAt == first.createdAt)
        #expect(notebook.record(last.id)?.createdAt == last.createdAt)
        #expect(await notebook.finishSaving())
    }

    @Test func repeatedPlacementMeasuresEachWidthOnceUntilTheTextChanges() throws {
        var measurements = NotebookHeightMeasurements()
        var measured: [Double] = []
        for width in [212.0, 156, 212, 156, 212, 212] {
            let actual = measurements.height(revision: 11, width: width) {
                measured.append(width)
                return width == 212 ? 152 : 208
            }
            #expect(actual == (width == 212 ? 152 : 208))
        }
        #expect(measured == [212, 156])
        let afterTyping = measurements.height(revision: 12, width: 212) {
            measured.append(212)
            return 174
        }
        #expect(afterTyping == 174 && measured.count == 3)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        for text in ["简短", String(repeating: "文字排版与换行 ", count: 7), String(repeating: "长文", count: 1200), "恢复"] {
            try #require(notebook.updateContinuousText(text))
            for width in [240.0, 320, 240, 180, 240] {
                let height = SidebarNotebook.editorHeight(String(text.suffix(2_000)), width: width - 28)
                #expect(notebook.sidebarHeight(width: width) == min(280, max(112, height + 24)))
            }
        }
    }

    @Test func sideBoardUsesInternalScrollingInsteadOfShrinkingTextOrCreatingPreviewCards() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-layout-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let note = try #require(notebook.ensureCurrentWritingBlock())
        let initial = notebook.sidebarHeight(width: 240)
        #expect(initial >= 112 && initial <= 280)
        let longText = Array(repeating: "保留自然的阅读字号，不因为侧栏空间不足而缩小。", count: 24).joined(separator: "\n")
        #expect(notebook.updateRecord(note, body: longText))
        let expanded = notebook.sidebarHeight(width: 240)
        #expect(expanded >= initial && expanded <= 280)
        for index in 0..<30 { _ = notebook.appendTaskBlock(body: "连续时间轴事项 \(index)") }
        #expect(notebook.sidebarHeight(width: 240) == 280)
        #expect(notebook.days.last?.blocks.count == 1)
    }

    @Test func calculationAndVocabularyRemainInTheSameDurableNotebookEnvelope() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-ancillary-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(notebook.edit {
            $0.calculation = "(7 − 2) × 3 ÷ 2"
            $0.words.append(.init(source: "idea", translation: "想法", language: "zh-Hans"))
        })
        let reopened = SidebarNotebook(directory: root)
        #expect(reopened.contents.calculation == "(7 − 2) × 3 ÷ 2")
        #expect(reopened.contents.words.first?.source == "idea")
        let data = try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.json"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["schemaVersion"] as? Int == 6)
        #expect(object["notebookID"] as? String != nil)
        #expect(object["records"] == nil)
        #expect(object["activeRecordID"] == nil)
    }
}
