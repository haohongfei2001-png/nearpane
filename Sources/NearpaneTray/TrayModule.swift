import AppKit
import NearpaneCore
import Observation
import RiftletCore
import RiftletAdapters
import RiftletCapture
import RiftletUI

@MainActor
struct TrayPress {
    let id: UUID
    let revision: Int64
    let epoch: UUID
    let target: Task<TargetLease, Error>
    var fromHistory = false
    var targetFailureNotice: String? = nil
}

/// An ephemeral view of Riftlet's durable visibility/operations, not a Host queue.
@MainActor @Observable
public final class TrayModule: HostModule {
    typealias Open = (@escaping @MainActor () async -> Void, @escaping @MainActor (String) -> Void) async throws -> TrayOwner
    @ObservationIgnored private let open: Open
    @ObservationIgnored private let openReadOnlyArchive: Open
    @ObservationIgnored private var owner: TrayOwner?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private var interaction = UUID()
    @ObservationIgnored private var revision = 0
    private(set) var archiveRevision: UInt64 = 0
    var archiveSession: UUID? { connected ? epoch : (archiveOwner == nil ? nil : archiveEpoch) }
    private var archiveOwner: TrayOwner?
    private var archiveEpoch = UUID()
    private(set) var archiveOpening = false
    @ObservationIgnored private var archiveTask: Task<Void, Never>?
    @ObservationIgnored private var archiveDrain: Task<Void, Never>?
    @ObservationIgnored private var acceptedRows: [UUID: Int64] = [:]
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var observe: Task<Void, Never>?
    @ObservationIgnored private var pressTask: Task<TargetLease, Error>?
    @ObservationIgnored private var resolvingPresses: [UUID: Task<TargetLease, Error>] = [:]
    @ObservationIgnored var pointer = PointerSelectionGate()
    @ObservationIgnored private var fileStore: (any TrayFileStorage)?
    @ObservationIgnored private var fileGeneration: UInt64 = 0
    @ObservationIgnored private var importWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var browserActivation: NSObjectProtocol?
    private(set) var recentRows: [AssetRecord] = []
    public private(set) var showingRecentHistory = false
    private(set) var pageIndex = 0
    private var activePageIndex = 0
    private var reattachmentIntents: [UUID: (revision: Int64, operationID: UUID)] = [:]
    private(set) var files: [SavedTrayFile] = []
    private(set) var fileImports = 0
    var slots: [TrayContentSlot] {
        let source = showingRecentHistory ? recentRows : rows
        let page = Array(source.dropFirst(pageIndex * screenshotPageSize).prefix(screenshotPageSize))
        return TrayContentSlot.visible(shots: page.map(\.id), files: showingRecentHistory ? [] : files.map(\.id),
                                       camera: showingRecentHistory ? false : !connected || captureEntry)
    }
    private var screenshotPageSize: Int { showingRecentHistory ? 4 : files.isEmpty ? (captureEntry ? 3 : 4) : (captureEntry ? 2 : 3) }
    var displayedRows: [AssetRecord] { showingRecentHistory ? recentRows : rows }
    public var hasRecentHistory: Bool { !recentRows.isEmpty }
    public var rowCount: Int { slots.count > 2 ? 2 : 1 }
    public var sidebarHasContent: Bool { !rows.isEmpty || !files.isEmpty }
    private var captureInProgress = false
    public var sidebarInUse: Bool {
        active && (connecting || expanded || captureInProgress || fileImports > 0 || !swallowing.isEmpty)
    }
    public var savedFilesDirectory: URL? { fileStore?.root }

    package func importFiles(_ urls: [URL]) async {
        guard active, let fileStore else { return }
        let generation = fileGeneration
        fileImports += 1
        defer {
            fileImports -= 1
            if fileImports == 0 {
                let waiters = importWaiters
                importWaiters.removeAll()
                for waiter in waiters { waiter.resume() }
            }
        }
        for url in urls where url.isFileURL {
            do { _ = try await fileStore.save(url) }
            catch { if active, generation == fileGeneration { issue = "文件未保存：" + error.localizedDescription } }
        }
        if active, generation == fileGeneration { await refreshFiles() }
    }

    private func refreshFiles() async {
        guard active, let fileStore else { return }
        let generation = fileGeneration
        do {
            let recent = try await fileStore.recent(now: .now)
            guard active, generation == fileGeneration else { return }
            files = recent.filter { $0.savedAt.addingTimeInterval(60) > .now }
            expiry?.cancel()
            if let oldest = files.last {
                let delay = max(0.02, oldest.savedAt.addingTimeInterval(60).timeIntervalSinceNow)
                expiry = Task {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    await refreshFiles()
                }
            }
        } catch { if active, generation == fileGeneration { issue = "无法读取暂存文件：" + error.localizedDescription } }
    }

    private(set) var rows: [AssetRecord] = []
    public var visibleIDs: [UUID] { rows.map(\.id) }
    private(set) var swallowing = Set<UUID>()
    private(set) var expanded = false
    public private(set) var active = false
    public private(set) var connected = false
    public private(set) var connecting = false
    public private(set) var localOnly = false
    public let productAttachments: Bool
    public private(set) var attachmentFeedback: String?
    @ObservationIgnored private var currentFeedbackAsset: UUID?
    @ObservationIgnored private var feedbackFromCurrentConnection = false
    @ObservationIgnored private var permissionRequest = UUID()
    @ObservationIgnored private var consentSave: Task<Bool, Never>?
    private static let consentKey = "nearpane-draft-attachments-enabled-v1"
    private static let feedbackKey = "nearpane-last-selected-asset-v1"
    /// Only supplied by the marked secondary review with its own retained NSWindow.
    public var reviewCaptureWindow: (@MainActor () throws -> UInt32)?
    // 0 and 1 are the existing on-disk choices. Older builds treat the suspended value as off.
    private enum DraftConsent: UInt8 {
        case off = 0, enabled = 1, needsRecheck = 2
    }
    public private(set) var savedAttachmentConsent = false
    public private(set) var attachmentAccessNotice: String?
    public private(set) var mayAttach = false
    public private(set) var captureEntry = false
    public private(set) var captureSelection: TrayCapture?
    private(set) var defaultCapture: TrayCapture = .window
    public private(set) var issue: String?
    private(set) var menuOrder = TrayCapture.menuCases
    private var hidden = false
    private(set) var arrival: TrayArrival?
    private(set) var flyingID: UUID?
    @ObservationIgnored private var flight: MagnetFlightPresenter?

    func cancelArrival() { arrival = nil; flight?.cancel(); flyingID = nil }
    func presentArrival(_ row: AssetRecord, view: NSView, left: Bool, image: CGImage) {
        guard let hint = arrival, hint.id == row.id, !hidden, !pointer.isHolding,
              row.status == .pending, acceptedRows[row.id] == row.visibilityRevision,
              let window = view.window, window.isVisible, let screen = window.screen,
              !view.bounds.isEmpty, view.visibleRect.contains(view.bounds),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        arrival = nil
        let age = ProcessInfo.processInfo.systemUptime - hint.ready
        guard age >= 0, age < 0.45, let plan = hint.plan(image: row.image, screen: screen,
            target: window.convertToScreen(view.convert(view.bounds, to: nil)), left: left) else { return }
        let presenter = flight ?? MagnetFlightPresenter()
        flight = presenter
        let entry = epoch
        if presenter.start(assetID: row.id, image: image, plan: plan, backingScale: screen.backingScaleFactor,
            elapsedSinceAssetReady: age, onAnimationObservation: { [weak self] observation in
                guard let self, epoch == entry, let emit = acceptanceEvent else { return }
                switch observation.phase {
                case .started: emit("magnetAnimationStarted")
                case .stopped: emit(observation.finished == true ? "magnetAnimationFinished" : "magnetAnimationInterrupted")
                }
            }, onCompletion: { [weak self] _ in self?.flyingID = nil }) { flyingID = row.id }
    }
    @ObservationIgnored public var exposureChanged: ((Bool) -> Void)?
    @ObservationIgnored private var collection: TrayCollection?
    @ObservationIgnored private var collectionDrain: Task<Void, Never>?
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var ownerDrain: Task<Void, Never>?
    @ObservationIgnored private var drainingOwners = 0
    /// Query the original coordinator; a durable UNKNOWN is not an active upload.
    public func updateRequiresTrayToFinish() async -> Bool {
        func busy() -> Bool {
            fileImports > 0 || connecting || drainingOwners > 0 || pointer.isHolding || pressTask != nil ||
                !resolvingPresses.isEmpty || owner?.hasInteractiveWork == true
        }
        if busy() { return true }
        guard let owner else { return false }
        let inputActive = await owner.transfer.hasInFlightAttachmentWork
        return inputActive || self.owner !== owner || busy()
    }
    public private(set) var collectionEnabled = false

    @ObservationIgnored var captureLocation: @MainActor () -> any CaptureLocationProviding = { SystemCaptureLocationProvider() }
    @ObservationIgnored private var collectionAttempt = UUID()
    public private(set) var hasSavedCollection = false

    public func collect(from selected: URL) async { await collect(from: selected, provider: captureLocation()) }
    func collect(from selected: URL, provider: any CaptureLocationProviding, restoring: CaptureFolderConsent? = nil) async {
        guard active, connected, let owner, collection == nil else { return }
        let ticket = UUID()
        collectionAttempt = ticket
        await collectionDrain?.value
        guard self.owner === owner, collection == nil, collectionAttempt == ticket else { return }
        var failureContext = CaptureDiagnosticContext.source
        do {
            let paused = try await owner.store.capturePaused()
            guard !paused || (productAttachments && restoring == nil) else {
                issue = "截图收录已暂停。选择当前系统截图目录即可继续；已有截图保留。"; return
            }
            guard self.owner === owner, collection == nil, collectionAttempt == ticket else { return }
            let currentSource: URL
            do { currentSource = try await provider.currentDirectory() }
            catch { throw CaptureFolderFailure.unreadableSystemLocation }
            guard self.owner === owner, collection == nil, collectionAttempt == ticket else { return }
            _ = try CaptureFolderFailure.directoryIdentity(currentSource)
            guard selected.standardizedFileURL.path == currentSource.standardizedFileURL.path else {
                throw CaptureFolderFailure.wrongSystemLocation
            }
            let consent = try restoring ?? (productAttachments ? CaptureFolderConsent(selected: selected) : nil)
            let current = try TrayCollection(owner: owner, selected: selected, provider: provider, consent: consent) { [weak self] notice in
                guard let self, self.collectionAttempt == ticket else { return }
                self.haltCollection()
                self.issue = notice
            }
            collection = current
            // Restoring a saved choice preserves its pause. Selecting a source
            // explicitly is the user's request to resume this host-owned module.
            if paused { try await owner.store.setCapturePaused(false) }
            guard self.owner === owner, collection === current, collectionAttempt == ticket else { return }
            try await current.start()
            guard collection === current, collectionAttempt == ticket else { return }
            if let consent, restoring == nil {
                failureContext = .privateStorage
                try consent.save(in: owner.root)
            }
            hasSavedCollection = consent != nil
            collectionEnabled = true; issue = nil
        } catch {
            if self.owner === owner, collectionAttempt == ticket {
                haltCollection()
                issue = (error as? CaptureFolderFailure)?.localizedDescription
                    ?? CaptureDiagnostic.classify(error, context: failureContext).userMessage
            }
        }
    }

    private func restoreCollection(in owner: TrayOwner) async {
        guard productAttachments, self.owner === owner else { return }
        do {
            guard let consent = try CaptureFolderConsent.read(in: owner.root) else { hasSavedCollection = false; return }
            hasSavedCollection = true
            let selected = try consent.directory()
            await collect(from: selected, provider: captureLocation(), restoring: consent)
        } catch {
            hasSavedCollection = true
            issue = (error as? CaptureFolderFailure)?.localizedDescription
                ?? "原截图目录暂时无法核对。可在目录恢复后重新检查，或选择新目录。"
        }
    }

    public func recheckCollection() async {
        guard hasSavedCollection, collection == nil, let owner else { return }
        await restoreCollection(in: owner)
    }

    /// Explicit stop forgets the picker grant. Closing the Host only stops this watch.
    public func stopCollecting() {
        haltCollection()
        guard productAttachments, let owner else { return }
        do { try CaptureFolderConsent.forget(in: owner.root); hasSavedCollection = false }
        catch { issue = "本次收录已停止，但未能移除保存的目录授权。" }
    }
    private func haltCollection() {
        collectionAttempt = UUID()
        collectionEnabled = false
        guard let current = collection else { return }
        collection = nil
        let pin = owner, previous = collectionDrain
        collectionDrain = Task { await previous?.value; await current.finish(); withExtendedLifetime(pin) {} }
    }
    public func finishStopping() async {
        closeArchive()
        await archiveDrain?.value
        await connectionTask?.value
        await collectionDrain?.value
        await ownerDrain?.value
        await waitForFileImports()
    }

    private func waitForFileImports() async {
        if fileImports != 0 { await withCheckedContinuation { importWaiters.append($0) } }
    }


    public convenience init(existingRoot: URL, testSession: URL? = nil, localOnly: Bool = false, productAttachments: Bool = false,
                            moduleResources: URL? = nil) {
        let product = productAttachments && testSession == nil && !localOnly
        self.init(productAttachments: product, archiveOpen: { change, error in
            // Saved user media remains readable after the official module is
            // removed. No adapter program, preparation, permission or watcher.
            try await TrayOwner.existing(root: existingRoot, localOnly: true, recoverImports: false,
                                         notify: change, report: error)
        }) { change, error in
            try await TrayOwner.existing(root: existingRoot, testSession: testSession, localOnly: localOnly,
                                         productAttachments: product, moduleResources: moduleResources, notify: change, report: error)
        }
        self.localOnly = localOnly
        fileStore = TrayFileStore(root: product ? existingRoot.appendingPathComponent("files", isDirectory: true)
            : existingRoot.deletingLastPathComponent().appendingPathComponent("Nearpane/Tray Files", isDirectory: true))
    }
    init(productAttachments: Bool = false, fileStore: (any TrayFileStorage)? = nil, archiveOpen: Open? = nil, open: @escaping Open) {
        self.productAttachments = productAttachments
        self.fileStore = fileStore
        self.open = open
        self.openReadOnlyArchive = archiveOpen ?? open
    }
    public func start() throws {
        guard !active else { return }
        active = true
        let generation = fileGeneration
        Task {
            await waitForFileImports()
            guard active, generation == fileGeneration else { return }
            await refreshFiles()
            // An official module may be installed and enabled after Host startup.
            // Its first connection belongs to this enabled lifetime, not to the
            // old candidate reconnect preference or a read-only archive view.
            guard active, generation == fileGeneration, productAttachments else { return }
            await connect()
        }
    }
    public func stop() { active = false; fileGeneration &+= 1; expiry?.cancel(); files = []; disconnect() }
    public func suspend() { stop() }
    public func resume() throws { try start() }
    public func perform(_ action: ModuleAction) throws {}
    public func snapshot() throws -> ModuleProjection { .init(message: "Screenshot tray") }

    public func connect() async {
        guard active, !connecting, owner == nil else { return }
        closeArchive()
        connecting = true; issue = nil
        let entry = epoch
        let previous = connectionTask, closingCollection = collectionDrain, closingOwner = ownerDrain, closingArchive = archiveDrain
        let task = Task { [weak self] in
            await closingArchive?.value
            await previous?.value
            await closingCollection?.value
            await closingOwner?.value
            guard let self, active, epoch == entry else { return }
            await openConnection(entry)
        }
        connectionTask = task
        await task.value
        if epoch == entry { connecting = false; connectionTask = nil }
    }

    private func openConnection(_ entry: UUID) async {
        do {
            let value = try await open({ [weak self] in
                guard let self, epoch == entry else { return }; await refresh()
            }, { [weak self] message in
                guard let self, epoch == entry else { return }; issue = message
            })
            guard active, epoch == entry else { value.close(); return }
            value.arrived = { [weak self] evidence in
                guard let self, epoch == entry, !hidden else { return }
                cancelArrival(); arrival = evidence
            }
            value.exposureChanged = { [weak self] hidden in
                guard let self, self.epoch == entry else { return }
                captureInProgress = hidden
                self.exposureChanged?(hidden)
            }
            value.captureSessionChanged = { [weak self] selection in
                guard let self, self.epoch == entry else { return }
                let wasSelecting = captureSelection != nil
                captureSelection = selection
                if selection != nil { expanded = true }
                else if wasSelecting { expanded = false }
            }
            value.reviewCaptureWindow = reviewCaptureWindow
            if productAttachments {
                let saved = try await value.store.checkpoint(for: Self.consentKey)
                let last = try await value.store.checkpoint(for: Self.feedbackKey)
                guard active, epoch == entry else { value.close(); return }
                let consent = saved.flatMap { $0.count == 1 ? DraftConsent(rawValue: $0[$0.startIndex]) : nil } ?? .off
                mayAttach = consent == .enabled
                savedAttachmentConsent = consent != .off
                attachmentAccessNotice = consent == .needsRecheck ? "重新检查草稿附加权限后可继续。" : nil
                currentFeedbackAsset = last.flatMap { UUID(uuidString: String(decoding: $0, as: UTF8.self)) }
            }
            owner = value; connected = true; captureEntry = value.captureEntry
            // Three fixed mode slots and the saved default entry. Selecting a
            // mode moves only the cancel cover, never the slots or preference.
            defaultCapture = TrayCapture.allCases.first { $0.mode == value.defaultMode } ?? .window
            menuOrder = TrayCapture.menuCases
            // No target discovery, external observation, capture or upload on opening a library.
            await refresh()
            if epoch == entry {
                await restoreCollection(in: value)
                if productAttachments {
                    browserActivation = NSWorkspace.shared.notificationCenter.addObserver(
                        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                        Task { @MainActor in self?.prepareAttachments(invalidate: true) }
                    }
                    prepareAttachments()
                }
            }
        } catch { if epoch == entry { issue = (error as? LibraryError)?.localizedDescription ?? "无法连接此资料库。原文件已保留。" } }
    }
    public func disconnect() {
        if let browserActivation { NSWorkspace.shared.notificationCenter.removeObserver(browserActivation) }
        browserActivation = nil
        haltCollection(); hasSavedCollection = false; cancelArrival(); flight?.close(); flight = nil; epoch = UUID(); cancelInteraction()
        let observing = observe, saving = consentSave
        observing?.cancel(); observe = nil; consentSave = nil
        if let owner {
            owner.close()
            let previous = ownerDrain
            drainingOwners += 1
            ownerDrain = Task {
                await previous?.value
                await observing?.value
                _ = await saving?.value
                await owner.finishWork()
                drainingOwners -= 1
            }
        }
        owner = nil
        attachmentFeedback = nil; currentFeedbackAsset = nil; feedbackFromCurrentConnection = false
        savedAttachmentConsent = false; attachmentAccessNotice = nil
        permissionRequest = UUID()
        exposureChanged?(false)
        settle?.cancel(); settle = nil
        rows = []; recentRows = []; showingRecentHistory = false; pageIndex = 0; activePageIndex = 0
        reattachmentIntents = [:]
        acceptedRows = [:]; swallowing = []; expanded = false
        captureSelection = nil
        captureEntry = false; mayAttach = false; connected = false; connecting = false; issue = nil
        captureInProgress = false
    }
    // A permission loss during mouse-down must survive a fast disconnect/reopen.
    // Serialize with explicit reauthorization and disable in the user's action order.
    @discardableResult private func saveConsent(_ consent: DraftConsent, owner: TrayOwner) -> Task<Bool, Never> {
        let earlier = consentSave
        let save = Task {
            _ = await earlier?.value
            do {
                try await owner.store.saveCheckpoint(Data([consent.rawValue]), for: Self.consentKey)
                return true
            } catch { return false }
        }
        consentSave = save
        return save
    }

    public func authorizeAttachments(in browser: AttachmentBrowser? = nil) async {
        guard !localOnly, let owner else { return }
        let request = UUID()
        permissionRequest = request
        let result: AutomationPermissionState
        if let browser {
            let (availability, target) = NativeAutomationPermissionChecker.selectBrowser(expectedSession: nil, browsers: [browser])
            if let target { result = await owner.checkPermission(true, target.session) }
            else { result = availability ?? .unavailable }
        } else {
            result = await owner.checkPermission(true, nil)
        }
        let allowed = result == .granted
        guard self.owner === owner, permissionRequest == request else { return }
        attachmentAccessNotice = result.attachmentNotice
        if browser != nil, !allowed, mayAttach { return }
        if !allowed {
            mayAttach = false
            cancelInteraction()
            observe?.cancel()
        }
        if productAttachments {
            let consent: DraftConsent = allowed ? .enabled : (savedAttachmentConsent ? .needsRecheck : .off)
            let saved = await saveConsent(consent, owner: owner).value
            guard self.owner === owner, permissionRequest == request else { return }
            guard saved else { issue = "未能保存草稿附加授权。"; return }
            savedAttachmentConsent = consent != .off
        }
        mayAttach = allowed
        prepareAttachments(invalidate: true)
        if allowed && owner.mayObserveTestClaim() { scheduleObservation(owner) }
        issue = nil
    }
    public func disableAttachments() async {
        guard productAttachments, let owner else { return }
        let request = UUID()
        permissionRequest = request
        savedAttachmentConsent = false; attachmentAccessNotice = nil
        mayAttach = false
        owner.webAdapter?.retirePreparedTargets()
        cancelInteraction()
        observe?.cancel()
        if await !saveConsent(.off, owner: owner).value, self.owner === owner, permissionRequest == request {
            issue = "本次已关闭草稿附加，但未能保存设置。"
        }
    }

    public func surfaceHidden(_ value: Bool) {
        hidden = value
        if value { cancelInteraction(); cancelArrival() }
        prepareAttachments(invalidate: value)
    }
    func prepareAttachments(invalidate: Bool = false) {
        guard let owner, let web = owner.webAdapter else { return }
        guard active, !hidden, mayAttach else { web.retirePreparedTargets(); return }
        Task {
            let permission = await owner.checkPermission(false, nil)
            guard self.owner === owner, active, !hidden, mayAttach else { return }
            if permission == .granted { web.prepareForUpcomingClick(invalidate: invalidate, maintain: !rows.isEmpty || !recentRows.isEmpty) }
            else { web.retirePreparedTargets() }
        }
    }

    public func showRecentHistory(_ show: Bool) {
        guard active, connected, captureSelection == nil, !pointer.isHolding,
              showingRecentHistory != show, !show || !recentRows.isEmpty else { return }
        cancelArrival(); collapseMenu()
        if show { activePageIndex = pageIndex }
        showingRecentHistory = show
        pageIndex = show ? 0 : activePageIndex
        clampPage()
    }

    func navigate(up: Bool) {
        guard active, !pointer.isHolding else { return }
        if showingRecentHistory {
            if !up && pageIndex == 0 { showRecentHistory(false) }
            else { pageIndex += up ? 1 : -1; clampPage() }
        } else if up && pageIndex == 0 && !recentRows.isEmpty { showRecentHistory(true) }
        else { pageIndex += up ? -1 : 1; clampPage() }
        cancelArrival()
    }
    private func clampPage() {
        let count = (showingRecentHistory ? recentRows : rows).count
        pageIndex = max(0, min(pageIndex, max(0, (count - 1) / screenshotPageSize)))
    }
    func cancelInteraction() {
        interaction = UUID()
        for task in resolvingPresses.values { abandonPressTarget(task) }
        resolvingPresses.removeAll()
        pointer.cancel(); if let pressTask { abandonPressTarget(pressTask) }; pressTask = nil; owner?.cancelPresses()
    }
    func cancelPress(_ press: TrayPress) { abandonPressTarget(press.target) }
    private func abandonPressTarget(_ target: Task<TargetLease, Error>) {
        target.cancel()
        guard let web = owner?.webAdapter else { return }
        Task { if case .success(let frozen) = await target.result { web.abandonFrozenTarget(frozen) } }
    }
    public func collapseMenu() {
        owner?.cancelCapture()
        captureSelection = nil
        expanded = false
    }
    /// Outside taps only dismiss an unstarted mode chooser. A continuous
    /// capture session keeps its visible cancel target until an explicit exit.
    public func dismissCaptureMenuIfIdle() {
        if captureSelection == nil { expanded = false }
    }
    @ObservationIgnored public var acceptanceEvent: ((String) -> Void)?
    func toggleMenu() {
        if connected && captureEntry {
            cancelArrival()
            if expanded { collapseMenu() } else { expanded = true }
            acceptanceEvent?("trayButton")
        }
    }
    func captureLabel(for action: TrayCapture) -> String {
        if captureSelection == action { return "退出截图" }
        return action == .defaultMode ? "默认截图，" + defaultCapture.label : action.label
    }
    func capture(_ action: TrayCapture) {
        guard active, !hidden, expanded, captureEntry else { return }
        if captureSelection == action { collapseMenu() }
        else { owner?.capture(action) }
    }
    /// An explicitly opened compact tool uses the same source, process barrier and import queue.
    /// The ordinary tray can remain suppressed throughout the full-screen interaction.
    public func captureFromFullscreen() {
        guard active, connected, captureEntry, CGPreflightScreenCaptureAccess() else { return }
        owner?.capture(.system)
    }
    func thumbnail(_ row: AssetRecord, pixels: Int, completion: @escaping (CGImage?) -> Void) {
        guard let owner else { completion(nil); return }
        owner.thumbnails.image(for: row.image, maxPixelSize: pixels, completion: completion)
    }
    func archivePage(offset: Int, session: UUID) async throws -> ScreenshotArchivePage {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { throw CancellationError() }
        let batch = try await owner.store.historySnapshot(limit: ScreenshotArchivePage.size + 1, offset: offset)
        let mode = await owner.store.mode
        guard (self.owner === owner || archiveOwner === owner), session == archiveSession else { throw CancellationError() }
        return ScreenshotArchivePage(batch, policy: owner.receiptPolicy, mode: mode)
    }

    func archiveImage(_ asset: ImportedAsset, pixels: Int, session: UUID) async -> CGImage? {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { return nil }
        let image = await ScreenshotArchiveMedia.shared.preview(asset, root: owner.root, pixels: pixels)
        return session == archiveSession && !Task.isCancelled ? image : nil
    }

    func archiveOriginalData(_ asset: ImportedAsset, session: UUID) async -> Data? {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { return nil }
        let bytes = await ScreenshotArchiveMedia.shared.originalBytes(asset, root: owner.root)
        return session == archiveSession && !Task.isCancelled ? bytes : nil
    }
    func archiveOriginalURL(_ asset: ImportedAsset, session: UUID) async -> URL? {
        guard await archiveOriginalData(asset, session: session) != nil,
              session == archiveSession, let owner = owner ?? archiveOwner else { return nil }
        return owner.root.appendingPathComponent("media", isDirectory: true).appendingPathComponent(asset.fileName)
    }
    func archiveRestoration(_ record: AssetRecord, session: UUID) async -> String? {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { return nil }
        if (try? await owner.store.canRestoreToQueue(record.id)) == true { return "恢复到托盘" }
        if let id = record.activeOperationID, (try? await owner.store.attachmentRecoverySource(operationID: id)) != nil {
            return "核对后重新附加"
        }
        return nil
    }
    func restoreArchiveImage(_ record: AssetRecord, session: UUID, confirmedRecovery: Bool) async -> Bool {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { return false }
        do {
            if try await owner.store.canRestoreToQueue(record.id) {
                try await owner.store.restoreToQueue(record.id)
            } else {
                guard confirmedRecovery, let operation = record.activeOperationID else { return false }
                let staged = try await owner.store.stageAttachmentForReattach(operationID: operation)
                reattachmentIntents[record.id] = (staged.visibilityRevision, operation)
            }
            archiveRevision &+= 1
            if active, connected {
                showingRecentHistory = false; pageIndex = 0
                await refresh()
            }
            return true
        } catch { issue = "暂时无法恢复此截图；原图和原操作均已保留。"; return false }
    }

    /// Browsing saved captures has its own short-lived store ownership. It never
    /// enables collection, screenshot capture, browser observation, or attachment.
    func openArchive() async {
        guard owner == nil, archiveOwner == nil else { return }
        if let archiveTask { await archiveTask.value; return }
        let token = UUID(); archiveEpoch = token; archiveOpening = true
        let connecting = connectionTask, collecting = collectionDrain, closing = ownerDrain, archiveClosing = archiveDrain
        let task = Task { [weak self] in
            guard let self else { return }
            await connecting?.value
            await collecting?.value
            await closing?.value
            await archiveClosing?.value
            guard token == archiveEpoch, owner == nil else { return }
            do {
                let opened = try await openReadOnlyArchive({}, { [weak self] message in
                    guard let self, token == archiveEpoch else { return }
                    issue = message
                })
                guard token == archiveEpoch, owner == nil else {
                    opened.close(); await opened.finishWork(); return
                }
                archiveOwner = opened
                archiveRevision &+= 1
            } catch {
                if token == archiveEpoch { issue = "暂时无法读取截图仓库，原有截图已保留。" }
            }
        }
        archiveTask = task
        await task.value
        if token == archiveEpoch { archiveTask = nil; archiveOpening = false }
    }

    func closeArchive() {
        let reading = archiveOwner, opening = archiveTask, previous = archiveDrain
        archiveEpoch = UUID(); archiveOwner = nil; archiveTask = nil; archiveOpening = false
        reading?.close()
        archiveDrain = Task {
            await previous?.value
            await opening?.value
            await reading?.finishWork()
        }
    }
    func beginPress(_ row: AssetRecord, eventUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TrayPress? {
        let history = showingRecentHistory && recentRows.contains { $0.id == row.id && $0.visibilityRevision == row.visibilityRevision }
        guard active, !hidden, let owner, history || acceptedRows[row.id] == row.visibilityRevision,
              row.status != .missing, history || (row.status != .used && row.status != .transferring) else { return nil }
        guard mayAttach else { issue = attachmentAccessNotice ?? "请先在设置中允许附加到草稿。"; return nil }
        do {
            try owner.checkAsset(row.image)
            let target = try owner.pinAtEvent?(eventUptime) ?? owner.pinTarget()
            issue = nil
            pressTask = target
            return .init(id: row.id, revision: row.visibilityRevision, epoch: interaction, target: target, fromHistory: history)
        } catch ImportedAttachmentError.previousAttempt {
            issue = "这张截图已有旧版附加记录。请在原草稿核对结果。"
            return nil
        } catch let unavailable as DraftAutomationUnavailable {
            permissionRequest = UUID()
            if productAttachments && savedAttachmentConsent { saveConsent(.needsRecheck, owner: owner) }
            mayAttach = false
            attachmentAccessNotice = unavailable.state.attachmentNotice
            cancelInteraction()
            observe?.cancel()
            issue = attachmentAccessNotice
            return nil
        } catch AcceptanceBrowserRoute.ScriptError.javaScriptFromAppleEventsDenied {
            issue = "当前浏览器已拒绝来自 Apple 事件的 JavaScript，截图仍在托盘中。"
            return nil
        } catch {
            let notice: String
            switch error as? WebAdapterError {
            case .nativeEventFailed(-1743):
                notice = "请在系统设置的「隐私与安全性 → 自动化」中允许 Nearpane 控制浏览器，然后重新检查权限。截图仍在本机。"
            case .nativeEventFailed(-1744):
                notice = "请在 Nearpane 的截图与文件设置中允许附加到浏览器草稿。截图仍在本机。"
            case .nativeEventFailed(12):
                notice = "请在浏览器的「查看 → 开发者」中开启「允许 Apple 事件中的 JavaScript」，再从最近截图重试；也可拖入原图。"
            default:
                notice = "请在 Chrome 或 Edge 前台打开可附加图片的 ChatGPT 草稿，再从「最近截图」重试；也可拖入原图。"
            }
            issue = notice
            guard productAttachments else { return nil }
            return .init(id: row.id, revision: row.visibilityRevision, epoch: interaction,
                         target: Task { throw error }, fromHistory: history, targetFailureNotice: notice)
        }
    }
    func finishPress(_ press: TrayPress) async {
        guard let owner, press.epoch == interaction else { press.target.cancel(); return }
        pressTask = nil
        let click = UUID()
        resolvingPresses[click] = press.target
        defer { resolvingPresses[click] = nil }
        var ticket: TraySelection?
        defer { if let ticket { Task { await owner.store.endTraySelection(ticket) } } }
        let recovery = press.fromHistory ? nil : reattachmentIntents.removeValue(forKey: press.id)
        do {
            try await owner.performWork {
                if productAttachments {
                    ticket = try await owner.store.beginTraySelection(assetID: press.id, expectedRevision: press.revision,
                                                                     fromHistory: press.fromHistory)
                    await refresh()
                }
                let selection = try await owner.authority.accept(id: click, assetID: press.id, visibilityRevision: press.revision,
                    target: press.target, isCurrent: { self.active && !self.hidden && self.interaction == press.epoch &&
                        (ticket != nil || self.acceptedRows[press.id] == press.revision) && self.mayAttach })
                if productAttachments {
                    do {
                        try await owner.store.saveCheckpoint(Data(press.id.uuidString.utf8), for: Self.feedbackKey)
                    } catch {
                        owner.authority.cancel(id: click)
                        throw error
                    }
                    guard self.owner === owner, interaction == press.epoch, mayAttach else {
                        owner.authority.cancel(id: click)
                        throw CancellationError()
                    }
                    currentFeedbackAsset = press.id
                    feedbackFromCurrentConnection = true
                }
                if let recovery {
                    guard recovery.revision == press.revision else { throw CancellationError() }
                    try await owner.transfer.reattach(selection, replacing: recovery.operationID, traySelection: ticket)
                } else {
                    try await owner.transfer.select(selection, traySelection: ticket)
                }
            }
            guard self.owner === owner else { return }
            await refresh()
            scheduleObservation(owner)
        } catch let entry as ReadOnlyDraftEntry {
            guard interaction == press.epoch else { return }
            issue = entry.notice
        } catch {
            owner.authority.cancel(id: click)
            abandonPressTarget(press.target)
            guard interaction == press.epoch else { return }
            issue = press.targetFailureNotice ?? "未能确认附加；请检查原草稿。截图和原操作均已保留。"
            await refresh()
        }
        if let ticket { await owner.store.endTraySelection(ticket) }
        prepareAttachments()
    }
    private func scheduleObservation(_ value: TrayOwner) {
        guard observe == nil else { return }
        observe = Task { [weak self] in
            defer { if self?.owner === value { self?.observe = nil } }
            for delay in [1, 2, 4, 8] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, owner === value, mayAttach else { return }
                do {
                    guard !(try await value.store.unresolvedOperations()).isEmpty else { return }
                    try await value.performWork {
                        try await value.transfer.observePending { target in await value.checkPermission(false, target.sessionID) == .granted }
                    }
                    await refresh()
                } catch { if owner === value { issue = "无法确认原操作的状态。" }; return }
            }
        }
    }

    public func refresh() async {
        guard let owner, active else { return }
        archiveRevision &+= 1
        revision += 1
        let request = revision
        do {
            // Riftlet returns chronological order; the tray presents new arrivals at the front.
            let next = Array(try await owner.store.assets().reversed())
            let recent = try await owner.store.recentTrayHistory()
            let ids = Dictionary(uniqueKeysWithValues: next.map { ($0.id, $0.visibilityRevision) })
            var starts = Set<UUID>()
            for row in rows where ids[row.id] == nil {
                if let record = try await owner.store.asset(id: row.id), record.visibility == .swallowed,
                   record.visibilityReason == .uploadStarted, let operation = record.activeOperationID,
                   try await owner.store.uploadStartReceipt(for: operation)?.outcome == .uploadStarted {
                    starts.insert(row.id)
                }
            }
            guard self.owner === owner, request == revision else { return }
            recentRows = recent
            if recent.isEmpty { showingRecentHistory = false }
            clampPage()
            if productAttachments, let id = currentFeedbackAsset {
                let feedback = try await owner.feedback(for: id, live: feedbackFromCurrentConnection)
                guard self.owner === owner, request == revision, currentFeedbackAsset == id else { return }
                attachmentFeedback = feedback
            }
            acceptedRows = ids
            settle?.cancel()
            swallowing = starts
            guard !starts.isEmpty else {
                if rows != next { rows = next }
                clampPage(); prepareAttachments()
                return
            }
            // Only a proven START animates. The presentation retains the old slot briefly; it is already non-interactive.
            settle = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                guard let self, self.owner === owner, request == revision else { return }
                rows = next; swallowing = []
            }
        } catch {
            if self.owner === owner && request == revision {
                acceptedRows = [:]; issue = "暂时无法读取队列；已停用上次快照的点击。"
            }
        }
    }
}
