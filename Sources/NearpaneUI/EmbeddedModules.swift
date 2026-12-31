import AppKit
import Foundation
import NearpaneCore
#if canImport(NearpaneVoice)
import NearpaneVoice
import NearpaneTray
import AppKit
#endif

/// The registry owns the saved choice. The boundary worker remains the sole
/// window writer, including when the user returns to basic avoidance.
@MainActor private final class SpaceManagementModule: HostModule {
    let boundary: PublicBoundaryAvoidance
    init(_ boundary: PublicBoundaryAvoidance) { self.boundary = boundary }
    func start() { boundary.setSpaceManagementEnabled(true) }
    func stop() { boundary.setSpaceManagementEnabled(false) }
    func suspend() { stop() }
    func resume() { start() }
    func perform(_ action: ModuleAction) throws { throw RegistryError.unsupportedAction }
    func snapshot() -> ModuleProjection { .init(message: "") }
}

/// Activation is shared by the button board and native menu. Neither can
/// allocate another workspace or change a module's persistent placement.
@MainActor enum WorkbenchEntryAction {
    @discardableResult
    static func activate(_ id: String, host: HostSession, modules: EmbeddedModules?,
                         selection: DualSurfaceSelection, panels: DisplayPanels? = nil) -> Bool {
        if id != DualSurfacePolicy.dot &&
            ModulePresentation.needsRecovery(id, registry: host.registry, installation: modules?.installation) {
            if selection.activeModuleID == id { selection.closeDomain() }
            return false
        }
        NotebookTextEditor.finishSidebarEditing()
        if id != BuiltinCatalog.screenshots {
            if selection.activeModuleID == BuiltinCatalog.screenshots {
                modules?.retireScreenshotBoardPresentation()
            }
            #if canImport(NearpaneTray)
            modules?.tray.endBoardCapture()
            #endif
        }
        if id == BuiltinCatalog.screenshots {
            #if canImport(NearpaneTray)
            if let tray = modules?.tray, tray.builtInCaptureDisabled || tray.captureSettingsUnavailable {
                if selection.activeModuleID == id { modules?.retireScreenshotBoardPresentation() }
                selection.toggle(id)
                panels?.commitMenuSelection()
                return true
            }
            #endif
            selection.selectManually(id)
            // With all entries in the menu, expose the actual tray before
            // asking it to capture. A hidden tray rightly rejects capture.
            panels?.commitMenuSelection()
            #if canImport(NearpaneTray)
            modules?.tray.startBoardCapture()
            #endif
        } else {
            selection.toggle(id)
            panels?.commitMenuSelection()
        }
        return true
    }
}

/// One object per domain, shared by the registry and the surface. Content never enters the Host bus.
@MainActor
public final class EmbeddedModules {
    /// Applied alongside, but independently of, system lock/sleep state.
    public func setPresentationPause(active: Bool, privacy: Bool) {
        boundary?.setUserPaused(active)
        #if canImport(NearpaneVoice)
        tray.setPresentationPause(active: active, privacy: privacy)
        #endif
    }

    let moduleSwitches = ModuleSwitchCoordinator()
    let domainSelection = DualSurfaceSelection()
    public var selectedDomainID: String? { domainSelection.activeModuleID }

    public func statusEntries(host: HostSession, panels: DisplayPanels?) -> [(id: String, title: String, selected: Bool)] {
        let selected = (panels?.menuSelection ?? domainSelection).activeModuleID
        let fullscreen = panels?.presentsFullscreenTools == true
        var entries: [(String, String, Bool)] = []
        for preference in DualSurfacePolicy.enabled(host.registry.preferences, fullscreen: fullscreen)
            where preference.inStatusMenu && DualSurfacePolicy.hasButton(preference.id) {
            let id = preference.id
            guard let module = host.registry.manifests.first(where: { $0.id == id }),
                  !ModulePresentation.needsRecovery(id, registry: host.registry, installation: installation)
            else { continue }
            entries.append((id, ModulePresentation.title(module), selected == id))
        }
        if host.configuration.showsDotShortcut && host.configuration.dotInStatusMenu {
            entries.append((DualSurfacePolicy.dot, "dot", selected == DualSurfacePolicy.dot))
        }
        return entries
    }

    @discardableResult public func activateStatusEntry(_ id: String, host: HostSession, panels: DisplayPanels?) -> Bool {
        guard host.isRunning, !host.configuration.surfaceHidden,
              statusEntries(host: host, panels: panels).contains(where: { $0.id == id }) else { return false }
        return WorkbenchEntryAction.activate(id, host: host, modules: self,
            selection: panels?.menuSelection ?? domainSelection, panels: panels)
    }
    public let installation: OfficialModuleStore?
    public let boundary: PublicBoundaryAvoidance?
    public let permissions = ProductPermissions()
    private let supportDirectory: URL
    let workbenchPasteboard: NSPasteboard
    #if canImport(NearpaneVoice)
    public let voice: VoiceModule
    func retainedVoiceText(page: Int = 0, probe: Bool = false) async throws -> (String, Bool) {
        guard !voice.active else { throw CancellationError() }
        let result = try await VoiceModule.retainedText(in: supportDirectory.appendingPathComponent("Voice"),
                                                        page: page, probe: probe)
        guard !voice.active, !Task.isCancelled else { throw CancellationError() }
        return result
    }
    public let tray: TrayModule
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
    public var hasPendingWriting: Bool { loadedNotebook?.hasUnsavedChanges == true }
    var notebook: SidebarNotebook {
        if let loadedNotebook { return loadedNotebook }
        let value = SidebarNotebook(directory: supportDirectory, migrateOnLoad: false)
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
    /// Disabled history never loads a writer. If the complete document is
    /// unreadable, share the same strict per-collection recovery used for
    /// exporting a healthy note or task group from a damaged checkpoint.
    func retainedWritingHistory(tasks: Bool) async throws -> RetainedWritingReadback {
        do {
            let snapshot = try await retainedNotebookContents()
            try Task.checkCancellation()
            return await Task.detached(priority: .utility) {
                RetainedWritingReadback(contents: snapshot, tasks: tasks)
            }.value
        } catch {
            try Task.checkCancellation()
            if let loadedNotebook {
                return try await retainedLoadedWritingHistory(loadedNotebook, tasks: tasks)
            }
            let directory = supportDirectory
            let readback = await Task.detached(priority: .utility) {
                Result {
                    let isolated = try NotebookExport.isolated(from: directory.appendingPathComponent("sidebar-notebook.json"),
                        journals: ["sidebar-notebook.journal-v1.jsonl", "sidebar-notebook.journal-v2.jsonl"]
                            .map { directory.appendingPathComponent($0) })
                    // If both collections are healthy, a compaction concurrent
                    // with the first cold read may have been the only problem.
                    // Recheck full consistency once before displaying a warning.
                    if let isolated, isolated.notesVerified && isolated.tasksVerified,
                       let snapshot = try? SidebarNotebook.retainedContents(in: directory) {
                        return RetainedWritingReadback(contents: snapshot, tasks: tasks)
                    }
                    return try RetainedWritingReadback(isolated: isolated, tasks: tasks)
                }
            }.value
            try Task.checkCancellation()
            if let loadedNotebook {
                // A different surface may have loaded the same document while
                // the cold read was running. Prefer that actual live state.
                return try await retainedLoadedWritingHistory(loadedNotebook, tasks: tasks)
            }
            return try readback.get()
        }
    }

    private func retainedLoadedWritingHistory(_ notebook: SidebarNotebook, tasks: Bool) async throws -> RetainedWritingReadback {
        if notebook.readable {
            let snapshot = notebook.contents
            return await Task.detached(priority: .utility) {
                RetainedWritingReadback(contents: snapshot, tasks: tasks)
            }.value
        }
        return try RetainedWritingReadback(isolated: notebook.retainedIsolatedWriting, tasks: tasks)
    }

    private weak var translation: SelectionTranslation?
    public func bindSelectionService(_ service: SelectionTranslation, generation: UUID, host: HostSession) {
        translation = service
        service.bind(notebook: notebook, generation: generation, host: host)
    }
    var voiceKeyLive: Bool {
        #if canImport(NearpaneVoice)
        voice.isListening
        #else
        false
        #endif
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
    var trayRowCount: Int {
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
    var trayFeedbackHeight: Double {
        #if canImport(NearpaneTray)
        tray.feedbackHeight
        #else
        0
        #endif
    }
    let windowPreviews: WindowContentPreview
    public func connectIndependentStageObservation() {
        guard IndependentStagePolicy.candidateHasScope else { return }
        workRect?.independentStageSnapshot = { [weak self] in self?.windowPreviews.currentDesktop?.snapshot }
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
        tray.screenCapturePermissionRequired = { [weak self] in self?.permissions.guideScreenshotBoard() }
        tray.attachmentPermissionRequired = { [weak self] in
            self?.permissions.guideScreenshotBoard(forAttachment: true)
        }
        #endif
        permissions.start(presentAutomaticGuidance: presentAutomaticGuidance) { [weak self, weak host] in
            guard let self, let host, host.isRunning else { return [] }
            return permissionRequirements(host: host)
        }
    }

    public func stopPermissionGuidance() { permissions.stop() }

    /// Explicitly leaving the camera board invalidates only its pending
    /// presentation. A previously accepted permission/attachment operation
    /// must still finish and be observed.
    func retireScreenshotBoardPresentation() {
        permissions.retireScreenshotBoardGuidance()
        #if canImport(NearpaneTray)
        tray.retireBoardFeedbackPresentation()
        #endif
    }

    /// Inspect only enabled modules. Never start an optional player to list it.
    public func permissionManagementRequirements(host: HostSession) -> [ProductPermissionRequirement] {
        permissionRequirements(host: host, management: true)
    }

    static func playerAutomationTargets(preferred: String?, management: Bool,
                                        includes: (String) -> Bool) -> [(String, String)] {
        [("com.apple.Music", "Apple Music"), ("com.spotify.client", "Spotify")].filter { bundle, _ in
            (management || preferred == nil || preferred == bundle) && includes(bundle)
        }
    }

    func permissionRequirements(host: HostSession, management: Bool = false) -> [ProductPermissionRequirement] {
        let enabled = Set(host.registry.preferences.filter {
            // Embedded notebook/task boards have no downloadable package.
            // Package integrity is checked once by the real module-start path;
            // permission UI refreshes must not rehash signed payloads on main.
            $0.enabled && (!PublicReleasePreset.moduleIDs.contains($0.id) ||
                (installation?.isInstalled($0.id) ?? true))
        }.map(\.id))
        var requirements: [ProductPermissionRequirement] = []
        let fullscreenEnabled = !management && SystemScreens.geometry().contains {
            host.panelPresentationSettings(on: $0.id).fullscreenTools.enabled
        }
        if boundary?.spaceManagementEnabled == true {
            requirements.append(.init(.accessibility, title: "辅助功能",
                purpose: "让窗口避开侧栏、自动分屏，并识别全屏时的工具栏位置。",
                modules: [BuiltinCatalog.spaceManagement], guidanceTitle: "允许 Nearpane 排列窗口"))
        } else if management || boundary?.enabled == true || fullscreenEnabled {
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
            NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains { !$0.isTerminated }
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
            #if canImport(NearpaneLyricsModule)
            if !management, lyrics?.module.model.settings.requiresPlayerChoice == true { return requirements }
            let preferred = lyrics?.module.model.settings.player?.bundleID
            #else
            let preferred: String? = nil
            #endif
            let players = Self.playerAutomationTargets(preferred: preferred, management: management) { bundle in
                includesTarget(bundle) || (management && NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil)
            }
            for (bundle, title) in players {
                requirements.append(.init(.automation(bundle), title: title + " 自动化",
                    purpose: "读取当前歌曲，并响应你在音乐板上的播放控制。", modules: [BuiltinCatalog.lyrics]))
            }
        }
        return requirements
    }

    /// A healthy notebook needs no extra work or confirmation. A failed automatic
    /// save must succeed before its in-memory draft can be released by the Host.
    @discardableResult public func prepareNotebookShutdown() -> Bool {
        NotebookTextEditor.finishMarkedText()
        // No editor or confirmed export in this process can exist without
        // the shared notebook. A quit is not a request to open, migrate or
        // compact somebody's already persisted, possibly damaged history.
        guard let notebook = loadedNotebook else { return true }
        return notebook.finishSavingSynchronously() && !notebook.exportWriter.isWriting
    }

    @discardableResult public func finishNotebookSaving() async -> Bool {
        NotebookTextEditor.finishMarkedText()
        // Avoid cold-starting the writing store during exit or update. The
        // final synchronous barrier checks loadedNotebook again, so a module
        // opened later still receives the same save protection.
        guard let notebook = loadedNotebook else { return true }
        // A confirmed export can outlive its sheet. Drain it before quit,
        // profile release or update, including edits made during that write.
        repeat {
            await notebook.exportWriter.finish()
            guard await notebook.finishSaving() else { return false }
        } while notebook.exportWriter.isWriting
        return true
    }

    public var voiceSaveIssue: String? {
        #if canImport(NearpaneVoice)
        voice.draftSaveIssue
        #else
        nil
        #endif
    }

    public func finishVoiceDraftSaving() async -> Bool {
        #if canImport(NearpaneVoice)
        return await voice.finishDraftSaving()
        #else
        return true
        #endif
    }

    @MainActor public func updateRelaunchBlock() async -> String? {
        guard await finishNotebookSaving() else {
            return "随手记或待办尚未保存。可先另存文字副本，恢复写入后再继续安装。"
        }
        #if canImport(NearpaneVoice)
        if await tray.updateRequiresTrayToFinish() { return "请等待截图或草稿附加操作结束，再继续安装。" }
        guard await finishVoiceDraftSaving() else { return voiceSaveIssue ?? "语音草稿尚未保存，请恢复写入后再继续安装。" }
        if voice.updateRequiresVoiceToFinish {
            return "请先暂停收音，并等待语音处理或播放结束，再继续安装。"
        }
        #endif
        // A notebook edit or copy can start while the other writers drain.
        // Recheck without yielding between this barrier and the final decision.
        guard prepareNotebookShutdown() else {
            return "随手记或待办仍在保存，或文字副本尚未写完。请稍后重试。"
        }
        // Embedded capture and voice both participate above. Ordinary avoidance
        // has no restoration step. Only experimental window sessions continue.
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
    public init(support: URL, testSession: URL? = nil, candidate: Bool = false, boundDraft: Bool = false,
                installation: OfficialModuleStore? = nil) {
        self.installation = installation
        boundary = installation == nil ? nil : PublicBoundaryAvoidance(support: support)
        self.supportDirectory = support
        workbenchPasteboard = testSession.map { NSPasteboard(name: .init("com.holdsnow.nearpane.acceptance." + $0.lastPathComponent)) } ?? .general
        #if canImport(NearpaneLyricsModule)
        #if DEBUG
        lyrics = HostLyrics(directory: support.appendingPathComponent("Lyrics", isDirectory: true), verificationOnly: testSession != nil,
                            helperDirectory: installation?.resources(for: BuiltinCatalog.lyrics)?.appendingPathComponent("MediaRemote"))
        #else
        lyrics = testSession == nil ? HostLyrics(directory: support.appendingPathComponent("Lyrics", isDirectory: true),
                            helperDirectory: installation?.resources(for: BuiltinCatalog.lyrics)?.appendingPathComponent("MediaRemote")) : nil
        #endif
        #endif
        let supportsWindowManagement = installation == nil && !PublicReleasePreset.isActive
        windowPreviews = WindowContentPreview(readOverview: testSession == nil && supportsWindowManagement ? NativeDesktopProvider.packagedReader(overview: true) : nil,
            stageGroupProfile: supportsWindowManagement ? support : nil, permitsGalleryWindow: { _ in testSession == nil && supportsWindowManagement })
        self.candidate = candidate
        workRect = candidate && supportsWindowManagement ? CandidateWorkRect(support: support.deletingLastPathComponent()) : nil
        #if canImport(NearpaneVoice)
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
                                allowManualInsertion: testSession == nil)
        }
        #else
        voice = VoiceModule(directory: support.appendingPathComponent("Voice", isDirectory: true),
                            requireExistingPermissions: testSession != nil, allowAPISettings: candidate && installation == nil,
                            allowManualInsertion: testSession == nil)
        #endif
        #endif
    }

    public var factories: [String: @MainActor () -> any HostModule] {
        var result: [String: @MainActor () -> any HostModule] = [
            BuiltinCatalog.memo: { NotebookModule() },
            BuiltinCatalog.tasks: { NotebookModule() }
        ]
        if let boundary {
            result[BuiltinCatalog.spaceManagement] = { SpaceManagementModule(boundary) }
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
        // Every assembled app uses the current product catalog, including local
        // debug/release packages. Lifecycle samples belong to explicit core-test
        // sessions, never to a different bundle identity's sidebar.
        let host = HostSession(store: store, provider: provider, includeSampleModules: false, coreFactories: factories,
                               publicRelease: installation != nil,
                               moduleMayStart: { [weak installation] id in
                                   if let installation { return await installation.permitsStart(id) }
                                   return !PublicReleasePreset.isActive
                               },
                               automaticDesktopRefreshAllowed: { !NativeSidebarNavigation.shared.isDispatching })
        workRect?.connect(to: host)
        if let feed = windowPreviews.currentDesktop {
            workRect?.desktopTiling.connect(feed)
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
        boundary?.stopForExit()
        guard let engine = windowPreviews.currentDesktop?.stageEngine else { return true }
        let restored = await engine.prepareForShutdown()
        if !restored { windowShutdownIssue = "工作组窗口尚未恢复，请在窗口管理中完成恢复后重试。" }
        return restored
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
