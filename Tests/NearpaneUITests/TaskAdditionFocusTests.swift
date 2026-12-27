import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

/// Exercise the native first responder used for the next input, not just a
/// SwiftUI focus flag. The panels are outside all displays and never activate
/// the application or post global keyboard events.
@MainActor @Suite(.serialized)
struct TaskAdditionFocusTests {
    @Test func taskAndNoteEditsKeepTheirOwnRevisionAndReadBackTogether() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let task = try #require(notebook.appendTaskBlock(body: "交材料"))
        let taskRevision = notebook.taskRevision

        // Opening the empty writing surface should not invalidate the task view.
        let note = try #require(notebook.ensureWritingPlaceholder())
        #expect(notebook.taskRevision == taskRevision)
        #expect(notebook.record(task)?.body == "交材料")
        try #require(notebook.journalUpdateRecord(note, body: "保存原笔记"))
        #expect(notebook.taskRevision == taskRevision)

        let noteRevision = notebook.textRevision
        let second = try #require(notebook.appendTaskBlock(body: "安排复核"))
        try #require(notebook.updateRecord(task, body: "周五交材料"))
        #expect(notebook.textRevision == noteRevision)
        #expect(notebook.record(note)?.body == "保存原笔记")
        #expect(notebook.record(second)?.body == "安排复核")

        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.record(note)?.body == "保存原笔记")
        #expect(reopened.record(task)?.body == "周五交材料")
        #expect(reopened.record(second)?.body == "安排复核")
    }

    @Test func emptyNarrowBoardKeepsOneAddActionAndRecoversAfterCancel() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let size = CGSize(width: 168, height: 90)
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .frame(width: size.width, height: size.height).environment(\.accessibilityEnabled, true))
        let panel = makePanel(size: size)
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        func recordFrame(_ phase: String) throws {
            guard let path = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] else { return }
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let pixels = try #require(bitmap.representation(using: .png, properties: [:]))
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try pixels.write(to: folder.appendingPathComponent("task-empty-paper-\(phase).png"))
        }
        try await settle(host) { accessibilityNode(host, identifier: "task-board-add") != nil }
        let add = try #require(accessibilityNode(host, identifier: "task-board-add"))
        let names = [objectValue(add, "accessibilityLabel") as? String, objectValue(add, "accessibilityTitle") as? String,
                     legacyValue(add, "AXDescription") as? String, legacyValue(add, "AXTitle") as? String]
        #expect(names.contains("添加待办"))
        #expect(accessibilityNode(host, identifier: "task-board-empty") == nil)
        try recordFrame("before")
        #expect(performPress(add))
        try await settle(host) {
            guard let id = notebook.taskDrafts.first?.id else { return false }
            return (panel.firstResponder as? NSTextView)?.accessibilityIdentifier() == "task-board-editor-" + id.uuidString
        }
        try recordFrame("editing")
        let draft = try #require(panel.firstResponder as? NotebookTextEditor.TextView)
        draft.cancelOperation(nil)
        try await settle(host) {
            notebook.taskDrafts.isEmpty && accessibilityNode(host, identifier: "task-board-add") != nil
        }
        #expect(accessibilityNode(host, identifier: "task-board-empty") == nil)
        try recordFrame("cancelled")
        let restored = try #require(accessibilityNode(host, identifier: "task-board-add"))
        #expect(performPress(restored))
        try await settle(host) {
            guard let id = notebook.taskDrafts.first?.id else { return false }
            return (panel.firstResponder as? NSTextView)?.accessibilityIdentifier() == "task-board-editor-" + id.uuidString
        }
        let restarted = try #require(panel.firstResponder as? NotebookTextEditor.TextView)
        restarted.cancelOperation(nil)
        try await settle(host) { notebook.taskDrafts.isEmpty }
        #expect(notebook.taskRecords.isEmpty)
    }

    @Test func longTaskUsesTheActualEditorWidthOnANarrowNativePanel() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let body = "请检查所有材料并提交最终的版本"
        let id = try #require(notebook.appendTaskBlock(body: body))
        let size = CGSize(width: 150, height: 210)
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .frame(width: size.width, height: size.height))
        let panel = makePanel(size: size)
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        let identifier = "task-board-editor-" + id.uuidString
        try await settle(host) { editor(in: host, id: identifier)?.enclosingScrollView != nil }
        let text = try #require(editor(in: host, id: identifier))
        let viewport = try #require(text.enclosingScrollView)
        let actualWidth = viewport.frame.width
        try #require(actualWidth > 0 && actualWidth < 80)
        let expected = SidebarNotebook.taskRowLayout(body, width: actualWidth, isSidebar: true).height
        let previous = SidebarNotebook.taskRowLayout(body, width: 80, isSidebar: true).height
        try #require(expected > previous)
        #expect(abs(viewport.frame.height - expected) <= 1)
    }

    @Test func compactOverflowTracksTheActualEditableWidthAndFullRowsKeepTheirText() {
        let body = "把需要发送的材料全部检查一遍再提交最终版本\n下一步亲自确认"
        let narrow = SidebarNotebook.taskRowLayout(body, width: 60, isSidebar: true)
        let wide = SidebarNotebook.taskRowLayout(body, width: 320, isSidebar: true)
        let full = SidebarNotebook.taskRowLayout(body, width: 60, isSidebar: false)
        #expect(narrow.overflows && narrow.height <= 80 && narrow.height > 28)
        #expect(!wide.overflows && wide.height < narrow.height)
        #expect(!full.overflows && full.height > narrow.height)
        #expect(SidebarNotebook.taskRowLayout("", width: 60, isSidebar: true).height == 28)
    }

    @Test(arguments: [false, true])
    func aPeerTaskEditBeforeRedrawSurvivesTheNextNativeInput(composing: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: "校对附图"))
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook).frame(width: 240, height: 144))
        let panel = makePanel(size: CGSize(width: 240, height: 144))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        let identifier = "task-board-editor-" + id.uuidString
        try await settle(host) { editor(in: host, id: identifier) != nil }
        let row = try #require(editor(in: host, id: identifier))
        try #require(panel.makeFirstResponder(row))
        row.setSelectedRange(NSRange(location: 2, length: 2))
        // No render, focus change or run-loop turn between surfaces.
        try #require(notebook.updateRecord(id, body: "今晚校对附图", asynchronously: true))
        if composing {
            row.setMarkedText("zhai", selectedRange: NSRange(location: 4, length: 0),
                              replacementRange: row.selectedRange())
            try #require(row.hasMarkedText())
            #expect(row.string == "今晚校对zhai")
            #expect(notebook.record(id)?.body == "今晚校对附图")
            row.insertText("摘要", replacementRange: row.markedRange())
        } else {
            row.insertText("摘要", replacementRange: row.selectedRange())
        }
        #expect(row.string == "今晚校对摘要")
        #expect(row.selectedRange() == NSRange(location: 6, length: 0))
        #expect(notebook.record(id)?.body == "今晚校对摘要")
        try #require(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).record(id)?.body == "今晚校对摘要")
    }

    @Test(arguments: [false, true])
    func staleTaskDeletionCannotEraseAPeerRewrite(viaCommand: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: "校对附图初稿"))
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook).frame(width: 240, height: 144))
        let panel = makePanel(size: CGSize(width: 240, height: 144))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        let identifier = "task-board-editor-" + id.uuidString
        try await settle(host) { editor(in: host, id: identifier) != nil }
        let row = try #require(editor(in: host, id: identifier))
        try #require(panel.makeFirstResponder(row))
        row.setSelectedRange(NSRange(location: 2, length: 2))
        let replacement = "校对摘要初稿"
        try #require(notebook.updateRecord(id, body: replacement, asynchronously: true))
        if viaCommand { row.doCommand(by: #selector(NSTextView.deleteBackward(_:))) }
        else { row.deleteBackward(nil) }
        #expect(row.string == replacement)
        #expect(notebook.record(id)?.body == replacement)
        try #require(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).record(id)?.body == replacement)
    }

    @Test(arguments: [false, true])
    func taskUndoBeforeRedrawOnlyKeepsHistoryForUnchangedRows(sameRow: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let other = try #require(notebook.appendTaskBlock(body: "投稿"))
        let id = try #require(notebook.appendTaskBlock(body: "校对"))
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook).frame(width: 240, height: 144))
        let panel = makePanel(size: CGSize(width: 240, height: 144))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        let identifier = "task-board-editor-" + id.uuidString
        try await settle(host) { editor(in: host, id: identifier) != nil }
        let row = try #require(editor(in: host, id: identifier))
        try #require(panel.makeFirstResponder(row))
        row.insertText("附图", replacementRange: NSRange(location: 2, length: 0))
        try #require(notebook.record(id)?.body == "校对附图")
        try #require(notebook.updateRecord(sameRow ? id : other, body: "另一处已改完", asynchronously: true))
        row.undo(nil)
        let expected = sameRow ? "另一处已改完" : "校对"
        #expect(row.string == expected)
        #expect(notebook.record(id)?.body == expected)
        try #require(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).record(id)?.body == expected)
    }

    @Test func escapeCancelsAnExistingTaskRewriteButNeverRollsBackANewerPeerEdit() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: "周五交材料"))
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook).frame(width: 280, height: 240))
        let panel = makePanel(size: CGSize(width: 280, height: 240))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        let identifier = "task-board-editor-" + id.uuidString
        try await settle(host) { editor(in: host, id: identifier) != nil }
        let row = try #require(editor(in: host, id: identifier))
        try #require(panel.makeFirstResponder(row))
        row.insertText("还没写完", replacementRange: NSRange(location: 0, length: row.string.utf16.count))
        try #require(notebook.record(id)?.body == "还没写完")
        row.cancelOperation(nil)
        try await settle(host) { notebook.record(id)?.body == "周五交材料" }
        #expect(!notebook.taskRecovery.canUndo)

        try #require(panel.makeFirstResponder(row))
        row.insertText("再改", replacementRange: NSRange(location: 0, length: row.string.utf16.count))
        try #require(notebook.updateRecord(id, body: "另一处已改完"))
        row.cancelOperation(nil)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).record(id)?.body == "另一处已改完")
    }

    @Test(arguments: [false, true])
    func clearingTaskSearchDuringCompositionKeepsTheNextAddedTaskAndItsFirstKeystroke(lateCommit: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let existing = try #require(notebook.appendTaskBlock(body: "保留旧内容"))
        let hidden = try #require(notebook.appendTaskBlock(body: "另一项"))
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        navigation.rememberNotebookBookmark(.init(query: "保留", selectedDate: nil, targetBlockID: nil,
            handledLinkRevision: nil, taskFilter: "all"), for: .tasksArchive)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks,
            navigation: navigation).environment(\.accessibilityEnabled, true))
        let panel = makePanel(size: CGSize(width: 740, height: 420))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        func row(_ id: UUID) -> NotebookTextEditor.TextView? { editor(in: host, id: "task-board-editor-" + id.uuidString) }
        func search(_ view: NSView) -> NSTextField? {
            presentedControl(NSTextField.self, in: view, id: "tasks-search")
        }
        try await settle(host) { row(existing) != nil && row(hidden) == nil && search(host)?.stringValue == "保留" }
        let field = try #require(search(host))
        try #require(panel.makeFirstResponder(field))
        let query = try #require(field.currentEditor() as? NSTextView)
        query.setMarkedText("lang", selectedRange: .init(location: 4, length: 0),
                            replacementRange: .init(location: 2, length: 0))
        try #require(query.hasMarkedText())
        field.delegate?.controlTextDidChange?(.init(name: NSControl.textDidChangeNotification, object: field))
        await nextMainTurn()
        host.layoutSubtreeIfNeeded()
        #expect(row(existing) != nil && row(hidden) == nil && query.hasMarkedText())
        let clear = try #require(accessibilityNode(host, identifier: "tasks-search-clear"))
        try #require(performPress(clear))
        if lateCommit { query.unmarkText() }
        try await settle(host) { row(existing) != nil && row(hidden) != nil && query.string.isEmpty }
        #expect(!query.hasMarkedText() && field.currentEditor() === query)
        let add = try #require(accessibilityNode(host, identifier: "tasks-add"))
        try #require(performPress(add))
        try await settle(host) {
            guard let id = notebook.taskDrafts.first?.id, let view = row(id) else { return false }
            return panel.firstResponder === view
        }
        let id = try #require(notebook.taskDrafts.first?.id)
        let target = try #require(panel.firstResponder as? NotebookTextEditor.TextView)
        target.insertText("新任务", replacementRange: target.selectedRange())
        try #require(panel.makeFirstResponder(nil))
        try await settle(host) { row(id)?.string == "新任务" && row(existing) != nil && row(hidden) != nil }
        try #require(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.record(existing)?.body == "保留旧内容")
        #expect(reopened.record(hidden)?.body == "另一项")
        #expect(reopened.record(id)?.body == "新任务" && reopened.taskRecords.count == 3)
    }

    @Test(arguments: ["warning", "deleted", "nowMatching"])
    func searchArrowsRecoverAfterAnAdditionDisappearsOrAMirrorWarning(_ mode: String) async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        _ = try #require(notebook.appendTaskBlock(body: "周报和另一份周报"))
        if mode == "warning" {
            let mirror = root.appendingPathComponent("sidebar-notebook.recovery.json")
            try fm.removeItem(at: mirror)
            try fm.createDirectory(at: mirror, withIntermediateDirectories: false)
            try #require(notebook.retrySave() && notebook.issue != nil)
        }
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        navigation.rememberNotebookBookmark(.init(query: "周报", selectedDate: nil, targetBlockID: nil,
            handledLinkRevision: nil, taskFilter: "all"), for: .tasksArchive)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks,
            navigation: navigation).environment(\.accessibilityEnabled, true))
        let panel = makePanel(size: CGSize(width: 740, height: 420))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        func button(_ id: String) -> NativeActionButton.Button? {
            presentedControl(NativeActionButton.Button.self, in: host, id: id)
        }
        try await settle(host) { button("tasks-search-next") != nil }
        if mode != "warning" {
            let add = try #require(accessibilityNode(host, identifier: "tasks-add"))
            try #require(performPress(add))
            try await settle(host) {
                guard let id = notebook.taskDrafts.first?.id else { return false }
                return (panel.firstResponder as? NSTextView)?.accessibilityIdentifier() == "task-board-editor-" + id.uuidString
            }
            let paper = try #require(panel.firstResponder as? NotebookTextEditor.TextView)
            let id = try #require(notebook.taskDrafts.first?.id)
            paper.insertText("另一个任务", replacementRange: paper.selectedRange())
            try #require(panel.makeFirstResponder(nil))
            try await settle(host) { button("tasks-show-filtered-addition") != nil }
            if mode == "deleted" { try #require(notebook.deleteRecord(id)) }
            else { try #require(notebook.updateRecord(id, body: "周报也在这里")) }
        }
        try await settle(host) {
            button("tasks-show-filtered-addition") == nil && button("tasks-search-next") != nil &&
                button("tasks-search-previous") != nil
        }
        let next = try #require(button("tasks-search-next"))
        #expect(next.accessibilityPerformPress())
        let search = try #require(presentedControl(NSTextField.self, in: host, id: "tasks-search"))
        #expect(search.stringValue == "周报")
        #expect(await notebook.finishSaving())
    }

    @Test func filteredAdditionCancelsBlankDraftAndCommitsOnlyConfirmedInput() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let existing = try #require(notebook.appendTaskBlock(body: "保留旧筛选"))
        try #require(notebook.setCompleted(existing, completed: true))
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        navigation.rememberNotebookBookmark(.init(query: "保留", selectedDate: nil, targetBlockID: nil,
            handledLinkRevision: nil, taskFilter: "completed"), for: .tasksArchive)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks,
            navigation: navigation).environment(\.accessibilityEnabled, true))
        let panel = makePanel(size: CGSize(width: 740, height: 420))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        func add() async throws -> NotebookTextEditor.TextView {
            try await settle(host) { accessibilityNode(host, identifier: "tasks-add") != nil }
            _ = performPress(try #require(accessibilityNode(host, identifier: "tasks-add")))
            try await settle(host) {
                guard let id = notebook.taskDrafts.first?.id else { return false }
                return (panel.firstResponder as? NSTextView)?.accessibilityIdentifier() == "task-board-editor-" + id.uuidString
            }
            return try #require(panel.firstResponder as? NotebookTextEditor.TextView)
        }
        let empty = try await add()
        empty.cancelOperation(nil)
        try await settle(host) { notebook.taskDrafts.isEmpty }
        let paper = try await add()
        let id = try #require(notebook.taskDrafts.first?.id)
        paper.setMarkedText("ni'hao", selectedRange: NSRange(location: 6, length: 0),
                            replacementRange: NSRange(location: 0, length: 0))
        try #require(paper.hasMarkedText())
        #expect(notebook.taskRecords.map(\.id) == [existing])
        paper.insertText("你好", replacementRange: paper.markedRange())
        try #require(notebook.record(id)?.body == "你好")
        try #require(panel.makeFirstResponder(nil))
        try await settle(host) { editor(in: host, id: "task-board-editor-" + id.uuidString) == nil }
        #expect(editor(in: host, id: "task-board-editor-" + existing.uuidString) != nil)
        func revealButton() -> NativeActionButton.Button? {
            presentedControl(NativeActionButton.Button.self, in: host, id: "tasks-show-filtered-addition")
        }
        try await settle(host) { revealButton() != nil }
        let reveal = try #require(revealButton())
        let other = makePanel(size: CGSize(width: 240, height: 120))
        defer { other.close() }
        other.makeKeyAndOrderFront(nil)
        try #require(!panel.isKeyWindow && other.isKeyWindow)
        try #require(reveal.accessibilityPerformPress())
        try await settle(host) {
            guard let pinned = self.editor(in: host, id: "task-board-editor-" + id.uuidString) else { return false }
            return panel.isKeyWindow && panel.firstResponder === pinned && pinned.string == "你好"
        }
        try #require(panel.makeFirstResponder(nil))
        try await settle(host) { editor(in: host, id: "task-board-editor-" + id.uuidString) == nil }
        try await settle(host) { revealButton() == nil }
        #expect(notebook.taskRecords.map(\.id) == [existing, id])
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).taskRecords.map(\.body) == ["保留旧筛选", "你好"])
    }

    @Test(arguments: [false, true])
    func aRequestedEditorAcquiresFocusWhenItJoinsAWindow(cancelBeforeAttachment: Bool) async throws {
        _ = NSApplication.shared
        var text = ""
        func content(_ request: Int) -> some View {
            NotebookTextEditor(text: Binding(get: { text }, set: { text = $0 }),
                identifier: "pending-task-editor", focusRequest: request)
        }
        let panel = makePanel(size: CGSize(width: 400, height: 200))
        defer { panel.close() }
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let previous = NSTextView(frame: CGRect(x: 0, y: 110, width: 300, height: 40))
        let host = NSHostingView(rootView: content(0))
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        container.addSubview(previous); container.addSubview(host)
        panel.contentView = container; panel.makeKeyAndOrderFront(nil)
        try await settle(host) { editor(in: host, id: "pending-task-editor") != nil }
        let target = try #require(editor(in: host, id: "pending-task-editor"))
        try #require(panel.makeFirstResponder(previous))

        // Match a virtualized row's update before it has joined its window.
        host.removeFromSuperview()
        host.rootView = content(1)
        try await settle(host) {
            (target.delegate as? NotebookTextEditor.Coordinator)?.lastFocusRequest == 1
        }
        try #require(target.window == nil)
        await nextMainTurn()
        if cancelBeforeAttachment {
            host.rootView = content(0)
            try await settle(host) {
                (target.delegate as? NotebookTextEditor.Coordinator)?.lastFocusRequest == 0
            }
        }
        container.addSubview(host)
        host.layoutSubtreeIfNeeded()
        await nextMainTurn()
        if cancelBeforeAttachment {
            #expect(panel.firstResponder === previous)
            #expect(text.isEmpty && previous.string.isEmpty)
            return
        }
        #expect(panel.firstResponder === target)
        let receiver = try #require(panel.firstResponder as? NSTextView)
        receiver.insertText("new", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(text == "new")
        #expect(previous.string.isEmpty)
        try #require(panel.makeFirstResponder(previous))
        host.removeFromSuperview(); container.addSubview(host)
        await nextMainTurn()
        #expect(panel.firstResponder === previous, "A fulfilled request must not recapture focus on a later mount.")
    }

    @Test(arguments: [false, true], [false, true])
    func delayedAttachmentMustNotStealNewerInputFromTheActiveEditor(marked: Bool, remount: Bool) async throws {
        _ = NSApplication.shared
        let panel = makePanel(size: CGSize(width: 400, height: 200))
        defer { panel.close() }
        var text = ""
        var completions = 0
        func content(_ request: Int) -> some View {
            NotebookTextEditor(text: Binding(get: { text }, set: { text = $0 }),
                identifier: "pending-task-input", focusRequest: request,
                onFocusRequestFinished: { completions += 1 })
        }
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let previous = NSTextView(frame: CGRect(x: 0, y: 110, width: 300, height: 40))
        let host = NSHostingView(rootView: content(0))
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        container.addSubview(previous)
        container.addSubview(host)
        panel.contentView = container
        panel.makeKeyAndOrderFront(nil)
        try await settle(host) { editor(in: host, id: "pending-task-input") != nil }
        let target = try #require(editor(in: host, id: "pending-task-input"))
        try #require(panel.makeFirstResponder(previous))
        host.removeFromSuperview()
        host.rootView = content(1)
        try await settle(host) {
            (target.delegate as? NotebookTextEditor.Coordinator)?.lastFocusRequest == 1
        }
        try #require(target.window == nil)
        try #require(NSApp.keyWindow === panel)
        let range = NSRange(location: NSNotFound, length: 0)
        if marked {
            previous.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: range)
        } else { previous.insertText("继续", replacementRange: range) }
        if remount {
            container.addSubview(host)
            host.removeFromSuperview()
        }
        container.addSubview(host)
        host.layoutSubtreeIfNeeded()
        await nextMainTurn()
        await nextMainTurn()
        #expect(completions == 1)
        #expect(panel.firstResponder === previous)
        #expect(previous.hasMarkedText() == marked)
        #expect(text.isEmpty)
        if marked { previous.insertText("你", replacementRange: range) }
        #expect(previous.string == (marked ? "你" : "继续"))
        host.rootView = content(2)
        try await settle(host) { panel.firstResponder === target && completions == 2 }
    }

    @Test(arguments: [false, true], [false, true])
    func firstWindowKeyWhenEachAddedRowAppearsBelongsToThatRow(sidebar: Bool, fromField: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let original = try #require(notebook.appendTaskBlock(body: "原来的内容"))
        let host = NSHostingView(rootView: Group {
            if sidebar { TaskBoardCard(notebook: notebook) }
            else { NotebookLibraryView(notebook: notebook, kind: .tasks) }
        }.environment(\.accessibilityEnabled, true))
        let panel = makePanel(size: CGSize(width: sidebar ? 238 : 740, height: 420))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        let action = sidebar ? "task-board-add" : "tasks-add"
        var oldField: NSTextField?
        if fromField {
            let fieldID = sidebar ? "task-board-draft" : "tasks-search"
            func input() -> NSTextField? { presentedControl(NSTextField.self, in: host, id: fieldID) }
            try await settle(host) { input() != nil && accessibilityNode(host, identifier: action) != nil }
            let field = try #require(input())
            oldField = field
            try #require(panel.makeFirstResponder(field))
            let old = try #require(field.currentEditor())
            try #require(panel.firstResponder === old)
        } else {
            let old = "task-board-editor-" + original.uuidString
            try await settle(host) { editor(in: host, id: old) != nil && accessibilityNode(host, identifier: action) != nil }
            let previous = try #require(editor(in: host, id: old))
            try #require(panel.makeFirstResponder(previous))
        }
        var expected = [original: "原来的内容"]
        for (key, code) in [("1", 18), ("2", 19), ("3", 20)] {
            let add = try #require(accessibilityNode(host, identifier: action))
            try #require(performPress(add))
            // Wait only for visible content, never for focus. Send the key to
            // this window, not directly to the editor we hope will receive it.
            try await settle(host) {
                guard let id = notebook.taskDrafts.first(where: { expected[$0.id] == nil })?.id,
                      let row = editor(in: host, id: "task-board-editor-" + id.uuidString) else { return false }
                return row.window === panel && !row.visibleRect.isEmpty
            }
            let id = try #require(notebook.taskDrafts.first(where: { expected[$0.id] == nil })?.id)
            try #require(panel.isKeyWindow)
            try sendKey(key, code: UInt16(code), to: panel)
            await nextMainTurn()
            if let oldField { #expect(oldField.stringValue == "") }
            for (earlier, body) in expected { #expect(notebook.record(earlier)?.body == body) }
            try #require(notebook.record(id)?.body == key)
            expected[id] = key
        }
        try #require(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        for (id, body) in expected { #expect(reopened.record(id)?.body == body) }
    }

    @Test func coveredTaskRefusesQueuedAndDirectFocusUntilANewRequest() async throws {
        _ = NSApplication.shared
        let panel = makePanel(size: CGSize(width: 400, height: 200))
        defer { panel.close() }
        var body = "原来的待办"
        var completed = 0
        func content(_ request: Int, covered: Bool) -> some View {
            NotebookTextEditor(text: Binding(get: { body }, set: { body = $0 }),
                               identifier: "covered-task", focusRequest: request,
                               onFocusRequestFinished: { completed += 1 })
                .disabled(covered)
        }
        let host = NSHostingView(rootView: content(0, covered: false))
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        try await settle(host) { editor(in: host, id: "covered-task") != nil }
        let target = try #require(editor(in: host, id: "covered-task"))
        _ = panel.makeFirstResponder(nil)
        host.rootView = content(1, covered: true)
        try await settle(host) { completed == 1 }
        #expect(panel.firstResponder !== target)
        #expect(!target.acceptsFirstResponder)
        _ = panel.makeFirstResponder(target)
        #expect(panel.firstResponder !== target)
        host.rootView = content(1, covered: false)
        try await settle(host) { target.acceptsFirstResponder }
        await nextMainTurn()
        #expect(panel.firstResponder !== target)
        host.rootView = content(2, covered: false)
        try await settle(host) { completed == 2 }
        #expect(panel.firstResponder === target && target.string == body)
    }

    @Test(arguments: [false, true])
    func refusedNewTaskCannotLeaveThePreviousRowReceivingInput(sidebar: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let previous = try #require(notebook.appendTaskBlock(body: "保留已有待办"))
        let host = NSHostingView(rootView: Group {
            if sidebar { TaskBoardCard(notebook: notebook) }
            else { NotebookLibraryView(notebook: notebook, kind: .tasks) }
        }.environment(\.accessibilityEnabled, true))
        let panel = try #require(makePanel(size: CGSize(width: sidebar ? 238 : 740, height: 420)) as? TaskFocusPanel)
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        let previousID = "task-board-editor-" + previous.uuidString
        let action = sidebar ? "task-board-add" : "tasks-add"
        try await settle(host) { editor(in: host, id: previousID) != nil && accessibilityNode(host, identifier: action) != nil }
        let old = try #require(editor(in: host, id: previousID))
        try #require(panel.makeFirstResponder(old))
        func pressAdd() throws -> Bool {
            let add = try #require(accessibilityNode(host, identifier: action))
            return performPress(add)
        }
        panel.blockTaskFocus = true
        try #require(try pressAdd())
        try await settle(host) { panel.blocked > 0 }
        await nextMainTurn()
        await nextMainTurn()
        #expect(panel.firstResponder !== old)
        let draft = try #require(notebook.taskDrafts.first?.id)
        panel.blockTaskFocus = false
        try #require(try pressAdd())
        try await settle(host) {
            (panel.firstResponder as? NSTextView)?.accessibilityIdentifier() == "task-board-editor-" + draft.uuidString
        }
        let receiver = try #require(panel.firstResponder as? NSTextView)
        receiver.insertText("新事项", replacementRange: receiver.selectedRange())
        try #require(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.taskRecords.count == 2)
        #expect(reopened.record(previous)?.body == "保留已有待办")
        #expect(reopened.record(draft)?.body == "新事项")
    }

    @Test func addingPastTheViewportRoutesTheFirstInputOnlyToEachNewTask() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("task-add-focus-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        var original: [UUID: String] = [:]
        for index in 0..<14 {
            let body = "existing-task-\(index)"
            let id = try #require(notebook.appendTaskBlock(body: body))
            original[id] = body
        }
        let last = try #require(notebook.currentTasks.last)
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        navigation.rememberNotebookBookmark(.init(query: "", selectedDate: nil,
            targetBlockID: last.id, handledLinkRevision: nil), for: .tasksArchive)
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks, navigation: navigation)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.accessibilityEnabled, true))
        let panel = makePanel(size: CGSize(width: 740, height: 420))
        defer { panel.close() }
        panel.contentView = host; panel.makeKeyAndOrderFront(nil)
        print("TaskAdditionFocus phase=waiting-existing-editor")
        try await settle(host) { editor(in: host, id: "task-board-editor-" + last.id.uuidString)?.window === panel }
        let oldEditor = try #require(editor(in: host, id: "task-board-editor-" + last.id.uuidString))
        try #require(panel.makeFirstResponder(oldEditor))
        oldEditor.setSelectedRange(NSRange(location: (oldEditor.string as NSString).length, length: 0))

        var added: [UUID: String] = [:]
        for (marker, code) in [("1", UInt16(18)), ("2", 19), ("3", 20)] {
            let before = Set(notebook.taskRecords.map(\.id))
            print("TaskAdditionFocus phase=waiting-add marker=\(marker)")
            try await settle(host) { accessibilityNode(host, identifier: "tasks-add") != nil }
            let add = try #require(accessibilityNode(host, identifier: "tasks-add"))
            _ = performPress(add) // Exactly one production button action; check its business result below.
            print("TaskAdditionFocus phase=after-add count=\(notebook.taskRecords.count)")
            try await settle(host) { notebook.visibleTaskRecords.count == before.count + 1 }
            let id = try #require(notebook.taskDrafts.first { !before.contains($0.id) }?.id)
            let identifier = "task-board-editor-" + id.uuidString
            try await settle(host) {
                guard let row = editor(in: host, id: identifier) else { return false }
                return row.window === panel && !row.visibleRect.isEmpty
            }
            // Type on the first visible frame. Waiting for the expected
            // responder first would miss keys that land in the old row.
            let receiver = panel.firstResponder as? NSTextView
            #expect(panel.isKeyWindow)
            #expect(receiver?.accessibilityIdentifier() == identifier)
            try sendKey(marker, code: code, to: panel)
            #expect(notebook.record(id)?.body == marker)
            added[id] = marker
        }
        #expect(added.count == 3)
        for (id, body) in original { #expect(notebook.record(id)?.body == body) }
        for (id, body) in added { #expect(notebook.record(id)?.body == body) }
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        for (id, body) in original { #expect(reopened.record(id)?.body == body) }
        for (id, body) in added { #expect(reopened.record(id)?.body == body) }
    }

    enum Destination: Sendable { case original, peer, otherWindow, composing, typing, replacing, targetSelection, sameRangeIME, keyRoundTrip }

    @Test(arguments: [Destination.original, .peer, .otherWindow, .composing, .typing, .replacing, .targetSelection, .sameRangeIME, .keyRoundTrip])
    func taskFocusSurvivesOneRefusedTransitionUnlessUserMovedOn(destination: Destination) async throws {
        _ = NSApplication.shared
        let panel = try #require(makePanel(size: CGSize(width: 400, height: 200)) as? TaskFocusPanel)
        defer { panel.close() }
        var completions = 0
        var text = destination == .targetSelection ? "准备资料" : ""
        func content(_ request: Int) -> some View {
            NotebookTextEditor(text: Binding(get: { text }, set: { text = $0 }),
                               identifier: "task-handoff", focusRequest: request,
                               onFocusRequestFinished: { completions += 1 })
        }
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let previous = NSTextView(frame: NSRect(x: 0, y: 110, width: 150, height: 40))
        let peer = NSTextView(frame: NSRect(x: 180, y: 110, width: 150, height: 40))
        let host = NSHostingView(rootView: content(0))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
        container.addSubview(previous)
        container.addSubview(peer)
        container.addSubview(host)
        panel.contentView = container
        panel.makeKeyAndOrderFront(nil)
        try await settle(host) { editor(in: host, id: "task-handoff") != nil }
        let target = try #require(editor(in: host, id: "task-handoff"))
        try #require(panel.makeFirstResponder(previous))
        if destination == .sameRangeIME {
            previous.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))
            try #require(previous.hasMarkedText())
        }
        if destination == .replacing {
            previous.string = "旧"
            previous.setSelectedRange(NSRange(location: 1, length: 0))
        }
        panel.refuseOnce = target
        let other = makePanel(size: panel.frame.size)
        defer { other.close() }
        var keyLeft = false
        panel.afterRefusal = { [weak panel] in
            switch destination {
            case .keyRoundTrip:
                other.makeKeyAndOrderFront(nil)
                keyLeft = other.isKeyWindow && panel?.isKeyWindow == false
                panel?.makeKey()
            case .sameRangeIME:
                previous.setMarkedText("wo", selectedRange: NSRange(location: 2, length: 0),
                                       replacementRange: NSRange(location: NSNotFound, length: 0))
            case .original: break
            case .peer: _ = panel?.makeFirstResponder(peer)
            case .otherWindow: other.makeKeyAndOrderFront(nil)
            case .composing:
                previous.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                       replacementRange: NSRange(location: NSNotFound, length: 0))
            case .typing:
                previous.insertText("继续", replacementRange: NSRange(location: NSNotFound, length: 0))
            case .replacing:
                previous.insertText("新", replacementRange: NSRange(location: 0, length: 1))
            case .targetSelection:
                _ = panel?.makeFirstResponder(target)
                target.setSelectedRange(NSRange(location: 0, length: 2))
            }
        }
        host.rootView = content(1)
        try await settle(host) { panel.refuseOnce == nil }
        await nextMainTurn()
        await nextMainTurn()
        #expect(completions == 1)
        if destination == .keyRoundTrip {
            try #require(keyLeft)
            #expect(panel.isKeyWindow)
            #expect(panel.firstResponder === previous)
            return
        }
        if destination == .sameRangeIME {
            #expect(panel.firstResponder === previous)
            #expect(previous.hasMarkedText())
            #expect(previous.string == "wo")
            #expect(text.isEmpty)
            return
        }
        if destination == .replacing {
            #expect(panel.firstResponder === previous)
            #expect(previous.string == "新" && text.isEmpty)
            return
        }
        if destination == .composing || destination == .typing {
            #expect(panel.firstResponder === previous)
            if destination == .composing {
                #expect(previous.hasMarkedText())
                previous.insertText("你", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            #expect(previous.string == (destination == .composing ? "你" : "继续"))
            #expect(text.isEmpty && peer.string.isEmpty)
            return
        }
        if destination == .targetSelection {
            #expect(panel.firstResponder === target)
            #expect(target.selectedRange() == NSRange(location: 0, length: 2))
        }
        if destination == .otherWindow {
            #expect(other.isKeyWindow)
            #expect(panel.firstResponder === previous)
        } else {
            try #require(panel.firstResponder === (destination == .peer ? peer : target))
        }
        if destination == .original {
            target.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(text.isEmpty)
            target.insertText("你", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(text == "你")
        }
        #expect(previous.string.isEmpty && peer.string.isEmpty)
    }

    @Test func pressingAddAgainReissuesFocusForTheSameUnstartedDraft() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let panel = try #require(makePanel(size: CGSize(width: 240, height: 180)) as? TaskFocusPanel)
        defer { panel.close() }
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .environment(\.accessibilityEnabled, true))
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        try await settle(host) { accessibilityNode(host, identifier: "task-board-add") != nil }
        panel.blockTaskFocus = true
        #expect(performPress(try #require(accessibilityNode(host, identifier: "task-board-add"))))
        try await settle(host) { panel.blocked > 0 }
        await nextMainTurn()
        await nextMainTurn()
        let id = try #require(notebook.taskDrafts.first?.id)
        let attempts = panel.blocked
        await nextMainTurn()
        #expect(attempts == panel.blocked)
        panel.blockTaskFocus = false
        #expect(performPress(try #require(accessibilityNode(host, identifier: "task-board-add"))))
        try await settle(host) {
            (panel.firstResponder as? NSTextView)?.accessibilityIdentifier() == "task-board-editor-" + id.uuidString
        }
        #expect(notebook.taskDrafts.map(\.id) == [id])
        let recipient = try #require(panel.firstResponder as? NSTextView)
        recipient.insertText("确认开会时间", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).record(id)?.body == "确认开会时间")
    }

    @Test func realTeardownDiscardsTheOldHandoffAndTheNextMountCanFocus() async throws {
        _ = NSApplication.shared
        var text = ""
        var finishing = false
        var ended = 0
        let session = NotebookTextEditor.Session()
        func content(_ request: Int) -> some View {
            NotebookTextEditor(text: Binding(get: { text }, set: { text = $0 }),
                identifier: "dismantled-task-editor", focusRequest: request,
                onEndTaskEditing: {
                    #expect(!finishing, "A task must never publish focus loss while SwiftUI destroys its graph.")
                    ended += 1
                }, session: session)
        }
        let panel = makePanel(size: CGSize(width: 400, height: 200))
        defer { panel.close() }
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let previous = NSTextView(frame: CGRect(x: 0, y: 110, width: 300, height: 40))
        let host = NSHostingView(rootView: AnyView(content(0)))
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 100)
        container.addSubview(previous); container.addSubview(host)
        panel.contentView = container; panel.makeKeyAndOrderFront(nil)
        try await settle(host) { editor(in: host, id: "dismantled-task-editor") != nil }
        let target = try #require(editor(in: host, id: "dismantled-task-editor"))
        let coordinator = try #require(target.delegate as? NotebookTextEditor.Coordinator)
        try #require(panel.makeFirstResponder(previous))
        host.removeFromSuperview()
        host.rootView = AnyView(content(1))
        try await settle(host) { coordinator.lastFocusRequest == 1 }
        try #require(target.window == nil)
        await nextMainTurn()

        // Queue attachment, then remove the actual Representable in the same
        // turn. A manual dismantle with its old hosting root left active is not
        // a teardown: that live root can legitimately submit focus again.
        container.addSubview(host)
        try #require(panel.firstResponder === previous)
        ended = 0
        finishing = true
        host.rootView = AnyView(EmptyView())
        host.layoutSubtreeIfNeeded()
        finishing = false
        try await settle(host) { target.window == nil && target.delegate == nil }
        await nextMainTurn()
        #expect(ended == 1)
        #expect(panel.firstResponder === previous)
        let receiver = try #require(panel.firstResponder as? NSTextView)
        receiver.insertText("manual", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(previous.string == "manual")
        #expect(text.isEmpty)

        // The Session deliberately retains the native editor. A real new
        // Representable mount with a positive request still needs its focus.
        host.rootView = AnyView(content(1))
        try await settle(host) {
            guard let resumed = editor(in: host, id: "dismantled-task-editor") else { return false }
            return resumed.window === panel && panel.firstResponder === resumed
        }
        let resumed = try #require(editor(in: host, id: "dismantled-task-editor"))
        #expect(resumed === target)
        resumed.insertText("new", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(text == "new")
        #expect(previous.string == "manual")
    }

    @Test(arguments: [false, true])
    func removingTaskLibraryWhileFocusedFinishesOnlyTheOutgoingDraft(clearExisting: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        let host = NSHostingView(rootView: AnyView(NotebookLibraryView(notebook: notebook, kind: .tasks,
            navigation: navigation).environment(\.accessibilityEnabled, true)))
        let panel = makePanel(size: CGSize(width: 740, height: 420))
        defer { panel.close() }
        panel.contentView = host
        panel.makeKeyAndOrderFront(nil)
        try await settle(host) { accessibilityNode(host, identifier: "tasks-add") != nil }
        _ = performPress(try #require(accessibilityNode(host, identifier: "tasks-add")))
        try await settle(host) {
            guard let id = notebook.taskDrafts.first?.id else { return false }
            return (panel.firstResponder as? NSTextView)?.accessibilityIdentifier() == "task-board-editor-" + id.uuidString
        }
        let editor = try #require(panel.firstResponder as? NotebookTextEditor.TextView)
        let id = try #require(notebook.taskDrafts.first?.id)
        if clearExisting {
            editor.insertText("切板后保留", replacementRange: NSRange(location: 0, length: 0))
            try #require(notebook.taskRecords.first?.body == "切板后保留")
            editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
            editor.deleteBackward(nil)
            try #require(notebook.taskDrafts.first?.id == id)
        }
        host.rootView = AnyView(EmptyView())
        try await settle(host) { editor.delegate == nil && notebook.taskDrafts.isEmpty }
        #expect(!notebook.taskRecovery.canUndo)
        #expect(notebook.record(id)?.body == (clearExisting ? "切板后保留" : nil))
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.taskRecords.map(\.body) == (clearExisting ? ["切板后保留"] : []))
    }

    private func sendKey(_ key: String, code: UInt16, to panel: NSWindow) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            panel.sendEvent(event)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func addingFromANonKeyToolPanelTransfersKeyboardToTheNewTask(fullscreen: Bool, switchBack: Bool) async throws {
        let application = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("task-add-key-window-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let originalID = try #require(notebook.appendTaskBlock(body: "existing task stays unchanged"))
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let bounds = CGRect(origin: origin, size: CGSize(width: 320, height: 240))
        let panel: NSPanel
        if fullscreen {
            let tools = ToolPanel(contentRect: bounds,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            tools.permitInteraction = { true }
            panel = tools
        } else {
            panel = EdgePanel(contentRect: bounds,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        }
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .environment(\.accessibilityEnabled, true))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: bounds.size)
        panel.contentView = host
        panel.orderFront(nil)

        // A normal add-button action does not first click the text editor.
        // Use another real key window so a local firstResponder assignment in
        // the sidebar cannot be mistaken for ownership of the next keystroke.
        let other = makePanel(size: CGSize(width: 400, height: 200))
        defer { other.close() }
        let previous = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        previous.string = "other window stays unchanged"
        other.contentView = previous
        other.makeKeyAndOrderFront(nil)
        try #require(other.makeFirstResponder(previous))
        try await settle(host) { accessibilityNode(host, identifier: "task-board-add") != nil }
        try #require(application.keyWindow === other && !panel.isKeyWindow)
        if fullscreen { try #require(!panel.canBecomeKey) }
        let add = try #require(accessibilityNode(host, identifier: "task-board-add"))
        if let tools = panel as? ToolPanel, !switchBack {
            tools.permitInteraction = { false }
            try #require(performPress(add))
            await nextMainTurn()
            #expect(notebook.visibleTaskRecords.count == 1)
            #expect(application.keyWindow === other)
            tools.permitInteraction = { true }
        }
        try #require(performPress(add))
        try await settle(host) { notebook.visibleTaskRecords.count == 2 }
        if switchBack {
            other.makeKeyAndOrderFront(nil)
            try #require(other.makeFirstResponder(previous))
            previous.setSelectedRange(NSRange(location: previous.string.utf16.count, length: 0))
        }
        let id = try #require(notebook.taskDrafts.first { $0.id != originalID }?.id)
        let identifier = "task-board-editor-" + id.uuidString
        try await settle(host) {
            guard let row = editor(in: host, id: identifier) else { return false }
            return row.window === panel && !row.visibleRect.isEmpty
        }
        // Send the first key to the actual recipient as soon as the row is visible.
        // A later handoff cannot repair a character already written to another window.
        let active = try #require(application.keyWindow)
        try #require(active === panel || active === other)
        try sendKey("1", code: 18, to: active)
        await nextMainTurn()
        await nextMainTurn()
        if switchBack {
            #expect(application.keyWindow === other)
            #expect(other.firstResponder === previous)
            #expect(previous.string == "other window stays unchanged1")
            #expect(notebook.record(id)?.body != "1")
        } else {
            #expect(application.keyWindow === panel)
            #expect((panel.firstResponder as? NSTextView)?.accessibilityIdentifier() == identifier)
            #expect(previous.string == "other window stays unchanged")
            #expect(notebook.record(id)?.body == "1")
        }
        #expect(notebook.record(originalID)?.body == "existing task stays unchanged")
        try #require(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        if !switchBack { #expect(reopened.record(id)?.body == "1") }
        #expect(reopened.record(originalID)?.body == "existing task stays unchanged")
    }

    private func makePanel(size: CGSize) -> NSPanel {
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
        let panel = TaskFocusPanel(contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        return panel
    }

    private func editor(in view: NSView, id: String) -> NotebookTextEditor.TextView? {
        presentedControl(NotebookTextEditor.TextView.self, in: view, id: id)
    }

    private func presentedControl<T: NSView>(_ type: T.Type, in view: NSView, id: String) -> T? {
        // SwiftUI can keep a filtered row's native view hidden in its cache.
        // Only mounted, visible controls belong to the current filter.
        guard view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return nil }
        if let control = view as? T, control.accessibilityIdentifier() == id { return control }
        for child in view.subviews {
            if let control = presentedControl(type, in: child, id: id) { return control }
        }
        return nil
    }

    private func wait(_ host: NSView, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        repeat {
            host.layoutSubtreeIfNeeded()
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < deadline
        return condition()
    }
    private func settle(_ host: NSView, sourceLocation: SourceLocation = #_sourceLocation,
                        _ condition: () -> Bool) async throws {
        let satisfied = await wait(host, condition)
        if !satisfied {
            print("TASK_FOCUS_TIMEOUT \(sourceLocation) responder=\(String(describing: host.window?.firstResponder))")
            var views = [host]
            while let view = views.popLast() {
                views.append(contentsOf: view.subviews)
                if view is NSTextView || view is NativeActionButton.Button {
                    print("TASK_FOCUS_VIEW id=\(view.accessibilityIdentifier()) hidden=\(view.isHiddenOrHasHiddenAncestor) window=\(String(describing: view.window?.windowNumber))")
                }
            }
        }
        try #require(satisfied, sourceLocation: sourceLocation)
    }
    private func nextMainTurn() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }

    private func accessibilityNode(_ host: NSView, identifier: String) -> NSObject? {
        var pending: [NSObject] = [host]
        if let window = host.window { pending.append(window) }
        var seen = Set<ObjectIdentifier>()
        while let item = pending.popLast(), seen.count < 2400 {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item is NSApplication { continue }
            let nativeID = objectValue(item, "accessibilityIdentifier") as? String
                ?? legacyValue(item, "AXIdentifier") as? String
            if nativeID == identifier { return item }
            if let view = item as? NSView { pending.append(contentsOf: view.subviews) }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                                      ("accessibilityVisibleChildren", "AXVisibleChildren"),
                                      ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                let values = objectValue(item, name) as? [NSObject] ?? legacyValue(item, attribute) as? [NSObject] ?? []
                pending.append(contentsOf: values)
            }
        }
        return nil
    }
    private func objectValue(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }
    private func legacyValue(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: name)?.takeUnretainedValue()
    }
    private func performPress(_ object: NSObject) -> Bool {
        if let accessible = object as? any NSAccessibilityProtocol { return accessible.accessibilityPerformPress() }
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }
}

@MainActor private final class TaskFocusPanel: NSPanel {
    var blockTaskFocus = false
    var blocked = 0
    weak var refuseOnce: NSResponder?
    var afterRefusal: (() -> Void)?
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if blockTaskFocus, responder is NotebookTextEditor.TextView {
            blocked += 1
            return false
        }
        if let responder, responder === refuseOnce {
            refuseOnce = nil
            afterRefusal?()
            return false
        }
        return super.makeFirstResponder(responder)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
