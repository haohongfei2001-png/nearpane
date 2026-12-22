import AppKit
import Foundation
import NearpaneCore
#if canImport(NearpaneVoice)
import NearpaneVoice
import NearpaneTray
import AppKit
#endif

/// One object per domain, shared by the registry and the surface. Content never enters the Host bus.
@MainActor
public final class EmbeddedModules {
    let moduleSwitches = ModuleSwitchCoordinator()
    let domainSelection = DualSurfaceSelection()
    public var selectedDomainID: String? { domainSelection.activeModuleID }
    public let installation: OfficialModuleStore?
    public let boundary: PublicBoundaryAvoidance?
    public let permissions = ProductPermissions()
    private let supportDirectory: URL
    #if canImport(NearpaneVoice)
    public let voice: VoiceModule
    public let tray: TrayModule
    let voicePasteboard: NSPasteboard
    #if DEBUG
    private let desktopVisualVoice: VoiceDesktopVerification?
    /// Only the already-created, non-microphone fixture can answer this request.
    public func setDesktopVisualVoice(active: Bool) async -> Bool {
        guard let desktopVisualVoice else { return false }
        return await desktopVisualVoice.setActive(active)
    }
    #endif
    #endif

    #if canImport(NearpaneLyricsModule)
    let lyrics: HostLyrics?
    #endif
    /// Every module asks the Host to navigate its one management window.
    public var openManagementPage: ((String, String?) -> Void)? {
        didSet {
            #if canImport(NearpaneLyricsModule)
            lyrics?.requestManagementPage = { [weak self] page in
                self?.openManagementPage?(BuiltinCatalog.lyrics, page)
            }
            #endif
        }
    }
    var lyricsHeight: Double {
        #if canImport(NearpaneLyricsModule)
        lyrics?.height ?? 0
        #else
        0
        #endif
    }
    /// Read at the event boundary, including playback that starts before any
    /// SwiftUI surface mounts. This never mutates editor or gesture state.
    var blocksAutomaticBoardPresentation: Bool {
        if let editor = NSApp?.keyWindow?.firstResponder as? NSTextView,
           editor.isEditable || editor.hasMarkedText() { return true }
        // A drop/drag can belong to another app or to a different surface.
        // Do not activate or replace our content while a pointer is held.
        if NSEvent.pressedMouseButtons != 0 { return true }
        #if canImport(NearpaneTray)
        return tray.blocksAutomaticBoardPresentation
        #else
        return false
        #endif
    }
    private var loadedNotebook: SidebarNotebook?
    private weak var usage: UsageMeter?
    var notebook: SidebarNotebook {
        if let loadedNotebook { return loadedNotebook }
        let value = SidebarNotebook(directory: supportDirectory, migrateOnLoad: false)
        value.usage = usage
        loadedNotebook = value
        return value
    }

    /// Prefer accepted edits (including unsaved input) over an older checkpoint.
    func retainedNotebookContents() async throws -> SidebarNotebook.Contents {
        if let loadedNotebook {
            guard loadedNotebook.readable else { throw NotebookStorageError.invalidContents }
            return loadedNotebook.contents
        }
        let directory = supportDirectory
        let snapshot = try await Task.detached(priority: .utility) {
            try SidebarNotebook.retainedContents(in: directory)
        }.value
        if let loadedNotebook {
            guard loadedNotebook.readable else { throw NotebookStorageError.invalidContents }
            return loadedNotebook.contents
        }
        return snapshot
    }
    private weak var translation: SelectionTranslation?
    public func bindSelectionService(_ service: SelectionTranslation, generation: UUID) {
        translation = service
        service.bind(notebook: notebook, generation: generation)
    }
    var voiceMinimumHeight: Double {
        #if canImport(NearpaneVoice)
        voice.sidebarMinimumHeight
        #else
        80
        #endif
    }
    var voiceCompact: Bool {
        #if canImport(NearpaneVoice)
        voice.panelIsCompact
        #else
        false
        #endif
    }
    var trayRowCount: Int { trayRowCount(horizontal: false) }
    func trayRowCount(horizontal: Bool) -> Int {
        #if canImport(NearpaneTray)
        tray.imageRowCount
        #else
        0
        #endif
    }
    var trayImageCount: Int {
        #if canImport(NearpaneTray)
        tray.imageViewportCount
        #else
        0
        #endif
    }
    var sidebarUsage: SidebarUsageState {
        var state = SidebarUsageState()
        #if canImport(NearpaneVoice)
        state.voiceInUse = voice.sidebarInUse
        #endif
        #if canImport(NearpaneTray)
        state.trayHasContent = tray.sidebarHasContent
        state.trayInUse = tray.sidebarInUse
        #endif
        if let notebook = loadedNotebook {
            if notebook.isUsingBoard { state.activeTools.insert(BuiltinCatalog.memo) }
            if notebook.isUsingTasksBoard { state.activeTools.insert(BuiltinCatalog.tasks) }
        }
        // A visible paused track is still a current playback session. It must
        // retain its mature controls without requiring hover to count as use.
        if lyricsHeight > 0 { state.activeTools.insert(BuiltinCatalog.lyrics) }
        return state
    }

    var trayFeedbackHeight: Double {
        #if canImport(NearpaneTray)
        tray.feedbackHeight
        #else
        0
        #endif
    }
    let windowPreviews: WindowContentPreview
    public func connectIndependentStageObservation() {
        guard IndependentStagePolicy.candidateHasScope || PublicReleasePreset.isR4 else { return }
        workRect?.independentStageSnapshot = { [weak self] in self?.windowPreviews.currentDesktop?.managementSnapshot }
    }
    public func stopWindowContentPreview(spaceChanged: Bool = false, reason: String = "lifecycle") {
        windowPreviews.invalidate(keepingDisplayedFrames: spaceChanged, reason: reason)
    }
    /// Aggregate counters only. Reading this snapshot cannot request pixels or operate windows.
    public var windowPreviewMetrics: [String: NSNumber] {
        let gallery = windowPreviews.gallery
        return ["captureRequests": NSNumber(value: gallery.captureRequests + windowPreviews.pickerCaptureRequests),
                "capturesInFlight": NSNumber(value: gallery.capturesInFlight + windowPreviews.pickerInFlight),
                "cacheEntries": NSNumber(value: windowPreviews.cacheCount),
                "visibleDisplays": NSNumber(value: windowPreviews.visibleDisplays.count),
                "gallerySessions": NSNumber(value: gallery.activeCaptureLoops),
                "windowManagementBusy": NSNumber(value: workRect?.updateRequiresManagementToFinish ?? false),
                "chargedPixelBytes": NSNumber(value: windowPreviews.cacheBytes),
                "activeStreams": NSNumber(value: gallery.activeStreamCount),
                "deliveredFrames": NSNumber(value: gallery.deliveredFrameCount)]
    }
    public func desktopWindowsChanged() { windowPreviews.currentDesktop?.changed() }

    /// The host and modules share one permission guide in their existing main
    /// window. Status changes restart only the capability that needs the grant.
    public func startPermissionGuidance(host: HostSession, presentAutomaticGuidance: Bool = true) {
        guard installation != nil else { return }
        permissions.changed = { [weak self, weak host] changes in
            guard let self else { return }
            if changes.contains(.accessibility) {
                boundary?.refreshPermissions()
                host?.presentationChanged?()
            }
            if changes.contains(.screenCapture) { WindowPermissionProbe.screen.invalidate() }
            WindowOverviewAccess.shared.refresh()
            #if canImport(NearpaneTray)
            Task { @MainActor [weak self] in await self?.tray.refreshSystemPermissions() }
            #endif
            #if canImport(NearpaneLyricsModule)
            if changes.contains(where: { permission in
                guard case .automation(let bundle) = permission else { return false }
                return (bundle == "com.apple.Music" || bundle == "com.spotify.client") &&
                    permissions.state(for: permission) == .granted
            }), lyrics?.requested == true {
                lyrics?.module.model.reconnect()
            }
            #endif
        }
        #if canImport(NearpaneTray)
        tray.screenCapturePermissionRequired = { [weak self] in self?.permissions.guide(.screenCapture) }
        tray.attachmentPermissionRequired = { [weak self] in
            self?.permissions.guide(moduleID: BuiltinCatalog.screenshots, forAttachment: true)
        }
        #endif
        permissions.start(presentAutomaticGuidance: presentAutomaticGuidance) { [weak self, weak host] in
            guard let self, let host, host.isRunning else { return [] }
            return permissionRequirements(host: host)
        }
    }

    public func stopPermissionGuidance() { permissions.stop() }

    /// Read-only requirements for the sole permission page, including installed
    /// modules while stopped. Reading preferences never connects those modules.
    public func permissionManagementRequirements(host: HostSession) -> [ProductPermissionRequirement] {
        permissionRequirements(host: host, management: true)
    }

    private func permissionRequirements(host: HostSession,
                                        management: Bool = false) -> [ProductPermissionRequirement] {
        let enabled = Set(host.registry.preferences.filter {
            // Embedded notebook/task boards have no downloadable package.
            // Package integrity is checked once by the real module-start path;
            // permission UI refreshes must not rehash signed payloads on main.
            ($0.enabled || management) && (!PublicReleasePreset.moduleIDs.contains($0.id) ||
                (installation?.isInstalled($0.id) ?? true))
        }.map(\.id))
        var requirements: [ProductPermissionRequirement] = []
        let fullscreenEnabled = !management && SystemScreens.geometry().contains {
            (host.configuration.displays[$0.id] ?? DisplaySettings()).fullscreenTools.enabled
        }
        if management || boundary?.enabled == true || fullscreenEnabled {
            requirements.append(.init(.accessibility, title: "辅助功能",
                purpose: "让普通窗口避开侧栏，并识别全屏时的工具栏位置。",
                guidanceTitle: boundary?.enabled == true ? "让其他窗口为侧栏留出空间" : "全屏时在屏幕边缘显示工具"))
        }
        if enabled.contains(BuiltinCatalog.screenshots) {
            requirements.append(.init(.screenCapture, title: "屏幕录制",
                purpose: "用于截取窗口、区域或全屏。不会自动录制或上传。", modules: [BuiltinCatalog.screenshots],
                guidanceTitle: "允许 Nearpane 截图"))
        }
        // Only screenshot attachment needs browser access.
        func includesTarget(_ bundle: String) -> Bool {
            if NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains(where: { !$0.isTerminated }) {
                return true
            }
            // A closed, installed target has an honest "应用未运行" state. Do
            // not launch it or probe Apple Events just to render this page.
            return management && NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
        }
        let attachmentModules = enabled.intersection([BuiltinCatalog.screenshots])
        if !attachmentModules.isEmpty {
            for (bundle, title) in [("com.google.Chrome", "Chrome"), ("com.microsoft.edgemac", "Microsoft Edge")]
            where includesTarget(bundle) {
                requirements.append(.init(.automation(bundle), title: title + " 自动化",
                    purpose: "将你点击的截图附加到浏览器草稿，不会发送消息。", modules: attachmentModules))
            }
        }
        if enabled.contains(BuiltinCatalog.lyrics) {
            for (bundle, title) in [("com.apple.Music", "Apple Music"), ("com.spotify.client", "Spotify")]
            where includesTarget(bundle) {
                requirements.append(.init(.automation(bundle), title: title + " 自动化",
                    purpose: "读取当前歌曲，并响应你在音乐板上的播放控制。", modules: [BuiltinCatalog.lyrics]))
            }
        }
        return requirements
    }

    /// A healthy notebook needs no extra work or confirmation. A failed automatic
    /// save must succeed before its in-memory draft can be released by the Host.
    @discardableResult public func prepareNotebookShutdown() -> Bool {
        guard let notebook = loadedNotebook else { return true }
        NotebookTextEditor.finishMarkedText()
        return notebook.finishSavingSynchronously() && !notebook.exportWriter.isWriting
    }

    @discardableResult public func finishNotebookSaving() async -> Bool {
        NotebookTextEditor.finishMarkedText()
        // A confirmed export can outlive its sheet. Drain it before quit,
        // profile release or update, including edits made during that write.
        repeat {
            await notebook.exportWriter.finish()
            guard await notebook.finishSaving() else { return false }
        } while notebook.exportWriter.isWriting
        return true
    }

    @MainActor public func updateRelaunchBlock() async -> String? {
        guard await finishNotebookSaving() else {
            return "随手记还有未保存的内容。请在仓库中重试保存后，再继续安装。"
        }
        #if canImport(NearpaneVoice)
        if await tray.updateRequiresTrayToFinish() { return "请等待截图或草稿附加操作结束，再继续安装。" }
        if installation == nil, !PublicReleasePreset.isActive, voice.updateRequiresVoiceToFinish {
            return "请先暂停收音，并等待语音处理或播放结束，再继续安装。"
        }
        #endif
        // The Stable host still drains real capture work and restores its
        // ordinary boundary windows. Unshipped Voice/Spaces supervisors are not
        // part of that product's update or quit readiness.
        guard installation == nil, !PublicReleasePreset.isActive else { return nil }
        if windowPreviews.currentDesktop?.stageEngine.holdsDispatch == true {
            return "窗口可见性仍由当前会话持有，恢复读回后才可继续安装。"
        }
        if workRect?.updateRequiresManagementToFinish == true {
            return "请在窗口管理中停止管理并完成恢复，再继续安装。"
        }
        return nil
    }

    public let workRect: CandidateWorkRect?
    public let candidate: Bool
    public convenience init(support: URL, testSession: URL? = nil, candidate: Bool = false, boundDraft: Bool = false,
                            installation: OfficialModuleStore? = nil) {
        self.init(support: support, testSession: testSession, candidate: candidate, boundDraft: boundDraft, installation: installation, cohort: nil)
    }

    init(support: URL, testSession: URL? = nil, candidate: Bool = false, boundDraft: Bool = false,
         installation: OfficialModuleStore?, cohort: SignedStageProductCohort?) {
        self.installation = installation
        boundary = installation == nil ? nil : PublicBoundaryAvoidance(support: support)
        self.supportDirectory = support
        #if canImport(NearpaneLyricsModule)
        #if DEBUG
        lyrics = HostLyrics(directory: support.appendingPathComponent("Lyrics", isDirectory: true), verificationOnly: testSession != nil,
                            helperDirectory: installation?.resources(for: BuiltinCatalog.lyrics)?.appendingPathComponent("MediaRemote"))
        #else
        lyrics = testSession == nil ? HostLyrics(directory: support.appendingPathComponent("Lyrics", isDirectory: true),
                            helperDirectory: installation?.resources(for: BuiltinCatalog.lyrics)?.appendingPathComponent("MediaRemote")) : nil
        #endif
        #endif
        let hasStageRuntime = installation == nil || PublicReleasePreset.isR4
        var overview: NativeDesktopProvider.Read?
        if testSession == nil && hasStageRuntime {
            overview = NativeDesktopProvider.packagedReader(overview: true)
            // The existing ledger still owns recovery if a damaged package
            // cannot read the desktop. Keep the controller and fail each read.
            if PublicReleasePreset.isR4 && overview == nil { overview = { _ in throw StageSwitchError.unavailable } }
        }
        windowPreviews = WindowContentPreview(readOverview: overview,
            stageGroupProfile: hasStageRuntime ? support : nil,
            permitsGalleryWindow: { [weak installation] window in
                if let cohort {
                    return cohort.grant.permits(window: .init(pid: window.pid, birth: window.birth, number: window.number),
                                                in: cohort.grant.request.scope)
                }
                return testSession == nil && (installation?.isInstalled(BuiltinCatalog.desktop) ?? !PublicReleasePreset.isActive)
            })
        self.candidate = candidate
        workRect = candidate && hasStageRuntime ? CandidateWorkRect(support: support.deletingLastPathComponent()) : nil
        #if canImport(NearpaneVoice)
        voicePasteboard = testSession.map { NSPasteboard(name: .init("com.holdsnow.nearpane.acceptance." + $0.lastPathComponent)) } ?? .general
        tray = TrayModule(existingRoot: support.deletingLastPathComponent().appendingPathComponent("Riftlet", isDirectory: true), testSession: testSession, localOnly: testSession != nil && candidate && !boundDraft,
                         productAttachments: candidate && testSession == nil,
                         moduleResources: installation?.resources(for: BuiltinCatalog.screenshots))
        #if DEBUG
        let visualSession = testSession.flatMap { UUID(uuidString: $0.lastPathComponent) }
        let visualVoice = candidate && visualSession != nil
            ? visualSession.flatMap { VoiceDesktopVerification(directory: support.appendingPathComponent("Voice", isDirectory: true), session: $0) }
            : nil
        desktopVisualVoice = visualVoice
        if let visualVoice {
            voice = visualVoice.module
        } else {
            voice = VoiceModule(directory: support.appendingPathComponent("Voice", isDirectory: true),
                                requireExistingPermissions: testSession != nil, allowAPISettings: candidate && installation == nil,
                                allowManualInsertion: candidate && testSession == nil && installation == nil)
        }
        #else
        voice = VoiceModule(directory: support.appendingPathComponent("Voice", isDirectory: true),
                            requireExistingPermissions: testSession != nil, allowAPISettings: candidate && installation == nil,
                            allowManualInsertion: candidate && testSession == nil && installation == nil)
        #endif
        #endif
    }

    public var factories: [String: @MainActor () -> any HostModule] {
        var result: [String: @MainActor () -> any HostModule] = [
            BuiltinCatalog.memo: { [weak self] in NotebookModule { [weak self] in self?.loadedNotebook?.finishBoardUse() } },
            BuiltinCatalog.tasks: { [weak self] in NotebookModule { [weak self] in self?.loadedNotebook?.finishTasksBoardUse() } }
        ]
        if PublicReleasePreset.isR4, let stage = windowPreviews.currentDesktop?.stageEngine {
            result[BuiltinCatalog.desktop] = { stage }
        }
        #if canImport(NearpaneVoice)
        result[BuiltinCatalog.screenshots] = { [tray] in tray }
        result[BuiltinCatalog.voice] = { [voice] in voice }
        #endif
        #if canImport(NearpaneLyricsModule)
        if let lyrics { result[BuiltinCatalog.lyrics] = { lyrics } }
        #endif
        return installation == nil ? result : result.filter { PublicReleasePreset.hostModuleIDs.contains($0.key) }
    }

    public func makeHost(store: any ConfigurationStore, provider: any DesktopObservationProvider = UnavailableDesktopProvider()) -> HostSession {
        makeHost(store: store, provider: provider, cohort: nil)
    }

    func makeHost(store: any ConfigurationStore, provider: any DesktopObservationProvider, cohort: SignedStageProductCohort?) -> HostSession {
        windowPreviews.currentDesktop?.stageEngine.productCohort = cohort
        // Every assembled app uses the current product catalog, including local
        // debug/release packages. Lifecycle samples belong to explicit core-test
        // sessions, never to a different bundle identity's sidebar.
        let host = HostSession(store: store, provider: provider, includeSampleModules: false, coreFactories: factories,
                               publicRelease: installation != nil,
                               independentWorkspace: installation == nil && IndependentStagePolicy.workspaceRequested,
                               moduleMayStart: { [weak installation] id in
                                   if let cohort {
                                       return id == BuiltinCatalog.desktop && (try? cohort.installation.enrolledCohortWorker(cohort.grant)) != nil
                                   }
                                   if let installation { return await installation.permitsStart(id) }
                                   return !PublicReleasePreset.isActive
                               },
                               automaticDesktopRefreshAllowed: { !NativeSidebarNavigation.shared.isDispatching })
        workRect?.connect(to: host)
        if let feed = windowPreviews.currentDesktop {
            workRect?.desktopTiling.connect(feed)
            feed.stageEngine.installation = installation
            feed.stageEngine.boundary = boundary
            if PublicReleasePreset.isR4 {
                boundary?.stageOwnsWindows = { [weak stage = feed.stageEngine] in stage?.blocksWindowDispatch ?? true }
            }
            feed.stageEngine.management = workRect
            workRect?.stageEngine = feed.stageEngine
        }
        #if canImport(NearpaneVoice)
        voice.openingFailed = { [weak host, weak voice] in
            if let voice { host?.registry.reportFailure(BuiltinCatalog.voice, from: voice) }
        }
        #endif
        #if canImport(NearpaneLyricsModule)
        lyrics?.openingFailed = { [weak host, weak lyrics = self.lyrics] in
            if let lyrics { host?.registry.reportFailure(BuiltinCatalog.lyrics, from: lyrics) }
        }
        #endif
        usage = host.usage
        loadedNotebook?.usage = host.usage
        return host
    }

    private var ordinarySurfaceHidden = true
    private var fullscreenInteractionVisible = false

    public func setInteractionHidden(_ hidden: Bool) {
        ordinarySurfaceHidden = hidden
        updateInteractionExposure()
    }

    public func setFullscreenInteractionVisible(_ visible: Bool) {
        guard fullscreenInteractionVisible != visible else { return }
        fullscreenInteractionVisible = visible
        updateInteractionExposure()
    }

    private func updateInteractionExposure() {
        let hidden = ordinarySurfaceHidden && !fullscreenInteractionVisible
        #if canImport(NearpaneLyricsModule)
        lyrics?.setHostHidden(hidden)
        #endif
        #if canImport(NearpaneTray)
        tray.surfaceHidden(hidden)
        #endif
    }

    public private(set) var windowShutdownIssue: String?

    @discardableResult public func prepareStageWindowShutdown() async -> Bool {
        windowShutdownIssue = nil
        // Return staged windows before the ordinary layout owner drains its work.
        if let engine = windowPreviews.currentDesktop?.stageEngine,
           !(await engine.prepareForShutdown()) {
            windowShutdownIssue = "工作组窗口尚未恢复，请在窗口管理中完成恢复后重试。"
            return false
        }
        if let boundary, !(await boundary.finish()) {
            windowShutdownIssue = boundary.recoverySummary ?? boundary.status
            return false
        }
        return true
    }

    public func finishStopping(restoreWindows: Bool = true, retiringServices: Bool = true) async {
        #if canImport(NearpaneLyricsModule)
        await lyrics?.finishStopping()
        #endif
        if retiringServices { retireServicesAfterShutdown() }
        if restoreWindows { await prepareStageWindowShutdown() }
        await workRect?.finish()
        #if canImport(NearpaneVoice)
        await voice.waitForTransition()
        await tray.finishStopping()
        #endif
    }

    /// The Host keeps these bindings until it has committed to quit, so a
    /// refused final save can resume the same runtime without losing services.
    public func retireServicesAfterShutdown() {
        translation?.detach()
        stopWindowContentPreview()
    }
}
