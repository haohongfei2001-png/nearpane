import CryptoKit
import Darwin
import AppKit
import RiftletCore
import RiftletUI
import RiftletAdapters
import RiftletCapture

/// A read-only diagnosis bound to the browser process present at the press.
/// Constructing it does not send an Apple Event; it runs only after failure.
@MainActor
struct TrayAttachmentFailureProbe {
    let browser: AttachmentBrowser
    let run: @MainActor () async -> ChromeSetupConnectionProbe.Result
}

/// The same selector can deliver several images before the first import
/// completes. Reserve presentation order at handoff, independently of storage.
struct CaptureIssueOrder {
    private var revision: UInt64 = 0

    mutating func admit() -> UInt64 {
        revision &+= 1
        return revision
    }

    // A permission message or a new mode supersedes pending deliveries too.
    mutating func publish(delivery: UInt64? = nil) -> Bool {
        guard delivery == nil || delivery == revision else { return false }
        revision &+= 1
        return true
    }
}

/// One host-owned store with the upstream importer and transfer coordinator.
/// A new product profile creates its own library; standalone data is never required.
@MainActor
final class TrayOwner {
    let store: QueueStore
    let transfer: TransferCoordinator
    let authority: SelectionAuthority
    let thumbnails: ThumbnailCache
    private(set) var captureEntry: Bool
    private(set) var defaultMode: ScreenshotMode
    let root: URL
    let importer: PrivateAssetImporter
    var mayObserveTestClaim: () -> Bool = { false }
    var cancelDraftSelections: () -> Void = {}
    let receiptPolicy: ReceiptPolicy
    var checkAsset: (ImportedAsset) throws -> Void = { _ in }
    let pinTarget: () throws -> Task<TargetLease, Error>
    var pinAtEvent: ((TimeInterval) throws -> Task<TargetLease, Error>)?
    var webAdapter: WebAttachmentAdapter?
    var resolvesAttachmentTargetsOnClick = false
    var attachmentFailureProbe: @MainActor () -> TrayAttachmentFailureProbe? = { nil }
    let checkPermission: (Bool, String?) async -> AutomationPermissionState
    var permissionSessionForClick: @MainActor () -> String? = {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier,
              AttachmentBrowser(rawValue: bundle) != nil else { return nil }
        return ChromeProcessIdentity.read(pid: app.processIdentifier, applicationID: bundle)?.session
    }
    private var captureController: (any TrayInteractiveCapture)?
    private let makeInteractiveCapture: @MainActor (URL) -> any TrayInteractiveCapture
    private var selectedCapture: TrayCapture?
    private var interactiveRequestID: UUID?
    private var interactiveExposure = false
    private enum DeferredCapturePermission { case passive, requestedRecovery }
    private var deferredCapturePermission: DeferredCapturePermission?
    private(set) var activeCapture: TrayCapture? {
        didSet {
            if oldValue != activeCapture {
                captureSessionChanged(activeCapture, activeCapture != nil || captureController?.isActive == true)
            }
        }
    }
    var captureSessionChanged: (TrayCapture?, Bool) -> Void = { _, _ in }
    var captureIssueChanged: ((String?) -> Void)?
    var capturePermissionRequired: (() -> Void)?
    private var captureIssueOrder = CaptureIssueOrder()
    let magnetEnabled: Bool
    var arrived: ((TrayArrival) -> Void)?
    var exposureChanged: (Bool) -> Void = { _ in }
    private var hasCapturePermission: () -> Bool = { true }
    var hasScreenCaptureAccess: Bool { hasCapturePermission() }
    private let makeSystemCapture: @MainActor () -> any SystemCaptureProcess
    var reviewCaptureWindow: (@MainActor () throws -> UInt32)?
    private var systemCapture: SystemCaptureJob?
    private(set) var cancelled = false
    private var workCount = 0
    private var drainWaiters: [CheckedContinuation<Void, Never>] = []
    var hasPendingWork: Bool { workCount > 0 }
    var hasInteractiveWork: Bool { hasPendingWork || captureController?.isActive == true }
    let notify: @MainActor () async -> Void
    let report: @MainActor (String) -> Void
    // Other objects/tasks that continue domain work retain this same lock, even after UI disable.
    private let ownership: ApplicationInstanceOwnership?

    static func existing(root: URL, testSession: URL? = nil, localOnly: Bool = false, productAttachments: Bool = false,
                         moduleResources: URL? = nil, recoverImports: Bool = true, notify: @escaping @MainActor () async -> Void,
                         report: @escaping @MainActor (String) -> Void) async throws -> TrayOwner {
        let library = try await Task.detached(priority: .userInitiated) {
            try ExistingLibrary.open(root, createIfMissing: productAttachments)
        }.value
        // Browsing stored media never needs a capture preference. A broken
        // preference also leaves the active library usable, with capture off.
        let prefs = (recoverImports ? try? ScreenshotEntryPreferences.checked(in: root) : nil)
            ?? ScreenshotEntryPreferences(builtInScreenshotEnabled: false)
        let policy = OrdinaryCaptureConfiguration.admission
        guard policy.usesUnifiedProduct, policy.allowsInput else { throw LibraryError.incompatible }
        var bound: BoundTestExecutor?
        var native: ChromeAppleEventsExecutor?
        // Official downloads supply the executable page program. Missing or
        // deleted module resources never fall back to the host's build inputs.
        if !localOnly { RiftletModuleResources.configure(directory: moduleResources) }
        if productAttachments && !localOnly {
            native = ChromeAppleEventsExecutor(preparationOwner: library.lock.preparationOwner)
        }
        if !localOnly, let url = Bundle.main.url(forResource: "AcceptanceTargetGuard", withExtension: "js"),
           let data = try? Data(contentsOf: url),
           let expected = Bundle.main.object(forInfoDictionaryKey: "NearpaneDraftGuardSHA256") as? String,
           SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expected,
           let source = String(data: data, encoding: .utf8), !source.isEmpty, testSession != nil {
            let browser = ChromeAppleEventsExecutor()
            if let testSession {
                bound = BoundTestExecutor(directory: testSession, base: browser, guardSource: source)
            }
        } else if !localOnly && testSession != nil {
            report("草稿保护程序不可用。截图仍可收录。")
        }
        let executor: (any WebBridgeExecutor)?
        if let bound { executor = bound } else { executor = native }
        let adapter: any AttachmentAdapter
        let pin: () throws -> Task<TargetLease, Error>
        var liveWeb: WebAttachmentAdapter?
        var liveProgram: WebPageProgram?
        let focus = native.map { _ in ProductAttachmentFocus() }
        if let executor {
            let originalProgram = try ChatGPTWebPageProgram.load()
            let program = bound == nil && native != nil
                ? ProductPreviewProgram.adapt(originalProgram) : originalProgram
            let productExecutor: any WebBridgeExecutor
            if bound == nil, let native {
                productExecutor = ProductPreviewExecutor(base: native, originalProgram: originalProgram)
            } else { productExecutor = executor }
            let web = WebAttachmentAdapter(mediaDirectory: root.appendingPathComponent("media"),
                executor: productExecutor, program: program, mode: .ordinaryProduct,
                profile: policy.observationProfile, polling: bound == nil ? .disabled : .acceptance,
                productStore: library.store, productOrigins: policy.productOrigins)
            adapter = web
            if let bound { pin = { try bound.targetForClick(program: ChatGPTWebPageProgram.load()) } }
            else {
                liveWeb = web
                liveProgram = program
                pin = {
                    guard let native, let process = focus?.processForClick() else { throw WebAdapterError.browserNotFrontmost }
                    return try native.targetForUserClick(program: program, process: process,
                        eventUptime: ProcessInfo.processInfo.systemUptime)
                }
            }
        } else {
            adapter = UnavailableAdapter()
            pin = { throw WebAdapterError.invalidTarget }
        }
        let owner = TrayOwner(store: library.store, root: root, adapter: adapter, policy: policy.receiptPolicy,
                         captureEntry: prefs.builtInScreenshotEnabled, defaultMode: prefs.defaultMode,
                         ownership: library.lock, magnetEnabled: ArrivalMotionPreferences(url: root.appendingPathComponent("arrival-motion-settings.json")).mode == .magnet,
                         screenCaptureAccess: { CGPreflightScreenCaptureAccess() }, pin: pin,
                         permission: attachmentPermission(executorAvailable: executor != nil, mayPrompt: testSession == nil,
                            checker: NativeAutomationPermissionChecker(browsers: productAttachments ? AttachmentBrowser.allCases : [.chrome])),
                         permissionAtInput: native != nil && bound == nil,
                         notify: notify, report: report)
        if let bound {
            owner.mayObserveTestClaim = { bound.hasClaim }
            owner.checkAsset = { try bound.checkAsset($0) }
        }
        if let liveWeb, let native, let liveProgram, let focus {
            owner.webAdapter = liveWeb
            owner.resolvesAttachmentTargetsOnClick = true
            owner.pinAtEvent = { uptime in
                guard let process = focus.processForClick() else { throw WebAdapterError.browserNotFrontmost }
                return try native.targetForUserClick(program: liveProgram, process: process, eventUptime: uptime)
            }
            owner.permissionSessionForClick = { focus.processForClick()?.session }
            owner.attachmentFailureProbe = {
                guard let process = focus.processForClick(),
                      let browser = AttachmentBrowser(rawValue: process.applicationID) else { return nil }
                // The probe never selects a draft, requests permission, or
                // dispatches input. A restarted process yields unavailable.
                return .init(browser: browser, run: { await ChromeSetupConnectionProbe.check(process) })
            }
        }
        // A terminated explicit delete may have committed retirement just
        // before moving the file. Archive-only opens hold the same lock and
        // must also recover the unchanged local original; a disabled module
        // must not make those saved bytes inaccessible. No collector or
        // external attachment starts here. Files already in the Trash remain
        // retired because their original media path is absent.
        try await owner.importer.reconcileInterruptedMoves()
        // A terminated process can leave a locally prepared click with no
        // dispatch intent. Release that local state before admitting new clicks;
        // dispatched and unknown inputs are never replayed during recovery.
        if recoverImports { try await owner.store.recoverUndispatchedPreparations() }
        // An explicit connection owns the original lock: finish already-journaled local imports
        // before projecting the queue. Never reinterpret an interrupted external transfer as a new click.
        if recoverImports {
            let recovered = try await owner.importer.recover()
            if !recovered.invalid.isEmpty || !recovered.missing.isEmpty {
                report("部分截图缺失或无法校验，已保留原记录。")
            }
        }
        return owner
    }

    static func attachmentPermission(executorAvailable: Bool, mayPrompt: Bool,
                                     checker: any AutomationPermissionChecking = NativeAutomationPermissionChecker())
        -> (Bool, String?) async -> AutomationPermissionState {
        let gate = AutomationPermissionGate(requiresChrome: executorAvailable, checker: checker)
        return { userRequested, session in
            guard executorAvailable else { return .unavailable }
            if userRequested && mayPrompt {
                return await gate.requestFromUserAction(expectedSession: session)
            }
            return await gate.inspect(expectedSession: session)
        }
    }

    init(store: QueueStore, root: URL, adapter: any AttachmentAdapter, policy: ReceiptPolicy,
         captureEntry: Bool, defaultMode: ScreenshotMode = .window, ownership: ApplicationInstanceOwnership? = nil, magnetEnabled: Bool = false,
         makeSystemCapture: @escaping @MainActor () -> any SystemCaptureProcess = { MacSystemCaptureProcess() },
         makeInteractiveCapture: @escaping @MainActor (URL) -> any TrayInteractiveCapture = { InteractiveScreenshotController(outputDirectory: $0) },
         screenCaptureAccess: @escaping @MainActor () -> Bool = { true },
         pin: @escaping () throws -> Task<TargetLease, Error>, permission: @escaping (Bool, String?) async -> AutomationPermissionState,
         permissionAtInput: Bool = false,
         notify: @escaping @MainActor () async -> Void, report: @escaping @MainActor (String) -> Void) {
        self.receiptPolicy = policy
        self.store = store; self.root = root; self.ownership = ownership; self.captureEntry = captureEntry
        self.defaultMode = defaultMode; self.pinTarget = pin; self.checkPermission = permission
        self.makeSystemCapture = makeSystemCapture
        self.makeInteractiveCapture = makeInteractiveCapture
        self.hasCapturePermission = screenCaptureAccess
        self.magnetEnabled = magnetEnabled
        self.notify = notify; self.report = report
        let authority = SelectionAuthority()
        self.authority = authority
        let media = root.appendingPathComponent("media")
        thumbnails = ThumbnailCache(directory: media)
        importer = PrivateAssetImporter(privateRoot: root, store: store)
        transfer = TransferCoordinator(store: store, adapter: adapter, mediaDirectory: media, policy: policy,
            onChange: { [ownership] in await notify(); withExtendedLifetime(ownership) {} },
            onAcceptedSelectionFinished: { id in await authority.finish(id) },
            validateAcceptedSelection: { token in
                // Ordinary Apple Events already enforce the actual receiver's
                // system grant. Do not add repeated wildcard permission IPCs to
                // each accepted-selection checkpoint.
                let authorized: Bool
                if permissionAtInput { authorized = true }
                else { authorized = await permission(false, token.target.sessionID) == .granted }
                return await MainActor.run {
                    authorized && authority.permits(token, epoch: token.hostEpoch, foregroundSession: nil,
                        hidden: false, terminating: false, now: ProcessInfo.processInfo.systemUptime)
                }
            })
    }

    func applyCapturePreferences(_ saved: ScreenshotEntryPreferences) {
        captureEntry = saved.builtInScreenshotEnabled
        defaultMode = saved.defaultMode
    }

    func cancelPresses() {
        cancelDraftSelections()
        let ids = authority.cancel()
        guard !ids.isEmpty else { return }
        workCount += 1
        Task {
            defer { endWork() }
            try? await transfer.cancelAcceptedSelections(ids: ids, reason: "Tray interaction ended")
        }
    }
    // Keep the existing lock until imports, previously admitted inputs and their journal writes settle.
    func performWork<T>(_ operation: () async throws -> T) async throws -> T {
        guard !cancelled else { throw CancellationError() }
        workCount += 1
        defer { endWork() }
        return try await operation()
    }
    private func endWork() {
        workCount -= 1
        guard workCount == 0 else { return }
        let waiters = drainWaiters
        drainWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
    func finishWork() async {
        if hasPendingWork {
            await withCheckedContinuation { drainWaiters.append($0) }
        }
        // A phased adapter can return the click before its original append has
        // committed the result. Durable UNKNOWN rows are not in-flight work.
        while await transfer.hasInFlightAttachmentWork {
            try? await Task.sleep(for: .milliseconds(100))
        }
        await webAdapter?.finishRetirementForExit()
    }
    func close() {
        guard !cancelled else { return }
        cancelled = true; cancelPresses()
        webAdapter?.stopPreparingForExit()
        cancelCapture()
        captureController?.setEnabled(false); captureController = nil
        exposureChanged(false); thumbnails.clear()
    }

    /// Cancels only capture work. Completed queue items and already admitted
    /// attachment work retain their own identities and lifecycle.
    func cancelCapture() {
        deferredCapturePermission = nil
        selectedCapture = nil
        interactiveRequestID = nil
        captureController?.cancel()
        restoreInteractiveExposure()
        if let job = systemCapture, !job.completing, !job.cancelRequested {
            job.cancelRequested = true
            job.process.terminate()
        }
        activeCapture = nil
    }

    /// Passive System Settings changes withdraw a selector that can no longer
    /// work. An exposure already in the backend may have obtained its pixels:
    /// let that request reach its normal result/admission boundary instead of
    /// discarding a completed image because a later TCC read changed.
    func observeScreenCapturePermission(_ granted: Bool) {
        if granted {
            deferredCapturePermission = nil
            return
        }
        guard activeCapture != nil, systemCapture == nil else { return }
        if exposureInProgress {
            if deferredCapturePermission == nil { deferredCapturePermission = .passive }
            return
        }
        cancelCapture()
    }

    private var exposureInProgress: Bool {
        guard let captureController, captureController.isCapturing,
              case .capturing = captureController.state else { return false }
        return true
    }

    private func finishPermissionObservationAfterExposure() {
        guard let deferred = deferredCapturePermission else { return }
        deferredCapturePermission = nil
        // The user may have restored access while the admitted PNG was being
        // returned. Recheck only on this exceptional path, never every shot.
        guard !hasCapturePermission() else { return }
        switch deferred {
        case .passive: observeScreenCapturePermission(false)
        case .requestedRecovery: showCapturePermissionRecovery()
        }
    }

    private func restoreInteractiveExposure() {
        guard interactiveExposure else { return }
        interactiveExposure = false
        exposureChanged(false)
    }

    func capture(_ action: TrayCapture, replacingPending: Bool = false) {
        guard !cancelled, captureEntry, systemCapture == nil else { return }
        guard reviewCaptureWindow == nil || action == .system else { report("副屏验收仅允许已登记的系统截图目标。"); return }
        publishCaptureIssue(nil)
        guard hasCapturePermission() else {
            showCapturePermissionRecovery()
            return
        }
        let output = root.appendingPathComponent("captures", isDirectory: true)
        if action == .system {
            guard captureController?.isActive != true else { return }
            do {
                guard output.standardizedFileURL == output.resolvingSymlinksInPath() else { throw LibraryError.incompatible }
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true,
                                                         attributes: [.posixPermissions: 0o700])
                // screencapture refuses dot-prefixed output names, even on a successful selection.
                let target = output.appendingPathComponent(UUID().uuidString + ".png")
                let job = SystemCaptureJob(reviewCaptureWindow.map { MacSystemCaptureProcess(ownedWindow: $0) } ?? makeSystemCapture())
                job.owner = self
                systemCapture = job
                workCount += 1
                do {
                    try job.process.start(output: target) { [weak self, weak job] status in
                        guard let self, let job, self.systemCapture === job, !job.completing else { return }
                        job.completing = true
                        defer {
                            self.systemCapture = nil; job.owner = nil; self.endWork()
                            self.activeCapture = nil
                        }
                        if !self.cancelled { self.exposureChanged(false) }
                        if job.cancelRequested {
                            // The child can finish its write after terminate(). Only
                            // unlink this request's unadmitted PNG after child exit.
                            // Never recurse into a directory or follow a replaced parent.
                            guard output.standardizedFileURL == output.resolvingSymlinksInPath(),
                                  unlink(target.path) == 0 || errno == ENOENT else {
                                if !self.cancelled { self.publishCaptureIssue("截图已取消，但未能清理临时文件。") }
                                return
                            }
                            return
                        }
                        guard !self.cancelled else { return }
                        guard status == 0, FileManager.default.fileExists(atPath: target.path) else {
                            self.publishCaptureIssue("未取得截图，队列保持不变。")
                            return
                        }
                        let delivery = ScreenshotArchiveMedia.PrivateCapture(target, root: self.root)
                        await self.importCapture(target, directory: output, delivery: delivery, firstSeenAt: Date(),
                                                 issueRevision: self.captureIssueOrder.admit())
                    }
                    activeCapture = .system
                    exposureChanged(true)
                } catch {
                    job.owner = nil
                    systemCapture = nil
                    endWork()
                    throw error
                }
            } catch { exposureChanged(false); publishCaptureIssue("无法启动系统截图。") }
        } else {
            let controller = captureController ?? makeInteractiveCapture(output)
            // A board switch invalidates the old gesture in place. A timed
            // countdown can still be abandoned by switching; an already
            // confirmed immediate shot must not vanish while its PNG is being
            // obtained. The live controller keeps that request's original
            // mode/target and applies this mode only to the next selection.
            if replacingPending, case .countdown = controller.state { cancelCapture() }
            captureController = controller
            selectedCapture = action
            let requestID = UUID()
            interactiveRequestID = requestID
            controller.onCapture = { [weak self] capture in
                guard let self, !cancelled, interactiveRequestID == requestID else { return }
                // The controller admits one completed request at a time. Freeze
                // its first observation before asynchronous importer scheduling;
                // storage completion must not choose the screenshot's order.
                let firstSeenAt = Date()
                let delivery = ScreenshotArchiveMedia.PrivateCapture(capture.sourceURL, root: self.root)
                let issueRevision = self.captureIssueOrder.admit()
                let screen = NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == capture.displayID }
                let source = capture.displayIDs.count == 1 ? screen.map { RiftArrivalSource(rect: capture.rect,
                    displayID: capture.displayID, displayFrame: $0.frame, backingScale: $0.backingScaleFactor) } : nil
                // Completion hands ownership of this PNG to the tray now, not
                // when the scheduled task happens to run. A same-turn stop or
                // update must wait for it, just as it waits for an accepted drop.
                workCount += 1
                Task {
                    defer { self.endWork() }
                    await self.importCapture(capture.sourceURL, directory: output, delivery: delivery, firstSeenAt: firstSeenAt,
                                             source: source, issueRevision: issueRevision)
                }
                // This exact PNG is already admitted. Retiring the next
                // selector cannot now withdraw the accepted import.
                finishPermissionObservationAfterExposure()
            }
            controller.onCaptureVisibilityChanged = { [weak self] hidden in
                guard let self, interactiveRequestID == requestID else { return }
                interactiveExposure = hidden
                exposureChanged(hidden)
            }
            controller.onStateChange = { [weak self] _ in
                guard let self, interactiveRequestID == requestID else { return }
                // Selection/capture sub-states are not session boundaries. Only the
                // controller's durable session liveness decides whether the board
                // remains in capture mode while the next shot is being prepared.
                activeCapture = captureController?.isActive == true ? selectedCapture : nil
            }
            controller.onCancel = { [weak self] in
                guard let self, interactiveRequestID == requestID else { return }
                interactiveRequestID = nil
                selectedCapture = nil
                activeCapture = nil
                restoreInteractiveExposure()
            }
            controller.onError = { [weak self] error in
                guard let self, interactiveRequestID == requestID else { return }
                let message: String
                switch error {
                case .screenRecordingPermissionRequired, .captureFailed:
                    // Even the native tool's unsuccessful exit is not proof
                    // of a TCC denial. Only offer the shared guide when the
                    // actual host permission is missing.
                    if hasCapturePermission() {
                        message = "截图服务暂时无法取得画面，请重新点击截图；已有截图保留。"
                    } else {
                        showCapturePermissionRecovery()
                        return
                    }
                default:
                    message = error.localizedDescription
                }
                publishCaptureIssue(message)
                finishPermissionObservationAfterExposure()
            }
            controller.start(mode: action.mode ?? defaultMode, options: .init())
            // Updating the next mode during a pending shot deliberately emits
            // no state event upstream. The cover still follows that new slot.
            if interactiveRequestID == requestID {
                activeCapture = controller.isActive ? action : nil
            }
        }
    }

    /// The selector covers the desktop above normal windows. Its controls
    /// and overlays must be withdrawn before the shared permission guide can
    /// receive input. Only a new user press starts another selection.
    private func showCapturePermissionRecovery() {
        if exposureInProgress {
            // Selecting another mode is not cancellation of an already
            // confirmed screenshot. Delay the single permission guide until
            // that original backend result has been admitted or has failed.
            deferredCapturePermission = .requestedRecovery
            return
        }
        if captureController?.isActive == true || activeCapture != nil {
            cancelCapture()
        }
        publishCaptureIssue("需要屏幕录制权限才能截图，可在 Nearpane 的权限引导中授权。")
        capturePermissionRequired?()
    }

    private func publishCaptureIssue(_ message: String?, delivery: UInt64? = nil) {
        guard captureIssueOrder.publish(delivery: delivery) else { return }
        if let captureIssueChanged { captureIssueChanged(message) }
        else if let message { report(message) }
    }

    private func importCapture(_ url: URL, directory: URL, delivery: ScreenshotArchiveMedia.PrivateCapture?,
                               firstSeenAt: Date, source: RiftArrivalSource? = nil, issueRevision: UInt64) async {
        // Both callers already admitted this completed image and retain a work
        // count. Closing cancels future capture, never a PNG handed over to us.
        do {
            let row = try await importer.importBuiltInScreenshot(original: url, outputDirectory: directory,
                                                                firstSeenAt: firstSeenAt)
            // An earlier import must not dismiss a later capture failure.
            // Attachment feedback has its own lifetime in the module.
            let cleaned: Bool
            if let delivery {
                cleaned = await ScreenshotArchiveMedia.shared.retireCapture(delivery, image: row.image)
            } else { cleaned = false }
            if !cancelled {
                publishCaptureIssue(cleaned ? nil : "截图已收录，临时原件未能安全清理。", delivery: issueRevision)
            }
            if !cancelled, magnetEnabled, let source {
                arrived?(.init(id: row.id, ready: ProcessInfo.processInfo.systemUptime, source: .selected(source)))
            }
            await notify()
        } catch {
            // Importing an admitted PNG is independent of the selector. Its
            // failure must not replace a later mode/retry/permission result.
            if !cancelled {
                publishCaptureIssue("未能收录截图；原文件已保留。", delivery: issueRevision)
            }
        }
    }
}

public enum TrayCapture: CaseIterable, Hashable {
    case window, region, fullScreen, system
    public static var menuCases: [Self] { [.window, .region, .fullScreen] }
    var mode: ScreenshotMode? {
        switch self { case .region: .region; case .window: .window; case .fullScreen: .fullScreen; case .system: nil }
    }
    public var label: String {
        switch self { case .region: "区域截图"; case .window: "窗口截图"; case .fullScreen: "全屏截图"; case .system: "系统截图" }
    }
    var symbol: String {
        switch self { case .region: "viewfinder"; case .window: "macwindow"; case .fullScreen: "display"; case .system: "camera" }
    }
}
