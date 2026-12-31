import Foundation
import Observation

public enum DesktopObservationPause: Hashable { case screensAsleep, inactiveSession }

@Observable @MainActor
public final class HostSession {
    public private(set) var workspaceMode = WorkspaceModeCoordinator()
    public private(set) var workspaceIssue: WorkspaceFailure?
    @ObservationIgnored private var workspaceGestures = WorkspaceGestureRouter()
    @ObservationIgnored public var presentationChanged: (() -> Void)?
    @ObservationIgnored public var glassPreviewChanged: ((String?) -> Void)?
    private var glassPreview: PanelGlassSettings?
    private var notebookHeightPreviews: [String: Double] = [:]

    public func panelPresentationSettings(on display: String) -> DisplaySettings {
        var settings = (configuration.displays[display] ?? .init()).applyingWorkbenchVisualPolicy()
        if isPublicRelease && configurationProtected { settings.fullscreenTools.enabled = false }
        settings.glass = glassPreview ?? savedGlass(on: display)
        if let height = notebookHeightPreviews[display] { settings.notebookHeight = height }
        return settings
    }

    /// Only the panel presenter observes these drafts. WorkRect and the profile store
    /// always resolve from the committed configuration.
    public func previewGlass(_ value: PanelGlassSettings?) {
        guard value?.valid != false, glassPreview != value else { return }
        glassPreview = value
        glassPreviewChanged?(nil)
    }

    public func savedGlass(on display: String) -> PanelGlassSettings {
        if let global = configuration.paneAppearance.glass { return global }
        let legacy = configuration.displays[display] ?? configuration.preferredDisplayID.flatMap { configuration.displays[$0] }
        return legacy?.applyingWorkbenchVisualPolicy().glass ?? .init()
    }

    /// A pointer preview is never written to the profile. Only the release commits.
    public func previewNotebookHeight(_ height: Double?, on display: String) {
        guard height.map(DisplaySettings.notebookHeightRange.contains) != false,
              notebookHeightPreviews[display] != height else { return }
        notebookHeightPreviews[display] = height
    }
    /// Latest display-local fullscreen finding for Settings. No window identity or contents are persisted.
    public private(set) var fullscreenStatus: [String: String] = [:]
    public func reportFullscreen(_ message: String?, on display: String) {
        guard fullscreenStatus[display] != message else { return }
        fullscreenStatus[display] = message
    }
    public let diagnostics: Diagnostics
    public let bus: SnapshotBus
    public let registry: ModuleRegistry
    public let permissions: MockPermissionBroker
    public let router: InteractionRouter
    public private(set) var configuration = HostConfiguration()
    // A new session starts with its own revision. The status menu and Settings
    // share this counter so an acceptance cleanup can recognize its own hide.
    @ObservationIgnored public private(set) var surfaceVisibilityRevision = DispatchTime.now().uptimeNanoseconds
    /// Presenter output for display-local Settings previews. This does not change saved settings.
    public private(set) var panelContents: [String: PanelContent] = [:]
    public private(set) var isRunning = false
    public private(set) var configurationProtected = false
    public private(set) var configurationSaveFailed = false
    public private(set) var dotDisablePending = false
    @ObservationIgnored private var dotStopRevision: UInt64 = 0
    public private(set) var providerFailed = false
    public private(set) var lastAction: ActionResult?
    @ObservationIgnored private let store: any ConfigurationStore
    @ObservationIgnored private var configurationSave: Task<Bool, Never>?
    @ObservationIgnored private var configurationSaveRevision: UInt64 = 0
    @ObservationIgnored private var pendingModulePreferences: [ModulePreference]?
    @ObservationIgnored private var modulePreferencesSaveFailed = false
    @ObservationIgnored private let provider: any DesktopObservationProvider
    @ObservationIgnored private let automaticDesktopRefreshAllowed: @MainActor () -> Bool
    public let isPublicRelease: Bool
    @ObservationIgnored private var refreshGeneration: UInt64 = 0
    @ObservationIgnored private var desktopTask: Task<Void, Never>?
    @ObservationIgnored private var desktopSettlingDeadline: TimeInterval = 0
    @ObservationIgnored private var desktopSettlingReadsRemaining = 0
    @ObservationIgnored private var desktopPauses = Set<DesktopObservationPause>()

    public init(store: any ConfigurationStore, provider: (any DesktopObservationProvider)? = nil,
                includeSampleModules: Bool = true,
                coreFactories: [String: @MainActor () -> any HostModule] = [:],
                publicRelease: Bool = false,
                moduleMayStart: @escaping @MainActor (String) async -> Bool = { _ in true },
                automaticDesktopRefreshAllowed: @escaping @MainActor () -> Bool = { true }) {
        let diagnostics = Diagnostics()
        let bus = SnapshotBus(diagnostics: diagnostics)
        let registry = ModuleRegistry(bus: bus, diagnostics: diagnostics,
            defaultEnabled: publicRelease ? PublicReleasePreset.initiallyEnabled : nil,
            mayStart: { id in
                // Embedded tools have no separately downloadable package.
                if publicRelease && PublicReleasePreset.hostModuleIDs.contains(id) && !PublicReleasePreset.moduleIDs.contains(id) { return true }
                return await moduleMayStart(id)
            })
        let permissions = MockPermissionBroker()
        self.diagnostics = diagnostics; self.bus = bus; self.registry = registry; self.permissions = permissions
        self.router = InteractionRouter(registry: registry, permissions: permissions, bus: bus, diagnostics: diagnostics)
        self.store = store
        self.provider = provider ?? MockDesktopObservationProvider()
        self.automaticDesktopRefreshAllowed = automaticDesktopRefreshAllowed
        self.isPublicRelease = publicRelease
        permissions.onRevocation = { [weak registry, weak diagnostics] key in
            registry?.permissionRevoked(key.moduleID)
            diagnostics?.record(.permissionChanged, moduleID: key.moduleID)
        }
        let catalog = includeSampleModules ? BuiltinCatalog.manifests : BuiltinCatalog.productManifests
        // Stable gives quick writing the first enabled slot on a clean profile.
        // ModuleRegistry.restore keeps a saved profile's entire relative order.
        let manifests = publicRelease ? PublicReleasePreset.hostModuleOrder.compactMap { id in
            catalog.first { $0.id == id }
        } : catalog
        for manifest in manifests {
            // Automatic layout belongs to the Stable host's boundary worker.
            // Never install a sample or a second window writer in a Spaces session.
            guard manifest.id != BuiltinCatalog.spaceManagement ||
                (publicRelease && coreFactories[manifest.id] != nil) else { continue }
            // The optional lyrics module is never represented by synthetic content.
            guard manifest.id != BuiltinCatalog.lyrics || coreFactories[manifest.id] != nil else { continue }
            if publicRelease && manifest.id == BuiltinCatalog.voice && coreFactories[manifest.id] == nil { continue }
            // Static catalog registration failures are programmer errors caught by the catalog tests.
            do {
                try registry.register(manifest) {
                    if let factory = coreFactories[manifest.id] { return factory() }
                    if manifest.id == BuiltinCatalog.clock { return LocalClockModule() }
                    return SampleModule(message: manifest.kind == .core ? "Domain adapter not connected." : "Synthetic module content. No account or data source is connected.")
                }
            } catch { diagnostics.record(.moduleFailed, moduleID: manifest.id) }
        }
    }

    public func start() async {
        guard !isRunning else { return }
        refreshGeneration += 1
        let starting = refreshGeneration
        _ = await finishConfigurationSaving()
        guard starting == refreshGeneration, !Task.isCancelled else { return }
        do {
            let loaded = try await store.load()
            guard starting == refreshGeneration, !Task.isCancelled else { return }
            configuration = loaded
            configuration.displays = configuration.displays.mapValues { $0.applyingWorkbenchVisualPolicy() }
            clockNeedsAttention = store.clockNeedsAttention
            configurationProtected = isPublicRelease && store.activeConfigurationMissing
        } catch {
            guard starting == refreshGeneration, !Task.isCancelled else { return }
            configuration = HostConfiguration()
            clockNeedsAttention = false
            configurationProtected = true
        }
        if configurationProtected {
            if isPublicRelease {
                // A read failure is not first launch. An empty preference list
                // would opt this existing profile back into the install preset.
                configuration.modules = registry.manifests.map { ModulePreference(id: $0.id, enabled: false) }
                configuration.candidateTrayConnected = false
                configuration.showsMenuBarIcon = false
                configuration.overviewShortcut = .off
                configuration.showsWindowThumbnails = false
            }
            diagnostics.record(.configurationReadFailed)
        }
        if dotDisablePending { configuration.showsDotShortcut = false }
        pendingModulePreferences = nil
        modulePreferencesSaveFailed = false
        let storedModules = configuration.modules
        configuration.modules = QuickNotesModuleMigration.merge(storedModules)
        registry.restore(configuration.modules)
        let normalized = Dictionary(uniqueKeysWithValues: registry.preferences.map { ($0.id, $0) })
        configuration.modules = configuration.modules.map { normalized[$0.id] ?? $0 }
        // Record a new profile once. Restarting after the user deletes a preinstalled
        // module must not replay its initial enabled preset.
        if isPublicRelease && storedModules.isEmpty { configuration.modules = registry.preferences }
        lastAction = nil
        configurationSaveFailed = false
        // Commit only the migration, not a new installation preset over old preferences.
        // A rejected write remains visible and leaves the original file recoverable.
        if configuration.modules != storedModules { await saveStartupConfiguration() }
        guard starting == refreshGeneration, !Task.isCancelled else { return }
        await registry.startEnabled()
        guard starting == refreshGeneration else { return }
        guard !Task.isCancelled else { registry.stopAll(); return }
        isRunning = true
        providerFailed = false
        if let mock = provider as? MockDesktopObservationProvider { mock.fixture = configuration.fixture }
        diagnostics.record(.hostStarted)
        if provider is any LiveDesktopObservationProvider { restartDesktopUpdates() }
        else { await refreshDesktop() }
    }

    public func stop() {
        refreshGeneration += 1
        guard isRunning else { registry.stopAll(); return }
        isRunning = false
        desktopSettlingDeadline = 0
        desktopSettlingReadsRemaining = 0
        panelContents = [:]
        glassPreview = nil
        fullscreenStatus.removeAll()
        cancelWorkspaceGesture()
        desktopTask?.cancel()
        (provider as? any LiveDesktopObservationProvider)?.discardVisitedSpaces()
        desktopPauses.removeAll()
        registry.stopAll()
        permissions.resetSession()
        bus.endSession()
        diagnostics.record(.hostStopped)
    }

    @discardableResult
    public func handle(_ action: HostAction, userInitiated: Bool = true) async -> ActionResult {
        guard isRunning else { return .rejected(.hostStopped) }
        if configurationProtected, userInitiated {
            // Do not apply a preference to the runtime if we cannot even
            // admit a write. Enqueuing such a preference would leave every
            // subsequent normal quit retrying a deliberately read-only store.
            switch action {
            case .setEnabled(_, false) where isPublicRelease:
                let result = await router.route(action, userInitiated: true)
                if result == .accepted {
                    configuration.modules = registry.preferences
                    presentationChanged?()
                }
                lastAction = result
                return result
            case .setEnabled, .setInStatusMenu, .move:
                lastAction = .rejected(.configurationWriteFailed)
                return .rejected(.configurationWriteFailed)
            default: break
            }
        }
        var result = await router.route(action, userInitiated: userInitiated)
        guard isRunning else { return .rejected(.hostStopped) }
        if result == .accepted {
            switch action {
            case .setEnabled(let id, _):
                if id == BuiltinCatalog.desktop || (provider is any LiveDesktopObservationProvider && BuiltinCatalog.sidebarTools.contains(id)) {
                    refreshGeneration += 1
                    desktopTask?.cancel()
                    bus.resetDesktopSession()
                    (provider as? any LiveDesktopObservationProvider)?.discardVisitedSpaces()
                    restartDesktopUpdates()
                }
                if await persistModulePreferences() { if isRunning { presentationChanged?() } }
                else { result = .rejected(.configurationWriteFailed) }
            case .setInStatusMenu, .move:
                if await persistModulePreferences() { if isRunning { presentationChanged?() } }
                else { result = .rejected(.configurationWriteFailed) }
            default: break
            }
        }
        lastAction = result
        return result
    }

    @discardableResult public func setDotInStatusMenu(_ inMenu: Bool) async -> Bool {
        await persistSettings(change: { $0.dotInStatusMenu = inMenu })
    }

    @discardableResult public func restoreDefaultModuleOrder() async -> Bool {
        guard isRunning, !configurationProtected else { return false }
        registry.restoreDefaultOrder()
        let saved = await persistModulePreferences()
        if saved, isRunning { presentationChanged?() }
        return saved
    }

    @discardableResult public func moveModule(_ id: String, before target: String?) async -> Bool {
        guard isRunning, !configurationProtected else { return false }
        do {
            try registry.move(id, before: target)
            let saved = await persistModulePreferences()
            if saved, isRunning { presentationChanged?() }
            return saved
        } catch { return false }
    }

    @discardableResult public func setDisplaySettings(_ value: DisplaySettings, id: String) async -> Bool {
        await updateDisplaySettings(id: id) { $0 = value }
    }

    /// Controls submit their field edit, not a whole display snapshot captured
    /// before another control's asynchronous save has completed.
    @discardableResult public func updateDisplaySettings(id: String,
        _ change: @escaping @MainActor (inout DisplaySettings) -> Void) async -> Bool {
        await persistSettings(updatePresentation: false, change: { next in
            var settings = next.displays[id] ?? .init()
            change(&settings)
            next.displays[id] = settings.applyingWorkbenchVisualPolicy()
        }, committed: { [weak self] previous, next in
            guard self?.isRunning == true else { return }
            let old = (previous.displays[id] ?? .init()).applyingWorkbenchVisualPolicy()
            let value = (next.displays[id] ?? .init()).applyingWorkbenchVisualPolicy()
            guard old != value else { return }
            var withoutGlassChange = value
            withoutGlassChange.glass = old.glass
            if withoutGlassChange == old { self?.glassPreviewChanged?(id) }
            else { self?.presentationChanged?() }
        })
    }

    public private(set) var clockNeedsAttention = false
    public func setClockTimeZone(_ id: String?) async {
        guard id.map(TimeZone.knownTimeZoneIdentifiers.contains) ?? true else { return }
        if await persistSettings(updatePresentation: false, clockOnly: true, change: { $0.clockTimeZoneID = id }) {
            clockNeedsAttention = false
        }
    }
    public func updatePanelContents(_ contents: [String: PanelContent]) {
        if panelContents != contents { panelContents = contents }
    }
    public func setCandidateTrayConnected(_ connected: Bool) async {
        await persistSettings(change: { $0.candidateTrayConnected = connected })
    }
    public func updatePaneAppearance(_ change: @escaping @MainActor (inout PaneAppearance) -> Void) async {
        await persistSettings(updatePresentation: false, change: { change(&$0.paneAppearance) },
            committed: { [weak self] before, after in
                if before.paneAppearance.glass != after.paneAppearance.glass {
                    self?.glassPreviewChanged?(nil)
                }
            })
    }

    public func setAccent(_ accent: ProductAccent) async {
        await persistSettings(updatePresentation: false, change: { $0.accent = accent })
    }
    public private(set) var unsavedWorkspacePreferences: WorkspacePreferences?
    public var workspacePreferencesDraft: WorkspacePreferences { unsavedWorkspacePreferences ?? configuration.workspaces }

    @discardableResult public func setWorkspacePreferences(_ value: WorkspacePreferences) async -> Bool {
        await updateWorkspacePreferences { $0 = value }
    }

    @discardableResult public func updateWorkspacePreferences(
        _ change: @escaping @MainActor (inout WorkspacePreferences) -> Void) async -> Bool {
        await persistSettings(change: { [self] next in
            var preferences = unsavedWorkspacePreferences ?? next.workspaces
            change(&preferences)
            unsavedWorkspacePreferences = preferences
            next.workspaces = preferences
        }, committed: { [weak self] _, _ in self?.unsavedWorkspacePreferences = nil })
    }

    /// The tail orders user edits before their snapshot is formed. A second
    /// control therefore observes the first successful write, and a failed write
    /// cannot publish a configuration that never reached disk.
    @discardableResult private func persistSettings(updatePresentation: Bool = true, clockOnly: Bool = false,
        change: @escaping @MainActor (inout HostConfiguration) -> Void,
        committed: @escaping @MainActor (HostConfiguration, HostConfiguration) -> Void = { _, _ in }) async -> Bool {
        // A standalone clock edit cannot replace the missing main document.
        guard isRunning, !configurationProtected || (clockOnly && store.activeConfigurationMissing) else { return false }
        let previous = configurationSave
        configurationSaveRevision += 1
        let revision = configurationSaveRevision
        let task = Task { @MainActor [self] in
            _ = await previous?.value
            let old = configuration
            var next = old
            change(&next)
            // Module actions update their runtime immediately. Keep their exact
            // unsaved preference snapshot until a complete configuration write
            // includes it; an unrelated successful edit must not resurrect the
            // previous on/off state at the next launch.
            let modulesToSave = clockOnly ? nil : pendingModulePreferences
            if let modulesToSave {
                let remembered = isPublicRelease ? next.modules.map(\.id) : BuiltinCatalog.manifests.map(\.id)
                let inactive = Set(remembered).subtracting(registry.manifests.map(\.id))
                var current = modulesToSave.makeIterator()
                next.modules = next.modules.compactMap { inactive.contains($0.id) ? $0 : current.next() } + Array(current)
            }
            let stopAtSnapshot = dotStopRevision
            if next == old, !(clockOnly && clockNeedsAttention), clockOnly || !dotDisablePending {
                if let modulesToSave, pendingModulePreferences == modulesToSave {
                    pendingModulePreferences = nil
                    if modulePreferencesSaveFailed { configurationSaveFailed = false }
                    modulePreferencesSaveFailed = false
                }
                committed(old, next)
                return true
            }
            do {
                let valid = try next.validated()
                if clockOnly { try await store.saveClock(valid) } else { try await store.save(valid) }
                // An older save may finish after a stop. Never publish its enabled
                // bit, and never let a clock-only sidecar settle the main file.
                var effective = valid
                if !clockOnly && stopAtSnapshot == dotStopRevision { dotDisablePending = false }
                if dotDisablePending { effective.showsDotShortcut = false }
                configuration = effective
                if let modulesToSave, pendingModulePreferences == modulesToSave {
                    pendingModulePreferences = nil
                    modulePreferencesSaveFailed = false
                }
                // A clock sidecar write never saved pending module preferences.
                configurationSaveFailed = modulePreferencesSaveFailed || dotDisablePending
                committed(old, effective)
                if updatePresentation, isRunning { presentationChanged?() }
                return true
            } catch {
                if modulesToSave != nil { modulePreferencesSaveFailed = true }
                configurationSaveFailed = true
                diagnostics.record(.configurationWriteFailed)
                return false
            }
        }
        configurationSave = task
        let saved = await task.value
        if revision == configurationSaveRevision { configurationSave = nil }
        return saved
    }

    /// Normal termination and profile replacement wait without blocking AppKit.
    @discardableResult public func finishConfigurationSaving(retryFailed: Bool = false) async -> Bool {
        while let task = configurationSave {
            let revision = configurationSaveRevision
            _ = await task.value
            if revision == configurationSaveRevision { configurationSave = nil }
        }
        // A rejected setting never became live. Only retained edits need a
        // write before quit, even if the UI still shows a previous failure.
        let needsRetry = pendingModulePreferences != nil || unsavedWorkspacePreferences != nil
        guard retryFailed, needsRetry else { return !needsRetry }
        // Retry once through the same ordered writer. Form the snapshot when
        // that writer reaches us, including retained runtime module choices and
        // the latest workspace draft; never replace them with an older snapshot.
        guard await persistSettings(updatePresentation: false, change: { [self] next in
            if let draft = unsavedWorkspacePreferences { next.workspaces = draft }
        }, committed: { [weak self] _, saved in
            if self?.unsavedWorkspacePreferences == saved.workspaces { self?.unsavedWorkspacePreferences = nil }
        }) else { return false }
        return await finishConfigurationSaving()
    }

    /// Retire settings/module producers in the same turn that observes their
    /// writer empty. No later UI edit can enqueue a setting between the final
    /// save and stop; stop() itself does not write configuration.
    @discardableResult public func stopAfterSavingConfiguration(shouldStop: @MainActor () -> Bool = { true }) async -> Bool {
        repeat {
            guard await finishConfigurationSaving(retryFailed: true) else { return false }
        } while configurationSave != nil
        guard pendingModulePreferences == nil, unsavedWorkspacePreferences == nil,
              shouldStop() else { return false }
        stop()
        return true
    }

    public func workspaceSnapshot(primary: String?, now: Date, uptime: Double) -> WorkspaceSnapshot? {
        guard isRunning, !configuration.surfaceHidden, !providerFailed, desktopPauses.isEmpty,
              let snapshot = bus.desktop, workspaceMode.mode == .native else { return nil }
        return NativeSpacesProvider().projection(snapshot, preferredDisplay: primary, settings: configuration.displays,
                                                 edge:configuration.edge,date:now,uptime:uptime,preferences:configuration.workspaces)
    }
    public func pressWorkspace(_ row: WorkspaceID, window: ManagedWindowID?, x: Double, y: Double, snapshot: WorkspaceSnapshot) {
        workspaceIssue = nil
        workspaceGestures.down(row: row, window: window, x: x, y: y, snapshot: snapshot)
    }
    public func dragWorkspace(x: Double, y: Double) { workspaceGestures.moved(x: x, y: y) }
    public func cancelWorkspaceGesture() { workspaceGestures.cancel(); workspaceIssue = nil }
    public func releaseWorkspace(on row: WorkspaceID?, x: Double, y: Double, primary: String?, now: Date, uptime: Double) {
        guard let current = workspaceSnapshot(primary: primary, now: now, uptime: uptime) else {
            cancelWorkspaceGesture(); workspaceIssue = .stale; return
        }
        do {
            _ = try workspaceGestures.release(on: row, x: x, y: y, current: current, uptime: uptime,
                                              native: NativeSpacesProvider(), virtual: VirtualWorkspacesProvider())
            invalidateDesktop()
        } catch { workspaceIssue = error as? WorkspaceFailure ?? .unavailable }
    }

    @discardableResult public func setPlacement(edge: SurfaceEdge, displayID: String?) async -> Bool {
        // The placement caller refreshes the existing panels after success.
        // A failed save must leave their effective placement and the controls unchanged.
        return await persistSettings(updatePresentation: false, change: { $0.edge = edge; $0.preferredDisplayID = displayID })
    }

    @discardableResult public func setShowsDotShortcut(_ visible: Bool) async -> Bool {
        guard isRunning else { return false }
        if !visible, !configurationProtected || isPublicRelease {
            guard configuration.showsDotShortcut || dotDisablePending || configurationSave != nil else { return true }
            dotStopRevision &+= 1
            dotDisablePending = true
            configuration.showsDotShortcut = false
            presentationChanged?()
        }
        let revision = dotStopRevision
        let saved = await persistSettings(change: { [self] next in
            next.showsDotShortcut = visible && dotStopRevision == revision
        })
        return saved && configuration.showsDotShortcut == visible
    }

    @discardableResult public func setShowsMenuBarIcon(_ visible: Bool) async -> Bool {
        await persistSettings(updatePresentation: false, change: { $0.showsMenuBarIcon = visible })
    }

    public func setSurfaceHidden(_ hidden: Bool) async {
        await persistSettings(updatePresentation: false, change: { $0.surfaceHidden = hidden }, committed: { [self] old, next in
            guard old.surfaceHidden != next.surfaceHidden else { return }
            cancelWorkspaceGesture()
            surfaceVisibilityRevision += 1
            if next.surfaceHidden { (provider as? any LiveDesktopObservationProvider)?.discardVisitedSpaces() }
            if provider is any LiveDesktopObservationProvider { invalidateDesktop() }
        })
    }

    /// Persist the user's sidebar minimization without withdrawing the panel or
    /// suspending any module/session. The controller renders this as the 44 pt rail.
    @discardableResult public func setSurfaceMinimized(_ minimized: Bool) async -> Bool {
        await persistSettings(change: { $0.surfaceMinimized = minimized })
    }

    @discardableResult public func toggleSurfaceMinimized() async -> Bool {
        await persistSettings(change: { $0.surfaceMinimized.toggle() })
    }

    @discardableResult public func setOverviewShortcut(_ choice: OverviewShortcutChoice) async -> Bool {
        await persistSettings(updatePresentation: false, change: { $0.overviewShortcut = choice })
    }

    public func selectFixture(_ fixture: DesktopFixture) async {
        guard isRunning else { return }
        guard await persistSettings(updatePresentation: false, change: { $0.fixture = fixture }) else { return }
        guard let mock = provider as? MockDesktopObservationProvider else { return }
        mock.fixture = fixture
        await refreshDesktop()
    }

    @discardableResult public func setWindowThumbnails(_ enabled: Bool) async -> Bool {
        await persistSettings(updatePresentation: false, change: { $0.showsWindowThumbnails = enabled })
    }

    public func setExperimentalSpaceObservation(_ enabled: Bool) async {
        await persistSettings(updatePresentation: false, change: { $0.experimentalSpaceObservation = enabled }, committed: { [self] old, next in
            guard old.experimentalSpaceObservation != next.experimentalSpaceObservation else { return }
            if !next.experimentalSpaceObservation { (provider as? any LiveDesktopObservationProvider)?.discardVisitedSpaces() }
            invalidateDesktop()
        })
    }

    /// Discard the prior topology before starting another read. No desktop actions are routed.
    public func invalidateDesktop(settling: Bool = false) {
        guard isRunning, provider is any LiveDesktopObservationProvider else { return }
        // A native Space notification can precede stable CG/AX geometry. Keep
        // the immediate read, then a bounded settling burst instead of making
        // its first transient result wait for the normal five-second poll.
        if settling {
            desktopSettlingDeadline = ProcessInfo.processInfo.systemUptime + 4
            desktopSettlingReadsRemaining = 3
        }
        refreshGeneration += 1
        desktopTask?.cancel()
        bus.resetDesktopSession()
        cancelWorkspaceGesture()
        presentationChanged?()
        restartDesktopUpdates()
    }

    /// Ordinary focus/window events don't invalidate the display or erase the last desktop.
    public func refreshAfterWindowChange() {
        guard isRunning, provider is any LiveDesktopObservationProvider else { return }
        cancelWorkspaceGesture()
        restartDesktopUpdates()
    }

    public func setDesktopPause(_ reason: DesktopObservationPause, paused: Bool) {
        // Session notifications may arrive before the profile finishes opening.
        guard provider is any LiveDesktopObservationProvider else { return }
        let changed = paused ? desktopPauses.insert(reason).inserted : desktopPauses.remove(reason) != nil
        if changed {
            if paused { (provider as? any LiveDesktopObservationProvider)?.discardVisitedSpaces() }
            invalidateDesktop()
        }
    }

    public func waitForDesktopStop() async {
        if !isRunning { await desktopTask?.value }
    }

    /// Fullscreen presentation is a Host concern even when Spaces is not installed.
    /// This is read-only observation; only an enabled Spaces module may request its private inventory.
    private var needsDesktopObservation: Bool {
        registry.preferences.contains { preference in
            preference.enabled && (preference.id == BuiltinCatalog.desktop ||
                (provider is any LiveDesktopObservationProvider && BuiltinCatalog.sidebarTools.contains(preference.id)))
        }
    }

    private func restartDesktopUpdates() {
        let previous = desktopTask
        previous?.cancel()
        let live = provider is any LiveDesktopObservationProvider
        guard isRunning, desktopPauses.isEmpty, !live || !configuration.surfaceHidden,
              needsDesktopObservation else {
            desktopSettlingDeadline = 0
            desktopSettlingReadsRemaining = 0
            return
        }
        desktopTask = Task { [weak self] in
            await previous?.value
            while !Task.isCancelled {
                // Display-only polling yields to window dispatch. Keep the last
                // sample and its original expiry; explicit reads and lifecycle
                // invalidation retain their existing behavior.
                while live && self?.automaticDesktopRefreshAllowed() == false {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                await self?.refreshDesktop()
                guard !Task.isCancelled, live, let interval = self?.desktopRefreshInterval() else { return }
                do { try await Task.sleep(for: interval) } catch { return }
            }
        }
    }

    private func desktopRefreshInterval() -> Duration {
        guard desktopSettlingReadsRemaining > 0,
              ProcessInfo.processInfo.systemUptime < desktopSettlingDeadline else {
            desktopSettlingReadsRemaining = 0
            desktopSettlingDeadline = 0
            return .seconds(5)
        }
        desktopSettlingReadsRemaining -= 1
        return .milliseconds(250)
    }

    public func refreshDesktop() async {
        guard isRunning, provider.capabilities.observation != .unsupported,
              needsDesktopObservation else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        do {
            let snapshot: DesktopSnapshot
            if let live = provider as? any LiveDesktopObservationProvider {
                guard !configuration.surfaceHidden, desktopPauses.isEmpty else { return }
                let spacesEnabled = registry.preferences.contains { $0.id == BuiltinCatalog.desktop && $0.enabled }
                snapshot = try await live.snapshot(experimentalSpaces: !isPublicRelease && spacesEnabled && configuration.experimentalSpaceObservation)
            } else { snapshot = try await provider.snapshot() }
            guard isRunning, generation == refreshGeneration else { return }
            providerFailed = !bus.acceptDesktop(snapshot)
            if providerFailed && provider is any LiveDesktopObservationProvider { bus.resetDesktopSession() }
            presentationChanged?()
        } catch is CancellationError {
            // Cancellation is lifecycle control, not evidence of an empty desktop.
        } catch {
            guard isRunning, generation == refreshGeneration else { return }
            providerFailed = true
            if provider is any LiveDesktopObservationProvider { bus.resetDesktopSession() }
            diagnostics.record(.providerFailed)
            presentationChanged?()
        }
    }

    private func saveStartupConfiguration() async {
        guard !configurationProtected else { return }
        do { try await store.save(configuration); configurationSaveFailed = false }
        catch { configurationSaveFailed = true; diagnostics.record(.configurationWriteFailed) }
    }

    /// Runtime changes precede the asynchronous write. A protected profile can
    /// even stop a module for this session without changing its saved settings.
    public func hasSavedModuleState(_ id: String, enabled: Bool) -> Bool {
        guard isRunning, !configurationProtected, !configurationSaveFailed,
              pendingModulePreferences == nil, registry.states[id] != .enabling else { return false }
        return registry.preferences.first { $0.id == id }?.enabled == enabled
            && configuration.modules.first { $0.id == id }?.enabled == enabled
    }

    private func persistModulePreferences() async -> Bool {
        pendingModulePreferences = registry.preferences
        return await persistSettings(updatePresentation: false, change: { _ in })
    }
}
