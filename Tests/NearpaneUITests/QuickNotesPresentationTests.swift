import AppKit
import Foundation
import SwiftUI
import Testing
@testable import NearpaneUI
@testable import NearpaneCore

@MainActor struct QuickNotesPresentationTests {
    @Test func explicitNoteCompletionEndsUsageWithoutLosingDisclosedTasksOrReactivatingOnLateTap() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-usage-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        notebook.markBoardInUse()
        #expect(!notebook.isUsingBoard)
        let first = try #require(notebook.beginNote())
        notebook.markBoardInUse()
        #expect(notebook.updateRecord(first, body: "这次记录已经完成"))
        #expect(notebook.isUsingBoard)
        #expect(notebook.endNote())
        notebook.markBoardInUse() // outer tap delivered after the End action
        #expect(!notebook.isUsingBoard && notebook.record(first) != nil)

        let next = try #require(notebook.beginNote())
        notebook.markBoardInUse()
        #expect(notebook.isUsingBoard && next != first)
        #expect(notebook.convertRecord(next, to: .task))
        #expect(!notebook.isUsingBoard && !notebook.isTaskListExpanded)
        notebook.setTaskListExpanded(true)
        #expect(notebook.isUsingBoard)
        _ = try #require(notebook.beginNote())
        #expect(notebook.endNote())
        #expect(notebook.isUsingBoard && notebook.isTaskListExpanded)
        notebook.setTaskListExpanded(false)
        notebook.markBoardInUse()
        #expect(!notebook.isUsingBoard)

        let removed = try #require(notebook.beginNote())
        notebook.markBoardInUse()
        #expect(notebook.deleteRecord(removed))
        #expect(!notebook.isUsingBoard)
        let restored = SidebarNotebook(directory: root)
        #expect(!restored.isUsingBoard && restored.record(first) != nil)
    }

    @Test func theExistingNativePanelRefitsOnlyTheDisclosedTasksWithoutAnotherPlacement() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-live-panel-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.manifests.map {
            ModulePreference(id: $0.id, enabled: $0.id == BuiltinCatalog.memo, pinned: false)
        }
        let modules = EmbeddedModules(support: root, testSession: root)
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        await host.start()
        defer { host.stop() }
        let notebook = modules.notebook
        let note = try #require(notebook.beginNote())
        #expect(notebook.updateRecord(note, body: "灵感不需要先整理。\n先留下一句，再继续手上的工作。"))
        let rect = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "notes-live-panel", frame: rect, visibleFrame: rect)
        var settings = DisplaySettings()
        settings.measures[.panelWidth] = .init(280)
        host.setDisplaySettings(settings, id: screen.id)
        let controller = EdgeWindowController(host: host, modules: modules)
        defer { controller.close() }
        // This is the only placement call. Subsequent model changes must reflow
        // the mounted native window through the production observation bridge.
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let initialWindow = window.windowNumber
        func editor(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.accessibilityIdentifier() == "quick-notes-editor" { return text }
            return view.subviews.lazy.compactMap { editor(in: $0) }.first
        }
        func expectedHeight() throws -> Double {
            try #require(PanelSizeLayout(settings: host.panelPresentationSettings(on: screen.id), screen: screen,
                edge: .right, content: .toolsOnly, voice: false, tray: false, floating: false,
                toolOrder: [BuiltinCatalog.memo], notesHeight: notebook.sidebarHeight(width: 280))).frame.height
        }
        func waitFor(_ ready: () -> Bool) async throws -> Bool {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            repeat {
                content.layoutSubtreeIfNeeded()
                content.displayIfNeeded()
                if ready() { return true }
                try await Task.sleep(for: .milliseconds(20))
            } while ContinuousClock.now < deadline
            return ready()
        }
        try #require(try await waitFor { editor(in: content) != nil })
        let originalEditor = try #require(editor(in: content))
        originalEditor.setSelectedRange(NSRange(location: 3, length: 0))
        let writingHeight = window.frame.height
        let first = try #require(notebook.createTask(body: "把今天想到的交互细节画下来"))
        let second = try #require(notebook.createTask(body: "给家里打个电话"))
        #expect(!notebook.isTaskListExpanded)
        #expect(abs(try expectedHeight() - writingHeight) <= 1)
        notebook.setTaskListExpanded(true)
        let combinedHeight = try expectedHeight()
        #expect(combinedHeight >= writingHeight + 60)
        #expect(try await waitFor { abs(window.frame.height - combinedHeight) <= 1 })
        #expect(editor(in: content) === originalEditor)
        #expect(originalEditor.selectedRange() == NSRange(location: 3, length: 0))
        #expect(notebook.activeRecordID == note && notebook.unfinishedTasks.count == 2)
        #expect(notebook.setCompleted(first, completed: true))
        #expect(notebook.setCompleted(second, completed: true))
        let openEmptyHeight = try expectedHeight()
        #expect(openEmptyHeight < combinedHeight && openEmptyHeight > writingHeight)
        #expect(try await waitFor { abs(window.frame.height - openEmptyHeight) <= 1 })
        #expect(notebook.isTaskListExpanded)
        notebook.setTaskListExpanded(false)
        #expect(try await waitFor { abs(window.frame.height - writingHeight) <= 1 })
        #expect(editor(in: content) === originalEditor)
        #expect(originalEditor.selectedRange() == NSRange(location: 3, length: 0))
        #expect(notebook.endNote())
        let idleHeight = try expectedHeight()
        #expect(try await waitFor { abs(window.frame.height - idleHeight) <= 1 })
        #expect(idleHeight < writingHeight && window.windowNumber == initialWindow && !window.isVisible)
        host.stop()
        await modules.finishStopping()
    }

    @Test func theNativePanelFitsTheLiveDraftInsteadOfReservingTheOldEmptyCard() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let rect = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "quick-notes", frame: rect, visibleFrame: rect)
        func layout() throws -> PanelSizeLayout {
            try #require(PanelSizeLayout(settings: .init(), screen: screen, edge: .right,
                content: .toolsOnly, voice: false, tray: false, floating: false,
                toolOrder: [BuiltinCatalog.memo], notesHeight: notebook.sidebarHeight(width: 240)))
        }
        let idle = try layout()
        // The normal empty state is a small writing surface. Space pressure
        // retains the same editable board, never a separate preview entrance.
        #expect(idle.form == .full && idle.frame.height >= 100 && idle.frame.height <= 144)
        _ = notebook.beginNote()
        #expect(notebook.updateActiveBody("把今天的新想法记下来。\n下次接着写。"))
        let writing = try layout()
        #expect(writing.form == .full && writing.frame.height > idle.frame.height)
        for index in 0..<20 { _ = notebook.createTask(body: "事项 \(index)") }
        #expect(try layout().frame.height == writing.frame.height)
        notebook.setTaskListExpanded(true)
        let crowded = try layout()
        #expect(crowded.form == .full && crowded.frame.height <= 304)
        #expect(notebook.unfinishedTasks.count == 20)
    }

    @Test func disclosureIsSessionOnlyAndCannotBeOpenedByRecordChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-disclosure-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        #expect(!notebook.isUsingBoard)
        let idleHeight = notebook.sidebarHeight(width: 240)
        let task = try #require(notebook.createTask(body: "继续昨天的想法"))
        #expect(!notebook.isTaskListExpanded && notebook.sidebarMinimumHeight == 80)
        #expect(notebook.sidebarHeight(width: 240) == idleHeight)
        let note = try #require(notebook.beginNote())
        #expect(notebook.updateRecord(note, body: "把这条灵感变成一项行动"))
        #expect(notebook.convertRecord(note, to: .task))
        #expect(!notebook.isTaskListExpanded)
        let saved = try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.json"))
        let records = notebook.records
        notebook.toggleTaskList()
        #expect(notebook.isUsingBoard)
        #expect(notebook.isTaskListExpanded && notebook.sidebarMinimumHeight == 144)
        #expect(notebook.sidebarHeight(width: 240) > idleHeight)
        #expect(notebook.records == records)
        #expect(try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.json")) == saved)
        let reopened = SidebarNotebook(directory: root)
        #expect(!reopened.isTaskListExpanded && !reopened.isUsingBoard)
        #expect(reopened.records == records)
        #expect(reopened.record(task)?.body == "继续昨天的想法")
        #expect(reopened.record(note)?.kind == .task)
        notebook.toggleTaskList()
        #expect(!notebook.isTaskListExpanded)
        #expect(notebook.records == records)
        notebook.finishBoardUse()
        #expect(!notebook.isUsingBoard && !notebook.isTaskListExpanded)
        #expect(notebook.records == records)
    }

    @Test func aWrappedFirstTaskRemainsFullyReadableInsideThinNativeBoards() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-wrapped-row-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        _ = try #require(notebook.beginNote())
        #expect(notebook.updateActiveBody("让工作留一点呼吸的空间。\n先把冒出来的想法留在这里。"))
        let first = try #require(notebook.createTask(body: "整理今天的观察"))
        let second = try #require(notebook.createTask(body: "给家里打个电话"))
        notebook.setTaskListExpanded(true)
        for size in [NSSize(width: 160, height: 160), NSSize(width: 160, height: 192),
                     NSSize(width: 240, height: 253)] {
            let panel = NSPanel(contentRect: NSRect(origin: NSPoint(x: 10_000, y: 10_000), size: size),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            defer { panel.close() }
            let hosting = NSHostingView(rootView: QuickNotesCard(notebook: notebook, openLibrary: { _ in })
                .frame(width: size.width, height: size.height))
            panel.contentView = hosting
            panel.orderFront(nil)
            func editor(_ id: UUID, in view: NSView) -> NSTextView? {
                if let text = view as? NSTextView,
                   text.accessibilityIdentifier() == "quick-notes-task-editor-" + id.uuidString { return text }
                return view.subviews.lazy.compactMap { editor(id, in: $0) }.first
            }
            func allTextIsVisible(_ id: UUID) -> Bool {
                guard let text = editor(id, in: hosting), let manager = text.layoutManager,
                      let container = text.textContainer else { return false }
                manager.ensureLayout(for: container)
                let used = manager.usedRect(for: container).offsetBy(dx: text.textContainerInset.width,
                    dy: text.textContainerInset.height)
                return used.height > 0 && text.visibleRect.intersection(text.bounds)
                    .insetBy(dx: -1, dy: -1).contains(used)
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !allTextIsVisible(first), ContinuousClock.now < deadline {
                hosting.layoutSubtreeIfNeeded()
                panel.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(allTextIsVisible(first))
            let text = try #require(editor(first, in: hosting))
            let manager = try #require(text.layoutManager)
            try #require(manager.numberOfGlyphs > 0)
            if size.width == 160 {
                let top = manager.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil)
                let bottom = manager.lineFragmentUsedRect(forGlyphAt: manager.numberOfGlyphs - 1, effectiveRange: nil)
                #expect(bottom.minY > top.minY)
            } else {
                #expect(allTextIsVisible(second))
            }
            #expect(panel.isVisible && !panel.isKeyWindow)
        }
    }

    @Test func longNotesAndSaveFailuresRetainRoomForDirectControls() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("notes-readable-minimum-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = SidebarNotebook(directory: root)
        let note = try #require(notebook.beginNote())
        let text = Array(repeating: "还没有整理好的想法，继续留在这张纸上。", count: 8).joined(separator: "\n")
        #expect(notebook.updateRecord(note, body: text))
        #expect(notebook.sidebarEditorHeight(text, width: 188) == 132)
        notebook.setTaskListExpanded(true)
        #expect(notebook.sidebarEditorHeight(text, width: 188) == 80)
        #expect(notebook.activeRecord?.body == text)
        let primary = root.appendingPathComponent("sidebar-notebook.json")
        try FileManager.default.removeItem(at: primary)
        try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
        #expect(!notebook.updateRecord(note, body: text + "\n继续写下的新内容也必须保留"))
        #expect(notebook.issue != nil && notebook.sidebarMinimumHeight == 200)
        #expect(notebook.sidebarHeight(width: 220) >= notebook.sidebarMinimumHeight)
        // A thin horizontal board cannot grow its shared thickness. Mount the
        // actual card and verify that its complete recovery region is scrollable.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: 160),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hosting = NSHostingView(rootView: QuickNotesCard(notebook: notebook, openLibrary: { _ in })
            .frame(width: 220, height: 160))
        window.contentView = hosting
        func recoveryScroller(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, let document = scroll.documentView,
               !(document is NSTextView), document.frame.height >= notebook.sidebarMinimumHeight - 1,
               scroll.contentView.bounds.height <= 161 { return scroll }
            return view.subviews.lazy.compactMap { recoveryScroller(in: $0) }.first
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while recoveryScroller(in: hosting) == nil, ContinuousClock.now < deadline {
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let scroll = try #require(recoveryScroller(in: hosting))
        let document = try #require(scroll.documentView)
        #expect(document.frame.height > scroll.contentView.bounds.height)
        document.scroll(NSPoint(x: 0, y: document.bounds.height))
        #expect(document.visibleRect.maxY >= document.bounds.maxY - 1)
        notebook.setTaskListExpanded(false)
        #expect(notebook.sidebarMinimumHeight == 136)
        let unreadable = SidebarNotebook(directory: root)
        #expect(!unreadable.readable && unreadable.sidebarMinimumHeight == 128)
        #expect(unreadable.sidebarHeight(width: 220) == 128)
    }
}
