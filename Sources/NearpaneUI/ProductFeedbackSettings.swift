#if canImport(RiftletFeedback)
import AppKit
import SwiftUI
import NearpaneCore
import RiftletFeedback

private typealias ViewState<Value> = State<Value>

private extension FeedbackRecord {
    var localResult: String {
        switch state {
        case .queued, .blocked:
            return attempts == 0 ? "尚未发送，原文已保存在本机。" : "发送结果未确认，原文已保留，不会自动重发。"
        case .deletionQueued: return "删除结果未确认，不会自动重试。"
        default: return label
        }
    }
}

private extension FeedbackEngine {
    // The legacy pump also replays unrelated reports after a status query.
    // Only the ID chosen in this interaction may leave the device.
    func performOnce(_ action: FeedbackRequest, id: String, using transport: any FeedbackTransport,
                     credentials: any FeedbackSecretStorage) async throws {
        guard transport.configured,
              let record = try await store.records().first(where: { $0.id == id }) else { return }
        switch action {
        case .submit: guard record.state == .queued, record.attempts == 0 else { return }
        case .delete: guard record.state == .deletionQueued else { return }
        case .status: guard record.attempts > 0, record.state != .cancelled, record.state != .deleted else { return }
        }
        let secret: String
        do { secret = try credentials.secret(for: id, create: false) }
        catch {
            if action != .status {
                try await store.reschedule(id: id, expected: record.state, after: 0, blocked: true)
            }
            throw error
        }
        if action != .status {
            guard try await store.beginAttempt(id: id, expected: record.state) else { return }
        }
        let receipt = try await transport.perform(action, record: record, secret: secret)
        try receipt.validate(for: id)
        try await store.apply(receipt)
    }
}

private extension FeedbackStore {
    // Serialize the decision and the mutation on the same actor as
    // beginAttempt. A stale “cancel” must never enqueue a remote DELETE.
    func cancelBeforeFirstAttempt(id: String) throws -> Bool {
        guard let item = try records().first(where: { $0.id == id }),
              item.attempts == 0, item.state == .queued || item.state == .blocked else { return false }
        try requestDeletion(id: id)
        return true
    }
}

@MainActor
public final class ProductFeedbackController: ObservableObject {
    // The existing route remains a compatibility alias until the new receiver
    // is deployed against the same ledger. Do not send a frozen outbox record
    // to a new database or rewrite its body during the service migration.
    public static let endpoint = URL(string: "https://riftlet-feedback-receiver.haohongfei2001.workers.dev/v1/feedback")!

    @Published public var expanded = false
    @Published public private(set) var content = ProductFeedbackContent()
    @Published public private(set) var preview: ProductFeedbackPreview?
    @Published public private(set) var records: [FeedbackRecord] = []
    @Published public private(set) var notice: String?
    @Published public private(set) var draftSaveIssue: String?
    @Published private(set) var oversizedRevision: Int64?
    // RiftletFeedback.saveDraft counts the entire serialized body, including
    // metadata. Its local limit is independent of the stricter send limit.
    private static let draftByteLimit = 131_072
    @Published public private(set) var ready = false
    // The updater reads this flag. Only local mutations require exclusive access.
    @Published public private(set) var busy = false
    @Published public private(set) var stopping = false
    public let networkAllowed: Bool
    public let appVersion: String
    private let directory: URL
    private let systemVersion: String
    private let transport: any FeedbackTransport
    private let secrets: any FeedbackSecretStorage
    private let openStore: @Sendable (URL) async throws -> FeedbackStore
    private let persistDraft: @Sendable (FeedbackDraft, FeedbackStore) async throws -> Void
    private let markClean: @Sendable (FeedbackStore) async throws -> Void
    private var engine: FeedbackEngine?
    private var revision: Int64 = 0
    private var savedDraftRevision: Int64 = 0
    private var starting = false
    @Published private(set) var refreshingID: String?
    @Published private var submittedID: String?

    // Editing a new draft detaches it from the preceding result.
    var submissionStatus: String? {
        guard let submittedID, let record = records.first(where: { $0.id == submittedID }) else { return nil }
        switch record.state {
        case .queued where transmittingID == submittedID: return "正在发送…"
        case .received: return "服务已收到反馈。"
        case .delivered: return "反馈已送达。"
        default: return record.localResult
        }
    }
    @Published private(set) var transmittingID: String?
    private var flight: Task<Void, Never>?
    var networkInUse: Bool { transmittingID != nil || refreshingID != nil }
    private var saveTask: Task<Void, Never>?

    public convenience init(directory: URL, appVersion: String, networkAllowed: Bool) {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let transport: any FeedbackTransport
        if networkAllowed, let service = try? HTTPSFeedbackTransport(endpoint: Self.endpoint) {
            transport = service
        } else { transport = DisabledFeedbackTransport() }
        let secrets: any FeedbackSecretStorage = networkAllowed
            ? KeychainFeedbackSecrets(namespace: "com.holdsnow.nearpane.alpha") : MemoryFeedbackSecrets()
        self.init(directory: directory, appVersion: appVersion,
                  systemVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
                  transport: transport, secrets: secrets)
    }

    init(directory: URL, appVersion: String, systemVersion: String,
         transport: any FeedbackTransport, secrets: any FeedbackSecretStorage,
         openStore: @escaping @Sendable (URL) async throws -> FeedbackStore = { directory in
             try await Task.detached(priority: .utility) { try FeedbackStore(directory: directory) }.value
         },
         persistDraft: @escaping @Sendable (FeedbackDraft, FeedbackStore) async throws -> Void = { draft, store in try await store.saveDraft(draft) },
         markClean: @escaping @Sendable (FeedbackStore) async throws -> Void = { store in try await store.markClean() }) {
        self.directory = directory
        self.appVersion = appVersion
        self.systemVersion = systemVersion
        self.transport = transport
        self.secrets = secrets
        self.openStore = openStore
        self.persistDraft = persistDraft
        self.markClean = markClean
        networkAllowed = transport.configured
    }

    public func start() async {
        guard !ready, !starting, !stopping else { return }
        starting = true
        notice = nil
        defer { starting = false }
        do {
            let store = try await openStore(directory)
            let loaded = try await store.draft()
            revision = loaded.revision
            content = ProductFeedbackContent.restore(body: loaded.text, kind: ProductFeedbackKind(rawValue: loaded.kind.rawValue) ?? .problem)
            if storedDraft.text != loaded.text {
                guard revision < Int64.max - 1 else { throw FeedbackFailure.storageUnavailable }
                revision += 1
            }
            // A new system version changes the preview, not the user's saved text.
            // Enqueue writes that new revision if the user actually confirms it.
            savedDraftRevision = revision
            let active = FeedbackEngine(store: store, secrets: secrets, transport: transport)
            engine = active
            ready = true
            if stopping {
                try? await markClean(store)
                return
            }
            await refreshRecords()
        } catch { notice = "无法打开本机反馈记录。草稿尚未发送，请稍后重试。" }
    }

    public func edit(_ change: (inout ProductFeedbackContent) -> Void) {
        guard ready, !busy, !stopping, revision < Int64.max - 1 else { return }
        var updated = content
        change(&updated)
        guard updated != content else { return }
        content = updated
        submittedID = nil
        revision += 1
        preview = nil
        notice = nil
        scheduleDraftSave()
    }

    private func scheduleDraftSave() {
        saveTask?.cancel()
        let excess = storedDraft.text.utf8.count - Self.draftByteLimit
        if excess > 0 {
            oversizedRevision = revision
            draftSaveIssue = "超出本机草稿上限 \(excess) 字节，原文仅保留在当前窗口。请缩短内容，或复制后舍弃本次修改。"
            return
        }
        if oversizedRevision != nil {
            oversizedRevision = nil
            draftSaveIssue = nil
        }
        saveTask = Task { [weak self] in
            var delay = 250
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, ready, !stopping else { return }
                if await saveDraft() { return }
                // Retry the latest draft while it is still owned by the Host.
                // Previewing or leaving the page never clears a failed save.
                delay = min(5_000, max(1_000, delay * 2))
            }
        }
    }

    func copyOversizedText(to pasteboard: NSPasteboard = .general) {
        guard oversizedRevision != nil, !busy, !stopping else { return }
        let intent = ClipboardCopyIntent(board: pasteboard.name.rawValue, changeCount: pasteboard.changeCount)
        let copied = intent.finish(changeCount: pasteboard.changeCount) && ClipboardCopyIntent.writeText(content.text, to: pasteboard)
        notice = copied ? "已复制完整正文。" : "复制失败，请重试。"
    }

    func discardOversizedEdit(confirming confirmed: Int64) async {
        guard oversizedRevision == confirmed, !busy, !stopping, let engine else { return }
        busy = true
        defer { busy = false }
        // A valid save may have entered SQLite just before the oversized paste.
        await saveTask?.value
        do {
            let saved = try await engine.store.draft()
            content = ProductFeedbackContent.restore(body: saved.text,
                kind: ProductFeedbackKind(rawValue: saved.kind.rawValue) ?? .problem)
            savedDraftRevision = revision
            oversizedRevision = nil
            draftSaveIssue = nil
            notice = "已恢复上次保存的草稿。"
        } catch {
            notice = "无法读取上次保存的草稿，当前文字已保留。"
        }
    }

    public func preparePreview() {
        do { preview = try content.preview(appVersion: appVersion, systemVersion: systemVersion, revision: revision); notice = nil }
        catch ProductFeedbackError.empty { notice = "请先写下遇到的问题或建议。" }
        catch { notice = "内容过长，请缩短后再预览。" }
    }

    func returnToDraft() {
        guard !busy, !stopping else { return }
        preview = nil
    }

    public func sendPreview() async {
        guard let preview else { return }
        await sendPreview(confirming: preview)
    }

    // The button is confirmed synchronously, before its MainActor task runs.
    // Never transfer that click to a different preview prepared in the interim.
    func sendPreview(confirming preview: ProductFeedbackPreview) async {
        guard ready, networkAllowed, !busy, !stopping, !networkInUse, let engine, self.preview == preview else { return }
        let id: String
        do {
            guard preview == (try content.preview(appVersion: appVersion, systemVersion: systemVersion, revision: revision)) else {
                throw ProductFeedbackError.stalePreview
            }
            busy = true
            defer { busy = false }
            // A save already inside the store can outlive cancellation.
            // Finish it before the outbox clears this revision's local draft.
            let acceptedSave = saveTask
            saveTask = nil
            acceptedSave?.cancel()
            await acceptedSave?.value
            let draft = FeedbackDraft(kind: FeedbackKind(rawValue: preview.kind.rawValue)!, text: preview.body, revision: preview.revision)
            id = try await engine.enqueue(draft, appVersion: preview.appVersion)
            let fresh = try await engine.store.draft()
            revision = fresh.revision
            savedDraftRevision = fresh.revision
            draftSaveIssue = nil
            content = ProductFeedbackContent()
            self.preview = nil
            submittedID = id
            notice = nil
        } catch {
            notice = "反馈未完成提交，文字已保留。请检查本机记录后重试。"
            // Enqueue may have failed before its local draft write. Resume only
            // local persistence; a failed send never authorizes another send.
            scheduleDraftSave()
            return
        }
        await perform(.submit, id: id, engine: engine)
    }

    private func perform(_ action: FeedbackRequest, id: String, engine: FeedbackEngine) async {
        guard !stopping, networkAllowed, !networkInUse else { return }
        transmittingID = id
        defer { transmittingID = nil; flight = nil }
        await refreshRecords()
        guard !stopping else { return }
        let request = Task<Void, Never> { [transport, secrets] in
            // Missing receipts stay uncertain. Never infer success or initiate another POST.
            _ = try? await engine.performOnce(action, id: id, using: transport, credentials: secrets)
        }
        flight = request
        await request.value
        await refreshRecords()
    }

    public func refresh(id: String) async {
        guard networkAllowed, !busy, !stopping, refreshingID == nil,
              transmittingID == nil || flight != nil, let engine else { return }
        refreshingID = id
        defer { refreshingID = nil }
        let requestedRevision = revision
        await flight?.value
        guard !stopping, self.engine === engine, !Task.isCancelled else { return }
        let unavailable = "暂时无法取得最新回执，本机记录已保留。"
        do {
            try await engine.performOnce(.status, id: id, using: transport, credentials: secrets)
            if !stopping, self.engine === engine, revision == requestedRevision, notice == unavailable {
                notice = nil
            }
        }
        catch {
            if !stopping, self.engine === engine, revision == requestedRevision {
                notice = unavailable
            }
        }
        guard !stopping, self.engine === engine else { return }
        await refreshRecords()
    }

    func retryUnsent(id: String) async {
        guard ready, networkAllowed, !busy, !stopping, !networkInUse, let engine,
              let record = records.first(where: { $0.id == id }), record.attempts == 0,
              record.state == .blocked || record.state == .queued else { return }
        if record.state == .blocked {
            busy = true
            defer { busy = false }
            do {
                guard try await engine.store.retryUnattempted(id: id) else {
                    await refreshRecords()
                    return
                }
            } catch { notice = "反馈尚未重试，本机记录已保留。"; return }
        }
        notice = nil
        await perform(.submit, id: id, engine: engine)
    }

    func cancelUnsent(id: String) async {
        guard !busy, !stopping, let engine else { return }
        busy = true
        defer { busy = false }
        do {
            let cancelled = try await engine.store.cancelBeforeFirstAttempt(id: id)
            await refreshRecords()
            notice = cancelled
                ? "已取消投递，内容未发送。"
                : "反馈状态已变化，未取消投递。若已开始发送，请核对记录后选择“申请删除”。"
        } catch {
            notice = "尚未取消投递，请核对反馈记录后重试。"
        }
    }

    public func delete(id: String) async {
        guard !busy, !stopping, !networkInUse, networkAllowed, let engine else { return }
        do {
            busy = true
            defer { busy = false }
            try await engine.store.requestDeletion(id: id)
            await refreshRecords()
            notice = records.first(where: { $0.id == id })?.state == .cancelled
                ? "已取消投递，内容未发送。" : "删除状态将显示在这条反馈下方。"
        }
        catch { notice = "删除申请尚未完成，本机记录和原状态已保留。"; return }
        await perform(.delete, id: id, engine: engine)
    }

    public func forget(id: String) async {
        guard !busy, !stopping, let engine else { return }
        busy = true
        defer { busy = false }
        do { try await engine.forgetResolved(id: id); notice = nil }
        catch { notice = "本机记录尚未移除，请稍后重试。" }
        await refreshRecords()
    }

    public func prepareForTermination() async -> Bool {
        guard !busy else { expanded = true; notice = "正在保存反馈更改，请稍后退出。"; return false }
        guard oversizedRevision == nil else { expanded = true; return false }
        // Freeze edits before any await. An accepted save may already be inside
        // SQLite when its task is cancelled, so join it before the final flush.
        stopping = true
        let acceptedSave = saveTask
        saveTask = nil
        acceptedSave?.cancel()
        await acceptedSave?.value
        guard await saveDraft() else {
            stopping = false; expanded = true
            scheduleDraftSave()
            return false
        }
        if let engine {
            // An in-flight receipt may finish independently. Never resume an interrupted POST.
            try? await markClean(engine.store)
        }
        return true
    }

    /// A fresh capture or window action can defer the updater after the feedback store drained.
    public func resumeAfterDeferredUpdate() async {
        guard stopping else { return }
        stopping = false
        if engine == nil && expanded && !starting { await start() }
        else if engine != nil { await refreshRecords() }
    }

    private func saveDraft() async -> Bool {
        guard ready, let engine, savedDraftRevision != revision else { return true }
        let draft = storedDraft
        do {
            try await persistDraft(draft, engine.store)
            savedDraftRevision = max(savedDraftRevision, draft.revision)
            if savedDraftRevision >= revision { draftSaveIssue = nil }
            return true
        } catch {
            if draft.revision == revision, savedDraftRevision < revision {
                draftSaveIssue = "草稿尚未保存，正在重试。请暂时不要退出 Nearpane。"
            }
            return false
        }
    }

    private var storedDraft: FeedbackDraft {
        let text = content.text.isEmpty && content.area == .general && !content.includeSystemVersion
            ? "" : content.body(systemVersion: systemVersion)
        return FeedbackDraft(kind: FeedbackKind(rawValue: content.kind.rawValue)!, text: text, revision: revision)
    }

    private func refreshRecords() async {
        do { records = try await engine?.store.records() ?? [] }
        catch { notice = "无法读取反馈状态，原记录仍保留。" }
    }
}

public struct ProductFeedbackSettings: View {
    @ObservedObject private var controller: ProductFeedbackController
    @ViewState private var deletionID: String?
    @ViewState private var discardRevision: Int64?
    @ViewState private var revealPreview: UInt64 = 0
    @ViewState private var revealDraft: UInt64 = 0
    @FocusState private var editingDraft: Bool
    @ViewState private var showingRawBody = false

    public init(controller: ProductFeedbackController) { self.controller = controller }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FeedbackDisclosure(expanded: $controller.expanded)
                .frame(maxWidth: .infinity, alignment: .leading)
            if controller.expanded {
                feedbackContent
                    .task { await controller.start() }
            }
        }
        .confirmationDialog("申请删除这条反馈？",
                            isPresented: Binding(get: { deletionID != nil }, set: { if !$0 { deletionID = nil } }),
                            presenting: deletionID) { id in
            Button("申请删除", role: .destructive) {
                Task { await controller.delete(id: id) }
            }
        } message: { id in
            Text("反馈编号 · \(id)\n已送达的副本需要维护人员处理。服务确认删除后，可另行移除本机记录。")
        }
    }

    @ViewBuilder
    private var feedbackContent: some View {
        if controller.ready {
            editor
        } else if let notice = controller.notice {
            VStack(alignment: .leading, spacing: 8) {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                Button("重新打开反馈记录") { Task { await controller.start() } }
                    .accessibilityIdentifier("np.feedback.retry-open")
            }
        } else {
            // The saved draft must be read before presenting an editor. An
            // editable empty placeholder silently lost input while start()
            // was still loading, or after the local store failed to open.
            ProgressView("正在打开反馈…")
                .accessibilityIdentifier("np.feedback.loading")
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("发送到 Nearpane 的私有反馈中心，无需 GitHub 账号。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Picker("类型", selection: Binding(get: { controller.content.kind }, set: { value in controller.edit { $0.kind = value } })) {
                    ForEach(ProductFeedbackKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("模块", selection: Binding(get: { controller.content.area }, set: { value in controller.edit { $0.area = value } })) {
                    ForEach(controller.content.area.choices, id: \.self) { Text($0.label).tag($0) }
                }
            }
            TextEditor(text: Binding(get: { controller.content.text }, set: { value in controller.edit { $0.text = value } }))
                .focused($editingDraft)
                .frame(minHeight: 90, maxHeight: 140)
                .accessibilityLabel("反馈内容").accessibilityIdentifier("np.feedback.text")
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.separator))
                .background(FeedbackPreviewReveal(request: revealDraft))
            Toggle("附上 macOS 版本", isOn: Binding(get: { controller.content.includeSystemVersion }, set: { value in controller.edit { $0.includeSystemVersion = value } }))
            Text("只发送预览中的文字、Nearpane 版本及反馈编号。请避免填写私人内容。截图、录音、文档、路径和日志不会自动附上。")
                .font(.caption).foregroundStyle(.secondary)
            FeedbackAction(title: "预览将发送的内容", identifier: "np.feedback.preview") {
                showingRawBody = false
                controller.preparePreview()
                revealPreview &+= 1
            }
            if let preview = controller.preview {
                previewContent(preview)
                    .background(FeedbackPreviewReveal(request: revealPreview))
            }
            if !controller.networkAllowed { Text("当前隔离环境只保存本机草稿。反馈发送已停用。").font(.caption) }
            if let notice = controller.notice ?? controller.submissionStatus {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                    .background(FeedbackPreviewReveal(request: controller.preview == nil ? revealPreview : 0))
            }
            if controller.preview == nil { draftWarning }
            if !controller.records.isEmpty {
                DisclosureGroup("反馈记录（\(controller.records.count)）") {
                    ForEach(controller.records, id: \.id) { record in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(record.created, style: .date).font(.caption)
                            Text(controller.transmittingID == record.id ? "正在处理…" : record.localResult).font(.callout)
                            DisclosureGroup("查看内容") {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(record.envelope.text)
                                    Text("反馈编号 · \(record.id)")
                                        .foregroundStyle(.secondary)
                                        .accessibilityIdentifier("np.feedback.receipt-id")
                                }.font(.caption).textSelection(.enabled)
                            }
                            HStack {
                                if record.state == .cancelled || record.state == .deleted {
                                    Button("移除本机记录") { Task { await controller.forget(id: record.id) } }
                                } else if controller.transmittingID != record.id {
                                    if (record.state == .blocked || record.state == .queued) && record.attempts == 0 {
                                        Button("重新发送") { Task { await controller.retryUnsent(id: record.id) } }
                                            .disabled(!controller.networkAllowed || controller.busy || controller.networkInUse)
                                            .accessibilityIdentifier("np.feedback.retry-unsent")
                                    } else {
                                        Button(controller.refreshingID == record.id ? "正在查询…" : "刷新状态") {
                                            Task { await controller.refresh(id: record.id) }
                                        }.disabled(!controller.networkAllowed || controller.refreshingID != nil)
                                    }
                                    if record.attempts == 0 && (record.state == .queued || record.state == .blocked) {
                                        Button("取消投递") { Task { await controller.cancelUnsent(id: record.id) } }
                                    } else if record.state != .deletionPending {
                                        Button(record.state == .deletionBlocked || record.state == .deletionQueued ? "重试删除申请" : "申请删除") {
                                            deletionID = record.id
                                        }.disabled(!controller.networkAllowed || controller.networkInUse)
                                    }
                                }
                            }
                            Divider()
                        }
                    }
                }
            }
        }.disabled(controller.busy || controller.stopping)
    }

    @ViewBuilder private var draftWarning: some View {
        if let issue = controller.draftSaveIssue {
            Text(issue).font(.callout).foregroundStyle(.secondary)
                .accessibilityIdentifier("np.feedback.draft-save-issue")
            if let revision = controller.oversizedRevision {
                HStack {
                    Button("复制全文") { controller.copyOversizedText() }
                    Button("舍弃本次修改") { discardRevision = revision }
                        .confirmationDialog("舍弃未保存的修改并恢复上次保存的草稿？",
                            isPresented: Binding(get: { discardRevision != nil }, set: { if !$0 { discardRevision = nil } }),
                            presenting: discardRevision) { confirmed in
                                Button("舍弃修改", role: .destructive) {
                                    Task { await controller.discardOversizedEdit(confirming: confirmed) }
                                }
                                Button("取消", role: .cancel) {}
                            }
                }
            }
        }
    }

    private func previewContent(_ preview: ProductFeedbackPreview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // Keep confirmation and the beginning of the frozen text together.
            // Trailing alignment also keeps a second click at the preview
            // button's original location away from the send action.
            HStack {
                Text("发送预览").font(.headline)
                Spacer()
                FeedbackAction(title: "继续编辑", identifier: "np.feedback.edit") {
                    controller.returnToDraft()
                    showingRawBody = false
                    revealDraft &+= 1
                    editingDraft = true
                }
                FeedbackAction(title: controller.busy ? "正在处理…" : "确认发送反馈", identifier: "np.feedback.send") {
                    Task { await controller.sendPreview(confirming: preview) }
                }.disabled(!controller.networkAllowed || controller.networkInUse)
            }
            draftWarning
            Text("Nearpane \(preview.appVersion) · \(preview.kind.label) · \(preview.area.label) · \(preview.systemVersion.map { "附上 macOS " + $0 } ?? "不附上 macOS 版本")")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(showingRawBody ? "返回发送预览" : "查看发送原文") { showingRawBody.toggle() }
                .buttonStyle(.link).accessibilityIdentifier("np.feedback.raw")
            FeedbackPreviewText(text: showingRawBody ? preview.body : preview.text, raw: showingRawBody)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A grouped form may merge SwiftUI's nested button and text AX nodes.
/// Publish the actual operable controls and selectable text, without proxies.
private struct FeedbackAction: NSViewRepresentable {
    let title: String
    let identifier: String
    let action: () -> Void

    func makeNSView(context: Context) -> NativeActionButton.Button {
        let button = NativeActionButton.Button(frame: .zero)
        button.isBordered = true
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.imagePosition = .noImage
        button.setAccessibilityElement(true)
        button.setAccessibilityRole(.button)
        button.setAccessibilityIdentifier(identifier)
        return button
    }

    func updateNSView(_ button: NativeActionButton.Button, context: Context) {
        button.title = title
        button.setAccessibilityLabel(title)
        button.isEnabled = context.environment.isEnabled
        button.operation = { _ in action(); return true }
    }
}

private struct FeedbackPreviewText: NSViewRepresentable {
    let text: String
    let raw: Bool

    func makeNSView(context: Context) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = true
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setAccessibilityElement(true)
        label.setAccessibilityRole(.staticText)
        label.setAccessibilityIdentifier("np.feedback.preview-text")
        return label
    }

    func updateNSView(_ label: NSTextField, context: Context) {
        label.font = raw ? .monospacedSystemFont(ofSize: 11, weight: .regular) : .systemFont(ofSize: 12)
        if label.stringValue != text { label.stringValue = text }
        label.setAccessibilityValue(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0, let cell = nsView.cell else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: CGFloat.greatestFiniteMagnitude)
        return CGSize(width: width, height: ceil(cell.cellSize(forBounds: bounds).height))
    }
}

/// A native, full-width button gives the chevron, title and remaining space
/// the same mouse, keyboard and accessibility action inside a grouped Form.
private struct FeedbackDisclosure: NSViewRepresentable {
    @Binding var expanded: Bool

    func makeNSView(context: Context) -> Control {
        let button = Control(frame: .zero)
        button.setButtonType(.momentaryChange)
        button.title = "反馈与建议"
        button.font = .systemFont(ofSize: NSFont.systemFontSize)
        button.isBordered = false
        button.imagePosition = .imageLeft
        button.alignment = .left
        button.setAccessibilityIdentifier("np.feedback.open")
        button.setAccessibilityLabel(button.title)
        button.target = button
        button.action = #selector(Control.toggle)
        return button
    }

    func updateNSView(_ button: Control, context: Context) {
        button.isEnabled = context.environment.isEnabled
        button.expansion = $expanded
        button.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        button.setAccessibilityValue(expanded ? "已展开" : "已收起")
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Control, context: Context) -> CGSize? {
        let size = nsView.intrinsicContentSize
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? size.width
        return CGSize(width: max(size.width, width), height: max(32, size.height))
    }

    final class Control: NSButton {
        var expansion: Binding<Bool> = .constant(false)
        @objc func toggle() { expansion.wrappedValue.toggle() }

        override func keyDown(with event: NSEvent) {
            guard isEnabled, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else {
                super.keyDown(with: event)
                return
            }
            // Scoped to this responder. Never install a window-wide shortcut
            // that could intercept a Return or space in the feedback editor.
            switch event.keyCode {
            case 36, 49, 76: if !event.isARepeat { performClick(nil) }
            case 123: expansion.wrappedValue = false
            case 124: expansion.wrappedValue = true
            default: super.keyDown(with: event)
            }
        }
    }
}

/// The scrolling form belongs to the host. Reveal the inserted preview through
/// its enclosing native clip view, without taking keyboard focus or creating
/// a nested scroll view. Long previews start with the title and first lines.
struct FeedbackPreviewReveal: NSViewRepresentable {
    let request: UInt64

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        view.request = request
        view.schedule()
    }

    final class Anchor: NSView {
        var request: UInt64 = 0
        private var revealed: UInt64 = 0
        private var queued = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); schedule() }
        override func layout() { super.layout(); schedule() }

        func schedule() {
            guard request != 0, request != revealed, !queued else { return }
            queued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // The grouped form can publish a row before assigning its
                // final document height. Resolve that layout before scrolling.
                window?.contentView?.layoutSubtreeIfNeeded()
                queued = false
                guard request != 0, request != revealed, window != nil, bounds.height > 0,
                      let clip = enclosingScrollView?.contentView, clip.bounds.height > 0 else { return }
                let height = min(bounds.height, max(1, clip.documentVisibleRect.height - 24))
                let top = isFlipped ? bounds.minY : bounds.maxY - height
                revealed = request
                _ = scrollToVisible(NSRect(x: bounds.midX, y: top - 8, width: 1, height: height + 16))
            }
        }
    }
}
#endif
