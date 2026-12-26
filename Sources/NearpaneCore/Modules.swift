import Foundation
import Observation

public enum ModuleKind: String, Sendable { case core, builtin }
public enum ModuleState: String, Sendable {
    case available, enabling, permissionRequired, resident, expanded, suspended, degraded, disabled
}
public enum ModuleAction: String, Hashable, Sendable { case refresh }
public enum HostPermission: String, CaseIterable, Hashable, Sendable { case calendarRead, location }

public struct ModuleManifest: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let symbol: String
    public let kind: ModuleKind
    public let version: Int
    public let minimumHostVersion: Int
    public let permissions: Set<HostPermission>
    public let actions: [ModuleAction: Set<HostPermission>]

    public init(id: String, name: String, symbol: String, kind: ModuleKind = .builtin,
                version: Int = 1, minimumHostVersion: Int = 1,
                permissions: Set<HostPermission> = [], actions: [ModuleAction: Set<HostPermission>] = [.refresh: []]) {
        self.id = id; self.name = name; self.symbol = symbol; self.kind = kind
        self.version = version; self.minimumHostVersion = minimumHostVersion
        self.permissions = permissions; self.actions = actions
    }
}

public enum BuiltinCatalog {
    public static let voice = "com.holdsnow.nearpane.saytile"
    public static let screenshots = "com.holdsnow.nearpane.riftlet"
    public static let desktop = "com.holdsnow.nearpane.desktop"
    public static let spaceManagement = "com.holdsnow.nearpane.space-management"
    /// Retired preference identity only. Do not register a board or access historical media.
    public static let files = "com.holdsnow.nearpane.files"
    /// Keep the existing notebook identity and every saved placement preference.
    public static let memo = "com.holdsnow.nearpane.memo"
    /// Tasks have their own lifecycle, placement and content destination.
    public static let tasks = "com.holdsnow.nearpane.tasks"
    public static let lyrics = "com.holdsnow.nearpane.lyrictile"
    /// Non-Spaces content that can also participate in the primary tool surface.
    public static let sidebarTools = [voice, screenshots, lyrics, memo, tasks, clock]
    public static let notes = "com.holdsnow.nearpane.notes-sample"
    public static let clock = "com.holdsnow.nearpane.clock-sample"
    public static let calendar = "com.holdsnow.nearpane.calendar-sample"
    public static let manifests: [ModuleManifest] = [
        .init(id: voice, name: "Saytile", symbol: "mic", kind: .core, actions: [:]),
        .init(id: screenshots, name: "截图板", symbol: "photo", kind: .core, actions: [:]),
        .init(id: lyrics, name: "LyricTile", symbol: "music.note", actions: [:]),
        .init(id: memo, name: "记事本", symbol: "note.text", actions: [:]),
        .init(id: tasks, name: "待办板", symbol: "checklist", actions: [:]),
        .init(id: clock, name: "时钟", symbol: "clock"),
        .init(id: desktop, name: "Spaces", symbol: "rectangle.on.rectangle", kind: .core, actions: [:]),
        .init(id: spaceManagement, name: "空间管理", symbol: "rectangle.split.2x1", actions: [:]),
        .init(id: notes, name: "Notes sample", symbol: "note.text"),
        .init(id: "com.holdsnow.nearpane.tasks-sample", name: "Tasks sample", symbol: "checklist"),
        .init(id: calendar, name: "Calendar sample", symbol: "calendar", permissions: [.calendarRead], actions: [.refresh: [.calendarRead]]),
        .init(id: "com.holdsnow.nearpane.weather-sample", name: "Weather sample", symbol: "cloud.sun")
    ]

    public static let productManifests = manifests.filter {
        $0.kind == .core || $0.id == spaceManagement || sidebarTools.contains($0.id)
    }
}

/// Trusted, bundled adapters only. Throwing failures are isolated; process crashes require a future helper/XPC boundary.
@MainActor
public protocol HostModule: AnyObject {
    func start() throws
    func stop()
    func suspend()
    func resume() throws
    func perform(_ action: ModuleAction) throws
    func snapshot() throws -> ModuleProjection
}

@MainActor
public final class SampleModule: HostModule {
    private let message: String
    private var refreshCount = 0
    public init(message: String) { self.message = message }
    public func start() throws {}
    public func stop() {}
    public func suspend() {}
    public func resume() throws {}
    public func perform(_ action: ModuleAction) throws { refreshCount += 1 }
    public func snapshot() throws -> ModuleProjection { ModuleProjection(message: message, refreshCount: refreshCount) }
}

public enum RegistryError: Error, Equatable {
    case duplicateID, incompatibleManifest, unknownModule, coreOrderLocked, notRunning, unsupportedAction, notInstalled
}

@Observable @MainActor
public final class ModuleRegistry {
    public private(set) var manifests: [ModuleManifest] = []
    public private(set) var preferences: [ModulePreference] = []
    public private(set) var states: [String: ModuleState] = [:]
    public private(set) var expandedID: String?
    @ObservationIgnored private var factories: [String: () -> any HostModule] = [:]
    @ObservationIgnored private var runtimes: [String: any HostModule] = [:]
    @ObservationIgnored private var instances: [String: UUID] = [:]
    @ObservationIgnored private var revisions: [String: UInt64] = [:]
    private let bus: SnapshotBus
    private let diagnostics: Diagnostics
    private let defaultEnabled: Set<String>?
    @ObservationIgnored private let mayStart: @MainActor (String) async -> Bool
    private struct PendingStart {
        let id = UUID()
        let generation: UInt64
        let wasEnabled: Bool
        let previousState: ModuleState
        let validation: Task<Bool, Never>
    }
    @ObservationIgnored private var pendingStarts: [String: PendingStart] = [:]
    @ObservationIgnored private var startGeneration: UInt64 = 0

    public init(bus: SnapshotBus, diagnostics: Diagnostics, defaultEnabled: Set<String>? = nil,
                mayStart: @escaping @MainActor (String) async -> Bool = { _ in true }) {
        self.bus = bus; self.diagnostics = diagnostics; self.defaultEnabled = defaultEnabled; self.mayStart = mayStart
    }

    public func register(_ manifest: ModuleManifest, factory: @escaping () -> any HostModule) throws {
        guard factories[manifest.id] == nil else { throw RegistryError.duplicateID }
        guard !manifest.id.isEmpty, manifest.version > 0, manifest.minimumHostVersion <= 1,
              manifest.actions.values.allSatisfy({ $0.isSubset(of: manifest.permissions) }) else {
            throw RegistryError.incompatibleManifest
        }
        manifests.append(manifest)
        factories[manifest.id] = factory
        preferences.append(ModulePreference(id: manifest.id, enabled: defaultEnabled?.contains(manifest.id) ?? (manifest.kind == .core || manifest.id == BuiltinCatalog.memo)))
        states[manifest.id] = .available
    }

    public func restore(_ saved: [ModulePreference]) {
        stopAll()
        // Only a new profile receives the current first-run preset. An upgrade without
        // either old writing module must not silently acquire another enabled module.
        let catalog = manifests.map { manifest in
            let enabled = defaultEnabled.map { defaults in saved.isEmpty && defaults.contains(manifest.id) }
                ?? (manifest.kind == .core || (saved.isEmpty && manifest.id == BuiltinCatalog.memo))
            // An added catalog entry must not replace an existing shortcut on
            // upgrade. A new profile saves four preferred shortcuts for larger
            // catalogs; up to five available domains are all directly visible.
            return ModulePreference(id: manifest.id, enabled: enabled, pinned: saved.isEmpty)
        }
        let known = Set(catalog.map(\.id))
        var seen: Set<String> = []
        let restored = QuickNotesModuleMigration.merge(saved).filter { known.contains($0.id) && seen.insert($0.id).inserted }
        let merged = restored + catalog.filter { !seen.contains($0.id) }
        // Registration kind is an adapter detail, never a product ordering boundary.
        // Upgrades retain the user's entire saved order and append only new modules.
        preferences = DualSurfacePolicy.normalizedFavorites(merged)
        for pref in preferences { states[pref.id] = pref.enabled ? .available : .disabled }
    }

    public var pinnedModules: [ModuleManifest] {
        preferences.filter { $0.enabled && $0.pinned && !BuiltinCatalog.sidebarTools.contains($0.id) }.compactMap { pref in
            manifests.first { $0.id == pref.id && $0.kind == .builtin && $0.capabilities.sidebar }
        }
    }

    public func startEnabled() async {
        let generation = startGeneration
        for pref in preferences where pref.enabled {
            guard generation == startGeneration, !Task.isCancelled else { return }
            try? await start(pref.id)
        }
    }

    public func setEnabled(_ id: String, _ enabled: Bool) async throws {
        guard let index = preferences.firstIndex(where: { $0.id == id }) else { throw RegistryError.unknownModule }
        if enabled {
            if runtimes[id] == nil { try await start(id) }
            else { preferences[index].enabled = true }
        } else {
            stop(id)
            preferences[index].enabled = false
        }
    }

    public func setPinned(_ id: String, _ pinned: Bool) throws {
        try setFavorite(id, pinned)
    }

    /// Favorites change as one in-memory edit and are persisted by the host once.
    /// For boards with more than five domains, choosing a fifth saved favorite
    /// replaces the last shortcut without changing order, lifecycle or content.
    /// The direct-entry presentation never writes these saved choices.
    public func setFavorite(_ id: String, _ favorite: Bool) throws {
        guard let index = preferences.firstIndex(where: { $0.id == id }) else { throw RegistryError.unknownModule }
        guard DualSurfacePolicy.hasButton(id) else { throw RegistryError.unsupportedAction }
        var next = DualSurfacePolicy.normalizedFavorites(preferences)
        let pinned: (ModulePreference) -> Bool = { $0.pinned && DualSurfacePolicy.hasButton($0.id) }
        if favorite, !next[index].pinned,
           next.filter(pinned).count >= DualSurfacePolicy.favoriteLimit {
            let replacement = next.lastIndex(where: { pinned($0) && !$0.enabled })
                ?? next.lastIndex(where: pinned)
            if let replacement { next[replacement].pinned = false }
        }
        next[index].pinned = favorite
        preferences = next
    }

    public func restoreDefaultOrder() {
        let rank = Dictionary(uniqueKeysWithValues: manifests.enumerated().map { ($0.element.id, $0.offset) })
        preferences.sort { (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max) }
    }

    public func move(_ id: String, by offset: Int) throws {
        guard let index = preferences.firstIndex(where: { $0.id == id }) else { throw RegistryError.unknownModule }
        let next = min(preferences.count - 1, max(0, index + max(-1, min(1, offset))))
        preferences.swapAt(index, next)
    }

    /// One persisted order for every module, including Spaces and the clock.
    /// Moving an item never changes its enabled state, settings, or saved content.
    public func move(_ id: String, before target: String?) throws {
        guard let source = preferences.firstIndex(where: { $0.id == id }) else { throw RegistryError.unknownModule }
        if let target {
            guard preferences.contains(where: { $0.id == target }) else { throw RegistryError.unknownModule }
            if target == id { return }
        }
        let moving = preferences.remove(at: source)
        let destination = target.flatMap { target in preferences.firstIndex { $0.id == target } } ?? preferences.endIndex
        preferences.insert(moving, at: destination)
    }

    public func expand(_ id: String) throws {
        guard manifests.contains(where: { $0.id == id && $0.kind == .builtin && $0.capabilities.sidebar }),
              preferences.contains(where: { $0.id == id && $0.enabled }),
              states[id] == .resident || states[id] == .expanded else { throw RegistryError.notRunning }
        collapse()
        expandedID = id
        states[id] = .expanded
    }

    public func collapse() {
        if let id = expandedID, states[id] == .expanded { states[id] = .resident }
        expandedID = nil
    }

    public func suspend(_ id: String) {
        guard let runtime = runtimes[id], states[id] == .resident || states[id] == .expanded else { return }
        if expandedID == id { collapse() }
        runtime.suspend()
        bus.deactivate(moduleID: id)
        states[id] = .suspended
    }

    public func resume(_ id: String) {
        guard let runtime = runtimes[id], states[id] == .suspended else { return }
        do {
            try runtime.resume()
            // New publication epoch prevents late pre-suspension events from overwriting resumed state.
            activate(id)
            states[id] = .resident
            try publish(id)
        } catch { fail(id) }
    }

    public func perform(_ action: ModuleAction, on id: String) throws {
        guard manifests.first(where: { $0.id == id })?.actions[action] != nil else { throw RegistryError.unsupportedAction }
        guard let runtime = runtimes[id], states[id] == .resident || states[id] == .expanded || states[id] == .permissionRequired else {
            throw RegistryError.notRunning
        }
        do {
            try runtime.perform(action)
            states[id] = expandedID == id ? .expanded : .resident
            try publish(id)
        } catch { fail(id); throw error }
    }

    public func permissionRequired(_ id: String) {
        guard runtimes[id] != nil else { return }
        if expandedID == id { collapse() }
        states[id] = .permissionRequired
    }

    public func permissionRevoked(_ id: String) { if runtimes[id] != nil { fail(id) } }

    public func reportFailure(_ id: String, from runtime: any HostModule) {
        guard runtimes[id] === runtime else { return }
        fail(id)
    }

    public func stopAll() {
        startGeneration &+= 1
        collapse()
        for id in Set(runtimes.keys).union(pendingStarts.keys) { stop(id) }
    }

    private func activate(_ id: String) {
        let instance = UUID()
        instances[id] = instance
        revisions[id] = 0
        bus.activate(moduleID: id, instanceID: instance)
    }

    private func start(_ id: String) async throws {
        guard let index = preferences.firstIndex(where: { $0.id == id }) else { throw RegistryError.unknownModule }
        if runtimes[id] != nil { return }
        let request: PendingStart
        if let pending = pendingStarts[id] { request = pending }
        else {
            let validate = mayStart
            request = PendingStart(generation: startGeneration, wasEnabled: preferences[index].enabled,
                previousState: states[id] ?? .available,
                validation: Task { await validate(id) })
            pendingStarts[id] = request
            // Validation is a transient UI state. Concurrent reordering,
            // enabling another module or quitting must only save committed intent.
            states[id] = .enabling
        }
        let allowed = await request.validation.value
        guard request.generation == startGeneration else { throw CancellationError() }
        guard pendingStarts[id]?.id == request.id else {
            // Another waiter may already have started this same operation. A
            // later disable, restore or shutdown must never be undone here.
            if runtimes[id] != nil, preferences.first(where: { $0.id == id })?.enabled == true { return }
            throw CancellationError()
        }
        pendingStarts[id] = nil
        guard let currentIndex = preferences.firstIndex(where: { $0.id == id }) else { throw CancellationError() }
        guard allowed, !Task.isCancelled else {
            preferences[currentIndex].enabled = request.wasEnabled
            states[id] = request.wasEnabled ? .degraded : request.previousState
            if Task.isCancelled { throw CancellationError() }
            throw RegistryError.notInstalled
        }
        preferences[currentIndex].enabled = true
        startValidated(id)
    }

    private func startValidated(_ id: String) {
        guard let factory = factories[id] else { return }
        states[id] = .enabling
        let runtime = factory()
        runtimes[id] = runtime
        activate(id)
        do {
            try runtime.start()
            states[id] = .resident
            try publish(id)
            diagnostics.record(.moduleStarted, moduleID: id)
        } catch { fail(id) }
    }

    private func publish(_ id: String) throws {
        guard let runtime = runtimes[id], let instance = instances[id] else { return }
        let projection = try runtime.snapshot()
        let revision = (revisions[id] ?? 0) + 1
        revisions[id] = revision
        bus.publish(ModuleEvent(moduleID: id, instanceID: instance, revision: revision, snapshot: projection))
    }

    private func stop(_ id: String) {
        if let request = pendingStarts.removeValue(forKey: id) {
            request.validation.cancel()
            if let index = preferences.firstIndex(where: { $0.id == id }) { preferences[index].enabled = request.wasEnabled }
        }
        if expandedID == id { collapse() }
        runtimes.removeValue(forKey: id)?.stop()
        instances[id] = nil
        revisions[id] = nil
        bus.deactivate(moduleID: id)
        states[id] = .disabled
        diagnostics.record(.moduleStopped, moduleID: id)
    }

    private func fail(_ id: String) {
        stop(id)
        states[id] = .degraded
        diagnostics.record(.moduleFailed, moduleID: id)
    }
}
