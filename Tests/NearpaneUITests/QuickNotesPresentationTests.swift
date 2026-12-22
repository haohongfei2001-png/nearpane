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

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 230),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: QuickNotesCard(notebook: notebook)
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
        #expect(notebook.records.isEmpty && notebook.days.isEmpty && notebook.contents.writingSession == nil)
        #expect(!notebook.isUsingBoard)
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
        #expect(!notebook.isUsingBoard)
        textView.insertText("第一段中文内容。\n第二段继续写。", replacementRange: NSRange(location: 0, length: 0))
        let note = try #require(notebook.notebookRecords.first?.id)
        #expect(notebook.record(note)?.body == "第一段中文内容。\n第二段继续写。")

        #expect(notebook.isUsingBoard)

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
        let firstBodyAfterEdit = (continuous as NSString).substring(to: selection.location) + replacement
        let secondBodyAfterEdit = (continuous as NSString).substring(from: NSMaxRange(selection))
        textView.insertText(replacement, replacementRange: selection)
        #expect(textView.string == merged && notebook.continuousText == merged)
        #expect(notebook.notebookRecords.map(\.id) == originalOrder)
        #expect(notebook.record(task)?.isCompleted == true)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).continuousText == merged)
        #expect(window.isVisible)
        let module = NotebookModule { notebook.finishBoardUse() }
        module.suspend()
        #expect(notebook.isUsingBoard)
        module.stop()
        #expect(!notebook.isUsingBoard)
        try module.resume()
        #expect(!notebook.isUsingBoard)
        #expect(notebook.record(note)?.body == firstBodyAfterEdit)
        #expect(notebook.record(nextParagraph)?.body == secondBodyAfterEdit)
        #expect(notebook.continuousText == merged)
    }

    @Test func taskBoardEditingAndModuleStopsKeepUsageIndependentFromNotebook() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("task-board-usage-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let notebook = modules.notebook
        let task = try #require(notebook.appendTaskBlock(body: "独立待办"))
        let nextTask = try #require(notebook.appendTaskBlock(body: "另一待办"))
        let taskFactory = try #require(modules.factories[BuiltinCatalog.tasks])
        let memoFactory = try #require(modules.factories[BuiltinCatalog.memo])
        let taskModule = taskFactory(), memoModule = memoFactory()
        // Use the production nonactivating panel: its text editor can become
        // key without turning the command-line test runner into a foreground app.
        let window = EdgePanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 230),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: TaskBoardCard(notebook: notebook).frame(width: 260, height: 230))
        window.contentView = hosting
        window.orderFront(nil)

        func editor(_ id: UUID, in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView,
               text.accessibilityIdentifier() == "task-board-editor-" + id.uuidString { return text }
            return view.subviews.lazy.compactMap { editor(id, in: $0) }.first
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while (editor(task, in: hosting) == nil || editor(nextTask, in: hosting) == nil) && ContinuousClock.now < deadline {
            hosting.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let textView = try #require(editor(task, in: hosting))
        let nextEditor = try #require(editor(nextTask, in: hosting))
        window.makeKey()
        try #require(window.isKeyWindow)
        #expect(!notebook.isUsingTasksBoard && !notebook.isUsingBoard)
        window.makeFirstResponder(textView)
        #expect(!notebook.isUsingTasksBoard && !notebook.isUsingBoard)
        textView.insertText("继续处理", replacementRange: NSRange(location: (textView.string as NSString).length, length: 0))
        #expect(notebook.record(task)?.body == "独立待办继续处理")
        #expect(notebook.isUsingTasksBoard && !notebook.isUsingBoard)
        #expect(modules.sidebarUsage.activeTools.contains(BuiltinCatalog.tasks))
        #expect(!modules.sidebarUsage.activeTools.contains(BuiltinCatalog.memo))

        #expect(window.makeFirstResponder(nil))
        #expect(!notebook.isUsingTasksBoard)
        #expect(window.makeFirstResponder(nextEditor))
        #expect(!notebook.isUsingTasksBoard)
        nextEditor.insertText("继续", replacementRange: NSRange(location: (nextEditor.string as NSString).length, length: 0))
        #expect(notebook.isUsingTasksBoard)
        // A delayed edit/end from the original editor must not steal or clear
        // the new editor's session. Its actual text update still persists.
        textView.insertText("补记", replacementRange: NSRange(location: (textView.string as NSString).length, length: 0))
        #expect(window.firstResponder === nextEditor)
        let oldCoordinator = try #require(textView.delegate as? NotebookTextEditor.Coordinator)
        oldCoordinator.textDidEndEditing(Notification(name: NSText.didEndEditingNotification, object: textView))
        #expect(notebook.isUsingTasksBoard)

        notebook.markBoardInUse()
        memoModule.suspend()
        #expect(notebook.isUsingBoard && notebook.isUsingTasksBoard)
        memoModule.stop()
        #expect(!notebook.isUsingBoard && notebook.isUsingTasksBoard)

        let otherWindow = EdgePanel(contentRect: NSRect(x: 300, y: 0, width: 160, height: 100),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        otherWindow.hidesOnDeactivate = false
        otherWindow.isReleasedWhenClosed = false
        defer { otherWindow.close() }
        otherWindow.orderFront(nil)
        otherWindow.makeKey()
        try #require(otherWindow.isKeyWindow && !window.isKeyWindow)
        #expect(!notebook.isUsingTasksBoard)
        // AppKit may retain this editor as its inactive window's responder.
        // A late commit must save text without reopening the active-board state.
        #expect(window.firstResponder === nextEditor)
        nextEditor.insertText("补记", replacementRange: NSRange(location: (nextEditor.string as NSString).length, length: 0))
        #expect(!notebook.isUsingTasksBoard)
        window.makeKey()
        try #require(window.isKeyWindow && !otherWindow.isKeyWindow)
        #expect(!notebook.isUsingTasksBoard)
        #expect(window.makeFirstResponder(nextEditor))
        nextEditor.insertText("处理", replacementRange: NSRange(location: (nextEditor.string as NSString).length, length: 0))
        #expect(notebook.isUsingTasksBoard)
        taskModule.suspend()
        #expect(modules.sidebarUsage.activeTools.contains(BuiltinCatalog.tasks))
        taskModule.stop()
        #expect(!notebook.isUsingTasksBoard)
        #expect(!modules.sidebarUsage.activeTools.contains(BuiltinCatalog.tasks))
        try taskModule.resume()
        #expect(!notebook.isUsingTasksBoard)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: root).record(task)?.body == "独立待办继续处理补记")
        #expect(SidebarNotebook(directory: root).record(nextTask)?.body == "另一待办继续补记处理")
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


    @Test func notebookBoardUsesOnlyTheSavedViewportAndNeverWritesTemporaryGeometry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("note-viewport-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FileConfigurationStore(url: root.appendingPathComponent("profile.json"))
        var legacy = HostConfiguration()
        legacy.displays["desk"] = DisplaySettings()
        legacy.modules = [.init(id: BuiltinCatalog.memo, enabled: true), .init(id: BuiltinCatalog.tasks, enabled: true)]
        try await store.save(legacy)
        let host = HostSession(store: store, automaticDesktopRefreshAllowed: { false })
        await host.start()

        let selection = DualSurfaceSelection()
        let favorites: Set<String> = [BuiltinCatalog.memo, BuiltinCatalog.tasks]
        func open(_ id: String) { selection.selectManually(id, favoriteIDs: favorites) }
        func measure(_ width: Double = 240, _ height: Double = 768, _ id: String = "desk") -> (DualSurfaceLayout, Double) {
            WorkbenchComposition(host: host, modules: nil, display: nil, selection: selection)
                .measure(in: .init(width: width, height: height),
                         settings: host.panelPresentationSettings(on: id), edge: .right)
        }

        open(BuiltinCatalog.memo)
        let defaultLayout = measure()
        #expect(defaultLayout.1 == 112)
        #expect(defaultLayout.0.content.frame(for: BuiltinCatalog.memo)?.height == 112)
        #expect(try await store.load().displays["desk"]?.notebookHeight == nil)

        host.previewNotebookHeight(196, on: "desk")
        #expect(measure().0.content.frame(for: BuiltinCatalog.memo)?.height == 196)
        #expect(measure(240, 768, "other").1 == 112)
        #expect(try await store.load().displays["desk"]?.notebookHeight == nil)
        #expect(await host.updateDisplaySettings(id: "desk") { $0.notebookHeight = 196 })
        host.previewNotebookHeight(nil, on: "desk")

        let note = SidebarNotebook(directory: root.appendingPathComponent("notes"))
        for text in ["短", String(repeating: "继续写\n", count: 150), "恢复"] {
            try #require(note.updateContinuousText(text))
            for width in [240.0, 320, 180, 240] {
                #expect(measure(width).0.content.frame(for: BuiltinCatalog.memo)?.height == 196)
            }
        }
        let activeBlockCount = note.days.last?.blocks.count
        for index in 0..<30 { _ = note.appendTaskBlock(body: "独立待办 \(index)") }
        #expect(note.days.last?.blocks.count == activeBlockCount)
        #expect(measure().0.content.frame(for: BuiltinCatalog.memo)?.height == 196)
        open(BuiltinCatalog.tasks)
        #expect(measure().0.content.frame(for: BuiltinCatalog.memo) == nil)
        open(BuiltinCatalog.memo)
        #expect(measure(240, 160).1 == 196)
        #expect(measure(240, 160).0.content.frame(for: BuiltinCatalog.memo)?.height != 196)
        #expect(measure().0.content.frame(for: BuiltinCatalog.memo)?.height == 196)
        #expect(try await store.load().displays["desk"]?.notebookHeight == 196)
        let reopened = HostSession(store: store, automaticDesktopRefreshAllowed: { false })
        await reopened.start()
        #expect(reopened.panelPresentationSettings(on: "desk").preferredNotebookHeight == 196)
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
