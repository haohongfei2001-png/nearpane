import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

/// The system IME may finish its native input after SwiftUI dismantles a page.
/// These native-client calls control that order; they do not simulate WeType.
@Suite(.serialized) @MainActor struct NotebookCompositionHandoffTests {
    @Test func peerEditsMoveTheRealSelectionAndCollapseOverlappingCuts() async throws {
        let fixture = try Fixture(original: "甲乙丙丁")
        defer { fixture.close() }
        let paper = try await fixture.mainEditor()
        let sidebar = try await fixture.sidebarEditor()
        try #require(fixture.window.makeFirstResponder(sidebar))
        paper.setSelectedRange(NSRange(location: 1, length: 2))
        sidebar.insertText("序🧪", replacementRange: NSRange(location: 0, length: 0))
        sidebar.insertText("甲", replacementRange: NSRange(location: 3, length: 0))
        try await fixture.settle { paper.string == "序🧪甲甲乙丙丁" }
        #expect(paper.selectedRange() == NSRange(location: 5, length: 2))
        #expect((paper.string as NSString).substring(with: paper.selectedRange()) == "乙丙")
        #expect(fixture.window.firstResponder === sidebar)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(paper.writeSelection(to: pasteboard, types: paper.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == "乙丙")
        sidebar.insertText("新", replacementRange: NSRange(location: 5, length: 1))
        try await fixture.settle { paper.string == "序🧪甲甲新丙丁" }
        #expect(paper.selectedRange().length == 0)
        #expect(fixture.window.firstResponder === sidebar)
        #expect(await fixture.notebook.finishSaving())
    }

    @Test func repeatedPrefixDoesNotMoveALateChineseCommitToTheWrongCharacter() async throws {
        let fixture = try Fixture(original: "甲甲甲")
        defer { fixture.close() }
        let paper = try await fixture.mainEditor()
        try fixture.beginComposition(in: paper, text: "ni", at: 1)
        try await fixture.hideMain()
        let sidebar = try await fixture.sidebarEditor()
        try #require(fixture.window.makeFirstResponder(sidebar))
        sidebar.insertText("甲", replacementRange: NSRange(location: 0, length: 0))
        try #require(fixture.notebook.continuousText == "甲甲甲甲" && paper.hasMarkedText())
        paper.insertText("你", replacementRange: paper.markedRange())
        #expect(fixture.notebook.continuousText == "甲甲你甲甲")
        #expect(paper.selectedRange() == NSRange(location: 3, length: 0))
        #expect(fixture.window.firstResponder === sidebar)
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "甲甲你甲甲")
    }

    @Test func consumedRecordJumpDoesNotReplayOverANewerManualSelection() async throws {
        let fixture = try Fixture(original: "甲乙丙丁")
        defer { fixture.close() }
        let paper = try await fixture.mainEditor()
        let id = try #require(fixture.notebook.notebookRecords.first?.id)
        fixture.navigation.showNotebookRecord(id)
        try await fixture.settle { paper.selectedRange() == NSRange(location: 0, length: 0) }
        let manual = NSRange(location: 2, length: 1)
        paper.setSelectedRange(manual)
        try await fixture.hideMain()
        fixture.showMain()
        let returned = try await fixture.mainEditor()
        await fixture.drainNavigation()
        #expect(returned === paper && returned.selectedRange() == manual)
    }

    @Test func unmarkingADormantUnmarkedEditorCannotWriteItsSnapshot() {
        _ = NSApplication.shared
        var stored = "原文。"
        let coordinator = NotebookTextEditor(text: Binding(get: { stored }, set: { stored = $0 }),
            identifier: "notebook-editor-document").makeCoordinator()
        let editor = NotebookTextEditor.TextView(frame: .zero)
        editor.string = stored
        editor.delegate = coordinator
        stored = "原文。乙"
        editor.unmarkText()
        #expect(stored == "原文。乙")
    }

    @Test func nativeCommitAfterDismantleReachesBothSurfacesAndDisk() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let editor = try await fixture.mainEditor()
        try fixture.beginComposition(in: editor, text: "ni'hao")
        try await fixture.hideMain()
        try #require(editor.hasMarkedText())
        #expect(fixture.notebook.continuousText == "原文。")

        editor.insertText("nihao", replacementRange: editor.markedRange())
        try #require(!editor.hasMarkedText() && editor.string == "原文。nihao")
        try #require(fixture.notebook.continuousText == "原文。nihao")
        try await fixture.waitForSidebar("原文。nihao")
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "原文。nihao")
    }

    @Test func markedTextIsPrivateAndOneCommitCreatesOneSharedUndoStep() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let editor = try await fixture.mainEditor()
        let sidebar = try await fixture.sidebarEditor()
        let history = fixture.notebook.documentHistory.manager
        let native = try #require(editor.undoManager)
        #expect(editor.commandUndoManager === history && sidebar.commandUndoManager === history)
        #expect(native !== history && native !== sidebar.undoManager)
        #expect(native.groupsByEvent && !history.groupsByEvent)
        try #require(!history.canUndo && history.groupingLevel == 0)

        // No artificial beginUndoGrouping surrounds the real native IME calls.
        // In particular, AppKit is free to register its private provisional edit.
        try fixture.beginComposition(in: editor, text: "ni")
        editor.setMarkedText("ni'hao", selectedRange: NSRange(location: 6, length: 0),
                             replacementRange: editor.markedRange())
        #expect(editor.hasMarkedText() && fixture.notebook.continuousText == "原文。")
        #expect(!history.canUndo && history.groupingLevel == 0)
        editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: editor.markedRange())
        #expect(!editor.hasMarkedText() && fixture.notebook.continuousText == "原文。")
        #expect(!history.canUndo && !native.canUndo)

        try fixture.beginComposition(in: editor, text: "ni'hao")
        editor.insertText("你好🧪", replacementRange: editor.markedRange())
        #expect(fixture.notebook.continuousText == "原文。你好🧪")
        #expect(history.canUndo && history.groupingLevel == 0 && !native.canUndo)
        try #require(fixture.window.makeFirstResponder(sidebar))
        #expect(sidebar.tryToPerform(Selector(("undo:")), with: nil))
        #expect(fixture.notebook.continuousText == "原文。")
        #expect(!history.canUndo && history.canRedo)

        // Starting and cancelling another composition must not discard the
        // document's redo, as registering native snapshots in it would do.
        try fixture.beginComposition(in: editor, text: "临时")
        #expect(history.canRedo && !history.canUndo)
        editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: editor.markedRange())
        #expect(history.canRedo && !history.canUndo)
        try #require(fixture.window.makeFirstResponder(sidebar))
        #expect(sidebar.tryToPerform(Selector(("redo:")), with: nil))
        #expect(editor.string == "原文。你好🧪" && sidebar.string == editor.string)
        #expect(fixture.notebook.continuousText == editor.string && !history.canRedo)
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "原文。你好🧪")
    }

    @Test func nativeUnmarkAfterDismantlePublishesItsFinalText() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let editor = try await fixture.mainEditor()
        try fixture.beginComposition(in: editor, text: "中文")
        try await fixture.hideMain()
        try #require(editor.hasMarkedText())

        editor.unmarkText()
        try #require(!editor.hasMarkedText() && editor.string == "原文。中文")
        try #require(fixture.notebook.continuousText == "原文。中文")
        try await fixture.waitForSidebar("原文。中文")
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "原文。中文")
    }

    @Test(arguments: [false, true])
    func documentNavigationWaitsForCompositionAndKeepsOnlyTheLatestTarget(commit: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let first = SidebarNotebook.Record(body: "第一段。")
        let last = SidebarNotebook.Record(body: "第二段。", joinsPrevious: true)
        try #require(fixture.notebook.edit { $0.records = [first, last] })
        let original = fixture.notebook.continuousText
        let editor = try await fixture.mainEditor()
        try await fixture.settle { editor.string == original }
        let coordinator = try #require(editor.delegate as? NotebookTextEditor.Coordinator)
        try fixture.beginComposition(in: editor, text: "ni'hao", at: 1)
        // Explicitly model the native interval after focus resignation but
        // before the IME's final insert/cancel callback. This does not depend on
        // which window a preceding test left key.
        try #require(fixture.window.makeFirstResponder(nil))
        try #require(editor.hasMarkedText())
        let marked = editor.markedRange(), selection = editor.selectedRange()
        let revision = fixture.notebook.textRevision

        fixture.navigation.showNotebookRecord(first.id)
        try await fixture.settle { coordinator.parent.scrollRequest > 0 && coordinator.parent.scrollRange?.location == 0 }
        let firstRequest = coordinator.parent.scrollRequest
        await fixture.drainNavigation()
        try #require(editor.hasMarkedText())
        #expect(editor.markedRange() == marked && editor.selectedRange() == selection)
        #expect(fixture.notebook.continuousText == original && fixture.notebook.textRevision == revision)

        fixture.navigation.showNotebookRecord(last.id)
        let target = try #require(fixture.notebook.continuousProjection.sections.last?.bodyRange.location)
        try await fixture.settle {
            coordinator.parent.scrollRequest > firstRequest && coordinator.parent.scrollRange?.location == target
        }
        await fixture.drainNavigation()
        try #require(editor.hasMarkedText())
        #expect(editor.markedRange() == marked && editor.selectedRange() == selection)
        #expect(coordinator.lastScrollRequest != coordinator.parent.scrollRequest)

        if commit { editor.insertText("你好", replacementRange: editor.markedRange()) }
        else {
            editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0),
                                 replacementRange: editor.markedRange())
            // Cancellation has no new model publication to retry navigation.
            #expect(fixture.notebook.textRevision == revision)
        }
        let finalTarget = target + (commit ? ("你好" as NSString).length : 0)
        try await fixture.settle {
            !editor.hasMarkedText() && editor.selectedRange() == NSRange(location: finalTarget, length: 0)
                && coordinator.lastScrollRequest == coordinator.parent.scrollRequest
        }
        let expected = (original as NSString).replacingCharacters(in: NSRange(location: 1, length: 0),
                                                                with: commit ? "你好" : "")
        #expect(editor.string == expected && fixture.notebook.continuousText == expected)
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == expected)
    }

    @Test(arguments: [false, true])
    func cancelAfterUndoRefreshesMountedTextBeforeTheNextInput(otherSurfaceEdits: Bool) async throws {
        let fixture = try Fixture(original: "")
        defer { fixture.close() }
        let editor = try await fixture.mainEditor()
        let sidebar = try await fixture.sidebarEditor()
        try #require(fixture.window.makeFirstResponder(editor))
        editor.insertText("甲", replacementRange: NSRange(location: 0, length: 0))
        try #require(fixture.notebook.continuousText == "甲")
        try fixture.beginComposition(in: editor, text: "ni")
        #expect(editor.tryToPerform(Selector(("undo:")), with: nil))
        try #require(fixture.notebook.continuousText.isEmpty && editor.hasMarkedText())
        if otherSurfaceEdits {
            try #require(fixture.window.makeFirstResponder(sidebar))
            sidebar.insertText("丙", replacementRange: NSRange(location: 0, length: 0))
            try #require(fixture.window.makeFirstResponder(editor))
        }
        let accepted = otherSurfaceEdits ? "丙" : ""
        try #require(fixture.notebook.continuousText == accepted && editor.hasMarkedText())
        let coordinator = try #require(editor.delegate as? NotebookTextEditor.Coordinator)
        // Consume the model-driven SwiftUI update while marked text is still
        // protected. Cancelling below must not rely on another render/remount.
        try await fixture.settle { coordinator.parent.revision == fixture.notebook.textRevision }
        try #require(editor.hasMarkedText() && editor.window === fixture.window)
        let beforeCancel = fixture.notebook.contents
        editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: editor.markedRange())
        #expect(!editor.hasMarkedText() && editor.string == accepted)
        #expect(fixture.notebook.contents == beforeCancel, "Cancelling must not commit provisional input or change dates.")
        // Deliberately no wait or focus transition between cancel and typing.
        editor.insertText("乙", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == accepted + "乙")
        #expect(fixture.notebook.continuousText == accepted + "乙")
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == accepted + "乙")
    }

    @Test func canceledDetachedCompositionPreservesNewerInputFromTheOtherSurface() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let editor = try await fixture.mainEditor()
        try fixture.beginComposition(in: editor, text: "ni'hao")
        try await fixture.hideMain()
        let sidebar = try await fixture.sidebarEditor()
        try #require(fixture.window.makeFirstResponder(sidebar))
        sidebar.insertText("乙", replacementRange: NSRange(location: (sidebar.string as NSString).length, length: 0))
        try #require(fixture.notebook.continuousText == "原文。乙")

        // A real cancel removes the marked display instead of accepting it.
        editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: editor.markedRange())
        try #require(!editor.hasMarkedText() && editor.string == "原文。乙")
        #expect(fixture.notebook.continuousText == "原文。乙")
        fixture.showMain()
        let returned = try await fixture.mainEditor()
        try await fixture.settle { returned.string == "原文。乙" }
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "原文。乙")
    }

    @Test func returningBeforeTheNativeCommitKeepsFollowingEditsConnected() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let editor = try await fixture.mainEditor()
        try fixture.beginComposition(in: editor, text: "ni'hao")
        try await fixture.hideMain()
        fixture.showMain()
        let returned = try await fixture.mainEditor()
        try #require(returned === editor && returned.hasMarkedText())
        returned.insertText("nihao", replacementRange: returned.markedRange())
        try #require(fixture.notebook.continuousText == "原文。nihao")
        try #require(fixture.window.makeFirstResponder(returned))
        returned.insertText("!", replacementRange: NSRange(location: (returned.string as NSString).length, length: 0))
        try #require(fixture.notebook.continuousText == "原文。nihao!")
        try await fixture.waitForSidebar("原文。nihao!")
    }

    @Test(arguments: [false, true])
    func detachedCommitPreservesTextAlreadyEnteredThroughTheOtherSurface(atSamePosition: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let editor = try await fixture.mainEditor()
        try fixture.beginComposition(in: editor, text: "ni'hao")
        try await fixture.hideMain()
        let sidebar = try await fixture.sidebarEditor()
        try #require(fixture.window.makeFirstResponder(sidebar))
        let location = atSamePosition ? (sidebar.string as NSString).length : 0
        sidebar.insertText("乙", replacementRange: NSRange(location: location, length: 0))
        try #require(fixture.notebook.continuousText == (atSamePosition ? "原文。乙" : "乙原文。"))

        editor.insertText("nihao", replacementRange: editor.markedRange())
        try #require(!editor.hasMarkedText())
        let expected = atSamePosition ? "原文。乙nihao" : "乙原文。nihao"
        try #require(fixture.notebook.continuousText == expected)
        try await fixture.waitForSidebar(expected)
        fixture.showMain()
        let returned = try await fixture.mainEditor()
        try await fixture.settle { returned.string == expected }
        // The late commit is one accepted delta in the shared document. Undo
        // it from the other surface without losing the input that preceded it.
        try #require(fixture.window.makeFirstResponder(sidebar))
        #expect(sidebar.tryToPerform(Selector(("undo:")), with: nil))
        #expect(fixture.notebook.continuousText == (atSamePosition ? "原文。乙" : "乙原文。"))
        #expect(sidebar.tryToPerform(Selector(("redo:")), with: nil))
        #expect(fixture.notebook.continuousText == expected)
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == expected)
    }

    @Test func remountBeforeCommitRetainsCompositionBaseAcrossAnotherSurfaceEdit() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let editor = try await fixture.mainEditor()
        try fixture.beginComposition(in: editor, text: "ni'hao")
        try await fixture.hideMain()
        let sidebar = try await fixture.sidebarEditor()
        try #require(fixture.window.makeFirstResponder(sidebar))
        sidebar.insertText("乙", replacementRange: NSRange(location: 0, length: 0))
        try #require(fixture.notebook.continuousText == "乙原文。")
        fixture.showMain()
        let returned = try await fixture.mainEditor()
        try #require(returned === editor && returned.hasMarkedText())

        returned.insertText("nihao", replacementRange: returned.markedRange())
        try #require(fixture.notebook.continuousText == "乙原文。nihao")
        try await fixture.waitForSidebar("乙原文。nihao")
        try await fixture.settle { returned.string == "乙原文。nihao" }
        #expect(await fixture.notebook.finishSaving())
        #expect(SidebarNotebook(directory: fixture.directory).continuousText == "乙原文。nihao")
    }

    @MainActor private final class Fixture {
        let directory: URL
        let notebook: SidebarNotebook
        let navigation = SettingsNavigation()
        let window: NSPanel
        let main: NSHostingView<AnyView>
        let sidebar: NSHostingView<AnyView>

        init(original: String = "原文。") throws {
            _ = NSApplication.shared
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("notebook-composition-" + UUID().uuidString)
            notebook = SidebarNotebook(directory: directory)
            try #require(notebook.updateContinuousText(original))
            main = NSHostingView(rootView: AnyView(Color.clear.frame(width: 680, height: 320)))
            sidebar = NSHostingView(rootView: AnyView(QuickNotesCard(notebook: notebook)
                .frame(width: 260, height: 320)))
            main.frame = NSRect(x: 0, y: 0, width: 680, height: 320)
            sidebar.frame = NSRect(x: 680, y: 0, width: 260, height: 320)
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 940, height: 320))
            container.addSubview(main)
            container.addSubview(sidebar)
            window = NSPanel(contentRect: NSRect(x: -10_000, y: -10_000, width: 940, height: 320),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = container
            showMain()
            window.orderFront(nil)
        }

        func showMain() {
            main.rootView = AnyView(NotebookLibraryView(notebook: notebook, kind: .notes, navigation: navigation)
                .frame(width: 680, height: 320))
        }

        func hideMain() async throws {
            main.rootView = AnyView(Color.clear.frame(width: 680, height: 320))
            try await settle { self.findEditor(in: self.main) == nil }
        }

        func mainEditor() async throws -> NotebookTextEditor.TextView {
            try await settle { self.findEditor(in: self.main) != nil }
            return try #require(findEditor(in: main))
        }

        func sidebarEditor() async throws -> NotebookTextEditor.TextView {
            try await settle { self.findEditor(in: self.sidebar) != nil }
            return try #require(findEditor(in: sidebar))
        }

        func beginComposition(in editor: NotebookTextEditor.TextView, text: String, at location: Int? = nil) throws {
            try #require(window.makeFirstResponder(editor))
            editor.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0),
                replacementRange: NSRange(location: location ?? (editor.string as NSString).length, length: 0))
            try #require(editor.hasMarkedText())
        }

        func waitForSidebar(_ text: String) async throws {
            try await settle { self.findEditor(in: self.sidebar)?.string == text }
        }

        func drainNavigation() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
        }

        func settle(_ condition: @MainActor () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !condition(), ContinuousClock.now < deadline {
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(condition())
        }

        private func findEditor(in view: NSView) -> NotebookTextEditor.TextView? {
            if let editor = view as? NotebookTextEditor.TextView { return editor }
            return view.subviews.lazy.compactMap { self.findEditor(in: $0) }.first
        }

        func close() {
            window.close()
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
