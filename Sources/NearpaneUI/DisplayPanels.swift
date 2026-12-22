import AppKit
import CReadOnlySpaces
import ApplicationServices
import NearpaneCore

/// All panels share one Host. Secondary controllers are deliberately constructed without domain modules.
@MainActor public final class DisplayPanels {
    private let host: HostSession, primary: EdgeWindowController
    private let pointer = WorkspacePointerRegistry()
    private var coordinator = MultiDisplayPresentationCoordinator()
    private var secondary = [String: EdgeWindowController]()
    private var fullscreenAtReopen = Set<String>()
    private let readSpaceInventory: () -> [[String: Any]]?
    private var suspended = false
    public private(set) var systemManagesWindows = false
    private let navigation: NativeSidebarNavigation
    private weak var workRect: CandidateWorkRect?
    private weak var domains: EmbeddedModules?
    private let boundary: PublicBoundaryAvoidance?
    private var missionControl: MissionControlVisibility
    private let missionControlReader: MissionControlVisibilityReader?
    private var stageMonitor: Timer?
    private var nativeStageThumbnailRead: Task<Void, Never>?
    private var nativeStageObservation = StageManagerThumbnailObservation()
    private var nativeStageThumbnailFrames: [CGRect] = []
    private var wallpaperMonitor: WallpaperRevealMonitor?
    private var wallpaperHeld = false
    private var wallpaperAwaitingOrdinary = false
    enum StageDisposition: Equatable { case ordinary, wallpaper, awaitingObservation, system }
    private(set) var stageDisposition: StageDisposition = .ordinary
    private var ordinaryContextEstablished = false
    private var occlusionMonitor: NSObjectProtocol?
    private var spaceMonitor: NSObjectProtocol?
    private var sampleGeneration = UUID()
    struct MissionControlPoll {
        let id: UUID, generation: UUID
        let requestedAt: TimeInterval
        let completion: MissionControlVisibilityReader.PollCompletion
    }
    private var pendingMissionControlPoll: MissionControlPoll?
    private var stopped = false
    private var withdrawingForTermination = false
    private var yieldsToPermissionSettings: Bool {
        domains?.permissions.yieldsSidebarToSettings == true
    }

    private func permissionSettingsChanged(_ yielded: Bool) {
        guard !stopped, !withdrawingForTermination else { return }
        primary.yieldToPermissionSettings(yielded)
        for panel in secondary.values { panel.yieldToPermissionSettings(yielded) }
        if yielded { fullscreen.hide() }
        // A refresh releases the visible reservation while Settings is in
        // front, without removing the ordinary panel's placement or selection.
        refresh?()
    }

    /// A fresh positive Dock observation permits new window writes. Missing a
    /// background sample is not evidence that macOS took the existing windows.
    public var windowDispatchEligible: Bool {
        windowIntentEligible && missionControl == .ordinary
    }
    /// Keep the current group and accept a new click while an ordinary session
    /// awaits a replacement observation. Each click still confirms dispatch
    /// before it writes; real system boundaries immediately revoke this intent.
    public var windowIntentEligible: Bool {
        !withdrawingForTermination && windowContextAvailable
    }
    /// Withdrawing the UI ends new input, while shutdown still needs the same
    /// ordinary context to return its windows. System takeovers affect both.
    private var windowContextAvailable: Bool {
        !stopped && !suspended && !systemManagesWindows &&
            !wallpaperHeld && !wallpaperAwaitingOrdinary && ordinaryContextEstablished && missionControl != .exposed
    }
    public var missionControlDispatchState: String { missionControl.rawValue }
    public var isSidebarMinimized: Bool {
        if fullscreen.isVisible { return fullscreen.isCollapsed }
        if primary.placementNeedsRecovery { return true }
        return host.configuration.surfaceHidden || (primary.temporaryRailMinimized ?? host.configuration.surfaceMinimized)
    }

    public func toggleSidebarMinimization() async {
        if !host.configuration.surfaceHidden && !fullscreen.isVisible && primary.placementNeedsRecovery {
            // A restore command must not silently toggle the preserved domain
            // off while the system still occupies its only usable placement.
            refresh?()
            if let display = primary.unavailablePlacementDisplayID {
                sidebarPlacementRecoveryRequested?(display)
            }
            return
        }
        if host.configuration.surfaceHidden {
            await host.setSurfaceHidden(false)
        } else if fullscreen.isVisible {
            _ = fullscreen.toggleMinimization()
        } else if host.configuration.surfaceMinimized && primary.temporarilyExpanded {
            // Closing a tool on a deliberately minimized board keeps it minimized.
            primary.toggleTemporaryExpansion()
        } else if !host.configuration.surfaceMinimized && primary.temporaryRailMinimized == true {
            // Restore a temporarily constrained, closed selector without
            // changing the user's normal desktop preference.
            primary.toggleTemporaryExpansion()
        } else {
            // An explicit Minimize also persists when the screen happened to
            // be short at click time. Removing the obstacle must not undo it.
            _ = await host.toggleSurfaceMinimized()
        }
        refresh?()
    }
    /// Fixed reason only, including incomplete reads on other macOS builds.
    public private(set) var missionControlDispatchEvidence = "waitingForDock"
    public private(set) var missionControlReadInterval: (start: TimeInterval, end: TimeInterval)?

    /// Read the same Dock witness used for dispatch, without publishing state or resuming any windows.
    public func observeMissionControl() async -> (mode: Int, evidence: String, start: TimeInterval, end: TimeInterval)? {
        guard !stopped, !suspended, let missionControlReader else { return nil }
        let generation = sampleGeneration
        let sample = await missionControlReader.read()
        guard !stopped, !suspended, generation == sampleGeneration else { return nil }
        let mode = sample.visibility == .ordinary ? 0 : sample.visibility == .exposed ? 1 : -1
        return (mode, sample.evidence, sample.startUptime, sample.endUptime)
    }

    private var localMouse: Any?, externalMouse: Any?
    private var clickLease: UUID?
    private var pendingSpaceOpenings = Set<String>()
    private var observedTransientWindows = Set<ObjectIdentifier>()
    private let fullscreen: FullscreenPresentation
    private var excludedSidebar = ExcludedSidebarPresentation()
    private var confirmSidebar: Task<Void, Never>?
    private var pendingSidebarCheckUntil: TimeInterval = 0
    public var refresh: (() -> Void)? {
        didSet {
            fullscreen.refresh = refresh; primary.exposureDidChange = refresh
            // Desktop samples and native ownership events refresh the same
            // presentation in every assembled Host, including the signed probe.
            host.presentationChanged = { [weak self] in self?.refresh?() }
        }
    }
    /// The product's own main window follows the final native sidebar frame,
    /// including content refits that do not go through a collection update.
    public var primaryPlacementChanged: (() -> Void)?
    /// The existing menu Restore command opens Sidebar placement settings only
    /// when no usable workspace can be restored at the selected edge.
    public var sidebarPlacementRecoveryRequested: ((String) -> Void)?
    /// Set only by the executable-bound secondary acceptance Host.
    public var fixtureFullscreen: ((String) -> FullscreenDisplaySample?)?
    public var managementChanged: ((String, String, Double?) -> Void)? {
        didSet { fullscreen.management = managementChanged }
    }
    public var topologyChanged: ((Set<String>) -> Void)? {
        didSet { fullscreen.topologyChanged = topologyChanged }
    }
    private let present: (EdgeWindowController) -> Void
    var secondaryIDs: Set<String> { Set(secondary.keys) }
    isolated deinit {
        if let spaceMonitor { NSWorkspace.shared.notificationCenter.removeObserver(spaceMonitor) }
    }
    public convenience init(host: HostSession, primary: EdgeWindowController, domains: EmbeddedModules? = nil, boundary: PublicBoundaryAvoidance? = nil) {
        self.init(host: host, primary: primary, domains: domains, boundary: boundary, navigation: .shared, missionControlReader: .init(),
                  readSpaceInventory: {
                      guard NPReadOnlySpacesOpen() == 1 else { return nil }
                      return NPReadInventory() as? [[String: Any]]
                  }, present: { $0.presentIfNeeded() })
        wallpaperMonitor = WallpaperRevealMonitor { [weak self] held in
            self?.setWallpaperHeld(held)
        }
        pollSystemOwnership()
        occlusionMonitor = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
            object: nil, queue: .main) { [weak self] note in
            guard let source = note.object as? NSWindow else { return }
            let id = ObjectIdentifier(source)
            let ordinaryWindow = !(source is NSPanel)
            MainActor.assumeIsolated { self?.windowOcclusionChanged(id, ordinaryWindow: ordinaryWindow) }
        }
        spaceMonitor = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.nativeDesktopChanged() } }
        // The panel may be entirely withdrawn when Stage Manager owns the display.
        // Observe the preference independently of the gallery, without prompting or writing it.
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pollSystemOwnership()
                self?.recheckExcludedSidebar()
            }
        }
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        stageMonitor = timer
    }
    init(host: HostSession, primary: EdgeWindowController, domains: EmbeddedModules? = nil,
         boundary: PublicBoundaryAvoidance? = nil,
         navigation: NativeSidebarNavigation = .init(), missionControlReader: MissionControlVisibilityReader? = nil,
         readSpaceInventory: @escaping () -> [[String: Any]]? = { nil },
         present: @escaping (EdgeWindowController) -> Void) {
        self.readSpaceInventory = readSpaceInventory
        self.navigation = navigation
        self.workRect = domains?.workRect
        self.domains = domains
        self.boundary = boundary ?? domains?.boundary
        self.missionControlReader = missionControlReader
        missionControl = missionControlReader == nil ? .ordinary : .unknown
        ordinaryContextEstablished = missionControlReader == nil
        self.fullscreen = FullscreenPresentation(host: host, domains: domains)
        self.present = present
        self.host = host
        self.primary = primary
        self.boundary?.thicknessConstraintsDidChange = { [weak self] in self?.refresh?() }
        domains?.permissions.settingsHandoffChanged = { [weak self] yielded in
            self?.permissionSettingsChanged(yielded)
        }
        primary.yieldToPermissionSettings(yieldsToPermissionSettings)
        pointer.navigation = navigation
        pointer.windowPreviews = domains?.windowPreviews
        navigation.stageOwnsWindowDispatch = { [weak feed = domains?.windowPreviews.currentDesktop] in
            feed?.stageEngine.blocksWindowDispatch == true
        }
        pointer.windowPreviews?.currentDesktop?.splitPresentationChanged = { [weak self] in self?.refresh?() }
        primary.usePointer(pointer)
        let publishPrimary: () -> Void = { [weak self] in
            guard let self else { return }
            publishPanelPlacement(self.primary, primary: true)
        }
        primary.placementDidChange = { _, _ in publishPrimary() }
        primary.placementDidSettle = publishPrimary
        #if canImport(NearpaneLyricsModule)
        domains?.lyrics?.heightDidChange = { [weak self] in self?.refresh?() }
        #endif
        if missionControlReader != nil {
            navigation.confirmDispatch = { [weak self] in await self?.confirmWindowDispatch() == true }
            workRect?.desktopTiling.confirmDispatch = { [weak self] in await self?.confirmWindowDispatch() == true }
        }
        navigation.setDispatchAvailable(windowIntentEligible)
        workRect?.setOrdinaryHold("systemWindowDispatch", active: !windowContextAvailable)
        host.glassPreviewChanged = { [weak self] id in
            self?.primary.refreshGlass(on: id)
            self?.secondary[id]?.refreshGlass(on: id)
        }
    }
    private func windowOcclusionChanged(_ id: ObjectIdentifier, ordinaryWindow: Bool) {
        guard !suspended, !stopped, !withdrawingForTermination else { return }
        if ordinaryWindow {
            // Reevaluate our main window's public presentation facts immediately
            // when it appears, without waiting for another external AX read.
            refresh?()
            return
        }
        let windows = [primary.window] + secondary.values.map(\.window)
        guard let window = windows.compactMap({ $0 }).first(where: { ObjectIdentifier($0) == id }),
              !window.occlusionState.contains(.visible) else { return }
        // A fullScreenNone panel may already be off the active Space when
        // AppKit delivers this event. Do not lose the last useful notification.
        if window === primary.window, primary.hasPlacement, !primary.captureSuppressed {
            requestSidebarCheck()
        }
        guard window.isVisible else { return }
        // Ordinary occlusion also causes this notification. Re-read the Dock;
        // occlusion by itself never identifies Mission Control.
        invalidateObservation()
        pollSystemOwnership()
    }

    func setSystemManagesWindows(_ value: Bool) {
        guard value != systemManagesWindows else { return }
        let previous = windowDispatchEligible
        systemManagesWindows = value
        ordinaryContextEstablished = false
        if value { clearWallpaperTracking() }
        sampleGeneration = UUID()
        missionControl = .unknown
        missionControlDispatchEvidence = "waitingForDock"
        missionControlReadInterval = nil
        publishOwnership(previous: previous)
    }

    /// Shared with the observational wallpaper monitor; this never sends input or
    /// changes the native desktop preference. An unknown Dock read cannot create it.
    func armWallpaperTestClick(_ marker: Int64?) { wallpaperMonitor?.armTestClick(marker) }
    var wallpaperTestClick: [String: Any]? { wallpaperMonitor?.testClickReceipt }

    func setWallpaperHeld(_ held: Bool) {
        guard !stopped, wallpaperHeld != held else { return }
        let previous = windowDispatchEligible
        wallpaperHeld = held
        ordinaryContextEstablished = false
        wallpaperAwaitingOrdinary = !held
        sampleGeneration = UUID()
        if !held {
            missionControl = .unknown
            missionControlDispatchEvidence = "wallpaperRestoredAwaitingOrdinaryRead"
            missionControlReadInterval = nil
            pointer.windowPreviews?.currentDesktop?.changed()
        }
        publishOwnership(previous: previous)
    }

    private func clearWallpaperTracking() {
        wallpaperHeld = false
        wallpaperAwaitingOrdinary = false
        wallpaperMonitor?.reset()
    }

    func nativeDesktopChanged() {
        guard !stopped else { return }
        let previous = windowDispatchEligible
        clearWallpaperTracking()
        ordinaryContextEstablished = false
        sampleGeneration = UUID()
        missionControl = .unknown
        missionControlDispatchEvidence = "desktopChangedAwaitingOrdinaryRead"
        missionControlReadInterval = nil
        // A different native Space revokes the old window witnesses and expanded
        // callbacks. The existing rail remains an own-tools entry while the
        // Host's settling read burst establishes the next desktop presentation.
        fullscreen.sessionBoundary(uptime: ProcessInfo.processInfo.systemUptime)
        host.invalidateDesktop(settling: true)
        requestSidebarCheck()
        publishOwnership(previous: previous)
    }

    func setMissionControl(_ value: MissionControlVisibility, evidence: String? = nil,
                           interval: (TimeInterval, TimeInterval)? = nil) {
        guard !stopped, !suspended else { return }
        let previous = windowDispatchEligible
        let oldValue = missionControl
        let wasEstablished = ordinaryContextEstablished
        missionControlReadInterval = interval
        if let evidence { missionControlDispatchEvidence = evidence }
        missionControl = value
        if value == .exposed {
            ordinaryContextEstablished = false
            clearWallpaperTracking()
        } else if value == .ordinary {
            ordinaryContextEstablished = true
            wallpaperAwaitingOrdinary = false
        }
        guard oldValue != value || wasEstablished != ordinaryContextEstablished else { return }
        // Read failure/expiry does not begin a new ownership period. A positive
        // system observation does, including an overview that already closed.
        if oldValue == .exposed || value == .exposed { sampleGeneration = UUID() }
        publishOwnership(previous: previous)
    }

    /// A click can repair a missing background observation directly. The second
    /// read is only recovery from an unknown result; ordinary actions read once
    /// and never wait on a fixed timer or on the next background poll.
    public func confirmWindowDispatch() async -> Bool {
        guard let missionControlReader else { return windowDispatchEligible }
        setSystemManagesWindows(StageManagerPreference.ownsWindowDispatch)
        guard windowIntentEligible else { return false }
        let generation = sampleGeneration
        for attempt in 0..<2 {
            let requestUptime = ProcessInfo.processInfo.systemUptime
            let value = await missionControlReader.read()
            IndependentStageTrace.record("dispatch-dock-confirmation-read", [
                "visibility": value.visibility.rawValue, "evidence": value.evidence,
                "readStart": value.startUptime, "readEnd": value.endUptime,
                "requestMilliseconds": (ProcessInfo.processInfo.systemUptime - requestUptime) * 1000,
                "sameGeneration": generation == sampleGeneration,
                "eligibleBeforeAccept": windowIntentEligible, "recoveryRead": attempt > 0])
            guard generation == sampleGeneration, windowIntentEligible else { return false }
            setSystemManagesWindows(StageManagerPreference.ownsWindowDispatch)
            guard generation == sampleGeneration, windowIntentEligible else { return false }
            acceptMissionControl(value, requestedAt: requestUptime)
            if value.visibility == .ordinary && windowDispatchEligible && generation == sampleGeneration { return true }
            guard value.visibility == .unknown, generation == sampleGeneration, windowIntentEligible else { return false }
        }
        return false
    }

    /// Occlusion may precede the Dock notification. This abnormal-only read
    /// resolves the current signed overview without publishing a new state.
    func confirmOverviewReturn() async -> Bool {
        guard !stopped, !withdrawingForTermination, !suspended, !systemManagesWindows,
              stageDisposition == .system, let missionControlReader else { return false }
        let value = await missionControlReader.read()
        guard !stopped, !withdrawingForTermination, !suspended, !systemManagesWindows,
              stageDisposition == .system else { return false }
        return Self.confirmsOverviewReturn(value, latest: missionControl, latestInterval: missionControlReadInterval,
            now: ProcessInfo.processInfo.systemUptime)
    }

    static func confirmsOverviewReturn(_ value: MissionControlVisibilityReader.Reading,
                                      latest: MissionControlVisibility, latestInterval: (start: TimeInterval, end: TimeInterval)?,
                                      now: TimeInterval) -> Bool {
        guard value.visibility == .exposed,
              missionControlReadIsFresh(start: value.startUptime, end: value.endUptime, now: now) else { return false }
        // Unknown→exposed delivery changes the observation generation. Only a
        // later real contrary read, not that publication itself, invalidates this
        // independent positive read. Occlusion without an interval is not proof.
        return latest == .exposed || (latestInterval.map { $0.end <= value.endUptime } ?? true)
    }

    static func missionControlReadIsFresh(start: TimeInterval, end: TimeInterval, now: TimeInterval) -> Bool {
        start.isFinite && end.isFinite && now.isFinite && start <= end && end <= now && now - start <= 0.75
    }

    func emptyDesktopSystemOverview(at uptime: TimeInterval) -> MissionControlVisibility {
        guard missionControl == .ordinary, missionControlReader != nil else { return missionControl }
        guard let interval = missionControlReadInterval,
              Self.missionControlReadIsFresh(start: interval.start, end: interval.end, now: uptime) else { return .unknown }
        return .ordinary
    }

    func acceptMissionControl(_ sample: MissionControlVisibilityReader.Reading, requestedAt: TimeInterval,
                              now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // Delivery can be reordered while the native reader remains serial.
        // A background result from before a click cannot replace its newer read.
        if let interval = missionControlReadInterval, sample.endUptime < interval.end { return }
        // Actor/main-queue wait is not the age of a later physical observation.
        // The entire interval from actual sampling start to acceptance stays bounded.
        if Self.missionControlReadIsFresh(start: sample.startUptime, end: sample.endUptime, now: now) {
            if now - requestedAt > 0.75 {
                IndependentStageTrace.record("dispatch-dock-read-accepted-after-queue", [
                    "requestStart": requestedAt, "requestMilliseconds": (now - requestedAt) * 1000,
                    "readStart": sample.startUptime, "readEnd": sample.endUptime,
                    "readAgeMilliseconds": (now - sample.endUptime) * 1000,
                    "readTotalMilliseconds": (now - sample.startUptime) * 1000])
            }
            setMissionControl(sample.visibility, evidence: sample.evidence, interval: (sample.startUptime, sample.endUptime))
        } else {
            IndependentStageTrace.record("dispatch-dock-read-expired", [
                "visibility": sample.visibility.rawValue, "evidence": sample.evidence,
                "requestStart": requestedAt, "requestMilliseconds": (now - requestedAt) * 1000,
                "readStart": sample.startUptime, "readEnd": sample.endUptime,
                "readDurationMilliseconds": (sample.endUptime - sample.startUptime) * 1000,
                "readAgeMilliseconds": (now - sample.endUptime) * 1000])
            setMissionControl(.unknown, evidence: "sampleExpired")
        }
    }

    private func invalidateObservation() {
        setMissionControl(.unknown, evidence: "panelOcclusionChanged")
    }

    /// Only completed observation delivery needs the UI executor. The native
    /// queue is submitted synchronously before this task is created. Delivery
    /// preserves the poll caller's priority across that queue; a waiting user's
    /// delivery stays user-initiated without changing the read budget.
    @discardableResult
    nonisolated static func startOwnershipRead(duringUserAction: Bool,
                                              originPriority: TaskPriority = Task.currentPriority,
                                              operation: @escaping @MainActor @Sendable () async -> Void) -> Task<Void, Never> {
        Task(priority: duringUserAction ? .userInitiated : originPriority, operation: operation)
    }

    func beginMissionControlPoll(at requestedAt: TimeInterval) -> MissionControlPoll? {
        guard pendingMissionControlPoll == nil, !stopped, !suspended else { return nil }
        let request = MissionControlPoll(id: UUID(), generation: sampleGeneration, requestedAt: requestedAt, completion: .init())
        pendingMissionControlPoll = request
        return request
    }

    /// Both consumers remove only this exact completed poll. An older callback
    /// cannot clear a newer request or reapply a result already consumed by a tick.
    @discardableResult
    func consumeMissionControlPoll(_ request: MissionControlPoll, now: TimeInterval? = nil,
                                   beforeAccept: () -> Void = {}) -> Bool {
        guard let pending = pendingMissionControlPoll, pending.id == request.id,
              pending.generation == request.generation, pending.completion === request.completion,
              let reading = request.completion.take() else { return false }
        pendingMissionControlPoll = nil
        let current = request.generation == sampleGeneration && !stopped && !suspended
        IndependentStageTrace.record("dispatch-dock-poll-consumed", ["requestID": request.id.uuidString,
            "generation": request.generation.uuidString, "current": current,
            "readStart": reading.startUptime, "readEnd": reading.endUptime,
            "visibility": reading.visibility.rawValue, "evidence": reading.evidence])
        guard current else { return true }
        beforeAccept()
        guard request.generation == sampleGeneration, !stopped, !suspended else { return true }
        // Production measures acceptance after the callback's original preference
        // read. The optional clock is only for deterministic deadline tests.
        acceptMissionControl(reading, requestedAt: request.requestedAt,
                             now: now ?? ProcessInfo.processInfo.systemUptime)
        return true
    }

    /// Called after the tick's existing ownership preference read. Only a result
    /// already completed by this pending native request can supersede the old age.
    @discardableResult
    func servicePendingMissionControlPoll(now: TimeInterval? = nil) -> Bool {
        guard let pending = pendingMissionControlPoll else { return false }
        if consumeMissionControlPoll(pending, now: now) { return true }
        let now = now ?? ProcessInfo.processInfo.systemUptime
        if let interval = missionControlReadInterval,
           !Self.missionControlReadIsFresh(start: interval.start, end: interval.end, now: now) {
            IndependentStageTrace.record("dispatch-dock-observation-expired", [
                "requestID": pending.id.uuidString,
                "pendingRequestStart": pending.requestedAt, "readStart": interval.start, "readEnd": interval.end,
                "readTotalMilliseconds": (now - interval.start) * 1000])
            setMissionControl(.unknown, evidence: "sampleExpired")
        }
        return true
    }

    private func pollSystemOwnership() {
        guard !stopped, let missionControlReader else { return }
        // Use one observation for both decisions in this synchronous poll.
        // A missing/unknown reading cannot authorize dispatch or show frames.
        // Recheck separately after each asynchronous observation returns.
        let stageManager = StageManagerPreference.read()
        pollNativeStageThumbnails(enabled: stageManager == true)
        setSystemManagesWindows(stageManager != false)
        guard !suspended else { return }
        wallpaperMonitor?.poll()
        if servicePendingMissionControlPoll(),
           pendingMissionControlPoll != nil || stageDisposition != .awaitingObservation { return }
        // A completed but expired ordinary sample cannot authorize dispatch.
        // Replace it now on the same native poll path, without returning the
        // healthy held windows merely because actor delivery was delayed.
        guard let request = beginMissionControlPoll(at: ProcessInfo.processInfo.systemUptime) else { return }
        let generation = request.generation, requestID = request.id, requestStarted = request.requestedAt
        let duringUserAction = navigation.isDispatching, originPriority = Task.currentPriority
        IndependentStageTrace.record("dispatch-dock-poll-created", ["requestID": requestID.uuidString,
            "requestStart": requestStarted, "generation": generation.uuidString,
            "dispatching": duringUserAction, "creatorPriority": originPriority.rawValue])
        missionControlReader.enqueue(completion: request.completion) { [weak self] value in
            Self.startOwnershipRead(duringUserAction: duringUserAction, originPriority: originPriority) { [weak self] in
                var facts: [String: Any] = ["requestID": requestID.uuidString, "requestStart": requestStarted,
                    "generation": generation.uuidString, "taskPriority": Task.currentPriority.rawValue,
                    "creatorPriority": originPriority.rawValue,
                    "readStart": value.startUptime, "readEnd": value.endUptime,
                    "visibility": value.visibility.rawValue, "evidence": value.evidence,
                    "nativeQueueSubmittedBeforeDeliveryTask": true,
                    "deliveryAgeMilliseconds": (ProcessInfo.processInfo.systemUptime - value.endUptime) * 1000]
                guard let self else {
                    facts["hostPresent"] = false
                    IndependentStageTrace.record("dispatch-dock-poll-completed", facts)
                    return
                }
                let sameGeneration = generation == sampleGeneration
                facts["hostPresent"] = true
                facts["sameGeneration"] = sameGeneration
                facts["currentRequest"] = pendingMissionControlPoll?.id == requestID
                IndependentStageTrace.record("dispatch-dock-poll-completed", facts)
                let consumed = consumeMissionControlPoll(request) {
                    self.setSystemManagesWindows(StageManagerPreference.ownsWindowDispatch)
                }
                if consumed, stageDisposition == .awaitingObservation,
                   missionControlDispatchEvidence == "sampleExpired", pendingMissionControlPoll == nil {
                    pollSystemOwnership()
                }
            }
        }
    }

    /// Reuse the existing system monitor. Geometry reads run independently of a
    /// slow Dock observation, and only while the system switcher is actually on.
    private func pollNativeStageThumbnails(enabled: Bool) {
        guard !suspended, enabled else {
            nativeStageThumbnailRead?.cancel()
            nativeStageThumbnailRead = nil
            nativeStageObservation = .init()
            setNativeStageThumbnailFrames([])
            return
        }
        guard nativeStageThumbnailRead == nil else { return }
        let displays = NSScreen.screens.map(\.frame)
        guard let menuBarScreenTop = displays.first?.maxY else { return }
        nativeStageThumbnailRead = Task { [weak self] in
            let frames = await Task.detached(priority: .utility) {
                StageManagerThumbnailObservation.read(menuBarScreenTop: menuBarScreenTop)
            }.value
            guard !Task.isCancelled, let self else { return }
            nativeStageThumbnailRead = nil
            guard !stopped, !suspended, let frames, StageManagerPreference.read() == true,
                  NSScreen.screens.map(\.frame) == displays else { return }
            let stable = nativeStageObservation.coalesced(frames, on: displays)
            setNativeStageThumbnailFrames(stable)
        }
    }

    func setNativeStageThumbnailFrames(_ frames: [CGRect]) {
        guard nativeStageThumbnailFrames != frames else { return }
        nativeStageThumbnailFrames = frames
        primary.nativeStageThumbnailFrames = frames
        for panel in secondary.values { panel.nativeStageThumbnailFrames = frames }
        refresh?()
    }

    private var canPublishPlacement: Bool {
        !stopped && !suspended && !withdrawingForTermination && !yieldsToPermissionSettings
    }

    private func publishPanelPlacement(_ controller: EdgeWindowController, primary: Bool = false) {
        guard canPublishPlacement, !controller.isResizing, controller.window?.isVisible == true,
              let presentation = controller.boundaryPresentation else { return }
        if primary { primaryPlacementChanged?() }
        let frame = presentation.frame
        boundary?.updatePresentationFrame(
            .init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height),
            on: presentation.display, screens: SystemScreens.geometry())
    }

    var committedPresentationFrames: [String: SurfaceRect] {
        var frames = [String: SurfaceRect]()
        for panel in [primary] + Array(secondary.values) where panel.window?.isVisible == true {
            guard let presentation = panel.boundaryPresentation else { continue }
            let frame = presentation.frame
            frames[presentation.display] = .init(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height)
        }
        return frames
    }

    private func publishOwnership(previous: Bool) {
        let eligible = windowDispatchEligible
        let disposition: StageDisposition
        if stopped || suspended || systemManagesWindows || missionControl == .exposed { disposition = .system }
        else if wallpaperHeld || wallpaperAwaitingOrdinary { disposition = .wallpaper }
        else if missionControl == .ordinary { disposition = .ordinary }
        else if ordinaryContextEstablished { disposition = .awaitingObservation }
        else { disposition = .system }
        let dispositionChanged = stageDisposition != disposition
        stageDisposition = disposition
        if previous != eligible || dispositionChanged {
            IndependentStageTrace.record("system-window-ownership", ["previousEligible": previous,
                "eligible": eligible, "disposition": String(describing: disposition),
                "missionControl": missionControl.rawValue, "evidence": missionControlDispatchEvidence,
                "stopped": stopped, "suspended": suspended, "systemManagesWindows": systemManagesWindows,
                "wallpaperHeld": wallpaperHeld, "wallpaperAwaitingOrdinary": wallpaperAwaitingOrdinary,
                "readStart": missionControlReadInterval?.start as Any? ?? NSNull(),
                "readEnd": missionControlReadInterval?.end as Any? ?? NSNull()])
        }
        let feed = pointer.windowPreviews?.currentDesktop
        if shouldKeepPickerBaseline(feed) {
            // Hold the reader before system takeover or setVisible(false) can drop its last observer.
            feed?.configureSplitObservation(allowed: true, fullscreenHint: true)
        }
        let stage = feed?.stageEngine
        if dispositionChanged {
            switch disposition {
            case .wallpaper: stage?.setWallpaperHeld(true)
            case .system:
                stage?.systemEnvironmentTakesOver(confirmOverviewReturn: { [weak self] in
                    await self?.confirmOverviewReturn() ?? false
                })
            case .awaitingObservation: stage?.pauseIdleReadForSystemObservation()
            case .ordinary: break
            }
        }
        let intentEligible = windowIntentEligible
        // This hold is also read by the live engine's ordinary and return
        // witnesses. A missing background sample must not suspend an operation
        // that already confirmed the Dock. New choices still confirmDispatch;
        // positive system boundaries revoke both the intent and this context.
        workRect?.setOrdinaryHold("systemWindowDispatch", active: !windowContextAvailable)
        if navigation.dispatchAvailable != intentEligible {
            navigation.setDispatchAvailable(intentEligible)
            if !intentEligible {
                for id in pendingSpaceOpenings.union(host.panelContents.keys) { coordinator.finishRequest(id) }
                pendingSpaceOpenings.removeAll()
                primary.cancelWindowDispatchGesture()
                for controller in secondary.values { controller.cancelWindowDispatchGesture() }
                host.cancelWorkspaceGesture()
                if let previews = pointer.windowPreviews {
                    if !stopped && !suspended && !systemManagesWindows && !host.configuration.surfaceHidden &&
                        host.configuration.showsWindowThumbnails {
                        let screens = Set(host.panelContents.keys).union(previews.visibleDisplays)
                        previews.setSystemCoverage(screens, eligible: screens)
                    } else { previews.setSystemCoverage([], eligible: []) }
                    for id in previews.visibleDisplays { previews.setVisible(false, on: id) }
                }
                stopObservingClicks()
            }
        }
        if windowContextAvailable && missionControl == .ordinary {
            if dispositionChanged { stage?.setWallpaperHeld(false) }
            stage?.ordinaryContextObserved()
        }
        if !stopped { refresh?() }
    }

    public func request(_ display: String) {
        guard windowIntentEligible else { return }
        pendingSpaceOpenings.insert(display)
        coordinator.request(display)
        setDismissed(false, on: display)
    }
    public func dismiss(_ display: String) {
        pendingSpaceOpenings.remove(display)
        coordinator.dismiss(display)
        setDismissed(true, on: display)
    }
    private func setDismissed(_ value: Bool, on display: String) {
        Task { await host.updateDisplaySettings(id: display) { $0.spacesDismissed = value } }
    }
    public func setSuspended(_ value: Bool) {
        guard value != suspended else { return }
        let previous = windowDispatchEligible
        suspended = value
        ordinaryContextEstablished = !value && missionControlReader == nil && missionControl == .ordinary
        if value {
            clearWallpaperTracking()
            #if canImport(NearpaneTray)
            domains?.tray.hideLocalDraft()
            #endif
            DotPanelBridge.shared.dismiss()
        }
        if missionControlReader != nil {
            sampleGeneration = UUID(); missionControl = .unknown
            missionControlDispatchEvidence = value ? "sessionSuspended" : "waitingForDock"
            missionControlReadInterval = nil
        }
        fullscreen.sessionBoundary(uptime: ProcessInfo.processInfo.systemUptime)
        pendingSidebarCheckUntil = 0
        excludedSidebar = .init()
        publishOwnership(previous: previous)
    }
    /// A Dock ordinary reading only rules out Mission Control. A withdrawn edge
    /// panel can otherwise order front in a fullscreen Space before the desktop
    /// provider publishes its new work-window sample.
    private func checkReopeningPanels(_ plans: [DisplaySurfacePlan]) {
        fullscreenAtReopen.formIntersection(plans.map(\.id))
        let reopening = plans.filter { plan in
            let panel = plan.primary ? primary : secondary[plan.id]
            return plan.content != .hidden &&
                (fullscreenAtReopen.contains(plan.id) || panel?.window?.isVisible != true)
        }
        guard !reopening.isEmpty, let rows = readSpaceInventory() else { return }
        for plan in reopening {
            guard let id = UUID(uuidString: plan.id) else { continue }
            let matching = rows.filter { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) == id }
            guard matching.count == 1, let row = matching.first,
                  let current = row["Current Space"] as? [String: Any],
                  let number = (current["id64"] ?? current["ManagedSpaceID"]) as? UInt64, number > 0,
                  let kind = current["type"] as? Int else { continue }
            if kind == 4 {
                fullscreenAtReopen.insert(plan.id)
            } else if kind == 0, let records = row["Spaces"] as? [[String: Any]] {
                let selected = records.filter { $0["id64"] as? UInt64 == number }
                if selected.count == 1, selected[0]["type"] as? Int == 0 { fullscreenAtReopen.remove(plan.id) }
            }
        }
    }

    static func nativeSplitContent(_ ordinary: PanelContent, picker: Bool, paired: Bool, handoff: Bool = false) -> PanelContent? {
        guard handoff || picker || paired else { return nil }
        // A confirmed native pair still belongs to macOS. Never reopen the R4
        // gallery over it. Tool-only presentations keep the main product policy;
        // native fullscreen tools have their own explicit expansion path.
        switch ordinary {
        case .full, .compact, .spacesOnly: return .hidden
        case .toolsOnly, .voiceOnly, .trayOnly, .hidden: return nil
        }
    }

    private func shouldKeepPickerBaseline(_ feed: CurrentDesktopWindows?) -> Bool {
        missionControl == .unknown && !stopped && !withdrawingForTermination && !suspended && !systemManagesWindows &&
            !wallpaperHeld && !wallpaperAwaitingOrdinary && !host.configuration.surfaceHidden &&
            host.registry.preferences.contains { $0.id == BuiltinCatalog.desktop && $0.enabled } &&
            feed?.hasSplitPickerBaseline == true
    }

    static func pickerPanelOnScreen(number: UInt32, owner: pid_t, visible: [[String: Any]]?, displays: [CGRect]) -> Bool {
        guard let visible, visible.count == 1, let row = visible.first,
              row[kCGWindowNumber as String] as? UInt32 == number, row[kCGWindowOwnerPID as String] as? pid_t == owner,
              row[kCGWindowIsOnscreen as String] as? Bool == true,
              let alpha = row[kCGWindowAlpha as String] as? Double, alpha > 0,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds), !frame.isEmpty else { return false }
        return displays.contains { !$0.intersection(frame).isEmpty }
    }

    // A Space change can precede both the final WindowServer frame and
    // AppKit's occlusion update. Even with AX access, the Host's three fast
    // reads may all finish before that transition, and the Dock can remain
    // unknown. Reuse the existing ownership monitor during settling only.
    private func requestSidebarCheck() {
        guard host.isPublicRelease, !suspended, !withdrawingForTermination, !host.configuration.surfaceHidden else { return }
        pendingSidebarCheckUntil = ProcessInfo.processInfo.systemUptime + 4
    }

    private func recheckExcludedSidebar() {
        guard pendingSidebarCheckUntil > 0 else { return }
        guard !stopped, !suspended, !withdrawingForTermination,
              ProcessInfo.processInfo.systemUptime < pendingSidebarCheckUntil,
              !host.configuration.surfaceHidden else {
            pendingSidebarCheckUntil = 0
            return
        }
        // A menu bar animation can invalidate a just-presented rail once
        // more. Keep the finite settling window, without polling visible tools.
        guard !fullscreen.isVisible, missionControl != .exposed, primary.hasPlacement,
              !primary.captureSuppressed, let panel = primary.window, mayBeExcluded(panel) else { return }
        refresh?()
    }

    private func mayBeExcluded(_ panel: NSWindow) -> Bool {
        if !panel.occlusionState.contains(.visible) && (panel.isVisible || !panel.isOnActiveSpace) { return true }
        // During the transition, AppKit can retain the previous occlusion
        // bit. Check its current-Space inventory too. This is only a hint:
        // resolve() still requires a separate positive WindowServer read.
        guard pendingSidebarCheckUntil > ProcessInfo.processInfo.systemUptime,
              panel.windowNumber > 0, !panel.isMiniaturized, !NSApp.isHidden else { return false }
        return ExcludedSidebarPresentation.missingFromActiveSpace(panel.windowNumber,
            numbers: NSWindow.windowNumbers(options: .allApplications))
    }

    private func needsOwnRail(on screen: ScreenGeometry) -> Bool {
        // The background app can miss AppKit's fullscreen flag on a second
        // display even when AX is authorized. Only the display that actually
        // lost our ordinary panel may substitute a rail. Never use the cursor
        // or the other display's front window to infer a fullscreen Space.
        guard !host.configuration.surfaceHidden, !NSApp.isHidden, !yieldsToPermissionSettings,
              !wallpaperHeld, !wallpaperAwaitingOrdinary, !primary.captureSuppressed, !primary.isResizing,
              (host.configuration.displays[screen.id]?.fullscreenTools ?? .init()).enabled,
              let panel = primary.window, panel.collectionBehavior.contains(.fullScreenNone),
              panel.collectionBehavior.contains(.canJoinAllSpaces),
              (!primary.hasPlacement && excludedSidebar.tracking) ||
                (primary.committedPresentation?.display == screen.id && mayBeExcluded(panel)),
              let native = NSScreen.screens.first(where: {
                  $0.frame == CGRect(x: screen.frame.x, y: screen.frame.y,
                                     width: screen.frame.width, height: screen.frame.height)
              }),
              let number = native.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
              CGDisplayIsInMirrorSet(number.uint32Value) == 0,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
              CFUUIDCreateString(nil, uuid) as String == screen.id,
              let front = NSWorkspace.shared.frontmostApplication,
              front.activationPolicy == .regular else {
            excludedSidebar = .init()
            return false
        }
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]]
        let confirmed = excludedSidebar.resolve(rows: rows, bounds: CGDisplayBounds(number.uint32Value),
            front: front.processIdentifier, ordinaryPanel: primary.hasPlacement ? UInt32(exactly: panel.windowNumber) : nil,
            display: screen.id, now: ProcessInfo.processInfo.systemUptime)
        if excludedSidebar.needsConfirmation, confirmSidebar == nil {
            confirmSidebar = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(ExcludedSidebarPresentation.settlingTime)) }
                catch { return }
                guard let self else { return }
                confirmSidebar = nil
                guard !stopped, !suspended, !withdrawingForTermination, excludedSidebar.needsConfirmation else { return }
                refresh?()
            }
        }
        return confirmed
    }

    public func update(screens: [ScreenGeometry], presentingOnly displayID: String? = nil) {
        guard !stopped, !withdrawingForTermination else { return }
        #if canImport(NearpaneTray)
        if !host.configuration.showsDotShortcut || suspended || host.configuration.surfaceHidden {
            domains?.tray.hideLocalDraft()
        }
        #endif
        if !host.configuration.showsDotShortcut {
            DotPanelBridge.shared.dismiss(discard: true)
        } else if suspended || host.configuration.surfaceHidden {
            DotPanelBridge.shared.dismiss()
        }
        // A click may unfold the panel once. Later observation ticks must leave it
        // folded if the user subsequently closes the temporary expansion.
        let explicitOpenings = pendingSpaceOpenings
        pendingSpaceOpenings.removeAll()
        let now = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        let prefs = host.registry.preferences
        var demand = [String: DisplayDemand]()
        for screen in screens {
            demand[screen.id] = host.bus.desktop?.presentationDemand(for: screen.id, now: now, uptime: uptime) ?? .init()
        }
        let spacesShown = !host.configuration.surfaceHidden && prefs.contains { $0.id == BuiltinCatalog.desktop && $0.enabled }
        let canDispatch = windowIntentEligible && spacesShown
        let feed = pointer.windowPreviews?.currentDesktop
        let fullscreenHint = demand.values.contains { $0.blocked }
        // The signed Dock reader may be temporarily unavailable as the native Space appears.
        // Keep the pre-existing ordinary baseline visible to the metadata reader during that gap.
        let canReadPicker = spacesShown && !suspended && !systemManagesWindows
        let keepBaseline = shouldKeepPickerBaseline(feed)
        let handoffs = feed?.stageEngine.nativeSplitPresentationDisplays() ?? []
        let keepHandoff = canReadPicker && !handoffs.isEmpty
        let keepPicker = canReadPicker && feed?.splitPickerDisplays.isEmpty == false
        feed?.configureSplitObservation(allowed: canDispatch || keepBaseline || keepPicker || keepHandoff,
                                        fullscreenHint: (canDispatch && fullscreenHint) || keepBaseline || keepHandoff)
        let paired = canDispatch ? feed?.pairedDisplays ?? [] : []
        let pickers = feed?.splitPickerDisplays ?? []
        let lyricsActive = (domains?.lyricsHeight ?? 0) > 0 && prefs.contains { $0.id == BuiltinCatalog.lyrics && $0.enabled }
        let auxiliaryTools = host.configuration.showsDotShortcut || prefs.contains { $0.enabled && [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.clock].contains($0.id) }
            || !host.registry.pinnedModules.isEmpty
        let ordinary = coordinator.resolve(
            screens: screens, preferred: host.configuration.preferredDisplayID,
            settings: host.configuration.displays, demand: demand, hidden: host.configuration.surfaceHidden || suspended,
            voice: prefs.contains { $0.id == BuiltinCatalog.voice && $0.enabled },
            tray: prefs.contains { $0.id == BuiltinCatalog.screenshots && $0.enabled }, lyrics: lyricsActive,
            auxiliaryTools: auxiliaryTools,
            spacesEnabled: prefs.contains { $0.id == BuiltinCatalog.desktop && $0.enabled }, uptime: uptime)
        checkReopeningPanels(ordinary)
        let ids = Set(ordinary.map(\.id))
        let identified = screens.filter { ids.contains($0.id) }
        fullscreen.updateTopology(identified, uptime: uptime)
        let ownWindows = NSApp?.windows ?? []
        let ownedOrdinaryDisplays = Set(identified.filter {
            FullscreenPresentation.hasOrdinaryOwnedWindow(on: $0, windows: ownWindows)
        }.map(\.id))
        let appFullscreenDisplay: String?
        // A desktop snapshot can contain usable ordinary windows on one screen
        // while another has no AX reading. Decide fallback per screen, below.
        if host.isPublicRelease, !suspended, missionControl != .exposed,
           let options = NSApp?.currentSystemPresentationOptions, options.contains(.fullScreen) {
            appFullscreenDisplay = FullscreenPresentation.appFullscreenDisplay(options: options, focusedScreen: NSScreen.main)
        } else {
            appFullscreenDisplay = nil
        }
        let ownRail: String?
        if appFullscreenDisplay == nil, host.isPublicRelease, !suspended, missionControl != .exposed,
           displayID == nil, let mainID = ordinary.first(where: \.primary)?.id,
           let screen = identified.first(where: { $0.id == mainID }),
           !ownedOrdinaryDisplays.contains(screen.id) {
            ownRail = needsOwnRail(on: screen) ? screen.id : nil
        } else {
            excludedSidebar = .init()
            ownRail = nil
        }
        let suppressed = Set(identified.compactMap { screen in
            let witness = fixtureFullscreen?(screen.id)
            let sampleUptime = ProcessInfo.processInfo.systemUptime
            return fullscreen.sample(screen: screen, override: witness, now: now, uptime: sampleUptime,
                                     suspended: suspended, systemOverview: emptyDesktopSystemOverview(at: sampleUptime),
                                     ownedOrdinaryWindow: ownedOrdinaryDisplays.contains(screen.id),
                                     appFullscreenDisplay: appFullscreenDisplay ?? ownRail) ? screen.id : nil
        })
        // An inaccessible sidebar never authorizes changing another app's
        // frame. Preserve its last committed reservation on this path.
        let boundaryFullscreen = suppressed.filter { $0 != ownRail || fullscreen.hasNativePresentation(on: $0) }
        let hasTools = host.configuration.showsDotShortcut || prefs.contains { $0.enabled && BuiltinCatalog.sidebarTools.contains($0.id) } || !host.registry.pinnedModules.isEmpty
        let plans = ordinary.map { plan -> DisplaySurfacePlan in
            let content: PanelContent
            if let native = Self.nativeSplitContent(plan.content, picker: pickers.contains(plan.id), paired: paired.contains(plan.id),
                                                   handoff: handoffs.contains(plan.id)) {
                content = native
            } else if fullscreenAtReopen.contains(plan.id) || suppressed.contains(plan.id) || suspended || host.configuration.surfaceHidden {
                content = .hidden
            }
            else if missionControl == .exposed { content = .hidden }
            else if plan.primary && hasTools && ownedOrdinaryDisplays.contains(plan.id) && demand[plan.id]?.blocked == true {
                // A previous external fullscreen sample may still block demand
                // while our visible ordinary main window establishes this UI's
                // placement. Restore only owned tools, never Space cards/actions.
                content = .toolsOnly
            }
            else if !windowIntentEligible {
                content = plan.primary && hasTools && demand[plan.id]?.blocked != true ? .toolsOnly : .hidden
            } else { return plan }
            return DisplaySurfacePlan(id: plan.id, primary: plan.primary, content: content)
        }
        if let previews = pointer.windowPreviews {
            let allowsPictures = !stopped && !suspended && !systemManagesWindows && !host.configuration.surfaceHidden &&
                host.configuration.showsWindowThumbnails && !primary.captureSuppressed &&
                prefs.contains { $0.id == BuiltinCatalog.desktop && $0.enabled }
            let eligible = Set(plans.filter {
                allowsPictures && host.configuration.displays[$0.id]?.spacesDismissed != true
            }.map(\.id))
            let covered = Set(plans.filter {
                fullscreenAtReopen.contains($0.id) || paired.contains($0.id) ||
                    pickers.contains($0.id) || handoffs.contains($0.id) || suppressed.contains($0.id) || demand[$0.id]?.blocked == true || !windowIntentEligible ||
                    (!$0.primary && $0.content == .hidden)
            }.map(\.id))
            previews.setSystemCoverage(covered, eligible: eligible)
        }
        host.updatePanelContents(Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0.content) }))
        // Resolve roles in the real topology even when an isolated trial may present on only one display.
        let visiblePlans = plans.filter { displayID == nil || $0.id == displayID }
        let spacesPlans = visiblePlans.filter { !$0.primary && $0.content != .hidden }
        let spaceIDs = Set(spacesPlans.map(\.id))
        let nativeSplitDisplays = pickers.union(paired).union(handoffs)
        for id in Array(secondary.keys) where !spaceIDs.contains(id) {
            if let panel = secondary.removeValue(forKey: id) {
                withdraw(panel, on: id)
                panel.close()
            }
        }
        guard let main = plans.first(where: \.primary) else {
            stopObservingClicks()
            primary.removePlacement(); fullscreen.hide()
            boundary?.setPresentationFrames([:], screens: screens, fullscreenDisplays: boundaryFullscreen)
            return
        }
        // Withdraw or move the unique domain panel before its old display presents a Space-only panel.
        if visiblePlans.contains(main), main.content != .hidden,
           let screen = identified.first(where: { $0.id == main.id }) {
            place(primary, on: screen, plan: main)
        } else { withdraw(primary, on: main.id) }
        for plan in spacesPlans {
            guard let screen = identified.first(where: { $0.id == plan.id }) else { continue }
            let controller: EdgeWindowController
            if let panel = secondary[plan.id] {
                controller = panel
            } else {
                let openManagement: ((String, String?) -> Void)?
                if domains?.openManagementPage != nil {
                    openManagement = { [weak self] module, page in
                        self?.domains?.openManagementPage?(module, page)
                    }
                } else { openManagement = nil }
                // Secondary surfaces receive only navigation, never the domain
                // instances owned by the unique primary workbench.
                controller = EdgeWindowController(host: host, openManagement: openManagement)
                controller.nativeStageThumbnailFrames = nativeStageThumbnailFrames
                let publish: () -> Void = { [weak self, weak controller] in
                    guard let controller else { return }
                    self?.publishPanelPlacement(controller)
                }
                controller.placementDidChange = { _, _ in publish() }
                controller.placementDidSettle = publish
                if displayID != nil { controller.window?.ignoresMouseEvents = true }
                controller.usePointer(pointer)
                secondary[plan.id] = controller
            }
            place(controller, on: screen, plan: plan)
        }
        // A proven absence of a usable slot is different from a transient
        // capture/Space withdrawal. Release only that display's unused strip.
        let unavailable = Set(([primary] + Array(secondary.values)).filter { !$0.hasPlacement }
            .compactMap(\.unavailablePlacementDisplayID))
        boundary?.setPresentationFrames(committedPresentationFrames, screens: screens,
            fullscreenDisplays: boundaryFullscreen, unavailableDisplays: unavailable)
        observeClicksIfNeeded()
        if let screen = screens.first(where: { $0.id == main.id }),
           displayID == nil || main.id == displayID {
            fullscreen.present(on: screen, allowed: !suspended && !yieldsToPermissionSettings && missionControl != .exposed && !pickers.contains(screen.id),
                               concealedForCapture: primary.captureSuppressed)
        } else { fullscreen.hide() }

        func place(_ controller: EdgeWindowController, on screen: ScreenGeometry, plan: DisplaySurfacePlan) {
            controller.yieldToPermissionSettings(yieldsToPermissionSettings)
            controller.presentInSplitView(paired.contains(screen.id))
            let edge = host.panelPresentationSettings(on: screen.id).edge ?? host.configuration.edge
            controller.ordinaryWindowThicknessLimit = boundary?.maximumPanelThickness(on: screen.id, edge: edge)
            controller.place(on: screen, primary: main.id, content: plan.content)
            if explicitOpenings.contains(screen.id), plan.content == .full || plan.content == .spacesOnly {
                // An overview request chooses Spaces in this display's shared
                // workspace. Resolve it after placement so a new secondary
                // controller uses its own selection instead of the primary's.
                let preferences = DualSurfacePolicy.enabled(host.registry.preferences, content: plan.content)
                    .filter { preference in host.registry.manifests.contains { $0.id == preference.id } }
                if preferences.contains(where: { $0.id == BuiltinCatalog.desktop }) {
                    controller.domainSelection.selectManually(BuiltinCatalog.desktop,
                        favoriteIDs: Set(DualSurfacePolicy.favorites(preferences).map(\.id)))
                    controller.domainSelection.collapseOverflow()
                    // The 019 column opens through selection. A second toggle
                    // would close the request while an obstacle suppresses it.
                    controller.place(on: screen, primary: main.id, content: plan.content)
                }
            }
            present(controller)
        }

        func withdraw(_ controller: EdgeWindowController, on display: String) {
            controller.removePlacement()
            // During a native Split View transition AppKit can already report
            // hidden while our panel's WindowServer surface remains on screen.
            // Hidden plans never enter place(), so complete that withdrawal here.
            guard nativeSplitDisplays.contains(display), let panel = controller.window,
                  !panel.isVisible, let number = UInt32(exactly: panel.windowNumber), number > 0 else { return }
            var id = number
            let visible = NPReadVisibleWindowDescriptions(&id, 1) as? [[String: Any]]
            let displays = NSScreen.screens.compactMap {
                ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber).map { CGDisplayBounds($0.uint32Value) }
            }
            if Self.pickerPanelOnScreen(number: number, owner: getpid(), visible: visible, displays: displays) {
                panel.orderOut(nil)
            }
        }
    }
    // Observe mouse-down only while an on-demand destination is actually shown.
    // The external handler never reads a click location, window name or owning app.
    private var transientPanels: [String: EdgeWindowController] {
        secondary.filter { (host.configuration.displays[$0.key]?.policy ?? .onDemand) == .onDemand }
    }

    private func observeClicksIfNeeded() {
        let shown = Set(transientPanels.values.compactMap { panel in
            panel.window.flatMap { $0.isVisible && !$0.ignoresMouseEvents ? ObjectIdentifier($0) : nil }
        })
        guard shown != observedTransientWindows else { return }
        stopObservingClicks()
        guard !shown.isEmpty else { return }
        observedTransientWindows = shown
        let lease = UUID()
        clickLease = lease
        let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMouse = NSEvent.addLocalMonitorForEvents(matching: presses) { [weak self] event in
            if self?.clickLease == lease { self?.finishRequests(outside: event.window) }
            return event
        }
        externalMouse = NSEvent.addGlobalMonitorForEvents(matching: presses) { [weak self] _ in
            if self?.clickLease == lease { self?.finishRequests(outside: nil) }
        }
    }

    func finishRequests(outside clicked: NSWindow?) {
        var changed = false
        for (id, panel) in transientPanels where clicked == nil || panel.window !== clicked {
            if coordinator.finishRequest(id) { changed = true }
        }
        if changed { refresh?() }
    }

    private func stopObservingClicks() {
        clickLease = nil
        observedTransientWindows.removeAll()
        if let localMouse { NSEvent.removeMonitor(localMouse); self.localMouse = nil }
        if let externalMouse { NSEvent.removeMonitor(externalMouse); self.externalMouse = nil }
    }

    /// Retire user input synchronously after the final save check. Keep window
    /// ownership and restoration services alive until the Host finishes their
    /// existing asynchronous shutdown, then call stop() as usual.
    public func withdrawForTermination() {
        withdrawingForTermination = true
        #if canImport(NearpaneTray)
        domains?.tray.hideLocalDraft()
        #endif
        DotPanelBridge.shared.dismiss(discard: true)
        stopObservingClicks()
        fullscreen.hide()
        primary.hide()
        for panel in secondary.values { panel.hide() }
    }

    public func stop() {
        guard !stopped else { return }
        let previous = windowDispatchEligible
        stopped = true
        DotPanelBridge.shared.dismiss(discard: true)
        boundary?.thicknessConstraintsDidChange = nil
        domains?.permissions.settingsHandoffChanged = nil
        publishOwnership(previous: previous)
        if let occlusionMonitor { NotificationCenter.default.removeObserver(occlusionMonitor); self.occlusionMonitor = nil }
        if let spaceMonitor { NSWorkspace.shared.notificationCenter.removeObserver(spaceMonitor); self.spaceMonitor = nil }
        confirmSidebar?.cancel(); confirmSidebar = nil
        stageMonitor?.invalidate(); stageMonitor = nil
        nativeStageThumbnailRead?.cancel(); nativeStageThumbnailRead = nil
        wallpaperMonitor?.stop(); wallpaperMonitor = nil
        pointer.windowPreviews?.currentDesktop?.configureSplitObservation(allowed: false, fullscreenHint: false)
        pendingSpaceOpenings.removeAll()
        stopObservingClicks()
        fullscreen.hide()
        host.updatePanelContents([:])
        primary.removePlacement()
        for panel in secondary.values { panel.removePlacement(); panel.close() }
        secondary.removeAll()
    }
}
