import AppKit
import ScreenCaptureKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI

/// Generated records, production views, AX filter/disclosure actions and native
/// wheel input. Page replacement exercises actual teardown/remount; it does not
/// claim a click on the full application's navigation sidebar.
@MainActor @Suite(.serialized)
struct TaskPresentationContinuityTests {
    @Test(arguments: [CGFloat(180), CGFloat(280)])
    func submittingFromTheComposerRevealsTheNewTaskButKeepsTypingInTheComposer(width: CGFloat) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let rows = (1...50).map { SidebarNotebook.Record(body: "进度 \($0)", kind: .task) }
        try #require(notebook.edit { $0.records = rows })
        let session = TaskBoardSession()
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook, session: session)
            .frame(width: width, height: 210).environment(\.accessibilityEnabled, true))
        let window = makeWindow(size: CGSize(width: width, height: 210), title: "连续添加待办")
        defer { window.close() }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        let field = try await composer(in: host)
        let scroll = try #require(outerScroll(in: host))
        try await scrollDown(scroll, in: window)
        try await until(host, "list scrolls") { scroll.contentView.bounds.minY > 300 }
        try #require(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("校对附图", replacementRange: editor.selectedRange())
        try await until(host, "draft enters the board session") { session.draft == "校对附图" }
        let action = try #require(node("task-board-add", in: host))
        try #require(press(action))
        try await until(host, "one submission") { notebook.currentTasks.count == 51 && session.draft.isEmpty }
        let created = try #require(notebook.currentTasks.first { $0.body == "校对附图" })
        try await until(host, "submitted task visible without reselecting") {
            self.visibleTaskIDs(in: host, scroll: scroll).contains(created.id)
        }
        #expect(window.firstResponder === editor)
        #expect(editor.string.isEmpty)
        editor.insertText("下一条", replacementRange: editor.selectedRange())
        try await until(host, "next draft stays in composer") { session.draft == "下一条" }
        #expect(notebook.record(created.id)?.body == "校对附图")
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.record(created.id)?.body == "校对附图")
        #expect(reopened.currentTasks.count == 51)
    }

    @Test(arguments: [false, true])
    func theComposerNeverAddsAProvisionalReadingOrLosesItsFirstConfirmedCharacters(prefix: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let session = TaskBoardSession()
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook, session: session)
            .frame(width: 200, height: 185).environment(\.accessibilityEnabled, true))
        let window = makeWindow(size: CGSize(width: 200, height: 185), title: "待办输入")
        defer { window.close() }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        let field = try await composer(in: host)
        try #require(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        let initial = prefix ? "提交" : ""
        if prefix {
            editor.insertText(initial, replacementRange: editor.selectedRange())
            try await until(host, "confirmed prefix") { session.draft == initial }
        }
        editor.setMarkedText("bao'gao", selectedRange: NSRange(location: 7, length: 0),
                             replacementRange: editor.selectedRange())
        try #require(editor.hasMarkedText())
        try await Task.sleep(for: .milliseconds(60))
        _ = press(try #require(node("task-board-add", in: host)))
        try await Task.sleep(for: .milliseconds(100))
        #expect(notebook.currentTasks.isEmpty && notebook.taskDrafts.isEmpty)
        #expect(session.draft == initial)
        try #require(editor.hasMarkedText() && field.currentEditor() === editor)
        editor.insertText("报告", replacementRange: editor.markedRange())
        try await until(host, "committed text") { session.draft == initial + "报告" }
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try #require(window.firstResponder === editor && editor.string.isEmpty)
        // No run loop or layout pass between the first submission and next key.
        editor.insertText("再", replacementRange: editor.selectedRange())
        try await until(host, "enter submits exactly once") { notebook.currentTasks.count == 1 && session.draft == "再" }
        #expect(notebook.currentTasks.first?.body == initial + "报告")
        #expect(window.firstResponder === editor && editor.string == "再")
        #expect(await notebook.finishSaving())
        let reopened = SidebarNotebook(directory: directory)
        #expect(reopened.currentTasks.map { $0.body } == [initial + "报告"])
    }

    private func composer(in host: NSView) async throws -> NSTextField {
        func field() -> NSTextField? {
            presentedViews(in: host).compactMap { $0 as? NSTextField }.first {
                $0.isEditable && $0.placeholderString == "添加待办" && $0.accessibilityIdentifier() == "task-board-draft"
            }
        }
        try await until(host, "composer and list mount") {
            self.node("task-board-add", in: host) != nil && self.outerScroll(in: host) != nil && field() != nil
        }
        return try #require(field())
    }

    @Test func aCompactBoardStillShowsOneCompleteTask() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: "交材料"))
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .frame(width: 240, height: 68).environment(\.accessibilityEnabled, true))
        let window = makeWindow(size: CGSize(width: 240, height: 68), title: "紧凑待办")
        defer { window.close() }
        window.contentView = host
        window.orderFront(nil)
        try await until(host, "task and add button are both visible") {
            self.taskEditor(id, in: host) != nil && self.node("task-board-add", in: host) != nil
        }
        let outer = try #require(outerScroll(in: host))
        #expect(outer.contentView.bounds.height >= 28)
        #expect(visibleTaskIDs(in: host, scroll: outer) == [id])
    }

    @Test func recentTaskEditsUndoIndependentlyAfterSwitchingBoards() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let a = try #require(notebook.appendTaskBlock(body: "校对"))
        let b = try #require(notebook.appendTaskBlock(body: "提交"))
        let session = TaskBoardSession()
        func board() -> AnyView {
            AnyView(TaskBoardCard(notebook: notebook, session: session)
                .frame(width: 280, height: 260).environment(\.accessibilityEnabled, true))
        }
        let host = NSHostingView(rootView: board())
        let window = makeWindow(size: CGSize(width: 280, height: 260), title: "切换后继续编辑")
        defer { window.close() }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        try await until(host, "both task rows mount") {
            self.taskEditor(a, in: host) != nil && self.taskEditor(b, in: host) != nil
        }
        let first = try #require(taskEditor(a, in: host))
        let second = try #require(taskEditor(b, in: host))
        for editor in [first, second] {
            try #require(window.makeFirstResponder(editor))
            editor.insertText("论文", replacementRange: NSRange(location: 2, length: 0))
        }
        try #require(window.makeFirstResponder(nil))
        host.rootView = AnyView(Color.clear.frame(width: 280, height: 260))
        try await until(host, "both task rows detach") { first.delegate == nil && second.delegate == nil }
        host.rootView = board()
        try await until(host, "both recent editors return") {
            self.taskEditor(a, in: host) === first && self.taskEditor(b, in: host) === second
        }
        try #require(window.makeFirstResponder(first))
        first.undo(nil)
        #expect(notebook.record(a)?.body == "校对")
        #expect(notebook.record(b)?.body == "提交论文")
        try #require(window.makeFirstResponder(second))
        second.undo(nil)
        #expect(notebook.record(b)?.body == "提交")
        try #require(window.makeFirstResponder(first))
        first.redo(nil)
        #expect(notebook.record(a)?.body == "校对论文")
        #expect(notebook.record(b)?.body == "提交")
        #expect(await notebook.finishSaving())
    }

    @Test(arguments: [CGFloat(150), CGFloat(240), CGFloat(280)], [
        "第一行\n第二行\n第三行\n第四行\n第五行\n第六行\n第七行\n第八行",
        "检查中文材料和 emoji 👩🏽‍💻，以及 mixed English words 在狭窄宽度的换行是否自然。再检查末尾。\n\n"
    ])
    func compactTaskInitialViewportEndsOnACompleteNativeLine(width: CGFloat, body: String) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let id = try #require(notebook.appendTaskBlock(body: body))
        let height: CGFloat = width == 240 ? 124 : 220
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .frame(width: width, height: height).environment(\.accessibilityEnabled, true))
        let window = makeWindow(size: CGSize(width: width, height: height), title: "待办完整行")
        defer { window.close() }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        try await until(host, "native task editor has its final width and layout") {
            guard let editor = self.taskEditor(id, in: host),
                  let scroll = editor.enclosingScrollView else { return false }
            return scroll.contentSize.width > 0 && scroll.contentSize.height > 28
        }
        let editor = try #require(taskEditor(id, in: host))
        let scroll = try #require(editor.enclosingScrollView)
        let manager = try #require(editor.layoutManager)
        let container = try #require(editor.textContainer)
        manager.ensureLayout(for: container)
        let viewport = scroll.documentVisibleRect
        let list = try #require(outerScroll(in: host))
        let oneLine = SidebarNotebook.taskRowLayout(body, width: scroll.contentSize.width, isSidebar: true,
            availableHeight: 28)
        let first = manager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        #expect(oneLine.overflows && abs(oneLine.height - first.maxY - editor.textContainerInset.height) <= 1)
        let expected = SidebarNotebook.taskRowLayout(body, width: scroll.contentSize.width, isSidebar: true,
            availableHeight: list.contentSize.height - 14)
        #expect(editor.font?.pointSize == 14, "Use the same body type as the notebook, including the narrow board")
        #expect(scroll.visibleRect.height >= scroll.bounds.height - 1, "The outer list must not cut off a line")
        #expect(abs(viewport.height - expected.height) <= 1)
        #expect(viewport.height <= 80)
        #expect(viewport.minY < 1, "A newly mounted editor starts at the beginning")
        var complete = 0
        var clipped = 0
        var beyond = 0
        var firstHiddenTop: CGFloat?
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { rect, _, _, _, _ in
            let line = rect.offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y)
            if line.maxY <= viewport.maxY + 0.5 { complete += 1 }
            else if line.minY < viewport.maxY - 0.5 { clipped += 1 }
            else { beyond += 1; firstHiddenTop = firstHiddenTop ?? line.minY }
        }
        #expect(complete >= 2)
        #expect(clipped == 0, "Never show a fragment of the next line in a newly mounted task")
        #expect(expected.overflows == (beyond > 0 || manager.extraLineFragmentRect.maxY +
            editor.textContainerOrigin.y > viewport.maxY + 0.5))
        if let firstHiddenTop {
            // A compact row must not needlessly discard a full line.
            #expect(firstHiddenTop - viewport.maxY < 2)
            #expect(editor.accessibilityHelp() == "还有内容，可在待办内滚动查看")
            #expect(node("task-board-text-overflow-" + id.uuidString, in: host) == nil)
        }
        // Native editing/navigation still accesses the last line. The task is
        // not visually shortened by rewriting or splitting its stored text.
        try #require(window.makeFirstResponder(editor))
        let end = NSRange(location: (body as NSString).length, length: 0)
        editor.setSelectedRange(end)
        editor.scrollRangeToVisible(end)
        #expect(editor.selectedRange() == end)
        #expect(editor.font?.pointSize == 14 && editor.string == body)
        if expected.overflows {
            #expect(scroll.documentVisibleRect.minY > viewport.minY)
        }
        #expect(notebook.record(id)?.body == body)
        #expect(await notebook.finishSaving())
    }

    @Test(arguments: [CGFloat(180), CGFloat(280)], [false, true])
    func wheelOverALongTaskCanReachTheNextRow(width: CGFloat, precise: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        // The newest row appears first. Leave enough rows after the long
        // editor that a stationary pointer has to cross into the outer list.
        for index in 1...8 { _ = try #require(notebook.appendTaskBlock(body: "稍后 \(index)")) }
        let body = (1...10).map { "第 \($0) 行" }.joined(separator: "\n")
        let long = try #require(notebook.appendTaskBlock(body: body))
        _ = try #require(notebook.appendTaskBlock(body: "先读这一条"))
        let host = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .frame(width: width, height: 208).environment(\.accessibilityEnabled, true))
        let window = makeWindow(size: CGSize(width: width, height: 208), title: "长待办滚动")
        defer { window.close() }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        try await until(host, "both scrolling regions are mounted") {
            self.outerScroll(in: host) != nil && self.taskEditor(long, in: host)?.enclosingScrollView != nil
        }
        let editor = try #require(taskEditor(long, in: host))
        let inner = try #require(editor.enclosingScrollView)
        let list = try #require(outerScroll(in: host))
        try #require(window.makeFirstResponder(editor))
        let selection = NSRange(location: 0, length: 1)
        editor.setSelectedRange(selection)
        editor.scrollRangeToVisible(selection)
        try await until(host, "long row overflows the inner viewport") {
            editor.bounds.height > inner.contentSize.height + 20 && inner.documentVisibleRect.minY < 1
        }
        let clip = inner.contentView
        let point = clip.convert(CGPoint(x: clip.bounds.midX, y: clip.bounds.midY), to: nil)
        let screen = window.convertPoint(toScreen: point)
        let start = list.documentVisibleRect.minY
        let phases: [Int64] = precise ? [1, 2, 4] : [0]
        var readEnd = false
        for _ in 0..<18 {
            let hit = try #require(host.hitTest(host.superview?.convert(point, from: nil) ?? point))
            if !readEnd { try #require(hit === inner || hit.isDescendant(of: inner)) }
            for phase in phases {
                let cg = try #require(CGEvent(scrollWheelEvent2Source: nil,
                    units: precise ? .pixel : .line, wheelCount: 1,
                    wheel1: phase == 4 ? 0 : (precise ? -22 : -2), wheel2: 0, wheel3: 0))
                if precise {
                    cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                }
                cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.y)
                hit.scrollWheel(with: try #require(NSEvent(cgEvent: cg)))
                try await Task.sleep(for: .milliseconds(20))
                if inner.documentVisibleRect.maxY >= editor.bounds.maxY - 1 { readEnd = true }
            }
            if list.documentVisibleRect.minY > start + 4 { break }
        }
        #expect(readEnd, "The task body must reach its last line before scrolling away")
        #expect(list.documentVisibleRect.minY > start + 4, "The next gesture must reach the outer list")
        #expect(editor.selectedRange() == selection)
        #expect(notebook.record(long)?.body == body)
    }

    @Test func sidebarRestoresItsOwnCompletedRowAndNativeUndoAfterSwitchingBoards() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let records = (1...30).map { SidebarNotebook.Record(body: "已完成 \($0)", kind: .task,
            isCompleted: true, completedAt: Date()) }
        try #require(notebook.edit { $0.records = records })
        let session = TaskBoardSession()
        func board() -> AnyView {
            AnyView(TaskBoardCard(notebook: notebook, session: session)
                .frame(width: 280, height: 260).environment(\.accessibilityEnabled, true))
        }
        let host = NSHostingView(rootView: board())
        let window = makeWindow(size: CGSize(width: 280, height: 260), title: "待办切换")
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await until(host, "completed disclosure mounts") {
            self.completedDisclosure(count: records.count, in: host) != nil
        }
        _ = press(try #require(completedDisclosure(count: records.count, in: host)))
        try await until(host, "completed tasks expand") {
            (self.outerScroll(in: host)?.documentView?.bounds.height ?? 0) > 800
        }
        let scroll = try #require(outerScroll(in: host))
        try await scrollDown(scroll, in: window)
        try await until(host, "a middle row is visible") { scroll.contentView.bounds.minY > 300 }
        let visible = visibleTaskIDs(in: host, scroll: scroll)
        let rows = records.filter { visible.contains($0.id) }
        try #require(rows.count >= 3)
        let row = rows[rows.count / 2]
        let editor = try #require(taskEditor(row.id, in: host))
        try #require(window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        editor.insertText("改", replacementRange: editor.selectedRange())
        let position = editor.selectedRange()
        try await until(host, "edit is accepted") { notebook.record(row.id)?.body.contains("改") == true }
        try #require(window.makeFirstResponder(nil))
        host.rootView = AnyView(Color.clear.frame(width: 280, height: 260))
        try await until(host, "task editor is detached") {
            editor.delegate == nil && session.showsCompleted && session.scrollID != nil
        }
        let anchor = try #require(session.scrollID)
        host.rootView = board()
        try await until(host, "returning shows row \(row.id) from saved anchor \(anchor)") {
            guard let restored = self.outerScroll(in: host) else { return false }
            return self.visibleTaskIDs(in: host, scroll: restored).contains(row.id)
        }
        let returned = try #require(taskEditor(row.id, in: host))
        #expect(returned === editor && returned.selectedRange() == position)
        #expect(session.editor(for: row.id) !== TaskBoardSession().editor(for: row.id))
        try #require(window.makeFirstResponder(returned))
        returned.undo(nil)
        try await until(host, "the same native undo restores the original text") {
            notebook.record(row.id)?.body == row.body
        }
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).record(row.id)?.body == row.body)
    }

    @Test(arguments: ["keep", "　keep  "])
    func libraryKeepsOneListAcrossDatesAndTheCompletionBoundary(term: String) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let first = SidebarNotebook.Record(body: "latest", kind: .task, localDayKey: "2026-12-10")
        let second = SidebarNotebook.Record(body: "keep next", kind: .task, localDayKey: "2026-12-10")
        let prior = SidebarNotebook.Record(body: "keep older", kind: .task, localDayKey: "2026-12-09")
        let done = SidebarNotebook.Record(body: "keep finished", kind: .task, isCompleted: true,
            completedAt: Date(), localDayKey: "2026-12-09")
        try #require(notebook.edit { $0.records = [done, prior, second, first] })
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        func library() -> AnyView {
            AnyView(NotebookLibraryView(notebook: notebook, kind: .tasks, navigation: navigation)
                .frame(width: 620, height: 420).environment(\.accessibilityEnabled, true))
        }
        let host = NSHostingView(rootView: library())
        let window = makeWindow(size: CGSize(width: 620, height: 420), title: "Nearpane · 连续待办")
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func rowCenter(_ row: SidebarNotebook.Record) -> CGFloat? {
            guard let paper = taskEditor(row.id, in: host)?.enclosingScrollView else { return nil }
            return paper.convert(paper.bounds, to: nil).midY
        }
        try await until(host, "mixed task rows are mounted") {
            self.taskIDs(in: host) == Set([first.id, second.id, prior.id, done.id])
        }
        let y1 = try #require(rowCenter(first)), y2 = try #require(rowCenter(second))
        let y3 = try #require(rowCenter(prior)), y4 = try #require(rowCenter(done))
        let adjacentPitch = y1 - y2
        #expect(adjacentPitch > 0)
        #expect(abs((y2 - y3) - adjacentPitch) < 2)
        #expect(abs((y3 - y4) - adjacentPitch) < 2)
        #expect(taskEditor(second.id, in: host)?.accessibilityHelp() == second.localDayKey)
        host.rootView = AnyView(Color.clear.frame(width: 620, height: 420))
        try await until(host, "task library unmounts") { self.taskIDs(in: host).isEmpty }
        navigation.rememberNotebookBookmark(.init(query: term, selectedDate: nil, targetBlockID: nil,
            handledLinkRevision: nil), for: .tasksArchive)
        host.rootView = library()
        try await until(host, "searching makes the second task the first visible result") {
            self.taskIDs(in: host) == Set([second.id, prior.id, done.id])
        }
        let firstMatch = try #require(rowCenter(second))
        #expect(abs(firstMatch - y1) < 2)
        let previousDay = try #require(rowCenter(prior))
        #expect(abs((firstMatch - previousDay) - adjacentPitch) < 2)
        #expect(taskEditor(prior.id, in: host)?.accessibilityHelp() == prior.localDayKey)
        #expect(notebook.completedTasks.map(\.id) == [done.id])
        #expect(notebook.currentTasks.map(\.id) == [first.id, second.id, prior.id])
        #expect(await notebook.finishSaving())
    }

    @Test func taskSearchNavigatesInsideLongTextWithoutMovingTheCaret() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let body = "ＡＢＣ 📝\n" + String(repeating: "长待办正文\n", count: 52) + "abc"
        let row = SidebarNotebook.Record(body: body, kind: .task)
        try #require(notebook.edit { $0.records = [row] })
        let host = NSHostingView(rootView: NotebookLibraryView(notebook: notebook, kind: .tasks)
            .frame(width: 510, height: 460).environment(\.accessibilityEnabled, true))
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 510, height: 460)
        let window = makeWindow(size: host.frame.size, title: "待办段内检索")
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await until(host, "long task") { self.taskEditor(row.id, in: host) != nil }
        let paper = try #require(taskEditor(row.id, in: host))
        let caret = NSRange(location: 1, length: 0)
        paper.setSelectedRange(caret)
        let field = try #require(presentedViews(in: host).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityIdentifier() == "tasks-search" })
        try #require(window.makeFirstResponder(field))
        let input = try #require(field.currentEditor() as? NSTextView)
        input.insertText("  abc ", replacementRange: NSRange(location: 0, length: 0))
        func highlighted(_ offset: Int) -> Bool {
            paper.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: offset, effectiveRange: nil) != nil
        }
        try await until(host, "both full-width and ASCII hits") {
            highlighted(0) && highlighted(body.utf16.count - 1) && self.node("tasks-search-next", in: host) != nil
        }
        let scroll = try #require(outerScroll(in: host))
        let next = try #require(node("tasks-search-next", in: host))
        try #require(press(next))
        try await until(host, "last occurrence is visible") {
            scroll.documentVisibleRect.maxY >= paper.convert(paper.bounds, to: scroll.documentView).maxY - 15
        }
        #expect(scroll.contentView.bounds.minY > 300)
        #expect(paper.selectedRange() == caret)
        #expect(window.firstResponder === input)
        let previous = try #require(node("tasks-search-previous", in: host))
        try #require(press(previous))
        try await until(host, "first occurrence is visible") { scroll.contentView.bounds.minY < 48 }
        let clear = try #require(node("tasks-search-clear", in: host))
        try #require(press(clear))
        try await until(host, "clear removes temporary highlights") {
            guard field.stringValue.isEmpty, let active = self.taskEditor(row.id, in: host),
                  let layout = active.layoutManager, active.string == body else { return false }
            return !highlighted(0) && !highlighted(body.utf16.count - 1) &&
                layout.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil) == nil &&
                layout.temporaryAttribute(.backgroundColor, atCharacterIndex: body.utf16.count - 1, effectiveRange: nil) == nil
        }
        #expect(paper.string == body)
        #expect(notebook.record(row.id)?.body == body)
    }

    @Test func aSingleLongTaskRestoresItsReadingLineButDoesNotReuseAnOffsetAfterAnEdit() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let task = SidebarNotebook.Record(body: (1...96).map { "待核对的第 \($0) 行" }.joined(separator: "\n"), kind: .task)
        try #require(notebook.edit { $0.records = [task] })
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        func library() -> AnyView {
            AnyView(NotebookLibraryView(notebook: notebook, kind: .tasks, navigation: navigation)
                .frame(width: 510, height: 460).environment(\.accessibilityEnabled, true))
        }
        let host = NSHostingView(rootView: library())
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 510, height: 460)
        let window = makeWindow(size: host.frame.size, title: "长待办阅读位置")
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await until(host, "long task mounted") { self.taskEditor(task.id, in: host) != nil }
        let list = try #require(outerScroll(in: host))
        try await scrollDown(list, in: window)
        try await until(host, "middle of the same row") { list.contentView.bounds.minY > 300 }
        let y = list.contentView.bounds.minY
        for changed in [false, true] {
            navigation.showModuleContent(BuiltinCatalog.memo)
            host.rootView = AnyView(Color.clear.frame(width: 510, height: 460))
            try await until(host, "bookmark inside a single task") {
                self.taskIDs(in: host).isEmpty && navigation.notebookBookmark(for: .tasksArchive)?.taskScrollID == task.id
            }
            let anchor = try #require(navigation.notebookBookmark(for: .tasksArchive)?.taskViewport)
            #expect(abs(anchor.y - y) <= 2)
            if changed {
                try #require(notebook.edit { $0.records[0].body = "更新后的正文\n" + task.body })
            }
            navigation.showModuleContent(BuiltinCatalog.tasks)
            host.rootView = library()
            func atReadingPosition() -> Bool {
                guard let scroll = self.outerScroll(in: host), let editor = self.taskEditor(task.id, in: host),
                      (scroll.documentView?.bounds.height ?? 0) > y + 300 else { return false }
                return editor.string == notebook.record(task.id)?.body &&
                    abs(scroll.contentView.bounds.minY - (changed ? 0 : y)) <= 2
            }
            try await until(host, "return to the correct reading position") { atReadingPosition() }
            // A new view can briefly be at zero before SwiftUI applies its
            // scroll command. Check through the following layout passes.
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
                #expect(atReadingPosition())
            }
        }
    }

    @Test func leavingBeforeTaskSearchCompletesDoesNotRestoreAnUnrelatedListRow() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        // Every result also belongs to the initial list. A stale bookmark is
        // still a valid ID and can incorrectly win over the new first match.
        let rows = (1...60).map { SidebarNotebook.Record(body: "待核对 \($0)", kind: .task) }
        try #require(notebook.edit { $0.records = rows })
        let first = try #require(notebook.currentTasks.first)
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        func library() -> AnyView {
            AnyView(NotebookLibraryView(notebook: notebook, kind: .tasks, navigation: navigation)
                .frame(width: 800, height: 520).environment(\.accessibilityEnabled, true))
        }
        let host = NSHostingView(rootView: library())
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 520)
        let window = makeWindow(size: host.frame.size, title: "中断待办搜索")
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await until(host, "initial list mounted") { self.taskEditor(first.id, in: host) != nil }
        let list = try #require(outerScroll(in: host))
        try await scrollDown(list, in: window)
        try await until(host, "outside first page") {
            let visible = self.visibleTaskIDs(in: host, scroll: list)
            return list.contentView.bounds.minY > 300 && !visible.isEmpty && !visible.contains(first.id)
        }
        let savedY = list.contentView.bounds.minY
        let search = try #require(presentedViews(in: host).compactMap { $0 as? NSTextField }
            .first { $0.accessibilityIdentifier() == "tasks-search" })
        try #require(window.makeFirstResponder(search))
        let input = try #require(search.currentEditor() as? NSTextView)
        input.insertText("核对", replacementRange: NSRange(location: 0, length: 0))
        navigation.showModuleContent(BuiltinCatalog.memo)
        host.rootView = AnyView(Color.clear.frame(width: 800, height: 520))
        try await until(host, "leave with a pending query") {
            self.taskIDs(in: host).isEmpty && navigation.notebookBookmark(for: .tasksArchive)?.query == "核对"
        }
        let bookmark = try #require(navigation.notebookBookmark(for: .tasksArchive))
        #expect(bookmark.taskScrollID == nil)
        #expect(bookmark.unfilteredTaskID != nil)
        navigation.showModuleContent(BuiltinCatalog.tasks)
        host.rootView = library()
        try await until(host, "the interrupted search opens at its first hit") {
            guard let current = self.outerScroll(in: host) else { return false }
            return self.node("tasks-search-next", in: host) != nil &&
                self.visibleTaskIDs(in: host, scroll: current).contains(first.id)
        }
        let clear = try #require(node("tasks-search-clear", in: host))
        try #require(press(clear))
        try await until(host, "clearing the search restores the original list offset") {
            guard let current = self.outerScroll(in: host) else { return false }
            return abs(current.contentView.bounds.minY - savedY) <= 2
        }
        #expect(await notebook.finishSaving())
    }

    @Test func taskSearchKeepsSeparateListAndResultsPositionsAcrossNavigation() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        let rows = (1...80).map { SidebarNotebook.Record(body: ($0.isMultiple(of: 2) ? "整理资料 " : "会议 ") + String($0), kind: .task) }
        try #require(notebook.edit { $0.records = rows })
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        func library() -> AnyView {
            AnyView(NotebookLibraryView(notebook: notebook, kind: .tasks, navigation: navigation)
                .frame(width: 800, height: 520).environment(\.accessibilityEnabled, true))
        }
        let host = NSHostingView(rootView: library())
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 520)
        let window = makeWindow(size: host.frame.size, title: "合成待办搜索")
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        func field() -> NSTextField? {
            presentedViews(in: host).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "tasks-search" }
        }
        func browse() async throws -> Set<UUID> {
            let scroll = try #require(outerScroll(in: host))
            try await scrollDown(scroll, in: window)
            try await until(host, "list moves beyond its first page") {
                scroll.contentView.bounds.minY > 300 && !self.visibleTaskIDs(in: host, scroll: scroll).isEmpty
            }
            return visibleTaskIDs(in: host, scroll: scroll)
        }
        func visible() -> Set<UUID> {
            guard let scroll = outerScroll(in: host) else { return [] }
            return visibleTaskIDs(in: host, scroll: scroll)
        }
        try await until(host, "loaded all tasks") { field() != nil && !visible().isEmpty }
        let unfiltered = try await browse()
        let unfilteredY = try #require(outerScroll(in: host)).contentView.bounds.minY
        let search = try #require(field())
        try #require(window.makeFirstResponder(search))
        let input = try #require(search.currentEditor() as? NSTextView)
        input.insertText("资料", replacementRange: NSRange(location: 0, length: 0))
        let first = try #require(notebook.currentTasks.first { $0.body.contains("资料") })
        try await until(host, "new query starts at its first result") {
            let current = visible()
            return current.contains(first.id) && current.allSatisfy { notebook.record($0)?.body.contains("资料") == true }
        }
        #expect(window.firstResponder === input)
        let filtered = try await browse()
        let filteredY = try #require(outerScroll(in: host)).contentView.bounds.minY
        navigation.showModuleContent(BuiltinCatalog.memo)
        host.rootView = AnyView(Color.clear.frame(width: 800, height: 520))
        try await until(host, "query is bookmarked") {
            self.taskIDs(in: host).isEmpty && navigation.notebookBookmark(for: .tasksArchive)?.query == "资料"
        }
        let bookmark = try #require(navigation.notebookBookmark(for: .tasksArchive))
        let savedMatch = try #require(bookmark.taskScrollID)
        let resultPosition = try #require(bookmark.taskViewport)
        let listPosition = try #require(bookmark.unfilteredViewport)
        #expect(abs(resultPosition.y - filteredY) <= 2)
        #expect(abs(listPosition.y - unfilteredY) <= 2)
        let savedList = try #require(bookmark.unfilteredTaskID)
        #expect(filtered.contains(savedMatch))
        #expect(unfiltered.contains(savedList))
        navigation.showModuleContent(BuiltinCatalog.tasks)
        host.rootView = library()
        try await until(host, "return to the previously scrolled results") {
            guard let list = self.outerScroll(in: host) else { return false }
            return field()?.stringValue == "资料" && !filtered.isDisjoint(with: visible())
                && abs(list.contentView.bounds.minY - filteredY) <= 2
        }
        let clear = try #require(node("tasks-search-clear", in: host))
        #expect(press(clear))
        try await until(host, "clear returns to the pre-search list") {
            guard let list = self.outerScroll(in: host) else { return false }
            return field()?.stringValue == "" && !unfiltered.isDisjoint(with: visible())
                && abs(list.contentView.bounds.minY - unfilteredY) <= 2
        }
        #expect(notebook.currentTasks.count == 80)
    }

    @Test func taskLibraryReturnsToItsFilterAndViewportAndEachSurfaceFitsItsPurpose() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("task-presentation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notebook = SidebarNotebook(directory: directory)
        // Use enough rows to test viewport restoration even without date headings.
        let completed = (1...26).map { SidebarNotebook.Record(body: String(format: "已完成资料 %02d", $0),
            kind: .task, isCompleted: true, completedAt: Date()) }
        let pending = (1...3).map { SidebarNotebook.Record(body: String(format: "当前待办 %02d", $0), kind: .task) }
        let long = SidebarNotebook.Record(body: (1...10).map {
            String(format: "长待办第 %02d 行：完整内容保持可读。", $0)
        }.joined(separator: "\n"), kind: .task)
        try #require(notebook.edit { $0.records = completed + pending + [long] })
        let original = notebook.contents
        let completedIDs = Set(completed.map(\.id))
        let pendingIDs = Set((pending + [long]).map(\.id))
        let navigation = SettingsNavigation()
        navigation.page = .tasksArchive
        func library() -> AnyView {
            AnyView(NotebookLibraryView(notebook: notebook, kind: .tasks, navigation: navigation)
                .frame(width: 800, height: 520).environment(\.accessibilityEnabled, true))
        }
        let host = NSHostingView(rootView: library())
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 520)
        let window = makeWindow(size: host.frame.size, title: "Nearpane · 合成待办仓库")
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await until(host, "production task filter appears") { self.filterButton("未完成", in: host) != nil }

        _ = press(try #require(filterButton("未完成", in: host)))
        try await until(host, "unfinished filter shows exactly the four current records") {
            self.taskIDs(in: host) == pendingIDs
        }
        _ = press(try #require(filterButton("已完成", in: host)))
        try await until(host, "completed records exceed the actual viewport") {
            guard let scroll = self.outerScroll(in: host), let document = scroll.documentView else { return false }
            let ids = self.taskIDs(in: host)
            return !ids.isEmpty && ids.isSubset(of: completedIDs) &&
                document.bounds.height > scroll.contentView.bounds.height + 500
        }
        let firstScroll = try #require(outerScroll(in: host))
        try await scrollDown(firstScroll, in: window)
        try await until(host, "native scrolling leaves the first completed records") {
            firstScroll.contentView.bounds.minY > 250 && !self.visibleTaskIDs(in: host, scroll: firstScroll).isEmpty
        }
        let beforeY = firstScroll.contentView.bounds.minY
        let beforeVisible = visibleTaskIDs(in: host, scroll: firstScroll)
        let rowPitch = try #require(firstScroll.documentView).bounds.height / CGFloat(completed.count)

        navigation.showModuleContent(BuiltinCatalog.memo)
        host.rootView = AnyView(Color.clear.frame(width: 800, height: 520))
        try await until(host, "the task page really leaves and saves its bookmark") {
            self.taskIDs(in: host).isEmpty && navigation.notebookBookmark(for: .tasksArchive) != nil
        }
        let bookmark = try #require(navigation.notebookBookmark(for: .tasksArchive))
        let anchor = try #require(bookmark.taskScrollID)
        #expect(bookmark.taskFilter == "completed")
        let readingPosition = try #require(bookmark.taskViewport)
        #expect(abs(readingPosition.y - beforeY) <= 2)
        #expect(completedIDs.contains(anchor))
        navigation.showModuleContent(BuiltinCatalog.tasks)
        host.rootView = library()
        try await until(host, "returning restores real rows near the prior viewport") {
            guard let scroll = self.outerScroll(in: host) else { return false }
            return scroll.contentView.bounds.minY > 250 &&
                abs(scroll.contentView.bounds.minY - beforeY) <= rowPitch + 1 &&
                !self.visibleTaskIDs(in: host, scroll: scroll).isDisjoint(with: beforeVisible)
        }
        // The restored filter must own the first mounted editors. A transient
        // All list can otherwise reset the position during a later layout.
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
            let current = try #require(outerScroll(in: host))
            #expect(abs(current.contentView.bounds.minY - beforeY) <= 2)
            #expect(self.taskIDs(in: host).isSubset(of: completedIDs))
        }
        let restored = try #require(outerScroll(in: host))
        let afterY = restored.contentView.bounds.minY
        #expect(!taskIDs(in: host).isEmpty && taskIDs(in: host).isSubset(of: completedIDs))
        #expect(!visibleTaskIDs(in: host, scroll: restored).isDisjoint(with: beforeVisible))

        // A real filter action returns to current work. Inspect the NSTextView's
        // text layout and its NSClipView, never confuse AX document height with
        // the actual editor viewport that clipped the former 80 pt row.
        _ = press(try #require(filterButton("未完成", in: host)))
        try await until(host, "unfinished records return after the completed-page round trip") {
            self.taskIDs(in: host) == pendingIDs
        }
        let paper = try #require(taskEditor(long.id, in: host))
        let paperScroll = try #require(paper.enclosingScrollView)
        let container = try #require(paper.textContainer)
        let layout = try #require(paper.layoutManager)
        layout.ensureLayout(for: container)
        let usedHeight = layout.usedRect(for: container).maxY + 2 * paper.textContainerInset.height
        let viewportHeight = paperScroll.contentView.bounds.height
        #expect(paper.string == long.body && paper.string.split(separator: "\n").count == 10)
        #expect(viewportHeight > 80 && usedHeight <= viewportHeight + 1)
        let list = try #require(outerScroll(in: host))
        #expect(list.contentView.convert(list.contentView.bounds, to: nil)
            .contains(paperScroll.convert(paperScroll.bounds, to: nil)))

        let sidebar = NSHostingView(rootView: TaskBoardCard(notebook: notebook)
            .frame(width: 280, height: 420).environment(\.accessibilityEnabled, true))
        sidebar.sizingOptions = []
        sidebar.frame = CGRect(x: 0, y: 0, width: 280, height: 420)
        let boardWindow = makeWindow(size: sidebar.frame.size, title: "Nearpane · 合成待办侧栏")
        boardWindow.contentView = sidebar
        boardWindow.makeKeyAndOrderFront(nil)
        defer { boardWindow.close() }
        try await until(sidebar, "current tasks precede a collapsed completed group") {
            self.taskIDs(in: sidebar) == pendingIDs && self.completedDisclosure(count: completed.count, in: sidebar) != nil
        }
        let sidebarScroll = try #require(outerScroll(in: sidebar))
        #expect(visibleTaskIDs(in: sidebar, scroll: sidebarScroll) == pendingIDs)
        let shortPaper = try #require(taskEditor(long.id, in: sidebar)?.enclosingScrollView)
        #expect(shortPaper.contentView.bounds.height <= 80 && shortPaper.contentView.bounds.height < viewportHeight)
        let overflowIdentifier = "task-board-text-overflow-" + long.id.uuidString
        let longEditor = try #require(taskEditor(long.id, in: sidebar))
        #expect(longEditor.accessibilityHelp() == "还有内容，可在待办内滚动查看")
        #expect(node(overflowIdentifier, in: sidebar) == nil)
        // Saving the synthetic record assigns its local day. Compare with
        // the committed snapshot, not the undated input value.
        let day = try #require(original.records.first { $0.id == long.id }?.localDayKey)
        #expect(paper.accessibilityHelp() == day)
        for id in pendingIDs where id != long.id {
            let editor = try #require(taskEditor(id, in: sidebar))
            #expect(editor.accessibilityHelp() == nil)
            #expect(node("task-board-text-overflow-" + id.uuidString, in: sidebar) == nil)
        }
        #expect(node(overflowIdentifier, in: host) == nil)

        var samples: [[String: Any]] = []
        if let path = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] {
            let output = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            samples.append(try await capture(window, name: "task-library-long-content.png", output: output))
            samples.append(try await capture(boardWindow, name: "task-board-current-and-completed.png", output: output))
        }
        #expect(press(try #require(completedDisclosure(count: completed.count, in: sidebar))))
        try await until(sidebar, "the real completed disclosure makes historical tasks reachable") {
            !self.taskIDs(in: sidebar).isDisjoint(with: completedIDs)
        }
        #expect(press(try #require(completedDisclosure(count: completed.count, in: sidebar))))
        try await until(sidebar, "collapsing history restores the four current editors") {
            self.taskIDs(in: sidebar) == pendingIDs
        }
        #expect(notebook.contents == original)
        #expect(await notebook.finishSaving())
        #expect(SidebarNotebook(directory: directory).contents == original)
        if let path = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] {
            let receipt: [String: Any] = ["status": "PASS_REQUIRES_VISUAL_REVIEW", "syntheticRecords": original.taskRecords.count,
                "completedRecords": 20, "unfinishedRecords": 4, "nativeFilter": bookmark.taskFilter,
                "beforeOffsetY": beforeY, "returnedOffsetY": afterY, "anchor": anchor.uuidString,
                "maximumAnchorAlignmentDifference": rowPitch + 1,
                "longTextUsedHeight": usedHeight, "libraryTextViewportHeight": viewportHeight,
                "sidebarTextViewportHeight": shortPaper.contentView.bounds.height,
                "recordsUnchanged": notebook.contents == original, "samples": samples,
                "scope": "Production task views; AX filter and disclosure actions; native wheel gesture; real page teardown/remount. No full-application navigation click, physical trackpad or long-term workload is claimed."]
            try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: path).appendingPathComponent("task-library-continuity.json"), options: .atomic)
        }
    }

    private func makeWindow(size: CGSize, title: String) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.center()
        return window
    }

    private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    private func presentedViews(in host: NSView) -> [NSView] {
        guard let window = host.window else { return [] }
        // SwiftUI retains hidden native subtrees after a filter or page change.
        // Assert the current presentation without requiring those cached views
        // to be deallocated or detached from the hosting view.
        return views(host).filter { $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
    }
    private func taskEditor(_ id: UUID, in host: NSView) -> NotebookTextEditor.TextView? {
        presentedViews(in: host).compactMap { $0 as? NotebookTextEditor.TextView }
            .first { $0.accessibilityIdentifier() == "task-board-editor-" + id.uuidString }
    }
    private func taskIDs(in host: NSView) -> Set<UUID> {
        Set(presentedViews(in: host).compactMap { ($0 as? NSTextView)?.accessibilityIdentifier() }
            .filter { $0.hasPrefix("task-board-editor-") }.compactMap { UUID(uuidString: String($0.dropFirst(18))) })
    }
    private func outerScroll(in host: NSView) -> NSScrollView? {
        presentedViews(in: host).compactMap { $0 as? NSScrollView }.first { !($0.documentView is NSTextView) }
    }
    private func visibleTaskIDs(in host: NSView, scroll: NSScrollView) -> Set<UUID> {
        let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: nil)
        // Take one snapshot per poll. Rewalking every native subtree for every
        // row competes with the main-actor layout and search being observed.
        let prefix = "task-board-editor-"
        var seen = Set<UUID>()
        return Set(presentedViews(in: host).compactMap { view -> UUID? in
            guard let editor = view as? NotebookTextEditor.TextView else { return nil }
            let key: String? = editor.accessibilityIdentifier()
            guard let key, key.hasPrefix(prefix),
                  let id = UUID(uuidString: String(key.dropFirst(prefix.count))),
                  key == prefix + id.uuidString, seen.insert(id).inserted,
                  let paper = editor.enclosingScrollView else { return nil }
            let intersection = viewport.intersection(paper.convert(paper.bounds, to: nil))
            return !intersection.isNull && intersection.height > 1 ? id : nil
        })
    }
    private func until(_ host: NSView, _ stage: String, sourceLocation: SourceLocation = #_sourceLocation,
                       _ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !ready(), ContinuousClock.now < deadline {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        if !ready() {
            let scroll = outerScroll(in: host)
            print("TASK_PRESENTATION_TIMEOUT \(stage) offset=\(scroll?.contentView.bounds.minY ?? -1) " +
                  "document=\(scroll?.documentView?.bounds.height ?? -1) viewport=\(scroll?.contentView.bounds.height ?? -1)")
            print("TASK_PRESENTATION_IDS " + taskIDs(in: host).map(\.uuidString).sorted().joined(separator: ","))
            for paper in views(host).compactMap({ $0 as? NSTextView }) {
                print("TASK_PRESENTATION_EDITOR id=\(paper.accessibilityIdentifier()) " +
                      "hidden=\(paper.isHiddenOrHasHiddenAncestor) frame=\(paper.frame) " +
                      "window=\(String(describing: paper.window?.windowNumber)) " +
                      "delegate=\(String(describing: paper.delegate)) body=\(paper.string.prefix(32))")
            }
            if let picker = node("tasks-status-filter", in: host) {
                print("TASK_FILTER_AX " + nodes(picker).prefix(12).map {
                    String(describing: value($0, "accessibilityRole", legacy: "AXRole")) + " " +
                    String(describing: value($0, "accessibilityTitle", legacy: "AXTitle")) + " " +
                    String(describing: value($0, "accessibilityLabel", legacy: "AXDescription"))
                }.joined(separator: " | "))
            }
        }
        try #require(ready(), "Timed out: \(stage)", sourceLocation: sourceLocation)
    }

    private func scrollDown(_ scroll: NSScrollView, in window: NSWindow) async throws {
        let content = try #require(window.contentView)
        for index in 0...8 {
            let clip = scroll.contentView
            let point = clip.convert(CGPoint(x: clip.bounds.maxX - 4, y: clip.bounds.midY), to: nil)
            let hitPoint = content.superview?.convert(point, from: nil) ?? point
            let hit = try #require(content.hitTest(hitPoint))
            var ancestor: NSView? = hit
            while let view = ancestor, view !== scroll { ancestor = view.superview }
            try #require(ancestor === scroll && hit.window === window,
                "Wheel input must hit the actual task list in its owning window")
            let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: index < 8 ? -80 : 0, wheel2: 0, wheel3: 0))
            cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: index == 0 ? 1 : index < 8 ? 2 : 4)
            let screen = window.convertPoint(toScreen: point)
            cg.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.y)
            let event = try #require(NSEvent(cgEvent: cg))
            #expect(event.type == .scrollWheel && event.hasPreciseScrollingDeltas)
            hit.scrollWheel(with: event)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func node(_ identifier: String, in root: NSObject) -> NSObject? {
        nodes(root).first { value($0, "accessibilityIdentifier", legacy: "AXIdentifier") as? String == identifier }
    }
    private func filterButton(_ title: String, in host: NSView) -> NSObject? {
        // A SwiftUI Picker's identifier can be attached to its structural
        // wrapper rather than exported on the segmented accessibility group.
        // Its exact segment labels and native press actions remain the actual
        // user controls; never assign the filter binding from this fixture.
        let scope = node("tasks-status-filter", in: host) ?? host
        let matches = nodes(scope).filter { object in
            [("accessibilityTitle", "AXTitle"), ("accessibilityLabel", "AXDescription")].contains {
                value(object, $0.0, legacy: $0.1) as? String == title
            }
        }
        return matches.first { (value($0, "accessibilityRole", legacy: "AXRole") as? String)?.contains("Button") == true }
            ?? matches.first {
                (value($0, "accessibilityActionNames", legacy: "AXActionNames") as? [String])?.contains("AXPress") == true
            }
    }
    private func completedDisclosure(count: Int, in host: NSView) -> NSObject? {
        let candidates = nodes(host, materializingVisibleChildren: true).filter { object in
            (value(object, "accessibilityRole", legacy: "AXRole") as? String)?.contains("Button") == true ||
                (value(object, "accessibilityActionNames", legacy: "AXActionNames") as? [String])?.contains("AXPress") == true
        }
        // As with the filter, SwiftUI may export the button's exact label and
        // AXPress action without exporting its structural wrapper's identifier.
        return candidates.first {
            value($0, "accessibilityIdentifier", legacy: "AXIdentifier") as? String == "task-board-completed"
        } ?? candidates.first { object in
            [("accessibilityTitle", "AXTitle"), ("accessibilityLabel", "AXDescription")].contains {
                value(object, $0.0, legacy: $0.1) as? String == "已完成 \(count)"
            }
        }
    }
    private func nodes(_ root: NSObject, materializingVisibleChildren: Bool = false) -> [NSObject] {
        var pending = [root], result: [NSObject] = []
        // SwiftUI's virtual accessibility elements can belong to the window's
        // accessibility tree without appearing below its native hosting view.
        // Keep native subviews and the owning window as independent roots.
        let window = (root as? NSView)?.window
        if let view = root as? NSView, let window {
            pending.append(window)
            if materializingVisibleChildren {
                // Read-only semantic hit testing exposes visible lazy SwiftUI
                // children. Input still goes through the matched button's AXPress.
                for surface in presentedViews(in: view) where surface === view || surface.accessibilityRole() == .group {
                    let visible = surface.visibleRect.intersection(surface.bounds)
                    for y in stride(from: visible.minY + 12, to: visible.maxY, by: 24) {
                        for x in stride(from: visible.minX + 12, to: visible.maxX, by: 24) {
                            let point = window.convertPoint(toScreen: surface.convert(CGPoint(x: x, y: y), to: nil))
                            if let hit = surface.accessibilityHitTest(point) as? NSObject { pending.append(hit) }
                        }
                    }
                }
            }
        }
        var seen = Set<ObjectIdentifier>()
        while let object = pending.popLast(), seen.count < 2400 {
            guard !(object is NSApplication), seen.insert(ObjectIdentifier(object)).inserted else { continue }
            if materializingVisibleChildren {
                if let owner = object as? NSWindow, owner !== window { continue }
                if let owner = value(object, "accessibilityWindow", legacy: "AXWindow") as? NSWindow, owner !== window { continue }
                if let view = object as? NSView, view.isHiddenOrHasHiddenAncestor { continue }
                if let parent = value(object, "accessibilityParent", legacy: "AXParent") as? NSObject { pending.append(parent) }
            }
            result.append(object)
            if let view = object as? NSView { pending.append(contentsOf: view.subviews) }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                ("accessibilityVisibleChildren", "AXVisibleChildren"), ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                pending.append(contentsOf: value(object, name, legacy: attribute) as? [NSObject] ?? [])
            }
        }
        return result
    }
    private func value(_ object: NSObject, _ name: String, legacy: String) -> Any? {
        let selector = NSSelectorFromString(name)
        if object.responds(to: selector), let result = object.perform(selector)?.takeUnretainedValue() { return result }
        let fallback = NSSelectorFromString("accessibilityAttributeValue:")
        return object.responds(to: fallback) ? object.perform(fallback, with: legacy)?.takeUnretainedValue() : nil
    }
    private func press(_ object: NSObject) -> Bool {
        if let accessible = object as? any NSAccessibilityProtocol { return accessible.accessibilityPerformPress() }
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(object.method(for: selector), to: Press.self)(object, selector)
    }

    private func capture(_ window: NSWindow, name: String, output: URL) async throws -> [String: Any] {
        try #require(CGPreflightScreenCaptureAccess(), "NOT_RUN: WindowServer capture is unavailable; no rendered fallback")
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let visible = try #require(content.windows.first { $0.windowID == UInt32(window.windowNumber) })
        let configuration = SCStreamConfiguration()
        configuration.width = Int((window.frame.width * window.backingScaleFactor).rounded())
        configuration.height = Int((window.frame.height * window.backingScaleFactor).rounded())
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.scalesToFit = true
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: visible), configuration: configuration)
        let bytes = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try bytes.write(to: output.appendingPathComponent(name), options: .atomic)
        return ["file": name, "windowNumber": window.windowNumber, "width": image.width, "height": image.height,
            "method": "WindowServer SCScreenshotManager", "status": "CAPTURED_REQUIRES_VISUAL_REVIEW"]
    }
}
