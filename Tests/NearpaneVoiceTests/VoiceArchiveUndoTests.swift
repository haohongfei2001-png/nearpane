import AppKit
import SwiftUI
import Testing
import SaytileKit
@testable import NearpaneVoice

@MainActor @Suite(.serialized) struct VoiceArchiveUndoTests {
    @Test func wideArchiveKeepsLongMultilingualEditsThroughSearchAndReopen() async throws {
        _ = NSApplication.shared
        let directory = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SaytileStore(directory: directory)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Archive edits cannot activate capture")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        let left = String(repeating: "第一段里留下的内容。", count: 80)
        let right = String(repeating: "末段用来核对搜索和重开。", count: 75)
        let cut = ["🧑🏽‍💻", "会被整段删除的录音", "e\u{301}"]
        let originals = [left + cut[0], cut[1], cut[2] + right]
        var ids = [UUID]()
        for (i, text) in originals.enumerated() {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(200 + i)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            ids.append(row.id)
        }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let window = NSPanel(contentRect: NSRect(x: 10000, y: 10000, width: 880, height: 820),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        func locate(_ view: NSView) -> VoiceArchiveTextView? {
            if let editor = view as? VoiceArchiveTextView { return editor }
            for child in view.subviews {
                if let field = locate(child) { return field }
            }
            return nil
        }
        func mount(_ row: VoiceArchiveRow, query: String) throws -> VoiceArchiveTextView {
            let buffer = module.archiveEditingHistory.buffer(for: row)
            let host = NSHostingView(rootView: VoiceArchiveInlineEditor(module: module, row: row, buffer: buffer,
                query: query, pasteboard: board, focusChanged: { _ in }).frame(width: 880, height: 820))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let field = try #require(locate(host))
            #expect(!window.isKeyWindow && field.bounds.width >= 800)
            return field
        }
        let row = try #require(try await module.archivePage(.latest, query: "第一段").rows.first)
        let editor = try mount(row, query: "第一段")
        try #require(editor.string.utf16.elementsEqual(originals.joined().utf16))
        editor.setSelectedRange(NSRange(location: left.utf16.count, length: cut.joined().utf16.count))
        editor.cut(nil)
        #expect(board.string(forType: .string)?.utf16.elementsEqual(cut.joined().utf16) == true)
        #expect(editor.string == left + right)
        try #require(await module.finishDraftSaving())
        window.contentView = nil
        let saved = try #require(try await module.archivePage(.latest, query: "重开").rows.first)
        #expect(saved.document.entries.map(\.displayText) == [left, "", right])
        let restored = try mount(saved, query: "重开")
        restored.undo(nil)
        #expect(restored.string.utf16.elementsEqual(originals.joined().utf16))
        restored.redo(nil)
        #expect(restored.string == left + right)
        restored.undo(nil)
        #expect(await module.finishDraftSaving())
        window.contentView = nil
        module.stop()
        await module.waitForTransition()
        let page = try await VoiceModule(directory: directory).archivePage(.latest, query: "")
        let entries = try #require(page.rows.first?.document.entries)
        #expect(entries.map(\.id) == ids)
        #expect(entries.map { Array($0.displayText.utf16) } == originals.map { Array($0.utf16) })
    }

    @Test func cutCopiesExactlyTheDeletedRangesAndPreservesRecordingOwnership() async throws {
        _ = NSApplication.shared
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let directory = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SaytileStore(directory: directory)
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in
            Issue.record("Editing cannot start capture.")
            return ScriptedInput(update)
        })
        try module.start()
        await module.waitForTransition()
        let originals = ["甲乙", "丙", "丁戊己"]
        for (index, text) in originals.enumerated() {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(100 + index)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
        }
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let buffer = VoiceArchiveBuffer(row)
        let editor = VoiceArchiveTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        editor.isRichText = false
        editor.allowsUndo = true
        editor.delegate = editor
        editor.clipboard = board
        editor.onEdit = { buffer.submit($0, module: module, change: $1) }
        editor.receive(row, buffer: buffer, query: "")
        try #require(editor.string == "甲乙丙丁戊己")
        let first = NSRange(location: 0, length: 1)
        editor.selectedRanges = [NSValue(range: first), NSValue(range: NSRange(location: 3, length: 2))]
        editor.copy(nil)
        #expect(board.string(forType: .string) == "甲\n丁戊")
        editor.performCut { text in
            #expect(text == "甲\n丁戊")
            return false
        }
        #expect(editor.string == row.document.text && !buffer.history.canUndo)
        editor.performCut { _ in editor.setSelectedRange(first); return true }
        #expect(editor.string == row.document.text && !buffer.history.canUndo)
        editor.isEditable = false
        editor.performCut { _ in Issue.record("Read-only cut attempted a write"); return true }
        editor.isEditable = true
        editor.setSelectedRange(first)
        editor.cut(nil)
        #expect(board.string(forType: .string) == "甲" && editor.string == "乙丙丁戊己")
        editor.undo(nil)
        #expect(editor.string == row.document.text)
        editor.selectedRanges = [NSValue(range: first), NSValue(range: NSRange(location: 3, length: 2))]
        editor.cut(nil)
        #expect(board.string(forType: .string) == "甲\n丁戊" && editor.string == "乙丙己")
        #expect(buffer.document.entries.map(\.displayText) == ["乙", "丙", "己"])
        #expect(await module.finishDraftSaving())
        editor.undo(nil)
        #expect(buffer.document.entries.map(\.displayText) == originals)
        #expect(await module.finishDraftSaving())
        editor.redo(nil)
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let page = try await VoiceModule(directory: directory).archivePage(.latest, query: "")
        #expect(page.rows.first?.document.entries.map(\.id) == row.document.entries.map(\.id))
        #expect(page.rows.first?.document.entries.map(\.displayText) == ["乙", "丙", "己"])
    }

    @Test(arguments: [false, true])
    func undoAndRedoRespectEveryRecordingAfterSearchAndSave(entire: Bool) async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SaytileStore(directory: directory)
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in
            Issue.record("Archive edits must never start capture.")
            return ScriptedInput(update)
        })
        try module.start()
        await module.waitForTransition()
        let originals = ["明天", "去天津", "开会。"]
        for (i, text) in originals.enumerated() {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(100 + i)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
        }
        func mount(_ row: VoiceArchiveRow, query: String) -> VoiceArchiveTextView {
            let buffer = module.archiveEditingHistory.buffer(for: row)
            let editor = VoiceArchiveTextView(frame: NSRect(x: 0, y: 0, width: 510, height: 120))
            editor.isRichText = false
            editor.allowsUndo = true
            editor.delegate = editor
            editor.onEdit = { buffer.submit($0, module: module, change: $1) }
            editor.receive(row, buffer: buffer, query: query)
            return editor
        }
        let row = try #require(try await module.archivePage(.latest, query: "天津").rows.first)
        let ids = row.document.entries.map(\.id)
        #expect(row.document.entries.map(\.displayText) == originals)
        do {
            let field = mount(row, query: "天津")
            field.setSelectedRange(entire ? NSRange(location: 0, length: field.string.utf16.count)
                                         : NSRange(location: 2, length: 0))
            field.deleteBackward(nil)
            field.breakUndoCoalescing()
            #expect(await module.finishDraftSaving())
        }
        let deleted = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let remaining = entire ? ["", "", ""] : ["明", "去天津", "开会。"]
        #expect(deleted.document.entries.map(\.displayText) == remaining)
        let restored = mount(deleted, query: "")
        #expect(restored.undoManager?.canUndo == true)
        restored.undo(nil)
        #expect(restored.string == row.document.text)
        #expect(await module.finishDraftSaving())
        #expect(restored.undoManager?.canRedo == true)
        restored.redo(nil)
        #expect(await module.finishDraftSaving())
        let redone = try #require(try await module.archivePage(.latest, query: "").rows.first)
        #expect(redone.document.entries.map(\.displayText) == remaining)
        restored.undoManager?.undo()
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let reopened = VoiceModule(directory: directory)
        let page = try await reopened.archivePage(.latest, query: "")
        #expect(page.rows.first?.document.entries.map(\.id) == ids)
        #expect(page.rows.first?.document.entries.map(\.displayText) == originals)
    }

    @Test func focusedArchiveFollowsReviewedBoardSaveWithoutReplayingOldUndo() async throws {
        _ = NSApplication.shared
        let directory = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SaytileStore(directory: directory)
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in
            Issue.record("Editing cannot start capture")
            return ScriptedInput(update)
        })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        _ = try await store.saveEdit(recordingID: id, text: "archive")
        let board = try #require(await module.boardEdit(id))
        module.stageDraft(id, text: "new", base: board.base)
        try #require(await module.finishDraftSaving())
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let buffer = module.archiveEditingHistory.buffer(for: row)
        let panel = NSPanel(contentRect: NSRect(x: 10000, y: 10000, width: 360, height: 80),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.contentView = nil; panel.close() }
        let view = VoiceArchiveTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        view.isRichText = false
        view.delegate = view
        view.onEdit = { buffer.submit($0, module: module, change: $1) }
        panel.contentView = view
        view.receive(row, buffer: buffer, query: "")
        try #require(panel.makeFirstResponder(view) && !panel.isKeyWindow)
        view.insertText("Q", replacementRange: NSRange(location: 7, length: 0))
        try #require(await module.finishDraftSaving())
        let delayed = try #require(try await module.archivePage(.latest, query: "").rows.first)
        try #require(view.string == "archiveQ" && buffer.history.canUndo)
        try #require(await module.saveEdit(id, text: "new", base: board.base) == false)
        let review = try #require(module.boardEditConflict(id, base: board.base))
        try #require(await module.saveEdit(id, text: "new", base: board.base, reviewed: review))
        let saved = try #require(try await module.archivePage(.latest, query: "").rows.first)
        view.setSelectedRange(NSRange(location: 1, length: 3))
        view.receive(saved, buffer: buffer, query: "")
        #expect(view.string == "archiveQ" && view.selectedRange().length == 3)
        view.setSelectedRange(NSRange(location: 8, length: 0))
        view.receive(saved, buffer: buffer, query: "")
        #expect(view.string == "new" && buffer.text == "new")
        #expect(view.selectedRange() == NSRange(location: 3, length: 0))
        #expect(!buffer.history.canUndo && !buffer.history.canRedo)
        try #require(panel.makeFirstResponder(nil))
        view.receive(delayed, buffer: buffer, query: "")
        #expect(view.string == "new")
        view.insertText("!", replacementRange: NSRange(location: view.string.utf16.count, length: 0))
        #expect(await module.finishDraftSaving())
        #expect(try await store.recording(id: id)?.text == "new!")
        #expect(try await store.loadDraft(recordingID: id) == nil)
        module.stop()
        await module.waitForTransition()
    }

    @Test func delayedReadAfterClearPreservesUndoUntilAnExternalEdit() async throws {
        _ = NSApplication.shared
        let directory = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SaytileStore(directory: directory)
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in
            Issue.record("Archive edits must never start capture.")
            return ScriptedInput(update)
        })
        try module.start()
        await module.waitForTransition()
        let recording = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: recording.id)
        _ = try await store.applyRecognition(ticket: ticket, text: "明天", isFinal: true)
        try await store.finishRecording(id: recording.id)
        let original = try #require(try await module.archivePage(.latest, query: "明").rows.first)
        let buffer = module.archiveEditingHistory.buffer(for: original)
        buffer.submit("明", module: module)
        #expect(await module.finishDraftSaving())
        // Hold the real intermediate result until both subsequent writes finish.
        let delayed = try #require(try await module.archivePage(.latest, query: "明").rows.first)
        #expect(delayed.document.text == "明")
        buffer.history.undo()
        #expect(await module.finishDraftSaving())
        #expect(buffer.text == "明天")
        buffer.submit("", module: module)
        #expect(await module.finishDraftSaving())
        let cleared = try #require(try await module.archivePage(.latest, query: "").rows.first)
        #expect(cleared.document.text.isEmpty)
        let view = VoiceArchiveTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        let retained = module.archiveEditingHistory.buffer(for: delayed)
        view.receive(delayed, buffer: retained, query: "明")
        #expect(view.string.isEmpty && retained.history.canUndo)
        view.receive(cleared, buffer: retained, query: "")
        #expect(view.undoManager?.canUndo == true)
        view.undo(nil)
        #expect(view.string == "明天")
        #expect(await module.finishDraftSaving())
        #expect(try await store.recording(id: recording.id)?.text == "明天")
        #expect(retained.history.canRedo)

        _ = try await store.saveEdit(recordingID: recording.id, text: "另一处修改")
        let external = try #require(try await module.archivePage(.latest, query: "").rows.first)
        view.receive(external, buffer: retained, query: "")
        #expect(view.string == "另一处修改")
        #expect(!retained.history.canUndo && !retained.history.canRedo)
        module.stop()
        await module.waitForTransition()
    }

    @Test func retryingQuitDoesNotDismissReviewOrOverwriteAnotherWriter() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SaytileStore(directory: directory)
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in
            Issue.record("Archive edits must never start capture.")
            return ScriptedInput(update)
        })
        try module.start()
        await module.waitForTransition()
        let recording = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: recording.id)
        _ = try await store.applyRecognition(ticket: ticket, text: "原句", isFinal: true)
        try await store.finishRecording(id: recording.id)
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let buffer = VoiceArchiveBuffer(row)
        buffer.submit("第一处", module: module)
        #expect(await module.finishDraftSaving())
        _ = try await store.saveEdit(recordingID: recording.id, text: "另一处")
        buffer.history.undo()
        #expect(await module.finishDraftSaving() == false)
        await buffer.compareVersions(module: module)
        #expect(buffer.conflicts.map(\.current) == ["另一处"])
        #expect(await module.finishDraftSaving() == false)
        #expect(buffer.conflicts.map(\.current) == ["另一处"])
        #expect(try await store.recording(id: recording.id)?.text == "另一处")
        await buffer.adoptReviewedVersion(module: module)
        #expect(buffer.history.canUndo == false && buffer.history.canRedo == false)
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
    }
}
