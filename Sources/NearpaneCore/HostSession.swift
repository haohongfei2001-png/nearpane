import Foundation
import Observation

public enum DesktopObservationPause: Hashable { case screensAsleep, inactiveSession }

@Observable @MainActor
public final class HostSession {
    public private(set) var workspaceMode = WorkspaceModeCoordinator()
    public private(set) var workspaceIssue: WorkspaceFailure?
    @ObservationIgnored private var workspaceGestures = WorkspaceGestureRouter()
    @ObservationIgnored public var presentationChanged: (() -> Void)?
    @ObservationIgnored public var glassPreviewChanged: ((String) -> Void)?
    private var glassPreviews: [String: PanelGlassSettings] = [:]

    public func panelPresentationSettings(on display: String) -> DisplaySettings {
        var settings = (configuration.displays[display] ?? .init()).applyingWorkbenchVisualPolicy()
        if let preview = glassPreviews[display] { settings.glass = preview }
        return settings
    }

    /// Only the panel presenter observes these drafts. WorkRect and the profile store
    /// always resolve from the committed configuration.
    public func previewGlass(_ value: PanelGlassSettings?, on display: String) {
        guard value?.valid != false, glassPreviews[display] != value else { return }
        glassPreviews[display] = value
        glassPreviewChanged?(display)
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
    public private(set) var providerFailed = false
    public private(set) var lastAction: ActionResult?
    @ObservationIgnored private let store: any ConfigurationStore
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
                moduleMayStart: @escaping @MainActor (String) -> Bool = { _ in true },
                automaticDesktopRefreshAllowed: @escaping @MainActor () -> Bool = { true }) {
        let diagnostics = Diagnostics()
        let bus = SnapshotBus(diagnostics: diagnostics)
        let registry = ModuleRegistry(bus: bus, diagnostics: diagnostics,
            defaultEnabled: publicRelease ? PublicReleasePreset.initiallyEnabled : nil,
            mayStart: { id in
                // The notebook is embedded in the Host and never passes through
                // the downloadable-module installation/signature gate.
                (publicRelease && [BuiltinCatalog.memo, BuiltinCatalog.files, BuiltinCatalog.tasks].contains(id)) || moduleMayStart(id)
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
        for manifest in includeSampleModules ? BuiltinCatalog.manifests : BuiltinCatalog.productManifests {
            guard !publicRelease || PublicReleasePreset.hostModuleIDs.contains(manifest.id) else { continue }
            // The optional lyrics module is never represented by synthetic content.
            guard manifest.id != BuiltinCatalog.lyrics || coreFactories[manifest.id] != nil else { continue }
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
        do {
            configuration = try store.load()
            configuration.displays = configuration.displays.mapValues { $0.applyingWorkbenchVisualPolicy() }
            clockNeedsAttention = store.clockNeedsAttention
            configurationProtected = false
        } catch {
            configuration = HostConfiguration()
            configurationProtected = true
            diagnostics.record(.configurationReadFailed)
        }
        let storedModules = configuration.modules
        configuration.modules = QuickNotesModuleMigration.merge(storedModules)
        registry.restore(configuration.modules)
        // Record a new profile once. Restarting after the user deletes a preinstalled
        // module must not replay its initial enabled preset.
        if isPublicRelease && storedModules.isEmpty { configuration.modules = registry.preferences }
        lastAction = nil
        configurationSaveFailed = false
        // Commit only the migration, not a new installation preset over old preferences.
        // A rejected write remains visible and leaves the original file recoverable.
        if configuration.modules != storedModules { save() }
        registry.startEnabled()
        isRunning = true
        providerFailed = false
        if let mock = provider as? MockDesktopObservationProvider { mock.fixture = configuration.fixture }
        diagnostics.record(.hostStarted)
        if provider is any LiveDesktopObservationProvider { restartDesktopUpdates() }
        else { await refreshDesktop() }
    }

    public func stop() {
        guard isRunning else { return }
        isRunning = false
        desktopSettlingDeadline = 0
        desktopSettlingReadsRemaining = 0
        panelContents = [:]
        glassPreviews.removeAll()
        fullscreenStatus.removeAll()
        cancelWorkspaceGesture()
        refreshGeneration += 1
        desktopTask?.cancel()
        (provider as? any LiveDesktopObservationProvider)?.discardVisitedSpaces()
        desktopPauses.removeAll()
        registry.stopAll()
        permissions.resetSession()
        bus.endSession()
        diagnostics.record(.hostStopped)
    }

    @discardableResult
    public func handle(_ action: HostAction, userInitiated: Bool = true) -> ActionResult {
        guard isRunning else { return .rejected(.hostStopped) }
        let result = router.route(action, userInitiated: userInitiated)
        lastAction = result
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
                persistModulePreferences()
                presentationChanged?()
            case .setPinned, .move:
                persistModulePreferences()
                presentationChanged?()
            default: break
            }
        }
        return result
    }

    @discardableResult public func moveModule(_ id: String, before target: String?) -> Bool {
        guard isRunning, !configurationProtected else { return false }
        do {
            try registry.move(id, before: target)
            persistModulePreferences()
            presentationChanged?()
            return !configurationSaveFailed
        } catch { return false }
    }

    public func setDisplaySettings(_ value: DisplaySettings, id: String) {
        let value = value.applyingWorkbenchVisualPolicy()
        guard configuration.displays[id] != value else { return }
        let previous = (configuration.displays[id] ?? .init()).applyingWorkbenchVisualPolicy()
        var withoutGlassChange = value
        withoutGlassChange.glass = previous.glass
        let glassOnly = withoutGlassChange == previous
        var next = configuration
        next.displays[id] = value
        // A material change needs only the existing display-local presenter.
        // Geometry, fullscreen policy and module changes still take the normal
        // presentation path, and neither callback runs before durable success.
        if persistSettings(next, updatePresentation: !glassOnly), glassOnly {
            glassPreviewChanged?(id)
        }
    }

    public private(set) var clockNeedsAttention = false
    public func setClockTimeZone(_ id: String?) {
        guard (clockNeedsAttention || configuration.clockTimeZoneID != id), id.map(TimeZone.knownTimeZoneIdentifiers.contains) ?? true else { return }
        var next = configuration
        next.clockTimeZoneID = id
        if persistSettings(next, updatePresentation: false, clockOnly: true) { clockNeedsAttention = false }
    }
    public func updatePanelContents(_ contents: [String: PanelContent]) {
        if panelContents != contents { panelContents = contents }
    }
    public func setCandidateTrayConnected(_ connected: Bool) {
        var next = configuration
        next.candidateTrayConnected = connected
        persistSettings(next)
    }
    public func setAccent(_ accent: ProductAccent) {
        guard configuration.accent != accent else { return }
        var next = configuration
        next.accent = accent
        persistSettings(next, updatePresentation: false)
    }
    public private(set) var unsavedWorkspacePreferences: WorkspacePreferences?
    public var workspacePreferencesDraft: WorkspacePreferences { unsavedWorkspacePreferences ?? configuration.workspaces }

    @discardableResult public func setWorkspacePreferences(_ value: WorkspacePreferences) -> Bool {
        var next = configuration; next.workspaces = value
        let saved = persistSettings(next)
        unsavedWorkspacePreferences = saved ? nil : value
        return saved
    }
    @discardableResult private func persistSettings(_ next: HostConfiguration, updatePresentation: Bool = true,
                                                    clockOnly: Bool = false) -> Bool {
        guard isRunning, !configurationProtected else { return false }
        do {
            let valid = try next.validated()
            if clockOnly { try store.saveClock(valid) } else { try store.save(valid) }
            configuration = next
            configurationSaveFailed = false
            if updatePresentation { presentationChanged?() }
            return true
        } catch {
            configurationSaveFailed = true
            diagnostics.record(.configurationWriteFailed)
            return false
        }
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

    @discardableResult public func setPlacement(edge: SurfaceEdge, displayID: String?) -> Bool {
        guard configuration.edge != edge || configuration.preferredDisplayID != displayID else { return true }
        var next = configuration
        next.edge = edge
        next.preferredDisplayID = displayID
        // The placement caller refreshes the existing panels after success.
        // A failed save must leave their effective placement and the controls unchanged.
        return persistSettings(next, updatePresentation: false)
    }

    @discardableResult public func setShowsMenuBarIcon(_ visible: Bool) -> Bool {
        guard configuration.showsMenuBarIcon != visible else { return true }
        var next = configuration
        next.showsMenuBarIcon = visible
        return persistSettings(next, updatePresentation: false)
    }

    public func setSurfaceHidden(_ hidden: Bool) {
        guard isRunning, configuration.surfaceHidden != hidden else { return }
        cancelWorkspaceGesture()
        configuration.surfaceHidden = hidden
        surfaceVisibilityRevision += 1
        if hidden { (provider as? any LiveDesktopObservationProvider)?.discardVisitedSpaces() }
        if provider is any LiveDesktopObservationProvider { invalidateDesktop() }
        save()
    }

    /// Persist the user's sidebar minimization without withdrawing the panel or
    /// suspending any module/session. The controller renders this as the 44 pt rail.
    @discardableResult public func setSurfaceMinimized(_ minimized: Bool) -> Bool {
        guard configuration.surfaceMinimized != minimized else { return true }
        var next = configuration
        next.surfaceMinimized = minimized
        return persistSettings(next)
    }

    @discardableResult public func setOverviewShortcut(_ choice: OverviewShortcutChoice) -> Bool {
        var next = configuration
        next.overviewShortcut = choice
        return persistSettings(next, updatePresentation: false)
    }

    public func selectFixture(_ fixture: DesktopFixture) async {
        guard isRunning else { return }
        configuration.fixture = fixture
        save()
        guard let mock = provider as? MockDesktopObservationProvider else { return }
        mock.fixture = fixture
        await refreshDesktop()
    }

    public func setWindowThumbnails(_ enabled: Bool) {
        guard isRunning, configuration.showsWindowThumbnails != enabled else { return }
        configuration.showsWindowThumbnails = enabled
        save()
    }

    public func setExperimentalSpaceObservation(_ enabled: Bool) {
        guard isRunning, configuration.experimentalSpaceObservation != enabled else { return }
        if !enabled { (provider as? any LiveDesktopObservationProvider)?.discardVisitedSpaces() }
        configuration.experimentalSpaceObservation = enabled
        save()
        invalidateDesktop()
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

    private func save() {
        guard !configurationProtected else { return }
        do { try store.save(configuration); configurationSaveFailed = false }
        catch { configurationSaveFailed = true; diagnostics.record(.configurationWriteFailed) }
    }

    private func persistModulePreferences() {
        // Keep retired sample settings in their old slots for an Alpha rollback.
        // Those IDs have no factory or action route in the ordinary candidate.
        let remembered = isPublicRelease ? configuration.modules.map(\.id) : BuiltinCatalog.manifests.map(\.id)
        let inactive = Set(remembered).subtracting(registry.manifests.map(\.id))
        var current = registry.preferences.makeIterator()
        configuration.modules = configuration.modules.compactMap { inactive.contains($0.id) ? $0 : current.next() } + Array(current)
        save()
    }
}
