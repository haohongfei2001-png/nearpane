#if canImport(RiftletFeedback)
import Foundation
import AppKit
import SwiftUI
import Testing
import CSQLite
import RiftletFeedback
import NearpaneCore
@testable import NearpaneUI

private final class FirstReadFailure: FeedbackSecretStorage, @unchecked Sendable {
    private let memory = MemoryFeedbackSecrets()
    private let lock = NSLock()
    private var shouldFail = true
    func secret(for id: String, create: Bool) throws -> String {
        try lock.withLock {
            if !create && shouldFail {
                shouldFail = false
                throw FeedbackFailure.secretUnavailable
            }
            return try memory.secret(for: id, create: create)
        }
    }
    func remove(for id: String) throws { try memory.remove(for: id) }
}

private actor FeedbackRecorder: FeedbackTransport {
    nonisolated let configured = true
    let foreignReceipt: Bool
    private(set) var requests: [(FeedbackRequest, String, Data)] = []

    init(foreignReceipt: Bool = false) { self.foreignReceipt = foreignReceipt }

    func perform(_ action: FeedbackRequest, record: FeedbackRecord, secret: String) async throws -> FeedbackReceipt {
        requests.append((action, record.id, record.bytes))
        return FeedbackReceipt(id: foreignReceipt ? UUID().uuidString.lowercased() : record.id,
                               state: action == .delete ? "deleted" : "received")
    }
}

private actor FeedbackGate: FeedbackTransport {
    nonisolated let configured = true
    private let heldAction: FeedbackRequest
    private(set) var attempts: [FeedbackRequest] = []
    init(holding action: FeedbackRequest = .submit) { heldAction = action }
    private var pending: CheckedContinuation<FeedbackReceipt, Never>?
    private var pendingID: String?
    private(set) var started = false

    func perform(_ action: FeedbackRequest, record: FeedbackRecord, secret: String) async throws -> FeedbackReceipt {
        attempts.append(action)
        if action != heldAction {
            return FeedbackReceipt(id: record.id, state: "received")
        }
        guard pending == nil else { throw FeedbackFailure.conflict }
        started = true
        pendingID = record.id
        return await withCheckedContinuation { pending = $0 }
    }

    func release() {
        guard let pending, let pendingID else { return }
        self.pending = nil
        pending.resume(returning: FeedbackReceipt(id: pendingID, state: heldAction == .delete ? "deleted" : "received"))
    }
}

private actor FeedbackSaveGate {
    private var pending: CheckedContinuation<Void, Never>?
    private(set) var started = false
    private(set) var saved: FeedbackDraft?

    func persist(_ draft: FeedbackDraft, store: FeedbackStore) async throws {
        started = true
        await withCheckedContinuation { pending = $0 }
        try await store.saveDraft(draft)
        saved = draft
    }

    func release() {
        let continuation = pending
        pending = nil
        continuation?.resume()
    }
}

private actor FeedbackCleanFailure {
    private var failed = false

    func markClean(_ store: FeedbackStore) async throws {
        if !failed { failed = true; throw FeedbackFailure.storageUnavailable }
        try await store.markClean()
    }
}

private actor FeedbackRecoverableDraftStorage {
    private var failing = true
    private(set) var attempts = 0
    func restore() { failing = false }
    func persist(_ draft: FeedbackDraft, store: FeedbackStore) async throws {
        attempts += 1
        if failing { throw FeedbackFailure.storageUnavailable }
        try await store.saveDraft(draft)
    }
}

private actor FeedbackOpenGate {
    private var pending: CheckedContinuation<Void, Never>?
    private(set) var started = false

    func open(_ directory: URL) async throws -> FeedbackStore {
        started = true
        await withCheckedContinuation { pending = $0 }
        return try FeedbackStore(directory: directory)
    }

    func release() {
        let continuation = pending
        pending = nil
        continuation?.resume()
    }
}

@Suite("Feedback in the grouped settings form", .serialized)
@MainActor
struct FeedbackFormTests {
    @Test(arguments: [360, 600])
    func titleArrowAndWhitespaceUseTheSameKeyboardAccessibleRow(width: Int) async throws {
        let form = try await FormWindow(width: width)
        defer { form.close() }
        let controller = form.controller
        controller.edit { $0.text = "收起和重开保留草稿" }
        for offset in [24, 70, 6, -8] {
            let row = try form.disclosure()
            let rect = row.convert(row.bounds, to: nil)
            try #require(rect.width > CGFloat(width) * 0.7 && rect.height >= 30, "Disclosure bounds \(rect)")
            let point = NSPoint(x: offset < 0 ? rect.maxX + CGFloat(offset) : rect.minX + CGFloat(offset), y: rect.midY)
            let hitPoint = form.host.superview?.convert(point, from: nil) ?? point
            try #require(form.host.hitTest(hitPoint) === row)
            let before = controller.expanded
            try form.click(point)
            try await form.settle()
            try #require(controller.expanded != before, "Click at \(point) in \(rect) must toggle the row")
            if controller.expanded { #expect(try form.editor().string == controller.content.text) }
        }
        for (key, character, expected) in [(49, " ", true), (36, "\r", false), (124, "\u{f703}", true),
                                           (124, "\u{f703}", true), (123, "\u{f702}", false)] {
            let row = try form.disclosure()
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: form.window.windowNumber, context: nil,
                characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: UInt16(key)))
            row.keyDown(with: event)
            try await form.settle()
            #expect(controller.expanded == expected)
        }
        #expect(controller.content.text == "收起和重开保留草稿")
        #expect(await form.transport.requests.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    @Test(arguments: [360, 600])
    func previewAtBottomBringsBothFirstLineAndConfirmationIntoViewWithoutSending(width: Int) async throws {
        let form = try await FormWindow(width: width, preview: true)
        defer { form.close() }
        let controller = form.controller
        let scroll = try #require(form.views.compactMap { $0 as? NSScrollView }.first)
        let clip = scroll.contentView
        let document = try #require(scroll.documentView)
        for body in ["短反馈", String(repeating: "新一版反馈的连续内容，换行与滚动。\n", count: 120)] {
            controller.edit { $0.text = body; $0.includeSystemVersion = true; $0.area = .windows }
            try await form.settle()
            try #require(controller.preview == nil)
            try #require(document.bounds.height > clip.bounds.height)
            clip.scroll(to: NSPoint(x: 0, y: document.isFlipped ? document.bounds.height - clip.bounds.height : 0))
            scroll.reflectScrolledClipView(clip)
            try await form.settle()
            let visible = clip.convert(clip.visibleRect, to: nil)
            let trigger = try form.frame("np.feedback.preview")
            try #require(visible.contains(trigger) && trigger.minY < visible.minY + 64,
                         "Preview must start at the bottom of the form: \(trigger) in \(visible)")
            let click = NSPoint(x: trigger.midX, y: trigger.midY)
            try form.click(click)
            try await form.settle()
            try #require(controller.preview?.text == body)
            let send = try form.frame("np.feedback.send")
            let text = try form.frame("np.feedback.preview-text")
            #expect(visible.contains(send) && !send.contains(click), "Confirmation \(send) in \(visible)")
            #expect(visible.maxY >= text.maxY - 1 && visible.intersection(text).height >= min(text.height, 16),
                    "First preview line \(text) in \(visible)")
            if body.count > 100 { #expect(text.height > visible.height) }
            let edit = try form.frame("np.feedback.edit")
            try #require(visible.contains(edit) && !edit.intersects(send))
            try form.click(.init(x: edit.midX, y: edit.midY))
            try await form.settle()
            let editor = try form.editor()
            #expect(controller.preview == nil && controller.content.text == body)
            #expect(editor.string == body && form.window.firstResponder === editor)
            #expect(!editor.visibleRect.isEmpty && visible.intersects(editor.convert(editor.visibleRect, to: nil)))
            #expect(controller.records.isEmpty && !controller.busy)
            #expect(await form.transport.requests.isEmpty)
        }
        #expect(await controller.prepareForTermination())
    }

    @Test func confirmationCannotSendAReplacementDraftBeforeTheButtonTaskRuns() async throws {
        let form = try await FormWindow(width: 360, preview: true)
        defer { form.close() }
        let controller = form.controller
        controller.edit { $0.text = String(repeating: "旧预览的长内容。\n", count: 160) }
        try await form.settle()
        let trigger = try #require(form.views.compactMap { $0 as? NativeActionButton.Button }
            .first { $0.accessibilityIdentifier() == "np.feedback.preview" })
        try #require(trigger.accessibilityPerformPress())
        try await form.settle()
        let button = try #require(form.views.compactMap { $0 as? NativeActionButton.Button }
            .first { $0.accessibilityIdentifier() == "np.feedback.send" })
        // Deliver the real native action, then replace the draft in the
        // same MainActor turn. The queued action belongs to the old preview.
        try #require(button.accessibilityPerformPress())
        controller.returnToDraft()
        controller.edit { $0.text = "后来的草稿"; $0.includeSystemVersion = true }
        controller.preparePreview()
        let replacement = try #require(controller.preview)
        try await form.settle()
        #expect(controller.preview == replacement && controller.content.text == replacement.text)
        #expect(controller.records.isEmpty && !controller.busy)
        #expect(await form.transport.requests.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    /// Keep real Form clipping, buttons and NSTextView. Only the transport
    /// and local draft store are isolated. No HID events leave the test app.
    @MainActor private final class FormWindow {
        let transport = FeedbackRecorder()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller: ProductFeedbackController
        let window: NSPanel
        let host: NSView

        init(width: Int, preview: Bool = false) async throws {
            _ = NSApplication.shared
            let feedback = ProductFeedbackController(directory: directory, appVersion: "0.0.13", systemVersion: "26",
                transport: transport, secrets: MemoryFeedbackSecrets())
            controller = feedback
            await feedback.start()
            try #require(feedback.ready)
            feedback.expanded = preview
            let size = CGSize(width: CGFloat(width), height: width == 360 ? 260 : 520)
            window = NSPanel(contentRect: .init(origin: CGPoint(x: 10_000, y: 10_000), size: size),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            let view = NSHostingView(rootView: Form {
                if preview { Section { Color.clear.frame(height: size.height * 0.65) } }
                Section { ProductFeedbackSettings(controller: feedback) }
            }.formStyle(.grouped).toggleStyle(.switch).controlSize(.small)
                .environment(\.accessibilityEnabled, true).transaction { $0.disablesAnimations = true })
            view.sizingOptions = []
            view.frame = .init(origin: .zero, size: size)
            host = view
            window.contentView = view
            window.orderFront(nil)
            try await settle()
        }

        func close() {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
            try? FileManager.default.removeItem(at: directory)
        }

        var views: [NSView] {
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { all($0) } }
            return all(host)
        }

        func disclosure() throws -> NSButton {
            try #require(views.compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "np.feedback.open" })
        }

        func editor() throws -> NSTextView {
            try #require(views.compactMap { $0 as? NSTextView }.first { $0.isEditable })
        }

        func settle() async throws {
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        func click(_ point: NSPoint) throws {
            let now = ProcessInfo.processInfo.systemUptime
            let down = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: now, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            let up = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [],
                timestamp: now + 0.02, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
            NSApp.postEvent(up, atStart: true)
            window.sendEvent(down)
            if NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: false)?.window === window,
               let release = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
                window.sendEvent(release)
            }
        }

        func frame(_ identifier: String) throws -> CGRect {
            let node = try #require(views.first { $0.accessibilityIdentifier() == identifier },
                "Missing \(identifier) among \(views.compactMap { $0.accessibilityIdentifier() })")
            let rect = node.convert(node.bounds, to: nil)
            let accessible = window.convertFromScreen(node.accessibilityFrame())
            try #require(!accessible.isEmpty && accessible.intersects(rect),
                         "AX \(identifier) \(accessible) must match the real control \(rect)")
            if let button = node as? NSButton {
                try #require(button.isEnabled && button.visibleRect.height > 0,
                    "Hidden \(identifier) \(rect), visible \(node.visibleRect)")
            } else {
                let label = try #require(node as? NSTextField)
                #expect(label.stringValue == controller.preview?.text)
                #expect(label.accessibilityValue() as? String == label.stringValue)
            }
            return rect
        }
    }
}

@Suite("Nearpane private feedback")
@MainActor
struct ProductFeedbackUITests {
    @Test func localDraftByteLimitPreservesTextAndRequiresAnExplicitChoice() async throws {
        let transport = FeedbackRecorder()
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        let available = 131_072 - ProductFeedbackContent().body(systemVersion: "27.0").utf8.count
        let full = String(repeating: "a", count: available)
        controller.edit { $0.text = full }
        controller.preparePreview()
        #expect(controller.preview == nil && controller.draftSaveIssue == nil)
        #expect(await controller.prepareForTermination())
        let saved = try persistedDraft(in: root)
        #expect(saved.text.utf8.count == 131_072)
        await controller.resumeAfterDeferredUpdate()
        controller.edit { $0.text += "b" }
        let first = try #require(controller.oversizedRevision)
        #expect(controller.draftSaveIssue?.contains(" 1 字节") == true)
        for _ in 0..<2 { #expect(await controller.prepareForTermination() == false) }
        #expect(controller.expanded && !controller.stopping)
        let paste = String(repeating: "中文🌱", count: 14_000) + "\n尾行"
        controller.edit { $0.text = paste }
        await controller.discardOversizedEdit(confirming: first)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        controller.copyOversizedText(to: board)
        #expect(board.string(forType: .string) == paste)
        #expect(try persistedDraft(in: root).text == saved.text)
        let current = try #require(controller.oversizedRevision)
        await controller.discardOversizedEdit(confirming: current)
        #expect(controller.content.text == full && controller.draftSaveIssue == nil)
        #expect(await controller.prepareForTermination())
        await controller.resumeAfterDeferredUpdate()
        controller.edit { $0.text = paste }
        controller.edit { $0.text = "缩短后的正文" }
        #expect(controller.oversizedRevision == nil && controller.draftSaveIssue == nil)
        #expect(await controller.prepareForTermination())
        #expect(try persistedDraft(in: root).text.hasSuffix("缩短后的正文"))
        #expect(await transport.requests.isEmpty)
    }

    @Test func previewRevealsItsStartInTheExistingClipViewAndDoesNotStealFocus() async throws {
        _ = NSApplication.shared
        for size in [NSSize(width: 360, height: 168), NSSize(width: 540, height: 760)] {
            let window = NSWindow(contentRect: .init(x: 0, y: 0, width: size.width, height: 260),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.contentView = nil; window.close() }
            let scroll = NSScrollView(frame: window.contentView!.bounds)
            window.contentView = scroll
            let document = NSView(frame: .init(x: 0, y: 0, width: size.width, height: 1400))
            scroll.documentView = document
            let anchor = FeedbackPreviewReveal.Anchor(frame: .init(origin: .init(x: 0, y: 90), size: size))
            document.addSubview(anchor)
            window.contentView?.layoutSubtreeIfNeeded()
            let clip = scroll.contentView
            clip.scroll(to: NSPoint(x: 0, y: document.bounds.height - clip.bounds.height))
            #expect(clip.documentVisibleRect.minY > anchor.frame.maxY)
            let focus = window.firstResponder
            anchor.request = 1
            anchor.schedule()
            for _ in 0..<40 where clip.documentVisibleRect.minY > anchor.frame.maxY {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(clip.documentVisibleRect.maxY >= anchor.frame.maxY - 1)
            #expect(clip.documentVisibleRect.minY <= anchor.frame.maxY - min(168, size.height))
            #expect(window.firstResponder === focus)
            clip.scroll(to: NSPoint(x: 0, y: 0))
            anchor.schedule()
            await Task.yield()
            #expect(clip.documentVisibleRect.minY == 0)
        }
    }

    @Test func loadingSavedDraftDoesNotOfferAnEditorThatDiscardsInput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedbackOpen-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let seed = try FeedbackStore(directory: root)
        var original = ProductFeedbackContent()
        original.text = "已保存的反馈草稿"
        try await seed.saveDraft(.init(kind: .problem, text: original.body(systemVersion: "27"), revision: 7))
        try await seed.closeForTesting(clean: true)
        let gate = FeedbackOpenGate(), transport = FeedbackRecorder()
        let controller = ProductFeedbackController(directory: root, appVersion: "0.0.9", systemVersion: "27",
            transport: transport, secrets: MemoryFeedbackSecrets(), openStore: { try await gate.open($0) })
        controller.expanded = true
        let opening = Task { await controller.start() }
        for _ in 0..<100 where !(await gate.started) { try await Task.sleep(for: .milliseconds(10)) }
        try #require(await gate.started)
        let (window, host) = feedbackWindow(controller)
        defer { window.close() }
        for _ in 0..<10 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        #expect(!controller.ready)
        #expect(feedbackEditors(in: host).isEmpty)
        await gate.release()
        await opening.value
        let editor = try await loadedEditor(in: host, controller: controller)
        #expect(editor.string == original.text)
        editor.insertText("继续编辑", replacementRange: NSRange(location: (editor.string as NSString).length, length: 0))
        #expect(controller.content.text == original.text + "继续编辑")
        controller.expanded = false
        #expect(await controller.prepareForTermination())
        #expect(try persistedDraft(in: root).text.hasSuffix(original.text + "继续编辑"))
        #expect(await transport.requests.isEmpty)
    }

    @Test func failedInitialStorageOpenShowsRecoveryAndPreservesTheDraftAfterRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedbackBlocked-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("not a storage directory".utf8).write(to: root)
        let transport = FeedbackRecorder()
        let controller = ProductFeedbackController(directory: root, appVersion: "0.0.9", systemVersion: "27",
            transport: transport, secrets: MemoryFeedbackSecrets())
        controller.expanded = true
        await controller.start()
        try #require(!controller.ready && controller.notice != nil)
        let (window, host) = feedbackWindow(controller)
        defer { window.close() }
        for _ in 0..<10 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        #expect(feedbackEditors(in: host).isEmpty)
        try FileManager.default.removeItem(at: root)
        let seed = try FeedbackStore(directory: root)
        var original = ProductFeedbackContent()
        original.text = "恢复后读取原草稿"
        try await seed.saveDraft(.init(kind: .suggestion, text: original.body(systemVersion: "27"), revision: 3))
        try await seed.closeForTesting(clean: true)
        await controller.start()
        let editor = try await loadedEditor(in: host, controller: controller)
        #expect(editor.string == original.text && controller.content.kind == .suggestion)
        #expect(controller.notice == nil)
        controller.expanded = false
        #expect(await controller.prepareForTermination())
        #expect(try persistedDraft(in: root).text.hasSuffix(original.text))
        #expect(await transport.requests.isEmpty)
    }

    private func feedbackWindow(_ controller: ProductFeedbackController) -> (NSWindow, NSHostingView<ProductFeedbackSettings>) {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: ProductFeedbackSettings(controller: controller))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 600, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        return (window, host)
    }

    private func feedbackEditors(in view: NSView) -> [NSTextView] {
        guard !view.isHiddenOrHasHiddenAncestor else { return [] }
        if let editor = view as? NSTextView { return editor.isEditable ? [editor] : [] }
        return view.subviews.flatMap { feedbackEditors(in: $0) }
    }

    private func loadedEditor(in host: NSView, controller: ProductFeedbackController) async throws -> NSTextView {
        for _ in 0..<100 where feedbackEditors(in: host).isEmpty {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(controller.ready)
        return try #require(feedbackEditors(in: host).first)
    }

    @Test func previewCannotHideAnUnsavedDraftAndStorageRecoveryRetriesWithoutAnotherEdit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedbackRetry-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = FeedbackRecoverableDraftStorage(), transport = FeedbackRecorder()
        let controller = ProductFeedbackController(directory: root, appVersion: "0.0.9", systemVersion: "27",
            transport: transport, secrets: MemoryFeedbackSecrets(),
            persistDraft: { draft, store in try await gate.persist(draft, store: store) })
        await controller.start()
        controller.edit { $0.text = "保持正文，恢复磁盘后自动保存。" }
        for _ in 0..<80 where controller.draftSaveIssue == nil { try await Task.sleep(for: .milliseconds(25)) }
        try #require(controller.draftSaveIssue != nil)
        controller.preparePreview()
        #expect(controller.preview != nil && controller.draftSaveIssue != nil)
        await gate.restore()
        for _ in 0..<120 where controller.draftSaveIssue != nil { try await Task.sleep(for: .milliseconds(25)) }
        #expect(controller.draftSaveIssue == nil)
        #expect(await gate.attempts >= 2)
        // FeedbackStore owns an exclusive writer lock for its lifetime. Verify
        // committed bytes through an independent read-only SQLite connection;
        // opening a second store here tests writer exclusion, not persistence.
        let persisted = try persistedDraft(in: root)
        #expect(persisted.text.hasSuffix(controller.content.text))
        #expect(await transport.requests.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    private func persistedDraft(in root: URL) throws -> FeedbackDraft {
        var rawDatabase: OpaquePointer?
        let opened = sqlite3_open_v2(root.appendingPathComponent("feedback.sqlite").path,
                                    &rawDatabase, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        defer { if let rawDatabase { sqlite3_close(rawDatabase) } }
        try #require(opened == SQLITE_OK)
        let database = try #require(rawDatabase)
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(database, "SELECT payload FROM draft WHERE id = 1", -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        try #require(prepared == SQLITE_OK)
        let stepped = sqlite3_step(statement)
        try #require(stepped == SQLITE_ROW)
        let bytes = try #require(sqlite3_column_blob(statement, 0))
        let count = Int(sqlite3_column_bytes(statement, 0))
        try #require(count > 0)
        return try JSONDecoder().decode(FeedbackDraft.self, from: Data(bytes: bytes, count: count))
    }

    @Test func updateDeferredAfterFeedbackDrainsRestoresTheEditableDraftWithoutSending() async throws {
        let transport = FeedbackRecorder()
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "合成反馈暂存" }
        #expect(await controller.prepareForTermination())
        await controller.resumeAfterDeferredUpdate()
        #expect(controller.ready && !controller.stopping && controller.content.text == "合成反馈暂存")
        controller.edit { $0.text += "继续" }
        #expect(controller.content.text == "合成反馈暂存继续")
        #expect(await transport.requests.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    private func fixture(transport: any FeedbackTransport) throws -> (URL, ProductFeedbackController) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedback-" + UUID().uuidString)
        let controller = ProductFeedbackController(directory: root, appVersion: "5.9", systemVersion: "27.0",
                                                   transport: transport, secrets: MemoryFeedbackSecrets())
        return (root, controller)
    }

    @Test func onlyBlockedFirstAttemptCanBeRetriedWithTheSameEnvelope() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = FeedbackRecorder()
        let controller = ProductFeedbackController(directory: root, appVersion: "0.0.22", systemVersion: "27",
                                                   transport: transport, secrets: FirstReadFailure())
        await controller.start()
        controller.edit { $0.text = "模拟初次读取凭据受阻" }
        controller.preparePreview()
        await controller.sendPreview()
        let record = try #require(controller.records.first)
        try #require(record.state == .blocked && record.attempts == 0)
        #expect(await transport.requests.isEmpty)
        await controller.retryUnsent(id: record.id)
        await controller.retryUnsent(id: record.id)
        let requests = await transport.requests
        try #require(requests.count == 1)
        #expect(requests[0].0 == .submit && requests[0].1 == record.id && requests[0].2 == record.bytes)
        #expect(controller.records.first?.state == .received)
    }

    @Test func openPreviewAndDraftChangesNeverSend() async throws {
        let transport = FeedbackRecorder()
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        #expect(controller.ready)
        controller.edit { $0.text = "合成反馈第一版" }
        controller.preparePreview()
        #expect(controller.preview != nil)
        controller.expanded = false
        controller.expanded = true
        #expect(controller.content.text == "合成反馈第一版")
        controller.edit { $0.text = "修改后的合成反馈" }
        #expect(controller.preview == nil)
        await controller.sendPreview()
        controller.preparePreview()
        #expect(controller.preview?.text == "修改后的合成反馈")
        #expect(await transport.requests.isEmpty)
        #expect(controller.records.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    @Test func explicitSendFreezesProductAndSubmitsOnlyOnce() async throws {
        let transport = FeedbackRecorder()
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "测试反馈"; $0.area = .windows }
        controller.preparePreview()
        let preview = try #require(controller.preview)
        await controller.sendPreview()
        await controller.sendPreview()
        let requests = await transport.requests
        #expect(requests.count == 1)
        let payload = try JSONSerialization.jsonObject(with: requests[0].2) as! [String: Any]
        #expect(Set(payload.keys) == ["schema", "id", "kind", "text", "appVersion", "createdAt"])
        #expect(payload["text"] as? String == preview.body)
        #expect(payload["appVersion"] as? String == "5.9")
        #expect(controller.records.count == 1)
        #expect(controller.records.first?.state == .received)
        #expect(controller.submissionStatus == "服务已收到反馈。")
        #expect(controller.content.text.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    @Test func foreignReceiptDoesNotBecomeReceivedAndDeletionRemainsExplicit() async throws {
        let transport = FeedbackRecorder(foreignReceipt: true)
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "合成错误回执测试" }
        controller.preparePreview()
        await controller.sendPreview()
        #expect(controller.records.first?.state == .queued)
        #expect(controller.submissionStatus?.contains("结果未确认") == true)
        #expect(controller.records.first?.attempts == 1)
        #expect(await transport.requests.count == 1)
        #expect(await controller.prepareForTermination())
    }

    @Test func draftRestartAndSharedServiceUseIndependentLocalStorage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedbackRestart-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FeedbackStore(directory: root)
        var content = ProductFeedbackContent()
        content.area = .voice
        content.text = "保留\n多行草稿"
        let value = FeedbackDraft(kind: .suggestion, text: content.body(systemVersion: "27"), revision: 2)
        try await store.saveDraft(value)
        try await store.closeForTesting(clean: true)
        let reopened = try FeedbackStore(directory: root)
        let saved = try await reopened.draft()
        #expect(saved == value)
        #expect(ProductFeedbackContent.restore(body: saved.text, kind: .suggestion).text == content.text)
        #expect(try await reopened.records().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("queue.sqlite").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("saytile.sqlite").path))
        #expect(throws: FeedbackFailure.storageUnavailable) { try FeedbackStore(directory: root) }
        try await reopened.closeForTesting(clean: true)
    }

    @Test func unavailableEndpointKeepsDraftAndDoesNotEnqueue() async throws {
        let (root, controller) = try fixture(transport: DisabledFeedbackTransport())
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "离线合成草稿" }
        controller.preparePreview()
        await controller.sendPreview()
        #expect(controller.content.text == "离线合成草稿")
        #expect(controller.records.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    @Test func interruptedDeliveryKeepsOriginalWithoutReplayOnOpenRefreshOrNewSubmission() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FeedbackStore(directory: root)
        let secrets = MemoryFeedbackSecrets()
        let engine = FeedbackEngine(store: store, secrets: secrets, transport: DisabledFeedbackTransport())
        let id = try await engine.enqueue(.init(text: "重启前已确认", revision: 1), appVersion: "0.0.20")
        let record = try #require(try await store.records().first)
        // Simulate termination after the durable attempt, before applying a receipt.
        #expect(try await store.beginAttempt(id: id, expected: .queued))
        try await store.closeForTesting(clean: false)
        let transport = FeedbackRecorder()
        let controller = ProductFeedbackController(directory: root, appVersion: "0.0.20", systemVersion: "27",
            transport: transport, secrets: secrets)
        await controller.start()
        #expect(await transport.requests.isEmpty)
        #expect(controller.records.first?.bytes == record.bytes)
        #expect(controller.records.first?.attempts == 1)
        await controller.retryUnsent(id: id)
        #expect(await transport.requests.isEmpty)
        controller.edit { $0.text = "仅发送新反馈" }
        controller.preparePreview()
        await controller.sendPreview()
        let newID = try #require(controller.records.first(where: { $0.id != id })?.id)
        await controller.refresh(id: newID)
        let requests = await transport.requests
        #expect(requests.map { $0.0 } == [.submit, .status])
        #expect(requests.allSatisfy { $0.1 == newID })
        #expect(controller.records.first(where: { $0.id == id })?.bytes == record.bytes)
        #expect(controller.records.first(where: { $0.id == id })?.attempts == 1)
        #expect(await controller.prepareForTermination())
    }

    private func requireExitBeforeReceipt(_ controller: ProductFeedbackController, _ transport: FeedbackGate) async throws {
        var allowed: Bool?
        let quitting = Task { allowed = await controller.prepareForTermination() }
        for _ in 0..<100 where allowed == nil { try await Task.sleep(for: .milliseconds(10)) }
        let early = allowed == true
        if !early { await transport.release() }
        await quitting.value
        try #require(early)
    }

    @Test func durableSendAllowsExitBeforeReceiptAndDeferredUpdateDoesNotResubmit() async throws {
        let transport = FeedbackGate()
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "等待回执的合成反馈" }
        controller.preparePreview()
        let sending = Task { await controller.sendPreview() }
        for _ in 0..<100 {
            if await transport.started { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await transport.started)
        #expect(!controller.busy)
        let id = try #require(controller.records.first?.id)
        #expect(controller.records.first?.state == .queued)
        try await requireExitBeforeReceipt(controller, transport)
        #expect(!controller.expanded)
        await controller.resumeAfterDeferredUpdate()
        #expect(await controller.prepareForTermination())
        await controller.resumeAfterDeferredUpdate()
        controller.edit { $0.text = "延后安装时继续编辑" }
        #expect(controller.submissionStatus == nil)
        #expect(controller.content.text == "延后安装时继续编辑")
        await transport.release()
        await sending.value
        for _ in 0..<100 where controller.records.first?.state != .received {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.records.map(\.id) == [id])
        #expect(controller.records.first?.state == .received)
        #expect(controller.submissionStatus == nil)
        #expect(await transport.attempts == [.submit])
        #expect(await controller.prepareForTermination())
        #expect(try persistedDraft(in: root).text.hasSuffix("延后安装时继续编辑"))
    }

    @Test func refreshDuringDeliveryWaitsForItsReceiptWithoutDuplicatingThePost() async throws {
        let transport = FeedbackGate()
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "模拟投递中的状态查询" }
        controller.preparePreview()
        let sending = Task { await controller.sendPreview() }
        for _ in 0..<100 where !(await transport.started) { try await Task.sleep(for: .milliseconds(10)) }
        try #require(await transport.started)
        let id = try #require(controller.records.first?.id)
        let refresh = Task { await controller.refresh(id: id) }
        for _ in 0..<100 where controller.refreshingID == nil { await Task.yield() }
        #expect(controller.refreshingID == id && !controller.busy)
        await controller.refresh(id: id)
        #expect(await transport.attempts == [.submit])
        await transport.release()
        await sending.value
        await refresh.value
        #expect(controller.refreshingID == nil)
        #expect(controller.submissionStatus == "服务已收到反馈。")
        #expect(await transport.attempts == [.submit, .status])
        #expect(await controller.prepareForTermination())
    }

    @Test func statusRefreshDoesNotBlockUpdateOrDraftSave() async throws {
        let transport = FeedbackGate(holding: .status)
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "已提交的本地记录" }
        controller.preparePreview()
        await controller.sendPreview()
        let id = try #require(controller.records.first?.id)
        let query = Task { await controller.refresh(id: id) }
        for _ in 0..<100 where !(await transport.started) { try await Task.sleep(for: .milliseconds(10)) }
        try #require(await transport.started)
        #expect(!controller.busy)
        #expect(controller.refreshingID == id)
        controller.edit { $0.text = "查询期间的新草稿" }
        try await requireExitBeforeReceipt(controller, transport)
        await transport.release()
        await query.value
        #expect(controller.refreshingID == nil)
        #expect(try persistedDraft(in: root).text.hasSuffix("查询期间的新草稿"))
        #expect(await transport.attempts == [.submit, .status])
    }

    @Test func cancellingUnsentFeedbackRemainsLocalAcrossReopenAndForget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FeedbackStore(directory: root)
        let secrets = MemoryFeedbackSecrets()
        let engine = FeedbackEngine(store: store, secrets: secrets, transport: DisabledFeedbackTransport())
        let id = try await engine.enqueue(.init(text: "发送前取消", revision: 1), appVersion: "0.0.20")
        try await store.closeForTesting(clean: true)
        let controller = ProductFeedbackController(directory: root, appVersion: "0.0.20", systemVersion: "27",
            transport: DisabledFeedbackTransport(), secrets: secrets)
        await controller.start()
        await controller.cancelUnsent(id: id)
        #expect(controller.records.first?.state == .cancelled)
        #expect(controller.records.first?.attempts == 0)
        #expect(controller.notice?.contains("内容未发送") == true)
        await controller.forget(id: id)
        #expect(controller.records.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    @Test func cancellingASnapshotFromBeforeDeliveryCannotRequestRemoteDeletion() async throws {
        let transport = FeedbackGate()
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "仅取消尚未发出的投递" }
        controller.preparePreview()
        let sending = Task { await controller.sendPreview() }
        for _ in 0..<100 where !(await transport.started) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await transport.started)
        let snapshot = try #require(controller.records.first)
        #expect(snapshot.attempts == 0)
        await controller.cancelUnsent(id: snapshot.id)
        let after = controller.records.first
        #expect(after?.state == .queued)
        #expect(after?.attempts == 1)
        #expect(controller.notice?.contains("申请删除") == true)
        await transport.release()
        await sending.value
        #expect(await transport.attempts == [.submit])
        #expect(controller.records.first?.state == .received)
        await controller.cancelUnsent(id: snapshot.id)
        #expect(await transport.attempts == [.submit])
        #expect(controller.records.first?.state == .received)
        #expect(await controller.prepareForTermination())
    }

    @Test func durableDeletionCanFinishAfterUpdateIsDeferred() async throws {
        let transport = FeedbackGate(holding: .delete)
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "删除测试" }
        controller.preparePreview()
        await controller.sendPreview()
        let id = try #require(controller.records.first?.id)
        let deletion = Task { await controller.delete(id: id) }
        for _ in 0..<100 where !(await transport.started) { try await Task.sleep(for: .milliseconds(10)) }
        try #require(await transport.started)
        #expect(!controller.busy && controller.records.first?.state == .deletionQueued)
        try await requireExitBeforeReceipt(controller, transport)
        await controller.resumeAfterDeferredUpdate()
        await transport.release()
        await deletion.value
        for _ in 0..<100 where controller.records.first?.state != .deleted {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(controller.records.first?.state == .deleted)
        #expect(await transport.attempts == [.submit, .delete])
        #expect(await controller.prepareForTermination())
    }

    @Test func exitDuringOpenDoesNotBlockOrLoseTheExistingDraft() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = FeedbackOpenGate()
        let seed = try FeedbackStore(directory: root)
        var saved = ProductFeedbackContent()
        saved.text = "上次保存"
        try await seed.saveDraft(.init(text: saved.body(systemVersion: "27"), revision: 2))
        try await seed.closeForTesting(clean: true)
        let controller = ProductFeedbackController(directory: root, appVersion: "0.0.20", systemVersion: "27",
            transport: DisabledFeedbackTransport(), secrets: MemoryFeedbackSecrets(),
            openStore: { try await gate.open($0) })
        let open = Task { await controller.start() }
        for _ in 0..<100 where !(await gate.started) { try await Task.sleep(for: .milliseconds(10)) }
        try #require(await gate.started)
        #expect(await controller.prepareForTermination())
        await gate.release()
        await open.value
        #expect(controller.stopping)
        #expect(!controller.expanded)
        await controller.resumeAfterDeferredUpdate()
        #expect(controller.ready && !controller.stopping && controller.content == saved)
        #expect(await controller.prepareForTermination())
        #expect(try persistedDraft(in: root).revision == 2)
    }

    @Test func onlyUnsavedEditsCanFailTheFinalDraftWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = FeedbackRecoverableDraftStorage()
        let controller = ProductFeedbackController(directory: root, appVersion: "0.0.20", systemVersion: "27",
            transport: DisabledFeedbackTransport(), secrets: MemoryFeedbackSecrets(),
            persistDraft: { draft, store in try await gate.persist(draft, store: store) })
        await controller.start()
        controller.edit { $0.text = "" }
        #expect(await controller.prepareForTermination())
        #expect(await gate.attempts == 0)
        await controller.resumeAfterDeferredUpdate()
        controller.edit { $0.text = "不能丢失" }
        #expect(await controller.prepareForTermination() == false)
        #expect(!controller.stopping && controller.expanded && controller.draftSaveIssue != nil)
        #expect(controller.content.text == "不能丢失")
        await gate.restore()
        #expect(await controller.prepareForTermination())
        #expect(try persistedDraft(in: root).text.hasSuffix("不能丢失"))
        let writes = await gate.attempts
        await controller.resumeAfterDeferredUpdate()
        #expect(await controller.prepareForTermination())
        #expect(await gate.attempts == writes)
        await controller.resumeAfterDeferredUpdate()
        controller.edit { $0.text = "" }
        #expect(await controller.prepareForTermination())
        #expect(try persistedDraft(in: root).text.isEmpty)
    }

    @Test func explicitDeletionUsesOriginalIdentityBeforeLocalRemoval() async throws {
        let transport = FeedbackRecorder()
        let (root, controller) = try fixture(transport: transport)
        defer { try? FileManager.default.removeItem(at: root) }
        await controller.start()
        controller.edit { $0.text = "合成删除测试" }
        controller.preparePreview()
        await controller.sendPreview()
        let id = try #require(controller.records.first?.id)
        await controller.forget(id: id)
        #expect(controller.records.count == 1)
        #expect(await transport.requests.count == 1)
        await controller.delete(id: id)
        #expect(controller.records.first?.state == .deleted)
        let requests = await transport.requests
        #expect(requests.count == 2)
        #expect(requests.allSatisfy { $0.1 == id })
        await controller.forget(id: id)
        #expect(controller.records.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    @Test func terminationFreezesEditsBeforeTheFinalSaveCanSuspend() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedbackExit-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = FeedbackSaveGate()
        let controller = ProductFeedbackController(directory: root, appVersion: "5.9", systemVersion: "27",
            transport: DisabledFeedbackTransport(), secrets: MemoryFeedbackSecrets(),
            persistDraft: { draft, store in try await gate.persist(draft, store: store) })
        await controller.start()
        controller.edit { $0.text = "退出前已接受的编辑" }
        let quitting = Task { await controller.prepareForTermination() }
        for _ in 0..<100 {
            if await gate.started { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await gate.started)
        #expect(controller.stopping)
        controller.edit { $0.text = "退出期间不应再接受的编辑" }
        #expect(controller.content.text == "退出前已接受的编辑")
        await gate.release()
        #expect(await quitting.value)
        #expect(await gate.saved?.text.hasSuffix("退出前已接受的编辑") == true)
    }

    @Test func failedCleanMarkerDoesNotVetoExitAndDraftRemainsDurable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedbackClean-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = FeedbackCleanFailure()
        let transport = FeedbackRecorder()
        let controller = ProductFeedbackController(directory: root, appVersion: "5.9", systemVersion: "27",
            transport: transport, secrets: MemoryFeedbackSecrets(), markClean: { store in try await gate.markClean(store) })
        await controller.start()
        controller.edit { $0.text = "退出状态写入失败测试" }
        controller.preparePreview()
        #expect(await controller.prepareForTermination())
        #expect(try persistedDraft(in: root).text.hasSuffix("退出状态写入失败测试"))
        #expect(!controller.expanded)
        #expect(controller.stopping)
        await controller.sendPreview()
        controller.edit { $0.text = "不应进入已停止的引擎" }
        #expect(controller.content.text == "退出状态写入失败测试")
        #expect(await transport.requests.isEmpty)
        #expect(await controller.prepareForTermination())
    }

    @Test func systemUpgradeKeepsAnUnsentConsentedDraftWritable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedbackVersion-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var original = ProductFeedbackContent()
        original.text = "系统升级前的未发送反馈"
        original.includeSystemVersion = true
        let store = try FeedbackStore(directory: root)
        try await store.saveDraft(FeedbackDraft(text: original.body(systemVersion: "27.0"), revision: 5))
        try await store.closeForTesting(clean: true)
        let controller = ProductFeedbackController(directory: root, appVersion: "5.9", systemVersion: "27.1",
                                                   transport: DisabledFeedbackTransport(), secrets: MemoryFeedbackSecrets())
        await controller.start()
        controller.preparePreview()
        #expect(controller.preview?.revision == 6)
        #expect(controller.preview?.body.contains("macOS=27.1") == true)
        #expect(controller.content.text == original.text)
        #expect(await controller.prepareForTermination())
        let unchanged = try persistedDraft(in: root)
        #expect(unchanged.revision == 5 && unchanged.text == original.body(systemVersion: "27.0"))
        await controller.resumeAfterDeferredUpdate()
        controller.edit { $0.text += "继续编辑" }
        #expect(await controller.prepareForTermination())
        let updated = try persistedDraft(in: root)
        #expect(updated.revision == 7 && updated.text.hasSuffix("继续编辑") && updated.text.contains("macOS=27.1"))
    }
}
#endif
