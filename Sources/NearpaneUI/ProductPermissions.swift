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

    public init(_ id: ProductPermission, title: String, purpose: String, modules: Set<String> = []) {
        self.id = id; self.title = title; self.purpose = purpose; self.modules = modules
    }
}

@Observable @MainActor
public final class ProductPermissions {
    public private(set) var requirements: [ProductPermissionRequirement] = []
    public private(set) var states: [ProductPermission: ProductPermissionState] = [:]
    public private(set) var requesting = Set<ProductPermission>()
    public private(set) var isGuidancePresented = false
    @ObservationIgnored public var changed: ((Set<ProductPermission>) -> Void)?
    @ObservationIgnored public var openGuidance: (() -> Void)?

    @ObservationIgnored private let read: @MainActor (ProductPermission) async -> ProductPermissionState
    @ObservationIgnored private let requestAccess: @MainActor (ProductPermission) async -> Void
    @ObservationIgnored private let openSettings: @MainActor (ProductPermission) -> Void
    @ObservationIgnored private let initialGuideWasShown: () -> Bool
    @ObservationIgnored private let markInitialGuideShown: () -> Void
    @ObservationIgnored private var source: (() -> [ProductPermissionRequirement])?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var followup: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var lifecycle = UUID()
    private var requested = Set<ProductPermission>()
    private var guidanceKeys = Set<ProductPermission>()
    private var installationRequirements: [ProductPermissionRequirement] = []
    private var offered = Set<ProductPermission>()
    private var hasSnapshot = false

    public convenience init() {
        let key = "nearpane.initial-permission-guide.v1"
        self.init(read: Self.systemState, request: Self.requestSystemAccess, open: Self.systemSettings,
            initialGuideWasShown: { UserDefaults.standard.bool(forKey: key) },
            markInitialGuideShown: { UserDefaults.standard.set(true, forKey: key) })
    }

    init(read: @escaping @MainActor (ProductPermission) async -> ProductPermissionState,
         request: @escaping @MainActor (ProductPermission) async -> Void,
         open: @escaping @MainActor (ProductPermission) -> Void,
         initialGuideWasShown: @escaping () -> Bool = { true },
         markInitialGuideShown: @escaping () -> Void = {}) {
        self.read = read; requestAccess = request; openSettings = open
        self.initialGuideWasShown = initialGuideWasShown; self.markInitialGuideShown = markInitialGuideShown
    }

    public func state(for permission: ProductPermission) -> ProductPermissionState {
        states[permission] ?? .unavailable
    }

    public func authorizationActionTitle(for permission: ProductPermission) -> String {
        state(for: permission) == .denied || requested.contains(permission) ? "打开系统设置" : "允许…"
    }

    public var guidanceRequirements: [ProductPermissionRequirement] {
        requirements.filter { guidanceKeys.contains($0.id) && state(for: $0.id) != .granted }
    }

    public func start(requirements: @escaping () -> [ProductPermissionRequirement]) {
        guard source == nil else { return }
        lifecycle = UUID()
        source = requirements
        let appCenter = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name) in [(appCenter, NSApplication.didBecomeActiveNotification),
                               (workspace, NSWorkspace.didActivateApplicationNotification),
                               (workspace, NSWorkspace.didLaunchApplicationNotification),
                               (workspace, NSWorkspace.didTerminateApplicationNotification)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.scheduleRefresh() }
            }
            observers.append((center, token))
        }
        scheduleRefresh()
    }

    public func stop() {
        generation &+= 1
        lifecycle = UUID()
        source = nil
        refreshTask?.cancel(); refreshTask = nil
        followup?.cancel(); followup = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        dismissGuidance()
        requirements.removeAll(); states.removeAll()
        requested.removeAll(); offered.removeAll(); hasSnapshot = false
    }

    /// The module is already installed/enabled when this is called. Its missing
    /// runtime permission cannot roll back that choice or stop other modules.
    public func guide(moduleID: String, preparing additional: [ProductPermissionRequirement] = []) {
        installationRequirements = additional.filter { $0.modules.contains(moduleID) }
        let currentLifecycle = lifecycle
        Task { @MainActor [weak self] in
            guard let self, source != nil, lifecycle == currentLifecycle else { return }
            await refresh()
            guard lifecycle == currentLifecycle else { return }
            presentMissing(in: requirements.filter { $0.modules.contains(moduleID) }.map(\.id))
        }
    }

    public func guide(_ permission: ProductPermission) {
        let currentLifecycle = lifecycle
        Task { @MainActor [weak self] in
            guard let self, source != nil, lifecycle == currentLifecycle else { return }
            await refresh()
            guard lifecycle == currentLifecycle else { return }
            presentMissing(in: [permission])
        }
    }

    public func dismissGuidance() {
        isGuidancePresented = false
        guidanceKeys.removeAll()
        installationRequirements.removeAll()
        followup?.cancel(); followup = nil
    }

    private func presentMissing(in keys: [ProductPermission]) {
        guard source != nil else { return }
        let missing = Set(keys.filter { state(for: $0).needsAuthorization })
        guard !missing.isEmpty else { return }
        guidanceKeys.formUnion(missing)
        offered.formUnion(missing)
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
        // Deduplicate real grants (for example browser automation shared by
        // screenshot and file boards), retaining every consumer's explanation.
        var next: [ProductPermissionRequirement] = []
        for item in source() + installationRequirements {
            if let index = next.firstIndex(where: { $0.id == item.id }) {
                let previous = next[index]
                next[index] = .init(previous.id, title: previous.title, purpose: previous.purpose,
                                    modules: previous.modules.union(item.modules))
            } else { next.append(item) }
        }
        var snapshot: [ProductPermission: ProductPermissionState] = [:]
        for item in next {
            guard sourceIsCurrent(current), !Task.isCancelled else { return }
            snapshot[item.id] = await read(item.id)
        }
        guard sourceIsCurrent(current), !Task.isCancelled else { return }
        let previous = states
        let hadSnapshot = hasSnapshot
        hasSnapshot = true
        requirements = next
        states = snapshot
        requested.formIntersection(Set(snapshot.keys))
        requested.subtract(Set(snapshot.filter { $0.value == .granted }.map(\.key)))
        let changes = Set(snapshot.keys.filter { previous[$0] != nil && previous[$0] != snapshot[$0] })
        if !changes.isEmpty { changed?(changes) }
        if isGuidancePresented && guidanceRequirements.isEmpty { dismissGuidance() }
        // Persist onboarding only after a real snapshot has been accepted.
        // Activation and module-install notifications may arrive during the read.
        if !initialGuideWasShown() {
            markInitialGuideShown()
            presentMissing(in: next.map(\.id))
        }
        // A browser/player that was closed at installation has no addressable
        // Automation grant then. Offer it once when that real target appears.
        if hadSnapshot {
            presentMissing(in: snapshot.keys.filter {
                guard case .automation = $0 else { return false }
                return previous[$0] == nil && !offered.contains($0)
            })
        }
    }

    private func sourceIsCurrent(_ current: UInt64) -> Bool { source != nil && generation == current }

    public func authorize(_ permission: ProductPermission) async {
        guard source != nil, requirements.contains(where: { $0.id == permission }),
              !requesting.contains(permission) else { return }
        requesting.insert(permission)
        defer { requesting.remove(permission) }
        let currentLifecycle = lifecycle
        // Never trust a button drawn before the user granted permission in
        // System Settings or in another module's original native prompt.
        let live = await read(permission)
        guard lifecycle == currentLifecycle, let source,
              (source() + installationRequirements).contains(where: { $0.id == permission }) else { return }
        guard live.needsAuthorization else { await refresh(); return }
        let useSettings = live == .denied || requested.contains(permission)
        requested.insert(permission)
        if useSettings {
            openSettings(permission)
        } else {
            await requestAccess(permission)
        }
        guard lifecycle == currentLifecycle else { return }
        await refresh()
        observeAuthorizationChange()
    }

    public func openSystemSettings(for permission: ProductPermission) {
        guard let source, (source() + installationRequirements).contains(where: { $0.id == permission }) else { return }
        requested.insert(permission)
        openSettings(permission)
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
                await refresh()
                if requested.isEmpty { return }
            }
        }
    }

    static func systemState(_ permission: ProductPermission) async -> ProductPermissionState {
        switch permission {
        case .accessibility: return AXIsProcessTrusted() ? .granted : .notGranted
        case .screenCapture: return CGPreflightScreenCaptureAccess() ? .granted : .notGranted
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

    private static func systemSettings(_ permission: ProductPermission) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + permission.settingsPane) {
            NSWorkspace.shared.open(url)
        }
    }
}
