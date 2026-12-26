import AppKit
import ApplicationServices
import Carbon
import Foundation
import NearpaneCore
import Observation

/// Permission snapshots explain the current OS state. They are never an extra
/// product opt-in or a prerequisite for installing/starting an unrelated module.
public enum ProductPermission: Hashable, Sendable {
    case accessibility, screenCapture
    case automation(String)

    var settingsPane: String {
        switch self {
        case .accessibility: "Privacy_Accessibility"
        case .screenCapture: "Privacy_ScreenCapture"
        case .automation: "Privacy_Automation"
        }
    }
}

public enum ProductPermissionState: Equatable, Sendable {
    case granted, notGranted, notRequested, denied, unavailable, targetNotRunning

    var needsAuthorization: Bool {
        switch self {
        case .notGranted, .notRequested, .denied: true
        case .granted, .unavailable, .targetNotRunning: false
        }
    }

    public var label: String {
        switch self {
        case .granted: "已授权"
        case .notGranted: "尚未授权"
        case .notRequested: "尚未授权"
        case .denied: "系统未允许"
        case .unavailable: "暂时无法读取状态"
        case .targetNotRunning: "应用未运行"
        }
    }
}

public struct ProductPermissionRequirement: Identifiable, Equatable, Sendable {
    public let id: ProductPermission
    public let title: String
    public let purpose: String
    public let modules: Set<String>
    let guidanceTitle: String?

    public init(_ id: ProductPermission, title: String, purpose: String, modules: Set<String> = [],
                guidanceTitle: String? = nil) {
        self.id = id; self.title = title; self.purpose = purpose; self.modules = modules
        self.guidanceTitle = guidanceTitle
    }

    /// Browser access belongs to an attachment click, not local intake,
    /// dragging, taking a screenshot or opening the workbench.
    var isAttachmentPermission: Bool {
        guard case .automation = id else { return false }
        return modules.contains(BuiltinCatalog.screenshots)
    }
}

/// Keep a short, explicit authorization handoff separate from the user's
/// visibility preference. System Settings owns its own permission interface.
struct PermissionSettingsHandoff {
    enum Focus: Equatable { case settings, regularApplication, transient }
    private enum Phase { case idle, awaitingSettings(until: TimeInterval), settings }
    private var phase: Phase = .idle

    var yieldsSidebar: Bool {
        if case .settings = phase { return true }
        return false
    }

    mutating func begin(at now: TimeInterval, focus: Focus) {
        // Another explicit permission request can finish its async state read
        // while Settings is authenticating the previous one. A system sheet
        // is not a return to the desktop and must not raise our panel over it.
        if yieldsSidebar, focus == .transient { return }
        phase = focus == .settings ? .settings : .awaitingSettings(until: now + 120)
    }

    mutating func observe(_ focus: Focus, at now: TimeInterval) {
        switch phase {
        case .idle:
            break
        case .awaitingSettings(let deadline):
            if now >= deadline { phase = .idle }
            else if focus == .settings { phase = .settings }
        case .settings:
            // Authentication can temporarily present a system agent. Don't
            // raise the sidebar over that transition; restore on an ordinary
            // application activation, including a return to Nearpane.
            if focus == .regularApplication { phase = .idle }
        }
    }

    mutating func clear() { phase = .idle }
}

@Observable @MainActor
public final class ProductPermissions {
    public private(set) var requirements: [ProductPermissionRequirement] = []
    public private(set) var states: [ProductPermission: ProductPermissionState] = [:]
    public private(set) var requesting = Set<ProductPermission>()
    public private(set) var applicationOpeningIssues: [ProductPermission: String] = [:]
    private var failedSettingsOpens: [ProductPermission: ProductPermissionState] = [:]
    public private(set) var isGuidancePresented = false
    @ObservationIgnored public var changed: ((Set<ProductPermission>) -> Void)?
    @ObservationIgnored public var openGuidance: (() -> Void)?
    @ObservationIgnored var settingsHandoffChanged: ((Bool) -> Void)?
    @ObservationIgnored private var settingsHandoff = PermissionSettingsHandoff()
    var yieldsSidebarToSettings: Bool { settingsHandoff.yieldsSidebar }

    private static func permissionFocus() -> PermissionSettingsHandoff.Focus {
        guard let app = NSWorkspace.shared.frontmostApplication else { return .transient }
        if app.bundleIdentifier == "com.apple.systempreferences" { return .settings }
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier || app.activationPolicy == .regular {
            return .regularApplication
        }
        return .transient
    }

    private func updateSettingsHandoff(_ update: (inout PermissionSettingsHandoff) -> Void) {
        let before = settingsHandoff.yieldsSidebar
        update(&settingsHandoff)
        if before != settingsHandoff.yieldsSidebar {
            settingsHandoffChanged?(settingsHandoff.yieldsSidebar)
        }
    }

    private func beginSettingsHandoff() {
        let now = ProcessInfo.processInfo.systemUptime, focus = Self.permissionFocus()
        updateSettingsHandoff { $0.begin(at: now, focus: focus) }
    }

    /// Folder access and login approval own their status outside the permission
    /// list. Share only the sidebar handoff. Sample focus after a synchronous
    /// open in case Settings is already in front. A failed launch must neither
    /// arm a later unrelated visit nor undo an earlier permission handoff.
    @discardableResult
    func openRelatedSystemSettings(_ open: () -> Bool) -> Bool {
        let session = lifecycle
        guard open() else { return false }
        if source != nil, lifecycle == session, !settingsHandoff.yieldsSidebar {
            beginSettingsHandoff()
        }
        return true
    }

    func observeSettingsHandoff(_ focus: PermissionSettingsHandoff.Focus) {
        let now = ProcessInfo.processInfo.systemUptime
        updateSettingsHandoff { $0.observe(focus, at: now) }
    }

    @ObservationIgnored private let read: @MainActor (ProductPermission) async -> ProductPermissionState
    @ObservationIgnored private let requestAccess: @MainActor (ProductPermission) async -> Void
    @ObservationIgnored private let openSettings: @MainActor (ProductPermission) -> Bool
    @ObservationIgnored private let isApplicationInstalled: @MainActor (String) -> Bool
    @ObservationIgnored private let launchApplication: @MainActor (String) async -> Bool
    @ObservationIgnored private let initialGuideWasShown: () -> Bool
    @ObservationIgnored private let markInitialGuideShown: () -> Void
    @ObservationIgnored private var source: (() -> [ProductPermissionRequirement])?
    @ObservationIgnored private var managementSource: (() -> [ProductPermissionRequirement])?
    @ObservationIgnored private var managementRequirements: [ProductPermissionRequirement]?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var followup: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var guidanceGeneration: UInt64 = 0
    @ObservationIgnored private var screenshotBoardIntent = UUID()
    @ObservationIgnored private var lifecycle = UUID()
    private var requested = Set<ProductPermission>()
    private var guidanceKeys = Set<ProductPermission>()
    private var installationRequirements: [ProductPermissionRequirement] = []
    private var authorizationRequirements: [ProductPermission: ProductPermissionRequirement] = [:]
    private var runtimeRequirementIDs = Set<ProductPermission>()
    private var initialGuidancePending = false

    public convenience init() {
        let key = "nearpane.initial-permission-guide.v1"
        self.init(read: Self.systemState, request: Self.requestSystemAccess, openResult: Self.systemSettings,
            initialGuideWasShown: { UserDefaults.standard.bool(forKey: key) },
            markInitialGuideShown: { UserDefaults.standard.set(true, forKey: key) })
    }

    init(read: @escaping @MainActor (ProductPermission) async -> ProductPermissionState,
         request: @escaping @MainActor (ProductPermission) async -> Void,
         openResult: @escaping @MainActor (ProductPermission) -> Bool,
         initialGuideWasShown: @escaping () -> Bool = { true },
         markInitialGuideShown: @escaping () -> Void = {},
         isApplicationInstalled: @escaping @MainActor (String) -> Bool = {
             NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
         },
         launchApplication: @escaping @MainActor (String) async -> Bool = ProductPermissions.launchTargetApplication) {
        self.read = read; requestAccess = request; openSettings = openResult
        self.initialGuideWasShown = initialGuideWasShown; self.markInitialGuideShown = markInitialGuideShown
        self.isApplicationInstalled = isApplicationInstalled; self.launchApplication = launchApplication
    }

    // Older injected/native-fixture callbacks represent a successful launch
    // without touching the OS. Keep that existing seam while the production
    // path and failure regressions use the actual open result.
    convenience init(read: @escaping @MainActor (ProductPermission) async -> ProductPermissionState,
         request: @escaping @MainActor (ProductPermission) async -> Void,
         open: @escaping @MainActor (ProductPermission) -> Void,
         initialGuideWasShown: @escaping () -> Bool = { true },
         markInitialGuideShown: @escaping () -> Void = {},
         isApplicationInstalled: @escaping @MainActor (String) -> Bool = {
             NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
         },
         launchApplication: @escaping @MainActor (String) async -> Bool = ProductPermissions.launchTargetApplication) {
        self.init(read: read, request: request, openResult: { permission in open(permission); return true },
                  initialGuideWasShown: initialGuideWasShown, markInitialGuideShown: markInitialGuideShown,
                  isApplicationInstalled: isApplicationInstalled, launchApplication: launchApplication)
    }

    public func state(for permission: ProductPermission) -> ProductPermissionState {
        states[permission] ?? .unavailable
    }

    public func authorizationActionTitle(for permission: ProductPermission) -> String {
        shouldOpenSettings(permission, state: state(for: permission)) ? "打开系统设置" : "允许…"
    }

    private func shouldOpenSettings(_ permission: ProductPermission, state: ProductPermissionState) -> Bool {
        // Automation has an explicit "never asked" state. A target that quit
        // before macOS could present the prompt has not declined it.
        if case .automation = permission, state == .notRequested { return false }
        return state == .denied || requested.contains(permission)
    }

    func needsSettingsCheck(_ permission: ProductPermission) -> Bool {
        permission == .screenCapture && requested.contains(permission) && state(for: permission) == .notGranted
    }

    func openingIssue(for permission: ProductPermission) -> String? {
        if failedSettingsOpens[permission] != nil { return "未能打开系统设置，请重试。" }
        return applicationOpeningIssues[permission]
    }

    public func canOpenTargetApplication(for permission: ProductPermission) -> Bool {
        guard state(for: permission) == .targetNotRunning, case .automation(let bundle) = permission else { return false }
        return isApplicationInstalled(bundle)
    }

    /// Opening a stopped target is an explicit recovery action, not a grant or
    /// a request to execute the pending browser/player operation.
    public func openTargetApplication(for permission: ProductPermission) async {
        guard source != nil, case .automation(let bundle) = permission,
              canOpenTargetApplication(for: permission), !requesting.contains(permission),
              let requirement = actionableRequirement(permission) else { return }
        let currentLifecycle = lifecycle
        requesting.insert(permission)
        applicationOpeningIssues[permission] = nil
        defer { if lifecycle == currentLifecycle { requesting.remove(permission) } }
        let opened = await launchApplication(bundle)
        guard lifecycle == currentLifecycle else { return }
        if !opened { applicationOpeningIssues[permission] = "暂时无法打开" + requirement.title + "，请重试。" }
        await refresh()
    }

    public var guidanceRequirements: [ProductPermissionRequirement] {
        requirements.filter { guidanceKeys.contains($0.id) && state(for: $0.id) != .granted }
    }

    public func start(presentAutomaticGuidance: Bool = true,
                      requirements: @escaping () -> [ProductPermissionRequirement]) {
        guard source == nil else { return }
        lifecycle = UUID()
        initialGuidancePending = presentAutomaticGuidance && !initialGuideWasShown()
        source = requirements
        let appCenter = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name) in [(appCenter, NSApplication.didBecomeActiveNotification),
                               (appCenter, NSApplication.didChangeScreenParametersNotification),
                               (workspace, NSWorkspace.didActivateApplicationNotification),
                               (workspace, NSWorkspace.didLaunchApplicationNotification),
                               (workspace, NSWorkspace.didTerminateApplicationNotification)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.observeSettingsHandoff(Self.permissionFocus())
                    self?.scheduleRefresh()
                }
            }
            observers.append((center, token))
        }
        scheduleRefresh()
    }

    /// The sole permission page can read installed, stopped capabilities without
    /// starting them or turning those rows into an automatic permission guide.
    /// The Host clears this source when that page or its window is withdrawn.
    public func setManagementRequirements(_ requirements: (() -> [ProductPermissionRequirement])?) {
        let next = requirements?()
        managementSource = requirements
        // Both the retained window and its page report exposure. Replacing an
        // equivalent source must not restart an in-flight OS query or redraw
        // the permission form a second time.
        guard managementRequirements != next else { return }
        managementRequirements = next
        // The first-run page itself presents these rows. Preserve its pending
        // receipt until an actual snapshot lands, without opening an overlay.
        // Leaving before that read completes still cancels the receipt.
        guidanceGeneration &+= 1
        if requirements == nil { initialGuidancePending = false }
        clearGuidance()
        scheduleRefresh()
    }

    public func stop() {
        generation &+= 1
        lifecycle = UUID()
        source = nil
        updateSettingsHandoff { $0.clear() }
        managementSource = nil
        managementRequirements = nil
        refreshTask?.cancel(); refreshTask = nil
        followup?.cancel(); followup = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        dismissGuidance()
        requirements.removeAll(); states.removeAll()
        requested.removeAll(); requesting.removeAll(); authorizationRequirements.removeAll()
        applicationOpeningIssues.removeAll()
        failedSettingsOpens.removeAll()
        runtimeRequirementIDs.removeAll()
    }

    /// The module is already installed/enabled when this is called. Its missing
    /// runtime permission cannot roll back that choice or stop other modules.
    public func guide(moduleID: String, preparing additional: [ProductPermissionRequirement] = [],
                      forAttachment: Bool = false) {
        installationRequirements = additional.filter { $0.modules.contains(moduleID) }
        let currentLifecycle = lifecycle
        let currentGuidance = guidanceGeneration
        Task { @MainActor [weak self] in
            guard let self, source != nil, lifecycle == currentLifecycle, guidanceGeneration == currentGuidance else { return }
            await refresh()
            guard lifecycle == currentLifecycle, guidanceGeneration == currentGuidance else { return }
            presentMissing(in: requirements.filter {
                $0.modules.contains(moduleID) && $0.isAttachmentPermission == forAttachment
            }.map(\.id))
        }
    }

    public func guide(_ permission: ProductPermission) {
        let currentLifecycle = lifecycle
        let currentGuidance = guidanceGeneration
        Task { @MainActor [weak self] in
            guard let self, source != nil, lifecycle == currentLifecycle, guidanceGeneration == currentGuidance else { return }
            await refresh()
            guard lifecycle == currentLifecycle, guidanceGeneration == currentGuidance else { return }
            presentMissing(in: [permission])
        }
    }

    /// A physical screenshot/attachment board action owns only its pending
    /// guide. Switching tools before a suspended TCC read returns must not
    /// reopen the main window. A new camera press gets a fresh intent; an
    /// authorization already presented or handed to macOS is not cancelled.
    func guideScreenshotBoard(forAttachment: Bool = false) {
        let intent = UUID()
        screenshotBoardIntent = intent
        let currentLifecycle = lifecycle, currentGuidance = guidanceGeneration
        Task { @MainActor [weak self] in
            guard let self, source != nil, lifecycle == currentLifecycle,
                  guidanceGeneration == currentGuidance, screenshotBoardIntent == intent else { return }
            await refresh()
            guard lifecycle == currentLifecycle, guidanceGeneration == currentGuidance,
                  screenshotBoardIntent == intent else { return }
            presentMissing(in: requirements.filter {
                $0.modules.contains(BuiltinCatalog.screenshots) &&
                    $0.isAttachmentPermission == forAttachment &&
                    (forAttachment || $0.id == .screenCapture)
            }.map(\.id))
        }
    }

    /// Only pending screenshot-board presentation is retired. The durable
    /// live permission snapshot, other guides and an explicit native handoff
    /// retain their existing lifetime.
    func retireScreenshotBoardGuidance() { screenshotBoardIntent = UUID() }

    public func dismissGuidance() {
        guidanceGeneration &+= 1
        initialGuidancePending = false
        clearGuidance()
    }

    private func clearGuidance() {
        isGuidancePresented = false
        guidanceKeys.removeAll()
        installationRequirements.removeAll()
    }

    private func presentMissing(in keys: [ProductPermission]) {
        guard source != nil else { return }
        let missing = Set(keys.filter { runtimeRequirementIDs.contains($0) && state(for: $0).needsAuthorization })
        guard !missing.isEmpty else { return }
        // The permanent page already shows these live rows. It must never be
        // covered by another list when a module/target appears while it is open.
        guard managementSource == nil else { return }
        if isGuidancePresented && missing.isSubset(of: guidanceKeys) { return }
        guidanceKeys.formUnion(missing)
        isGuidancePresented = true
        openGuidance?()
    }

    public func scheduleRefresh() {
        guard source != nil else { return }
        // A module/target change can arrive while the OS read is suspended.
        // Do not present that old requirement before the coalesced fresh read.
        generation &+= 1
        refreshAgain = true
        guard refreshTask == nil else { return }
        let currentLifecycle = lifecycle
        refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if lifecycle == currentLifecycle { refreshTask = nil } }
            while refreshAgain && lifecycle == currentLifecycle && !Task.isCancelled {
                refreshAgain = false
                await readSnapshot()
            }
        }
    }

    public func refresh() async {
        scheduleRefresh()
        await refreshTask?.value
    }

    private func readSnapshot() async {
        guard let source else { return }
        let current = generation
        let currentGuidance = guidanceGeneration
        let runtime = source() + installationRequirements
        let runtimeIDs = Set(runtime.map(\.id))
        // Deduplicate real grants required by more than one capability,
        // retaining every consumer without introducing another consent.
        var next: [ProductPermissionRequirement] = []
        let management = managementSource?()
        managementRequirements = management
        for item in runtime + (management ?? []) + Array(authorizationRequirements.values) {
            if let index = next.firstIndex(where: { $0.id == item.id }) {
                let previous = next[index]
                next[index] = .init(previous.id, title: previous.title, purpose: previous.purpose,
                                    modules: previous.modules.union(item.modules), guidanceTitle: previous.guidanceTitle)
            } else { next.append(item) }
        }
        var snapshot: [ProductPermission: ProductPermissionState] = [:]
        for item in next {
            guard sourceIsCurrent(current), !Task.isCancelled else { return }
            snapshot[item.id] = await read(item.id)
        }
        guard sourceIsCurrent(current), !Task.isCancelled else { return }
        let previous = states
        runtimeRequirementIDs = runtimeIDs
        guidanceKeys.formIntersection(runtimeIDs)
        if requirements != next { requirements = next }
        if states != snapshot { states = snapshot }
        let openingIssues = applicationOpeningIssues.filter { snapshot[$0.key] == .targetNotRunning }
        if applicationOpeningIssues != openingIssues { applicationOpeningIssues = openingIssues }
        // A failed handoff belongs to the action the user can still retry.
        // A grant, removal or change of action retires it, a passive reread does not.
        let failures = failedSettingsOpens.filter { snapshot[$0.key] == $0.value }
        if failedSettingsOpens != failures { failedSettingsOpens = failures }
        requested.formIntersection(Set(snapshot.keys))
        requested.subtract(Set(snapshot.filter { $0.value == .granted }.map(\.key)))
        authorizationRequirements = authorizationRequirements.filter { requested.contains($0.key) }
        let changes = Set(snapshot.keys.filter { previous[$0] != nil && previous[$0] != snapshot[$0] })
        if !changes.isEmpty { changed?(changes) }
        if isGuidancePresented && guidanceRequirements.isEmpty { clearGuidance() }
        // State/readback remains valid after the user closes its UI. Only the
        // obsolete presentation request is cancelled, including startup reads.
        guard guidanceGeneration == currentGuidance else { return }
        // Persist onboarding only after a real snapshot has been accepted.
        // Activation and module-install notifications may arrive during the read.
        if initialGuidancePending {
            initialGuidancePending = false
            markInitialGuideShown()
            presentMissing(in: runtime.filter { !$0.isAttachmentPermission }.map(\.id))
        }
        // Launching or switching to a browser is not a request to attach a
        // screenshot. These notifications only refresh its permission state.
        // First-run setup and explicit capability/attachment actions own guides.
    }

    private func sourceIsCurrent(_ current: UInt64) -> Bool { source != nil && generation == current }

    private func actionableRequirement(_ permission: ProductPermission) -> ProductPermissionRequirement? {
        guard let source else { return nil }
        return (source() + installationRequirements + (managementSource?() ?? [])).first { $0.id == permission }
    }

    // Bind the tap to the page that displayed it before yielding the main actor.
    @discardableResult
    func beginAuthorization(_ permission: ProductPermission) -> Task<Void, Never> {
        let page = guidanceGeneration
        return Task { @MainActor [weak self] in
            guard let self, page == guidanceGeneration else { return }
            await authorize(permission)
        }
    }

    public func authorize(_ permission: ProductPermission) async {
        guard source != nil, !Task.isCancelled, requirements.contains(where: { $0.id == permission }),
              !requesting.contains(permission) else { return }
        let currentLifecycle = lifecycle
        requesting.insert(permission)
        defer { if lifecycle == currentLifecycle { requesting.remove(permission) } }
        let page = guidanceGeneration
        // Never trust a button drawn before the user granted permission in
        // System Settings or in another module's original native prompt.
        let live = await read(permission)
        // A still-enabled module can keep the permission actionable even after
        // “Later” or a close/reopen. Retire only requests not handed to macOS yet.
        guard !Task.isCancelled, lifecycle == currentLifecycle, page == guidanceGeneration,
              let requirement = actionableRequirement(permission) else { return }
        guard live.needsAuthorization else { await refresh(); return }
        let useSettings = shouldOpenSettings(permission, state: live)
        if useSettings {
            // The actual open result owns the pending handoff. If the system
            // refuses the URL, never hide our sidebar on a later unrelated
            // visit to Settings, nor retire an already-live earlier handoff.
            guard openPermissionPane(permission, state: live) else {
                if lifecycle == currentLifecycle { await refresh() }
                return
            }
            requested.insert(permission)
            authorizationRequirements[permission] = requirement
        } else {
            requested.insert(permission)
            authorizationRequirements[permission] = requirement
            // The first native accessibility prompt can itself open Settings.
            beginSettingsHandoff()
            await requestAccess(permission)
        }
        guard lifecycle == currentLifecycle else { return }
        await refresh()
        observeAuthorizationChange()
    }

    private func openPermissionPane(_ permission: ProductPermission, state: ProductPermissionState) -> Bool {
        let session = lifecycle
        let opened = openRelatedSystemSettings { openSettings(permission) }
        guard lifecycle == session else { return false }
        failedSettingsOpens[permission] = opened ? nil : state
        return opened
    }

    public func openSystemSettings(for permission: ProductPermission) {
        let state = state(for: permission)
        guard state != .targetNotRunning, state != .unavailable,
              let requirement = actionableRequirement(permission) else { return }
        guard openPermissionPane(permission, state: state) else { return }
        requested.insert(permission)
        authorizationRequirements[permission] = requirement
        observeAuthorizationChange()
    }

    private func observeAuthorizationChange() {
        followup?.cancel()
        guard source != nil, !requested.isEmpty else { followup = nil; return }
        followup = Task { @MainActor [weak self] in
            // No lifetime polling. This short observation runs only following
            // an explicit permission action; app activation also refreshes.
            for _ in 0..<60 {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self, source != nil else { return }
                observeSettingsHandoff(Self.permissionFocus())
                await refresh()
                guard !Task.isCancelled else { return }
                if requested.isEmpty { break }
            }
            guard let self, !Task.isCancelled, source != nil else { return }
            authorizationRequirements.removeAll()
            followup = nil
            scheduleRefresh()
        }
    }

    static func launchTargetApplication(_ bundle: String) async -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { application, error in
                continuation.resume(returning: application != nil && error == nil)
            }
        }
    }

    static func systemState(_ permission: ProductPermission) async -> ProductPermissionState {
        switch permission {
        case .accessibility, .screenCapture:
            return await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    // These synchronous TCC reads can involve another process.
                    // An async caller alone does not move them off MainActor.
                    let allowed = permission == .accessibility ? AXIsProcessTrusted() : CGPreflightScreenCaptureAccess()
                    continuation.resume(returning: allowed ? .granted : .notGranted)
                }
            }
        case .automation(let bundle):
            guard NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains(where: { !$0.isTerminated }) else {
                return .targetNotRunning
            }
            return await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    // TCC automation grants belong to the application identity;
                    // a PID can be reused while this off-main read is queued.
                    let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
                    let result = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
                    continuation.resume(returning: automationState(result))
                }
            }
        }
    }

    nonisolated static func automationState(_ status: OSStatus) -> ProductPermissionState {
        switch status {
        case noErr: .granted
        case OSStatus(errAEEventWouldRequireUserConsent): .notRequested
        case OSStatus(errAEEventNotPermitted): .denied
        case OSStatus(procNotFound): .targetNotRunning
        default: .unavailable
        }
    }

    private static func requestSystemAccess(_ permission: ProductPermission) async {
        switch permission {
        case .accessibility:
            guard !AXIsProcessTrusted() else { return }
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenCapture:
            guard !CGPreflightScreenCaptureAccess() else { return }
            _ = CGRequestScreenCaptureAccess()
            WindowPermissionProbe.screen.invalidate()
        case .automation(let bundle):
            guard NSRunningApplication.runningApplications(withBundleIdentifier: bundle).contains(where: { !$0.isTerminated }) else { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                // A native consent dialog may remain open for minutes. It must
                // never block the main actor, rendering or other modules.
                DispatchQueue.global(qos: .userInitiated).async {
                    let target = NSAppleEventDescriptor(bundleIdentifier: bundle)
                    _ = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true)
                    continuation.resume()
                }
            }
        }
    }

    private static func systemSettings(_ permission: ProductPermission) -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + permission.settingsPane)
        else { return false }
        return NSWorkspace.shared.open(url)
    }
}
