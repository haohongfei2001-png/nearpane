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
    public let installation: OfficialModuleStore?
    public let boundary: PublicBoundaryAvoidance?
    public let permissions = ProductPermissions()
    private let supportDirectory: URL
    #if canImport(NearpaneVoice)
    public let voice: VoiceModule
    public let tray: TrayModule
    public let fileTray: FileTrayModule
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
    private var openedNotebook: SidebarNotebook?
    var notebook: SidebarNotebook {
        if let openedNotebook { return openedNotebook }
        let notebook = SidebarNotebook(directory: supportDirectory, migrateOnLoad: false)
        openedNotebook = notebook
        return notebook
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
        state.fileHasContent = fileTray.sidebarHasContent
        state.fileInUse = fileTray.sidebarInUse
        #endif
        if let notebook = openedNotebook {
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
    var fileRows: Int {
        #if canImport(NearpaneTray)
        fileTray.rowCount
        #else
        0
        #endif
    }
    var fileFeedbackHeight: Double {
        #if canImport(NearpaneTray)
        fileTray.feedbackHeight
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
        tray.attachmentPermissionRequired = { [weak self] in self?.permissions.guide(moduleID: BuiltinCatalog.screenshots) }
        fileTray.attachmentPermissionRequired = { [weak self] in self?.permissions.guide(moduleID: BuiltinCatalog.files) }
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

    func guidePermissionsForInstalledModule(_ id: String, host: HostSession) {
        permissions.guide(moduleID: id, preparing: permissionRequirements(host: host, preparing: id))
    }

    private func permissionRequirements(host: HostSession, preparing moduleID: String? = nil,
                                        management: Bool = false) -> [ProductPermissionRequirement] {
        var enabled = Set(host.registry.preferences.filter {
            // Embedded file/notebook/task boards have no downloadable package.
            // Package integrity is checked once by the real module-start path;
            // permission UI refreshes must not rehash signed payloads on main.
            ($0.enabled || management) && (!PublicReleasePreset.moduleIDs.contains($0.id) ||
                (installation?.isInstalled($0.id) ?? true))
        }.map(\.id))
        if let moduleID, installation?.isInstalled(moduleID) == true { enabled.insert(moduleID) }
        var requirements: [ProductPermissionRequirement] = []
        let fullscreenEnabled = !management && SystemScreens.geometry().contains {
            (host.configuration.displays[$0.id] ?? DisplaySettings()).fullscreenTools.enabled
        }
        if management || boundary?.enabled == true || fullscreenEnabled {
            requirements.append(.init(.accessibility, title: "辅助功能",
                purpose: "为侧栏避让普通窗口，并识别全屏时的工具栏位置。"))
        }
        if enabled.contains(BuiltinCatalog.screenshots) {
            requirements.append(.init(.screenCapture, title: "屏幕录制",
                purpose: "使用窗口、区域和全屏截图；不会自动录制或上传。", modules: [BuiltinCatalog.screenshots]))
        }
        // Both independent boards use the Host's click-to-attach transport.
        // Neither plain file dragging nor local intake needs browser access.
        func includesTarget(_ bundle: String) -> Bool {
            if NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains(where: { !$0.isTerminated }) {
                return true
            }
            // A closed, installed target has an honest "应用未运行" state. Do
            // not launch it or probe Apple Events just to render this page.
            return management && NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil
        }
        let attachmentModules = enabled.intersection([BuiltinCatalog.screenshots, BuiltinCatalog.files])
        if !attachmentModules.isEmpty {
            for (bundle, title) in [("com.google.Chrome", "Chrome"), ("com.microsoft.edgemac", "Microsoft Edge")]
            where includesTarget(bundle) {
                requirements.append(.init(.automation(bundle), title: title + " 自动化",
                    purpose: "将你点击的截图或文件附加到浏览器草稿；不会发送消息。", modules: attachmentModules))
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
        guard let notebook = openedNotebook else { return true }
        NotebookTextEditor.finishMarkedText()
        return notebook.finishSavingSynchronously()
    }

    @discardableResult public func finishNotebookSaving() async -> Bool {
        NotebookTextEditor.finishMarkedText()
        return await notebook.finishSaving()
    }

    @MainActor public func updateRelaunchBlock() async -> String? {
        guard await finishNotebookSaving() else {
            return "随手记还有未保存的内容。请在仓库中重试保存后，再继续安装。"
        }
        #if canImport(NearpaneVoice)
        if fileTray.isBusy { return "请等待文件保存或附加操作结束，再继续安装。" }
        if await tray.updateRequiresTrayToFinish() { return "请等待截图或草稿附加操作结束，再继续安装。" }
        if voice.updateRequiresVoiceToFinish { return "请先暂停收音，并等待语音处理或播放结束，再继续安装。" }
        #endif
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
        fileTray = FileTrayModule(existingRoot: testSession == nil
            ? support.deletingLastPathComponent().appendingPathComponent("Riftlet/files", isDirectory: true)
            : support.appendingPathComponent("Tray Files", isDirectory: true), productAttachments: candidate && testSession == nil)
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
            BuiltinCatalog.memo: { [weak self] in NotebookModule { [weak self] in self?.openedNotebook?.finishBoardUse() } },
            BuiltinCatalog.tasks: { [weak self] in NotebookModule { [weak self] in self?.openedNotebook?.finishTasksBoardUse() } }
        ]
        if PublicReleasePreset.isR4, let stage = windowPreviews.currentDesktop?.stageEngine {
            result[BuiltinCatalog.desktop] = { stage }
        }
        #if canImport(NearpaneVoice)
        result[BuiltinCatalog.screenshots] = { [tray] in tray }
        result[BuiltinCatalog.files] = { [fileTray] in fileTray }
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
        // Playback may arrive while Host startup is still awaiting another
        // module. Wire the event here so no mounted SwiftUI observer is required.
        lyrics?.presentationBegan = { [weak self, weak host] in
            guard let self, let host else { return }
            let available = DualSurfacePolicy.enabled(host.registry.preferences)
            guard available.contains(where: { $0.id == BuiltinCatalog.lyrics }) else { return }
            let favorites = Set(DualSurfacePolicy.favorites(available).map(\.id))
            self.domainSelection.presentAutomatically(BuiltinCatalog.lyrics, favoriteIDs: favorites)
        }
        #endif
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

    @discardableResult public func prepareStageWindowShutdown() async -> Bool {
        if let engine = windowPreviews.currentDesktop?.stageEngine, !(await engine.prepareForShutdown()) { return false }
        return await boundary?.finish() ?? true
    }

    public func finishStopping() async {
        #if canImport(NearpaneLyricsModule)
        await lyrics?.finishStopping()
        #endif
        translation?.detach()
        await prepareStageWindowShutdown()
        await workRect?.finish()
        stopWindowContentPreview()
        #if canImport(NearpaneVoice)
        await voice.waitForTransition()
        await tray.finishStopping()
        await fileTray.finishStopping()
        #endif
    }
}
