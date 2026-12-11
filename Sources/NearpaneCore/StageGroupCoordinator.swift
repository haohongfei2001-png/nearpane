import Darwin
import Foundation

/// Independent AX and WindowServer readback. An adapter must withhold a sample when the two
/// disagree or when it cannot enumerate the bystanders in this display's ordinary desktop.
public struct StageWindowState: Codable, Equatable, Sendable {
    public static let maximumParkedExtent = 256.0
    public let window: NativeSpaceWindow
    public let lifetime: UUID
    public var frame: SurfaceRect
    public var visibility: Visibility
    /// Read from independent native membership when the window is in a backend-created Space.
    public var hiddenSpaceID: UInt64?
    public enum Visibility: String, Codable, Sendable { case visible, minimized, parked, orderedOut, stageSpace }

    public init(window: NativeSpaceWindow, lifetime: UUID, frame: SurfaceRect, visibility: Visibility, hiddenSpaceID: UInt64? = nil) {
        self.window = window; self.lifetime = lifetime; self.frame = frame; self.visibility = visibility; self.hiddenSpaceID = hiddenSpaceID
    }
}

/// The frontmost process whose supported AXFocusedWindow attribute explicitly returned no value.
public struct StageFocuslessApplication: Codable, Equatable, Sendable {
    public let pid: Int32, birth: UInt64

    public init(pid: Int32, birth: UInt64) {
        self.pid = pid
        self.birth = birth
    }

    func owns(_ window: NativeSpaceWindow) -> Bool { pid == window.pid && birth == window.birth }
}

/// The native endpoint independently read from NSWorkspace and the front application's AX object.
public enum StageNativeFocusEndpoint: Codable, Equatable, Sendable {
    case window(NativeSpaceWindow)
    case noFocusedWindow(StageFocuslessApplication)
    case finderDesktop(pid: Int32, birth: UInt64)
}

public struct StageWindowSample: Sendable {
    public let scope: StageGroupScope, generation: UUID, sequence: UInt64
    public let workArea: SurfaceRect, windows: [NativeSpaceWindow: StageWindowState]
    /// Independently matched global AXFocusedWindow and CG ID. Nil if the match is unavailable.
    public let focus: NativeSpaceWindow?
    public let focuslessApplication: StageFocuslessApplication?
    public let nativeFocusEndpoint: StageNativeFocusEndpoint?
    /// Set only when the exact focused window is independently visible on another physical display.
    public let foreignFocusScope: StageGroupScope?
    public let nativeID: UInt64?
    /// Public WindowServer stacking order for the independently visible, retained windows.
    public let frontToBack: [NativeSpaceWindow]
    public init(scope: StageGroupScope, generation: UUID, sequence: UInt64, workArea: SurfaceRect,
                windows: [NativeSpaceWindow: StageWindowState], focus: NativeSpaceWindow?, nativeID: UInt64? = nil,
                foreignFocusScope: StageGroupScope? = nil, frontToBack: [NativeSpaceWindow] = [],
                focuslessApplication: StageFocuslessApplication? = nil, nativeFocusEndpoint: StageNativeFocusEndpoint? = nil) {
        self.scope = scope; self.generation = generation; self.sequence = sequence
        self.workArea = workArea; self.windows = windows; self.focus = focus; self.nativeID = nativeID
        self.foreignFocusScope = foreignFocusScope
        self.frontToBack = frontToBack
        self.focuslessApplication = focuslessApplication
        self.nativeFocusEndpoint = nativeFocusEndpoint
    }

    func hasMinimizedFocuslessOwner(_ window: NativeSpaceWindow) -> Bool {
        guard windows[window]?.visibility == .minimized, focus == nil, foreignFocusScope == nil,
              let app = focuslessApplication, app.owns(window), nativeFocusEndpoint == .noFocusedWindow(app)
        else { return false }
        return !windows.values.contains { $0.visibility == .visible && app.owns($0.window) }
    }

    @MainActor func requireMinimizationHandoff(for window: NativeSpaceWindow, originalOwnerMeasured: Bool = false) throws {
        // Clearing AXMinimized off-desktop can make this last window key again,
        // even though AXFocusedWindow correctly had no value after the yellow click.
        if windows[window]?.visibility == .minimized, focus == nil, foreignFocusScope == nil,
           let app = focuslessApplication, app.owns(window),
           !windows.values.contains(where: { $0.visibility == .visible && app.owns($0.window) }) {
            if originalOwnerMeasured && hasMinimizedFocuslessOwner(window) { return }
            StageEngineLifecycleTrace.record("minimization-kept-native", [
                "window": window.number, "frontPID": app.pid, "frontBirth": app.birth,
                "sampleSequence": sequence, "generation": generation.uuidString, "home": nativeID ?? 0,
                "visibleOriginals": windows.values.filter { $0.visibility == .visible }.count])
            throw StageSwitchError.minimizationFocusHandoffRequired
        }
    }
}

public enum StageWindowAction: Codable, Equatable, Sendable {
    case hide, show, place(SurfaceRect), focus
}

/// A qualified driver retains exact AX objects. It must compare the argument with the live
/// window and recheck the input/topology epoch immediately before each individual OS write.
@MainActor public protocol StageWindowSession: AnyObject {
    var qualifiedHiddenState: StageWindowState.Visibility? { get }
    var engineOwner: StageEngineOwner? { get }
    func mayManage(_ state: StageWindowState) -> Bool
    func dispatch(_ command: StageWindowCommand) async throws
    func didVerify(_ command: StageWindowCommand, after: StageWindowState) async throws
    /// Read an already-issued Guardian release. This path must never issue a window or Guardian command.
    func readsFinalRelease(_ command: StageWindowCommand) async -> Bool
    func prepareBackend(_ sample: StageWindowSample) async throws
    /// Retain visible members' original standard-window identity before a native
    /// miniaturization can change their accessibility subrole.
    func rememberVisible(_ command: StageWindowCommand) async throws
    func checkHealth() async throws
    func checkRetirementSurface(_ sample: StageWindowSample, bottomOnly: Bool) async throws
    func read(_ scope: StageGroupScope) async throws -> StageWindowSample
    func automaticLayout(for windows: [NativeSpaceWindow], in scope: StageGroupScope,
                         currentWorkArea: SurfaceRect) throws -> StageGroupLayoutContext?
    func apply(_ action: StageWindowAction, to before: StageWindowState, in scope: StageGroupScope, generation: UUID) async throws
}

public struct StageWindowCommand: Equatable, Sendable {
    public let intent, group, member, generation: UUID
    public let scope: StageGroupScope, nativeID: UInt64?, action: StageWindowAction, before: StageWindowState
    public let restoring: Bool, restoreFrame: SurfaceRect?
    /// The other enrolled member that received native focus after the yellow
    /// action. This identity is valid only on the original minimized HIDE.
    public struct MinimizationSibling: Equatable, Sendable {
        public let group, member: UUID
        public let state: StageWindowState
        public let inputCounters: [UInt32]
    }
    public struct HeldOwnerPeer: Equatable, Sendable {
        public let group, member: UUID
        public let state: StageWindowState
    }
    public struct MinimizationOrigin: Equatable, Sendable {
        public internal(set) var heldPeer: HeldOwnerPeer? = nil
        public let notice: StageWindowMinimization
        public let inputCounters: [UInt32]
    }
    public internal(set) var minimizationOrigin: MinimizationOrigin? = nil
    public internal(set) var minimizationSibling: MinimizationSibling? = nil

    /// A package-local description only; the retained ordinary writer still
    /// requires its original receiver and current physical permission.
    package static func visibleFocus(group: UUID, member: UUID, generation: UUID, scope: StageGroupScope,
                                      nativeID: UInt64?, before: StageWindowState) -> Self {
        .init(intent: UUID(), group: group, member: member, generation: generation, scope: scope,
              nativeID: nativeID, action: .focus, before: before, restoring: false, restoreFrame: nil)
    }
}

public extension StageWindowSession {
    func automaticLayout(for windows: [NativeSpaceWindow], in scope: StageGroupScope,
                         currentWorkArea: SurfaceRect) throws -> StageGroupLayoutContext? { nil }
    func mayManage(_ state: StageWindowState) -> Bool { true }
    func prepareBackend(_ sample: StageWindowSample) async throws {}
    func rememberVisible(_ command: StageWindowCommand) async throws {}
    func checkRetirementSurface(_ sample: StageWindowSample, bottomOnly: Bool) async throws { throw StageSwitchError.unavailable }
    func didVerify(_ command: StageWindowCommand, after: StageWindowState) async throws {}
    func readsFinalRelease(_ command: StageWindowCommand) async -> Bool { false }
    var engineOwner: StageEngineOwner? { nil }
    func dispatch(_ c: StageWindowCommand) async throws {
        try await apply(c.action, to: c.before, in: c.scope, generation: c.generation)
    }
}

public enum StageSwitchError: LocalizedError, Equatable {
    case busy, unavailable, interrupted, workAreaObstructed, incomplete, ownership, recoveryRequired, superseded
    case minimizationFocusHandoffRequired

    public var errorDescription: String? {
        switch self {
        case .busy: return "已有窗口操作正在进行。"
        case .unavailable: return "当前环境暂不能切换整个窗口组。"
        case .interrupted: return "窗口或焦点已变化，本次切换已停止。"
        case .workAreaObstructed: return "系统界面占用了窗口退场区域，本次切换已停止。"
        case .incomplete: return "尚未核对完整的窗口组状态。"
        case .ownership: return "窗口归属已变化，请重新选择。"
        case .recoveryRequired: return "窗口恢复尚未完成，暂时无法切换窗口组。请稍后重试，或到原应用查看。"
        case .superseded: return "已收到新的工作集合选择。"
        case .minimizationFocusHandoffRequired: return "前台应用的最后一个窗口已保留原生最小化状态。"
        }
    }
}

@MainActor public final class StageGroupCoordinator {
    struct Ownership: Codable, Equatable {
        let scope: StageGroupScope
        let original, hidden: StageWindowState
        var owner: StageEngineOwner? = nil
        var group: UUID? = nil
        var member: UUID? = nil
        var nativeID: UInt64? = nil
    }
    struct Entry: Codable {
        let action: StageWindowAction, before: StageWindowState
        var after: StageWindowState?
        var intent: UUID? = nil
        var undoIntent: UUID? = nil
        var undoBefore: StageWindowState? = nil
        var measuredReturnIntent: UUID? = nil
        var guardianPending: Bool? = nil
        var group: UUID? = nil
        var member: UUID? = nil
    }
    struct Transaction: Codable {
        let scope: StageGroupScope, generation: UUID, target: UUID, preferred: NativeSpaceWindow
        let originalFocus: NativeSpaceWindow?, before: [StageWindowState], ownedBefore: [Ownership]
        var entries = [Entry]()
        var verifiedDirectoryCommit = false
        var owner: StageEngineOwner? = nil
        var intent: UUID? = nil
        var nativeID: UInt64? = nil
        var workArea: SurfaceRect? = nil
        var yieldedFocus: NativeSpaceWindow? = nil
        var focusAtSurfaceInterruption: NativeSpaceWindow? = nil
        var focusAtCancellation: NativeSpaceWindow? = nil
    }
    struct Release: Codable {
        let intent: UUID, owned: Ownership
        var restored: Bool? = nil
    }
    struct InterruptedRelease: Codable {
        let transaction: UUID, owner: StageEngineOwner, scope: StageGroupScope, focus: NativeSpaceWindow
        let firstSequence, secondSequence: UInt64
    }
    package struct HidePrimitive: Codable, Equatable {
        package let transaction, intent, group, member: UUID
        package let owner: StageEngineOwner, scope: StageGroupScope, nativeID: UInt64, before: StageWindowState
        package var measuredReturnIntent: UUID? = nil
    }
    struct Ledger: Codable {
        var version = 1
        var owned = [Ownership]()
        var pending: Transaction?
        var owner: StageEngineOwner?
        var releases: [Release]?
        var activeScopes: [StageGroupScope]?
        var lastInterruptedRelease: InterruptedRelease?
        var lastWithdrawnHide, lastGuardianReturn: HidePrimitive?
        var lastLiveCornerReturn: HidePrimitive?
    }

    private let store: StageGroupStore, file: URL
    private var ledger = Ledger(), bytes: Data?
    private var journalCommitUnconfirmed = false
    private var busy = false
    private var epoch = UUID()
    private var coldOpeningRevision = UUID()
    private var groupStacking = [UUID: [NativeSpaceWindow]]()
    /// Actual post-write observations in their still-owned metadata scope.
    /// A settled continuation needs one whole-group read after its independently
    /// confirmed primitives; other paths retain their distinct physical pair.
    private struct SelectionConfirmations {
        let metadata: StageMetadataReadScope
        let beforeSequence: UInt64
        let samples: [StageWindowSample]
    }
    private struct MinimizedRetirement {
        let first: StageWindowSample, command: StageWindowCommand
        let original: StageWindowState, layout: SurfaceRect, directory: StageGroupDirectory
    }

    // A queued card may outlive its parked representation. Only this executor's most
    // recent, fully read-back show prefix can admit that card on its next activation.
    private struct YieldedRestore {
        let group: UUID, owner: StageEngineOwner, sample: StageWindowSample
        let formerLeases: [Ownership], shown: Set<UUID>

        func matches(_ next: StageWindowSample) -> Bool {
            next.scope == sample.scope && next.nativeID == sample.nativeID && next.generation == sample.generation &&
                next.sequence > sample.sequence && next.windows == sample.windows && next.workArea == sample.workArea &&
                next.focus == sample.focus && next.foreignFocusScope == sample.foreignFocusScope
        }
    }
    private var yieldedRestore: YieldedRestore?

    package func confirmsYieldedHeldMember(group: UUID, member: UUID, window: NativeSpaceWindow, lifetime: UUID,
                                           owner: StageEngineOwner, observed: StageWindowSample) -> Bool {
        guard !busy, !requiresRecovery, ledger.owner == owner, let proof = yieldedRestore, proof.group == group,
              proof.owner == owner, proof.matches(observed),
              let prior = proof.formerLeases.first(where: { $0.member == member }), prior.hidden.window == window,
              prior.hidden.lifetime == lifetime, let state = observed.windows[window], state.lifetime == lifetime,
              let bound = store.groups(in: observed.scope).first(where: { $0.id == group })?.members.first(where: { $0.id == member }),
              bound.windowHint == window, store.isBound(bound, to: lifetime) else { return false }
        if proof.shown.contains(member) { return state.visibility == .visible && state.hiddenSpaceID == nil }
        return state == prior.hidden && confirmsHidden(group: group, member: member, state: state, scope: observed.scope, owner: owner)
    }

    /// Created within the Host's exclusively leased profile. No profile reads ever issue a window action.
    public init(store: StageGroupStore, profile: URL) throws {
        self.store = store; file = profile.appendingPathComponent("stage-visibility-v1.json")
        try ProfileLease.checkPath(file)
        bytes = try disk()
        if let bytes {
            ledger = try JSONDecoder().decode(Ledger.self, from: bytes)
            if let pending = ledger.pending {
                guard pending.owner == ledger.owner,
                      pending.owner == nil || (pending.intent != nil && (pending.nativeID ?? 0) > 0),
                      pending.owner == nil || (pending.entries.allSatisfy { $0.intent != nil } &&
                        Set(pending.entries.compactMap(\.intent)).count == pending.entries.count),
                      Set(pending.before.map(\.window)).count == pending.before.count,
                      pending.before.contains(where: { $0.window == pending.preferred }),
                      pending.entries.allSatisfy({ e in e.after.map { $0.window == e.before.window && $0.lifetime == e.before.lifetime } != false })
                else { throw StageSwitchError.recoveryRequired }
            }
            guard ledger.version == 1, Set(ledger.owned.map { $0.hidden.window }).count == ledger.owned.count,
                  ledger.owned.allSatisfy({ $0.original.window == $0.hidden.window && $0.original.lifetime == $0.hidden.lifetime &&
                      $0.original.visibility == .visible && [.minimized,.parked,.stageSpace].contains($0.hidden.visibility) &&
                      ($0.hidden.visibility != .stageSpace || ($0.hidden.hiddenSpaceID ?? 0) > 0) &&
                      ($0.owner == nil || $0.member != nil && $0.group != nil && ($0.nativeID ?? 0) > 0 &&
                        ($0.owner?.backend == .corner ? $0.hidden.visibility == .parked : $0.hidden.visibility == .stageSpace)) &&
                      $0.owner == ledger.owner }),
                  (ledger.releases ?? []).allSatisfy({ release in ledger.owner != nil && release.owned.owner == ledger.owner && ledger.owned.contains(release.owned) == (release.restored != true) }),
                  Set((ledger.releases ?? []).map(\.intent)).count == (ledger.releases ?? []).count,
                  Set((ledger.releases ?? []).map { $0.owned.hidden.window }).count == (ledger.releases ?? []).count else {
                throw StageSwitchError.recoveryRequired
            }
        }
    }

    public var requiresRecovery: Bool { journalCommitUnconfirmed || ledger.pending != nil || !(ledger.releases ?? []).isEmpty }
    public func awaitsFinalRelease(_ intent: UUID, from owner: StageEngineOwner) -> Bool {
        guard !journalCommitUnconfirmed, ledger.owner == owner, owner.backend == .corner,
              ledger.pending == nil, ledger.owned.isEmpty, let releases = ledger.releases,
              releases.allSatisfy({ $0.restored == true && $0.owned.owner == owner }) else { return false }
        return releases.contains { $0.intent == intent }
    }
    func verifiedActivity(in scope: StageGroupScope, ownedBy owner: StageEngineOwner) -> UUID? {
        guard ledger.owner == owner, ledger.activeScopes?.contains(scope) == true,
              (try? verifyJournal()) != nil else { return nil }
        return store.activeGroup(in: scope)
    }
    public var retainedOwner: StageEngineOwner? { ledger.owner }

    /// A frozen read plan for a former Host. It is not a replacement window
    /// session: the caller must prove that the old worker cannot issue anything
    /// further, then independently read the original windows and private Spaces.
    package struct ColdSpacesReturn: Equatable, Sendable {
        package let owner: StageEngineOwner
        package let windows: [StageWindowReturn]
        package let hiddenSpaces: [UInt64]
        fileprivate let journal: Data
    }

    package func coldSpacesReturn() throws -> ColdSpacesReturn? {
        guard let owner = ledger.owner, owner.backend == .spaces else { return nil }
        guard !busy, !journalCommitUnconfirmed, let bytes else { throw StageSwitchError.recoveryRequired }
        let windows = try systemReturnRequirements(for: owner)
        let prior = ledger.owned + (ledger.releases ?? []).map(\.owned) + (ledger.pending?.ownedBefore ?? [])
        var states = prior.map(\.hidden)
        if let pending = ledger.pending {
            states += pending.before
            states += pending.entries.flatMap { [$0.before, $0.after, $0.undoBefore].compactMap { $0 } }
        }
        let hidden = states.filter { $0.visibility == .stageSpace }
        guard hidden.allSatisfy({ ($0.hiddenSpaceID ?? 0) > 0 }) else { throw StageSwitchError.recoveryRequired }
        return .init(owner: owner, windows: windows, hiddenSpaces: Set(hidden.compactMap(\.hiddenSpaceID)).sorted(), journal: bytes)
    }

    /// Both empty and nonempty WALs require explicit worker completion. An empty
    /// window list can still belong to an unresolved controller-owned launch canary.
    package func finishColdSpacesReturn(_ expected: ColdSpacesReturn, workerFinished: Bool,
                                        physicalReturnConfirmed: Bool) throws {
        guard workerFinished, physicalReturnConfirmed, try coldSpacesReturn() == expected else {
            throw StageSwitchError.recoveryRequired
        }
        try confirmSystemReturn(expected.windows, owner: expected.owner)
    }

    /// Cold startup holds the profile writer lock. Consume only the last failed HIDE
    /// whose original Guardian proved a physical return. No window or focus is written.
    package func finishExitedGuardianReturn(confirmed: (HidePrimitive) -> Bool) throws {
        guard !busy, !journalCommitUnconfirmed, (ledger.releases ?? []).isEmpty, var pending = ledger.pending,
              !pending.verifiedDirectoryCommit, let owner = ledger.owner, owner.backend == .corner,
              pending.owner == owner, pending.generation == owner.generation, let transaction = pending.intent,
              let nativeID = pending.nativeID, nativeID > 0, let entry = pending.entries.last, entry.action == .hide,
              let intent = entry.intent, let group = entry.group, let member = entry.member,
              entry.after == nil, entry.undoIntent == nil, entry.guardianPending == nil,
              entry.before.visibility == .visible, entry.before.hiddenSpaceID == nil,
              pending.before.contains(entry.before), !ledger.owned.contains(where: { $0.hidden.window == entry.before.window }),
              pending.entries.count > 1 || pending.ownedBefore == ledger.owned.filter({ $0.scope == pending.scope })
        else { return }
        let returned = HidePrimitive(transaction: transaction, intent: intent, group: group, member: member,
                                     owner: owner, scope: pending.scope, nativeID: nativeID, before: entry.before,
                                     measuredReturnIntent: entry.measuredReturnIntent)
        guard confirmed(returned) else { return }
        try verifyJournal()
        pending.entries.removeLast()
        let finished = pending.entries.isEmpty && ledger.owned.isEmpty
        if finished { try withdrawVerifiedActivity() }
        try update {
            $0.lastGuardianReturn = returned
            $0.pending = pending.entries.isEmpty ? nil : pending
            if finished { $0.owner = nil; $0.activeScopes = nil }
        }
    }
    /// An idle check never tries to regain focus. An external takeover withdraws the active claim.
    public func observesActiveGroup(_ sample: StageWindowSample, owner: StageEngineOwner,
                                    mayManage: (StageWindowState) -> Bool = { _ in true },
                                    requiringActiveFocus: Bool = true) -> Bool {
        guard !busy, !requiresRecovery, ledger.owner == owner, sample.generation == owner.generation else { return false }
        let groups = store.participatingGroups(in: sample.scope) { key in
            guard let state = sample.windows[key], mayManage(state) else { return nil }
            return state.lifetime
        }
        guard let group = groups.first(where: { $0.verifiedActive == true }) else { return false }
        if requiringActiveFocus {
            guard let focus = sample.focus else { return false }
            if let other = sample.foreignFocusScope {
                guard other.display != sample.scope.display, sample.windows[focus] == nil else { return false }
            } else if sample.windows[focus]?.visibility != .visible || !group.members.contains(where: { $0.windowHint == focus }) {
                return false
            }
        }
        return matchesActiveSet(group, groups: groups, sample: sample)
    }

    private func matchesActiveSet(_ active: StageGroupDirectory.Group, groups: [StageGroupDirectory.Group],
                                  sample: StageWindowSample) -> Bool {
        let leases = ledger.owned.filter { $0.scope == sample.scope }
        let held = Dictionary(uniqueKeysWithValues: leases.map { ($0.hidden.window, $0) })
        guard active.members.contains(where: { sample.windows[$0.windowHint]?.visibility == .visible }),
              Set(held.keys).isSubset(of: groups.flatMap { $0.members.map(\.windowHint) }),
              leases.allSatisfy({ sample.windows[$0.hidden.window] == $0.hidden }) else { return false }
        return groups.allSatisfy { group in
            group.members.allSatisfy { member in
                guard let state = sample.windows[member.windowHint], store.isBound(member, to: state.lifetime) else { return false }
                if let lease = held[state.window] {
                    return group.id != active.id && lease.group == group.id && lease.member == member.id && lease.hidden == state
                }
                return (state.visibility == .minimized && state.hiddenSpaceID == nil) ||
                    (group.id == active.id && state.visibility == .visible)
            }
        }
    }
    public func confirmsHidden(group: UUID, member: UUID, state: StageWindowState, scope: StageGroupScope, owner: StageEngineOwner) -> Bool {
        !busy && !requiresRecovery && ledger.owner == owner &&
            ledger.owned.contains { $0.scope == scope && $0.group == group && $0.member == member && $0.hidden == state && $0.owner == owner }
    }
    public var hasWindowAuthority: Bool { busy || !ledger.owned.isEmpty || requiresRecovery || ledger.owner != nil }
    /// Continuity for one extra directory read before enrollment. These are the
    /// already loaded bytes, not a new disk attestation; the original WAL checks
    /// still verify the file before any window operation may depend on it.
    package func coldOpeningCurrent() -> (@MainActor () -> Bool)? {
        guard !hasWindowAuthority, (ledger.activeScopes ?? []).isEmpty else { return nil }
        let originalEpoch = epoch, originalRevision = coldOpeningRevision, originalBytes = bytes
        return { [weak self] in
            guard let self else { return false }
            return self.epoch == originalEpoch && self.coldOpeningRevision == originalRevision &&
                self.bytes == originalBytes && !self.hasWindowAuthority && (self.ledger.activeScopes ?? []).isEmpty
        }
    }
    public func permitsRetirement(of key: NativeSpaceWindow) -> Bool {
        !busy && !requiresRecovery && !ledger.owned.contains { $0.hidden.window == key }
    }
    public func invalidate() { epoch = UUID(); yieldedRestore = nil }
    public func withdrawVerifiedActivity() throws {
        guard ledger.owner != nil else { return }
        let scopes = Set((ledger.activeScopes ?? []) + ledger.owned.map(\.scope) + [ledger.pending?.scope].compactMap { $0 })
        try store.withdrawActivity(in: scopes)
    }

    private func disk() throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile { return nil }
    }

    private func verifyJournal() throws {
        guard !journalCommitUnconfirmed else { throw StageSwitchError.recoveryRequired }
        try ProfileLease.checkPath(file)
        guard try disk() == bytes else { throw StageSwitchError.recoveryRequired }
    }

    private func save(_ next: Ledger) throws {
        try verifyJournal()
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(next)
        let temporary = directory.appendingPathComponent(".stage-visibility-\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? output.close(); unlink(temporary.path) }
        try output.write(contentsOf: data)
        try output.synchronize()
        guard try disk() == bytes else { throw StageSwitchError.recoveryRequired }
        guard rename(temporary.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        // No new window action may depend on this journal until its directory entry is durable.
        journalCommitUnconfirmed = true
        try ProfileLease.syncDirectory(directory)
        if bytes == nil { try ProfileLease.syncDirectory(directory.deletingLastPathComponent()) }
        guard try disk() == data else { throw StageSwitchError.recoveryRequired }
        bytes = data; ledger = next
        journalCommitUnconfirmed = false
    }

    private func update(_ edit: (inout Ledger) -> Void) throws {
        var next = ledger; edit(&next); try save(next)
    }

    private func recordWithdrawal(_ proof: UnsubmittedCornerHide, command: StageWindowCommand, transaction: UUID,
                                  target: UUID, owner: StageEngineOwner?, yieldingToChoice: Bool) throws {
        // A failed admission yields the current switch. Earlier actions stay recorded for their
        // original owner; no focus or geometry compensation runs against a possible new user intent.
        if !yieldingToChoice { invalidate() }
        guard proof.command == command, owner == proof.owner, proof.owner.backend == .corner,
              command.generation == proof.owner.generation, command.action == .hide, !command.restoring,
              command.before.visibility == .visible, command.restoreFrame == nil, let nativeID = command.nativeID,
              ledger.owner == owner, var pending = ledger.pending, pending.owner == owner,
              pending.intent == transaction, pending.target == target, pending.scope == command.scope,
              pending.nativeID == nativeID, pending.generation == command.generation, !pending.verifiedDirectoryCommit,
              let entry = pending.entries.last, entry.action == .hide, entry.intent == command.intent,
              entry.group == command.group, entry.member == command.member, entry.before == command.before,
              entry.after == nil, entry.undoIntent == nil, entry.guardianPending == nil,
              !ledger.owned.contains(where: { $0.hidden.window == command.before.window })
        else { throw StageSwitchError.recoveryRequired }
        pending.entries.removeLast()
        if let focus = proof.yieldedFocus { pending.yieldedFocus = focus }
        try update {
            $0.pending = pending.entries.isEmpty ? nil : pending
            $0.lastWithdrawnHide = .init(transaction: transaction, intent: command.intent, group: command.group,
                member: command.member, owner: proof.owner, scope: command.scope, nativeID: nativeID, before: command.before)
        }
    }

    private func absolute(_ relative: SurfaceRect, work: SurfaceRect) -> SurfaceRect {
        .init(x: work.x + relative.x * work.width, y: work.y + relative.y * work.height,
              width: relative.width * work.width, height: relative.height * work.height)
    }
    private func matches(_ a: SurfaceRect, _ b: SurfaceRect) -> Bool {
        abs(a.x-b.x) <= 1 && abs(a.y-b.y) <= 1 && abs(a.width-b.width) <= 1 && abs(a.height-b.height) <= 1
    }

    /// A trusted AX miniaturization event retires one previously enrolled window.
    /// The engine first moves the minimized window into its hidden Space and only then
    /// clears AXMinimized. Previously minimized Dock windows never enter this method.
    public func retireMinimized(_ window: NativeSpaceWindow, in scope: StageGroupScope,
                                session: StageWindowSession, revalidation: StageMinimizationRevalidation? = nil,
                                originalNotice: StageWindowMinimization? = nil, current: @escaping @MainActor () -> Bool) async throws {
        guard !busy, !requiresRecovery, let owner = session.engineOwner, owner.backend == .spaces,
              session.qualifiedHiddenState == .stageSpace, ledger.owner == owner,
              !ledger.owned.contains(where: { $0.hidden.window == window }), current() else {
            throw StageSwitchError.unavailable
        }
        busy = true
        defer { busy = false }
        let token = epoch
        func prepare(_ first: StageWindowSample, layouts: [UUID: SurfaceRect] = [:],
                     transition: StageMinimizationRevalidation? = nil) throws -> MinimizedRetirement {
            guard current(), token == epoch, !Task.isCancelled, first.scope == scope, first.generation == owner.generation,
                  session.engineOwner == owner, session.qualifiedHiddenState == .stageSpace,
                  let before = first.windows[window], before.visibility == .minimized, before.hiddenSpaceID == nil,
                  session.mayManage(before), let native = first.nativeID, native > 0,
                  let existing = store.groups(in: scope).first(where: { $0.members.contains { $0.windowHint == window } }),
                  let oldMember = existing.members.first(where: { $0.windowHint == window }), store.isBound(oldMember, to: before.lifetime),
                  let layout = StageGroupWindow.relativeFrame(before.frame, in: first.workArea),
                  existing.members.count == 1 || !ledger.owned.contains(where: { $0.group == existing.id })
            else { throw StageSwitchError.ownership }
            var origin: StageWindowCommand.MinimizationOrigin?
            if let notice = originalNotice ?? transition?.intent, first.hasMinimizedFocuslessOwner(window) {
                guard current(), notice.window == window, notice.lifetime == before.lifetime, notice.expectedSibling == nil,
                      transition == nil || transition?.intent == notice, let engine = session as? StageEngineSession,
                      engine.minimizationIsCurrent(notice), let input = engine.minimizationInputCounters(notice), input.count == 5
                else { throw StageSwitchError.interrupted }
                let peers = first.windows.values.filter { $0.window != window && $0.window.pid == window.pid && $0.window.birth == window.birth }
                let owned = ledger.owned.filter { $0.hidden.window.pid == window.pid && $0.hidden.window.birth == window.birth }
                var held: StageWindowCommand.HeldOwnerPeer?
                if !peers.isEmpty || !owned.isEmpty {
                    guard peers.count == 1, owned.count == 1, let peer = peers.first, let record = owned.first,
                          record.owner == owner, record.scope == scope, record.nativeID == native,
                          record.hidden == peer, record.original.window == peer.window, record.original.frame == peer.frame,
                          record.original.lifetime == peer.lifetime, peer.visibility == .stageSpace,
                          let parking = peer.hiddenSpaceID, parking > 0, parking != native,
                          let group = record.group, group != existing.id, let member = record.member, member != oldMember.id,
                          let saved = store.groups(in: scope).first(where: { $0.id == group })?.members.first(where: { $0.id == member }),
                          saved.windowHint == peer.window, store.isBound(saved, to: peer.lifetime), session.mayManage(peer)
                    else { throw StageSwitchError.minimizationFocusHandoffRequired }
                    held = .init(group:group, member:member, state:peer)
                }
                if engine.observesEnrolledMinimizedOwner(before, home: native, held: held) {
                    origin = .init(heldPeer: held, notice: notice, inputCounters: input)
                }
            }
            try first.requireMinimizationHandoff(for: window, originalOwnerMeasured: origin != nil)
            var sibling: StageWindowCommand.MinimizationSibling?
            if let transition, let focused = first.focus, focused != window,
               focused.pid == window.pid, focused.birth == window.birth, first.foreignFocusScope == nil,
               existing.verifiedActive == true, existing.needsReorganization != true, existing.members.count == 2,
               let partner = existing.members.first(where: { $0.windowHint == focused }),
               let state = first.windows[focused], state.visibility == .visible, state.hiddenSpaceID == nil,
               transition.baseline.focus == window, transition.baseline.windows[focused] == state,
               store.isBound(partner, to: state.lifetime), session.mayManage(state) {
                // Copy the input retained at the original notice, after the Host revalidates
                // that exact receiver and revision. The worker checks it again after queueing.
                guard current(), let input = (session as? StageEngineSession)?.minimizationInputCounters(transition.intent),
                      input.count == 5 else { throw StageSwitchError.interrupted }
                sibling = .init(group: existing.id, member: partner.id, state: state, inputCounters: input)
            }
            if let required = transition?.intent.expectedSibling, sibling?.state.window != required {
                throw StageSwitchError.ownership
            }
            let directory = store.directory, intent = UUID(), primitive = UUID()
            func recordPending(group: UUID, member: UUID) throws {
                try update {
                    $0.pending = .init(scope:scope, generation:first.generation, target:group, preferred:window,
                        originalFocus:first.focus, before:Array(first.windows.values), ownedBefore:$0.owned.filter { $0.scope == scope },
                        entries:[.init(action:.hide, before:before, intent:primitive, group:group, member:member)],
                        owner:owner, intent:intent, nativeID:native, workArea:first.workArea)
                }
            }
            // This is the original, prepared HIDE intent, not an issued command
            // or an after-image. Persist it before an equivalent layout update.
            try recordPending(group: existing.id, member: oldMember.id)
            if let transition {
                guard let engine = session as? StageEngineSession else { throw StageSwitchError.ownership }
                try store.saveObservedActivity(nil, in: scope, expected: directory, verifiedLayouts: layouts)
                try engine.commitMinimizationTransition(transition.intent, observed: first)
            }
            if existing.members.count > 1 {
                try store.detach(.init(display:scope.display, identity:window, lifetime:before.lifetime,
                    layout:layout, nativeSpace:scope.nativeSpace), from:existing.id, keepingLayout: true)
            }
            guard let group = store.groups(in:scope).first(where: { $0.members.contains { $0.windowHint == window } }),
                  let member = group.members.first(where: { $0.windowHint == window }), member.id == oldMember.id else {
                throw StageSwitchError.ownership
            }
            if group.id != existing.id { try recordPending(group: group.id, member: member.id) }
            var command = StageWindowCommand(intent:primitive, group:group.id, member:member.id, generation:first.generation,
                scope:scope, nativeID:native, action:.hide, before:before, restoring:false, restoreFrame:nil)
            command.minimizationOrigin = origin
            if let sibling {
                guard group.id != sibling.group, let remaining = store.groups(in: scope).first(where: { $0.id == sibling.group }),
                      remaining.members.count == 1, let partner = remaining.members.first, partner.id == sibling.member,
                      partner.windowHint == sibling.state.window, store.isBound(partner, to: sibling.state.lifetime)
                else { throw StageSwitchError.ownership }
                command.minimizationSibling = sibling
            }
            var original = before; original.visibility = .visible
            return .init(first: first, command: command, original: original, layout: layout, directory: store.directory)
        }
        let prepared: MinimizedRetirement
        if let revalidation {
            guard let engine = session as? StageEngineSession else { throw StageSwitchError.ownership }
            prepared = try await engine.withMetadataReadScope(purpose: .witness) { metadata in
                guard let metadata, engine.hasMetadataReadScope(metadata) else { throw StageSwitchError.interrupted }
                let (sample, layouts) = try await self.revalidateIdleMinimization(revalidation, window: window,
                    scope: scope, owner: owner, engine: engine, metadata: metadata, token: token, current: current)
                return try prepare(sample, layouts: layouts, transition: revalidation)
            }
        } else {
            let first = try await session.read(scope)
            prepared = try prepare(first)
        }
        let first = prepared.first, command = prepared.command, before = command.before, original = prepared.original
        guard let native = first.nativeID, current(), token == epoch, !Task.isCancelled, session.engineOwner == owner,
              session.qualifiedHiddenState == .stageSpace else { throw StageSwitchError.interrupted }
        if let notice = originalNotice {
            StageEngineLifecycleTrace.record("minimized-original-command", ["noticeID": notice.event.uuidString,
                "intent": command.intent.uuidString, "generation": owner.generation.uuidString,
                "pid": window.pid, "birth": window.birth, "window": window.number, "home": native,
                "lifetime": before.lifetime.uuidString, "group": command.group.uuidString, "member": command.member.uuidString])
        }
        func finish(_ firstPost: StageDispatchObservation? = nil,
                    transition: (StageEngineSession, StageWindowMinimization, StageMetadataReadScope)? = nil) async throws {
            var last = first, hidden: StageWindowState?
            for index in 0..<2 {
                let sample: StageWindowSample
                if index == 0, let firstPost { sample = firstPost.sample }
                else if let (engine, intent, metadata) = transition {
                    sample = try await engine.readMinimizationTransition(scope, intent: intent, baseline: first, within: metadata)
                } else { sample = try await session.read(scope) }
                guard current(), token == epoch, !Task.isCancelled,
                      session.engineOwner == owner, sample.scope == scope,
                      sample.generation == first.generation, sample.nativeID == native,
                      sample.sequence > last.sequence, sample.windows.keys == first.windows.keys,
                      let after = sample.windows[window], after.lifetime == before.lifetime,
                      after.visibility == .stageSpace, let hiddenID = after.hiddenSpaceID, hiddenID > 0, hiddenID != native,
                      matches(after.frame, original.frame), sample.focus != window,
                      hidden == nil || hidden == after,
                      first.windows.keys.filter({ $0 != window }).allSatisfy({ first.windows[$0] == sample.windows[$0] })
                else { throw StageSwitchError.incomplete }
                if let (engine, _, _) = transition {
                    guard sample.frontToBack == first.frontToBack, index == 0 || sample.workArea == last.workArea
                    else { throw StageSwitchError.incomplete }
                    if let proof = firstPost?.handoff {
                        guard proof.confirms(source: window, before: first, after: sample, now: engine.minimizationObservationUptime())
                        else { throw StageSwitchError.incomplete }
                    } else {
                        guard sample.focus == first.focus, sample.foreignFocusScope == first.foreignFocusScope,
                              sample.nativeFocusEndpoint == first.nativeFocusEndpoint else { throw StageSwitchError.incomplete }
                    }
                }
                StageEngineLifecycleTrace.record("minimized-original-post", ["intent": command.intent.uuidString,
                    "generation": owner.generation.uuidString, "window": window.number, "sequence": sample.sequence,
                    "lifetime": after.lifetime.uuidString, "hiddenSpace": hiddenID, "index": index])
                hidden = after; last = sample
            }
            guard let hidden else { throw StageSwitchError.incomplete }
            if let (engine, intent, metadata) = transition {
                try await engine.checkHealth()
                guard current(), token == epoch, !Task.isCancelled, engine.hasMetadataReadScope(metadata),
                      engine.minimizationIsCurrent(intent), store.directory == prepared.directory else {
                    throw StageSwitchError.interrupted
                }
                try verifyJournal(); try store.verifyPersistedDirectory()
            }
            try await session.didVerify(command, after:hidden)
            try update {
                $0.pending?.entries[0].after = hidden
                $0.owned.append(.init(scope:scope, original:original, hidden:hidden, owner:owner,
                    group:command.group, member:command.member, nativeID:native))
            }
            let focused = last.focus.flatMap { focus in
                store.groups(in:scope).first { group in group.members.contains { $0.windowHint == focus } }
                    .flatMap { group in group.members.first { $0.windowHint == focus }.map { (group.id, $0.id) } }
            }
            var layouts = [command.member:prepared.layout]
            if transition != nil, first.workArea != last.workArea {
                // Both complete post-HIDE observations proved the same original
                // usable area. Preserve every saved absolute layout across its
                // reversible animation change, including other hidden groups.
                for member in store.groups(in: scope).flatMap(\.members) {
                    guard let relative = layouts[member.id] ?? member.layout,
                          let layout = StageGroupWindow.relativeFrame(absolute(relative, work: first.workArea), in: last.workArea)
                    else { throw StageSwitchError.recoveryRequired }
                    layouts[member.id] = layout
                }
            }
            try store.saveObservedActivity(focused, in:scope, expected:prepared.directory, verifiedLayouts:layouts)
            if let (engine, intent, _) = transition {
                try engine.commitMinimizationTransition(intent, observed: last)
            }
            try update { $0.pending = nil }
        }
        if let engine = session as? StageEngineSession, let begin = engine.beginMinimizationRetirement {
            try await engine.withMetadataReadScope(purpose: .hide) { metadata in
                guard let metadata, let intent = begin(command, metadata) else { throw StageSwitchError.interrupted }
                defer { engine.endMinimizationRetirement(command) }
                let firstPost = try await engine.dispatchMinimizationRetirement(command, baseline: first,
                    intent: intent, within: metadata)
                try await finish(firstPost, transition: (engine, intent, metadata))
            }
        } else {
            try await session.dispatch(command)
            try await finish()
        }
    }

    /// An idle original-object notice can follow a completely committed choice.
    /// Its saved visible sample is only a comparison baseline: two new whole
    /// witnesses and native health must prove the unique external transition.
    private func revalidateIdleMinimization(_ transition: StageMinimizationRevalidation,
        window: NativeSpaceWindow, scope: StageGroupScope, owner: StageEngineOwner,
        engine: StageEngineSession, metadata: StageMetadataReadScope, token: UUID,
        current: @escaping @MainActor () -> Bool) async throws -> (StageWindowSample, [UUID: SurfaceRect]) {
        let intent = transition.intent, baseline = transition.baseline, directory = store.directory
        let groups = store.groups(in: scope), members = groups.flatMap(\.members)
        guard intent.source.usesIdleBaseline, intent.window == window,
              baseline.scope == scope, baseline.generation == owner.generation, baseline.sequence > 0,
              let native = baseline.nativeID, native > 0, baseline.focus == window, baseline.foreignFocusScope == nil,
              let visible = baseline.windows[window], visible.lifetime == intent.lifetime,
              visible.visibility == .visible, visible.hiddenSpaceID == nil,
              let active = groups.first(where: { $0.verifiedActive == true && $0.members.contains { $0.windowHint == window } }),
              matchesActiveSet(active, groups: groups, sample: baseline),
              !journalCommitUnconfirmed, ledger.pending == nil, (ledger.releases ?? []).isEmpty,
              let journal = bytes else { throw StageSwitchError.recoveryRequired }
        if intent.source == .idleObservation {
            if let sibling = intent.expectedSibling {
                guard sibling != window, sibling.pid == window.pid, sibling.birth == window.birth,
                      active.members.count == 2, active.members.contains(where: { $0.windowHint == sibling }),
                      baseline.windows[sibling]?.visibility == .visible else { throw StageSwitchError.ownership }
            } else {
                guard active.members.count == 1,
                      baseline.windows.values.filter({ $0.visibility == .visible }).map(\.window) == [window]
                else { throw StageSwitchError.ownership }
            }
        }
        func authorityCurrent() -> Bool {
            current() && !Task.isCancelled && epoch == token && !journalCommitUnconfirmed && bytes == journal &&
                ledger.pending == nil && ledger.owner == owner && (ledger.releases ?? []).isEmpty &&
                engine.owner == owner && engine.qualifiedHiddenState == .stageSpace &&
                engine.hasMetadataReadScope(metadata) && engine.minimizationIsCurrent(intent) &&
                directory == store.directory && members.allSatisfy { member in
                    guard let state = baseline.windows[member.windowHint] else { return false }
                    return engine.mayManage(state) && store.isBound(member, to: state.lifetime)
                }
        }
        func contains(_ outer: SurfaceRect, _ inner: SurfaceRect) -> Bool {
            outer.geometry.isValid && inner.geometry.isValid && outer.width > 0 && outer.height > 0 &&
                outer.x <= inner.x && outer.y <= inner.y && outer.x + outer.width >= inner.x + inner.width &&
                outer.y + outer.height >= inner.y + inner.height
        }
        guard authorityCurrent() else { throw StageSwitchError.interrupted }
        try verifyJournal(); try store.verifyPersistedDirectory()
        var expected = baseline.windows, minimized = visible
        minimized.visibility = .minimized; expected[window] = minimized
        var observed: StageWindowSample?
        for _ in 0..<2 {
            let sample = try await engine.readMinimizationTransition(scope, intent: intent, baseline: baseline, within: metadata)
            if intent.source == .idleObservation {
                guard sample.focus == intent.expectedSibling else { throw StageSwitchError.ownership }
                if intent.expectedSibling == nil {
                    guard sample.hasMinimizedFocuslessOwner(window) else { throw StageSwitchError.ownership }
                }
            }
            guard authorityCurrent(), sample.sequence > (observed?.sequence ?? baseline.sequence),
                  sample.windows == expected, sample.focus != window, sample.foreignFocusScope == nil,
                  sample.focus.map({ sample.windows[$0]?.visibility == .visible }) != false,
                  sample.frontToBack == baseline.frontToBack.filter({ $0 != window }),
                  contains(sample.workArea, baseline.workArea),
                  observed.map({ sample.workArea == $0.workArea && sample.focus == $0.focus &&
                      sample.focuslessApplication == $0.focuslessApplication && sample.nativeFocusEndpoint == $0.nativeFocusEndpoint }) != false,
                  ledger.owned.allSatisfy({ $0.owner == owner && sample.windows[$0.hidden.window] == $0.hidden })
            else { throw StageSwitchError.recoveryRequired }
            observed = sample
        }
        guard let observed else { throw StageSwitchError.recoveryRequired }
        try await engine.checkHealth()
        guard authorityCurrent() else { throw StageSwitchError.interrupted }
        try verifyJournal(); try store.verifyPersistedDirectory()
        var layouts = [UUID: SurfaceRect]()
        if observed.workArea != baseline.workArea {
            for member in members {
                guard let relative = member.layout,
                      let layout = StageGroupWindow.relativeFrame(absolute(relative, work: baseline.workArea), in: observed.workArea)
                else { throw StageSwitchError.recoveryRequired }
                layouts[member.id] = layout
            }
        }
        return (observed, layouts)
    }

    /// The caller supplies the current explicit selection and its enrolled window identities.
    /// Spaces may start from a known desktop focus or restore an entirely retired workset.
    public func activate(_ group: UUID, member: UUID?, in scope: StageGroupScope,
                         consent: Bool, session: StageWindowSession,
                         resumingFrom: StageWindowSample? = nil,
                         onRetiredMemberFocus: (@MainActor (StageGroupDirectory.Group) -> Void)? = nil,
                         current: @escaping @MainActor () -> Bool = { true },
                         newerChoice: @MainActor () -> Bool = { false }) async throws {
        try await activate(group, member: member, in: scope, consent: consent, session: session,
            preparation: nil, resumingFrom: resumingFrom, onRetiredMemberFocus: onRetiredMemberFocus,
            current: current, newerChoice: newerChoice)
    }

    func activate(_ group: UUID, member: UUID?, in scope: StageGroupScope,
                  consent: Bool, session: StageWindowSession, preparation: PreparedStageActivation?,
                  resumingFrom: StageWindowSample? = nil,
                  onRetiredMemberFocus: (@MainActor (StageGroupDirectory.Group) -> Void)? = nil,
                  current: @escaping @MainActor () -> Bool = { true },
                  inputChanged: @escaping @MainActor () -> Bool = { false },
                  renewInput: @MainActor () -> Bool = { false },
                  newerChoice: @MainActor () -> Bool = { false }) async throws {
        var entryStep = "entry", reachedBackend = false
        defer {
            if !reachedBackend, ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil {
                let event: [String: Any] = ["event": "stageActivationBeforeBackendRejected",
                    "step": entryStep, "group": group.uuidString, "uptime": ProcessInfo.processInfo.systemUptime]
                if var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) {
                    data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
                }
            }
        }
        guard !busy else { throw StageSwitchError.busy }
        let previous = yieldedRestore
        if resumingFrom == nil { yieldedRestore = nil }
        guard !requiresRecovery, ledger.owner == nil || ledger.owner == session.engineOwner,
              ledger.owned.allSatisfy({ $0.owner == session.engineOwner }) else { throw StageSwitchError.recoveryRequired }
        guard consent, let mechanism = session.qualifiedHiddenState,
              (mechanism == .stageSpace && session.engineOwner?.backend == .spaces) ||
              (mechanism == .parked && session.engineOwner?.backend == .corner) else {
            throw StageSwitchError.unavailable
        }
        busy = true
        coldOpeningRevision = UUID()
        defer {
            busy = false
            if Task.isCancelled || !newerChoice() || requiresRecovery { yieldedRestore = nil }
        }
        let token = epoch, directory = store.directory
        func requireCurrentIntent() throws {
            guard epoch == token, !Task.isCancelled else { throw StageSwitchError.interrupted }
            if (session as? StageEngineSession)?.minimizationPending() == true { throw StageSwitchError.interrupted }
            if !current() { throw newerChoice() ? StageSwitchError.superseded : .interrupted }
        }
        try requireCurrentIntent()
        entryStep = "initial-witness"
        let warmPreparation: PreparedStageActivation?
        if let preparation, resumingFrom == nil {
            guard let engine = session as? StageEngineSession, preparation.sample.scope == scope else {
                throw StageSwitchError.interrupted
            }
            try engine.validateWarmSelection(preparation, sample: preparation.sample)
            warmPreparation = preparation
        } else { warmPreparation = try await (session as? StageEngineSession)?.prepareWarmSelection(scope) }
        var first: StageWindowSample
        if let warmPreparation { first = warmPreparation.sample }
        else { first = try await session.read(scope) }
        try requireCurrentIntent()
        if let resumingFrom {
            guard let previous, previous.group == group, previous.owner == session.engineOwner,
                  previous.matches(resumingFrom), previous.matches(first), first.sequence > resumingFrom.sequence
            else { throw StageSwitchError.interrupted }
        }
        entryStep = "participating-groups"
        let groups = store.participatingGroups(in: scope) { key in
            guard let state = first.windows[key], session.mayManage(state) else { return nil }
            return state.lifetime
        }
        guard let target = groups.first(where: { $0.id == group }) else { throw StageSwitchError.incomplete }
        entryStep = "complete-enrollment"
        let enrolled = groups.flatMap(\.members), enrolledIDs = Set(enrolled.map(\.windowHint))
        guard epoch == token, first.scope == scope, first.workArea.width > 0, first.workArea.height > 0,
              enrolledIDs.count == enrolled.count, enrolledIDs.isSubset(of: Set(first.windows.keys)),
              first.windows.allSatisfy({ $0.key == $0.value.window }),
              enrolled.allSatisfy({ m in first.windows[m.windowHint].map { state in store.isBound(m, to: state.lifetime) } == true }),
              mechanism == .stageSpace || groups.contains(where: { $0.verifiedActive == true }) ||
                  first.focus.map(enrolledIDs.contains) == true
        else { throw StageSwitchError.incomplete }
        // A Spaces click can restore the last yellow-minimized group or start from
        // Finder's desktop. Consent, the selected retained window and all bystanders
        // were verified above; restore/focus the incoming group before retiring any
        // other window. The historical Corner first-focus requirement stays local.
        entryStep = "retained-ownership"
        let originalHeld = ledger.owned.filter { $0.scope == scope }
        let held = Dictionary(uniqueKeysWithValues: originalHeld.map { ($0.hidden.window,$0) })
        guard originalHeld.allSatisfy({ enrolledIDs.contains($0.hidden.window) && first.windows[$0.hidden.window] == $0.hidden }) else {
            throw StageSwitchError.ownership
        }
        // An independently observed user-minimized window remains in its workset. It has no engine lease.
        let members = enrolled.filter { m in
            guard let state = first.windows[m.windowHint] else { return false }
            return held[m.windowHint] != nil || state.visibility != .minimized || state.hiddenSpaceID != nil
        }
        let ids = Set(members.map(\.windowHint))
        guard ids.allSatisfy({ held[$0] != nil || first.windows[$0]?.visibility == .visible }) else { throw StageSwitchError.ownership }
        entryStep = "preferred-member"
        guard let preferred = target.focusMember(requested: member, including: { ids.contains($0.windowHint) }) else {
            throw StageSwitchError.incomplete
        }
        if ledger.owner != nil, let active = groups.first(where: { $0.verifiedActive == true }),
           !matchesActiveSet(active, groups: groups, sample: first) { throw StageSwitchError.interrupted }
        let activeMembers = target.members.filter { ids.contains($0.windowHint) }, targets = Set(activeMembers.map(\.windowHint))
        // Capture the actual order before retirement. Hidden windows have no meaningful
        // onscreen rank; their last visible order survives in this coordinator instead.
        for visibleGroup in groups {
            let keys = Set(visibleGroup.members.filter { ids.contains($0.windowHint) }.map(\.windowHint))
            let order = first.frontToBack.filter(keys.contains)
            if !keys.isEmpty, order.count == keys.count, Set(order) == keys,
               keys.allSatisfy({ first.windows[$0]?.visibility == .visible }) {
                groupStacking[visibleGroup.id] = order
            }
        }
        let expectedStack = groupStacking[group].flatMap { order -> [NativeSpaceWindow]? in
            guard order.count == targets.count, Set(order) == targets else { return nil }
            return [preferred.windowHint] + order.filter { $0 != preferred.windowHint }
        }
        let automaticLayout: [UUID: SurfaceRect]?
        let manuallyArranged = activeMembers.contains { member in
            guard let saved = member.layout, let state = first.windows[member.windowHint],
                  state.visibility == .visible, held[member.windowHint] == nil else { return false }
            return !matches(state.frame, absolute(saved, work: first.workArea))
        }
        if mechanism == .stageSpace, target.needsAutomaticLayout == true, manuallyArranged {
            // A manual adjustment made after discovery also wins over first layout.
            automaticLayout = [:]
        } else if mechanism == .stageSpace, target.needsAutomaticLayout == true,
           let context = try session.automaticLayout(for: activeMembers.map(\.windowHint), in: scope, currentWorkArea: first.workArea) {
            automaticLayout = StageGroupAutomaticLayout.frames(for: activeMembers, in: first.workArea, context: context)
        } else { automaticLayout = nil }
        let alreadyVisible = automaticLayout == nil && target.verifiedActive == true && first.focus.map(targets.contains) == true &&
            Set(held.keys) == ids.subtracting(targets)
        let selectingVisibleMember = alreadyVisible && member == preferred.id && targets.count > 1 &&
            first.focus != preferred.windowHint
        var targetLayouts = [UUID: SurfaceRect]()
        for m in activeMembers {
            if let planned = automaticLayout?[m.id] { targetLayouts[m.id] = planned }
            else if alreadyVisible || (held[m.windowHint] == nil && first.windows[m.windowHint]?.visibility == .visible) {
                guard let current = first.windows[m.windowHint],
                      let layout = StageGroupWindow.relativeFrame(current.frame, in: first.workArea) else { throw StageSwitchError.incomplete }
                targetLayouts[m.id] = layout
            } else { targetLayouts[m.id] = m.layout }
        }
        let otherIDs = first.windows.keys.filter { !ids.contains($0) }
        let intent = UUID(), owner = session.engineOwner
        let ownsScope = ledger.owner == owner && (ledger.activeScopes ?? []).contains(scope)
        guard owner == nil || (first.nativeID ?? 0) > 0 else { throw StageSwitchError.unavailable }
        entryStep = "backend-owner"
        if let owner {
            // An unavailable corner is known before showing another member or transferring the keyboard.
            let outgoing = first.windows.values.filter { ids.contains($0.window) && !targets.contains($0.window) && held[$0.window] == nil }
            if !outgoing.isEmpty && mechanism == .parked {
                guard outgoing.allSatisfy({ $0.frame.height.isFinite && $0.frame.height > 0 }) else { throw StageSwitchError.incomplete }
                let bottomOnly = outgoing.contains { $0.frame.height > StageWindowState.maximumParkedExtent }
                try await session.checkRetirementSurface(first, bottomOnly: bottomOnly)
                try requireCurrentIntent()
            }
            // Record the worker before preparing it. A failed health check cannot imply a window was hidden.
            entryStep = "owner-journal"
            if ownsScope { try verifyJournal() }
            else {
                try update {
                    $0.owner = owner
                    if !($0.activeScopes ?? []).contains(scope) { $0.activeScopes = ($0.activeScopes ?? []) + [scope] }
                }
            }
            reachedBackend = true
            if let warmPreparation, let engine = session as? StageEngineSession {
                try engine.consumeWarmSelection(warmPreparation, sample: first)
            } else {
                try await session.prepareBackend(first)
                try requireCurrentIntent()
                let postLaunch = try await session.read(scope)
                try requireCurrentIntent()
                guard epoch == token, session.qualifiedHiddenState == mechanism, session.engineOwner == owner,
                      postLaunch.scope == scope, postLaunch.generation == first.generation, postLaunch.sequence > first.sequence,
                      postLaunch.nativeID == first.nativeID, postLaunch.workArea == first.workArea,
                      postLaunch.windows == first.windows, postLaunch.focus == first.focus,
                      postLaunch.foreignFocusScope == first.foreignFocusScope else { throw StageSwitchError.interrupted }
                first = postLaunch
            }
            if mechanism == .stageSpace {
                // Include the selected group's already visible windows, which
                // may never have passed through HIDE/SHOW. These are read-only
                // receipts using real group/member/lifetime IDs, not window writes.
                for registeredGroup in groups {
                    for member in registeredGroup.members where ids.contains(member.windowHint) {
                        guard let state = first.windows[member.windowHint], state.visibility == .visible else { continue }
                        let observation = StageWindowCommand(intent: UUID(), group: registeredGroup.id, member: member.id,
                            generation: first.generation, scope: scope, nativeID: first.nativeID,
                            action: .show, before: state, restoring: false, restoreFrame: nil)
                        try await session.rememberVisible(observation)
                        try requireCurrentIntent()
                    }
                }
            }
        }
        var last = first
        var inputRetirementOnly = false
        var unsubmittedInputCommand: StageWindowCommand?
        var completedPlacementReadOnly: (journal: Data, directory: StageGroupDirectory)?
        func canCompletePlacedSelection() -> Bool {
            guard let owner, owner.backend == .spaces, mechanism == .stageSpace,
                  epoch == token, !Task.isCancelled, session.engineOwner == owner,
                  session.qualifiedHiddenState == mechanism, ledger.owner == owner,
                  (ledger.activeScopes ?? []).contains(scope),
                  (session as? StageEngineSession)?.hasActiveSpacesChannel == true,
                  (session as? StageEngineSession)?.minimizationPending() == false,
                  !journalCommitUnconfirmed, (ledger.releases ?? []).isEmpty,
                  let pending = ledger.pending, pending.intent == intent, pending.owner == owner,
                  pending.scope == scope, pending.generation == first.generation, pending.target == group,
                  pending.nativeID == first.nativeID, pending.workArea == first.workArea,
                  pending.preferred == preferred.windowHint, !pending.verifiedDirectoryCommit,
                  pending.yieldedFocus == nil, pending.focusAtCancellation == nil, pending.focusAtSurfaceInterruption == nil,
                  pending.entries.contains(where: { if case .place = $0.action { return true }; return false }),
                  pending.entries.allSatisfy({ $0.intent != nil && $0.after != nil && $0.undoIntent == nil &&
                      $0.undoBefore == nil && $0.measuredReturnIntent == nil && $0.guardianPending == nil }),
                  last.sequence > first.sequence, last.scope == scope, last.generation == first.generation,
                  last.nativeID == first.nativeID, last.workArea == first.workArea,
                  last.focus == preferred.windowHint, last.foreignFocusScope == nil,
                  directory.hasSameWindowGroups(as: store.directory, in: scope),
                  expectedStack.map({ last.frontToBack.filter(targets.contains) == $0 }) != false else { return false }
            var expected = Dictionary(uniqueKeysWithValues: pending.before.map { ($0.window, $0) })
            for entry in pending.entries { expected[entry.before.window] = entry.after }
            let parked = ledger.owned.filter { $0.scope == scope }, outgoing = ids.subtracting(targets)
            guard last.windows == expected, parked.count == outgoing.count,
                  Set(parked.map { $0.hidden.window }) == outgoing,
                  parked.allSatisfy({ last.windows[$0.hidden.window] == $0.hidden }) else { return false }
            // All actual write-loop conditions are already satisfied. An earlier
            // sealed PLACE never permits finishing a still-unwritten later member.
            return activeMembers.allSatisfy { member in
                guard let state = last.windows[member.windowHint], state.visibility == .visible,
                      state.hiddenSpaceID == nil else { return false }
                return targetLayouts[member.id].map { matches(state.frame, absolute($0, work: first.workArea)) } ?? true
            }
        }
        func inputSettlementAvailable() -> Bool {
            ownsScope && mechanism == .stageSpace && automaticLayout == nil && target.needsAutomaticLayout != true &&
                epoch == token && !Task.isCancelled && session.engineOwner == owner &&
                session.qualifiedHiddenState == mechanism && ledger.owner == owner &&
                (session as? StageEngineSession)?.hasActiveSpacesChannel == true &&
                (session as? StageEngineSession)?.minimizationPending() == false
        }
        func requireReadOnlySelection() throws {
            if let completion = completedPlacementReadOnly {
                guard bytes == completion.journal, store.directory == completion.directory,
                      canCompletePlacedSelection() else { throw StageSwitchError.interrupted }
            } else {
                guard inputSettlementAvailable() else { throw StageSwitchError.interrupted }
            }
            if newerChoice() { throw StageSwitchError.superseded }
            guard current() || inputChanged() else { throw StageSwitchError.interrupted }
        }
        // Local to this activation: its entry health has passed above. If an
        // ordinary visibility writer omits the intermediate full-slot census,
        // finish that census before committing or handing off its proven prefix.
        var requiresSelectionHealth = false
        var departingFocus: (group: UUID, member: UUID)?
        func requireFocus(_ sample: StageWindowSample, _ expected: NativeSpaceWindow?, deferringToMinimization: Bool = true) throws {
            guard sample.focus == expected else {
                if !deferringToMinimization || (session as? StageEngineSession)?.minimizationPending() != true {
                    invalidate()
                    if let focus = sample.focus, ledger.pending != nil { try update { $0.pending?.yieldedFocus = focus } }
                }
                throw StageSwitchError.interrupted
            }
        }
        // Check the session directly, without capturing it in nested predicates.
        @MainActor func validate(_ next: StageWindowSample, after sequence: UInt64? = nil,
                                reusingLastForPreflight: Bool = false) throws -> StageWindowSample {
            guard epoch == token, directory.hasSameWindowGroups(as: store.directory, in: scope), session.qualifiedHiddenState == mechanism, session.engineOwner == owner,
                  next.nativeID == first.nativeID,
                  next.scope == scope, next.generation == first.generation, next.workArea == first.workArea,
                  (next.sequence > (sequence ?? last.sequence) ||
                    (sequence == nil && reusingLastForPreflight && next.sequence == last.sequence &&
                     next.windows == last.windows && next.focus == last.focus &&
                     next.foreignFocusScope == last.foreignFocusScope && next.frontToBack == last.frontToBack)),
                  next.windows.keys == first.windows.keys,
                  next.windows.allSatisfy({ $0.key == $0.value.window && $0.value.lifetime == first.windows[$0.key]?.lifetime })
            else { throw StageSwitchError.interrupted }
            for member in enrolled {
                guard let state = next.windows[member.windowHint],
                      session.mayManage(state), store.isBound(member, to: state.lifetime)
                else { throw StageSwitchError.interrupted }
            }
            guard otherIDs.allSatisfy({ next.windows[$0] == first.windows[$0] }) else { throw StageSwitchError.interrupted }
            return next
        }
        func read(within metadata: StageMetadataReadScope? = nil) async throws -> StageWindowSample {
            let next: StageWindowSample
            if let metadata, let engine = session as? StageEngineSession {
                next = try await engine.read(scope, within: metadata)
            } else { next = try await session.read(scope) }
            return try validate(next)
        }
        func retireObservedPrefix(_ pending: Transaction) throws {
            var layouts = [UUID: SurfaceRect]()
            for entry in pending.entries where entry.action == .hide {
                guard let member = entry.member, let frame = StageGroupWindow.relativeFrame(entry.before.frame, in: first.workArea),
                      ledger.owned.contains(where: { $0.owner == owner && $0.scope == scope && $0.member == member &&
                          $0.original == entry.before && $0.hidden == entry.after }) else { throw StageSwitchError.recoveryRequired }
                layouts[member] = frame
            }
            let activeBefore = onRetiredMemberFocus == nil ? nil : store.groups(in: scope).first { $0.id == group && $0.verifiedActive == true }
            try store.saveObservedActivity(nil, in: scope, expected: directory, verifiedLayouts: layouts,
                                           departingFocus: departingFocus)
            try update { $0.pending = nil }
            // A queued click on this same two-or-more-member card can arrive after
            // its focus write but before this verified prefix clears active status.
            // Notify only after the original receipt has settled and its WAL closed.
            if let onRetiredMemberFocus, let activeBefore, activeBefore.members.count > 1,
               pending.entries.count == 1, let entry = pending.entries.first, entry.action == .focus,
               entry.group == group, entry.after != nil, last.focus == entry.before.window,
               activeBefore.members.contains(where: { $0.id == entry.member && $0.windowHint == entry.before.window }) {
                var expected = activeBefore
                expected.verifiedActive = nil
                if store.groups(in: scope).contains(expected) { onRetiredMemberFocus(activeBefore) }
            }
            let resumed = resumingFrom == nil ? nil : previous
            let shown = Set(pending.entries.filter { $0.action == .show && $0.group == group }.compactMap(\.member))
                .union(resumed?.shown ?? [])
            if let owner, !shown.isEmpty {
                yieldedRestore = .init(group: group, owner: owner, sample: last,
                    formerLeases: resumed?.formerLeases ?? originalHeld.filter { $0.group == group && $0.owner == owner }, shown: shown)
            }
        }
        func verifySelection(reusing confirmations: SelectionConfirmations? = nil,
                             completingAfterInput: Bool = false,
                             finalRead: (@MainActor (StageWindowSample?) -> StageFinalMinimizationRead?)? = nil) async throws {
            func requireCompletionIntent() throws {
                if completingAfterInput { try requireReadOnlySelection() }
                else { try requireCurrentIntent() }
            }
            let sealedJournal = bytes, sealedDirectory = store.directory
            let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
            var confirmation = 0, evaluatedCount = 0, evaluated = [String]()
            var observed: StageWindowSample?
            func key(_ value: NativeSpaceWindow?) -> Any {
                guard let value else { return NSNull() }
                return ["pid": value.pid, "birth": value.birth, "window": value.number] as [String: Any]
            }
            func frame(_ value: SurfaceRect) -> [Any] {
                [value.x, value.y, value.width, value.height].map { $0.isFinite ? $0 as Any : NSNull() }
            }
            func state(_ value: StageWindowState?) -> Any {
                guard let value else { return NSNull() }
                return ["identity": key(value.window), "lifetime": value.lifetime.uuidString,
                        "frame": frame(value.frame), "visibility": value.visibility.rawValue,
                        "hiddenSpace": value.hiddenSpaceID.map { $0 as Any } ?? NSNull()] as [String: Any]
            }
            func keys(_ values: [NativeSpaceWindow]) -> [String: Any] {
                ["count": values.count, "truncated": values.count > 64, "values": values.prefix(64).map { key($0) }]
            }
            func states(_ values: [NativeSpaceWindow: StageWindowState]) -> [String: Any] {
                let order = values.keys.sorted { ($0.pid, $0.birth, $0.number) < ($1.pid, $1.birth, $1.number) }
                return ["count": values.count, "truncated": values.count > 64,
                        "values": order.prefix(64).map { state(values[$0]) }]
            }
            func scopeFacts(_ value: StageGroupScope?) -> Any {
                guard let value else { return NSNull() }
                return ["display": value.display.uuidString, "space": value.nativeSpace.uuidString]
            }
            func checked(_ value: Bool, _ reason: String, facts: () -> [String: Any]) -> Bool {
                guard tracing else { return value }
                evaluatedCount += 1
                if evaluated.count < 64 { evaluated.append(reason) }
                if !value {
                    let event: [String: Any] = ["event": "stageSelectionVerificationRejected", "reason": reason,
                        "group": group.uuidString, "intent": intent.uuidString, "generation": first.generation.uuidString,
                        "scope": scopeFacts(scope), "confirmation": confirmation,
                        "lastSequence": last.sequence, "sequence": observed.map { $0.sequence as Any } ?? NSNull(),
                        "preferredFocus": key(preferred.windowHint), "actualFocus": key(observed?.focus),
                        "evaluated": evaluated, "evaluatedCount": evaluatedCount, "evaluatedTruncated": evaluatedCount > 64,
                        "comparison": facts(), "uptime": ProcessInfo.processInfo.systemUptime]
                    if var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) {
                        data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
                    }
                }
                return value
            }
            let parked = ledger.owned.filter { $0.scope == scope }
            let parkedIDs = Set(parked.map { $0.hidden.window }), expectedParkedIDs = ids.subtracting(targets)
            guard checked(parkedIDs == expectedParkedIDs, "parked-members", facts: {
                ["expected": keys(Array(expectedParkedIDs)), "actual": keys(Array(parkedIDs))]
            }) else { throw StageSwitchError.incomplete }
            if let confirmations {
                guard owner?.backend == .spaces, let first = confirmations.samples.first,
                      let final = confirmations.samples.last,
                      confirmations.samples.count == 1 || confirmations.samples.count == 2,
                      first.sequence > confirmations.beforeSequence, final.sequence == last.sequence,
                      final.windows == last.windows, final.focus == last.focus,
                      final.foreignFocusScope == last.foreignFocusScope,
                      final.frontToBack == last.frontToBack
                else { throw StageSwitchError.interrupted }
            }
            let reusedCount = confirmations?.samples.count ?? 0
            var confirmationSequence = confirmations?.beforeSequence ?? last.sequence
            var confirmedSequences = [UInt64]()
            var completedWithPostWriteObservations = false
            var retainedMinimizationHandoff: StageFinalMinimizationRead?
            for index in 0..<(confirmations == nil ? 3 : reusedCount + 1) {
                try requireCompletionIntent()
                let next: StageWindowSample
                if let confirmations, index < reusedCount {
                    // These samples were actually read after the completed writes,
                    // under the metadata scope still owning this call.
                    // Re-run every final selection comparison; do not turn the
                    // coordinator's last state into another physical observation.
                    next = try validate(confirmations.samples[index], after: confirmationSequence)
                } else {
                    if let confirmations, index == reusedCount {
                        // The actual post-write observations above have already
                        // passed every final comparison. Keep the original
                        // minimize receiver armed across the last health await;
                        // an absent receiver retains the fresh fallback read.
                        retainedMinimizationHandoff = finalRead?(nil)
                        if finalRead == nil || retainedMinimizationHandoff?.isCurrent == true,
                           let engine = session as? StageEngineSession,
                           engine.hasMetadataReadScope(confirmations.metadata) {
                            completedWithPostWriteObservations = true
                            break
                        }
                    }
                    next = try await read(within: confirmations?.metadata)
                    if confirmations != nil, index == reusedCount { _ = finalRead?(next) }
                }
                try requireCompletionIntent()
                if finalRead != nil, confirmations != nil, index == reusedCount {
                    // The caller still holds the exact HIDE scope. A complete
                    // minimize sample must reach its read-only proof before we
                    // classify its lost focus as an unrelated takeover.
                    guard next.focus == preferred.windowHint else { throw StageSwitchError.interrupted }
                } else { try requireFocus(next, preferred.windowHint) }
                confirmation = index + 1; observed = next; evaluated.removeAll(keepingCapacity: true); evaluatedCount = 0
                // Only the original comparisons run, in their original short-circuit order.
                // A failed comparison logs its already-read values; later checks stay unevaluated.
                guard checked(next.foreignFocusScope == nil, "foreign-focus", facts: {
                          ["expected": NSNull(), "actual": scopeFacts(next.foreignFocusScope)]
                      }), checked(next.windows == last.windows, "window-states", facts: {
                          ["expected": states(last.windows), "actual": states(next.windows)]
                      }), expectedStack.map({ expected in
                          let actual = next.frontToBack.filter(targets.contains)
                          return checked(actual == expected, "stack", facts: { ["expected": keys(expected), "actual": keys(actual)] })
                      }) != false,
                      parked.allSatisfy({ entry in
                          let actual = next.windows[entry.hidden.window]
                          return checked(actual == entry.hidden, "parked-state", facts: {
                              ["expected": state(entry.hidden), "actual": state(actual)]
                          })
                      }),
                      activeMembers.allSatisfy({ m in
                          guard let value = next.windows[m.windowHint] else {
                              return checked(false, "active-member-missing", facts: { ["expected": key(m.windowHint), "actual": NSNull()] })
                          }
                          guard checked(value.visibility == .visible, "active-member-visible", facts: {
                              ["expected": StageWindowState.Visibility.visible.rawValue, "actual": state(value)]
                          }) else { return false }
                          return targetLayouts[m.id].map { relative in
                              let expected = absolute(relative, work: first.workArea)
                              return checked(matches(value.frame, expected), "active-member-frame", facts: {
                                  ["identity": key(m.windowHint), "expected": frame(expected), "actual": frame(value.frame)]
                              })
                          } ?? true
                      }) else { throw StageSwitchError.incomplete }
                confirmationSequence = next.sequence
                confirmedSequences.append(next.sequence)
                // Rechecking the supplied values must not move the current
                // read sequence backwards, even transiently.
                if confirmations == nil || index == reusedCount { last = next }
            }
            if !parked.isEmpty || requiresSelectionHealth {
                // Check every retained slot and its occupants at the selection
                // boundary, including after the last SHOW emptied the ledger.
                // Corner also needs the owning compositor/pointer-shield proof.
                do {
                    try await session.checkHealth()
                } catch StageSwitchError.workAreaObstructed {
                    // Keep the user's last verified focus when releasing this fully observed
                    // prefix. A new click, an unknown primitive or a different focus cannot use it.
                    if epoch == token, !Task.isCancelled, current(), ledger.pending?.intent == intent {
                        try update { $0.pending?.focusAtSurfaceInterruption = last.focus }
                    }
                    throw StageSwitchError.workAreaObstructed
                }
                // Only a visibility scope may retire its settled prefix for a
                // newer card here. FOCUS and PLACE keep their separate, fresh
                // prefix-settlement reads when the selection is superseded.
                if let confirmations, confirmations.samples.count == 2,
                   confirmations.metadata.purpose == .hide || confirmations.metadata.purpose == .show,
                   let sealedJournal, let engine = session as? StageEngineSession,
                   !current(), newerChoice(), epoch == token, !Task.isCancelled, !engine.minimizationPending(),
                   engine.hasMetadataReadScope(confirmations.metadata),
                   session.engineOwner == owner, session.qualifiedHiddenState == mechanism,
                   !journalCommitUnconfirmed, bytes == sealedJournal, ledger.owner == owner,
                   store.directory == sealedDirectory, directory.hasSameWindowGroups(as: sealedDirectory, in: scope),
                   (ledger.releases ?? []).isEmpty, let pending = ledger.pending,
                   pending.intent == intent, pending.owner == owner, !pending.verifiedDirectoryCommit,
                   pending.yieldedFocus == nil, pending.focusAtSurfaceInterruption == nil, pending.focusAtCancellation == nil,
                   pending.entries.allSatisfy({ $0.after != nil && $0.undoIntent == nil &&
                       $0.measuredReturnIntent == nil && $0.guardianPending == nil }),
                   enrolled.allSatisfy({ member in
                       guard let state = last.windows[member.windowHint] else { return false }
                       return session.mayManage(state) && store.isBound(member, to: state.lifetime)
                   }) {
                    // The complete post-write comparisons and the owning worker's
                    // last health query have already passed, just as for a normal
                    // commit. A newer choice only retires that sealed prefix here:
                    // no window write, old activity commit, or lease release follows.
                    // This does not assert that the samples postdate the new input;
                    // the successor must still prove its own fresh physical state.
                    try verifyJournal()
                    try store.verifyPersistedDirectory()
                    try retireObservedPrefix(pending)
                    StageEngineLifecycleTrace.record("selection-yielded-after-final-verification", [
                        "intent": intent.uuidString, "group": group.uuidString,
                        "metadata": confirmations.metadata.id.uuidString, "sequences": confirmedSequences,
                        "owned": ledger.owned.count])
                    throw StageSwitchError.superseded
                }
                try requireCompletionIntent()
                guard session.engineOwner == owner, session.qualifiedHiddenState == mechanism,
                      directory.hasSameWindowGroups(as: store.directory, in: scope) else { throw StageSwitchError.interrupted }
            }
            if completingAfterInput {
                // Input can legitimately change during the final health await.
                // Re-observe the actual group afterwards; do not lend an old HID
                // permit or its earlier samples to the read-only commit.
                let confirmed = last
                let final = try await read()
                try requireReadOnlySelection()
                try requireFocus(final, preferred.windowHint)
                guard final.windows == confirmed.windows, final.foreignFocusScope == nil,
                      expectedStack.map({ final.frontToBack.filter(targets.contains) == $0 }) != false
                else { throw StageSwitchError.interrupted }
                last = final
            }
            if completedWithPostWriteObservations, let confirmations {
                // Health is the only remaining suspension after the confirmed
                // observations. Recheck their exact authority and live bindings before
                // committing, without inventing another physical observation.
                guard let engine = session as? StageEngineSession,
                      engine.hasMetadataReadScope(confirmations.metadata),
                      finalRead == nil || retainedMinimizationHandoff?.isCurrent == true,
                      enrolled.allSatisfy({ member in
                          guard let state = last.windows[member.windowHint] else { return false }
                          return session.mayManage(state) && store.isBound(member, to: state.lifetime)
                      }) else { throw StageSwitchError.interrupted }
            }
            if let confirmations, ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil {
                let event: [String: Any] = ["event": "stageSelectionVerificationBatch", "intent": intent.uuidString,
                    "group": group.uuidString, "metadata": confirmations.metadata.id.uuidString,
                    "sequences": confirmedSequences, "reusedPostWriteObservations": reusedCount,
                    "newFinalObservations": confirmedSequences.count - reusedCount, "uptime": ProcessInfo.processInfo.systemUptime]
                if var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) {
                    data.append(0x0a); try? FileHandle.standardError.write(contentsOf: data)
                }
            }
        }
        // Reselecting an intact, focused workset only observes. Its previously committed leases remain authoritative.
        if ownsScope, alreadyVisible, first.focus == preferred.windowHint, first.foreignFocusScope == nil,
           target.selectedMember == preferred.id, activeMembers.allSatisfy({ targetLayouts[$0.id] == $0.layout }),
           expectedStack.map({ first.frontToBack.filter(targets.contains) == $0 }) != false {
            try await verifySelection()
            try verifyJournal()
            try store.verifyPersistedDirectory()
            return
        }
        try update {
            $0.pending = .init(scope: scope, generation: first.generation, target: group, preferred: preferred.windowHint,
                originalFocus: first.focus, before: Array(first.windows.values), ownedBefore: originalHeld,
                owner: owner, intent: intent, nativeID: first.nativeID, workArea: first.workArea)
        }
        var verifiedLayouts = alreadyVisible || automaticLayout != nil ? targetLayouts : [:]
        var selectionCommitted = false
        var minimizationTransitionAttempted = false
        // Preparation above has enrolled this owner and bound every visible
        // original, including on its first selection. Continue from that actual
        // ownership, not whether this scope was owned before preparation.
        let preparedScope = owner?.backend == .spaces && ledger.owner == owner &&
            (ledger.activeScopes ?? []).contains(scope)
        // Only this group's explicit first automatic layout may extend the
        // owned transaction. A returning manual layout keeps its observed path.
        let continuingFirstLayout = preparedScope && target.needsAutomaticLayout == true &&
            automaticLayout?.isEmpty == false && !manuallyArranged
        var continuation = preparedScope && (automaticLayout == nil || continuingFirstLayout) && !selectingVisibleMember
            ? (session as? StageEngineSession)?.beginSelectionContinuation(first) : nil
        var continuationNeedsSettlement = false
        defer { if let continuation { (session as? StageEngineSession)?.endSelectionContinuation(continuation) } }
        func endContinuation() {
            if let continuation { (session as? StageEngineSession)?.endSelectionContinuation(continuation) }
            continuation = nil
        }
        func settleContinuation(within metadata: StageMetadataReadScope? = nil,
                                unfinishedFocusAfterInput: Bool = false) async throws -> StageWindowSample? {
            guard continuationNeedsSettlement else { endContinuation(); return nil }
            guard let value = continuation else { throw StageSwitchError.recoveryRequired }
            let expected = value.windows, focus = value.focus
            // The witness consumes the completed originals at read entry and
            // revokes their write continuation before reading again. Keep those
            // real receipts available to reconcile a restored sidebar appearance.
            defer { endContinuation() }
            let observed = try await read(within: metadata)
            guard observed.windows == expected, observed.foreignFocusScope == nil,
                  observed.focus == focus || (unfinishedFocusAfterInput && observed.focus == preferred.windowHint) else {
                throw StageSwitchError.interrupted
            }
            last = observed
            continuationNeedsSettlement = false
            return observed
        }
        func yieldToObservedMinimization(_ minimized: StageWindowMinimization, baseline: StageWindowSample,
            completing: (command: StageWindowCommand, after: StageWindowState)? = nil,
            within metadata: StageMetadataReadScope? = nil) async throws -> Never {
            guard let engine = session as? StageEngineSession, let owner, owner.backend == .spaces,
                  !journalCommitUnconfirmed, let sealedJournal = bytes,
                  let pending = ledger.pending, pending.intent == intent, pending.owner == owner,
                  pending.scope == scope, pending.generation == first.generation, pending.target == group,
                  pending.nativeID == first.nativeID, pending.workArea == first.workArea,
                  !pending.verifiedDirectoryCommit, pending.yieldedFocus == nil,
                  pending.focusAtSurfaceInterruption == nil, pending.focusAtCancellation == nil,
                  !pending.entries.isEmpty, (ledger.releases ?? []).isEmpty,
                  minimized.window == preferred.windowHint, let visible = baseline.windows[minimized.window],
                  visible.lifetime == minimized.lifetime, visible.visibility == .visible, visible.hiddenSpaceID == nil,
                  baseline.generation == first.generation, baseline.scope == scope, baseline.nativeID == first.nativeID,
                  baseline.workArea == first.workArea, baseline.focus == minimized.window, baseline.foreignFocusScope == nil
            else { throw StageSwitchError.recoveryRequired }

            var proven = pending
            if let completing {
                let command = completing.command, after = completing.after
                guard let metadata, engine.hasMetadataReadScope(metadata), command.action == .hide,
                      !command.restoring, command.generation == first.generation, command.scope == scope,
                      command.nativeID == first.nativeID, command.before.visibility == .visible,
                      command.before.window != minimized.window, command.before.frame == after.frame,
                      command.before.window == after.window, command.before.lifetime == after.lifetime,
                      after.visibility == .stageSpace, (after.hiddenSpaceID ?? 0) > 0, after.hiddenSpaceID != first.nativeID,
                      !ledger.owned.contains(where: { $0.hidden.window == after.window }),
                      let entry = proven.entries.last, entry.intent == command.intent, entry.action == .hide,
                      entry.before == command.before, entry.group == command.group, entry.member == command.member,
                      entry.after == nil, entry.undoIntent == nil, entry.undoBefore == nil,
                      entry.measuredReturnIntent == nil, entry.guardianPending == nil
                else { throw StageSwitchError.recoveryRequired }
                proven.entries[proven.entries.count - 1].after = after
            }
            guard proven.entries.allSatisfy({ $0.intent != nil && $0.after != nil && $0.undoIntent == nil &&
                $0.undoBefore == nil && $0.measuredReturnIntent == nil && $0.guardianPending == nil })
            else { throw StageSwitchError.recoveryRequired }
            var expected = Dictionary(uniqueKeysWithValues: proven.before.map { ($0.window, $0) })
            for entry in proven.entries { expected[entry.before.window] = entry.after }
            guard expected == baseline.windows else { throw StageSwitchError.recoveryRequired }
            var retired = visible; retired.visibility = .minimized
            expected[minimized.window] = retired

            func authorityCurrent() -> Bool {
                !Task.isCancelled && epoch == token && !journalCommitUnconfirmed && bytes == sealedJournal &&
                    session.engineOwner == owner && session.qualifiedHiddenState == mechanism && ledger.owner == owner &&
                    engine.minimizationObservationIsCurrent(minimized) && metadata.map(engine.hasMetadataReadScope) != false &&
                    ledger.pending?.intent == pending.intent && ledger.pending?.entries.count == pending.entries.count &&
                    ledger.pending?.verifiedDirectoryCommit == false && (ledger.releases ?? []).isEmpty &&
                    directory.hasSameWindowGroups(as: store.directory, in: scope) &&
                    enrolled.allSatisfy { member in
                        guard let state = baseline.windows[member.windowHint] else { return false }
                        return session.mayManage(state) && store.isBound(member, to: state.lifetime)
                    }
            }
            func contains(_ outer: SurfaceRect, _ inner: SurfaceRect) -> Bool {
                outer.geometry.isValid && inner.geometry.isValid && outer.width > 0 && outer.height > 0 &&
                    outer.x <= inner.x && outer.y <= inner.y &&
                    outer.x + outer.width >= inner.x + inner.width && outer.y + outer.height >= inner.y + inner.height
            }
            guard authorityCurrent() else { throw StageSwitchError.recoveryRequired }
            try verifyJournal()
            var observed: StageWindowSample?
            for _ in 0..<2 {
                let next = try await engine.readMinimizationTransition(scope, intent: minimized, baseline: baseline, within: metadata)
                guard authorityCurrent(), next.sequence > (observed?.sequence ?? baseline.sequence),
                      next.windows == expected, next.foreignFocusScope == nil, next.focus != minimized.window,
                      next.focus.map({ next.windows[$0]?.visibility == .visible }) != false,
                      observed.map({ next.focus == $0.focus && next.workArea == $0.workArea }) != false,
                      next.frontToBack == baseline.frontToBack.filter({ $0 != minimized.window }),
                      contains(next.workArea, first.workArea),
                      ledger.owned.allSatisfy({ $0.owner == owner && next.windows[$0.hidden.window] == $0.hidden })
                else { throw StageSwitchError.recoveryRequired }
                observed = next
            }
            guard let observed else { throw StageSwitchError.recoveryRequired }
            if !ledger.owned.isEmpty || completing != nil || requiresSelectionHealth { try await session.checkHealth() }
            guard authorityCurrent() else { throw StageSwitchError.recoveryRequired }
            try verifyJournal()
            try store.verifyPersistedDirectory()

            var layouts = [UUID: SurfaceRect]()
            for entry in proven.entries where entry.action == .hide {
                guard let member = entry.member,
                      let layout = StageGroupWindow.relativeFrame(entry.before.frame, in: first.workArea),
                      ledger.owned.contains(where: { $0.owner == owner && $0.scope == scope &&
                          $0.member == member && $0.original == entry.before && $0.hidden == entry.after }) ||
                        (completing?.command.intent == entry.intent && completing?.after == entry.after)
                else { throw StageSwitchError.recoveryRequired }
                layouts[member] = layout
            }
            if observed.workArea != first.workArea {
                // Keep every existing absolute layout. This explicit conversion
                // is saved at the old transaction's durable retirement boundary;
                // a future owner never interprets an old ratio in a new area.
                let local = store.groups(in: scope).flatMap(\.members)
                guard local.count == enrolled.count, Set(local.map(\.id)) == Set(enrolled.map(\.id)) else {
                    throw StageSwitchError.recoveryRequired
                }
                var rebased = [UUID: SurfaceRect]()
                for member in local {
                    guard let relative = layouts[member.id] ?? member.layout,
                          let state = observed.windows[member.windowHint], store.isBound(member, to: state.lifetime),
                          let next = StageGroupWindow.relativeFrame(absolute(relative, work: first.workArea), in: observed.workArea)
                    else { throw StageSwitchError.recoveryRequired }
                    rebased[member.id] = next
                }
                layouts = rebased
            }
            if let completing {
                // The native receipt and first post were already checked before
                // this read-only branch. Two later whole-roster proofs now seal
                // only that exact HIDE, including its still-retained return frame.
                try update {
                    $0.pending = proven
                    $0.owned.append(.init(scope: scope, original: completing.command.before, hidden: completing.after,
                        owner: owner, group: completing.command.group, member: completing.command.member, nativeID: first.nativeID))
                }
            }
            try store.saveObservedActivity(nil, in: scope, expected: directory, verifiedLayouts: layouts,
                                           departingFocus: departingFocus)
            try engine.commitMinimizationTransition(minimized, observed: observed)
            try update { $0.pending = nil }
            last = observed
            StageEngineLifecycleTrace.record("selection-yielded-to-minimization", [
                "window": minimized.window.number, "event": minimized.event.uuidString,
                "source": minimized.source.rawValue, "sequence": observed.sequence, "owned": ledger.owned.count,
                "completedInterruptedHide": completing != nil, "layoutRebased": observed.workArea != first.workArea])
            throw StageSelectionYieldedToMinimization(intent: minimized)
        }
        func commitSelection(completingAfterInput: Bool = false) throws {
            if completingAfterInput { try requireReadOnlySelection() }
            else { try requireCurrentIntent() }
            for member in activeMembers {
                guard let state = last.windows[member.windowHint], state.visibility == .visible,
                      let actual = StageGroupWindow.relativeFrame(state.frame, in: last.workArea) else {
                    throw StageSwitchError.incomplete
                }
                verifiedLayouts[member.id] = actual
            }
            try update { $0.pending?.verifiedDirectoryCommit = true }
            try store.commitActivity(group, preferred: preferred.id, in: scope, expected: directory,
                                     verifiedLayouts: verifiedLayouts, automaticLayoutApplied: automaticLayout != nil,
                                     departingFocus: departingFocus)
            try update { $0.pending = nil }
            selectionCommitted = true
        }
        func canFinishSelection(after primitive: UUID, firstPost: StageWindowSample) -> Bool {
            guard owner?.backend == .spaces, epoch == token, !Task.isCancelled, current(),
                  !journalCommitUnconfirmed, ledger.owner == owner, (ledger.releases ?? []).isEmpty,
                  let pending = ledger.pending, pending.intent == intent, pending.owner == owner,
                  pending.scope == scope, pending.generation == first.generation, pending.target == group,
                  pending.nativeID == first.nativeID, pending.workArea == first.workArea,
                  pending.preferred == preferred.windowHint, pending.yieldedFocus == nil,
                  pending.focusAtSurfaceInterruption == nil, pending.focusAtCancellation == nil,
                  !pending.verifiedDirectoryCommit, pending.entries.last?.intent == primitive,
                  pending.entries.allSatisfy({ $0.after != nil && $0.undoIntent == nil &&
                      $0.measuredReturnIntent == nil && $0.guardianPending == nil }),
                  last.focus == preferred.windowHint, last.foreignFocusScope == nil,
                  firstPost.windows == last.windows, firstPost.focus == last.focus,
                  firstPost.foreignFocusScope == last.foreignFocusScope,
                  expectedStack.map({ last.frontToBack.filter(targets.contains) == $0 &&
                      firstPost.frontToBack.filter(targets.contains) == $0 }) != false else { return false }
            let parked = ledger.owned.filter { $0.scope == scope }
            guard Set(parked.map { $0.hidden.window }) == ids.subtracting(targets),
                  parked.allSatisfy({ last.windows[$0.hidden.window] == $0.hidden }) else { return false }
            // These are exactly the conditions of every remaining SHOW, HIDE,
            // PLACE and FOCUS below. If any write is still needed, retain the
            // ordinary final verification path after it has actually happened.
            return activeMembers.allSatisfy { member in
                guard let state = last.windows[member.windowHint], state.visibility == .visible else { return false }
                return targetLayouts[member.id].map { matches(state.frame, absolute($0, work: first.workArea)) } ?? true
            }
        }
        @MainActor func perform(_ action: StageWindowAction, id: NativeSpaceWindow,
                     check: (StageWindowState, StageWindowSample) -> Bool) async throws {
            // Once the user is using the selected group, only positively proved
            // outgoing retirement may continue. Never replay focus or placement.
            guard !inputRetirementOnly || action == .hide else { throw StageSwitchError.interrupted }
            try requireCurrentIntent()
            let primitive = UUID(), primitiveInput = WindowSelectionInput.counters()
            guard let before = (continuation?.windows ?? last.windows)[id], let member = members.first(where: { $0.windowHint == id }),
                  let owningGroup = groups.first(where: { $0.members.contains(where: { $0.id == member.id }) }) else { throw StageSwitchError.interrupted }
            let command = StageWindowCommand(intent:primitive,group:owningGroup.id,member:member.id,generation:first.generation,
                scope:scope,nativeID:first.nativeID,action:action,before:before,restoring:false,restoreFrame:held[id]?.original.frame)
            func recordConfirmed(_ confirmed: StageWindowState) throws {
                try update {
                    let i = $0.pending!.entries.count-1
                    $0.pending!.entries[i].after = confirmed
                    if owner?.backend == .corner, action == .hide || action == .show { $0.pending!.entries[i].guardianPending = true }
                    if action == .hide { $0.owned.append(.init(scope: scope, original: before, hidden: confirmed, owner: owner,
                        group: owningGroup.id, member: member.id, nativeID: first.nativeID)) }
                    if action == .show { $0.owned.removeAll { $0.scope == scope && $0.hidden.window == id } }
                }
            }
            func performObserved(within metadata: StageMetadataReadScope?) async throws {
                let prepared: PreparedSpacesDispatch?
                let pre: StageWindowSample
                if let engine = session as? StageEngineSession, engine.owner.backend == .spaces {
                    let baseline = continuation?.baseline ?? last, sealedJournal = bytes
                    // This continuity check permits the next preflight, including
                    // one adjacent FOCUS from the sealed visibility result. The
                    // append below still verifies the on-disk journal before a write.
                    func openingCurrent() -> Bool {
                        let followsVisibility = ledger.pending?.entries.last.map {
                            ($0.action == .hide || $0.action == .show) && $0.after != nil
                        } == true
                        let visibility = (action == .hide || action == .show) && metadata != nil
                        let focus = action == .focus && metadata == nil && (followsVisibility || continuation != nil)
                        let placement: Bool
                        if case .place = action { placement = continuingFirstLayout && continuation != nil && metadata == nil }
                        else { placement = false }
                        guard visibility || focus || placement,
                              busy, epoch == token, !Task.isCancelled, current(), !journalCommitUnconfirmed,
                              let sealedJournal, bytes == sealedJournal, (ledger.releases ?? []).isEmpty,
                              ledger.owner == owner, session.engineOwner == owner,
                              let pending = ledger.pending, pending.intent == intent, pending.owner == owner,
                              pending.scope == scope, pending.generation == first.generation, pending.target == group,
                              pending.nativeID == first.nativeID, pending.workArea == first.workArea,
                              !pending.verifiedDirectoryCommit, pending.yieldedFocus == nil,
                              pending.focusAtSurfaceInterruption == nil, pending.focusAtCancellation == nil,
                              pending.entries.allSatisfy({ entry in
                                  if case .place = entry.action, !continuingFirstLayout { return false }
                                  return entry.after != nil && entry.intent != nil && entry.intent != primitive &&
                                      entry.undoIntent == nil && entry.undoBefore == nil &&
                                      entry.measuredReturnIntent == nil && entry.guardianPending == nil
                              }), last.sequence == baseline.sequence, last.scope == baseline.scope,
                              last.generation == baseline.generation, last.nativeID == baseline.nativeID,
                              last.windows == baseline.windows, last.focus == baseline.focus,
                              last.foreignFocusScope == baseline.foreignFocusScope, last.workArea == baseline.workArea,
                              last.frontToBack == baseline.frontToBack,
                              directory.hasSameWindowGroups(as: store.directory, in: scope) else { return false }
                        return true
                    }
                    let receipt = try await engine.prepareCoordinatedDispatch(command, after: baseline,
                        within: metadata, openingCurrent: openingCurrent, continuation: continuation)
                    requiresSelectionHealth = requiresSelectionHealth || receipt.requiresSelectionHealth
                    prepared = receipt
                    if continuation != nil { pre = receipt.sample }
                    else { pre = try validate(receipt.sample, reusingLastForPreflight:
                        receipt.reusesFocusObservation || receipt.reusesVisibilityDirectory) }
                } else {
                    prepared = nil
                    pre = try await read(within: metadata)
                }
                try requireCurrentIntent()
                if continuation == nil {
                    try requireFocus(pre, last.focus)
                    guard pre.foreignFocusScope == last.foreignFocusScope, pre.windows == last.windows,
                          pre.windows[id] == before else { throw StageSwitchError.interrupted }
                }
                let expectedBefore = continuation?.windows ?? pre.windows
                let expectedFocus = continuation?.focus ?? pre.focus
                // These are the existing two complete physical observations
                // before our first write. Preserve the user's actual group
                // member, rather than a previous sidebar-selected member. Later
                // focus writes cannot replace it, and an external focus supplies
                // no remembered member. Persist only at the normal commit below.
                if mechanism == .stageSpace, ledger.pending?.entries.isEmpty == true,
                   pre.foreignFocusScope == nil, let focused = pre.focus,
                   pre.windows[focused]?.visibility == .visible, pre.windows[focused]?.hiddenSpaceID == nil,
                   let departing = groups.first(where: { $0.id != group && $0.members.contains { $0.windowHint == focused } }),
                   let member = departing.members.first(where: { $0.windowHint == focused }) {
                    departingFocus = (departing.id, member.id)
                }
                last = pre
                try update { $0.pending?.entries.append(.init(action: action, before: before, intent: primitive, group: owningGroup.id, member: member.id)) }
                guard epoch == token else { throw StageSwitchError.interrupted }
                var coordinatedPost: StageWindowSample?
                var primitiveReceipt: StagePrimitiveReceipt?
                do {
                    if let engine = session as? StageEngineSession, let prepared {
                        if continuation != nil { primitiveReceipt = try await engine.dispatchPrimitive(command, prepared: prepared) }
                        else { coordinatedPost = try await engine.dispatch(command, prepared: prepared) }
                    } else {
                        try await session.dispatch(command)
                    }
                }
                catch let proof as InputInterruptedBeforeStageWrite {
                    guard proof.owner == owner, proof.command == command else { throw StageSwitchError.ownership }
                    unsubmittedInputCommand = command
                    throw StageSwitchError.interrupted
                }
                catch let proof as SupersededBeforeStageWrite {
                    func canWithdraw() -> Bool {
                        guard session is StageEngineSession, proof.owner == owner, proof.command == command,
                              !Task.isCancelled, epoch == token, !current(), newerChoice(),
                              session.engineOwner == owner, session.qualifiedHiddenState == mechanism,
                              let pending = ledger.pending, pending.intent == intent, pending.target == group,
                              pending.owner == owner, !pending.verifiedDirectoryCommit, let last = pending.entries.last
                        else { return false }
                        return last.intent == primitive && last.group == command.group && last.member == command.member &&
                            last.action == action && last.before == before && last.after == nil && last.undoIntent == nil &&
                            last.measuredReturnIntent == nil && last.guardianPending == nil
                    }
                    guard canWithdraw() else { throw StageSwitchError.recoveryRequired }
                    endContinuation()
                    continuationNeedsSettlement = false
                    for _ in 0..<2 {
                        let next = try await read(within: metadata)
                        guard canWithdraw(), next.focus == expectedFocus, next.foreignFocusScope == pre.foreignFocusScope,
                              next.windows == expectedBefore else { throw StageSwitchError.recoveryRequired }
                        last = next
                    }
                    try update { _ = $0.pending?.entries.popLast() }
                    if let prefix = ledger.pending, !prefix.entries.isEmpty,
                       let engine = session as? StageEngineSession {
                        let sealedJournal = bytes, sealedDirectory = store.directory
                        func canRetireConfirmedPrefix() -> Bool {
                            guard !Task.isCancelled, epoch == token, !current(), newerChoice(),
                                  !engine.minimizationPending(), session.engineOwner == owner,
                                  session.qualifiedHiddenState == mechanism, !journalCommitUnconfirmed,
                                  let sealedJournal, bytes == sealedJournal, ledger.owner == owner,
                                  store.directory == sealedDirectory,
                                  directory.hasSameWindowGroups(as: sealedDirectory, in: scope),
                                  metadata.map(engine.hasMetadataReadScope) != false,
                                  (ledger.releases ?? []).isEmpty,
                                  prefix.intent == intent, prefix.owner == owner, !prefix.verifiedDirectoryCommit,
                                  prefix.entries.allSatisfy({ $0.after != nil && $0.guardianPending != true && $0.undoIntent == nil }),
                                  enrolled.allSatisfy({ member in
                                      guard let state = last.windows[member.windowHint] else { return false }
                                      return session.mayManage(state) && store.isBound(member, to: state.lifetime)
                                  }) else { return false }
                            return true
                        }
                        if canRetireConfirmedPrefix() {
                            // The exact unsent command's two fresh whole reads
                            // already proved this sealed prefix. Pop changed only
                            // the WAL; retire here before leaving its read scope,
                            // without another window write or duplicate pair.
                            if !ledger.owned.isEmpty || requiresSelectionHealth {
                                try await session.checkHealth()
                            }
                            if canRetireConfirmedPrefix() {
                                try verifyJournal()
                                try store.verifyPersistedDirectory()
                                try retireObservedPrefix(prefix)
                            }
                            // A changed scope or a new minimization keeps the
                            // original outer settlement/recovery path below.
                        }
                    }
                    throw StageSwitchError.superseded
                }
                catch let proof as MeasuredCornerHide {
                    guard let engine = session as? StageEngineSession, proof.owner == owner, proof.command == command,
                          epoch == token, current(), !Task.isCancelled, action == .hide, before.visibility == .visible,
                          let native = command.nativeID, var pending = ledger.pending, pending.intent == intent,
                          pending.owner == owner, !pending.verifiedDirectoryCommit, let index = pending.entries.indices.last,
                          pending.entries[index].intent == primitive, pending.entries[index].after == nil,
                          pending.entries[index].undoIntent == nil, pending.entries[index].measuredReturnIntent == nil
                    else { throw StageSwitchError.recoveryRequired }
                    let undo = UUID()
                    pending.entries[index].measuredReturnIntent = undo
                    try update { $0.pending = pending }
                    defer { engine.freeze(); invalidate() }
                    try await engine.returnMeasured(proof, intent: undo, baseline: pre)
                    try verifyJournal()
                    guard ledger.pending?.intent == intent, ledger.pending?.entries.last?.measuredReturnIntent == undo
                    else { throw StageSwitchError.recoveryRequired }
                    pending.entries.removeLast()
                    // The other entries still belong to the failed switch. A complete
                    // physical return never commits its target group or replays focus.
                    try update {
                        $0.pending = pending.entries.isEmpty ? nil : pending
                        $0.lastLiveCornerReturn = .init(transaction: intent, intent: primitive, group: command.group,
                            member: command.member, owner: proof.owner, scope: scope, nativeID: native, before: before,
                            measuredReturnIntent: undo)
                    }
                    throw StageSwitchError.incomplete
                }
                catch let proof as UnsubmittedCornerHide {
                    let yielding: Bool
                    if epoch == token, !Task.isCancelled, proof.yieldedFocus == nil, !current(), newerChoice() {
                        yielding = session.qualifiedHiddenState == mechanism
                    } else {
                        yielding = false
                    }
                    try recordWithdrawal(proof, command: command, transaction: intent, target: group,
                                         owner: session.engineOwner, yieldingToChoice: yielding)
                    throw yielding ? StageSwitchError.superseded : .interrupted
                }
                if let receipt = primitiveReceipt {
                    guard receipt.command == command,
                          receipt.focus == (action == .focus ? id : expectedFocus) else { throw StageSwitchError.incomplete }
                    continuationNeedsSettlement = true
                    try recordConfirmed(receipt.after)
                    requiresSelectionHealth = true
                    return
                }
                var firstAfter: StageWindowState?
                var firstPost: StageWindowSample?
                func requireSettlingIntent() throws {
                    // Settle a real receipt before handling either a newer card
                    // or input in the selected window. Neither admits another write.
                    guard epoch == token, !Task.isCancelled,
                          current() || newerChoice() || (inputSettlementAvailable() && inputChanged())
                    else { throw StageSwitchError.interrupted }
                }
                func finishesPhysicalSelection(_ sample: StageWindowSample) -> Bool {
                    let hidden = Set(ledger.owned.filter { $0.scope == scope }.map { $0.hidden.window }).union([id])
                    guard hidden == ids.subtracting(targets),
                          expectedStack.map({ sample.frontToBack.filter(targets.contains) == $0 }) != false else { return false }
                    return activeMembers.allSatisfy { member in
                        guard let state = sample.windows[member.windowHint], state.visibility == .visible else { return false }
                        return targetLayouts[member.id].map { matches(state.frame, absolute($0, work: first.workArea)) } ?? true
                    }
                }
                func confirmPost(_ confirmation: Int, within metadata: StageMetadataReadScope?) async throws {
                    // Only the second post-read of a positively completed HIDE
                    // can encounter the observed minimize animation here. A
                    // missing native receipt or first complete post never enters
                    // this branch, and no new window command runs while it waits.
                    let transitionCandidate = confirmation == 1 && action == .hide && id != preferred.windowHint &&
                        coordinatedPost != nil && metadata != nil && firstPost.map(finishesPhysicalSelection) == true
                    var attemptedPost: StageWindowSample?
                    do {
                        if coordinatedPost != nil { try requireSettlingIntent() }
                        let post: StageWindowSample
                        if confirmation == 0, let coordinatedPost { post = try validate(coordinatedPost) }
                        else { post = try await read(within: metadata) }
                        attemptedPost = post
                        if coordinatedPost != nil { try requireSettlingIntent() }
                        if transitionCandidate {
                            guard post.focus == pre.focus else { throw StageSwitchError.interrupted }
                        } else { try requireFocus(post, action == .focus ? id : pre.focus) }
                        guard post.foreignFocusScope == (action == .focus ? nil : pre.foreignFocusScope),
                              let value = post.windows[id], check(value, post),
                              firstAfter == nil || firstAfter == value,
                              action != .focus || value == before,
                              pre.windows.keys.filter({ $0 != id }).allSatisfy({ post.windows[$0] == pre.windows[$0] }) else {
                            throw StageSwitchError.incomplete
                        }
                        firstAfter = value
                        if confirmation == 0 { firstPost = post }
                        last = post
                    } catch {
                        if transitionCandidate, let engine = session as? StageEngineSession,
                           let metadata, engine.hasMetadataReadScope(metadata), epoch == token, !Task.isCancelled,
                           session.engineOwner == owner, session.qualifiedHiddenState == mechanism,
                           let firstPost, let after = firstAfter,
                           let visible = firstPost.windows[preferred.windowHint], visible.visibility == .visible,
                           visible.hiddenSpaceID == nil, firstPost.focus == preferred.windowHint, firstPost.foreignFocusScope == nil {
                            minimizationTransitionAttempted = true
                            let notified = engine.minimizationPending() ? await engine.confirmedMinimization() : nil
                            let minimized = if let notified { notified } else { await engine.observeMinimizationTransition(visible) }
                            if let minimized, engine.minimizationObservationIsCurrent(minimized) {
                                try await yieldToObservedMinimization(minimized, baseline: firstPost,
                                    completing: (command, after), within: metadata)
                            }
                        }
                        // A failed state probe cannot turn an unrelated external
                        // focus change into a successful or reusable selection.
                        if transitionCandidate, let attemptedPost, attemptedPost.focus != pre.focus {
                            try requireFocus(attemptedPost, pre.focus)
                        }
                        throw error
                    }
                }
                func hasFollowingVisibilityOrFocusWrite(within metadata: StageMetadataReadScope?) -> Bool {
                    guard action == .show || action == .focus || action == .hide,
                          let prepared, let engine = session as? StageEngineSession, let metadata,
                          ownsScope, automaticLayout == nil, owner?.backend == .spaces,
                          engine.hasActiveSpacesChannel, engine.hasMetadataReadScope(metadata),
                          !engine.minimizationPending(), epoch == token, !Task.isCancelled, current(),
                          WindowSelectionInput.counters() == primitiveInput,
                          !journalCommitUnconfirmed, ledger.owner == owner, (ledger.releases ?? []).isEmpty,
                          let pending = ledger.pending, pending.intent == intent, pending.owner == owner,
                          pending.scope == scope, pending.generation == first.generation, pending.target == group,
                          pending.nativeID == first.nativeID, !pending.verifiedDirectoryCommit,
                          pending.yieldedFocus == nil, pending.focusAtSurfaceInterruption == nil,
                          pending.focusAtCancellation == nil, pending.entries.last?.intent == primitive,
                          pending.entries.allSatisfy({ entry in
                              if case .place = entry.action { return false }
                              return entry.intent != nil && entry.undoIntent == nil && entry.undoBefore == nil &&
                                  entry.measuredReturnIntent == nil && entry.guardianPending == nil &&
                                  (entry.intent == primitive ? entry.after == nil : entry.after != nil)
                          }), let firstPost, firstPost.sequence == last.sequence,
                          firstPost.sequence > prepared.sample.sequence,
                          firstPost.windows == last.windows, firstPost.focus == last.focus,
                          last.foreignFocusScope == nil, let focused = last.focus,
                          last.windows[focused]?.visibility == .visible,
                          directory.hasSameWindowGroups(as: store.directory, in: scope) else { return false }
                    // These are positive conditions of the actual loops below,
                    // not the inverse of a failed final-verification predicate.
                    let anotherShow = action == .show && activeMembers.contains {
                        held[$0.windowHint] != nil && last.windows[$0.windowHint]?.visibility == .stageSpace
                    }
                    let incomingFocus = action == .show && last.focus != preferred.windowHint &&
                        last.windows[preferred.windowHint]?.visibility == .visible
                    let anotherHide = members.contains {
                        !targets.contains($0.windowHint) && held[$0.windowHint] == nil &&
                            last.windows[$0.windowHint]?.visibility == .visible
                    }
                    return anotherShow || incomingFocus || anotherHide
                }
                func confirmNormalPost(within metadata: StageMetadataReadScope?) async throws -> Bool {
                    try await confirmPost(0, within: metadata)
                    if hasFollowingVisibilityOrFocusWrite(within: metadata) {
                        // Native visibility retains its paired views and READBACK;
                        // ordinary FOCUS retains its own real before/after reads.
                        // This first complete Host sample seals only this step.
                        // A later final pair or superseded-prefix settlement is
                        // still required before the selection can be committed.
                        requiresSelectionHealth = true
                        return false
                    }
                    try await confirmPost(1, within: metadata)
                    return true
                }
                if case .place = action, let prepared, let engine = session as? StageEngineSession {
                    // The writer has returned with its own original-window proof.
                    // Keep the two complete coordinator post-reads in one existing
                    // read-only scope, so a finished layout can use them for the
                    // final selection comparisons instead of reading them again.
                    let recorded = bytes
                    try await engine.withOrdinaryConfirmations(after: prepared, current: { [self] in
                        busy && epoch == token && current() && !journalCommitUnconfirmed &&
                            recorded != nil && bytes == recorded && ledger.pending?.intent == intent &&
                            ledger.pending?.entries.last?.intent == primitive && ledger.pending?.entries.last?.after == nil &&
                            directory.hasSameWindowGroups(as: store.directory, in: scope)
                    }) { postScope in
                        for confirmation in 0..<2 { try await confirmPost(confirmation, within: postScope) }
                        try recordConfirmed(last.windows[id]!)
                        guard let postScope, engine.hasMetadataReadScope(postScope), let firstPost,
                              canFinishSelection(after: primitive, firstPost: firstPost) else { return }
                        try await verifySelection(reusing: .init(metadata: postScope, beforeSequence: prepared.sample.sequence,
                                                                 samples: [firstPost, last]))
                        try commitSelection()
                    }
                    return
                }
                if action == .focus, let prepared, let engine = session as? StageEngineSession {
                    var recorded = bytes
                    var recordedAfter: StageWindowState?
                    try await engine.withOrdinaryConfirmations(after: prepared, current: { [self] in
                        busy && epoch == token && current() && !journalCommitUnconfirmed &&
                            recorded != nil && bytes == recorded && ledger.pending?.intent == intent &&
                            ledger.pending?.entries.last?.intent == primitive && ledger.pending?.entries.last?.after == recordedAfter &&
                            directory.hasSameWindowGroups(as: store.directory, in: scope)
                    }) { postScope in
                        let confirmedPair = try await confirmNormalPost(within: postScope)
                        let confirmed = last.windows[id]!
                        try recordConfirmed(confirmed)
                        // Sealing this complete Host observation does not invalidate its
                        // closing directory. It may bound the next HIDE's fresh
                        // physical pass; another WAL change or finished choice does.
                        recordedAfter = confirmed
                        recorded = bytes
                        // A member click on the already visible group can finish in its one FOCUS
                        // scope. Both independent whole-roster post-reads must pass every final
                        // selection comparison before the existing health and authority checks.
                        guard confirmedPair, selectingVisibleMember, ownsScope, id == preferred.windowHint,
                              ledger.pending?.entries.count == 1, let postScope,
                              engine.hasMetadataReadScope(postScope), let firstPost,
                              canFinishSelection(after: primitive, firstPost: firstPost) else { return }
                        try await verifySelection(reusing: .init(metadata: postScope, beforeSequence: pre.sequence,
                                                                 samples: [firstPost, last]))
                        try commitSelection()
                    }
                    return
                }
                let confirmedPair = try await confirmNormalPost(within: metadata)
                let confirmed = last.windows[id]!
                try recordConfirmed(confirmed)
                if owner?.backend == .corner, action == .hide || action == .show {
                    try await session.didVerify(command,after:confirmed)
                    try update { $0.pending!.entries[$0.pending!.entries.count-1].guardianPending = nil }
                }
                if confirmedPair, let metadata, let firstPost, owner?.backend == .spaces,
                   action == .hide || action == .show, canFinishSelection(after: primitive, firstPost: firstPost) {
                    // The two post reads and final verification remain inside the
                    // primitive's original scope. Commit before releasing it,
                    // then return from activation without another native write.
                    let baseline = last
                    var finalVerificationStarted = false, finalObservation: StageWindowSample?
                    var finalMinimizationRead: StageFinalMinimizationRead?
                    defer { finalMinimizationRead?.finish() }
                    var trackFinalVerification: (@MainActor (StageWindowSample?) -> StageFinalMinimizationRead?)?
                    if action == .hide {
                        trackFinalVerification = { sample in
                            finalVerificationStarted = true; finalObservation = sample
                            if sample == nil, id != preferred.windowHint,
                               let engine = session as? StageEngineSession {
                                // Both post-HIDE samples have passed every final
                                // comparison in this exact scope. Capture the
                                // read-only context before final health (or the
                                // fallback third observation) can suspend.
                                finalMinimizationRead = engine.armFinalMinimizationRead(baseline, metadata)
                            }
                            return finalMinimizationRead
                        }
                    }
                    do {
                        try await verifySelection(reusing: .init(metadata: metadata, beforeSequence: pre.sequence,
                            samples: [firstPost, baseline]), finalRead: trackFinalVerification)
                    } catch {
                        var failure = error
                        if finalVerificationStarted, action == .hide, id != preferred.windowHint,
                           let engine = session as? StageEngineSession, engine.hasMetadataReadScope(metadata),
                           epoch == token, !Task.isCancelled, session.engineOwner == owner,
                           session.qualifiedHiddenState == mechanism,
                           let visible = baseline.windows[preferred.windowHint], visible.visibility == .visible,
                           visible.hiddenSpaceID == nil, baseline.focus == preferred.windowHint, baseline.foreignFocusScope == nil {
                            minimizationTransitionAttempted = true
                            let notified = engine.minimizationPending() ? await engine.confirmedMinimization() : nil
                            let minimized: StageWindowMinimization?
                            if let notified { minimized = notified }
                            else if let finalMinimizationRead {
                                // A screen change may have invalidated ordinary
                                // member presentation while this read awaited.
                                // Join only the context armed before that read;
                                // never recapture a newer context or probe budget.
                                minimized = await finalMinimizationRead.observe()
                            }
                            else if current() { minimized = await engine.observeMinimizationTransition(visible) }
                            else { minimized = nil }
                            if let minimized, engine.minimizationObservationIsCurrent(minimized) {
                                do { try await yieldToObservedMinimization(minimized, baseline: baseline, within: metadata) }
                                catch let yielded as StageSelectionYieldedToMinimization { throw yielded }
                                catch { failure = error }
                            }
                        }
                        if let finalObservation, finalObservation.focus != preferred.windowHint {
                            try requireFocus(finalObservation, preferred.windowHint, deferringToMinimization: false)
                        }
                        throw failure
                    }
                    try commitSelection()
                }
            }
            if let engine = session as? StageEngineSession, engine.owner.backend == .spaces,
               action == .hide || action == .show {
                try await engine.withMetadataReadScope(purpose: action == .hide ? .hide : .show) { try await performObserved(within: $0) }
            } else { try await performObserved(within: nil) }
        }
        func finishAfterSelectionInput() async throws {
            guard inputSettlementAvailable(), inputChanged(), !newerChoice() else { throw StageSwitchError.interrupted }
            while true {
                guard inputSettlementAvailable(), !journalCommitUnconfirmed, (ledger.releases ?? []).isEmpty,
                      let pending = ledger.pending, pending.intent == intent, pending.owner == owner,
                      !pending.verifiedDirectoryCommit, pending.target == group, pending.preferred == preferred.windowHint,
                      pending.yieldedFocus == nil, pending.focusAtCancellation == nil, pending.focusAtSurfaceInterruption == nil,
                      !pending.entries.isEmpty, pending.entries.allSatisfy({ entry in
                          guard entry.intent != nil, entry.undoIntent == nil, entry.undoBefore == nil,
                                entry.measuredReturnIntent == nil, entry.guardianPending == nil else { return false }
                          switch entry.action { case .hide, .show, .focus: return true; case .place: return false }
                      }) else { throw StageSwitchError.recoveryRequired }

                guard let sealedJournal = bytes else { throw StageSwitchError.recoveryRequired }
                var expected = Dictionary(uniqueKeysWithValues: pending.before.map { ($0.window, $0) })
                var unfinishedFocus: Int?, unsubmitted: Int?
                for (index, entry) in pending.entries.enumerated() {
                    if let after = entry.after { expected[entry.before.window] = after; continue }
                    guard index == pending.entries.count - 1 else { throw StageSwitchError.recoveryRequired }
                    if entry.action == .focus, entry.before.window == preferred.windowHint {
                        unfinishedFocus = index
                    } else if let command = unsubmittedInputCommand,
                              command.intent == entry.intent, command.action == entry.action,
                              command.before == entry.before, command.group == entry.group, command.member == entry.member,
                              command.scope == scope, command.generation == first.generation, command.nativeID == first.nativeID {
                        // Only the original session's positive before-writer receipt
                        // can withdraw an unsealed Space command. Unknown or failed
                        // native tickets retain their recovery obligation.
                        unsubmitted = index
                    } else { throw StageSwitchError.recoveryRequired }
                }
                func targetIsUsable(_ sample: StageWindowSample) -> Bool {
                    sample.focus == preferred.windowHint && sample.foreignFocusScope == nil &&
                        expectedStack.map({ sample.frontToBack.filter(targets.contains) == $0 }) != false &&
                        activeMembers.allSatisfy { member in
                            guard let state = sample.windows[member.windowHint], state.visibility == .visible,
                                  state.hiddenSpaceID == nil else { return false }
                            return targetLayouts[member.id].map { matches(state.frame, absolute($0, work: first.workArea)) } ?? true
                        }
                }
                for _ in 0..<2 {
                    let observed = try await read()
                    guard inputSettlementAvailable(), current() || inputChanged() || newerChoice(),
                          bytes == sealedJournal, ledger.pending?.intent == pending.intent else { throw StageSwitchError.recoveryRequired }
                    try requireFocus(observed, preferred.windowHint)
                    guard observed.windows == expected, targetIsUsable(observed) else { throw StageSwitchError.recoveryRequired }
                    last = observed
                }
                // HEALTH must prove that a native command left no pending target,
                // failed slot or other unresolved worker obligation.
                try await session.checkHealth()
                guard inputSettlementAvailable(), current() || inputChanged() || newerChoice(),
                      bytes == sealedJournal, ledger.pending?.intent == pending.intent else { throw StageSwitchError.recoveryRequired }
                try verifyJournal()
                try store.verifyPersistedDirectory()
                if let unfinishedFocus {
                    // The ordinary writer may have focused successfully before
                    // noticing the new key. Seal only these two actual whole reads.
                    try update { $0.pending?.entries[unfinishedFocus].after = last.windows[preferred.windowHint] }
                } else if let unsubmitted {
                    guard unsubmitted == pending.entries.count - 1 else { throw StageSwitchError.recoveryRequired }
                    try update { _ = $0.pending?.entries.popLast() }
                }
                unsubmittedInputCommand = nil
                inputRetirementOnly = true
                StageEngineLifecycleTrace.record("selection-input-prefix-confirmed", [
                    "intent": intent.uuidString, "group": group.uuidString, "sequence": last.sequence,
                    "owned": ledger.owned.count, "focus": preferred.windowHint.number])
                if newerChoice() { throw StageSwitchError.superseded }
                try requireReadOnlySelection()

                let remaining = members.filter { !targets.contains($0.windowHint) && last.windows[$0.windowHint]?.visibility == .visible }
                if remaining.isEmpty {
                    try await verifySelection(completingAfterInput: true)
                    try commitSelection(completingAfterInput: true)
                    return
                }
                // Continuous typing suspends this same job without repeated AX,
                // inventory or HEALTH polling. A real newer choice takes the
                // existing superseded-prefix route at the next wake.
                var input = WindowSelectionInput.counters()
                while true {
                    try requireReadOnlySelection()
                    try await Task.sleep(nanoseconds: 80_000_000)
                    try requireReadOnlySelection()
                    let next = WindowSelectionInput.counters()
                    if next == input {
                        if renewInput(), current() { break }
                        // A key may arrive during renewal itself. Keep the same
                        // sealed prefix waiting; that race is not an owner failure.
                        try requireReadOnlySelection()
                        guard inputChanged() else { throw StageSwitchError.interrupted }
                    }
                    input = WindowSelectionInput.counters()
                }
                do {
                    for member in remaining {
                        guard let observed = last.windows[member.windowHint], observed.visibility == .visible,
                              !ledger.owned.contains(where: { $0.scope == scope && $0.hidden.window == member.windowHint }),
                              let layout = StageGroupWindow.relativeFrame(observed.frame, in: first.workArea)
                        else { throw StageSwitchError.interrupted }
                        verifiedLayouts[member.id] = layout
                        // A new metadata scope and the unchanged original preflight
                        // authorize each remaining write under the renewed input.
                        try await perform(.hide, id: member.windowHint) { value, _ in
                            value.visibility == .stageSpace && (value.hiddenSpaceID ?? 0) > 0 && value.hiddenSpaceID != first.nativeID
                        }
                        if selectionCommitted { return }
                    }
                    try await verifySelection(completingAfterInput: true)
                    try commitSelection(completingAfterInput: true)
                    return
                } catch {
                    guard (error as? StageSwitchError) == .interrupted,
                          inputSettlementAvailable(), inputChanged(), !newerChoice() else { throw error }
                    // If another key revoked a genuinely new write permit, prove
                    // the now-real prefix again before waiting; never replay it.
                }
            }
        }
        func applyTargetLayouts() async throws {
            for m in activeMembers {
                let id = m.windowHint
                if let relative = targetLayouts[m.id] {
                    var frame = absolute(relative, work: first.workArea)
                    if automaticLayout?[m.id] != nil {
                        frame = .init(x: frame.x.rounded(), y: frame.y.rounded(),
                                      width: frame.width.rounded(), height: frame.height.rounded())
                    }
                    if let f = (continuation?.windows ?? last.windows)[id]?.frame, !matches(f, frame) {
                        try await perform(.place(frame), id: id) { value, _ in value.visibility == .visible && self.matches(value.frame, frame) }
                        if selectionCommitted { return }
                    }
                }
            }
        }
        do {
            // A desktop with only the outgoing group must keep a real work window visible. Reveal
            // verified incoming members first, while the outgoing group can still receive the keyboard.
            for member in activeMembers {
                if let previous = held[member.windowHint] {
                    try await perform(.show, id:member.windowHint) { value, _ in
                        value.visibility == .visible && self.matches(value.frame,previous.original.frame)
                    }
                    if selectionCommitted { return }
                }
            }
            if (continuation?.focus ?? last.focus) != preferred.windowHint {
                try await perform(.focus, id: preferred.windowHint) { state, sample in
                    state.visibility == .visible && sample.focus == preferred.windowHint
                }
                if selectionCommitted { return }
            }
            for m in members where !targets.contains(m.windowHint) && held[m.windowHint] == nil {
                guard let observed = (continuation?.windows ?? last.windows)[m.windowHint], observed.visibility == .visible,
                      let layout = StageGroupWindow.relativeFrame(observed.frame, in: first.workArea) else { throw StageSwitchError.incomplete }
                verifiedLayouts[m.id] = layout
                try await perform(.hide, id: m.windowHint) { value, _ in value.visibility == mechanism &&
                    (mechanism == .stageSpace ? (value.hiddenSpaceID ?? 0) > 0 && value.hiddenSpaceID != first.nativeID : value.hiddenSpaceID == nil) }
                if selectionCommitted { return }
            }
            if continuingFirstLayout, continuation != nil {
                try await applyTargetLayouts()
                if selectionCommitted { return }
            }
            if continuationNeedsSettlement, let engine = session as? StageEngineSession {
                let beforeSequence = last.sequence
                let lastAction = ledger.pending?.entries.last?.action
                let purpose: StageMetadataReadScope.Purpose = lastAction == .hide ? .hide : .witness
                try await engine.withMetadataReadScope(purpose: purpose) { (metadata: StageMetadataReadScope?) async throws -> Void in
                    guard let metadata, let opening = try await settleContinuation(within: metadata) else {
                        throw StageSwitchError.interrupted
                    }
                    // Any remaining layout or real stacking repair continues
                    // through the existing fully observed path.
                    guard opening.focus == preferred.windowHint,
                          expectedStack.map({ opening.frontToBack.filter(targets.contains) == $0 }) != false,
                          activeMembers.allSatisfy({ m in
                              guard let state = opening.windows[m.windowHint], state.visibility == .visible else { return false }
                              return targetLayouts[m.id].map { matches(state.frame, absolute($0, work: first.workArea)) } ?? true
                          }) else { return }
                    var finalMinimization: StageFinalMinimizationRead?
                    defer { finalMinimization?.finish() }
                    do {
                        let finalRead: (@MainActor (StageWindowSample?) -> StageFinalMinimizationRead?)?
                        if lastAction == .hide {
                            finalRead = { (sample: StageWindowSample?) -> StageFinalMinimizationRead? in
                                if sample == nil { finalMinimization = engine.armFinalMinimizationRead(opening, metadata) }
                                return finalMinimization
                            }
                        } else { finalRead = nil }
                        try await verifySelection(reusing: .init(metadata: metadata, beforeSequence: beforeSequence,
                            samples: [opening]), finalRead: finalRead)
                    } catch {
                        // The whole observation already proves every completed
                        // primitive. A minimize cue during health or a fresh fallback
                        // read still yields through the original retained receiver.
                        if lastAction == .hide, engine.hasMetadataReadScope(metadata), epoch == token, !Task.isCancelled,
                           session.engineOwner == owner, session.qualifiedHiddenState == mechanism,
                           let visible = opening.windows[preferred.windowHint], visible.visibility == .visible,
                           visible.hiddenSpaceID == nil, opening.focus == preferred.windowHint {
                            minimizationTransitionAttempted = true
                            let notified: StageWindowMinimization? = engine.minimizationPending() ? await engine.confirmedMinimization() : nil
                            let minimized: StageWindowMinimization?
                            if let notified { minimized = notified }
                            else if let finalMinimization { minimized = await finalMinimization.observe() }
                            else { minimized = await engine.observeMinimizationTransition(visible) }
                            if let minimized, engine.minimizationObservationIsCurrent(minimized) {
                                try await yieldToObservedMinimization(minimized, baseline: opening, within: metadata)
                            }
                        }
                        throw error
                    }
                    try commitSelection()
                }
                if selectionCommitted { return }
            }
            endContinuation()
            try await applyTargetLayouts()
            if selectionCommitted { return }
            if let expectedStack, last.frontToBack.filter(targets.contains) != expectedStack {
                // SHOW, HIDE and PLACE can all disturb stacking. Repair only after their
                // confirmations, using the same exact-window focus/raise primitive.
                for id in expectedStack.reversed() where last.focus != id {
                    try await perform(.focus, id: id) { state, sample in
                        state.visibility == .visible && sample.focus == id
                    }
                    if selectionCommitted { return }
                }
            }
            if last.focus != preferred.windowHint {
                try await perform(.focus, id: preferred.windowHint) { state, sample in
                    state.visibility == .visible && sample.focus == preferred.windowHint
                }
                if selectionCommitted { return }
            }
            try await verifySelection()
            try commitSelection()
        } catch {
            var failure = error
            if continuationNeedsSettlement {
                // A receipt is a real target result, not a complete prefix. The
                // original input/new-choice/recovery paths may only see it after
                // a fresh whole-window observation has caught up with all writes.
                guard !Task.isCancelled, !journalCommitUnconfirmed else {
                    endContinuation(); throw StageSwitchError.recoveryRequired
                }
                // The existing input finisher can prove a real FOCUS that noticed
                // a new key only at its tail. Let its fresh pair and HEALTH seal
                // that unfinished WAL entry; the continuation cannot seal it.
                let unfinishedFocus = ledger.pending?.entries.last
                let focusAfterInput = (error as? StageSwitchError) == .interrupted &&
                    inputSettlementAvailable() && inputChanged() && !newerChoice() &&
                    unfinishedFocus?.action == .focus && unfinishedFocus?.before.window == preferred.windowHint &&
                    unfinishedFocus?.after == nil
                do { _ = try await settleContinuation(unfinishedFocusAfterInput: focusAfterInput) }
                catch { endContinuation(); throw StageSwitchError.recoveryRequired }
            } else { endContinuation() }
            if (error as? StageSwitchError) == .interrupted, inputChanged(), !newerChoice(),
               canCompletePlacedSelection(), let sealedJournal = bytes {
                // Every PLACE and every other write is already positively sealed.
                // Only fresh final observation and commit may follow; never renew
                // a writer, replay placement or enter the outgoing-retirement loop.
                completedPlacementReadOnly = (sealedJournal, store.directory)
                do {
                    try verifyJournal()
                    try store.verifyPersistedDirectory()
                    requiresSelectionHealth = true
                    try await verifySelection(completingAfterInput: true)
                    try verifyJournal()
                    try store.verifyPersistedDirectory()
                    try commitSelection(completingAfterInput: true)
                    return
                } catch { failure = error }
            } else if (error as? StageSwitchError) == .interrupted, inputSettlementAvailable(), inputChanged() {
                do { try await finishAfterSelectionInput(); return }
                catch { failure = error }
            }
            if failure is StageSelectionYieldedToMinimization { throw failure }
            guard !journalCommitUnconfirmed else { throw StageSwitchError.recoveryRequired }
            if !minimizationTransitionAttempted, let engine = session as? StageEngineSession, owner?.backend == .spaces,
               let pending = ledger.pending, pending.intent == intent, pending.owner == owner,
               !pending.verifiedDirectoryCommit, !pending.entries.isEmpty,
               pending.entries.allSatisfy({ $0.intent != nil && $0.after != nil && $0.undoIntent == nil &&
                   $0.measuredReturnIntent == nil && $0.guardianPending != true }),
               engine.minimizationPending(), let minimized = await engine.confirmedMinimization(),
               engine.minimizationIsCurrent(minimized) {
                try await yieldToObservedMinimization(minimized, baseline: last)
            }
            if ledger.pending?.entries.isEmpty == true { try update { $0.pending = nil } }
            else if (failure as? StageSwitchError) == .superseded, let pending = ledger.pending {
                // Keep the same executor and its sealed leases. Only retire a fully observed prefix.
                guard pending.intent == intent, !pending.verifiedDirectoryCommit,
                      pending.entries.allSatisfy({ $0.after != nil && $0.guardianPending != true && $0.undoIntent == nil }),
                      (ledger.releases ?? []).isEmpty else { throw StageSwitchError.recoveryRequired }
                let expected = last
                for _ in 0..<2 {
                    let next = try await read()
                    guard newerChoice(), !Task.isCancelled, next.focus == expected.focus, next.foreignFocusScope == expected.foreignFocusScope,
                          next.windows == expected.windows else { throw StageSwitchError.recoveryRequired }
                    last = next
                }
                if !ledger.owned.isEmpty || requiresSelectionHealth {
                    try await session.checkHealth()
                    guard newerChoice(), !Task.isCancelled, epoch == token, session.engineOwner == owner,
                          session.qualifiedHiddenState == mechanism else { throw StageSwitchError.recoveryRequired }
                }
                try retireObservedPrefix(pending)
            } else if (failure as? StageSwitchError) == .interrupted, Task.isCancelled,
                      epoch == token, current(), let owner, owner.backend == .spaces,
                      session.engineOwner == owner, let pending = ledger.pending,
                      pending.intent == intent, pending.owner == owner, !pending.verifiedDirectoryCommit,
                      pending.yieldedFocus == nil, pending.focusAtSurfaceInterruption == nil,
                      last.generation == pending.generation, last.scope == pending.scope,
                      last.nativeID == pending.nativeID, last.workArea == pending.workArea,
                      last.sequence > first.sequence, last.focus == pending.preferred, last.foreignFocusScope == nil,
                      !pending.entries.isEmpty, pending.entries.allSatisfy({ entry in
                          guard entry.intent != nil, entry.after != nil, entry.undoIntent == nil,
                                entry.guardianPending != true else { return false }
                          switch entry.action { case .hide, .show, .focus: return true; case .place: return false }
                      }), (ledger.releases ?? []).isEmpty {
                // Cancellation after a fully confirmed prefix revokes every further
                // switch write. Preserve only its last verified focus for the old
                // owner's release; fresh complete readback must still prove the
                // original windows and unchanged focus before the journal can close.
                try update { $0.pending?.focusAtCancellation = last.focus }
            } else if epoch == token, current(), !Task.isCancelled, ledger.pending?.verifiedDirectoryCommit == false {
                // A revoked generation or a may-have-issued entry cannot be rolled back by inference.
                _ = try? await compensate(session, token: token, current: current)
            }
            throw failure
        }
    }

    /// Explicit recovery for a failed or interrupted transaction. A fresh driver must prove
    /// the retained lifetimes, original generation, unaffected windows and each exact after-image.
    public func recover(_ session: StageWindowSession) async throws {
        guard !busy else { throw StageSwitchError.busy }
        busy = true; defer { busy = false }
        try await compensate(session, token: epoch)
    }

    private func compensate(_ session: StageWindowSession, token: UUID, current: @MainActor () -> Bool = { true }) async throws {
        guard !journalCommitUnconfirmed else { throw StageSwitchError.recoveryRequired }
        guard let t = ledger.pending else { return }
        guard t.owner == session.engineOwner, ledger.owner == session.engineOwner, (ledger.releases ?? []).isEmpty,
              let hidden = session.qualifiedHiddenState, t.entries.allSatisfy({ $0.after != nil && $0.guardianPending != true })
        else { throw StageSwitchError.recoveryRequired }
        let initial = Dictionary(uniqueKeysWithValues: t.before.map { ($0.window,$0) })
        var expected = initial
        for e in t.entries { expected[e.before.window] = e.after }
        var previousSequence: UInt64?
        var expectedFocus = t.entries.last(where: { $0.action == .focus })?.before.window ?? t.originalFocus
        func verified(_ expected: [NativeSpaceWindow: StageWindowState]) async throws -> StageWindowSample {
            let s = try await session.read(t.scope)
            guard token == epoch, current(), !Task.isCancelled, s.generation == t.generation, s.scope == t.scope, s.nativeID == t.nativeID, session.engineOwner == t.owner,
                  session.qualifiedHiddenState == hidden, previousSequence.map({ s.sequence > $0 }) != false,
                  t.workArea.map({ $0 == s.workArea }) != false, s.foreignFocusScope == nil,
                  s.windows == expected, s.focus == expectedFocus else { throw StageSwitchError.recoveryRequired }
            previousSequence = s.sequence
            return s
        }
        let start = try await verified(expected)
        let committed = store.groups(in: t.scope).first { $0.id == t.target && $0.verifiedActive == true }
        if t.verifiedDirectoryCommit, let committed,
           committed.members.contains(where: { $0.id == committed.selectedMember && $0.windowHint == t.preferred }),
           start.focus == t.preferred {
            let second = try await verified(expected)
            guard second.focus == t.preferred else { throw StageSwitchError.recoveryRequired }
            try update { $0.pending = nil }; return
        }
        for index in t.entries.indices.reversed() {
            let e = t.entries[index]
            guard let after = e.after else { throw StageSwitchError.recoveryRequired }
            _ = try await verified(expected)
            let inverse: StageWindowAction?
            var inverseBefore = after
            switch e.action {
            case .hide: inverse = .show
            case .show:
                guard let focus = expectedFocus, focus == t.originalFocus, focus != after.window,
                      expected[focus]?.visibility == .visible else { throw StageSwitchError.recoveryRequired }
                if t.owner?.backend == .corner {
                    guard t.ownedBefore.contains(where: {
                        $0.owner == t.owner && $0.scope == t.scope && $0.nativeID == t.nativeID &&
                        $0.member == e.member && $0.group == e.group && $0.hidden == e.before && $0.original == after
                    }) else { throw StageSwitchError.recoveryRequired }
                }
                inverse = .hide
            case .place: inverse = .place(e.before.frame)
            case .focus:
                // An incoming window can be parked again only after the previous responder has the keyboard.
                let previous = t.entries[..<index].last(where: { $0.action == .focus })?.before.window ?? t.originalFocus
                if previous == expectedFocus {
                    inverse = nil
                } else {
                    guard let previous, let state = expected[previous], state.visibility == .visible,
                          initial[previous]?.lifetime == state.lifetime, session.mayManage(state),
                          store.groups(in: t.scope).contains(where: { group in group.members.contains {
                              $0.windowHint == previous && store.isBound($0, to: state.lifetime)
                          } }) else { throw StageSwitchError.recoveryRequired }
                    inverseBefore = state
                    inverse = .focus
                }
            }
            var undoCommand: StageWindowCommand?
            if let inverse {
                // Mark the ambiguous interval of the inverse as well. A crash never replays it.
                let inverseIntent = UUID()
                try update {
                    let last = $0.pending!.entries.count - 1
                    $0.pending!.entries[last].after = nil
                    $0.pending!.entries[last].undoIntent = inverseIntent
                    $0.pending!.entries[last].undoBefore = inverseBefore
                }
                undoCommand = try await undo(inverse, intent: inverseIntent, before: inverseBefore, original: e.before, t: t, session: session)
                if inverse == .focus { expectedFocus = inverseBefore.window }
            }
            expected[e.before.window] = e.before
            _ = try await verified(expected); _ = try await verified(expected)
            if let command = undoCommand, t.owner?.backend == .corner, command.action == .hide || command.action == .show {
                try update { s in
                    s.owned.removeAll { $0.scope == t.scope && $0.hidden.window == command.before.window }
                    if command.action == .hide {
                        s.owned.append(.init(scope:t.scope,original:command.before,hidden:e.before,owner:t.owner,
                            group:command.group,member:command.member,nativeID:t.nativeID))
                    }
                    s.pending!.entries[s.pending!.entries.count-1].guardianPending = true
                }
                try await session.didVerify(command,after:e.before)
            }
            try update { _ = $0.pending?.entries.popLast() }
        }
        let restored = try await verified(initial)
        guard restored.focus == t.originalFocus else { throw StageSwitchError.recoveryRequired }
        try update { state in
            state.owned.removeAll { $0.scope == t.scope }; state.owned.append(contentsOf: t.ownedBefore); state.pending = nil
        }
    }
    private func undo(_ action: StageWindowAction, intent: UUID, before: StageWindowState, original: StageWindowState,
                      t: Transaction, session: StageWindowSession) async throws -> StageWindowCommand? {
        if t.intent != nil, let group = store.groups(in: t.scope).first(where: { $0.members.contains { $0.windowHint == before.window } }),
           let member = group.members.first(where: { $0.windowHint == before.window }) {
            let command = StageWindowCommand(intent:intent,group:group.id,member:member.id,generation:t.generation,
                scope:t.scope,nativeID:t.nativeID,action:action,before:before,restoring:action == .show,
                restoreFrame:action == .show || action == .hide ? original.frame : nil)
            try await session.dispatch(command)
            return command
        } else {
            guard t.owner == nil else { throw StageSwitchError.recoveryRequired }
            try await session.apply(action, to: before, in: t.scope, generation: t.generation)
            return nil
        }
    }

    private func readReleaseState(_ expected: StageWindowState, of entry: Ownership, owner: StageEngineOwner,
                                  token: UUID, session: StageWindowSession) async throws -> StageWindowSample {
        guard epoch == token, session.engineOwner == owner, entry.owner == owner, let native = entry.nativeID
        else { throw StageSwitchError.interrupted }
        let one = try await session.read(entry.scope)
        let two = try await session.read(entry.scope)
        guard epoch == token, session.engineOwner == owner, one.scope == entry.scope, two.scope == one.scope,
              one.generation == owner.generation, two.generation == owner.generation,
              one.nativeID == native, two.nativeID == native, one.sequence < two.sequence,
              one.windows == two.windows, two.windows[expected.window] == expected,
              one.workArea == two.workArea, one.focus == two.focus, one.foreignFocusScope == two.foreignFocusScope
        else { throw StageSwitchError.recoveryRequired }
        return two
    }

    func systemReturnRequirements(for owner: StageEngineOwner) throws -> [StageWindowReturn] {
        guard !busy, !journalCommitUnconfirmed, owner.backend == .spaces,
              ledger.owner == nil || ledger.owner == owner else { throw StageSwitchError.recoveryRequired }
        try verifyJournal()
        var returns = [NativeSpaceWindow: StageWindowReturn]()
        for entry in ledger.owned {
            guard entry.owner == owner, let home = entry.nativeID else { throw StageSwitchError.ownership }
            returns[entry.original.window] = .init(original:entry.original, scope:entry.scope, nativeID:home)
        }
        for release in ledger.releases ?? [] {
            let entry = release.owned
            guard entry.owner == owner, let home = entry.nativeID else { throw StageSwitchError.ownership }
            returns[entry.original.window] = .init(original:entry.original, scope:entry.scope, nativeID:home)
        }
        if let pending = ledger.pending {
            guard pending.owner == owner, let home = pending.nativeID else { throw StageSwitchError.ownership }
            // Include uncertain issued hides as well; a callback error is not proof
            // that no move happened. The engine's release settles its retained lease.
            for entry in pending.entries where entry.action == .hide || entry.action == .show {
                let original = returns[entry.before.window]?.original ??
                    pending.ownedBefore.first(where: { $0.original.window == entry.before.window })?.original ?? entry.before
                returns[entry.before.window] = .init(original:original, scope:pending.scope, nativeID:home)
            }
        }
        return returns.values.sorted { $0.original.window.number < $1.original.window.number }
    }

    func confirmSystemReturn(_ returned: [StageWindowReturn], owner: StageEngineOwner) throws {
        guard try systemReturnRequirements(for:owner) == returned else { throw StageSwitchError.ownership }
        try withdrawVerifiedActivity()
        try update {
            $0.owned.removeAll(); $0.pending = nil; $0.releases = nil
            $0.owner = nil; $0.activeScopes = nil
        }
    }

    /// Freeze first. An old owner may release independently confirmed hides. Neither an ambiguous write nor
    /// a modified/reused window becomes an instruction to the replacement backend.
    public func releaseOwned(_ session: StageWindowSession) async throws {
        guard !busy else { throw StageSwitchError.busy }
        guard !journalCommitUnconfirmed else { throw StageSwitchError.recoveryRequired }
        guard let owner = session.engineOwner, ledger.owner == owner else { throw StageSwitchError.ownership }
        busy = true; defer { busy = false }
        let token = epoch, touched = Set(ledger.pending?.entries.filter { $0.after == nil }.map { $0.before.window } ?? [])
        try withdrawVerifiedActivity()
        // A previous pass can finish the actual restore before the Guardian's terminal record
        // becomes readable. Only these previously verified restores may settle without a write.
        for release in ledger.releases ?? [] where release.restored == true && owner.backend == .corner {
            let entry = release.owned
            guard !touched.contains(entry.original.window), let group = entry.group,
                  let member = entry.member, let native = entry.nativeID,
                  (try? await readReleaseState(entry.original, of: entry, owner: owner, token: token, session: session)) != nil
            else { continue }
            let command = StageWindowCommand(intent: release.intent, group: group, member: member, generation: owner.generation,
                scope: entry.scope, nativeID: native, action: .show, before: entry.hidden, restoring: true, restoreFrame: entry.original.frame)
            try verifyJournal()
            guard await session.readsFinalRelease(command) else { continue }
            try update { $0.releases?.removeAll { $0.intent == release.intent } }
        }
        for entry in ledger.owned where entry.owner == owner && !touched.contains(entry.hidden.window) &&
                !(ledger.releases ?? []).contains(where: { $0.owned.hidden.window == entry.hidden.window }) {
            guard token == epoch, session.engineOwner == owner,
                  let group = entry.group, let member = entry.member, let native = entry.nativeID else { break }
            do {
                let two = try await readReleaseState(entry.hidden, of: entry, owner: owner, token: token, session: session)
                let intent = UUID()
                try update { $0.releases = ($0.releases ?? []) + [.init(intent: intent, owned: entry)] }
                let command = StageWindowCommand(intent:intent,group:group,member:member,generation:two.generation,
                    scope:entry.scope,nativeID:native,action:.show,before:entry.hidden,restoring:true,restoreFrame:entry.original.frame)
                try await session.dispatch(command)
                var expected = two.windows; expected[entry.hidden.window] = entry.original
                var sequence = two.sequence
                for _ in 0..<2 {
                    let after = try await session.read(entry.scope)
                    guard token == epoch, session.engineOwner == owner, after.scope == two.scope, after.generation == two.generation,
                          after.nativeID == native, after.windows == expected, after.focus == two.focus,
                          after.workArea == two.workArea, after.sequence > sequence else { throw StageSwitchError.recoveryRequired }
                    sequence = after.sequence
                }
                try update { s in
                    s.owned.removeAll { $0 == entry }
                    if let i = s.releases?.firstIndex(where:{ $0.intent == intent }) { s.releases?[i].restored = true }
                }
                if owner.backend == .corner { try await session.didVerify(command,after:entry.original) }
                try update { $0.releases?.removeAll { $0.intent == intent } }
            } catch {
                guard token == epoch else { throw StageSwitchError.interrupted }
                // Proceed only after independent re-admission of the other window and its bystanders.
                continue
            }
        }
        if let pending = ledger.pending, ledger.owned.isEmpty, (ledger.releases ?? []).isEmpty {
            try await confirmInterruptedRelease(pending, owner: owner, session: session, token: token)
        }
        guard token == epoch, ledger.owned.isEmpty, ledger.pending == nil, (ledger.releases ?? []).isEmpty else {
            throw StageSwitchError.recoveryRequired
        }
        // Retain the durable owner until the prior worker has also positively confirmed zero leases and closed.
    }

    /// Closing a yielded or cancelled Stage transaction is read-only. An uncertain primitive, layout change
    /// or incomplete Guardian exchange remains the former worker's responsibility.
    private func confirmInterruptedRelease(_ pending: Transaction, owner: StageEngineOwner,
                                           session: StageWindowSession, token: UUID) async throws {
        guard pending.owner == owner, pending.generation == owner.generation, let transaction = pending.intent,
              let focus = pending.yieldedFocus ?? pending.focusAtSurfaceInterruption ?? pending.focusAtCancellation,
              pending.focusAtSurfaceInterruption.map({ $0 == pending.preferred && pending.yieldedFocus == nil && pending.focusAtCancellation == nil }) != false,
              pending.focusAtCancellation.map({ $0 == pending.preferred && owner.backend == .spaces &&
                  pending.yieldedFocus == nil && pending.focusAtSurfaceInterruption == nil }) != false,
              let area = pending.workArea, !pending.verifiedDirectoryCommit,
              !pending.entries.isEmpty, pending.entries.allSatisfy({ entry in
                  guard entry.intent != nil, entry.after != nil, entry.undoIntent == nil, entry.guardianPending != true else { return false }
                  switch entry.action { case .hide, .show, .focus: return true; case .place: return false }
              }) else { throw StageSwitchError.recoveryRequired }
        var expected = Dictionary(uniqueKeysWithValues: pending.before.map { ($0.window, $0) })
        for held in pending.ownedBefore {
            guard held.owner == owner, held.scope == pending.scope, expected[held.hidden.window] == held.hidden else {
                throw StageSwitchError.recoveryRequired
            }
            expected[held.hidden.window] = held.original
        }
        func read() async throws -> UInt64 {
            let sample = try await session.read(pending.scope)
            guard epoch == token, session.engineOwner == owner, sample.generation == owner.generation, sample.scope == pending.scope,
                  sample.nativeID == pending.nativeID, sample.workArea == area, sample.focus == focus,
                  ((pending.focusAtSurfaceInterruption == nil && pending.focusAtCancellation == nil) || sample.foreignFocusScope == nil),
                  sample.windows == expected else { throw StageSwitchError.recoveryRequired }
            return sample.sequence
        }
        let first = try await read(), second = try await read()
        guard first < second else { throw StageSwitchError.recoveryRequired }
        try update {
            $0.lastInterruptedRelease = .init(transaction: transaction, owner: owner, scope: pending.scope, focus: focus,
                                              firstSequence: first, secondSequence: second)
            $0.pending = nil
        }
    }

    func confirmReleased(_ owner: StageEngineOwner) throws {
        guard !busy, !requiresRecovery, ledger.owned.isEmpty else {
            throw StageSwitchError.recoveryRequired
        }
        guard let stamped = ledger.owner else { return }
        guard stamped == owner else { throw StageSwitchError.ownership }
        try update { $0.owner = nil; $0.releases = nil; $0.activeScopes = nil }
    }

}
