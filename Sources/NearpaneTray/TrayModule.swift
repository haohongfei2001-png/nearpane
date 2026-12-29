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
    let feedbackEpoch: UUID
    let target: Task<TargetLease, Error>
    var fromHistory = false
    var targetFailureNotice: String? = nil
    var targetPermissionDenied = false
    var requestsAttachmentAccess = false
    var failureProbe: TrayAttachmentFailureProbe? = nil
}

enum DragNoticeKind: String {
    case retry = "拖出失败", notReady = "请重试", missedDrop = "未拖出", deleting = "删除中", refresh = "显示未更新"
}

enum TrayFeedbackRecovery: Equatable, Sendable {
    case attachmentPermission, reloadWarehouse, retryAttachment(UUID)

    var title: String {
        switch self {
        case .attachmentPermission: "查看权限"
        case .reloadWarehouse: "重新读取"
        case .retryAttachment: "重试附加"
        }
    }
}

/// Overlapping batches share the outcome of the same retirement. A durable
/// marker may still roll back while Trash is pending, so a second caller must
/// never infer success from the presence of that marker alone.
@MainActor
private final class ArchiveDeletion {
    let image: ImportedAsset
    private var result: Bool?
    private var observers: [@MainActor @Sendable (UUID) -> Void] = []
    private var waiters: [CheckedContinuation<Bool, Never>] = []

    init(_ image: ImportedAsset) { self.image = image }

    func observe(_ observer: (@MainActor @Sendable (UUID) -> Void)?) {
        guard let observer else { return }
        if let result {
            if result { observer(image.id) }
        } else { observers.append(observer) }
    }

    func finish(_ succeeded: Bool) {
        guard result == nil else { return }
        result = succeeded
        if succeeded { for notify in observers { notify(image.id) } }
        observers.removeAll()
        for waiter in waiters { waiter.resume(returning: succeeded) }
        waiters.removeAll()
    }

    func completed() async -> Bool {
        if let result { return result }
        return await withCheckedContinuation { waiters.append($0) }
    }
}

/// An ephemeral view of Riftlet's durable visibility/operations, not a Host queue.
@MainActor @Observable
public final class TrayModule: HostModule {
    typealias Open = (@escaping @MainActor () async -> Void, @escaping @MainActor (String) -> Void) async throws -> TrayOwner
    @ObservationIgnored private let open: Open
    @ObservationIgnored private let openReadOnlyArchive: Open
    @ObservationIgnored private var owner: TrayOwner?
    /// Preferences belong to the retained module data, not its active capture session.
    @ObservationIgnored private var preferencesRoot: URL?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private var interaction = UUID()
    @ObservationIgnored private var revision = 0
    let localDraft = LocalScreenshotDraft()
    private(set) var archiveRevision: UInt64 = 0
    var archiveSession: UUID? { connected ? epoch : (archiveOwner == nil ? nil : archiveEpoch) }
    private var archiveOwner: TrayOwner?
    private var archiveEpoch = UUID()
    private(set) var archiveOpening = false
    @ObservationIgnored private var archiveTask: Task<Void, Never>?
    @ObservationIgnored private var archiveDrain: Task<Void, Never>?
    @ObservationIgnored var moveArchiveFileToTrash: @Sendable (URL) throws -> Void = { url in
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
    @ObservationIgnored private let archiveExports = NSHashTable<ArchiveDragPayload>.weakObjects()
    @ObservationIgnored var archiveDragReader = ScreenshotArchiveMedia.DragReader.shared
    @ObservationIgnored private var dragOriginalUses: [UUID: UUID] = [:]
    @ObservationIgnored private var dragOriginalWaiters: [UUID: [UUID: CheckedContinuation<Void, Never>]] = [:]
    @ObservationIgnored private var archiveDeletions: [UUID: ArchiveDeletion] = [:]
    @ObservationIgnored private var acceptedRows: [UUID: Int64] = [:]
    @ObservationIgnored private var settling: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var observe: Task<Void, Never>?
    @ObservationIgnored private var pressTask: Task<TargetLease, Error>?
    @ObservationIgnored private var resolvingPresses: [UUID: Task<TargetLease, Error>] = [:]
    @ObservationIgnored var pointer = TrayPointerSelection()
    // A drag awaiting its original outlives the attachment selection, but
    // cannot outlive the physical press. Never retain a recycled thumbnail.
    @ObservationIgnored weak var pressedThumbnail: ThumbnailHit.HitView? {
        didSet {
            heldNotice = pressedThumbnail == nil ? nil : currentNotice
        }
    }
    // Target pinning may clear an old failure on mouse-down. A late read
    // may also add one. Keep just the presentation stable until mouse-up,
    // cancellation or native drag handoff; live receipts continue updating.
    private var heldNotice: (message: String?, rows: Int, summary: String)?
    var trayNotice: (message: String?, rows: Int, summary: String) {
        if let heldNotice, pressedThumbnail != nil { return heldNotice }
        return currentNotice
    }
    private var currentNotice: (message: String?, rows: Int, summary: String) {
        let message = boardFeedback
        return (message, imageRowCount, message == nil ? "" : compactNotice)
    }
    private var compactNotice: String {
        if captureIssue != nil { return "截图\n异常" }
        if let issue = dragPreparationIssue {
            switch issue.kind {
            // The thumbnail names the failure. This button opens the explanation.
            case .retry, .notReady, .missedDrop: return "详情"
            case .deleting: return "正在\n删除"
            case .refresh: return "显示\n异常"
            }
        }
        switch boardFeedbackRecovery {
        case .attachmentPermission: return "检查\n权限"
        case .reloadWarehouse: return "读取\n失败"
        case .retryAttachment: return "附加\n失败"
        case nil: return presentedAttachmentFeedback != nil && !presentsGeneralIssue ? "核对\n草稿" : "查看\n原因"
        }
    }
    @ObservationIgnored private var activationGeneration: UInt64 = 0
    @ObservationIgnored private var browserActivation: NSObjectProtocol?
    @ObservationIgnored private let activationNotifications: NotificationCenter
    /// The warehouse reads the original store; current/history are not separate stores or modes.
    private struct WarehouseSnapshot {
        let rows: [AssetRecord]
        private let indices: [UUID: Int]

        init(_ rows: [AssetRecord]) {
            self.rows = rows
            indices = Dictionary(uniqueKeysWithValues: rows.indices.lazy.map { (rows[$0].id, $0) })
        }

        subscript(id: UUID) -> AssetRecord? { indices[id].map { rows[$0] } }
    }
    // Publish rows and their lookup as one snapshot. A visible cell must not
    // linearly rescan all history on every native scroll or resize callback.
    private var warehouse = WarehouseSnapshot([])
    var warehouseRows: [AssetRecord] { warehouse.rows }
    func displayedRow(_ id: UUID) -> AssetRecord? { warehouse[id] }
    @ObservationIgnored private var exitingRows: [AssetRecord] = []
    @ObservationIgnored private var screenshotExpiry: Task<Void, Never>?
    var hasScheduledScreenshotExpiry: Bool { screenshotExpiry != nil }
    @ObservationIgnored private var lifecycleObservers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored var visibilityNow: () -> Date = { .now }
    @ObservationIgnored weak var previewThumbnail: ThumbnailHit.HitView?
    private var displayPreferences = TrayDisplayPreferences() {
        didSet {
            if !displayPreferences.screenshotHoverPreview { previewThumbnail?.endPreview() }
        }
    }
    private var capturePreferencesIssue: String?
    private var damagedCapturePreferences: Data?
    public private(set) var builtInCaptureDisabled = false
    public var canRepairCapturePreferences: Bool { damagedCapturePreferences != nil }
    public private(set) var captureSettingsUnavailable = false
    private var displayPreferencesIssue: String?
    @ObservationIgnored private var damagedDisplayDocument: Data?
    public var preferencesIssue: String? {
        let issues = [capturePreferencesIssue, displayPreferencesIssue].compactMap { $0 }
        return issues.isEmpty ? nil : issues.joined(separator: "\n")
    }
    public var screenshotHoverPreview: Bool { displayPreferences.screenshotHoverPreview }
    var permitsHoverPreview: Bool {
        screenshotHoverPreview && active && connected && !hidden && !presentationPaused && !privatePresentation
            && !captureSessionActive
    }
    public var screenshotDisplaySeconds: TimeInterval? { displayPreferences.screenshotSeconds }
    @ObservationIgnored private(set) var historyScrollOffset: CGFloat = 0
    // One presentation anchor follows this same module through a full-screen
    // collapse, view remount or display rotation. It is not a second queue.
    @ObservationIgnored var warehouseScrollAnchor: TrayWarehouseAnchor?
    private(set) var browsingWarehouse = false
    public private(set) var captureSessionActive = false
    /// Presentation-only query; automatic board changes cannot cancel a capture or drag.
    public var blocksAutomaticBoardPresentation: Bool {
        captureSessionActive || pendingBoardCapture != nil || pointer.isHolding ||
            pressedThumbnail?.isPreparingHeldDrag == true || !dragOriginalUses.isEmpty
    }
    @ObservationIgnored private var pendingBoardCapture: Task<Void, Never>?
    private var reattachmentIntents: [UUID: (revision: Int64, operationID: UUID)] = [:]
    private var sequence = TraySequence()
    var latestSlots: [TrayContentSlot] {
        sequence.defaultIDs.map(TrayContentSlot.shot) + ((!connected || captureEntry) ? [.camera] : [])
    }
    var slots: [TrayContentSlot] {
        let chronology = warehouseRows.reversed().map(\.id)
        return sequence.displayOrder(chronology: chronology).map(TrayContentSlot.shot)
            + ((!connected || captureEntry) ? [.camera] : [])
    }
    /// The workbench renders capture controls in the selector.
    /// The legacy camera sentinel remains in the sequence model for chronology
    /// compatibility, but is not a thumbnail cell or a second function button.
    var latestImageSlots: [TrayContentSlot] { latestSlots.filter { if case .shot = $0 { true } else { false } } }
    var imageSlots: [TrayContentSlot] { slots.filter { if case .shot = $0 { true } else { false } } }
    var hasCompactLatestRow: Bool { sequence.defaultIDs.isEmpty }
    var hasScrollableOverflow: Bool { warehouseRows.count > sequence.defaultIDs.count }
    public var hasRecentHistory: Bool { hasScrollableOverflow }
    // Scrolling opens the same sequence once; changes to individual records
    // cannot repeatedly change the outer height while a gesture is in progress.
    /// The continuous image-and-camera projection remains available to callers
    /// that present the entry inline. The domain header uses the image viewport.
    public var rowCount: Int {
        if browsingWarehouse { return min(2, max(1, (slots.count + 1) / 2)) }
        return hasCompactLatestRow ? 0 : min(2, (latestSlots.count + 1) / 2)
    }
    /// Retained history needs a real scroll hit area even after every current
    /// image expires. Its empty resting viewport unfolds the same chronology on
    /// the first wheel gesture; no expired item is made current again.
    public var imageViewportCount: Int {
        let current = browsingWarehouse ? warehouseRows.count : sequence.defaultIDs.count
        return min(TraySequence.defaultCapacity, max(current, warehouseRows.isEmpty ? 0 : 1))
    }
    public var imageRowCount: Int { (imageViewportCount + 1) / 2 }
    func recordScrollOffset(_ value: CGFloat, browsing: Bool) {
        historyScrollOffset = max(0, value)
        browsingWarehouse = browsing
    }

    func retainAfterFailedAttachment(_ id: UUID) {
        let eligible = Set(warehouseRows.filter { displayPreferences.isCurrent($0, at: visibilityNow()) }.map(\.id))
        sequence.retainAfterFailure(id, chronology: warehouseRows.reversed().map(\.id), eligible: eligible)
    }

    private(set) var rows: [AssetRecord] = []
    public var visibleIDs: [UUID] { sequence.defaultIDs }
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
    @ObservationIgnored private var feedbackPresentationEpoch = UUID()
    @ObservationIgnored private var presentedFeedbackAsset: UUID?
    private var presentedAttachmentFeedback: String?
    /// The durable last-result explanation remains in settings/history. Only
    /// the current user action may present it in the board's feedback row.
    var boardFeedback: String? {
        if let captureIssue {
            // The host presents one live, actionable guide. Do not duplicate
            // that grant request over the thumbnails or reserve a footer.
            return captureIssueRequiresPermission && screenCapturePermissionRequired != nil ? nil : captureIssue
        }
        guard !captureSessionActive else { return nil }
        if let immediate = dragPreparationIssue?.message ?? (presentsGeneralIssue ? generalIssue : nil) ?? warehouseReadIssue {
            return immediate.hasPrefix("正在") ? nil : immediate
        }
        guard let message = presentedAttachmentFeedback,
              !message.hasPrefix("已"), !message.hasPrefix("正在") else { return nil }
        return message
    }
    /// Only actionable failures and unconfirmed results reserve a footer. It
    /// never covers the capture controls or an image's click/drag target.
    public var feedbackHeight: Double { boardFeedback == nil ? 0 : WorkbenchVisualPolicy.trayFeedbackHeight }
    var boardFeedbackRecovery: TrayFeedbackRecovery? {
        guard boardFeedback != nil else { return nil }
        if captureIssue != nil { return nil }
        if dragPreparationIssue != nil { return nil }
        if presentsGeneralIssue, generalIssue != nil {
            return generalIssueRequiresAttachmentPermission && attachmentPermissionRequired != nil ? .attachmentPermission : nil
        }
        if warehouseReadIssue != nil { return .reloadWarehouse }
        guard let id = presentedFeedbackAsset,
              warehouse[id]?.status == .failed else { return nil }
        return .retryAttachment(id)
    }
    func recoverFromBoardFeedback(_ recovery: TrayFeedbackRecovery) async {
        // A stale open explanation must not retry a now-unconfirmed receipt.
        // The recovery button is a new explicit user action, never an observer retry.
        guard boardFeedbackRecovery == recovery else { return }
        switch recovery {
        case .attachmentPermission: attachmentPermissionRequired?()
        case .reloadWarehouse: await refresh()
        case .retryAttachment(let id):
            guard let row = warehouse[id], let press = beginPress(row) else { return }
            await finishPress(press)
        }
    }
    /// The compact cancel control retains the same explanation when only the
    /// minimized rail is visible; the full board also shows its readable footer.
    var activeCaptureFeedback: String? { captureSessionActive ? boardFeedback : nil }
    @ObservationIgnored private var permissionRequest = UUID()
    @ObservationIgnored private var attachmentRefresh = UUID()
    @ObservationIgnored private var attachmentClick = UUID()
    @ObservationIgnored private var attachmentAccessTask: Task<Void, Never>?
    @ObservationIgnored private(set) var attachmentDiagnosisTask: Task<Void, Never>?
    @ObservationIgnored private var permissionInspection = UUID()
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
    private var automationPermissionState: AutomationPermissionState = .unavailable
    private var checkedAttachmentBrowser: AttachmentBrowser?
    private var browserJavaScriptDenied = false
    public var automationPermissionStatus: String {
        let browser = checkedAttachmentBrowser.map { $0 == .chrome ? "Chrome" : "Edge" } ?? "最近检查的浏览器"
        let state: String
        switch automationPermissionState {
        case .notNeeded: state = "不需要"
        case .notRequested: state = "尚未授权"
        case .granted: state = "已授权"
        case .denied: state = "已被 macOS 拒绝"
        case .browserNotRunning: state = "浏览器未运行"
        case .browserNotInstalled: state = "未安装浏览器"
        case .unavailable: state = "暂不可核实"
        }
        return "\(browser)：\(state)"
    }
    public var browserJavaScriptPermissionStatus: String {
        browserJavaScriptDenied ? "上次附加被浏览器拒绝" : "实际附加时核验"
    }
    public private(set) var mayAttach = false
    public private(set) var captureEntry = false
    public private(set) var captureSelection: TrayCapture?
    public private(set) var defaultCapture: TrayCapture = .window
    // A preference edit must not rearrange the active modes under the pointer.
    private(set) var boardCaptureDefault: TrayCapture = .window
    private var storedGeneralIssue: String?
    private var generalIssueRequiresAttachmentPermission = false
    @ObservationIgnored private var generalIssueIsCollection = false
    private var backgroundAttachmentIssue: String?
    private var warehouseReadIssue: String?
    private var dragPreparationIssue: (assetID: UUID, message: String, kind: DragNoticeKind)?
    private var presentsGeneralIssue = true
    private var generalIssue: String? {
        get { storedGeneralIssue }
        set {
            storedGeneralIssue = newValue
            generalIssueIsCollection = false
            generalIssueRequiresAttachmentPermission = newValue != nil && newValue == attachmentAccessNotice
                && automationPermissionState == .denied
            // A later file/attachment action owns the visible feedback, even
            // when it reports the same message as its previous attempt.
            if newValue != nil { captureIssue = nil; presentsGeneralIssue = true }
        }
    }
    private var captureIssue: String?
    private var captureIssueRequiresPermission = false
    @ObservationIgnored public var screenCapturePermissionRequired: (() -> Void)?
    @ObservationIgnored public var attachmentPermissionRequired: (() -> Void)?
    public var issue: String? { captureIssue ?? remainingIssues }
    public var settingsIssue: String? {
        captureIssueRequiresPermission && screenCapturePermissionRequired != nil ? remainingIssues : issue
    }
    private var remainingIssues: String? {
        dragPreparationIssue?.message ?? generalIssue ?? warehouseReadIssue ?? preferencesIssue ?? backgroundAttachmentIssue
    }
    private(set) var menuOrder = TrayCapture.menuCases
    private var hidden = false
    private(set) var arrival: TrayArrival?
    private(set) var flyingID: UUID?
    @ObservationIgnored private var flight: MagnetFlightPresenter?

    func cancelArrival() { arrival = nil; flight?.cancel(); flyingID = nil }
    func presentArrival(_ row: AssetRecord, view: NSView, left: Bool, image: CGImage, frame: CGRect? = nil) {
        let imageFrame = frame ?? view.bounds
        guard let hint = arrival, hint.id == row.id, !hidden, !pointer.isHolding,
              row.status == .pending, acceptedRows[row.id] == row.visibilityRevision,
              let window = view.window, window.isVisible, let screen = window.screen,
              !imageFrame.isEmpty, view.visibleRect.contains(imageFrame),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        arrival = nil
        let age = ProcessInfo.processInfo.systemUptime - hint.ready
        guard age >= 0, age < 0.45, let plan = hint.plan(image: row.image, screen: screen,
            target: window.convertToScreen(view.convert(imageFrame, to: nil)), left: left) else { return }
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
    @ObservationIgnored private var presentationPaused = false
    @ObservationIgnored private var privatePresentation = false
    @ObservationIgnored private var resumeSavedCollection = false
    @ObservationIgnored private var exclusions = PresentationExclusions()

    /// Leave the saved grant and the user's own pause untouched. Stop future
    /// observations, but drain work already accepted by the import service.
    public func setPresentationPause(active paused: Bool, privacy: Bool) {
        if paused || privacy { previewThumbnail?.endPreview() }
        if presentationPaused != paused {
            presentationPaused = paused
            if paused {
                collapseMenu()
                pressedThumbnail?.abort()
                cancelInteraction()
                cancelArrival()
                hideLocalDraft()
            }
        }
        guard privatePresentation != privacy else { return }
        privatePresentation = privacy
        if privacy {
            resumeSavedCollection = resumeSavedCollection || (collection != nil && hasSavedCollection)
            haltCollection()
        }
        if let root = owner?.root ?? preferencesRoot,
           exclusions.hasPending || hasSavedCollection || resumeSavedCollection ||
           FileManager.default.fileExists(atPath: CaptureFolderConsent.location(in: root).path) {
            do { try exclusions.record(privateMode: privacy, in: root) }
            catch {
                reportCollectionIssue("无法核对演示期间的截图，已暂停系统截图收录。")
                return
            }
        }
        if !privacy && resumeSavedCollection {
            let ticket = collectionAttempt
            Task { [weak self] in
                guard let self, active, connected, !privatePresentation,
                      collectionAttempt == ticket, let owner else { return }
                await restoreCollection(in: owner)
            }
        }
    }

    @ObservationIgnored private var collection: TrayCollection?
    @ObservationIgnored private var collectionDrain: Task<Void, Never>?
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var ownerDrain: Task<Void, Never>?
    @ObservationIgnored private var drainingOwners = 0
    /// Query the original coordinator; a durable UNKNOWN is not an active upload.
    public func updateRequiresTrayToFinish() async -> Bool {
        func busy() -> Bool {
            connecting || drainingOwners > 0 || pointer.isHolding || pressTask != nil ||
                !resolvingPresses.isEmpty || pressedThumbnail?.isPreparingHeldDrag == true ||
                !dragOriginalUses.isEmpty || owner?.hasInteractiveWork == true
        }
        if busy() { return true }
        guard let owner else { return false }
        let inputActive = await owner.transfer.hasInFlightAttachmentWork
        return inputActive || self.owner !== owner || busy()
    }
    public private(set) var collectionEnabled = false
    public var collectionSourceDirectory: URL? {
        collectionEnabled ? collection?.sourceDirectory : nil
    }

    @ObservationIgnored var captureLocation: @MainActor () -> any CaptureLocationProviding = { SystemCaptureLocationProvider() }
    @ObservationIgnored private var collectionAttempt = UUID()
    public private(set) var hasSavedCollection = false
    public private(set) var collectionStopPending = false

    public func collect(from selected: URL) async { await collect(from: selected, provider: captureLocation()) }
    func collect(from selected: URL, provider: any CaptureLocationProviding, restoring: CaptureFolderConsent? = nil) async {
        guard active, connected, !privatePresentation, let owner, collection == nil else { return }
        let ticket = UUID()
        collectionAttempt = ticket
        // A rapid return to presentation mode may interrupt a pending restore
        // before collection is assigned. Keep that intent until this attempt ends.
        resumeSavedCollection = restoring != nil
        defer { if collectionAttempt == ticket { resumeSavedCollection = false } }
        await collectionDrain?.value
        guard self.owner === owner, collection == nil, collectionAttempt == ticket else { return }
        var failureContext = CaptureDiagnosticContext.source
        do {
            let paused = try await owner.store.capturePaused()
            guard self.owner === owner, collection == nil, collectionAttempt == ticket else { return }
            guard !paused || (productAttachments && restoring == nil) else {
                reportCollectionIssue("截图收录已暂停。选择当前系统截图目录即可继续；已有截图保留。"); return
            }
            let currentSource: URL
            do { currentSource = try await provider.currentDirectory() }
            catch { throw CaptureFolderFailure.unreadableSystemLocation }
            guard self.owner === owner, collection == nil, collectionAttempt == ticket else { return }
            _ = try CaptureFolderFailure.directoryIdentity(currentSource)
            guard selected.standardizedFileURL.path == currentSource.standardizedFileURL.path else {
                throw CaptureFolderFailure.wrongSystemLocation
            }
            let consent = try restoring ?? (productAttachments ? CaptureFolderConsent(selected: selected) : nil)
            try exclusions.flush(in: owner.root)
            let current = try TrayCollection(owner: owner, selected: selected, provider: provider, consent: consent) { [weak self] notice in
                guard let self, self.collectionAttempt == ticket else { return }
                self.haltCollection()
                self.reportCollectionIssue(notice)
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
                collectionStopPending = false
            }
            hasSavedCollection = consent != nil
            collectionEnabled = true; clearCollectionIssue()
        } catch {
            if self.owner === owner, collectionAttempt == ticket {
                haltCollection()
                reportCollectionIssue((error as? CaptureFolderFailure)?.localizedDescription
                    ?? CaptureDiagnostic.classify(error, context: failureContext).userMessage)
            }
        }
    }

    private func restoreCollection(in owner: TrayOwner) async {
        guard productAttachments, self.owner === owner else { return }
        // Reconnect may retry a failed revocation, never the old grant.
        if collectionStopPending { stopCollecting(); return }
        if privatePresentation { resumeSavedCollection = true; return }
        resumeSavedCollection = false
        do {
            guard let consent = try CaptureFolderConsent.read(in: owner.root) else { hasSavedCollection = false; return }
            hasSavedCollection = true
            let selected = try consent.directory()
            await collect(from: selected, provider: captureLocation(), restoring: consent)
        } catch {
            hasSavedCollection = true
            reportCollectionIssue((error as? CaptureFolderFailure)?.localizedDescription
                ?? "原截图目录暂时无法核对。可在目录恢复后重新检查，或选择新目录。")
        }
    }

    public func recheckCollection() async {
        guard hasSavedCollection, collection == nil, let owner else { return }
        await restoreCollection(in: owner)
    }

    /// Explicit stop forgets the picker grant. Closing the Host only stops this watch.
    public func stopCollecting() {
        resumeSavedCollection = false
        haltCollection()
        guard productAttachments, let owner else { clearCollectionIssue(); return }
        do {
            try CaptureFolderConsent.forget(in: owner.root)
            collectionStopPending = false
            hasSavedCollection = false
            clearCollectionIssue()
        } catch {
            collectionStopPending = true
            hasSavedCollection = true
            reportCollectionIssue("本次已停止收录，但未能移除保存的目录授权。重开 Nearpane 后可能恢复收录，请恢复写入权限并重试停止。")
        }
    }
    private func reportCollectionIssue(_ message: String) {
        generalIssue = message
        generalIssueIsCollection = true
    }
    private func clearCollectionIssue() {
        // A subsequent file, capture or preference failure owns its feedback.
        if generalIssueIsCollection { generalIssue = nil }
    }
    private func haltCollection() {
        if !privatePresentation { resumeSavedCollection = false }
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
    }

    public convenience init(existingRoot: URL, testSession: URL? = nil, localOnly: Bool = false, productAttachments: Bool = false,
                            moduleResources: URL? = nil) {
        let product = productAttachments && testSession == nil && !localOnly
        self.init(productAttachments: product, preferencesRoot: existingRoot, archiveOpen: { change, error in
            // Saved user media remains readable after the official module is
            // removed. No adapter program, preparation, permission or watcher.
            try await TrayOwner.existing(root: existingRoot, localOnly: true, recoverImports: false,
                                         notify: change, report: error)
        }) { change, error in
            try await TrayOwner.existing(root: existingRoot, testSession: testSession, localOnly: localOnly,
                                         productAttachments: product, moduleResources: moduleResources, notify: change, report: error)
        }
        self.localOnly = localOnly
    }
    init(productAttachments: Bool = false, preferencesRoot: URL? = nil, archiveOpen: Open? = nil,
         activationNotifications: NotificationCenter? = nil, open: @escaping Open) {
        self.productAttachments = productAttachments
        self.activationNotifications = activationNotifications ?? NSWorkspace.shared.notificationCenter
        self.preferencesRoot = preferencesRoot
        self.open = open
        self.openReadOnlyArchive = archiveOpen ?? open
        if let preferencesRoot {
            loadCapturePreferences(in: preferencesRoot)
            loadDisplayPreferences(in: preferencesRoot)
        }
    }
    public func start() throws {
        guard !active else { return }
        active = true
        let generation = activationGeneration
        Task {
            // An official module may be installed and enabled after Host startup.
            // Its first connection belongs to this enabled lifetime, not to the
            // old candidate reconnect preference or a read-only archive view.
            guard active, generation == activationGeneration, productAttachments else { return }
            await connect()
        }
    }
    public func stop() { active = false; activationGeneration &+= 1; disconnect() }
    public func suspend() { stop() }
    public func resume() throws { try start() }
    public func perform(_ action: ModuleAction) throws {}
    public func snapshot() throws -> ModuleProjection { .init(message: "Screenshot tray") }

    public func connect() async {
        guard active, !connecting, owner == nil else { return }
        closeArchive()
        connecting = true; generalIssue = nil; captureIssue = nil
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
                guard let self, epoch == entry else { return }; generalIssue = message
            })
            guard active, epoch == entry else { value.close(); return }
            value.arrived = { [weak self] evidence in
                guard let self, epoch == entry, !hidden, !presentationPaused else { return }
                cancelArrival(); arrival = evidence
            }
            value.exposureChanged = { [weak self] hidden in
                guard let self, self.epoch == entry else { return }; self.exposureChanged?(hidden)
            }
            value.captureSessionChanged = { [weak self] selection, sessionActive in
                guard let self, epoch == entry else { return }
                let wasSelecting = captureSelection != nil
                captureSessionActive = sessionActive
                if sessionActive { previewThumbnail?.endPreview() }
                if let selection {
                    captureSelection = selection
                    if !wasSelecting { dismissBoardAttachmentFeedback() }
                    expanded = true
                } else if !sessionActive {
                    captureSelection = nil
                    expanded = false
                } else {
                    // A transient nil selection is not a session end. Retain the
                    // selected mode and the same live board/panel presentation.
                    expanded = true
                }
            }
            value.captureIssueChanged = { [weak self] message in
                guard let self, self.epoch == entry else { return }
                captureIssue = message
                captureIssueRequiresPermission = false
            }
            value.capturePermissionRequired = { [weak self] in
                guard let self, self.epoch == entry else { return }
                captureIssueRequiresPermission = true
                screenCapturePermissionRequired?()
            }
            value.reviewCaptureWindow = reviewCaptureWindow
            if productAttachments {
                let saved = try await value.store.checkpoint(for: Self.consentKey)
                let last = try await value.store.checkpoint(for: Self.feedbackKey)
                guard active, epoch == entry else { value.close(); return }
                // Clicking a screenshot is the attachment request. New profiles do
                // not need a second Nearpane opt-in before that explicit action.
                // The ordinary native path no longer has a separate product
                // authorization switch. Its actual Apple Event enforces TCC.
                let consent = saved.flatMap { $0.count == 1 ? DraftConsent(rawValue: $0[$0.startIndex]) : nil }
                    ?? (saved == nil ? .enabled : .off)
                mayAttach = value.resolvesAttachmentTargetsOnClick || consent == .enabled
                savedAttachmentConsent = value.resolvesAttachmentTargetsOnClick || consent != .off
                attachmentAccessNotice = !value.resolvesAttachmentTargetsOnClick && consent == .needsRecheck
                    ? "重新检查草稿附加权限后可继续。" : nil
                currentFeedbackAsset = last.flatMap { UUID(uuidString: String(decoding: $0, as: UTF8.self)) }
            }
            localDraft.bind(value)
            owner = value; connected = true; captureEntry = value.captureEntry
            preferencesRoot = value.root
            loadDisplayPreferences(in: value.root)
            observeVisibilityClock()
            // The preference chooses the initial one of exactly three modes.
            // Temporary switches never rewrite the saved default.
            defaultCapture = TrayCapture.allCases.first { $0.mode == value.defaultMode } ?? .window
            // A preference can change while the asynchronous connection opens.
            // Re-read the saved choice without creating another capture session.
            if FileManager.default.fileExists(atPath: value.root.appendingPathComponent("capture-entry-settings.json").path) {
                loadCapturePreferences(in: value.root)
            }
            menuOrder = TrayCapture.menuCases
            // No target discovery, external observation, capture or upload on opening a library.
            await refresh()
            guard active, epoch == entry, owner === value else { return }
            await restoreCollection(in: value)
            // Restoring a saved folder can suspend on the system location or
            // database. Disconnect may already have retired this lifetime.
            // Never install an observer after its owning connection has closed.
            guard active, epoch == entry, owner === value else { return }
            if productAttachments {
                browserActivation = activationNotifications.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self, weak value] _ in
                    Task { @MainActor [weak self, weak value] in
                        guard let self, let value, active, epoch == entry, owner === value else { return }
                        prepareAttachments(invalidate: true)
                    }
                }
                prepareAttachments()
            }
        } catch { if epoch == entry { generalIssue = (error as? LibraryError)?.localizedDescription ?? "无法连接此资料库。原文件已保留。" } }
    }
    public func disconnect() {
        previewThumbnail?.endPreview()
        resumeSavedCollection = false
        localDraft.disconnect()
        pendingBoardCapture?.cancel()
        pendingBoardCapture = nil
        pressedThumbnail?.abort()
        if let browserActivation { activationNotifications.removeObserver(browserActivation) }
        browserActivation = nil
        attachmentAccessTask?.cancel(); attachmentAccessTask = nil
        attachmentClick = UUID(); attachmentRefresh = UUID()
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
        dismissBoardAttachmentFeedback()
        savedAttachmentConsent = false; attachmentAccessNotice = nil
        permissionRequest = UUID(); permissionInspection = UUID()
        automationPermissionState = .unavailable; checkedAttachmentBrowser = nil
        browserJavaScriptDenied = false
        exposureChanged?(false)
        for task in settling.values { task.cancel() }
        settling.removeAll()
        screenshotExpiry?.cancel(); screenshotExpiry = nil
        for (center, token) in lifecycleObservers { center.removeObserver(token) }
        lifecycleObservers = []
        rows = []; warehouse = WarehouseSnapshot([]); exitingRows = []; sequence.reset(); historyScrollOffset = 0; browsingWarehouse = false
        warehouseScrollAnchor = nil
        reattachmentIntents = [:]
        acceptedRows = [:]; swallowing = []; expanded = false
        captureSelection = nil; captureSessionActive = false
        captureEntry = false; mayAttach = false; connected = false; connecting = false; generalIssue = nil; captureIssue = nil
        backgroundAttachmentIssue = nil; warehouseReadIssue = nil; dragPreparationIssue = nil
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

    public func inspectAttachmentPermissions(in browser: AttachmentBrowser? = nil) async {
        guard !localOnly, let owner else { return }
        let inspection = UUID(), authorization = permissionRequest
        permissionInspection = inspection
        let result: AutomationPermissionState
        if let browser {
            let (availability, target) = TrayPermissionBrowserSelection.selectBrowser(browser)
            if let target { result = await owner.checkPermission(false, target.session) }
            else { result = availability ?? .unavailable }
        } else {
            result = await owner.checkPermission(false, nil)
        }
        guard self.owner === owner, permissionInspection == inspection,
              permissionRequest == authorization else { return }
        automationPermissionState = result
        checkedAttachmentBrowser = browser
        attachmentAccessNotice = result.attachmentNotice
    }

    public func authorizeAttachments(in browser: AttachmentBrowser? = nil, expectedSession: String? = nil) async {
        guard !localOnly, let checkPermission = owner?.checkPermission else { return }
        weak var expectedOwner = owner
        let request = UUID(), inspection = UUID()
        permissionRequest = request; permissionInspection = inspection; attachmentRefresh = UUID()
        let result: AutomationPermissionState
        if let expectedSession {
            result = await checkPermission(true, expectedSession)
        } else if let browser {
            let (availability, target) = TrayPermissionBrowserSelection.selectBrowser(browser)
            if let target { result = await checkPermission(true, target.session) }
            else { result = availability ?? .unavailable }
        } else {
            result = await checkPermission(true, nil)
        }
        let allowed = result == .granted
        guard let owner = expectedOwner, self.owner === owner, permissionRequest == request, !Task.isCancelled else { return }
        if permissionInspection == inspection {
            automationPermissionState = result
            checkedAttachmentBrowser = browser
            attachmentAccessNotice = result.attachmentNotice
        }
        if browser != nil, !allowed, mayAttach { return }
        if !allowed {
            mayAttach = false
            cancelInteraction()
            observe?.cancel()
        }
        if productAttachments && !owner.resolvesAttachmentTargetsOnClick {
            let consent: DraftConsent = allowed ? .enabled : (savedAttachmentConsent ? .needsRecheck : .off)
            let saved = await saveConsent(consent, owner: owner).value
            guard self.owner === owner, permissionRequest == request, !Task.isCancelled else { return }
            guard saved else { generalIssue = "未能保存草稿附加授权。"; return }
            savedAttachmentConsent = consent != .off
        }
        if owner.resolvesAttachmentTargetsOnClick { savedAttachmentConsent = true }
        mayAttach = allowed
        prepareAttachments(invalidate: true)
        if allowed && owner.mayObserveTestClaim() { scheduleObservation(owner, feedbackEpoch: feedbackPresentationEpoch) }
        generalIssue = nil
    }

    /// Read existing system access after a browser returns or Settings closes.
    /// This never prompts, chooses a draft, sends an image or revives a saved off choice.
    @discardableResult public func refreshAttachmentAccess() async -> Bool {
        guard productAttachments, !localOnly, active, savedAttachmentConsent,
              let checkPermission = owner?.checkPermission else { return mayAttach }
        // System permission reads do not own the media library. A stopped
        // module must release its lock even if macOS has not answered yet.
        weak var expectedOwner = owner
        let request = permissionRequest, refresh = UUID()
        attachmentRefresh = refresh; permissionInspection = refresh
        let session = owner?.resolvesAttachmentTargetsOnClick == true ? owner?.permissionSessionForClick() : nil
        let result = await checkPermission(false, session)
        guard let owner = expectedOwner, self.owner === owner, active, savedAttachmentConsent,
              permissionRequest == request, attachmentRefresh == refresh, !Task.isCancelled else { return false }
        if result == .granted, let previousNotice = attachmentAccessNotice, generalIssue == previousNotice {
            generalIssue = nil
        }
        if permissionInspection == refresh {
            automationPermissionState = result
            checkedAttachmentBrowser = nil
            attachmentAccessNotice = result.attachmentNotice
        }
        // A passive Settings read can be unavailable while this app owns focus.
        // It reports the check, but must not cancel or veto the next real input.
        if owner.resolvesAttachmentTargetsOnClick {
            mayAttach = true
            return true
        }
        let wasSuspended = !mayAttach
        mayAttach = result == .granted
        if mayAttach {
            if wasSuspended {
                let saved = await saveConsent(.enabled, owner: owner).value
                guard self.owner === owner, permissionRequest == request, attachmentRefresh == refresh else { return false }
                if !saved { generalIssue = "权限已恢复，但暂时未能保存设置。" }
            }
        } else {
            owner.webAdapter?.retirePreparedTargets()
            cancelInteraction()
            observe?.cancel()
        }
        return mayAttach
    }

    private func requestAttachmentAccessFromClick(_ press: TrayPress) {
        guard productAttachments, !localOnly, active, let owner, attachmentAccessTask == nil else { return }
        guard let session = owner.permissionSessionForClick() else {
            generalIssue = "请先打开要附加的浏览器草稿，再点截图；也可直接拖入原图。"
            return
        }
        let request = UUID(), current = interaction
        attachmentClick = request
        generalIssue = "正在检查浏览器权限，截图仍在托盘中。"
        attachmentAccessTask = Task { [weak self, weak owner] in
            guard let self else { return }
            defer { if attachmentClick == request { attachmentAccessTask = nil } }
            guard owner != nil, self.owner === owner, active, !hidden, interaction == current, !Task.isCancelled else { return }
            await authorizeAttachments(expectedSession: session)
            guard owner != nil, self.owner === owner, active, attachmentClick == request, !Task.isCancelled else { return }
            guard mayAttach else { generalIssue = attachmentAccessNotice; return }
            // This path starts before macOS allows us to freeze a draft.
            // A process session cannot distinguish two tabs or a replaced
            // composer. Never synthesize a second press on a different draft.
            guard interaction == current, !hidden, press.feedbackEpoch == feedbackPresentationEpoch else { return }
            generalIssue = AttachmentAccessPrompt.afterGrant(item: "截图")
        }
    }

    private func attachmentAccessPress(_ row: AssetRecord, fromHistory: Bool) -> TrayPress {
        // Mouse-down may become a drag. Only finishPress requests permission;
        // cancellation/dragging never opens a system prompt or starts an input.
        .init(id: row.id, revision: row.visibilityRevision, epoch: interaction,
              feedbackEpoch: feedbackPresentationEpoch, target: Task { throw CancellationError() },
              fromHistory: fromHistory, requestsAttachmentAccess: true)
    }

    public func disableAttachments() async {
        guard productAttachments, let owner else { return }
        let request = UUID()
        permissionRequest = request; permissionInspection = UUID(); attachmentRefresh = UUID(); attachmentClick = UUID()
        attachmentAccessTask?.cancel(); attachmentAccessTask = nil
        savedAttachmentConsent = false; attachmentAccessNotice = nil
        mayAttach = false
        owner.webAdapter?.retirePreparedTargets()
        cancelInteraction()
        observe?.cancel()
        if await !saveConsent(.off, owner: owner).value, self.owner === owner, permissionRequest == request {
            generalIssue = "本次已关闭草稿附加，但未能保存设置。"
        }
    }

    public func surfaceHidden(_ value: Bool) {
        hidden = value
        if value {
            previewThumbnail?.endPreview()
            // An opening library can outlive its source board. Never present a
            // delayed selector after the last surface has gone away. An active
            // exposure temporarily hides its own panel and must still finish.
            pendingBoardCapture?.cancel()
            pendingBoardCapture = nil
            pressedThumbnail?.abort()
            cancelInteraction()
            cancelArrival()
        }
        prepareAttachments(invalidate: value)
    }
    @discardableResult func prepareAttachments(invalidate: Bool = false) -> Task<Void, Never>? {
        guard let owner, owner.webAdapter != nil else { return nil }
        // The ordinary product binds the actual user click. Background leases
        // and permission probes cannot make that action eligible or ineligible.
        if owner.resolvesAttachmentTargetsOnClick { return nil }
        guard active, !hidden, mayAttach || (productAttachments && savedAttachmentConsent) else {
            owner.webAdapter?.retirePreparedTargets(); return nil
        }
        let checkPermission = owner.checkPermission
        return Task { [weak self, weak owner] in
            guard let self, owner != nil, self.owner === owner, active, !hidden else { return }
            let allowed: Bool
            if productAttachments { allowed = await refreshAttachmentAccess() }
            else { allowed = await checkPermission(false, nil) == .granted }
            guard let owner, self.owner === owner, active, !hidden, mayAttach, let web = owner.webAdapter else { return }
            if allowed { web.prepareForUpcomingClick(invalidate: invalidate, maintain: !warehouseRows.isEmpty) }
            // The product refresh already retires targets for a current denial.
            // It also returns false for a superseded check: that stale reply must
            // not revoke the newer check's successfully prepared draft.
            else if !productAttachments { web.retirePreparedTargets() }
        }
    }

    public func setScreenshotDisplaySeconds(_ seconds: TimeInterval?) {
        setScreenshotDisplay(.duration(seconds), fallback: "未能保存截图显示时间，原设置保持不变。")
    }

    public func setScreenshotHoverPreview(_ enabled: Bool) {
        setScreenshotDisplay(.hoverPreview(enabled), fallback: "未能保存悬停预览设置，原设置保持不变。")
    }

    private func setScreenshotDisplay(_ edit: TrayDisplayPreferences.ScreenshotEdit, fallback: String) {
        do {
            let previousDuration = screenshotDisplaySeconds
            try editPreferences { root in
                displayPreferences = try TrayDisplayPreferences.saveScreenshotSetting(
                    edit, in: root, repair: damagedDisplayDocument)
            }
            damagedDisplayDocument = nil
            if generalIssue == displayPreferencesIssue { generalIssue = nil }
            displayPreferencesIssue = nil
            if connected && previousDuration != screenshotDisplaySeconds {
                sequence.reset()
                recomputeVisibleScreenshots()
            }
        } catch {
            showDisplayIssue(error, fallback: fallback)
            generalIssue = displayPreferencesIssue
        }
    }

    /// Read/write only the two preference documents. This never opens the queue,
    /// creates a capture controller, requests a permission, or starts collection.
    private func editPreferences(_ change: (URL) throws -> Void) throws {
        guard let root = owner?.root ?? archiveOwner?.root ?? preferencesRoot else { throw LibraryError.absent }
        if owner != nil || archiveOwner != nil {
            try change(root)
        } else if productAttachments {
            // This path already belongs to the host profile. Resolve normal
            // filesystem aliases instead of rejecting a valid migrated folder
            // or macOS's /var and /tmp ancestors.
            let directory = root.standardizedFileURL.resolvingSymlinksInPath()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try change(directory)
        } else {
            // Legacy standalone libraries still share their existing ownership
            // lock. Editing their settings must not race the standalone app.
            guard (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { throw LibraryError.absent }
            let ownership = try ApplicationInstanceOwnership(root: root)
            try withExtendedLifetime(ownership) { try change(root) }
        }
    }

    private func loadCapturePreferences(in root: URL) {
        do {
            let saved = try ScreenshotEntryPreferences.checked(in: root)
            builtInCaptureDisabled = !saved.builtInScreenshotEnabled
            captureSettingsUnavailable = false
            damagedCapturePreferences = nil
            owner?.applyCapturePreferences(saved)
            if connected { captureEntry = saved.builtInScreenshotEnabled }
            defaultCapture = TrayCapture.allCases.first { $0.mode == saved.defaultMode } ?? .window
            if generalIssue == capturePreferencesIssue { generalIssue = nil }
            capturePreferencesIssue = nil
        } catch {
            if case CaptureSettingsFailure.damaged(let data) = error { damagedCapturePreferences = data }
            else { damagedCapturePreferences = nil }
            captureEntry = false
            builtInCaptureDisabled = false
            captureSettingsUnavailable = true
            capturePreferencesIssue = canRepairCapturePreferences
                ? "默认截图方式损坏，已暂停内置截图。重新开启时会先保留原件。"
                : "无法安全读取默认截图方式，已暂停内置截图。请检查读取权限或使用兼容版本。原设置已保留。"
        }
    }

    private func loadDisplayPreferences(in root: URL) {
        do {
            displayPreferences = try TrayDisplayPreferences.forScreenshots(in: root)
            damagedDisplayDocument = nil
            if generalIssue == displayPreferencesIssue { generalIssue = nil }
            displayPreferencesIssue = nil
        }
        catch {
            displayPreferences.screenshotHoverPreview = false
            showDisplayIssue(error, fallback: "截图显示设置暂时无法读取，悬停预览已关闭。")
        }
    }

    private func showDisplayIssue(_ error: Error, fallback: String) {
        damagedDisplayDocument = nil
        switch error {
        case TrayDisplayPreferences.DisplayReadError.damaged(let data):
            damagedDisplayDocument = data
            displayPreferencesIssue = "截图显示设置损坏。重新选择时长会先保留原文件，再保存新设置。"
        case TrayDisplayPreferences.DisplayReadError.unsupported:
            displayPreferencesIssue = "当前版本不支持这份截图显示设置，原文件已保留。"
        default:
            displayPreferencesIssue = fallback
        }
    }

    private func observeVisibilityClock() {
        guard lifecycleObservers.isEmpty else { return }
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
                               (NotificationCenter.default, Notification.Name.NSSystemClockDidChange),
                               (NotificationCenter.default, NSApplication.didBecomeActiveNotification)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.active else { return }
                    self.recomputeVisibleScreenshots()
                }
            }
            lifecycleObservers.append((center, token))
        }
    }

    func recomputeVisibleScreenshots(restoring returned: Set<UUID> = []) {
        screenshotExpiry?.cancel(); screenshotExpiry = nil
        guard active, connected else { return }
        let now = visibilityNow()
        let current = warehouseRows.filter { displayPreferences.isCurrent($0, at: now) }
        let ids = Set(current.map(\.id))
        rows = (current + exitingRows.filter { swallowing.contains($0.id) && !ids.contains($0.id) })
            .sorted(by: Self.newerCapture)
        let chronology = warehouseRows.reversed().map(\.id)
        sequence.update(chronology: chronology, eligible: Set(rows.map(\.id)))
        if !returned.isEmpty {
            sequence.retainAfterFailures(returned, chronology: chronology, eligible: ids)
        }
        // Only a current image can expire. Exit animations have their own
        // completion, and a static history needs no recurring scan. Clock
        // changes, wake and activation re-evaluate the absolute deadline.
        guard let duration = displayPreferences.screenshotSeconds,
              let first = current.lazy.map({ $0.image.importedAt }).min() else { return }
        let delay = max(0.02, min(86_400, first.addingTimeInterval(duration).timeIntervalSince(now)))
        screenshotExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.recomputeVisibleScreenshots()
        }
    }

    /// Match QueueStore's immutable sort_at, sequence ordering. A late import or
    /// journal recovery may receive a larger sequence without being a newer shot.
    private nonisolated static func newerCapture(_ lhs: AssetRecord, _ rhs: AssetRecord) -> Bool {
        let left = lhs.image.capturedAt ?? lhs.image.firstSeenAt
        let right = rhs.image.capturedAt ?? rhs.image.firstSeenAt
        return left == right ? lhs.sequence > rhs.sequence : left > right
    }

    func cancelInteraction(preservingPointer: Bool = false) {
        interaction = UUID()
        attachmentDiagnosisTask?.cancel(); attachmentDiagnosisTask = nil
        for task in resolvingPresses.values { abandonPressTarget(task) }
        resolvingPresses.removeAll()
        if !preservingPointer { pointer.cancel() }
        if let pressTask { abandonPressTarget(pressTask) }; pressTask = nil; owner?.cancelPresses()
    }
    func cancelPress(_ press: TrayPress) {
        abandonPressTarget(press.target)
        // A drag ends this press. Its cancelled target is not pending work
        // that should hold a normal quit or update indefinitely.
        if pressTask?.isCancelled == true { pressTask = nil }
    }
    private func abandonPressTarget(_ target: Task<TargetLease, Error>) {
        target.cancel()
        guard let web = owner?.webAdapter else { return }
        Task { if case .success(let frozen) = await target.result { web.abandonFrozenTarget(frozen) } }
    }
    /// The user left the screenshot board. Retire just its feedback and
    /// any not-yet-presented diagnostic request, never the accepted attachment
    /// or native drag and never its durable receipt.
    public func retireBoardFeedbackPresentation() { dismissBoardAttachmentFeedback() }

    private func dismissBoardAttachmentFeedback() {
        feedbackPresentationEpoch = UUID()
        attachmentDiagnosisTask?.cancel(); attachmentDiagnosisTask = nil
        presentedFeedbackAsset = nil
        presentedAttachmentFeedback = nil
        presentsGeneralIssue = false
    }
    private func receiveAttachmentIssue(_ message: String, feedbackEpoch: UUID, requiresPermission: Bool = false) {
        if feedbackEpoch == feedbackPresentationEpoch, !captureSessionActive {
            generalIssue = message
            generalIssueRequiresAttachmentPermission = requiresPermission
        } else {
            // A late result still explains its operation in settings. It must
            // neither regain the board nor replace any newer action's error.
            backgroundAttachmentIssue = message
        }
    }
    public func collapseMenu() {
        pendingBoardCapture?.cancel()
        pendingBoardCapture = nil
        owner?.cancelCapture()
        captureSelection = nil
        expanded = false
    }
    /// Only a physical camera press starts capture. Mounting the image board,
    /// restoring the window or receiving a new image must never take a shot.
    public func startBoardCapture() {
        guard active, !hidden, !presentationPaused, !captureSessionActive, pendingBoardCapture == nil else { return }
        if connected {
            beginBoardCapture()
            return
        }
        // The first press can arrive while the shared library is still opening.
        // An explicit exit retires just the press, not the shared connection.
        pendingBoardCapture = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            await prepareCaptureDomain()
            guard !Task.isCancelled else { return }
            pendingBoardCapture = nil
            if !captureSessionActive { beginBoardCapture() }
        }
    }

    private func beginBoardCapture() {
        guard active, connected, !presentationPaused, captureEntry else { return }
        cancelArrival()
        dismissBoardAttachmentFeedback()
        boardCaptureDefault = defaultCapture
        owner?.capture(boardCaptureDefault)
        acceptanceEvent?("trayButton")
    }

    /// A mode change retires any unfinished selection/countdown synchronously.
    /// PNGs already handed to the importer have their own independent lifetime.
    func pressBoardMode(_ action: TrayCapture) {
        guard !presentationPaused, captureSessionActive, TrayCapture.menuCases.contains(action) else { return }
        if captureSelection == action { endBoardCapture() }
        else { owner?.capture(action, replacingPending: true) }
    }

    public func endBoardCapture() {
        guard pendingBoardCapture != nil || captureSessionActive else { return }
        collapseMenu()
    }
    /// Outside taps only dismiss an unstarted mode chooser. A continuous
    /// capture session keeps its visible cancel target until an explicit exit.
    public func dismissCaptureMenuIfIdle() {
        if !captureSessionActive { expanded = false }
    }
    @ObservationIgnored public var acceptanceEvent: ((String) -> Void)?
    func toggleMenu() {
        if connected && captureEntry && !presentationPaused {
            cancelArrival()
            if expanded { collapseMenu() }
            else {
                dismissBoardAttachmentFeedback()
                expanded = true
                owner?.capture(defaultCapture)
                if captureSelection == nil && !captureSessionActive { expanded = false }
            }
            acceptanceEvent?("trayButton")
        }
    }
    /// Passive domain presentation only prepares the shared library.
    public func prepareCaptureDomain() async {
        guard active else { return }
        if !connected {
            if let connectionTask { await connectionTask.value }
            else { await connect() }
        }
        guard !Task.isCancelled, active, connected, captureEntry else { return }
        cancelArrival()
        dismissBoardAttachmentFeedback()
    }
    public func setBuiltInCaptureEnabled(_ enabled: Bool) {
        saveCaptureChoice(enabled: enabled)
    }

    public func setDefaultCapture(_ action: TrayCapture) {
        guard action.mode != nil else { return }
        saveCaptureChoice(action)
    }

    private func saveCaptureChoice(_ action: TrayCapture? = nil, enabled: Bool? = nil) {
        do {
            try editPreferences { root in
                let url = root.appendingPathComponent("capture-entry-settings.json")
                var preferences: ScreenshotEntryPreferences
                do {
                    preferences = try ScreenshotEntryPreferences.checked(in: root)
                    guard damagedCapturePreferences == nil else { throw CocoaError(.fileReadUnknown) }
                }
                catch CaptureSettingsFailure.damaged(let bytes) {
                    guard enabled == true, bytes == damagedCapturePreferences else { throw CocoaError(.fileReadCorruptFile) }
                    let backup = root.appendingPathComponent("capture-entry-recovery-" + UUID().uuidString)
                    try bytes.write(to: backup, options: .withoutOverwriting)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
                    preferences = ScreenshotEntryPreferences()
                }
                if let mode = action?.mode { preferences.defaultMode = mode }
                if let enabled { preferences.builtInScreenshotEnabled = enabled }
                try preferences.save(to: url)
                defaultCapture = TrayCapture.allCases.first { $0.mode == preferences.defaultMode } ?? .window
                owner?.applyCapturePreferences(preferences)
                if connected { captureEntry = preferences.builtInScreenshotEnabled }
                builtInCaptureDisabled = !preferences.builtInScreenshotEnabled
                captureSettingsUnavailable = false
                damagedCapturePreferences = nil
            }
            if builtInCaptureDisabled { endBoardCapture() }
            if generalIssue == capturePreferencesIssue { generalIssue = nil }
            capturePreferencesIssue = nil
        } catch {
            capturePreferencesIssue = enabled == nil ? "未能保存默认截图方式，原设置保持不变。"
                : "未能保存内置截图开关，原设置保持不变。"
            generalIssue = capturePreferencesIssue
        }
    }

    func captureLabel(for action: TrayCapture) -> String {
        if captureSelection == action { return "当前为" + action.label + "，点按退出截图" }
        return action.label
    }
    func capture(_ action: TrayCapture) {
        // In 0.0.8 the screenshot mode controls are the visible content of the
        // selected domain, not a nested camera popover. Their availability is
        // governed by module/session state, never the legacy menu-expanded bit.
        guard active, !hidden, !presentationPaused, captureEntry else { return }
        if captureSelection == action { collapseMenu() }
        else { dismissBoardAttachmentFeedback(); owner?.capture(action) }
    }
    /// An explicitly opened compact tool uses the same source, process barrier and import queue.
    /// The ordinary tray can remain suppressed throughout the full-screen interaction.
    public func captureFromFullscreen() {
        guard active, connected, !presentationPaused, captureEntry else { return }
        dismissBoardAttachmentFeedback()
        owner?.capture(defaultCapture)
    }

    /// A grant change clears only an actual permission error. Other capture or
    /// attachment failures retain their own explanation and retry behavior.
    public func refreshSystemPermissions() async {
        let granted = owner?.hasScreenCaptureAccess
        if let granted {
            // Passive revocation withdraws unavailable UI, but a confirmed
            // exposure owns its result until the original backend completes.
            // No Settings notification itself requests another permission.
            owner?.observeScreenCapturePermission(granted)
        }
        if captureIssueRequiresPermission, granted == true {
            captureIssueRequiresPermission = false
            captureIssue = nil
        }
        if active, connected { _ = await refreshAttachmentAccess() }
    }
    func thumbnail(_ row: AssetRecord, pixels: Int, completion: @escaping (CGImage?) -> Void) {
        guard let owner else { completion(nil); return }
        owner.thumbnails.image(for: row.image, maxPixelSize: pixels, completion: completion)
    }
    func dragNotice(for assetID: UUID) -> String? {
        dragPreparationIssue?.assetID == assetID ? dragPreparationIssue?.message : nil
    }

    func dragBadge(for assetID: UUID) -> String? {
        dragPreparationIssue?.assetID == assetID ? dragPreparationIssue?.kind.rawValue : nil
    }

    func reportDragPreparationIssue(_ message: String?, assetID: UUID, session: UUID, kind: DragNoticeKind = .retry) {
        guard active, session == archiveSession else { return }
        if let message { dragPreparationIssue = (assetID, message, kind) }
        else if dragPreparationIssue?.assetID == assetID { dragPreparationIssue = nil }
    }

    func originalBecameReady(_ id: UUID, session: UUID) {
        guard let notice = dragPreparationIssue, notice.assetID == id, notice.kind == .notReady else { return }
        // The previous release did not deliver anything. Only retire the stale
        // readiness reason, keeping the same notice slot until the next action.
        reportDragPreparationIssue("上次未拖出，原图已就绪。请重新拖动。", assetID: id, session: session, kind: .missedDrop)
    }

    func archiveDeletionIsPending(_ id: UUID) -> Bool { archiveDeletions[id] != nil }

    /// Unlike an attachment selection, a drag must not change queue visibility
    /// before the destination accepts it. Protect only the original file here.
    func beginNativeDrag(_ row: AssetRecord, session: UUID) -> UUID? {
        guard session == archiveSession, !archiveDeletionIsPending(row.id),
              warehouse[row.id]?.image == row.image else { return nil }
        // A real new drag supersedes the old explanation. Hover prefetches
        // for unrelated thumbnails must not acknowledge another item's error.
        dragPreparationIssue = nil
        return retainDragOriginal(row.id)
    }

    private func retainDragOriginal(_ id: UUID) -> UUID {
        let use = UUID()
        dragOriginalUses[use] = id
        return use
    }

    func dragOriginalInUse(_ id: UUID) -> Bool { dragOriginalUses.values.contains(id) }

    func releaseDragOriginal(_ use: UUID) {
        guard let id = dragOriginalUses.removeValue(forKey: use), !dragOriginalInUse(id) else { return }
        let waiters = dragOriginalWaiters.removeValue(forKey: id) ?? [:]
        for waiter in waiters.values { waiter.resume() }
    }

    private func awaitDragOriginals(_ id: UUID) async throws {
        try Task.checkCancellation()
        guard dragOriginalInUse(id) else { return }
        let waiting = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume() }
                else { dragOriginalWaiters[id, default: [:]][waiting] = continuation }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.dragOriginalWaiters[id]?.removeValue(forKey: waiting)?.resume()
                if self?.dragOriginalWaiters[id]?.isEmpty == true { self?.dragOriginalWaiters[id] = nil }
            }
        }
        try Task.checkCancellation()
    }

    func finishDrag(_ row: AssetRecord, session: UUID) async {
        guard session == archiveSession, let owner, row.visibility == .visible else { return }
        do {
            // A destination-accepted copy shelves this image without claiming an
            // attachment receipt. The existing visibility transaction preserves
            // its status, original chronology and media and creates no operation.
            try await owner.performWork {
                let ticket = try await owner.store.beginTraySelection(assetID: row.id,
                    expectedRevision: row.visibilityRevision, fromHistory: false, entireWarehouse: true)
                await owner.store.endTraySelection(ticket)
            }
            guard self.owner === owner, session == archiveSession else { return }
            reportDragPreparationIssue(nil, assetID: row.id, session: session)
            await refresh()
        } catch {
            guard self.owner === owner, session == archiveSession else { return }
            reportDragPreparationIssue("图片已拖出，但托盘显示暂时未能更新。", assetID: row.id, session: session, kind: .refresh)
        }
    }
    func archivePage(offset: Int, session: UUID) async throws -> ScreenshotArchivePage {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { throw CancellationError() }
        let batch = try await owner.store.historySnapshot(limit: ScreenshotArchivePage.size + 1, offset: offset)
        let mode = await owner.store.mode
        guard (self.owner === owner || archiveOwner === owner), session == archiveSession else { throw CancellationError() }
        return ScreenshotArchivePage(batch, policy: owner.receiptPolicy, mode: mode)
    }

    func archiveBatch(query: HistoryQuery, offset: Int, throughSequence: Int64?, session: UUID) async throws -> ScreenshotArchiveBatch {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { throw CancellationError() }
        let batch = try await owner.store.historyPage(query: query, offset: offset, throughSequence: throughSequence)
        let mode = await owner.store.mode
        guard (self.owner === owner || archiveOwner === owner), session == archiveSession else { throw CancellationError() }
        return ScreenshotArchiveBatch(batch, policy: owner.receiptPolicy, mode: mode)
    }

    func archiveEntry(id: UUID, session: UUID) async throws -> ScreenshotArchiveEntry? {
        let batch = try await archiveBatch(query: HistoryQuery(text: id.uuidString), offset: 0,
                                           throughSequence: nil, session: session)
        return batch.entries.first { $0.id == id }
    }

    func archiveImage(_ asset: ImportedAsset, pixels: Int, session: UUID, detail: Bool = false) async -> CGImage? {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { return nil }
        let image = await ScreenshotArchiveMedia.shared.preview(asset, root: owner.root, pixels: pixels, detail: detail)
        return session == archiveSession && !Task.isCancelled ? image : nil
    }

    func archiveOriginalData(_ asset: ImportedAsset, session: UUID) async -> Data? {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { return nil }
        let bytes = await ScreenshotArchiveMedia.shared.originalBytes(asset, root: owner.root)
        return session == archiveSession && !Task.isCancelled ? bytes : nil
    }

    func prepareArchiveDragData(_ assets: [ImportedAsset], session: UUID) -> [ArchiveDragPayload] {
        guard session == archiveSession, let root = (owner ?? archiveOwner)?.root,
              assets.allSatisfy({ !archiveDeletionIsPending($0.id) }) else { return [] }
        return assets.map { asset in
            let payload = ArchiveDragPayload(asset, root: root, reader: archiveDragReader)
            archiveExports.add(payload)
            return payload
        }
    }

    private func preserveArchiveExports(_ image: ImportedAsset, root: URL) async throws {
        let live = archiveExports.allObjects.filter { $0.image == image && $0.root == root }
        guard !live.isEmpty else { return }
        guard let descriptor = await ScreenshotArchiveMedia.shared.holdOriginal(image, root: root)
        else { throw CocoaError(.fileReadUnknown) }
        for payload in live { payload.preserve(descriptor) }
    }

    func archiveDragOriginal(_ asset: ImportedAsset, session: UUID) async -> ScreenshotArchiveMedia.DragOriginal? {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { return nil }
        let original = await ScreenshotArchiveMedia.shared.dragOriginal(asset, root: owner.root)
        return session == archiveSession && !Task.isCancelled ? original : nil
    }

    func archiveOriginalURL(_ asset: ImportedAsset, session: UUID) async -> URL? {
        guard let original = await archiveDragOriginal(asset, session: session), original.isCurrent else { return nil }
        return original.url
    }

    @discardableResult func deleteArchiveImage(_ record: AssetRecord, session: UUID) async -> Bool {
        await deleteArchiveImages([record], session: session).contains(record.id)
    }

    @discardableResult func deleteArchiveImages(_ records: [AssetRecord], session: UUID,
                                                onRemoved: (@MainActor @Sendable (UUID) -> Void)? = nil,
                                                beforeDragWait: (@MainActor @Sendable (Set<UUID>) -> Void)? = nil) async -> Set<UUID> {
        guard session == archiveSession, let owner = owner ?? archiveOwner else { return [] }
        // Reserve every new ID before the first suspension, on the same actor
        // as native drag admission. Join only identical, already-admitted work.
        var seen = Set<UUID>()
        var admitted: [AssetRecord] = []
        var joined: [ArchiveDeletion] = []
        for record in records where seen.insert(record.id).inserted {
            if let pending = archiveDeletions[record.id] {
                guard pending.image == record.image else { continue }
                pending.observe(onRemoved)
                joined.append(pending)
            } else {
                let pending = ArchiveDeletion(record.image)
                pending.observe(onRemoved)
                archiveDeletions[record.id] = pending
                admitted.append(record)
            }
        }

        var removed = Set<UUID>()
        if !admitted.isEmpty {
            let dragging = Set(dragOriginalUses.values)
            let batch = UUID()
            let move = moveArchiveFileToTrash
            // Other selected records finish even while a native drag holds one.
            let ordered = admitted.filter { !dragging.contains($0.id) } + admitted.filter { dragging.contains($0.id) }
            try? await owner.performWork {
                // Flush the committed prefix once before an unbounded drag wait.
                // The ordinary batch still rebuilds its grid only once.
                var reportedPrefix = false
                for record in ordered {
                    if !reportedPrefix, dragging.contains(record.id) {
                        reportedPrefix = true
                        if !removed.isEmpty { beforeDragWait?(removed) }
                    }
                    do {
                        try await awaitDragOriginals(record.id)
                        try await retireArchiveImage(record, afterDrag: dragging.contains(record.id),
                                                     owner: owner, batch: batch, move: move)
                        removed.insert(record.id)
                        archiveDeletions[record.id]?.finish(true)
                    } catch {
                        archiveDeletions[record.id]?.finish(false)
                    }
                }
            }
            owner.thumbnails.clear()
            if session == archiveSession {
                localDraft.invalidate(removed)
                archiveRevision &+= 1
                if active, connected {
                    // Do not expose a deleted URL even if the subsequent read fails.
                    warehouse = WarehouseSnapshot(warehouseRows.filter { !removed.contains($0.id) })
                    for id in swallowing.intersection(removed) { settling.removeValue(forKey: id)?.cancel() }
                    swallowing.subtract(removed)
                    exitingRows.removeAll { removed.contains($0.id) }
                    acceptedRows = acceptedRows.filter { !removed.contains($0.key) }
                    recomputeVisibleScreenshots()
                    await refresh()
                }
            }
            // Also resolve joiners if owner shutdown rejected the entire batch.
            for record in admitted { archiveDeletions.removeValue(forKey: record.id)?.finish(false) }
            // A second drag can report “deleting” while refresh() suspends, even
            // after a cancelled delete. Release admission and its notice together.
            if session == archiveSession, let issue = dragPreparationIssue,
               removed.contains(issue.assetID) ||
                (issue.kind == .deleting && admitted.contains { $0.id == issue.assetID }) {
                dragPreparationIssue = nil
            }
        }
        for pending in joined {
            if await pending.completed() { removed.insert(pending.image.id) }
        }
        return removed
    }

    private func retireArchiveImage(_ original: AssetRecord, afterDrag: Bool, owner: TrayOwner, batch: UUID,
                                    move: @Sendable (URL) throws -> Void) async throws {
        // Do not inspect a former pathname on a repeated delete: a new file
        // may already occupy that location. A failed database read still throws.
        guard let current = try await owner.store.asset(id: original.id) else { return }
        guard current.image == original.image else { throw CocoaError(.fileReadCorruptFile) }
        if try await owner.store.isRetiredMedia(original.id) {
            // Historical automatic cleanup can retain a review-only entry.
            // Dismiss that exception without rewriting any attachment facts.
            try await owner.store.dismissRetiredMediaFromHistory(original.id, batch: batch)
            return
        }
        // A just-accepted drag can legitimately shelve this same occurrence.
        // Otherwise keep the selected revision fence, including live inputs.
        let revision = afterDrag ? current.visibilityRevision : original.visibilityRevision
        let media = ScreenshotArchiveMedia.shared
        let identity = try await media.deletionIdentity(current.image, root: owner.root)
        if let identity {
            try await media.retireLegacyCapture(current.image, root: owner.root, verified: identity)
            try await preserveArchiveExports(current.image, root: owner.root)
        }
        try Task.checkCancellation()
        try await owner.store.retireUserSelectedMedia(current.id, revision: revision, batch: batch,
                                                       indexOnly: identity == nil)
        guard let identity else { return }
        // Once retirement commits, finish or roll back even on cancellation.
        do {
            let moved = try await media.trashOriginal(current.image, root: owner.root, matching: identity, using: move)
            if !moved { try await owner.store.markRetiredIndexOnly(current.id, batch: batch) }
        } catch {
            try await owner.store.reinstateMedia(current.id)
            throw error
        }
    }

    struct ArchiveRestoration {
        enum Action: String { case restore = "恢复到托盘", reattach = "核对后重新附加" }
        let action: Action?
        var title: String? { action?.rawValue }
        let failure: ScreenshotArchiveMedia.RestoreFailure?
        fileprivate let source: ScreenshotArchiveMedia.DragOriginal?
    }

    func archiveRestoration(_ record: AssetRecord, session: UUID) async -> String? {
        await archiveRestorationState(record, session: session)?.title
    }

    func archiveRestorationState(_ record: AssetRecord, session: UUID) async -> ArchiveRestoration? {
        guard session == archiveSession, !archiveDeletionIsPending(record.id), !Task.isCancelled,
              let owner = owner ?? archiveOwner else { return nil }
        let ordinary = (try? await owner.store.canRestoreToQueue(record.id)) == true
            && displayPreferences.isWithinScreenshotDisplayPeriod(record.image, at: visibilityNow())
        if !ordinary {
            guard let operation = record.activeOperationID,
                  (try? await owner.store.attachmentRecoverySource(operationID: operation)) != nil else { return nil }
        }
        let source: ScreenshotArchiveMedia.DragOriginal
        do {
            source = try await ScreenshotArchiveMedia.RestoreVerifier.shared.source(record.image, root: owner.root)
        } catch {
            guard session == archiveSession, !Task.isCancelled, !archiveDeletionIsPending(record.id) else { return nil }
            return .init(action: nil, failure: (error as? ScreenshotArchiveMedia.RestoreFailure) ?? .unreadable, source: nil)
        }
        guard let current = try? await owner.store.asset(id: record.id),
              current.image == record.image, current.visibilityRevision == record.visibilityRevision,
              current.activeOperationID == record.activeOperationID, session == archiveSession,
              !Task.isCancelled, !archiveDeletionIsPending(record.id),
              !ordinary || displayPreferences.isWithinScreenshotDisplayPeriod(record.image, at: visibilityNow())
        else { return nil }
        guard source.isCurrent else { return .init(action: nil, failure: .replaced, source: nil) }
        return .init(action: ordinary ? .restore : .reattach, failure: nil, source: source)
    }

    func restoreArchiveImage(_ record: AssetRecord, session: UUID, confirmedRecovery: Bool) async -> Bool {
        // The UI's earlier offer can outlive the file or its visibility period.
        // Verify a fresh source and recheck its descriptor identity after the last suspension.
        guard let state = await archiveRestorationState(record, session: session),
              let owner = owner ?? archiveOwner, session == archiveSession,
              !archiveDeletionIsPending(record.id), !Task.isCancelled, state.source?.isCurrent == true else { return false }
        do {
            if state.action == .restore {
                guard displayPreferences.isWithinScreenshotDisplayPeriod(record.image, at: visibilityNow()) else { return false }
                try await owner.store.restoreToQueue(record.id)
            } else {
                guard confirmedRecovery, let operation = record.activeOperationID else { return false }
                let staged = try await owner.store.stageAttachmentForReattach(operationID: operation)
                reattachmentIntents[record.id] = (staged.visibilityRevision, operation)
            }
            archiveRevision &+= 1
            if active, connected {
                // Restoring a record does not reset the continuous scroll anchor.
                await refresh()
            }
            return true
        } catch { generalIssue = "暂时无法恢复此截图，请检查原图和当前状态后重试。"; return false }
    }

    /// Browsing saved captures has its own short-lived store ownership. It never
    /// enables collection, screenshot capture, browser observation, or attachment.
    public func hasRetainedScreenshots() async -> Bool {
        guard !active, let root = preferencesRoot else { return false }
        let hasContent = await Task.detached(priority: .utility) {
            ExistingLibrary.savedImages(at: root) != .empty
        }.value
        return hasContent && !active && !Task.isCancelled
    }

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
                    generalIssue = message
                })
                guard token == archiveEpoch, owner == nil else {
                    opened.close(); await opened.finishWork(); return
                }
                loadDisplayPreferences(in: opened.root)
                localDraft.bind(opened)
                archiveOwner = opened
                archiveRevision &+= 1
            } catch {
                if token == archiveEpoch { generalIssue = "暂时无法读取截图仓库，原有截图已保留。" }
            }
        }
        archiveTask = task
        await task.value
        if token == archiveEpoch { archiveTask = nil; archiveOpening = false }
    }

    func retryLocalDraft() {
        guard let source = owner ?? archiveOwner else { return }
        localDraft.bind(source)
    }

    func closeArchive() {
        let reading = archiveOwner, opening = archiveTask, previous = archiveDrain
        archiveEpoch = UUID(); archiveOwner = nil; archiveTask = nil; archiveOpening = false
        if reading != nil { localDraft.disconnect() }
        reading?.close()
        archiveDrain = Task {
            await previous?.value
            await opening?.value
            await reading?.finishWork()
        }
    }
    func beginPress(_ row: AssetRecord, eventUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TrayPress? {
        let history = (row.visibility == .swallowed || row.visibility == .archived)
            && warehouse[row.id]?.visibilityRevision == row.visibilityRevision
        guard active, !hidden, history || !swallowing.contains(row.id), let owner, history || acceptedRows[row.id] == row.visibilityRevision,
              row.status != .missing, history || (row.status != .used && row.status != .transferring) else { return nil }
        if owner.resolvesAttachmentTargetsOnClick { mayAttach = true }
        guard mayAttach else {
            if productAttachments { return attachmentAccessPress(row, fromHistory: history) }
            generalIssue = attachmentAccessNotice ?? "请先允许附加到草稿。"
            return nil
        }
        dismissBoardAttachmentFeedback()
        backgroundAttachmentIssue = nil
        let feedbackEpoch = feedbackPresentationEpoch
        // A physical down must pin the target, but can still become an
        // ordinary drag. Do not resize the board or open a permission guide
        // underneath the pointer while the gesture is undecided.
        let canDrag = productAttachments && pressedThumbnail?.row?.id == row.id && pointer.isHolding
        func failedTarget(_ error: Error, _ notice: String, denied: Bool = false,
                          diagnose: Bool = false) -> TrayPress? {
            if !canDrag {
                generalIssue = notice
                generalIssueRequiresAttachmentPermission = denied
            }
            guard productAttachments else { return nil }
            return .init(id: row.id, revision: row.visibilityRevision, epoch: interaction,
                         feedbackEpoch: feedbackEpoch, target: Task { throw error }, fromHistory: history,
                         targetFailureNotice: notice, targetPermissionDenied: denied,
                         failureProbe: diagnose ? owner.attachmentFailureProbe() : nil)
        }
        do {
            try owner.checkAsset(row.image)
            let target = try owner.pinAtEvent?(eventUptime) ?? owner.pinTarget()
            browserJavaScriptDenied = false
            generalIssue = nil
            pressTask = target
            return .init(id: row.id, revision: row.visibilityRevision, epoch: interaction,
                         feedbackEpoch: feedbackEpoch, target: target, fromHistory: history,
                         failureProbe: owner.attachmentFailureProbe())
        } catch ImportedAttachmentError.previousAttempt {
            let notice = "这张截图已有旧版附加记录。请在原草稿核对结果。"
            if canDrag { return failedTarget(ImportedAttachmentError.previousAttempt, notice) }
            generalIssue = notice
            return nil
        } catch let unavailable as DraftAutomationUnavailable {
            permissionRequest = UUID(); permissionInspection = UUID()
            if productAttachments && savedAttachmentConsent { saveConsent(.needsRecheck, owner: owner) }
            mayAttach = false
            automationPermissionState = unavailable.state; checkedAttachmentBrowser = nil
            attachmentAccessNotice = unavailable.state.attachmentNotice
            owner.webAdapter?.retirePreparedTargets()
            // Retire old browser work without consuming this mouse-down.
            // Only a matching release inside this thumbnail may ask for
            // permission or explain an existing denial.
            let requestAccess = unavailable.state == .notRequested && productAttachments
            cancelInteraction(preservingPointer: canDrag)
            observe?.cancel()
            if requestAccess {
                return attachmentAccessPress(row, fromHistory: history)
            }
            if canDrag, let notice = attachmentAccessNotice {
                return failedTarget(unavailable, notice, denied: unavailable.state == .denied)
            }
            generalIssue = attachmentAccessNotice
            if unavailable.state == .denied { attachmentPermissionRequired?() }
            return nil
        } catch AcceptanceBrowserRoute.ScriptError.javaScriptFromAppleEventsDenied {
            browserJavaScriptDenied = true
            let notice = "请在浏览器「查看 → 开发者」中允许 Apple 事件中的 JavaScript，再点截图重试；原图已保留。"
            if canDrag { return failedTarget(AcceptanceBrowserRoute.ScriptError.javaScriptFromAppleEventsDenied, notice) }
            generalIssue = notice
            return nil
        } catch {
            // An exact refusal or missing browser is already explained. Do
            // not diagnose a different foreground process after release.
            let notice: String
            switch error as? WebAdapterError {
            case .nativeEventFailed(-1743):
                permissionInspection = UUID()
                automationPermissionState = .denied; checkedAttachmentBrowser = nil
                return failedTarget(error, "请在系统设置「隐私与安全性 → 自动化」中允许 Nearpane 控制当前浏览器，再点截图重试；原图已保留。",
                                    denied: true)
            case .nativeEventFailed(-1744):
                permissionInspection = UUID()
                automationPermissionState = .notRequested; checkedAttachmentBrowser = nil
                return productAttachments ? attachmentAccessPress(row, fromHistory: history) : nil
            case .nativeEventFailed(12):
                browserJavaScriptDenied = true
                return failedTarget(error, "请在浏览器「查看 → 开发者」中允许 Apple 事件中的 JavaScript，再点截图重试；原图已保留。")
            case .browserNotFrontmost:
                return failedTarget(error, "请打开要接收截图的浏览器草稿，再点截图。")
            case .pageRejected:
                notice = "当前草稿的附件入口暂未就绪，截图仍在原位，可直接重试。"
            case .nativeEventFailed:
                notice = "浏览器暂未响应，截图仍在原位，可直接重试。"
            default:
                notice = "这次未能附加，截图仍在原位，可直接重试。"
            }
            return failedTarget(error, notice, diagnose: true)
        }
    }
    func finishPress(_ press: TrayPress) async {
        guard let owner, press.epoch == interaction else { press.target.cancel(); return }
        guard !press.target.isCancelled else {
            if pressTask?.isCancelled == true { pressTask = nil }
            return
        }
        pressTask = nil
        // Only a completed click supersedes the last drag result. In
        // particular it must not hide the post-consent instruction.
        dragPreparationIssue = nil
        if press.requestsAttachmentAccess {
            guard !press.target.isCancelled else { return }
            press.target.cancel()
            requestAttachmentAccessFromClick(press)
            return
        }
        let click = UUID()
        resolvingPresses[click] = press.target
        defer { resolvingPresses[click] = nil }
        var ticket: TraySelection?
        var resolvedDestination = false
        defer { if let ticket { Task { await owner.store.endTraySelection(ticket) } } }
        let stagedRecovery = reattachmentIntents.removeValue(forKey: press.id)
        // A new ordinary click always chooses its current destination. An old
        // archive recovery marker cannot force it back into the prior draft.
        let recovery = press.fromHistory || owner.resolvesAttachmentTargetsOnClick ? nil : stagedRecovery
        do {
            try await owner.performWork {
                // Resolving the destination is read-only. A cold or unavailable
                // browser must not first hide the screenshot the user will retry.
                _ = try await press.target.value
                resolvedDestination = true
                try Task.checkCancellation()
                if productAttachments {
                    // A failure recovery or expiry can update presentation while
                    // this click resolves its target. The selected original is
                    // unchanged; use its current row, not a stale visual revision.
                    let current = owner.resolvesAttachmentTargetsOnClick
                        ? try await owner.store.asset(id: press.id) : nil
                    let fromHistory = current.map { $0.visibility == .swallowed || $0.visibility == .archived }
                        ?? press.fromHistory
                    ticket = try await owner.store.beginTraySelection(assetID: press.id,
                        expectedRevision: current?.visibilityRevision ?? press.revision,
                        fromHistory: fromHistory, entireWarehouse: true)
                    // The selection transaction already verifies the actual row.
                    // Rendering every historical record is not an input prerequisite;
                    // the transfer's change callback publishes its visible result.
                }
                let selection = try await owner.authority.accept(id: click, assetID: press.id,
                    visibilityRevision: ticket?.originalRevision ?? press.revision,
                    target: press.target, isCurrent: { self.active && !self.hidden && self.interaction == press.epoch &&
                        (ticket != nil || self.acceptedRows[press.id] == press.revision) && self.mayAttach })
                if productAttachments {
                    guard self.owner === owner, interaction == press.epoch, mayAttach else {
                        owner.authority.cancel(id: click)
                        throw CancellationError()
                    }
                    currentFeedbackAsset = press.id
                    feedbackFromCurrentConnection = true
                    if feedbackPresentationEpoch == press.feedbackEpoch, !captureSessionActive {
                        presentedFeedbackAsset = press.id
                    }
                }
                if let recovery {
                    guard recovery.revision == press.revision else { throw CancellationError() }
                    try await owner.transfer.reattach(selection, replacing: recovery.operationID, traySelection: ticket)
                } else {
                    try await owner.transfer.select(selection, traySelection: ticket)
                }
                // This bookmark restores the last explanation after relaunch. It
                // neither authorizes input nor proves delivery, and a failed write
                // must not prevent an otherwise valid user-requested attachment.
                if productAttachments, currentFeedbackAsset == press.id {
                    try? await owner.store.saveCheckpoint(Data(press.id.uuidString.utf8), for: Self.feedbackKey)
                }
            }
            guard self.owner === owner else { return }
            await refresh()
            scheduleObservation(owner, feedbackEpoch: press.feedbackEpoch)
        } catch let entry as ReadOnlyDraftEntry {
            guard interaction == press.epoch else { return }
            receiveAttachmentIssue(entry.notice, feedbackEpoch: press.feedbackEpoch)
        } catch {
            let cancelled = press.target.isCancelled || error is CancellationError
            owner.authority.cancel(id: click)
            abandonPressTarget(press.target)
            if let ticket, (try? await owner.store.restoreUnsubmittedTraySelection(ticket)) == true {
                retainAfterFailedAttachment(press.id)
            }
            guard interaction == press.epoch else { return }
            let notice = press.targetFailureNotice ?? (resolvedDestination
                ? "暂未确认结果，请查看草稿或再次点击。"
                : "这次未能附加，截图仍在原位，可直接重试。")
            receiveAttachmentIssue(notice, feedbackEpoch: press.feedbackEpoch,
                                   requiresPermission: press.targetPermissionDenied)
            if press.targetPermissionDenied, !cancelled, active, !hidden, !captureSessionActive,
               press.feedbackEpoch == feedbackPresentationEpoch {
                attachmentPermissionRequired?()
            }
            await refresh()
            if !cancelled { diagnoseAttachmentFailure(press, owner: owner, replacing: notice) }
        }
        if let completed = ticket {
            ticket = nil // The deferred fallback is only for early returns.
            await owner.store.endTraySelection(completed)
        }
        prepareAttachments()
    }
    private func diagnoseAttachmentFailure(_ press: TrayPress, owner: TrayOwner, replacing notice: String) {
        guard productAttachments, let probe = press.failureProbe,
              active, !hidden, self.owner === owner, interaction == press.epoch,
              feedbackPresentationEpoch == press.feedbackEpoch, !captureSessionActive,
              generalIssue == notice else { return }
        attachmentDiagnosisTask?.cancel()
        attachmentDiagnosisTask = Task { [weak self, weak owner] in
            guard !Task.isCancelled else { return }
            let result = await probe.run()
            guard let self, !Task.isCancelled, let owner, self.owner === owner,
                  self.active, !self.hidden, self.interaction == press.epoch,
                  self.feedbackPresentationEpoch == press.feedbackEpoch, !self.captureSessionActive,
                  self.generalIssue == notice else { return }
            let browser = probe.browser == .chrome ? "Chrome" : "Edge"
            let message: String
            var permissionDenied = false
            switch result {
            case .javaScriptDisabled:
                self.browserJavaScriptDenied = true
                message = "请在 \(browser)「查看 → 开发者」中允许 Apple 事件中的 JavaScript，再点截图重试；原图已保留。"
            case .permissionDenied:
                self.attachmentPermissionRequired?()
                permissionDenied = true
                message = "请在系统设置「隐私与安全性 → 自动化」中允许 Nearpane 控制 \(browser)，再点截图重试；原图已保留。"
            case .permissionNotRequested:
                message = "尚未允许 Nearpane 控制 \(browser)。请再点截图，在 macOS 提示中授权后重试；原图已保留。"
            case .ready, .noWindow, .unavailable:
                // A changed or unreadable draft is not evidence of a denied
                // permission. Keep the original failure and its drag fallback.
                return
            }
            self.receiveAttachmentIssue(message, feedbackEpoch: press.feedbackEpoch, requiresPermission: permissionDenied)
        }
    }
    private func scheduleObservation(_ value: TrayOwner, feedbackEpoch: UUID) {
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
                } catch {
                    if owner === value { receiveAttachmentIssue("无法确认原操作的状态。", feedbackEpoch: feedbackEpoch) }
                    return
                }
            }
        }
    }

    public func refresh() async {
        guard let owner, active else { return }
        archiveRevision &+= 1
        revision += 1
        let request = revision
        let feedbackEpoch = feedbackPresentationEpoch
        do {
            // QueueStore already orders by capture/first-seen time, then sequence.
            // Reverse that mother order for newest-first presentation; an import's
            // completion sequence alone must not replace its original position.
            let next = Array(try await owner.store.assets(includeUsed: true)
                .filter { $0.visibility != .removed }
                .reversed())
            var starts = Set<UUID>()
            let nextSnapshot = WarehouseSnapshot(next)
            for previous in rows {
                if let record = nextSnapshot[previous.id], record.visibility == .swallowed,
                   record.visibilityReason == .uploadStarted, let operation = record.activeOperationID,
                   try await owner.store.uploadStartReceipt(for: operation)?.outcome == .uploadStarted {
                    starts.insert(previous.id)
                }
            }
            guard self.owner === owner, request == revision else { return }
            if productAttachments, let id = currentFeedbackAsset {
                let feedback = try await owner.feedback(for: id, live: feedbackFromCurrentConnection)
                guard self.owner === owner, request == revision, currentFeedbackAsset == id else { return }
                attachmentFeedback = feedback
                if feedbackEpoch == feedbackPresentationEpoch, presentedFeedbackAsset == id, !captureSessionActive {
                    presentedAttachmentFeedback = feedback
                }
            }
            warehouseReadIssue = nil
            // The admission index still describes the previous snapshot. Reuse
            // it before publishing the new one so a batch restore only scans
            // history once, even when thousands of items are user-restored.
            var visible: [UUID: Int64] = [:]
            var returned = Set<UUID>()
            for row in next where row.visibility == .visible {
                visible[row.id] = row.visibilityRevision
                if row.visibilityReason == .userRestored, acceptedRows[row.id] == nil {
                    returned.insert(row.id)
                }
            }
            acceptedRows = visible
            // A confirmed upload owns its short exit animation. A second
            // refresh must not restart the timer, and a failed read must not
            // strand a swallowed image. A restoration cancels just that exit.
            exitingRows = rows.filter { starts.contains($0.id) }
            warehouse = nextSnapshot
            let exits = Set(exitingRows.map(\.id))
            for id in swallowing.subtracting(exits) { settling.removeValue(forKey: id)?.cancel() }
            for id in exits.subtracting(swallowing) {
                settling[id] = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    guard let self, !Task.isCancelled, self.owner === owner else { return }
                    settling[id] = nil
                    swallowing.remove(id)
                    exitingRows.removeAll { $0.id == id }
                    recomputeVisibleScreenshots()
                }
            }
            swallowing = exits
            recomputeVisibleScreenshots(restoring: returned)
            prepareAttachments()
        } catch {
            if self.owner === owner && request == revision {
                // Keep the last successful presentation and its scroll anchor.
                // Each attachment/deletion still validates the current store row;
                // a failed read does not mean that the user's library is empty.
                warehouseReadIssue = "暂时无法读取截图仓库，请稍后重试。"
            }
        }
    }
}
