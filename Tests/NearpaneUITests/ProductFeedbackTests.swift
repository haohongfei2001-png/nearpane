#if canImport(RiftletFeedback)
import Foundation
import AppKit
import SwiftUI
import Testing
import CSQLite
import RiftletFeedback
import NearpaneCore
@testable import NearpaneUI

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
    private var pending: CheckedContinuation<FeedbackReceipt, Never>?
    private var pendingID: String?
    private(set) var started = false

    func perform(_ action: FeedbackRequest, record: FeedbackRecord, secret: String) async throws -> FeedbackReceipt {
        started = true
        pendingID = record.id
        return await withCheckedContinuation { pending = $0 }
    }

    func release() {
        guard let pending, let pendingID else { return }
        self.pending = nil
        pending.resume(returning: FeedbackReceipt(id: pendingID))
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

@Suite("Nearpane private feedback")
@MainActor
struct ProductFeedbackUITests {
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

    @Test func acceptedSendBlocksExitUntilReceiptIsPersisted() async throws {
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
        #expect(await controller.prepareForTermination() == false)
        #expect(controller.expanded)
        await transport.release()
        await sending.value
        #expect(controller.records.first?.state == .received)
        #expect(await controller.prepareForTermination())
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

    @Test func failedCleanMarkerKeepsSendingBlockedUntilExitRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NearpaneFeedbackClean-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = FeedbackCleanFailure()
        let transport = FeedbackRecorder()
        let controller = ProductFeedbackController(directory: root, appVersion: "5.9", systemVersion: "27",
            transport: transport, secrets: MemoryFeedbackSecrets(), markClean: { store in try await gate.markClean(store) })
        await controller.start()
        controller.edit { $0.text = "退出状态写入失败测试" }
        controller.preparePreview()
        #expect(await controller.prepareForTermination() == false)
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
    }
}
#endif
