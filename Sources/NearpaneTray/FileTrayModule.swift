import AppKit
import CoreTransferable
import NearpaneCore
import Observation
import RiftletAdapters
import SwiftUI
import UniformTypeIdentifiers

private typealias FileBoardState<Value> = State<Value>

/// Independent product lifecycle over the existing saved file directory.
/// Starting this board never starts screenshot capture or browser observation.
@MainActor @Observable
public final class FileTrayModule: HostModule {
    @ObservationIgnored private let store: any TrayFileStorage
    @ObservationIgnored private let dropURLTimeout: Duration
    @ObservationIgnored private let archiveIndex = FileArchiveIndex()
    @ObservationIgnored private var archiveDrag: (id: DragSession.ID, origin: FileArchiveDragOrigin)?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var pending: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var readRevision: UInt64 = 0
    @ObservationIgnored private var downloadCollection: DownloadFileCollection?
    @ObservationIgnored private var downloadsStopping: Task<Void, Never>?
    @ObservationIgnored private var downloadsGeneration: UInt64 = 0
    @ObservationIgnored private var downloadObservers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private let downloadsDirectory: URL?
    @ObservationIgnored private let downloadQuietInterval: TimeInterval
    @ObservationIgnored private let attachmentService: (any SavedFileAttaching)?
    @ObservationIgnored private var attachmentTasks: [UUID: (file: UUID, task: Task<SavedFileAttachmentOutcome, Error>)] = [:]
    @ObservationIgnored public var attachmentPermissionRequired: (() -> Void)?
    @ObservationIgnored private var latestAttachment: (request: UUID, file: SavedTrayFile)?
    // Every click has its own operation. Only the newest click for a copy
    // owns its progress indicator, even if an older delivery is still settling.
    private var attachmentRequests: [UUID: UUID] = [:]
    private(set) var attachmentIssues: [UUID: String] = [:]
    private(set) var attachmentProgress: [UUID: SavedFileAttachmentProgress] = [:]
    private var confirmedRequests: [UUID: UUID] = [:]
    var attachingFileIDs: Set<UUID> { Set(attachmentRequests.keys) }
    var confirmedFileIDs: Set<UUID> { Set(confirmedRequests.keys) }
    private(set) var attachmentFeedback: String?
    var confirmedFileID: UUID? {
        guard let file = latestAttachment?.file.id, confirmedRequests[file] != nil else { return nil }
        return file
    }
    private var attachmentNeedsAttention = false
    @ObservationIgnored private var clearConfirmations: [UUID: Task<Void, Never>] = [:]
    private(set) var attachments = 0
    private(set) var files: [SavedTrayFile] = []
    private(set) var archivedFiles: [SavedTrayFile] = [] {
        didSet {
            // Re-reading the same inventory must not invalidate the mounted
            // archive rows or their active gestures. Read diagnostics update
            // independently, even when the file records have not changed.
            if archivedFiles != oldValue { archiveRevision &+= 1 }
        }
    }
    private(set) var archiveRevision: UInt64 = 0
    /// Successful user imports, independent of passive archive reads. A view
    /// can observe this revision without treating startup history as an arrival.
    public private(set) var importedFilesRevision: UInt64 = 0
    public private(set) var lastImportedFileIDs: [UUID] = []
    public private(set) var active = false
    private(set) var imports = 0
    private(set) var mutations = 0
    @ObservationIgnored var moveSavedFileToTrash: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
    private(set) var importIssue: String?
    private(set) var readIssue: String?
    private(set) var mutationIssue: String?
    // Order actions when the user starts them. A delayed completion cannot
    // take over the feedback slot of a later request or a new board session.
    private var actionRevision: UInt64 = 0
    private var importRevision: UInt64 = 0
    private var mutationRevision: UInt64 = 0
    private var pendingImport: UInt64?
    var showingImportProgress: Bool {
        pendingImport == actionRevision || (imports > 0 && feedback == nil)
    }
    var issue: String? {
        let latest = importRevision > mutationRevision ? (importIssue ?? mutationIssue) : (mutationIssue ?? importIssue)
        return latest ?? readIssue ?? downloadsIssue
    }
    // The archive retains the most recent delivery result. The compact tray
    // reserves space only for actionable problems; progress and successful
    // handoffs stay on the original tile, even during automatic collection.
    var feedback: String? { (attachmentNeedsAttention ? attachmentFeedback : nil) ?? issue }

    private func beginAction() {
        actionRevision &+= 1
        clearAttachmentFeedback()
    }
    private func clearAttachmentFeedback() {
        attachmentNeedsAttention = false
        latestAttachment = nil
        attachmentFeedback = nil
    }
    private func clearConfirmation(for id: UUID) {
        clearConfirmations.removeValue(forKey: id)?.cancel()
        confirmedRequests[id] = nil
    }
    private func beginImport() -> UInt64 {
        beginAction()
        importRevision = actionRevision
        pendingImport = actionRevision
        importIssue = nil
        imports += 1
        return actionRevision
    }
    private func beginMutation() -> UInt64 {
        beginAction()
        mutationRevision = actionRevision
        mutationIssue = nil
        needsFileRefresh = false
        mutations += 1
        return actionRevision
    }
    public private(set) var preferencesIssue: String?
    public private(set) var fileDisplaySeconds: TimeInterval?
    public private(set) var collectDownloads = false
    public private(set) var downloadsIssue: String?
    public private(set) var downloadsPermissionRequired = false
    public private(set) var downloadsAreObserved = false
    public let savedFilesDirectory: URL
    /// The latest four define the resting viewport, never the scroll range.
    var visibleFiles: [SavedTrayFile] { Array(files.prefix(4)) }
    var scrollFiles: ReversedCollection<[SavedTrayFile]> { (active ? archivedFiles : []).reversed() }
    var leadingHalfRow: Bool {
        // Align the first resting item to a row boundary, including when
        // expiration leaves one or three unexpired items at the newest end.
        let earlier = archivedFiles.count - min(4, files.count)
        return active && earlier > 0 && !earlier.isMultiple(of: 2)
    }
    var hasOnlyHistory: Bool { active && files.isEmpty && !archivedFiles.isEmpty }
    public var visibleIDs: [UUID] { files.map(\.id) }
    public var rowCount: Int {
        if files.count > 2 { return 2 }
        return !files.isEmpty || hasOnlyHistory ? 1 : 0
    }
    public var feedbackHeight: Double { imports > 0 || feedback != nil ? 40 : 0 }
    public var isBusy: Bool { imports > 0 || mutations > 0 || attachments > 0 }
    public var sidebarHasContent: Bool { active && !files.isEmpty }
    public var sidebarInUse: Bool { active && isBusy }

    public convenience init(existingRoot: URL, productAttachments: Bool = false) {
        self.init(store: TrayFileStore(root: existingRoot), attachmentService: productAttachments ? SavedFileAttachmentService() : nil)
    }
    init(store: any TrayFileStorage, downloadsDirectory: URL? = nil, downloadQuietInterval: TimeInterval = 2,
         attachmentService: (any SavedFileAttaching)? = nil, dropURLTimeout: Duration = DroppedFileURLs.timeout) {
        self.store = store
        self.dropURLTimeout = dropURLTimeout
        self.attachmentService = attachmentService
        self.downloadsDirectory = downloadsDirectory ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        self.downloadQuietInterval = downloadQuietInterval
        savedFilesDirectory = store.root
        fileDisplaySeconds = nil
        let preferencesRoot = store.root.deletingLastPathComponent()
        // A new file board has no automatic expiry. Explicit settings from the
        // former combined tray retain their original duration, including nil.
        if FileManager.default.fileExists(atPath: preferencesRoot.appendingPathComponent(TrayDisplayPreferences.filename).path) {
            do {
                let preferences = try TrayDisplayPreferences.load(in: preferencesRoot)
                fileDisplaySeconds = preferences.fileSeconds
                collectDownloads = preferences.collectDownloads
            }
            catch { preferencesIssue = "文件显示时间暂时无法读取，原设置已保留。" }
        }
    }
    public func start() throws {
        guard !active else { return }
        active = true
        publishVisibleFiles()
        // An explicit refresh can start before this queued startup task runs.
        // Never let that redundant read invalidate the caller's awaited result.
        let initialRead = readRevision, session = generation
        Task {
            guard active, session == generation, readRevision == initialRead else { return }
            await refresh()
        }
        startDownloads()
        attachmentService?.prepare()
    }
    deinit {
        for clear in clearConfirmations.values { clear.cancel() }
        expiry?.cancel()
        for entry in attachmentTasks.values { entry.task.cancel() }
        for (center, observer) in downloadObservers { center.removeObserver(observer) }
        let collection = downloadCollection
        Task { await collection?.stop() }
    }
    public func stop() {
        archiveDrag = nil
        active = false; generation &+= 1; expiry?.cancel(); expiry = nil; files = []
        stopDownloads()
        for entry in attachmentTasks.values { entry.task.cancel() }
        beginAction()
        attachmentRequests.removeAll()
        attachmentIssues.removeAll()
        attachmentProgress.removeAll()
        for clear in clearConfirmations.values { clear.cancel() }
        clearConfirmations.removeAll()
        confirmedRequests.removeAll()
        importRevision = actionRevision
        mutationRevision = actionRevision
        pendingImport = nil
        importIssue = nil
        mutationIssue = nil
        needsFileRefresh = false
    }
    public func suspend() { stop() }
    public func resume() throws { try start() }
    public func perform(_ action: ModuleAction) throws { Task { await refresh() } }
    public func snapshot() throws -> ModuleProjection { .init(message: "File board") }
    public func finishStopping() async {
        await downloadsStopping?.value
        if isBusy { await withCheckedContinuation { pending.append($0) } }
    }

    func attach(_ file: SavedTrayFile, eventUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard active else { return }
        guard archivedFiles.contains(file) else {
            // A context menu may outlive the row it refers to. Never redirect
            // that click to a replacement with the same UUID and filename.
            beginAction()
            attachmentNeedsAttention = true
            attachmentFeedback = "“\(file.url.lastPathComponent)”已移动或更改，请重新选择。"
            return
        }
        let request = UUID(), token = generation
        beginAction()
        latestAttachment = (request, file)
        clearConfirmation(for: file.id)
        attachmentRequests[file.id] = request
        attachmentIssues[file.id] = nil
        let progress = SavedFileAttachmentProgress()
        attachmentProgress[file.id] = progress
        attachmentFeedback = "正在附加“\(file.url.lastPathComponent)”…"
        do {
            guard let attachmentService else { throw WebAdapterError.programUnavailable }
            // Freeze the receiver synchronously with this action, before any
            // source hashing, asynchronous file read or later user navigation.
            let operation = try attachmentService.attach(file, root: savedFilesDirectory,
                                                         eventUptime: eventUptime, progress: progress)
            attachmentTasks[request] = (file.id, operation)
            attachments += 1
            Task {
                defer {
                    attachmentTasks[request] = nil
                    attachments -= 1
                    resumeWaiters()
                }
                do {
                    let outcome = try await operation.value
                    guard active, token == generation else { return }
                    finishAttachment(request, file: file, message: outcome.message,
                                     needsAttention: outcome != .submitted, confirmed: outcome == .submitted)
                } catch {
                    guard active, token == generation else { return }
                    reportAttachmentError(error, file: file, request: request)
                }
            }
        } catch { reportAttachmentError(error, file: file, request: request) }
    }

    func cancelAttachment(_ file: SavedTrayFile, expecting expected: SavedFileAttachmentProgress? = nil) {
        guard archivedFiles.contains(file), let request = attachmentRequests[file.id],
              let operation = attachmentTasks[request],
              let progress = attachmentProgress[file.id], expected == nil || expected === progress,
              progress.requestCancellation() else { return }
        operation.task.cancel()
        if latestAttachment?.request == request {
            attachmentFeedback = "正在取消“\(file.url.lastPathComponent)”的附加…"
        }
    }

    // The shared notice belongs to the latest user action. An earlier failure
    // or success still belongs to its own copy, unless retried or removed.
    private func finishAttachment(_ request: UUID, file: SavedTrayFile, message: String,
                                  needsAttention: Bool, confirmed: Bool = false) {
        guard attachmentRequests[file.id] == request else { return }
        attachmentRequests[file.id] = nil
        attachmentProgress[file.id] = nil
        attachmentIssues[file.id] = needsAttention ? message : nil
        if confirmed {
            confirmedRequests[file.id] = request
            clearConfirmations[file.id] = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self, self.confirmedRequests[file.id] == request else { return }
                self.confirmedRequests[file.id] = nil
                self.clearConfirmations[file.id] = nil
            }
        }
        if latestAttachment?.request == request {
            attachmentNeedsAttention = needsAttention
            attachmentFeedback = "“\(file.url.lastPathComponent)”" + message
        }
    }

    private func reportAttachmentError(_ error: Error, file: SavedTrayFile, request: UUID) {
        guard attachmentRequests[file.id] == request else { return }
        let notice: String
        switch error {
        case SavedFileAttachmentError.permissionDenied, WebAdapterError.nativeEventFailed(-1743):
            notice = "请在系统设置「隐私与安全性 → 自动化」中允许 Nearpane 控制当前浏览器。"
            if latestAttachment?.request == request { attachmentPermissionRequired?() }
        case SavedFileAttachmentError.permissionUnconfirmed, WebAdapterError.nativeEventFailed(-1744):
            notice = "未能确认浏览器权限。请回到目标草稿后再点文件，也可直接拖入。"
        case WebAdapterError.nativeSelectionChanged, WebAdapterError.captureSuperseded:
            notice = "目标草稿已切换。请回到要接收文件的草稿后再点一次。"
        case WebAdapterError.nativeEventFailed(12):
            notice = "请在浏览器「查看 → 开发者」中允许 Apple 事件中的 JavaScript，再点击文件。"
        case WebAdapterError.browserNotFrontmost:
            notice = "请打开要接收文件的 Chrome 或 Microsoft Edge 草稿，再点击文件。"
        case WebAdapterError.programUnavailable:
            notice = "附加组件暂时无法读取，文件已保留，可拖出使用。"
        case SavedFileAttachmentError.fileTooLarge:
            notice = "当前草稿每个文件最多支持 512 MB，文件已保留。"
        case SavedFileAttachmentError.fileUnavailable:
            notice = "保存副本暂时无法读取，请检查文件后再点击。"
            Task { await refresh() }
        case let cause where DownloadFileCollection.isMissing(cause):
            notice = "保存副本已移动或找不到，请重新选择文件。"
            Task { await refresh() }
        case is TrayFileSourceChanged:
            notice = "保存副本已变化，请核对文件后再点击。"
            Task { await refresh() }
        case is CancellationError:
            notice = "此次附加已取消，文件已保留。"
        default:
            notice = "这次未能附加，文件已保留，可直接重试。"
        }
        finishAttachment(request, file: file, message: notice, needsAttention: !(error is CancellationError))
    }

    public func setCollectDownloads(_ enabled: Bool) {
        guard enabled != collectDownloads else { return }
        do {
            let parent = savedFilesDirectory.deletingLastPathComponent()
            var preferences = try TrayDisplayPreferences.load(in: parent)
            preferences.collectDownloads = enabled
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try preferences.save(in: parent)
            collectDownloads = enabled
            preferencesIssue = nil
            if enabled { startDownloads() } else { stopDownloads() }
        } catch { preferencesIssue = "自动收录设置未能保存，原设置已保留。" }
    }

    public func retryDownloads() {
        guard active, collectDownloads else { return }
        if let downloadCollection { Task { await downloadCollection.resume(retryFailures: true) } }
        else { startDownloads() }
    }

    private func startDownloads() {
        guard active, collectDownloads, downloadCollection == nil else { return }
        guard let directory = downloadsDirectory else {
            downloadsIssue = "下载文件夹暂时不可用，恢复后可重试。"; return
        }
        let token = downloadsGeneration
        let collection = DownloadFileCollection(directory: directory, savedFiles: savedFilesDirectory,
            quietInterval: downloadQuietInterval,
            importFiles: { [weak self] files in
                await self?.importDownloads(files, token: token) ?? [:]
            }, stateChanged: { [weak self] state in
                await self?.updateDownloads(state, token: token)
            })
        downloadCollection = collection
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
                               (NotificationCenter.default, NSApplication.didBecomeActiveNotification)] {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.active, self.collectDownloads,
                          self.downloadsGeneration == token else { return }
                    await self.downloadCollection?.resume()
                }
            }
            downloadObservers.append((center, observer))
        }
        Task { await collection.start() }
    }

    private func stopDownloads() {
        downloadsGeneration &+= 1
        for (center, observer) in downloadObservers { center.removeObserver(observer) }
        downloadObservers = []
        let previous = downloadsStopping, collection = downloadCollection
        downloadCollection = nil
        downloadsIssue = nil; downloadsPermissionRequired = false; downloadsAreObserved = false
        downloadsStopping = Task {
            await previous?.value
            await collection?.stop()
        }
    }

    private func updateDownloads(_ state: DownloadCollectionState, token: UInt64) {
        guard active, collectDownloads, token == downloadsGeneration else { return }
        downloadsPermissionRequired = state == .accessDenied
        switch state {
        case .watching: downloadsAreObserved = true; downloadsIssue = nil
        case .accessDenied:
            downloadsAreObserved = false; downloadsIssue = "无法访问下载文件夹，请在系统设置中允许 Nearpane 访问。"
        case .unavailable:
            downloadsAreObserved = false; downloadsIssue = "下载文件夹暂时不可用，恢复后将继续收录新文件。"
        case .saveFailed(let issue): downloadsAreObserved = true; downloadsIssue = issue
        }
    }

    private func importDownloads(_ files: [DownloadFile], token: UInt64) async -> [TrayFileFingerprint.Identity: DownloadImportResult] {
        guard active, collectDownloads, token == downloadsGeneration else { return [:] }
        imports += 1
        defer { finishImport() }
        let acceptedGeneration = generation
        var imported: [UUID] = []
        var results: [TrayFileFingerprint.Identity: DownloadImportResult] = [:]
        for file in files {
            guard active, collectDownloads, token == downloadsGeneration else { break }
            let id = file.fingerprint.identity
            do {
                let saved = try await store.saveDownload(file.url, matching: file.fingerprint)
                publishImported(saved, acceptedGeneration: acceptedGeneration, imported: &imported,
                    announce: collectDownloads && token == downloadsGeneration)
                results[id] = .saved
            } catch is TrayFileSourceChanged { results[id] = .changed }
            catch {
                if DownloadFileCollection.isMissing(error) { results[id] = .gone }
                else { results[id] = .failed(Self.downloadMessage(error, name: file.url.lastPathComponent)) }
            }
        }
        await refresh()
        return results
    }

    private static func downloadMessage(_ error: Error, name: String) -> String {
        let value = error as NSError
        if value.domain == NSCocoaErrorDomain && value.code == CocoaError.Code.fileWriteOutOfSpace.rawValue
            || value.domain == NSPOSIXErrorDomain && value.code == 28 {
            return "磁盘空间不足，“\(name)”未能收录。腾出空间后会自动重试。"
        }
        return "“\(name)”暂时未能收录，稍后会自动重试。"
    }
    public func setFileDisplaySeconds(_ seconds: TimeInterval?) {
        do {
            let parent = savedFilesDirectory.deletingLastPathComponent()
            var preferences = try TrayDisplayPreferences.load(in: parent)
            preferences.fileSeconds = seconds
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try preferences.save(in: parent)
            fileDisplaySeconds = seconds
            preferencesIssue = nil
            if active { Task { await refresh() } }
        } catch { preferencesIssue = "文件显示时间未能保存，原设置已保留。" }
    }
    // A successful deletion, rename or atomic save invalidates staged bytes
    // for that copy. Do not let its late receipt mark the replacement, prompt
    // for permissions or leave the archive saying “正在附加” indefinitely.
    // The operations remain counted for shutdown until their cleanup finishes.
    private func retireAttachments(for ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        if let latestAttachment, ids.contains(latestAttachment.file.id) {
            let file = latestAttachment.file
            let pending = attachmentRequests[file.id] == latestAttachment.request
            // Keep an already reported error visible when a missing file
            // disappears from the inventory. Remove any success indicator.
            if attachmentNeedsAttention { self.latestAttachment = nil }
            else { clearAttachmentFeedback() }
            if pending {
                // The browser may already have accepted the earlier bytes.
                attachmentNeedsAttention = true
                attachmentFeedback = "“\(file.url.lastPathComponent)”已移动或更改，请先核对草稿。"
            }
        }
        for id in ids {
            attachmentRequests[id] = nil
            attachmentIssues[id] = nil
            attachmentProgress[id] = nil
            clearConfirmation(for: id)
        }
        for entry in attachmentTasks.values where ids.contains(entry.file) { entry.task.cancel() }
    }

    private func reconcileAttachments(with inventory: TrayFileInventory) {
        guard !attachmentTasks.isEmpty || !attachmentIssues.isEmpty || !confirmedRequests.isEmpty || latestAttachment != nil else { return }
        var tracked = Set(attachmentTasks.values.map(\.file)).union(attachmentIssues.keys)
        tracked.formUnion(confirmedRequests.keys)
        if let latestAttachment { tracked.insert(latestAttachment.file.id) }
        var previous: [UUID: SavedTrayFile] = [:]
        for file in archivedFiles where tracked.contains(file.id) { previous[file.id] = file }
        var invalidated = Set<UUID>()
        for current in inventory.files where tracked.remove(current.id) != nil {
            if previous[current.id] != current { invalidated.insert(current.id) }
        }
        // A partial scan cannot prove deletion, only a changed occupant.
        if !inventory.incomplete { invalidated.formUnion(tracked) }
        retireAttachments(for: invalidated)
    }

    func refresh() async {
        let token = generation
        readRevision &+= 1
        let request = readRevision
        do {
            let inventory = try await store.inventory(now: .now)
            guard request == readRevision else { return }
            reconcileAttachments(with: inventory)
            archivedFiles = inventory.files
            if generation == token {
                readIssue = inventory.incomplete ? "部分文件暂时无法读取，已保留保存的文件。" : nil
            }
            guard active, generation == token else { return }
            publishVisibleFiles()
        } catch {
            if request == readRevision, generation == token { readIssue = "暂时无法读取文件，已保留保存的文件。" }
        }
    }
    func archiveSnapshot(matching query: String) async throws -> FileArchiveSnapshot {
        try await archiveIndex.snapshot(files: archivedFiles, revision: archiveRevision, query: query)
    }

    // Bypass publication, expiry, downloads and the live archive index. A
    // stopped board can still have saved copies even before its first start.
    func retainedInventory() async throws -> TrayFileInventory {
        try await store.retainedInventory()
    }

    public func hasRetainedFiles() async -> Bool {
        guard !active else { return false }
        let inventory = try? await retainedInventory()
        guard !active, !Task.isCancelled else { return false }
        guard let inventory else { return true }
        return inventory.incomplete || !inventory.files.isEmpty
    }

    private func publishVisibleFiles() {
        let now = Date()
        if let duration = fileDisplaySeconds {
            files = Array(archivedFiles.prefix { $0.savedAt.addingTimeInterval(duration) > now })
        } else {
            files = archivedFiles
        }
        expiry?.cancel()
        if let duration = fileDisplaySeconds, let oldest = files.last {
            let seconds = max(0.02, oldest.savedAt.addingTimeInterval(duration).timeIntervalSince(now))
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                guard let self, active else { return }
                // Expiry changes presentation only. The saved file inventory is
                // already current; do not rescan it every minute while idle.
                publishVisibleFiles()
            }
        }
    }
    public func importFiles(_ urls: [URL]) async {
        guard active else { return }
        let request = beginImport(), token = generation
        defer { finishImport(request) }
        var imported: [UUID] = []
        var failures: [(Int, String)] = []
        let batch = await DroppedFileURLs.snapshots(urls)
        for (index, reply) in batch.enumerated() {
            switch reply.delivery {
            case .file(let url):
                if let failure = await save(url, admittedAt: .now, request: request, acceptedGeneration: token,
                                            expected: reply.fingerprint, imported: &imported) {
                    failures.append((index, failure))
                }
            case .failed(let failure):
                failures.append((index, failure))
            }
        }
        reportImport(request, saved: imported.count, failures: failures)
        await refresh()
    }
    // SwiftUI may stage a drag in a temporary folder. Identify a return by
    // the live source session, never by the temporary filename or its bytes.
    fileprivate func observeArchiveDrag(_ session: DragSession) {
        guard session.phase == .active else {
            if archiveDrag?.id == session.id { archiveDrag = nil }
            return
        }
        let revision = NSPasteboard(name: .drag).changeCount
        if let drag = archiveDrag, drag.id == session.id, drag.origin.revision == revision { return }
        let ids = session.draggedItemIDs(for: UUID.self)
        guard let origin = FileArchiveDragOrigin(ids: ids, files: archivedFiles, revision: revision) else {
            archiveDrag = nil
            return
        }
        archiveDrag = (session.id, origin)
    }

    fileprivate func isReturningArchiveDrag(_ providers: [NSItemProvider]) -> Bool {
        guard let drag = archiveDrag else { return false }
        return drag.origin.matches(count: providers.count, revision: NSPasteboard(name: .drag).changeCount)
    }

    @discardableResult public func importDroppedFiles(_ providers: [NSItemProvider], alreadyPresented: Bool = false,
        onFirstSaved: (@MainActor () -> Void)? = nil) -> Bool {
        guard active else { return false }
        let providers = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !providers.isEmpty else { return false }
        let request = beginImport(), token = generation
        let admitted = Date()
        let drop = DroppedFileURLs(providers, timeout: dropURLTimeout)
        Task {
            defer { finishImport(request) }
            var imported: [UUID] = []
            var failures: [(Int, String)] = []
            await drop.receiveIndexed { index, reply in
                switch reply.delivery {
                case .file(let url):
                    // Preserve the batch's drag order even if URL providers
                    // answer in reverse order. Never delay an available copy.
                    let date = admitted.addingTimeInterval(Double(index - providers.count) / 1_000_000)
                    let hadSavedFile = !imported.isEmpty
                    if let failure = await save(url, admittedAt: date, request: request, acceptedGeneration: token,
                               expected: reply.fingerprint, announce: !alreadyPresented && onFirstSaved == nil, imported: &imported) {
                        failures.append((index, failure))
                    }
                    if !hadSavedFile, !imported.isEmpty, active, generation == token, importRevision == request {
                        onFirstSaved?()
                    }
                case .failed(let message):
                    failures.append((index, message))
                }
            }
            reportImport(request, saved: imported.count, failures: failures)
            await refresh()
        }
        return true
    }
    private func reportImport(_ request: UInt64, saved: Int, failures: [(Int, String)]) {
        guard request == importRevision, !failures.isEmpty else { return }
        if saved == 0, failures.count == 1 {
            importIssue = failures[0].1
            return
        }
        let details = failures.sorted { $0.0 < $1.0 }.map { "第 \($0.0 + 1) 项  \($0.1)" }
        importIssue = "已收录 \(saved) 份，\(failures.count) 份未收录。\n" + details.joined(separator: "\n")
    }

    private func save(_ url: URL, admittedAt: Date, request: UInt64,
                      acceptedGeneration: UInt64, expected: TrayFileFingerprint? = nil,
                      announce: Bool = true, imported: inout [UUID]) async -> String? {
        do {
            guard let saved = try await store.saveDroppedCopy(url, admittedAt: admittedAt, matching: expected) else { return nil }
            publishImported(saved, acceptedGeneration: acceptedGeneration, imported: &imported,
                            announce: announce && importRevision == request)
            return nil
        } catch {
            return Self.importMessage(error, name: url.lastPathComponent)
        }
    }

    private func publishImported(_ saved: SavedTrayFile, acceptedGeneration: UInt64,
                                 imported: inout [UUID], announce: Bool = true) {
        // Each durable file appears immediately; later slow/failed members of
        // this batch do not hold healthy copies off screen.
        readRevision &+= 1
        archivedFiles.removeAll { $0.id == saved.id }
        // The inventory is already ordered. A newly completed import usually
        // belongs at the front; do not sort all historical files for each drop.
        let position = archivedFiles.firstIndex {
            $0.savedAt < saved.savedAt || ($0.savedAt == saved.savedAt && $0.id.uuidString > saved.id.uuidString)
        } ?? archivedFiles.endIndex
        archivedFiles.insert(saved, at: position)
        imported.append(saved.id)
        if active {
            publishVisibleFiles()
            if announce, generation == acceptedGeneration {
                lastImportedFileIDs = imported
                if imported.count == 1 { importedFilesRevision &+= 1 }
            }
        }
    }

    nonisolated static func importMessage(_ error: Error, name: String) -> String {
        if error is TrayFileSourceChanged {
            return "“\(name)”仍在变化，请等文件完成后重新拖入。"
        }
        let error = error as NSError
        let reason: String
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, CocoaError.Code.fileWriteOutOfSpace.rawValue), (NSPOSIXErrorDomain, 28):
            reason = "磁盘空间不足，请腾出空间后重新拖入。"
        case (NSCocoaErrorDomain, CocoaError.Code.fileReadNoPermission.rawValue),
             (NSCocoaErrorDomain, CocoaError.Code.fileWriteNoPermission.rawValue),
             (NSCocoaErrorDomain, CocoaError.Code.fileWriteVolumeReadOnly.rawValue), (NSPOSIXErrorDomain, 13), (NSPOSIXErrorDomain, 1):
            reason = "无法访问文件或保存位置，请检查权限后重新拖入。"
        case (NSCocoaErrorDomain, CocoaError.Code.fileReadUnsupportedScheme.rawValue):
            reason = "仅支持普通文件，请拖入文件夹中的文件。"
        case (NSCocoaErrorDomain, CocoaError.Code.fileReadNoSuchFile.rawValue),
             (NSCocoaErrorDomain, CocoaError.Code.fileNoSuchFile.rawValue), (NSPOSIXErrorDomain, 2), (NSPOSIXErrorDomain, 20):
            reason = "文件已移动或不可用，请找到文件后重新拖入。"
        default:
            reason = "未能保存，请重新拖入。"
        }
        return name.isEmpty ? reason : "“\(name)”" + reason
    }

    private(set) var needsFileRefresh = false

    /// Open, reveal and drag the same checked URL as warehouse exports. The
    /// export representation repeats the check when a receiver requests it.
    func usableCopy(_ file: SavedTrayFile) -> URL? {
        do { return try FileQuickLookSession.ownedURL(file, root: savedFilesDirectory) }
        catch {
            beginAction()
            mutationRevision = actionRevision
            needsFileRefresh = true
            mutationIssue = "“\(file.url.lastPathComponent)”已移动或不可用，请放回后重新读取。"
            // This passive scan must not overtake an explicit retry that
            // started after the stale copy was detected.
            let initialRead = readRevision, session = generation
            Task {
                guard generation == session, readRevision == initialRead else { return }
                await refresh()
            }
            return nil
        }
    }

    @discardableResult
    func openSavedCopy(_ file: SavedTrayFile,
                       using open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> Bool {
        guard let url = usableCopy(file) else { return false }
        beginAction()
        mutationRevision = actionRevision
        needsFileRefresh = false
        mutationIssue = nil
        let opened = open(url)
        if !opened {
            mutationIssue = "无法打开“\(url.lastPathComponent)”的保存副本。可以在 Finder 中显示此副本。"
        }
        return opened
    }

    func dragProvider(for file: SavedTrayFile) -> NSItemProvider {
        guard usableCopy(file) != nil else { return NSItemProvider() }
        return ArchiveFileExport(file: file, root: savedFilesDirectory).provider()
    }

    func recoverMovedCopies() async {
        let session = generation
        let action = mutationRevision
        let recoveryRead = readRevision &+ 1
        await refresh()
        // A superseded refresh can return without publishing its result.
        // Only this request may clear the stale-copy notice it was retrying.
        guard generation == session, mutationRevision == action,
              readRevision == recoveryRead, readIssue == nil, needsFileRefresh else { return }
        needsFileRefresh = false
        mutationIssue = nil
    }

    @discardableResult func removeFiles(_ ids: Set<UUID>) async -> Set<UUID> {
        await removeFiles(ids, from: archivedFiles)
    }

    /// A displayed row can lag the inventory while the archive is re-indexed.
    /// Keep its physical identity through the task hop and the entire batch.
    /// The store rechecks each copy immediately before moving it.
    @discardableResult func removeFiles(_ ids: Set<UUID>, from displayed: [SavedTrayFile]) async -> Set<UUID> {
        let selected = displayed.filter { ids.contains($0.id) }
        guard !selected.isEmpty else { return [] }
        let request = beginMutation()
        defer { mutations -= 1; resumeWaiters() }
        let move = moveSavedFileToTrash
        var removed = Set<UUID>()
        var replaced = false
        for file in selected {
            do { try await store.trash(file, using: move); removed.insert(file.id) }
            catch is TrayFileSourceChanged { replaced = true }
            catch { /* Keep this item selected and retryable; continue healthy files. */ }
        }
        readRevision &+= 1
        archivedFiles.removeAll { removed.contains($0.id) }
        retireAttachments(for: removed)
        if active { publishVisibleFiles() }
        if request == mutationRevision, let failed = selected.first(where: { !removed.contains($0.id) }) {
            let count = selected.count - removed.count
            let label = "“\(failed.url.lastPathComponent)”" + (count > 1 ? "等 \(count) 项" : "")
            mutationIssue = label + (replaced
                ? "未移到废纸篓。文件已发生变化，请核对后重新选择。"
                : "未能移到废纸篓，请重试。外部原文件不受影响。")
        }
        await refresh()
        return removed
    }

    @discardableResult func renameFile(_ file: SavedTrayFile, to name: String) async -> Bool {
        let request = beginMutation()
        defer { mutations -= 1; resumeWaiters() }
        do {
            let renamed = try await store.rename(file, to: name)
            readRevision &+= 1
            if renamed != file { retireAttachments(for: [file.id]) }
            if let index = archivedFiles.firstIndex(where: { $0.id == file.id }) { archivedFiles[index] = renamed }
            if active { publishVisibleFiles() }
            return true
        } catch {
            if request == mutationRevision {
                mutationIssue = "“\(file.url.lastPathComponent)”未能重命名，请检查名称后重试。"
            }
            await refresh()
            return false
        }
    }

    private func finishImport(_ request: UInt64? = nil) {
        if let request, pendingImport == request { pendingImport = nil }
        imports -= 1
        resumeWaiters()
    }
    private func resumeWaiters() {
        if !isBusy { let waiters = pending; pending = []; waiters.forEach { $0.resume() } }
    }

}

/// Files are stored newest first, displayed oldest first. The viewport follows
/// a file in its original column, not the parity of the growing archive.
struct FileBoardAnchor: Equatable {
    static let tileHeight: CGFloat = 63
    static let spacing: CGFloat = 6
    static var pitch: CGFloat { tileHeight + spacing }
    let id: UUID
    let savedAt: Date
    let index: Int
    let leadingSpace: Bool
    var row: Int { (index + (leadingSpace ? 1 : 0)) / 2 }

    static func capture(_ files: [SavedTrayFile], at offset: CGFloat, padding: CGFloat,
                        leadingSpace: Bool) -> Self? {
        guard !files.isEmpty else { return nil }
        let firstRow = max(0, Int(floor((offset - padding + spacing) / pitch)))
        let index = min(files.count - 1, max(0, 2 * firstRow - (leadingSpace ? 1 : 0)))
        let file = files[files.count - 1 - index]
        return Self(id: file.id, savedAt: file.savedAt, index: index, leadingSpace: leadingSpace)
    }

    func restored(in files: [SavedTrayFile]) -> Self? {
        // Common case: any number of new downloads at the most recent end.
        if index < files.count, files[files.count - 1 - index].id == id { return self }
        guard !files.isEmpty else { return nil }
        let position: Int
        if let existing = files.firstIndex(where: { $0.id == id }) {
            position = existing
        } else {
            // Several earlier files may disappear together with this one.
            // The old array index can then skip past the surviving neighbours.
            // Use the store's chronological order (including its UUID tie-break)
            // to keep the next newer copy, or the closest older copy at the end.
            let insertion = files.firstIndex {
                $0.savedAt < savedAt || ($0.savedAt == savedAt && $0.id.uuidString > id.uuidString)
            } ?? files.endIndex
            position = max(0, insertion - 1)
        }
        let file = files[position]
        let newIndex = files.count - 1 - position
        let swap = !abs(index - newIndex).isMultiple(of: 2)
        return Self(id: file.id, savedAt: file.savedAt, index: newIndex,
                    leadingSpace: swap ? !leadingSpace : leadingSpace)
    }
}

private struct FileBoardScrollSample: Equatable {
    let y: CGFloat
    let end: CGFloat
    let revision: UInt64
    let padding: CGFloat
}

/// One reading position per presentation surface. Replacing the visible board
/// must not replace the user's place in its file history or acquire focus.
@MainActor @Observable public final class FileBoardSession {
    private(set) var anchor: FileBoardAnchor?
    @ObservationIgnored private var offsetFromRow: CGFloat = 0
    private(set) var interaction: (key: UUID, projection: FileBoardProjection)?

    public init() {}

    public var hasActiveInteraction: Bool { interaction != nil }

    func beginInteraction(_ key: UUID, projection: FileBoardProjection) {
        interaction = (key, projection)
    }

    func endInteraction(_ key: UUID) {
        if interaction?.key == key { interaction = nil }
    }

    func leaveBoard() { interaction = nil }

    func restoredOffset(in files: [SavedTrayFile], padding: CGFloat) -> CGFloat? {
        guard let restored = anchor?.restored(in: files) else { return nil }
        return padding + CGFloat(restored.row) * FileBoardAnchor.pitch + offsetFromRow
    }

    func remember(_ files: [SavedTrayFile], y: CGFloat, end: CGFloat,
                  padding: CGFloat, leadingSpace: Bool) {
        guard y < end - 0.5,
              let next = FileBoardAnchor.capture(files, at: y, padding: padding, leadingSpace: leadingSpace) else {
            anchor = nil
            offsetFromRow = 0
            return
        }
        // Pixel motion within a row does not need to invalidate the grid.
        offsetFromRow = y - padding - CGFloat(next.row) * FileBoardAnchor.pitch
        if anchor != next { anchor = next }
    }
}

public struct FileTraySurface: View {
    let module: FileTrayModule
    let settings: DisplaySettings
    private let acceptDrop: (([NSItemProvider]) -> Bool)?
    private let onContentUse: () -> Void
    @FileBoardState private var targeted = false
    @FileBoardState private var hints: [UUID: String] = [:]
    @FileBoardState private var latestVersionIDs = Set<UUID>()
    @FileBoardState private var preciseTimestampIDs = Set<UUID>()
    @FileBoardState private var ambiguousTimestampIDs = Set<UUID>()
    @FileBoardState private var previewFile: SavedTrayFile?
    @FileBoardState private var session: FileBoardSession
    @FileBoardState private var position = ScrollPosition()
    @FileBoardState private var restoredViewport = false
    @MainActor public init(_ module: FileTrayModule, settings: DisplaySettings = .init(),
                session: FileBoardSession? = nil,
                acceptDrop: (([NSItemProvider]) -> Bool)? = nil,
                onContentUse: @escaping () -> Void = {}) {
        self.module = module; self.settings = settings; self.acceptDrop = acceptDrop
        self.onContentUse = onContentUse
        _session = State(initialValue: session ?? FileBoardSession())
    }
    public var body: some View {
        GeometryReader { geometry in
            let padding = settings.points(.trayPadding, in: geometry.size.width)
            let gap = settings.points(.columnGap, in: geometry.size.width)
            let held = session.interaction?.projection
            let files = held?.files ?? module.archivedFiles
            let anchor = session.anchor?.restored(in: files)
            let leading = held?.leadingSpace ?? anchor?.leadingSpace ?? module.leadingHalfRow
            let projection = held ?? FileBoardProjection(files: files, revision: module.archiveRevision,
                leadingSpace: leading, rowCount: module.rowCount, hasOnlyHistory: module.hasOnlyHistory,
                feedbackHeight: module.feedbackHeight, showingImportProgress: module.showingImportProgress, feedback: module.feedback)
            let revision = projection.revision
            let compactNotice = TrayLayout.noticeAtSide(height: geometry.size.height,
                padding: padding, notice: CGFloat(projection.feedbackHeight))
            let container = compactNotice ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 4))
            let contentWidth = geometry.size.width - (compactNotice ? 32 : 0)
            let titleWidth = max(1, floor((contentWidth - 2 * padding - gap) / 2) - 2)
            container {
                ScrollView(.vertical) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: gap), GridItem(.flexible())], spacing: FileBoardAnchor.spacing) {
                        // The newest row is at the bottom, just like screenshots.
                        // Pad the oldest row only, so an odd fifth file never
                        // displaces one of the latest four from the viewport.
                        if leading { Color.clear.frame(height: FileBoardAnchor.tileHeight).accessibilityHidden(true) }
                        ForEach((module.active ? files : []).reversed().enumerated(), id: \.element.id) { offset, file in
                            // Two rows can straddle three during scrolling.
                            // Do not measure the entire saved archive.
                            let index = files.count - 1 - offset
                            let nearby = files[max(0, index - 5)..<min(files.count, index + 6)]
                            FileBoardItem(module: module, session: session, projection: projection,
                                file: file, originHint: hints[file.id],
                                title: FileBoardTitle.label(file, among: nearby, width: titleWidth),
                                isLatestVersion: latestVersionIDs.contains(file.id),
                                preciseTimestamp: preciseTimestampIDs.contains(file.id),
                                ambiguousTimestamp: ambiguousTimestampIDs.contains(file.id), onContentUse: onContentUse,
                                onPreview: { onContentUse(); previewFile = file })
                        }
                        if projection.hasOnlyHistory {
                            Color.clear.frame(height: 63).accessibilityHidden(true)
                        }
                    }.padding(padding)
                }
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(anchor == nil ? .bottom : nil, for: .sizeChanges)
                .scrollPosition($position)
                .onScrollGeometryChange(for: FileBoardScrollSample.self) { scroll in
                    FileBoardScrollSample(y: max(0, scroll.visibleRect.minY),
                        end: max(0, scroll.contentSize.height - scroll.containerSize.height),
                        revision: revision, padding: padding)
                } action: { old, new in
                    let revised = old.revision != new.revision || old.end != new.end || old.padding != new.padding
                    let entering = !restoredViewport
                    // The first layout can precede the lazy grid's measured
                    // content. Do not replace a saved history position with it.
                    guard module.active, new.end > 0 || files.count <= 4 else { return }
                    restoredViewport = true
                    var y = new.y
                    // As the import notice collapses, SwiftUI may report
                    // the new offset against the previous (40 pt shorter)
                    // viewport. Only a user scroll should open history here.
                    if session.anchor == nil, projection.showingImportProgress,
                       !position.isPositionedByUser { return }
                    if entering || revised {
                        // A history session restores its own partial row,
                        // even when inventory or padding changed while away.
                        guard session.anchor != nil else { return }
                        if let restored = session.restoredOffset(in: files, padding: new.padding) {
                            y = min(new.end, max(0, restored))
                            if abs(y - new.y) > 0.5 { position.scrollTo(y: y) }
                        }
                    }
                    session.remember(files, y: y, end: new.end, padding: new.padding, leadingSpace: leading)
                    if session.anchor == nil, leading != module.leadingHalfRow {
                        position.scrollTo(edge: .bottom)
                    }
                }
                .scrollIndicators(.never)
                // A horizontal host can be taller than the normal two rows.
                // Keep the same resting viewport and the full outer drop area.
                .frame(maxHeight: (projection.rowCount > 1 ? 132 : 63) + 2 * padding)
                .task(id: module.archiveRevision) {
                    guard let snapshot = try? await module.archiveSnapshot(matching: ""), !Task.isCancelled else { return }
                    hints = snapshot.originHints
                    latestVersionIDs = snapshot.latestVersionIDs
                    preciseTimestampIDs = snapshot.preciseTimestampIDs
                    ambiguousTimestampIDs = snapshot.ambiguousTimestampIDs
                }
                if projection.showingImportProgress {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        if !compactNotice { Text("正在收录文件…").font(.caption) }
                    }
                    .frame(maxWidth: compactNotice ? 28 : .infinity, alignment: compactNotice ? .center : .leading)
                    .padding(.horizontal, compactNotice ? 0 : padding)
                    .frame(height: 36).accessibilityLabel("正在收录文件").accessibilityIdentifier("file-board-importing")
                } else if let issue = projection.feedback {
                    FileBoardNotice(module: module, issue: issue, compact: compactNotice, padding: padding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.4), lineWidth: 1.5)
                        .padding(1).allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                guard !module.isReturningArchiveDrag(providers) else { return false }
                guard acceptDrop?(providers) ?? module.importDroppedFiles(providers, alreadyPresented: true) else { return false }
                onContentUse()
                return true
            }
            .accessibilityElement(children: .contain).accessibilityLabel("文件板，可拖入文件")
            .accessibilityIdentifier("file-board-content")
        }
        .popover(item: $previewFile) { file in
            FileQuickLookSheet(file: file, savedFilesDirectory: module.savedFilesDirectory)
        }
        .onDisappear { session.leaveBoard() }
    }
}

@MainActor private struct FileBoardNotice: View {
    let module: FileTrayModule
    let issue: String
    let compact: Bool
    let padding: CGFloat
    @FileBoardState private var presented = false

    var body: some View {
        if compact {
            Button { presented = true } label: {
                Image(systemName: "exclamationmark.circle")
                    .frame(width: 28, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(issue).accessibilityLabel(issue)
            .accessibilityIdentifier("file-board-status-details")
            .popover(isPresented: $presented) { details.padding(12).frame(width: 260) }
        } else {
            details.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, padding).frame(height: 36)
        }
    }
    private var details: some View {
        HStack(spacing: 4) {
            Text(issue).font(.caption).foregroundStyle(.secondary).lineLimit(compact ? nil : 2)
                .fixedSize(horizontal: false, vertical: compact)
                .help(issue).accessibilityIdentifier("file-board-status")
            if module.needsFileRefresh || module.readIssue != nil {
                Button("重新读取") { Task { await module.recoverMovedCopies() } }.controlSize(.small)
            }
        }
    }
}

struct FileBoardOrigin: Equatable {
    let code: String?
    let source: String
}

/// Same-source copies need a human version cue in the existing 63pt tile.
/// Keep the stable record code in details/search, not ahead of collection time.
struct FileBoardOriginLine: View {
    let origin: FileBoardOrigin
    let isLatest: Bool
    var importTime: String? = nil

    var body: some View {
        if origin.code != nil, let importTime {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    Text(verbatim: importTime).fixedSize()
                    latest
                }
                Text(verbatim: importTime).lineLimit(1).truncationMode(.middle)
            }
            .font(.caption2).foregroundStyle(.secondary)
        } else if let code = origin.code {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    Text(verbatim: code).fixedSize()
                    latest
                    Text(verbatim: origin.source).lineLimit(1).truncationMode(.middle)
                }
                HStack(spacing: 3) {
                    Text(verbatim: code).fixedSize()
                    latest
                }
                HStack(spacing: 3) {
                    Text(verbatim: code).lineLimit(1).truncationMode(.middle)
                        .minimumScaleFactor(0.75).layoutPriority(1)
                    latest
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
            .lineLimit(1)
        } else {
            HStack(spacing: 3) {
                latest
                Text(verbatim: origin.source).lineLimit(1).truncationMode(.middle)
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var latest: some View {
        if isLatest { Text("最新").fixedSize() }
    }
}

@MainActor enum FileBoardTitle {
    /// Only change a truncated label if another distinct name would show
    /// the same ends. Identical names keep their origin/version line.
    static func label(_ file: SavedTrayFile, among nearby: ArraySlice<SavedTrayFile>, width: CGFloat) -> String {
        let name = file.url.lastPathComponent
        let font = NSFont.preferredFont(forTextStyle: .caption2)
        func measure(_ value: String) -> CGFloat { (value as NSString).size(withAttributes: [.font: font]).width }
        guard measure(name) > width else { return name }
        let half = max(0, (width - measure("…")) / 2 - font.pointSize / 2)
        let reverse = String(name.reversed())
        var prefix = name.count, suffix = name.count
        for other in nearby where other.id != file.id {
            let peer = other.url.lastPathComponent
            guard peer != name, measure(peer) > width else { continue }
            let start = name.commonPrefix(with: peer)
            guard measure(start) >= half else { continue }
            let end = reverse.commonPrefix(with: String(peer.reversed()))
            guard measure(String(end.reversed())) >= half else { continue }
            prefix = min(prefix, start.count)
            suffix = min(suffix, end.count)
        }
        guard prefix < name.count else { return name }
        let ext = file.url.pathExtension
        let ending = ext.isEmpty ? "" : "." + ext
        let stem = name.dropLast(ending.count)
        let start = min(prefix, max(0, stem.count - 1))
        let end = min(stem.count, max(start + 1, name.count - suffix))
        let fragment = String(stem.dropFirst(start).prefix(end - start))
        let compact = (start > 0 ? "…" : "") + fragment + (end < stem.count ? "…" : "") + ending
        return measure(compact) <= width ? compact : "…" + fragment + ending
    }
}

@MainActor private struct FileBoardItem: View {
    let module: FileTrayModule
    let session: FileBoardSession
    let projection: FileBoardProjection
    let file: SavedTrayFile
    let originHint: String?
    let title: String
    let isLatestVersion: Bool
    let preciseTimestamp: Bool
    let ambiguousTimestamp: Bool
    let onContentUse: () -> Void
    let onPreview: () -> Void

    private var originLabel: String {
        guard let originHint else { return isLatestVersion ? "最新版本" : "" }
        return file.accessibleOrigin(originHint) + (isLatestVersion ? "，最新版本" : "")
    }
    private var helpText: String {
        let title = "点击附加到草稿；可拖出或右键快速查看。\n" + file.url.lastPathComponent + "\n" + file.collectionDescription
        let description = originHint == nil ? title : title + "\n" + originLabel
        let status = module.attachmentProgress[file.id]?.message ?? module.attachmentIssues[file.id]
            ?? (module.confirmedFileIDs.contains(file.id) ? "已交给草稿，请在草稿中查看。" : nil)
        return status.map { $0 + "\n" + description } ?? description
    }

    var body: some View {
        let progress = module.attachmentProgress[file.id]
        Button {
            onContentUse()
            if module.attachmentProgress[file.id] == nil { module.attach(file) }
        } label: {
            VStack(spacing: 3) {
                SavedFileIcon(url: file.url, size: 28)
                    .overlay {
                        if let progress {
                            ProgressView(value: progress.fraction).progressViewStyle(.circular).controlSize(.small)
                                .accessibilityLabel(progress.message)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if module.attachmentIssues[file.id] != nil {
                            Image(systemName: "exclamationmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .orange).accessibilityHidden(true)
                        } else if module.confirmedFileIDs.contains(file.id) {
                            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .green).accessibilityHidden(true)
                        }
                    }
                Text(verbatim: title).font(.caption2).lineLimit(1).truncationMode(.middle)
                    .accessibilityLabel(Text(verbatim: file.url.lastPathComponent))
                if let progress {
                    Text(progress.message).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                } else if let originHint {
                    FileBoardOriginLine(origin: file.boardOrigin(in: originHint), isLatest: isLatestVersion,
                                        importTime: ambiguousTimestamp ? nil : file.boardImportTime(precise: preciseTimestamp))
                }
            }
            .frame(maxWidth: .infinity).frame(height: FileBoardAnchor.tileHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Another activation while this operation is pending should not create
        // an accidental duplicate. Drag/preview and pre-commit cancel remain
        // separate actions; an explicit retry is available when it settles.
        .disabled(progress != nil)
        .overlay {
            FileBoardInput(file: file, module: module, session: session, projection: projection,
                           onContentUse: onContentUse, onPreview: onPreview)
                .accessibilityHidden(true)
        }
        .contextMenu {
            Button("快速查看保存副本", action: onPreview)
            if progress?.canCancel == true {
                Button("取消此次附加") { module.cancelAttachment(file, expecting: progress) }
            }
        }
        .overlay(alignment: .topTrailing) {
            if progress?.canCancel == true {
                Button { onContentUse(); module.cancelAttachment(file, expecting: progress) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("取消此次附加")
                .accessibilityLabel("取消附加“\(file.url.lastPathComponent)”")
                .accessibilityIdentifier("file-board-cancel-" + file.id.uuidString)
            }
        }
        .help(helpText)
        .accessibilityAction(named: Text("快速查看保存副本")) { onPreview() }
        .accessibilityValue([file.collectionDescription, originLabel, progress?.message ?? module.attachmentIssues[file.id]
            ?? (module.confirmedFileIDs.contains(file.id) ? "已交给草稿" : "")].filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityIdentifier("file-board-item-" + file.id.uuidString)
    }
}

/// Only the same warehouse drag can be ignored. An unrelated session,
/// a partial batch or another archive must still reach the regular importer.
struct FileArchiveDragOrigin {
    let revision: Int
    private let count: Int

    init?(ids: [UUID], files: [SavedTrayFile], revision: Int) {
        let requested = Set(ids)
        guard !ids.isEmpty, requested.count == ids.count,
              requested.isSubset(of: Set(files.map(\.id))) else { return nil }
        self.revision = revision
        self.count = ids.count
    }

    func matches(count: Int, revision: Int) -> Bool {
        self.count == count && self.revision == revision
    }
}

/// Archive navigation survives visiting another page without retaining file handles.
@MainActor @Observable public final class FileArchiveNavigationState {
    public var query = "" {
        didSet {
            // A new result set starts a new selection scope. Hidden records
            // must not remain attached to a later visible bulk operation.
            if query != oldValue {
                selection = .init()
                scrollID = nil
            }
        }
    }
    var selection = ArchiveSelection()
    var selecting = false
    var scrollID: UUID?
    fileprivate var content: FileArchiveLoadedContent?
    public init() {}

    func removalTargets(for id: UUID, in order: [UUID]) -> Set<UUID> {
        guard order.contains(id) else { return [] }
        return selection.ids.contains(id) ? selection.ids.intersection(order) : [id]
    }

    /// A saved copy can be renamed without losing its selection. Replacing
    /// the file at its old path must not inherit that selection or range anchor.
    func retainSelection(from previous: [SavedTrayFile]?, in current: [SavedTrayFile]) {
        let ids = selection.ids, anchor = selection.anchor
        guard !ids.isEmpty || anchor != nil else { return }
        // A navigation request may select rows before the view first mounts.
        // Only a subsequent snapshot can replace an already-displayed copy.
        guard let previous else {
            selection.retain(Set(current.map(\.id)))
            return
        }
        var selected: [UUID: SavedTrayFile] = [:]
        for file in previous where ids.contains(file.id) || file.id == anchor {
            selected[file.id] = file
        }
        var surviving = Set<UUID>()
        for file in current {
            guard let old = selected[file.id] else { continue }
            if old == file || (old.identity != nil && old.identity == file.identity) {
                surviving.insert(file.id)
            }
        }
        selection.retain(surviving)
    }

    // A normal single click must not hide the only way to add a second
    // row without a modifier. Preserve that first row on entering multi-select.
    var selectionEntryTitle: String? {
        selecting ? nil : (selection.ids.isEmpty ? "选择" : "多选")
    }

    func select(_ id: UUID, in order: [UUID], flags: NSEvent.ModifierFlags) {
        guard order.contains(id) else { return }
        selection.select(id, in: order, extending: flags.contains(.shift),
                         toggling: selecting || flags.contains(.command))
    }

    func selectAll(in order: [UUID]) {
        selection.ids = Set(order)
        selection.anchor = order.first
    }
}

fileprivate struct FileArchiveRequest: Equatable {
    let module: ObjectIdentifier
    let revision: UInt64
    let query: String
}

fileprivate struct FileArchiveLoadedContent {
    let request: FileArchiveRequest
    let snapshot: FileArchiveSnapshot
}

@MainActor public struct FileArchiveView: View {
    let module: FileTrayModule
    private let navigation: FileArchiveNavigationState?
    @FileBoardState private var localNavigation = FileArchiveNavigationState()
    @FileBoardState private var renaming: SavedTrayFile?
    @FileBoardState private var proposedName = ""
    @FileBoardState private var showRename = false
    @FileBoardState private var dropTargeted = false
    @FileBoardState private var previewFile: SavedTrayFile?
    @FileBoardState private var restoredInitialScroll = false
    public init(module: FileTrayModule, navigation: FileArchiveNavigationState? = nil) {
        self.module = module
        self.navigation = navigation
    }
    private var state: FileArchiveNavigationState { navigation ?? localNavigation }
    private var request: FileArchiveRequest {
        FileArchiveRequest(module: ObjectIdentifier(module), revision: module.archiveRevision, query: state.query)
    }
    private var currentContent: FileArchiveSnapshot? {
        // Keep the current rows mounted while the inventory refreshes. The same
        // retained snapshot also restores a page without a loading-to-top flash.
        guard let content = state.content, content.request.module == request.module,
              content.request.query == request.query else { return nil }
        return content.snapshot
    }
    public var body: some View {
        @Bindable var state = state
        let request = request
        let content = currentContent
        let files = content?.files ?? []
        let order = content?.order ?? []
        let originHints = content?.originHints ?? [:]
        let latestVersionIDs = content?.latestVersionIDs ?? []
        let preciseTimestampIDs = content?.preciseTimestampIDs ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let title = state.selectionEntryTitle {
                    Button(title) { state.selecting = true }
                        .allowsWindowActivationEvents()
                        .disabled(files.isEmpty).accessibilityIdentifier("file-archive-select")
                }
                if state.selecting || !state.selection.ids.isEmpty {
                    Button("全选") { state.selectAll(in: order) }
                        .disabled(files.isEmpty).accessibilityIdentifier("file-archive-select-all")
                    Button("取消选择") { state.selection = .init(); state.selecting = false }
                    if !state.selection.ids.isEmpty {
                        Text("已选 \(state.selection.ids.count) 项").font(.caption).foregroundStyle(.secondary)
                        Button(role: .destructive) { remove(state.selection.ids, from: files) } label: {
                            Image(systemName: "trash").frame(width: 28, height: 28).contentShape(Rectangle())
                        }.buttonStyle(.borderless).accessibilityLabel("将所选保存副本移到废纸篓")
                            .help("将所选保存副本移到废纸篓")
                            .disabled(module.mutations > 0).accessibilityIdentifier("file-archive-delete")
                    }
                }
                if state.selection.ids.count == 1,
                   let selected = files.first(where: { state.selection.ids.contains($0.id) }) {
                    Button { previewFile = selected } label: {
                        Image(systemName: "eye").frame(width: 28, height: 28)
                    }
                    .buttonStyle(.borderless).help("快速查看")
                    .accessibilityLabel("快速查看所选文件")
                    .accessibilityIdentifier("file-archive-preview")
                }
                Spacer(minLength: 8)
                TextField("搜索文件名、来源或编号", text: $state.query).textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240).accessibilityIdentifier("file-archive-search")
            }
            if content == nil, !module.archivedFiles.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if files.isEmpty {
                ContentUnavailableView(state.query.isEmpty ? (module.active ? "拖入文件开始收录" : "还没有文件") : "没有匹配的文件", systemImage: "doc")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // SwiftUI List reuses an AppKit row drag state that can remain
                // consumed after its first transfer. Lazy rows keep each gesture
                // independent, and materialize icons only for visible content.
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(files) { file in
                                row(file, in: files, order: order, originHint: originHints[file.id],
                                    isLatestVersion: latestVersionIDs.contains(file.id),
                                    preciseTimestamp: preciseTimestampIDs.contains(file.id)).id(file.id)
                            }
                        }
                        .scrollTargetLayout()
                        .dragContainer(for: ArchiveFileExport.self) { ids in
                            ArchiveSelection.dragItems(ids, in: files).map {
                                ArchiveFileExport(file: $0, root: module.savedFilesDirectory)
                            }
                        }
                        .dragContainerSelection(state.selection.dragIDs(in: order))
                        .onDragSessionUpdated { module.observeArchiveDrag($0) }
                        .padding(2)
                    }
                    .scrollIndicators(.never)
                    .scrollPosition(id: $state.scrollID, anchor: .top)
                    .accessibilityIdentifier("file-archive-list")
                    .onAppear {
                        guard !restoredInitialScroll else { return }
                        restoredInitialScroll = true
                        guard let anchor = state.scrollID else { return }
                        // A retained binding can already name the right row
                        // while a newly mounted native scroll view stays at 0.
                        // Restore once after its lazy targets are registered;
                        // sheet dismissal and inventory refresh do not reapply it.
                        DispatchQueue.main.async {
                            guard state.scrollID == anchor,
                                  currentContent?.order.contains(anchor) == true else { return }
                            proxy.scrollTo(anchor, anchor: .top)
                        }
                    }
                }
            }
            if module.imports > 0 {
                HStack { ProgressView().controlSize(.small); Text("正在收录文件…").font(.caption) }
            }
            if let feedback = module.attachmentFeedback {
                Text(feedback).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("file-archive-attachment-status")
            }
            if let issue = module.issue {
                HStack(alignment: .top) {
                    Text(issue).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(issue)
                    Spacer()
                    if module.readIssue != nil || module.needsFileRefresh {
                        Button("重新读取") { Task { await module.recoverMovedCopies() } }
                    }
                }
            }
        }
        .padding()
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard !module.isReturningArchiveDrag(providers) else { return false }
            return module.importDroppedFiles(providers)
        }
        .overlay {
            if dropTargeted, module.active {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1.5)
                    .padding(3).allowsHitTesting(false)
            }
        }
        .task { await module.refresh() }
        .task(id: request) {
            do {
                let result = try await module.archiveSnapshot(matching: request.query)
                try Task.checkCancellation()
                guard request == self.request else { return }
                if let anchor = state.scrollID, !result.order.contains(anchor) {
                    let oldIndex = state.content?.snapshot.order.firstIndex(of: anchor) ?? 0
                    state.scrollID = result.order.isEmpty ? nil : result.order[min(oldIndex, result.order.count - 1)]
                }
                state.retainSelection(from: state.content?.snapshot.files, in: result.files)
                state.content = FileArchiveLoadedContent(request: request, snapshot: result)
            } catch is CancellationError {
                // A newer inventory/search, or leaving this page, owns the UI.
            } catch {
                assertionFailure("Unexpected file archive indexing failure: \(error)")
            }
        }
        .alert("重命名保存副本", isPresented: $showRename) {
            TextField("名称", text: $proposedName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("保存") {
                if let file = renaming { Task { _ = await module.renameFile(file, to: proposedName) } }
                renaming = nil
            }
        }
        .sheet(item: $previewFile) { file in
            FileQuickLookSheet(file: file, savedFilesDirectory: module.savedFilesDirectory, results: files)
        }
    }
    // Separate the visual, input, menu and accessibility type-checking
    // boundaries. Keep the same row identity and native gestures on older SDKs.
    private func row(_ file: SavedTrayFile, in displayed: [SavedTrayFile], order: [UUID], originHint: String?,
                     isLatestVersion: Bool, preciseTimestamp: Bool) -> some View {
        let selected = state.selection.ids.contains(file.id)
        let source = originHint.map { file.accessibleOrigin($0) } ?? ""
        let version = isLatestVersion ? (source.isEmpty ? "最新版本" : source + "，最新版本") : source
        let status = module.attachmentProgress[file.id]?.message ?? module.attachmentIssues[file.id]
            ?? (module.confirmedFileIDs.contains(file.id) ? "已交给草稿" : "")
        let description = [file.collectionDescription, version, status].filter { !$0.isEmpty }.joined(separator: "，")
        let help = "双击打开保存副本；可拖到其他应用。\n" + description
        let traits: AccessibilityTraits = selected ? [.isSelected] : []
        return interactiveRow(file, order: order, originHint: originHint, selected: selected,
                              isLatestVersion: isLatestVersion, preciseTimestamp: preciseTimestamp)
            .contextMenu { rowMenu(file, in: displayed, order: order) }
            .accessibilityElement(children: .combine)
            .accessibilityAction(.default) { select(file, order: order, flags: []) }
            .accessibilityLabel(file.url.lastPathComponent)
            .accessibilityValue(description)
            .accessibilityAddTraits(traits)
            .accessibilityIdentifier("file-archive-item-" + file.id.uuidString)
            .help(help)
    }

    private func interactiveRow(_ file: SavedTrayFile, order: [UUID], originHint: String?, selected: Bool,
                                isLatestVersion: Bool, preciseTimestamp: Bool) -> some View {
        rowContent(file, originHint: originHint, selected: selected,
                   isLatestVersion: isLatestVersion, preciseTimestamp: preciseTimestamp)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { module.openSavedCopy(file) }
            .onTapGesture { select(file, order: order, flags: ArchiveSelectionInput.currentModifiers()) }
            .draggable(containerItemID: file.id)
    }

    private func rowContent(_ file: SavedTrayFile, originHint: String?, selected: Bool,
                            isLatestVersion: Bool, preciseTimestamp: Bool) -> some View {
        let progress = module.attachmentProgress[file.id]
        return HStack(spacing: 10) {
            if state.selecting {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
            }
            SavedFileIcon(url: file.url, size: 24)
                .overlay {
                    if let progress {
                        ProgressView(value: progress.fraction).progressViewStyle(.circular).controlSize(.small)
                            .accessibilityLabel(progress.message)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let issue = module.attachmentIssues[file.id] {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).help(issue)
                    } else if module.confirmedFileIDs.contains(file.id) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                if let originHint {
                    Text((isLatestVersion ? "最新 · " : "") + "来源：" + originHint)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            Text(progress?.message ?? (preciseTimestamp
                ? file.savedAt.formatted(.dateTime.year().month().day().hour().minute().second())
                : file.savedAt.formatted(.dateTime.year().month().day().hour().minute())))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(selected ? Color.accentColor.opacity(0.13) : .clear,
                    in: RoundedRectangle(cornerRadius: 7))
    }

    @ViewBuilder private func rowMenu(_ file: SavedTrayFile, in displayed: [SavedTrayFile], order: [UUID]) -> some View {
        let targets = state.removalTargets(for: file.id, in: order)
        Button("快速查看此文件") { previewFile = file }
        Button("将此文件附加到草稿") {
            if module.attachmentProgress[file.id] == nil { module.attach(file) }
        }
            .disabled(!module.active || module.attachingFileIDs.contains(file.id))
        if let progress = module.attachmentProgress[file.id], progress.canCancel {
            Button("取消此次附加") { module.cancelAttachment(file, expecting: progress) }
        }
        Button("打开此保存副本") { module.openSavedCopy(file) }
        Button("在 Finder 中显示此副本") {
            if let url = module.usableCopy(file) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        Button("重命名此副本…") { renaming = file; proposedName = file.url.lastPathComponent; showRename = true }
        Divider()
        let title = targets.count > 1 ? "将所选 \(targets.count) 项移到废纸篓" : "将此副本移到废纸篓"
        Button(title, role: .destructive) { remove(targets, from: displayed) }
            .disabled(module.mutations > 0 || targets.isEmpty)
    }

    private func select(_ file: SavedTrayFile, order: [UUID], flags: NSEvent.ModifierFlags) {
        state.select(file.id, in: order, flags: flags)
    }

    private func remove(_ ids: Set<UUID>, from displayed: [SavedTrayFile]) {
        let ids = ids.intersection(currentContent?.order ?? [])
        guard !ids.isEmpty else { return }
        Task {
            let removed = await module.removeFiles(ids, from: displayed)
            state.selection.ids.subtract(removed)
        }
    }
}
