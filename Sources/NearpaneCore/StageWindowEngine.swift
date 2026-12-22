import Foundation

@MainActor enum StageEngineLifecycleTrace {
    private static let enabled = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
    static func record(_ phase: String, _ fields: @autoclosure () -> [String: Any]) {
        guard enabled else { return }
        var event = fields()
        event["event"] = "stageEngineLifecycle"
        event["phase"] = phase
        event["uptime"] = ProcessInfo.processInfo.systemUptime
        guard var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) else { return }
        data.append(0x0a)
        try? FileHandle.standardError.write(contentsOf: data)
    }
    static func source(_ function: String, _ file: StaticString, _ line: UInt) -> [String: Any] {
        ["function": function, "file": String(describing: file), "line": line]
    }
}

/// Correlates one metadata scheduling scope. It grants no window-write authority.
public struct StageMetadataReadScope: Hashable, Sendable {
    public enum Purpose: String, Sendable { case witness, hide, show, restoreShow, focusPreparation, focusConfirmation, placementConfirmation }
    package let id: UUID
    package let purpose: Purpose
    package init(purpose: Purpose = .witness) { id = UUID(); self.purpose = purpose }
}

/// Swift supplies the independent, complete inventory and keeps the exact-window ordinary focus/placement
/// operations. The Rust worker only receives visibility requests. Both lanes require the same exclusive lease.
@MainActor public protocol StageEngineWindowWitness: AnyObject {
    func automaticLayout(for windows: [NativeSpaceWindow], in scope: StageGroupScope,
                         currentWorkArea: SurfaceRect) throws -> StageGroupLayoutContext?
    func read(_ scope: StageGroupScope, owner: StageEngineOwner) async throws -> StageWindowSample
    func read(_ scope: StageGroupScope, owner: StageEngineOwner, within metadata: StageMetadataReadScope?) async throws -> StageWindowSample
    func read(_ scope: StageGroupScope, owner: StageEngineOwner, within metadata: StageMetadataReadScope?,
              current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample
    func readPreparingHeldSelection(_ scope: StageGroupScope, owner: StageEngineOwner,
                                    current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample
    func readPreparingCoordinatedDispatch(_ scope: StageGroupScope, owner: StageEngineOwner,
                                         baseline: StageWindowSample, within metadata: StageMetadataReadScope,
                                         current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample
    /// Consume one sealed visibility result for a following FOCUS. The returned
    /// original HID counters stay live through every write permit; no new read
    /// sequence or worker-health result is manufactured.
    func consumeFocusObservation(_ baseline: StageWindowSample, owner: StageEngineOwner,
                                 within metadata: StageMetadataReadScope, current: @MainActor () -> Bool) -> [UInt32]?
    /// Recheck every original physically against the adjacent complete sample.
    /// Reusing its directory does not manufacture a newer whole-group sequence.
    func revalidateVisibilityObservation(_ baseline: StageWindowSample, owner: StageEngineOwner,
        within metadata: StageMetadataReadScope, current: @escaping @MainActor () -> Bool) async throws -> [UInt32]?
    /// Read-only confirmation of one retained visible original becoming minimized.
    /// Any usable-area expansion remains a candidate until the coordinator has
    /// checked the complete transition and saved its equivalent layout basis.
    func readMinimizationTransition(_ scope: StageGroupScope, owner: StageEngineOwner,
                                    intent: StageWindowMinimization, baseline: StageWindowSample,
                                    within metadata: StageMetadataReadScope?) async throws -> StageWindowSample
    func commitMinimizationTransition(_ intent: StageWindowMinimization, owner: StageEngineOwner,
                                      observed: StageWindowSample) throws
    func beginMetadataReadScope(owner: StageEngineOwner, purpose: StageMetadataReadScope.Purpose) async throws -> StageMetadataReadScope?
    func hasMetadataReadScope(_ scope: StageMetadataReadScope, owner: StageEngineOwner) -> Bool
    func endMetadataReadScope(_ scope: StageMetadataReadScope)
    func armOrdinaryDirectoryBoundary(after command: StageWindowCommand, owner: StageEngineOwner,
                                      within metadata: StageMetadataReadScope, current: @escaping @MainActor () -> Bool)
    func cancelMetadataReadScopes()
    func readBystanders(of command: StageWindowCommand, measured: SurfaceRect, owner: StageEngineOwner) async throws -> StageWindowSample
    func ordinary(_ command: StageWindowCommand, valid: @escaping @MainActor () -> Bool) async throws
    func ordinary(_ command: StageWindowCommand, coordinatedReadback: Bool,
                  valid: @escaping @MainActor () -> Bool) async throws
    func ordinary(_ command: StageWindowCommand, coordinatedReadback: Bool, expectedFocus: NativeSpaceWindow?,
                  valid: @escaping @MainActor () -> Bool) async throws
    func permits(_ owner: StageEngineOwner, restoring: Bool) -> Bool
    func mayManage(_ state: StageWindowState) -> Bool
    func beginRelease()
    /// Revoke any shared observation boundary before native preparation or an
    /// ordinary writer can suspend and admit a new operation.
    func willWrite(_ command: StageWindowCommand)
    func expectVisibility(_ command: StageWindowCommand, nativeID: UInt64, frame: SurfaceRect?)
    func beginSelectionContinuation(_ token: UUID, baseline: StageWindowSample, owner: StageEngineOwner) -> Bool
    func endSelectionContinuation(_ token: UUID)
    func observeSelectionPrimitive(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expected: StageWindowState, focus: NativeSpaceWindow?, settling: Bool) async throws -> StageWindowPhysicalObservation
    func ordinarySelectionPrimitive(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expectedFocus: NativeSpaceWindow?, valid: @escaping @MainActor () -> Bool) async throws -> StageWindowPhysicalObservation
    func confirmsSystemReturn(_ window: StageWindowReturn) async -> Bool
}

public extension StageEngineWindowWitness {
    func beginSelectionContinuation(_ token: UUID, baseline: StageWindowSample, owner: StageEngineOwner) -> Bool { false }
    func endSelectionContinuation(_ token: UUID) {}
    func observeSelectionPrimitive(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expected: StageWindowState, focus: NativeSpaceWindow?, settling: Bool) async throws -> StageWindowPhysicalObservation {
        throw StageSwitchError.unavailable
    }
    func ordinarySelectionPrimitive(_ command: StageWindowCommand, token: UUID, owner: StageEngineOwner,
        expectedFocus: NativeSpaceWindow?, valid: @escaping @MainActor () -> Bool) async throws -> StageWindowPhysicalObservation {
        throw StageSwitchError.unavailable
    }
    func revalidateVisibilityObservation(_ baseline: StageWindowSample, owner: StageEngineOwner,
        within metadata: StageMetadataReadScope, current: @escaping @MainActor () -> Bool) async throws -> [UInt32]? { nil }
    func consumeFocusObservation(_ baseline: StageWindowSample, owner: StageEngineOwner,
                                 within metadata: StageMetadataReadScope, current: @MainActor () -> Bool) -> [UInt32]? { nil }
    func ordinary(_ command: StageWindowCommand, coordinatedReadback: Bool, expectedFocus: NativeSpaceWindow?,
                  valid: @escaping @MainActor () -> Bool) async throws {
        guard expectedFocus == nil else { throw StageSwitchError.ownership }
        try await ordinary(command, coordinatedReadback: coordinatedReadback, valid: valid)
    }
    func ordinary(_ command: StageWindowCommand, coordinatedReadback: Bool,
                  valid: @escaping @MainActor () -> Bool) async throws {
        try await ordinary(command, valid: valid)
    }
    func automaticLayout(for windows: [NativeSpaceWindow], in scope: StageGroupScope,
                         currentWorkArea: SurfaceRect) throws -> StageGroupLayoutContext? { nil }
    func read(_ scope: StageGroupScope, owner: StageEngineOwner, within metadata: StageMetadataReadScope?) async throws -> StageWindowSample {
        try await read(scope, owner: owner)
    }
    func read(_ scope: StageGroupScope, owner: StageEngineOwner, within metadata: StageMetadataReadScope?,
              current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        let sample = try await read(scope, owner: owner, within: metadata)
        guard !Task.isCancelled, current() else { throw StageSwitchError.interrupted }
        return sample
    }
    func readPreparingHeldSelection(_ scope: StageGroupScope, owner: StageEngineOwner,
                                    current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        try await read(scope, owner: owner)
    }
    /// Adapters without the specific opening-directory proof keep their ordinary read.
    func readPreparingCoordinatedDispatch(_ scope: StageGroupScope, owner: StageEngineOwner,
                                         baseline: StageWindowSample, within metadata: StageMetadataReadScope,
                                         current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        try await read(scope, owner: owner, within: metadata)
    }
    func readMinimizationTransition(_ scope: StageGroupScope, owner: StageEngineOwner,
                                    intent: StageWindowMinimization, baseline: StageWindowSample,
                                    within metadata: StageMetadataReadScope?) async throws -> StageWindowSample {
        try await read(scope, owner: owner, within: metadata)
    }
    func commitMinimizationTransition(_ intent: StageWindowMinimization, owner: StageEngineOwner,
                                      observed: StageWindowSample) throws {}
    func beginMetadataReadScope(owner: StageEngineOwner, purpose: StageMetadataReadScope.Purpose) async throws -> StageMetadataReadScope? { nil }
    func hasMetadataReadScope(_ scope: StageMetadataReadScope, owner: StageEngineOwner) -> Bool { false }
    func endMetadataReadScope(_ scope: StageMetadataReadScope) {}
    func armOrdinaryDirectoryBoundary(after command: StageWindowCommand, owner: StageEngineOwner,
                                      within metadata: StageMetadataReadScope, current: @escaping @MainActor () -> Bool) {}
    func cancelMetadataReadScopes() {}
    func readBystanders(of command: StageWindowCommand, measured: SurfaceRect, owner: StageEngineOwner) async throws -> StageWindowSample {
        throw StageSwitchError.unavailable
    }
    func beginRelease() {}
    func willWrite(_ command: StageWindowCommand) {}
    func expectVisibility(_ command: StageWindowCommand, nativeID: UInt64, frame: SurfaceRect?) {}
    func confirmsSystemReturn(_ window: StageWindowReturn) async -> Bool { false }
}

public struct StageWindowReturn: Equatable, Sendable {
    public let original: StageWindowState, scope: StageGroupScope, nativeID: UInt64
    public init(original: StageWindowState, scope: StageGroupScope, nativeID: UInt64) {
        self.original = original; self.scope = scope; self.nativeID = nativeID
    }
}

/// A live original-object AX notice or an explicitly observed state transition.
/// Neither source proves a human click or authorizes a write. The coordinator
/// must prove the complete external change twice before retiring the original.
public struct StageWindowMinimization: Equatable, Sendable {
    public enum Source: String, Sendable {
        case axNotice, physicalTransition, idleObservation
        public var usesIdleBaseline: Bool { self != .physicalTransition }
    }
    public let event: UUID, window: NativeSpaceWindow, lifetime: UUID
    public let source: Source
    public let expectedSibling: NativeSpaceWindow?
    public init(event: UUID, window: NativeSpaceWindow, lifetime: UUID, source: Source = .axNotice) {
        self.event = event; self.window = window; self.lifetime = lifetime; self.source = source
        expectedSibling = nil
    }
    /// A directly observed idle transition either hands focus to the original
    /// sibling or leaves the original owner's sole visible window focusless.
    public init(event: UUID, window: NativeSpaceWindow, lifetime: UUID, idleSibling: NativeSpaceWindow?) {
        self.event = event; self.window = window; self.lifetime = lifetime
        source = .idleObservation; expectedSibling = idleSibling
    }
}

/// Holds one read-only observation at the sealed final-read boundary. The Host
/// captures its original receiver and context before that read can suspend.
/// Starting observation supplies no minimization evidence or window authority;
/// Core must still obtain both complete witnesses and commit their proof.
@MainActor public final class StageFinalMinimizationRead {
    private let current: @MainActor () -> Bool
    private let begin: @MainActor () -> Task<StageWindowMinimization?, Never>?
    private var end: (@MainActor () -> Void)?
    private var observation: Task<StageWindowMinimization?, Never>?
    private var attempted = false

    public init(current: @escaping @MainActor () -> Bool,
                begin: @escaping @MainActor () -> Task<StageWindowMinimization?, Never>?,
                end: @escaping @MainActor () -> Void) {
        self.current = current; self.begin = begin; self.end = end
    }

    public var isCurrent: Bool { end != nil && !Task.isCancelled && current() }

    /// Synchronous so the screen-notification turn installs the pending cue
    /// before any suspended directory producer can resume on the same actor.
    @discardableResult public func beginObservation() -> Bool {
        guard isCurrent else { return false }
        if !attempted { attempted = true; observation = begin() }
        return observation != nil && isCurrent
    }

    public func observe() async -> StageWindowMinimization? {
        guard beginObservation(), let observation else { return nil }
        let result = await withTaskCancellationHandler {
            await observation.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish() }
        }
        return isCurrent ? result : nil
    }

    public func finish() {
        guard let end else { return }
        self.end = nil
        observation?.cancel(); observation = nil
        end()
    }
}

/// The Host captures this complete visible sample on the original AX-notice
/// turn. It permits only fresh read-only revalidation before idle retirement.
public struct StageMinimizationRevalidation: Sendable {
    public let intent: StageWindowMinimization, baseline: StageWindowSample
    public init(intent: StageWindowMinimization, baseline: StageWindowSample) {
        self.intent = intent; self.baseline = baseline
    }
}

public struct StageSelectionYieldedToMinimization: LocalizedError {
    public let intent: StageWindowMinimization
    public var errorDescription: String? { "窗口已最小化，本次窗口组选择已结束。" }
}

/// Independent metadata from the signed ordinary controller's retained AX element and WindowServer.
/// No pixel, title or document content is requested or transferred.
public struct StageWindowPhysicalObservation: Codable, Equatable, Sendable {
    public let id: ManagedWindowID, frame: SurfaceRect, membership: UInt64
    public let onscreen, minimized: Bool
    public let focus: NativeSpaceWindow?
    public let focuslessApplication: StageFocuslessApplication?
    public let nativeFocusEndpoint: StageNativeFocusEndpoint?
    public init(id: ManagedWindowID, frame: SurfaceRect, membership: UInt64, onscreen: Bool, minimized: Bool,
                focus: NativeSpaceWindow?, focuslessApplication: StageFocuslessApplication? = nil,
                nativeFocusEndpoint: StageNativeFocusEndpoint? = nil) {
        self.id = id; self.frame = frame; self.membership = membership; self.onscreen = onscreen; self.minimized = minimized; self.focus = focus
        self.focuslessApplication = focuslessApplication
        self.nativeFocusEndpoint = nativeFocusEndpoint
    }
}

package struct StageEngineReply {
    let status, flags: UInt32
    let intent: UUID, nativeID: UInt64, frame: SurfaceRect?
    let workAreaObstructed: Bool
    /// Conservative start + the original HIDE_MINIMIZED ticket timeout. This
    /// permits no write and must never be renewed after a failed observation.
    package let minimizationObservationDeadline: TimeInterval?
    /// Only an original, successful HIDE_MINIMIZED terminal may report a natural receiver.
    package let minimizationHandoffEndpoint: StageNativeFocusEndpoint?
    package init(status: UInt32, flags: UInt32, intent: UUID, nativeID: UInt64, frame: SurfaceRect? = nil,
                 workAreaObstructed: Bool = false, minimizationObservationDeadline: TimeInterval? = nil,
                 minimizationHandoffEndpoint: StageNativeFocusEndpoint? = nil) {
        self.status = status; self.flags = flags; self.intent = intent; self.nativeID = nativeID; self.frame = frame
        self.workAreaObstructed = workAreaObstructed
        self.minimizationObservationDeadline = minimizationObservationDeadline
        self.minimizationHandoffEndpoint = minimizationHandoffEndpoint
    }
    func verifies(_ intent: UUID, _ mask: UInt32) -> Bool {
        self.intent == intent && status == 0 && flags & mask == mask
    }
}

/// Accompanies the first independent physical observation from the submitted command.
struct StageDispatchObservation {
    let sample: StageWindowSample
    let handoff: StageMinimizationHandoff?
}

/// Transaction-local results never advance a whole-window observation sequence.
/// Only the original session may advance this state from a physical receipt.
@MainActor final class StageSelectionContinuation {
    let baseline: StageWindowSample
    fileprivate let token = UUID(), session: UUID, owner: StageEngineOwner, input: [UInt32]
    private(set) var windows: [NativeSpaceWindow: StageWindowState]
    private(set) var focus: NativeSpaceWindow?
    fileprivate var active = true
    fileprivate init(baseline: StageWindowSample, session: UUID, owner: StageEngineOwner) {
        self.baseline = baseline; self.session = session; self.owner = owner
        input = WindowSelectionInput.counters(); windows = baseline.windows; focus = baseline.focus
    }
    fileprivate func record(_ receipt: StagePrimitiveReceipt) {
        windows[receipt.command.before.window] = receipt.after; focus = receipt.focus
    }
}

struct StagePrimitiveReceipt {
    let command: StageWindowCommand, after: StageWindowState, focus: NativeSpaceWindow?
    fileprivate init(command: StageWindowCommand, after: StageWindowState, focus: NativeSpaceWindow?) {
        self.command = command; self.after = after; self.focus = focus
    }
}

private enum StageEngineDispatchResult {
    case observation(StageDispatchObservation), primitive(StagePrimitiveReceipt)
    var fullObservation: StageDispatchObservation? { if case .observation(let value) = self { value } else { nil } }
}

struct StageMinimizationHandoff {
    let endpoint: StageNativeFocusEndpoint, deadline: TimeInterval

    func confirms(source: NativeSpaceWindow, before: StageWindowSample, after: StageWindowSample, now: TimeInterval) -> Bool {
        guard now.isFinite, deadline.isFinite, now < deadline, source.pid > 0, source.birth > 0,
              before.nativeFocusEndpoint == .noFocusedWindow(.init(pid: source.pid, birth: source.birth)),
              before.focuslessApplication == .init(pid: source.pid, birth: source.birth),
              before.focus == nil, before.foreignFocusScope == nil, before.windows[source]?.visibility == .minimized,
              !before.windows.values.contains(where: { $0.window.pid == source.pid && $0.visibility == .visible }),
              after.nativeFocusEndpoint == endpoint, after.focuslessApplication == nil, after.foreignFocusScope == nil
        else { return false }
        switch endpoint {
        case let .finderDesktop(pid, birth):
            return pid > 0 && pid != source.pid && birth > 0 && after.focus == nil
        case let .window(receiver):
            guard receiver.pid > 0, receiver.pid != source.pid, receiver.birth > 0, receiver.number > 0,
                  let original = before.windows[receiver], original.visibility == .visible, original.hiddenSpaceID == nil
            else { return false }
            return after.focus == receiver && after.windows[receiver] == original
        case .noFocusedWindow: return false
        }
    }
}

/// An original physical read completed, but the just-cleared minimized target
/// remains onscreen or front-focused. This is a rejected observation, never a
/// StageWindowSample or a visibility proof. All other classification faults keep
/// their ordinary errors and cannot authorize another read through this seam.
package struct StageMinimizationClassificationPending: Error {
    package let owner: StageEngineOwner, intent: StageWindowMinimization, metadata: StageMetadataReadScope
    package let baselineSequence: UInt64, window: NativeSpaceWindow, lifetime: UUID
    package let membership: UInt64, frame: SurfaceRect
    package init(owner: StageEngineOwner, intent: StageWindowMinimization, metadata: StageMetadataReadScope,
        baselineSequence: UInt64, window: NativeSpaceWindow, lifetime: UUID, membership: UInt64, frame: SurfaceRect) {
        self.owner = owner; self.intent = intent; self.metadata = metadata; self.baselineSequence = baselineSequence
        self.window = window; self.lifetime = lifetime; self.membership = membership; self.frame = frame
    }
}

@MainActor package protocol StageEngineTransport: AnyObject {
    /// Existing synchronous owner/channel state only, never a native HEALTH.
    func ownsActiveChannel(_ owner: StageEngineOwner) -> Bool
    func observesSingleMinimizedOwner(_ window: NativeSpaceWindow, home: UInt64) -> Bool
    func observesEnrolledMinimizedOwner(_ source: StageWindowState, home: UInt64, held: StageWindowCommand.HeldOwnerPeer?) -> Bool
    func submit(_ operation: UInt32, owner: StageEngineOwner, _ c: StageWindowCommand) async throws -> StageEngineReply
    func start(_ owner: StageEngineOwner, nativeID: UInt64) async throws
    func checkRetirementSurface(_ scope: StageGroupScope, nativeID: UInt64, bottomOnly: Bool, owner: StageEngineOwner) async throws
    func prepareHide(_ command: StageWindowCommand, owner: StageEngineOwner) async throws
    /// True only after this worker excluded the HIDE ticket permanently and its prepared Guardian
    /// acknowledged its durable, independently witnessed withdrawal for this exact intent.
    func withdrawUnsubmittedHide(_ command: StageWindowCommand, owner: StageEngineOwner) async throws -> Bool
    func returnMeasured(_ proof: MeasuredCornerHide, intent: UUID, valid: @escaping @MainActor () -> Bool) async throws -> StageEngineReply
    func confirmMeasuredReturn(_ proof: MeasuredCornerHide, intent: UUID) async throws
    func verified(_ command: StageWindowCommand, after: StageWindowState, owner: StageEngineOwner) async throws
    func readsFinalRelease(_ command: StageWindowCommand, owner: StageEngineOwner) async -> Bool
    func revoke()
    func health(_ owner: StageEngineOwner, intent: UUID) async throws -> StageEngineReply
    func close() async -> Bool
    func close(systemOverviewReturn: Bool) async -> Bool
}

package extension StageEngineTransport {
    func close(systemOverviewReturn: Bool) async -> Bool { await close() }
    func ownsActiveChannel(_ owner: StageEngineOwner) -> Bool { false }
    func observesSingleMinimizedOwner(_ window: NativeSpaceWindow, home: UInt64) -> Bool { false }
    func observesEnrolledMinimizedOwner(_ source: StageWindowState, home: UInt64, held: StageWindowCommand.HeldOwnerPeer?) -> Bool {
        held == nil && observesSingleMinimizedOwner(source.window, home: home)
    }
    func returnMeasured(_ proof: MeasuredCornerHide, intent: UUID, valid: @escaping @MainActor () -> Bool) async throws -> StageEngineReply {
        throw StageSwitchError.unavailable
    }
    func confirmMeasuredReturn(_ proof: MeasuredCornerHide, intent: UUID) async throws { throw StageSwitchError.unavailable }
    func withdrawUnsubmittedHide(_ command: StageWindowCommand, owner: StageEngineOwner) async throws -> Bool { false }
    func readsFinalRelease(_ command: StageWindowCommand, owner: StageEngineOwner) async -> Bool { false }
}

/// The original signed Guardian has independently acknowledged a physical landing.
/// This error carries no evidence of visual or input isolation.
package struct MeasuredCornerHide: Error {
    package let owner: StageEngineOwner, command: StageWindowCommand, landing: SurfaceRect
    package init(owner: StageEngineOwner, command: StageWindowCommand, landing: SurfaceRect) {
        self.owner = owner; self.command = command; self.landing = landing
    }
}

/// A pre-ticket refusal allows the session to ask for proof. It cannot clear the journal.
package struct CornerHideAdmissionRefused: Error {
    package let cause: any Error
    package init(_ cause: any Error) { self.cause = cause }
}

/// The original live session yielded before calling a window writer or preparing a Guardian.
struct SupersededBeforeStageWrite: Error {
    let owner: StageEngineOwner
    let command: StageWindowCommand
    fileprivate init(owner: StageEngineOwner, command: StageWindowCommand) {
        self.owner = owner
        self.command = command
    }
}

/// The same selection lost its original input before entering this writer.
/// Unlike a superseding card, it may continue only after actual prefix settlement.
struct InputInterruptedBeforeStageWrite: Error {
    let owner: StageEngineOwner
    let command: StageWindowCommand
    fileprivate init(owner: StageEngineOwner, command: StageWindowCommand) {
        self.owner = owner; self.command = command
    }
}

/// The original ordinary writer stopped before entering its first AX primitive.
/// This is not a supersession permit: only the live session may combine it with
/// an exact queued successor and the coordinator's existing physical settlement.
package struct UnsubmittedStageOrdinaryCommand: Error {
    package let owner: StageEngineOwner
    package let command: StageWindowCommand
    package init(owner: StageEngineOwner, command: StageWindowCommand) {
        self.owner = owner; self.command = command
    }
}

/// Only the session that completed both sides of a Corner withdrawal can create this receipt.
struct UnsubmittedCornerHide: Error {
    let owner: StageEngineOwner, command: StageWindowCommand, yieldedFocus: NativeSpaceWindow?
    fileprivate init(owner: StageEngineOwner, command: StageWindowCommand, yieldedFocus: NativeSpaceWindow?) {
        self.owner = owner; self.command = command; self.yieldedFocus = yieldedFocus
    }
}

/// Issued from a complete Host observation. An adjacent writer may revalidate
/// its originals without another directory. The original sequence and input
/// stay explicit, and each write permission remains single-use.
struct PreparedSpacesDispatch {
    let sample: StageWindowSample
    let requiresSelectionHealth: Bool
    var reusesFocusObservation: Bool { focusInput != nil }
    var reusesVisibilityDirectory: Bool { visibilityInput != nil }
    fileprivate let session, token: UUID
    fileprivate let owner: StageEngineOwner
    fileprivate let command: StageWindowCommand
    fileprivate let metadata: StageMetadataReadScope?
    fileprivate let focusInput: [UInt32]?
    fileprivate let visibilityInput: [UInt32]?
    fileprivate let continuation: StageSelectionContinuation?
    fileprivate init(sample: StageWindowSample, session: UUID, token: UUID,
                     owner: StageEngineOwner, command: StageWindowCommand, metadata: StageMetadataReadScope?,
                     requiresSelectionHealth: Bool, focusInput: [UInt32]? = nil,
                     visibilityInput: [UInt32]? = nil, continuation: StageSelectionContinuation? = nil) {
        self.sample = sample; self.session = session; self.token = token
        self.owner = owner; self.command = command; self.metadata = metadata
        self.requiresSelectionHealth = requiresSelectionHealth
        self.focusInput = focusInput
        self.visibilityInput = visibilityInput
        self.continuation = continuation
    }
}

/// A warm owner is checked before its initial full witness. The held-card Host
/// can pass that same preparation into the coordinator without another initial
/// witness. Every primitive still obtains its own fresh preflight and independent
/// post-write confirmations.
package struct PreparedStageActivation {
    package let sample: StageWindowSample
    fileprivate let session, token: UUID
    fileprivate let owner: StageEngineOwner
    fileprivate let heldPreparationCurrent: (@MainActor () -> Bool)?
}

@MainActor public final class StageEngineSession: StageWindowSession {
    public let owner: StageEngineOwner
    public var engineOwner: StageEngineOwner? { owner }
    func observesSingleMinimizedOwner(_ window: NativeSpaceWindow, home: UInt64) -> Bool {
        owner.backend == .spaces && transport.observesSingleMinimizedOwner(window, home: home)
    }
    func observesEnrolledMinimizedOwner(_ source: StageWindowState, home: UInt64, held: StageWindowCommand.HeldOwnerPeer?) -> Bool {
        owner.backend == .spaces && transport.observesEnrolledMinimizedOwner(source, home: home, held: held)
    }
    private let witness: any StageEngineWindowWitness, transport: any StageEngineTransport
    fileprivate let measurementCohort: StageR4CohortAdmission?
    private let cohortReceiver: (@MainActor (NativeSpaceWindow) -> Bool)?
    private var frozen = false, closed = false, recovering = false
    public private(set) var backendFailed = false
    public var isFrozen: Bool { frozen }
    public var minimizationPending: @MainActor () -> Bool = { false }
    public var confirmedMinimization: @MainActor () async -> StageWindowMinimization? = { nil }
    public var minimizationIsCurrent: @MainActor (StageWindowMinimization) -> Bool = { _ in false }
    public var minimizationInputCounters: @MainActor (StageWindowMinimization) -> [UInt32]? = { _ in nil }
    public var observeMinimizationTransition: @MainActor (StageWindowState) async -> StageWindowMinimization? = { _ in nil }
    public var armFinalMinimizationRead: @MainActor (StageWindowSample, StageMetadataReadScope) -> StageFinalMinimizationRead? = { _, _ in nil }
    public var beginMinimizationRetirement: (@MainActor (StageWindowCommand, StageMetadataReadScope) -> StageWindowMinimization?)?
    public var endMinimizationRetirement: @MainActor (StageWindowCommand) -> Void = { _ in }
    var minimizationObservationUptime: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    public var minimizationCandidateIsCurrent: @MainActor (StageWindowMinimization) -> Bool = { _ in false }
    public var confirmMinimizationTransition: @MainActor (StageWindowMinimization) -> Bool = { _ in false }
    private var enrolledLifetimes: [NativeSpaceWindow: UUID]?
    private let dispatchSession = UUID()
    private var preparedDispatch: UUID?
    private var preparedBackendHome: (scope: StageGroupScope, nativeID: UInt64)?
    private var preparedActivation: UUID?
    private var selectionContinuation: StageSelectionContinuation?
    /// Worker registration is a retained original AX binding, not a physical
    /// visibility proof. A new selection still reads the complete Host sample;
    /// unchanged originals do not need to be registered again on every click.
    private struct VisibleRegistration: Equatable {
        let group, member: UUID
        let scope: StageGroupScope
        let nativeID: UInt64
        let state: StageWindowState
        init(_ command: StageWindowCommand, state: StageWindowState) {
            group = command.group; member = command.member; scope = command.scope
            nativeID = command.nativeID ?? 0; self.state = state
        }
    }
    private var visibleRegistrations = [NativeSpaceWindow: VisibleRegistration]()
    var intentIsCurrent: @MainActor () -> Bool = { false }
    fileprivate var newerSelectionWaiting: @MainActor () -> Bool = { false }
    fileprivate var selectionInputChanged: @MainActor () -> Bool = { false }
    var canAttemptRelease: Bool { !closed && witness.permits(owner, restoring: true) }
    public var qualifiedHiddenState: StageWindowState.Visibility? {
        guard !closed, !frozen, witness.permits(owner, restoring: false) else { return nil }
        return owner.backend == .spaces ? .stageSpace : .parked
    }
    /// The transport's local owner/terminal state, not a new worker health read.
    package var hasActiveSpacesChannel: Bool {
        owner.backend == .spaces && !closed && !frozen && !recovering && !backendFailed &&
            transport.ownsActiveChannel(owner)
    }
    package init(owner: StageEngineOwner, witness: any StageEngineWindowWitness, transport: any StageEngineTransport,
                 cohort: StageR4CohortAdmission? = nil, cohortReceiver: (@MainActor (NativeSpaceWindow) -> Bool)? = nil) {
        self.owner = owner; self.witness = witness; self.transport = transport
        self.measurementCohort = cohort; self.cohortReceiver = cohortReceiver
    }

    public func read(_ scope: StageGroupScope) async throws -> StageWindowSample {
        try await read(scope, within: nil)
    }

    /// A superseded idle reader still drains its already-admitted metadata
    /// producer, but starts no further proof. The foreground choice reads anew.
    package func read(_ scope: StageGroupScope, current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        guard !Task.isCancelled, !closed, !frozen, current() else { throw StageSwitchError.interrupted }
        return try await withMetadataReadScope(purpose: .witness) { metadata in
            guard !Task.isCancelled, !self.closed, !self.frozen, current() else { throw StageSwitchError.interrupted }
            return try await self.read(scope, within: metadata, current: current)
        }
    }

    public func automaticLayout(for windows: [NativeSpaceWindow], in scope: StageGroupScope,
                                currentWorkArea: SurfaceRect) throws -> StageGroupLayoutContext? {
        guard !closed, !frozen, owner.backend == .spaces, witness.permits(owner, restoring: false) else {
            throw StageSwitchError.interrupted
        }
        return try witness.automaticLayout(for: windows, in: scope, currentWorkArea: currentWorkArea)
    }

    /// The held card's first, read-only preparation may replace one narrowly
    /// qualified incomplete opening directory. This predicate can only refuse
    /// that extra read; the sample still passes every ordinary session check.
    package func readPreparingHeldSelection(_ scope: StageGroupScope,
                                             current: @escaping @MainActor () -> Bool) async throws -> StageWindowSample {
        try await read(scope, within: nil, heldPreparationCurrent: {
            !self.closed && !self.frozen && !self.recovering && self.owner.backend == .spaces && current()
        })
    }

    func read(_ scope: StageGroupScope, within metadata: StageMetadataReadScope?,
              heldPreparationCurrent: (@MainActor () -> Bool)? = nil,
              coordinatedOpening: (baseline: StageWindowSample, current: @MainActor () -> Bool)? = nil,
              current: (@MainActor () -> Bool)? = nil) async throws -> StageWindowSample {
        preparedDispatch = nil
        preparedActivation = nil
        defer { preparedDispatch = nil; preparedActivation = nil }
        guard !closed else { throw StageSwitchError.unavailable }
        let sample: StageWindowSample
        if let current {
            guard heldPreparationCurrent == nil, coordinatedOpening == nil else { throw StageSwitchError.interrupted }
            sample = try await witness.read(scope, owner: owner, within: metadata, current: current)
        } else if let coordinatedOpening {
            guard heldPreparationCurrent == nil, let metadata else { throw StageSwitchError.interrupted }
            sample = try await witness.readPreparingCoordinatedDispatch(scope, owner: owner,
                baseline: coordinatedOpening.baseline, within: metadata, current: coordinatedOpening.current)
        } else if let heldPreparationCurrent {
            guard metadata == nil else { throw StageSwitchError.interrupted }
            sample = try await witness.readPreparingHeldSelection(scope, owner: owner, current: heldPreparationCurrent)
        } else { sample = try await witness.read(scope, owner: owner, within: metadata) }
        guard current?() != false else { throw StageSwitchError.interrupted }
        let area = sample.workArea
        guard sample.scope == scope, sample.generation == owner.generation, (sample.nativeID ?? 0) > 0, area.width > 0, area.height > 0,
              [area.x,area.y,area.width,area.height].allSatisfy(\.isFinite),
              sample.windows.allSatisfy({ id,state in
                  let f = state.frame
                  return id == state.window && id.pid > 1 && id.birth > 0 && id.number > 0 && f.width > 0 && f.height > 0 &&
                      [f.x,f.y,f.width,f.height].allSatisfy(\.isFinite) &&
                      (owner.backend == .spaces
                        ? (state.visibility == .stageSpace ? (state.hiddenSpaceID ?? 0) > 0 && state.hiddenSpaceID != sample.nativeID : state.hiddenSpaceID == nil)
                        : state.visibility != .stageSpace && state.hiddenSpaceID == nil)
              }) else { throw StageSwitchError.incomplete }
        // Fresh inventory can grow while this owner is observing. Its existing write lease cannot.
        if enrolledLifetimes == nil, !frozen, witness.permits(owner, restoring: false) {
            enrolledLifetimes = sample.windows.mapValues(\.lifetime)
        }
        // Departure, manual placement, minimization and a different home cannot
        // lend the previous registration to a new state. This is only cache
        // invalidation; the fresh sample remains the source of physical facts.
        visibleRegistrations = visibleRegistrations.filter { key, registration in
            registration.scope == sample.scope && registration.nativeID == sample.nativeID &&
                sample.windows[key] == registration.state
        }
        return sample
    }

    /// A lexical wrapper is insufficient after an await: cancellation or the
    /// owning feed can already have withdrawn its exact reservation.
    package func hasMetadataReadScope(_ metadata: StageMetadataReadScope) -> Bool {
        !closed && !frozen && witness.hasMetadataReadScope(metadata, owner: owner)
    }

    func minimizationObservationIsCurrent(_ intent: StageWindowMinimization) -> Bool {
        !closed && !frozen && !recovering && !Task.isCancelled &&
            (minimizationIsCurrent(intent) || minimizationCandidateIsCurrent(intent))
    }

    func readMinimizationTransition(_ scope: StageGroupScope, intent: StageWindowMinimization,
                                    baseline: StageWindowSample, within metadata: StageMetadataReadScope?) async throws -> StageWindowSample {
        guard owner.backend == .spaces, minimizationObservationIsCurrent(intent),
              metadata.map(hasMetadataReadScope) != false else { throw StageSwitchError.interrupted }
        let sample = try await witness.readMinimizationTransition(scope, owner: owner, intent: intent,
            baseline: baseline, within: metadata)
        guard minimizationObservationIsCurrent(intent), metadata.map(hasMetadataReadScope) != false,
              sample.generation == owner.generation, sample.scope == scope,
              sample.nativeID == baseline.nativeID, sample.sequence > baseline.sequence,
              sample.windows.keys == baseline.windows.keys,
              sample.windows.allSatisfy({ id, state in
                  id == state.window && state.lifetime == baseline.windows[id]?.lifetime &&
                      state.frame.width > 0 && state.frame.height > 0 &&
                      [state.frame.x, state.frame.y, state.frame.width, state.frame.height].allSatisfy(\.isFinite)
              }) else { throw StageSwitchError.interrupted }
        return sample
    }

    /// Called only after both complete observations, health, and the equivalent
    /// durable layout update. It performs no native window operation.
    func commitMinimizationTransition(_ intent: StageWindowMinimization, observed: StageWindowSample) throws {
        guard minimizationObservationIsCurrent(intent) else { throw StageSwitchError.interrupted }
        try witness.commitMinimizationTransition(intent, owner: owner, observed: observed)
        guard minimizationObservationIsCurrent(intent),
              minimizationIsCurrent(intent) || confirmMinimizationTransition(intent),
              minimizationIsCurrent(intent) else { throw StageSwitchError.interrupted }
    }

    /// Used for one primitive only. The current witness's own reads explicitly
    /// reuse the token; unrelated observers remain ordinary queued readers.
    func withMetadataReadScope<T>(purpose: StageMetadataReadScope.Purpose,
                                  _ operation: @MainActor (StageMetadataReadScope?) async throws -> T) async throws -> T {
        let metadata = try await witness.beginMetadataReadScope(owner: owner, purpose: purpose)
        defer {
            if let metadata {
                StageEngineLifecycleTrace.record("metadata-wrapper-ended", ["scope": metadata.id.uuidString,
                    "purpose": metadata.purpose.rawValue, "generation": owner.generation.uuidString,
                    "cancelled": Task.isCancelled])
                witness.endMetadataReadScope(metadata)
            }
        }
        return try await withTaskCancellationHandler {
            try await operation(metadata)
        } onCancel: { [weak self] in
            if let metadata {
                Task { @MainActor in
                    guard let self else { return }
                    StageEngineLifecycleTrace.record("metadata-wrapper-cancelled", ["scope": metadata.id.uuidString,
                        "purpose": metadata.purpose.rawValue, "generation": self.owner.generation.uuidString])
                    self.witness.endMetadataReadScope(metadata)
                }
            }
        }
    }

    /// The FOCUS or PLACE writer has returned. The two post-write observations
    /// share only a completed directory boundary, never a physical window read.
    func withOrdinaryConfirmations(after prepared: PreparedSpacesDispatch, current: @escaping @MainActor () -> Bool,
                                   _ observe: @MainActor (StageMetadataReadScope?) async throws -> Void) async throws {
        let command = prepared.command
        let purpose: StageMetadataReadScope.Purpose
        switch command.action {
        case .focus: purpose = .focusConfirmation
        case .place: purpose = .placementConfirmation
        default: throw StageSwitchError.ownership
        }
        guard prepared.session == dispatchSession, prepared.owner == owner, owner.backend == .spaces,
              command.generation == owner.generation, !command.restoring,
              command.before.visibility == .visible else { throw StageSwitchError.ownership }
        try await withMetadataReadScope(purpose: purpose) { metadata in
            if let metadata {
                witness.armOrdinaryDirectoryBoundary(after: command, owner: owner, within: metadata) { [weak self] in
                    guard let self else { return false }
                    return !closed && !frozen && !recovering && !Task.isCancelled && !minimizationPending() &&
                        intentIsCurrent() && current() && mayManage(command.before)
                }
            }
            try await observe(metadata)
        }
    }

    public func mayManage(_ state: StageWindowState) -> Bool {
        enrolledLifetimes?[state.window] == state.lifetime && witness.mayManage(state) && cohortReceiver?(state.window) != false
    }

    public func prepareBackend(_ sample: StageWindowSample) async throws {
        preparedActivation = nil
        preparedBackendHome = nil
        guard let native = sample.nativeID, native > 0, qualifiedHiddenState != nil, intentIsCurrent() else { throw StageSwitchError.interrupted }
        do {
            try await transport.start(owner,nativeID:native)
            try await checkHealth()
        } catch { stopAfterBackendFailure(current: intentIsCurrent()); throw error }
        guard intentIsCurrent() else { throw newerSelectionWaiting() ? StageSwitchError.superseded : .interrupted }
        preparedBackendHome = (sample.scope, native)
    }

    /// Reorder health ahead of the only initial witness for an already-started
    /// owner. No cached physical sample or earlier health result is reused.
    package func prepareWarmSelection(_ scope: StageGroupScope,
        heldPreparationCurrent: (@MainActor () -> Bool)? = nil) async throws -> PreparedStageActivation? {
        preparedActivation = nil
        guard owner.backend == .spaces, !recovering, let home = preparedBackendHome,
              home.scope == scope else { return nil }
        func current() -> Bool {
            !Task.isCancelled && !closed && !frozen && !recovering &&
                !minimizationPending() && (heldPreparationCurrent?() ?? intentIsCurrent()) && qualifiedHiddenState == .stageSpace &&
                preparedBackendHome?.scope == home.scope && preparedBackendHome?.nativeID == home.nativeID
        }
        guard current() else { throw StageSwitchError.interrupted }
        try await checkHealth()
        guard current() else { throw StageSwitchError.interrupted }
        let sample: StageWindowSample
        if heldPreparationCurrent != nil {
            sample = try await readPreparingHeldSelection(scope, current: current)
        } else { sample = try await read(scope) }
        guard current(), sample.nativeID == home.nativeID else { throw StageSwitchError.interrupted }
        let token = UUID()
        preparedActivation = token
        return .init(sample: sample, session: dispatchSession, token: token, owner: owner,
                     heldPreparationCurrent: heldPreparationCurrent)
    }

    func validateWarmSelection(_ preparation: PreparedStageActivation, sample: StageWindowSample) throws {
        let observed = preparation.sample
        guard preparedActivation == preparation.token, preparation.session == dispatchSession, preparation.owner == owner,
              !Task.isCancelled, !closed, !frozen, !recovering, !minimizationPending(), intentIsCurrent(),
              preparation.heldPreparationCurrent?() != false,
              qualifiedHiddenState == .stageSpace, preparedBackendHome?.scope == sample.scope,
              preparedBackendHome?.nativeID == sample.nativeID,
              observed.scope == sample.scope, observed.generation == sample.generation,
              observed.sequence == sample.sequence, observed.nativeID == sample.nativeID,
              observed.workArea == sample.workArea, observed.windows == sample.windows,
              observed.focus == sample.focus, observed.foreignFocusScope == sample.foreignFocusScope,
              observed.frontToBack == sample.frontToBack else { throw StageSwitchError.interrupted }
    }

    func consumeWarmSelection(_ preparation: PreparedStageActivation, sample: StageWindowSample) throws {
        defer { preparedActivation = nil }
        try validateWarmSelection(preparation, sample: sample)
    }

    public func rememberVisible(_ command: StageWindowCommand) async throws {
        guard owner.backend == .spaces else { return }
        guard !closed, !frozen, !recovering, !Task.isCancelled, intentIsCurrent(), command.generation == owner.generation,
              command.before.visibility == .visible, command.before.hiddenSpaceID == nil,
              mayManage(command.before), let native = command.nativeID, native > 0,
              witness.permits(owner, restoring: false) else { throw StageSwitchError.ownership }
        let registration = VisibleRegistration(command, state: command.before)
        if visibleRegistrations[command.before.window] == registration { return }
        visibleRegistrations.removeValue(forKey: command.before.window)
        // One complete NP_READBACK binds the worker's original AX receiver and
        // verifies its identity, visible frame and home membership. Registration
        // changes no window; repeating that same read added a round trip per
        // member without strengthening the later write's own preflight/readback.
        let reply = try await transport.submit(2, owner: owner, command)
        guard !closed, !frozen, !recovering, !Task.isCancelled, intentIsCurrent(),
              mayManage(command.before), witness.permits(owner, restoring: false),
              reply.verifies(command.intent, 1 | 4 | 8 | 32), reply.flags & 2 == 0,
              reply.nativeID == native, reply.frame == command.before.frame
        else { throw StageSwitchError.incomplete }
        visibleRegistrations[command.before.window] = registration
    }

    public func checkRetirementSurface(_ sample: StageWindowSample, bottomOnly: Bool) async throws {
        guard let native = sample.nativeID, native > 0, sample.generation == owner.generation,
              qualifiedHiddenState != nil, intentIsCurrent() else { throw StageSwitchError.unavailable }
        // A hidden Space has no screen retirement region, wallpaper shield or input tap.
        if owner.backend == .spaces { return }
        try await transport.checkRetirementSurface(sample.scope, nativeID: native, bottomOnly: bottomOnly, owner: owner)
    }

    private func stopAfterBackendFailure(current: Bool) {
        if current && !Task.isCancelled && qualifiedHiddenState != nil { backendFailed = true }
        freeze()
    }

    private func requireHealthy(_ reply: StageEngineReply, intent: UUID) throws {
        if reply.intent == intent, reply.status == 2, reply.workAreaObstructed {
            // This generation must return its windows. A later unobstructed desktop
            // may use the reviewed backend after the old ownership has been released.
            freeze()
            throw StageSwitchError.workAreaObstructed
        }
        guard reply.verifies(intent, owner.backend == .spaces ? 64 : 64 | 16) else { throw StageSwitchError.unavailable }
    }

    public func checkHealth() async throws {
        let intent = UUID()
        guard qualifiedHiddenState != nil else { throw StageSwitchError.unavailable }
        do {
            let health = try await transport.health(owner,intent:intent)
            guard qualifiedHiddenState != nil else { throw StageSwitchError.unavailable }
            try requireHealthy(health, intent: intent)
        } catch { stopAfterBackendFailure(current: true); throw error }
    }

    public func apply(_ action: StageWindowAction, to before: StageWindowState, in scope: StageGroupScope, generation: UUID) async throws {
        // A Rust-backed write always needs the coordinator's durable intent and group/member.
        throw StageSwitchError.ownership
    }

    public func dispatch(_ c: StageWindowCommand) async throws {
        _ = try await dispatch(c, coordinatedPreflight: nil)
    }

    func beginSelectionContinuation(_ baseline: StageWindowSample) -> StageSelectionContinuation? {
        // A first click may start at the real Finder desktop. Keep that observed
        // endpoint through the ordinary focus writer instead of focusing early
        // or repeating every whole-group read. Unknown focus still falls back.
        let observedFocus: Bool
        if let focus = baseline.focus {
            observedFocus = baseline.windows[focus]?.visibility == .visible
        } else if case let .finderDesktop(pid, birth) = baseline.nativeFocusEndpoint {
            observedFocus = pid > 0 && birth > 0
        } else { observedFocus = false }
        guard selectionContinuation == nil, hasActiveSpacesChannel, !minimizationPending(), intentIsCurrent(),
              !Task.isCancelled, baseline.generation == owner.generation, baseline.foreignFocusScope == nil,
              observedFocus,
              preparedBackendHome?.scope == baseline.scope, preparedBackendHome?.nativeID == baseline.nativeID,
              baseline.windows.values.allSatisfy({ $0.visibility == .visible || $0.visibility == .stageSpace }) else { return nil }
        let value = StageSelectionContinuation(baseline: baseline, session: dispatchSession, owner: owner)
        guard witness.beginSelectionContinuation(value.token, baseline: baseline, owner: owner) else { return nil }
        selectionContinuation = value
        return value
    }

    func endSelectionContinuation(_ value: StageSelectionContinuation) {
        value.active = false
        witness.endSelectionContinuation(value.token)
        if selectionContinuation === value { selectionContinuation = nil }
    }

    private func ownsContinuation(_ value: StageSelectionContinuation, settling: Bool = false) -> Bool {
        selectionContinuation === value && value.active && value.session == dispatchSession && value.owner == owner &&
            hasActiveSpacesChannel && !Task.isCancelled && !minimizationPending() &&
            (settling || (intentIsCurrent() && value.input == WindowSelectionInput.counters()))
    }

    /// Visibility writes recheck every original before independently checking
    /// their lease, target slot and home. An adjacent FOCUS may use the sealed
    /// result, then confirms the original focused window at its
    /// writer. Unrelated slots retain the activation's full health boundaries.
    func prepareCoordinatedDispatch(_ c: StageWindowCommand, after baseline: StageWindowSample,
                                    within metadata: StageMetadataReadScope? = nil,
                                    openingCurrent: (@MainActor () -> Bool)? = nil,
                                    continuation: StageSelectionContinuation? = nil) async throws -> PreparedSpacesDispatch {
        preparedDispatch = nil
        guard owner.backend == .spaces, !c.restoring, c.generation == owner.generation,
              (c.nativeID ?? 0) > 0, baseline.scope == c.scope, baseline.generation == c.generation,
              baseline.nativeID == c.nativeID, (continuation?.windows ?? baseline.windows)[c.before.window] == c.before
        else { throw StageSwitchError.ownership }
        func permitted() -> Bool {
            !closed && !frozen && mayManage(c.before) && witness.permits(owner, restoring: false)
        }
        func requireCurrent() throws {
            guard permitted(), !Task.isCancelled else { throw StageSwitchError.interrupted }
            guard intentIsCurrent() else {
                throw newerSelectionWaiting() ? StageSwitchError.superseded : .interrupted
            }
        }
        try requireCurrent()
        if let continuation {
            guard ownsContinuation(continuation), openingCurrent?() == true,
                  baseline.sequence == continuation.baseline.sequence, baseline.windows == continuation.baseline.windows,
                  c.minimizationOrigin == nil, c.minimizationSibling == nil else { throw StageSwitchError.interrupted }
            // FOCUS performs its complete original-window preflight inside the
            // ordinary writer, after the durable pending entry. Preparing the
            // same read here only repeats it before that later, fresher proof.
            if c.action != .focus {
                _ = try await witness.observeSelectionPrimitive(c, token: continuation.token, owner: owner,
                    expected: c.before, focus: continuation.focus, settling: false)
            }
            try requireCurrent()
            guard ownsContinuation(continuation), openingCurrent?() == true else { throw StageSwitchError.interrupted }
            let token = UUID(); preparedDispatch = token
            return .init(sample: baseline, session: dispatchSession, token: token, owner: owner, command: c,
                metadata: metadata, requiresSelectionHealth: true,
                focusInput: c.action == .focus ? continuation.input : nil,
                visibilityInput: c.action == .hide || c.action == .show ? continuation.input : nil,
                continuation: continuation)
        }
        if c.action == .focus, metadata == nil, !recovering, !backendFailed, !minimizationPending(),
           c.before.visibility == .visible, c.before.hiddenSpaceID == nil,
           preparedBackendHome?.scope == c.scope, preparedBackendHome?.nativeID == c.nativeID,
           let focus = baseline.focus, baseline.foreignFocusScope == nil,
           baseline.windows[focus]?.visibility == .visible, baseline.windows[focus]?.hiddenSpaceID == nil,
           transport.ownsActiveChannel(owner), let openingCurrent, openingCurrent() {
            let input = try await withMetadataReadScope(purpose: .focusPreparation) { preparation -> [UInt32]? in
                guard let preparation, openingCurrent(), self.transport.ownsActiveChannel(self.owner) else { return nil }
                return self.witness.consumeFocusObservation(baseline, owner: self.owner, within: preparation) {
                    !self.closed && !self.frozen && !self.recovering && !Task.isCancelled &&
                        !self.minimizationPending() && self.intentIsCurrent() && permitted() && openingCurrent()
                }
            }
            if let input {
                try requireCurrent()
                guard input == WindowSelectionInput.counters(), transport.ownsActiveChannel(owner), openingCurrent(),
                      !recovering, !backendFailed, !minimizationPending() else { throw StageSwitchError.interrupted }
                let token = UUID()
                preparedDispatch = token
                return .init(sample: baseline, session: dispatchSession, token: token, owner: owner,
                    command: c, metadata: nil, requiresSelectionHealth: true, focusInput: input)
            }
        }
        let normalVisibility = (c.action == .hide && c.before.visibility == .visible && c.before.hiddenSpaceID == nil) ||
            (c.action == .show && c.before.visibility == .stageSpace && c.before.hiddenSpaceID != nil)
        let requiresSelectionHealth = normalVisibility && !recovering && !backendFailed && !minimizationPending() &&
            c.minimizationOrigin == nil && c.minimizationSibling == nil &&
            preparedBackendHome?.scope == c.scope && preparedBackendHome?.nativeID == c.nativeID &&
            metadata.map { hasMetadataReadScope($0) && $0.purpose == (c.action == .hide ? .hide : .show) } == true &&
            openingCurrent?() == true
        if requiresSelectionHealth, let metadata, let openingCurrent, transport.ownsActiveChannel(owner) {
            if let input = try await witness.revalidateVisibilityObservation(baseline, owner: owner,
                within: metadata, current: { [self] in
                    !Task.isCancelled && !closed && !frozen && !recovering && !backendFailed &&
                        !minimizationPending() && intentIsCurrent() &&
                        transport.ownsActiveChannel(owner) && openingCurrent()
                }) {
                try requireCurrent()
                guard input == WindowSelectionInput.counters(), hasMetadataReadScope(metadata),
                      transport.ownsActiveChannel(owner), !recovering, !backendFailed,
                      !minimizationPending(), openingCurrent() else { throw StageSwitchError.interrupted }
                let token = UUID()
                preparedDispatch = token
                return .init(sample: baseline, session: dispatchSession, token: token, owner: owner,
                    command: c, metadata: metadata, requiresSelectionHealth: true, visibilityInput: input)
            }
        }
        if !requiresSelectionHealth {
            do {
                let health = try await transport.submit(6, owner: owner, c)
                try requireHealthy(health, intent: c.intent)
            } catch { stopAfterBackendFailure(current: intentIsCurrent() && permitted()); throw error }
        }
        try requireCurrent()
        let fresh: StageWindowSample
        if let openingCurrent, let metadata, c.action == .hide || c.action == .show,
           !recovering, openingCurrent() {
            var openingActive = true
            defer { openingActive = false }
            fresh = try await read(c.scope, within: metadata, coordinatedOpening: (baseline, {
                openingActive && !Task.isCancelled && !self.closed && !self.frozen && !self.recovering &&
                    self.intentIsCurrent() && permitted() && openingCurrent()
            }))
        } else if c.action == .focus, metadata == nil, !recovering, let openingCurrent, openingCurrent() {
            // A preceding SHOW/HIDE has just sealed a complete Host observation.
            // Its completed closing directory can bound this new preflight's
            // physical pass. The read-only reservation still ends before FOCUS,
            // and the original HEALTH and fresh closing remain unchanged.
            fresh = try await withMetadataReadScope(purpose: .focusPreparation) { preparation in
                guard let preparation else { return try await read(c.scope) }
                var openingActive = true
                defer { openingActive = false }
                return try await read(c.scope, within: preparation, coordinatedOpening: (baseline, {
                    openingActive && !Task.isCancelled && !self.closed && !self.frozen && !self.recovering &&
                        self.intentIsCurrent() && permitted() && openingCurrent()
                }))
            }
        } else { fresh = try await read(c.scope, within: metadata) }
        try requireCurrent()
        guard fresh.sequence > baseline.sequence, fresh.scope == baseline.scope,
              fresh.generation == baseline.generation, fresh.nativeID == baseline.nativeID,
              fresh.windows == baseline.windows, fresh.focus == baseline.focus,
              fresh.foreignFocusScope == baseline.foreignFocusScope, fresh.workArea == baseline.workArea
        else { throw StageSwitchError.interrupted }
        let token = UUID()
        preparedDispatch = token
        return .init(sample: fresh, session: dispatchSession, token: token, owner: owner, command: c, metadata: metadata,
                     requiresSelectionHealth: requiresSelectionHealth)
    }

    @discardableResult
    func dispatch(_ c: StageWindowCommand, prepared: PreparedSpacesDispatch) async throws -> StageWindowSample? {
        guard prepared.continuation == nil else { throw StageSwitchError.ownership }
        return try await dispatchPrepared(c, prepared: prepared)?.fullObservation?.sample
    }

    func dispatchPrimitive(_ c: StageWindowCommand, prepared: PreparedSpacesDispatch) async throws -> StagePrimitiveReceipt {
        guard prepared.continuation != nil,
              let result = try await dispatchPrepared(c, prepared: prepared), case .primitive(let receipt) = result else {
            throw StageSwitchError.incomplete
        }
        return receipt
    }

    private func dispatchPrepared(_ c: StageWindowCommand, prepared: PreparedSpacesDispatch) async throws -> StageEngineDispatchResult? {
        let pending = preparedDispatch
        preparedDispatch = nil
        guard pending == prepared.token, prepared.session == dispatchSession,
              prepared.owner == owner, prepared.command == c,
              owner.backend == .spaces, !c.restoring else { throw StageSwitchError.ownership }
        return try await dispatch(c, coordinatedPreflight: prepared.sample, healthAlreadyObserved: true,
            within: prepared.metadata, focusInput: prepared.focusInput,
            visibilityInput: prepared.visibilityInput, continuation: prepared.continuation)
    }

    /// The coordinator has just read the complete baseline before recording this
    /// primitive. Only normal Spaces operations can reuse it; the fresh read after
    /// worker health must still match before any window writer is entered.
    @discardableResult
    func dispatch(_ c: StageWindowCommand, coordinatedPreflight: StageWindowSample?) async throws -> StageWindowSample? {
        preparedDispatch = nil
        if owner.backend == .spaces, c.action == .hide || c.action == .show {
            return try await withMetadataReadScope(purpose: c.restoring ? .restoreShow : (c.action == .hide ? .hide : .show)) { metadata in
                try await self.dispatch(c, coordinatedPreflight: coordinatedPreflight, healthAlreadyObserved: false, within: metadata)?.fullObservation?.sample
            }
        }
        return try await dispatch(c, coordinatedPreflight: coordinatedPreflight, healthAlreadyObserved: false, within: nil)?.fullObservation?.sample
    }

    /// The exact original minimize retirement may restore the pre-animation
    /// usable area. Its first complete post-HIDE observation belongs to the same
    /// two-sample proof that the coordinator must persist before promotion.
    func dispatchMinimizationRetirement(_ c: StageWindowCommand, baseline: StageWindowSample,
        intent: StageWindowMinimization, within metadata: StageMetadataReadScope) async throws -> StageDispatchObservation {
        guard owner.backend == .spaces, c.action == .hide, !c.restoring,
              c.before.visibility == .minimized, c.before.window == intent.window,
              c.before.lifetime == intent.lifetime, baseline.windows[intent.window] == c.before,
              metadata.purpose == .hide, hasMetadataReadScope(metadata), minimizationIsCurrent(intent)
        else { throw StageSwitchError.ownership }
        guard let sample = try await dispatch(c, coordinatedPreflight: nil, healthAlreadyObserved: false,
            within: metadata, retirement: (intent, baseline)) else { throw StageSwitchError.incomplete }
        guard let observation = sample.fullObservation else { throw StageSwitchError.incomplete }
        return observation
    }

    private func dispatch(_ c: StageWindowCommand, coordinatedPreflight: StageWindowSample?,
                          healthAlreadyObserved: Bool, within metadata: StageMetadataReadScope?,
                          retirement: (intent: StageWindowMinimization, baseline: StageWindowSample)? = nil,
                          focusInput: [UInt32]? = nil, visibilityInput: [UInt32]? = nil,
                          continuation: StageSelectionContinuation? = nil) async throws -> StageEngineDispatchResult? {
        if coordinatedPreflight != nil {
            guard owner.backend == .spaces, !c.restoring else { throw StageSwitchError.ownership }
        }
        if focusInput != nil {
            // A continuation has already retained its observed opening focus,
            // including a verified Finder desktop. Its ownership and the real
            // endpoint are checked again before the ordinary writer can act.
            guard c.action == .focus, !recovering, !c.restoring, metadata == nil,
                  coordinatedPreflight?.focus != nil || continuation != nil,
                  coordinatedPreflight?.foreignFocusScope == nil
            else { throw StageSwitchError.ownership }
        }
        if visibilityInput != nil {
            guard focusInput == nil, !recovering, !c.restoring, c.minimizationOrigin == nil, c.minimizationSibling == nil,
                  let metadata, hasMetadataReadScope(metadata),
                  (c.action == .hide && c.before.visibility == .visible && metadata.purpose == .hide) ||
                    (c.action == .show && c.before.visibility == .stageSpace && metadata.purpose == .show)
            else { throw StageSwitchError.ownership }
        }
        func observationInputCurrent() -> Bool {
            (focusInput ?? visibilityInput).map {
                $0 == WindowSelectionInput.counters() && transport.ownsActiveChannel(owner)
            } ?? true
        }
        func eligible(settling: Bool = false, completedPlacement: Bool = false) -> Bool {
            if let continuation, !ownsContinuation(continuation, settling: settling) { return false }
            if let origin = c.minimizationOrigin {
                guard let retirement, origin.notice == retirement.intent, let metadata, hasMetadataReadScope(metadata),
                      minimizationIsCurrent(origin.notice), minimizationInputCounters(origin.notice) == origin.inputCounters,
                      !newerSelectionWaiting() else { return false }
            }
            if let sibling = c.minimizationSibling {
                guard let retirement, let metadata, hasMetadataReadScope(metadata),
                      minimizationIsCurrent(retirement.intent), mayManage(sibling.state),
                      !newerSelectionWaiting() else { return false }
            }
            // A submitted visibility command or proven completed placement
            // retains its real result when the user begins using the target.
            // This grants no next write and never applies to minimize or recovery.
            let currentIntent = intentIsCurrent()
            let placementSettlement: Bool
            if case .place = c.action {
                placementSettlement = completedPlacement && continuation != nil && c.before.visibility == .visible
            } else { placementSettlement = false }
            let inputSettlement = settling && !currentIntent && owner.backend == .spaces && !recovering && !c.restoring &&
                c.minimizationOrigin == nil && c.minimizationSibling == nil && !minimizationPending() &&
                ((c.action == .hide && c.before.visibility == .visible) ||
                 (c.action == .show && c.before.visibility == .stageSpace) || placementSettlement) && selectionInputChanged()
            let ownsIntent = currentIntent || (settling && newerSelectionWaiting()) || inputSettlement
            return !closed && (settling || observationInputCurrent()) && mayManage(c.before) &&
            (settling || c.restoring || !minimizationPending() ||
                (c.action == .hide && c.before.visibility == .minimized)) &&
            (c.restoring ? c.action == .show && (recovering || (!frozen && ownsIntent)) : !frozen && ownsIntent) && witness.permits(owner,restoring:c.restoring)
        }
        // Only use this check before entering a writer or asking a Guardian to prepare.
        // Once handed off, even a superseding click must settle the actual command.
        func requireUnsentIntent() throws {
            if eligible() { return }
            if !c.restoring, !Task.isCancelled, !recovering, owner.backend == .spaces,
               selectionInputChanged(), !newerSelectionWaiting(), eligible(settling: true) {
                throw InputInterruptedBeforeStageWrite(owner: owner, command: c)
            }
            guard !c.restoring, !Task.isCancelled, newerSelectionWaiting(), eligible(settling: true)
            else { throw StageSwitchError.interrupted }
            throw SupersededBeforeStageWrite(owner: owner, command: c)
        }
        guard (c.nativeID ?? 0) > 0, c.generation == owner.generation else { throw StageSwitchError.interrupted }
        try requireUnsentIntent()
        if c.restoring {
            guard c.action == .show, c.restoreFrame != nil, c.before.visibility == (owner.backend == .spaces ? .stageSpace : .parked)
            else { throw StageSwitchError.ownership }
        }
        let pre: StageWindowSample
        if let coordinatedPreflight { pre = coordinatedPreflight }
        else { pre = try await read(c.scope, within: metadata) }
        guard pre.scope == c.scope, pre.generation == c.generation, pre.nativeID == c.nativeID,
              (continuation?.windows ?? pre.windows)[c.before.window] == c.before else { throw StageSwitchError.interrupted }
        func primitiveResult(_ after: StageWindowState, focus: NativeSpaceWindow?,
                             completedOrdinary: StageWindowPhysicalObservation? = nil) async throws -> StageEngineDispatchResult {
            // Only a returned real PLACE proof may seal its after-image after
            // new input. This never admits another layout setter or member.
            let completedPlacement: Bool
            if case .place = c.action { completedPlacement = completedOrdinary != nil }
            else { completedPlacement = false }
            guard let continuation, eligible(settling: true, completedPlacement: completedPlacement) else {
                throw StageSwitchError.interrupted
            }
            let actual: StageWindowPhysicalObservation
            if let completedOrdinary {
                switch c.action {
                case .focus, .place: actual = completedOrdinary
                default: throw StageSwitchError.ownership
                }
            } else {
                actual = try await witness.observeSelectionPrimitive(c, token: continuation.token, owner: owner,
                    expected: after, focus: focus, settling: true)
            }
            guard eligible(settling: true, completedPlacement: completedPlacement) else { throw StageSwitchError.interrupted }
            let observed = StageWindowState(window: after.window, lifetime: after.lifetime, frame: actual.frame,
                visibility: after.visibility, hiddenSpaceID: after.hiddenSpaceID)
            let receipt = StagePrimitiveReceipt(command: c, after: observed, focus: actual.focus)
            continuation.record(receipt)
            return .primitive(receipt)
        }
        let adoptingMinimized = owner.backend == .spaces && c.action == .hide && c.before.visibility == .minimized && !c.restoring
        func checkHandoff(_ sample: StageWindowSample) throws {
            guard adoptingMinimized else { return }
            let held = c.minimizationOrigin?.heldPeer
            let peers = sample.windows.values.filter {
                $0.window != c.before.window && $0.window.pid == c.before.window.pid && $0.window.birth == c.before.window.birth
            }
            let peerMatches = held.map { peers.count == 1 && peers.first == $0.state } ?? peers.isEmpty
            let measured = c.minimizationOrigin != nil && peerMatches && sample.hasMinimizedFocuslessOwner(c.before.window) &&
                sample.nativeID.map { observesEnrolledMinimizedOwner(c.before, home: $0, held: held) } == true
            try sample.requireMinimizationHandoff(for: c.before.window, originalOwnerMeasured: measured)
        }
        try checkHandoff(pre)
        if let origin = c.minimizationOrigin {
            guard adoptingMinimized, let retirement, origin.notice == retirement.intent, origin.notice.window == c.before.window,
                  origin.notice.lifetime == c.before.lifetime, origin.notice.expectedSibling == nil, c.minimizationSibling == nil,
                  origin.inputCounters.count == 5, minimizationInputCounters(origin.notice) == origin.inputCounters,
                  pre.hasMinimizedFocuslessOwner(c.before.window) else { throw StageSwitchError.ownership }
        }
        if let sibling = c.minimizationSibling {
            let state = sibling.state
            guard adoptingMinimized, let retirement, state.visibility == .visible, state.hiddenSpaceID == nil,
                  state.window != c.before.window, state.window.pid == c.before.window.pid, state.window.birth == c.before.window.birth,
                  sibling.member != c.member, sibling.group != c.group, retirement.intent.window == c.before.window,
                  retirement.baseline.focus == state.window, retirement.baseline.windows[state.window] == state,
                  pre.focus == state.window, pre.foreignFocusScope == nil, pre.windows[state.window] == state
            else { throw StageSwitchError.ownership }
        }
        try requireUnsentIntent()
        var lastReadSequence = pre.sequence
        // Restoration can survive a revoked event tap/failed probe; the old worker must still explicitly
        // attest its retained ownership via RESTORE. No new hide/show/place follows a lost health result.
        if !c.restoring && !healthAlreadyObserved {
            do {
                let health = try await transport.submit(6,owner:owner,c)
                try requireHealthy(health, intent: c.intent)
            } catch { stopAfterBackendFailure(current: eligible()); throw error }
            try requireUnsentIntent()
            // Recheck the home, roster and original focus after the worker health observation.
            let checked = try await read(c.scope, within: metadata)
            guard checked.sequence > pre.sequence, checked.generation == pre.generation,
                  checked.nativeID == pre.nativeID, checked.windows == pre.windows, checked.focus == pre.focus,
                  checked.foreignFocusScope == pre.foreignFocusScope, checked.workArea == pre.workArea
            else { throw StageSwitchError.interrupted }
            if adoptingMinimized {
                try checkHandoff(checked)
                guard checked.focuslessApplication == pre.focuslessApplication,
                      checked.nativeFocusEndpoint == pre.nativeFocusEndpoint else { throw StageSwitchError.interrupted }
            }
            try requireUnsentIntent()
            lastReadSequence = checked.sequence
        }
        if let measurementCohort {
            guard c.scope == measurementCohort.request.scope && cohortReceiver?(c.before.window) == true else { throw StageSwitchError.ownership }
        }
        witness.willWrite(c)
        // HIDE removes the worker's visible binding; SHOW can replace its retained
        // AX object after the real return. PLACE changes the registered geometry.
        // Clear before suspension so an unfinished operation never leaves a hit.
        if c.action != .focus { visibleRegistrations.removeValue(forKey: c.before.window) }
        switch c.action {
        case .place, .focus:
            let coordinatedReadback: Bool
            if case .place = c.action { coordinatedReadback = coordinatedPreflight != nil && !recovering && !c.restoring }
            else { coordinatedReadback = false }
            do {
                let valid: @MainActor () -> Bool = { [weak self] in
                    guard let self else { return false }
                    return !self.frozen && !self.closed && !self.minimizationPending() && observationInputCurrent() &&
                        self.mayManage(c.before) && self.intentIsCurrent() && self.witness.permits(self.owner,restoring:false) &&
                        continuation.map { self.ownsContinuation($0) } != false
                }
                if let continuation {
                    let actual = try await witness.ordinarySelectionPrimitive(c, token: continuation.token, owner: owner,
                        expectedFocus: continuation.focus, valid: valid)
                    var after = c.before
                    if case .place = c.action { after.frame = actual.frame }
                    return try await primitiveResult(after, focus: c.action == .focus ? c.before.window : continuation.focus,
                        completedOrdinary: actual)
                } else {
                    try await witness.ordinary(c, coordinatedReadback: coordinatedReadback,
                        expectedFocus: focusInput == nil ? nil : pre.focus, valid: valid)
                }
            } catch let unwritten as UnsubmittedStageOrdinaryCommand {
                guard unwritten.owner == owner, unwritten.command == c else { throw StageSwitchError.ownership }
                guard owner.backend == .spaces, !recovering, !c.restoring else { throw StageSwitchError.interrupted }
                // Reuse the original before-writer handoff. It still requires
                // a live queued intent; an unrelated revocation remains a refusal.
                try requireUnsentIntent()
                throw StageSwitchError.interrupted
            }
        case .hide, .show:
            let hiding = c.action == .hide
            if hiding {
                guard c.before.visibility == .visible || (owner.backend == .spaces && c.before.visibility == .minimized)
                else { throw StageSwitchError.ownership }
            } else {
                guard c.restoreFrame != nil, c.before.visibility == (owner.backend == .spaces ? .stageSpace : .parked) else {
                    throw StageSwitchError.ownership
                }
            }
            let sent: StageEngineReply
            if hiding && owner.backend == .spaces {
                // Space ownership and return membership are recorded by the engine before the
                // bridged move. No Corner guardian or screen surface participates in this path.
                try await transport.prepareHide(c, owner: owner)
                try requireUnsentIntent()
                sent = try await transport.submit(3, owner: owner, c)
            } else if hiding {
                try await transport.prepareHide(c,owner:owner)
                var yieldedFocus: NativeSpaceWindow?
                var submitting = false
                do {
                    let after = try await read(c.scope, within: metadata)
                    guard after.scope == pre.scope, after.nativeID == pre.nativeID, after.generation == pre.generation,
                          after.sequence > lastReadSequence, after.windows == pre.windows, after.workArea == pre.workArea
                    else { throw StageSwitchError.interrupted }
                    if let focus = after.focus, focus != pre.focus, after.foreignFocusScope == nil,
                       after.windows[focus]?.visibility == .visible { yieldedFocus = focus }
                    guard eligible(), after.focus == pre.focus else { throw StageSwitchError.interrupted }
                    submitting = true
                    sent = try await transport.submit(3,owner:owner,c)
                } catch {
                    // Admission can be lost between the last read and Rust taking the ticket.
                    // Only the original engine fence plus the live Guardian can prove it unused.
                    let refused = error as? CornerHideAdmissionRefused
                    guard !submitting || refused != nil, c.restoreFrame == nil,
                          (try? await transport.withdrawUnsubmittedHide(c, owner: owner)) == true
                    else { throw refused?.cause ?? error }
                    if yieldedFocus != nil || !newerSelectionWaiting() { freeze() }
                    throw UnsubmittedCornerHide(owner: owner, command: c, yieldedFocus: yieldedFocus)
                }
            } else {
                sent = try await transport.submit(c.restoring ? 5 : 4,owner:owner,c)
            }
            guard eligible(settling: true), sent.verifies(c.intent,0),
                  (sent.minimizationHandoffEndpoint != nil) == (c.minimizationOrigin != nil) else { freeze(); throw StageSwitchError.incomplete }
            let mask: UInt32 = 4 | 8 | 32 | (hiding ? (owner.backend == .spaces ? 2 : 2 | 128 | 16) : 1)
            let normalHide = owner.backend == .spaces && hiding && !c.restoring &&
                c.before.visibility == .visible && c.before.hiddenSpaceID == nil && retirement == nil &&
                c.minimizationOrigin == nil && c.minimizationSibling == nil
            let normalShow = owner.backend == .spaces && !hiding && !c.restoring &&
                c.before.visibility == .stageSpace && c.before.hiddenSpaceID.map({ $0 > 0 }) == true && retirement == nil &&
                c.minimizationOrigin == nil && c.minimizationSibling == nil
            let terminalProof: StageEngineReply?
            if normalHide || normalShow, let frame = sent.frame, frame != SurfaceRect(width: 0, height: 0) {
                // The same ordinary visibility ticket already completed two
                // original AX/CG and membership views. The new complete Host
                // witness below still independently checks the actual result.
                let membership = hiding ? sent.nativeID > 0 && sent.nativeID != pre.nativeID : sent.nativeID == pre.nativeID
                guard sent.verifies(c.intent, mask | (hiding ? 128 : 0)), sent.flags & (hiding ? 1 : 2) == 0,
                      membership, [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite),
                      frame.width > 0, frame.height > 0, !hiding || frame == c.before.frame
                else { freeze(); throw StageSwitchError.incomplete }
                terminalProof = sent
            } else { terminalProof = nil }
            let readback: StageEngineReply
            if let terminalProof, coordinatedPreflight != nil, !recovering, !minimizationPending(),
               intentIsCurrent(), !newerSelectionWaiting(), !Task.isCancelled,
               metadata.map({ $0.purpose == (hiding ? .hide : .show) && hasMetadataReadScope($0) }) == true {
                readback = terminalProof
            } else {
                // Legacy zero/no-frame replies and specialized return/minimize
                // paths still require their original worker READBACK.
                readback = try await transport.submit(2,owner:owner,c)
            }
            let membershipMatches = hiding && owner.backend == .spaces
                ? readback.nativeID > 0 && readback.nativeID != pre.nativeID
                : readback.nativeID == pre.nativeID
            guard eligible(settling: true), readback.verifies(c.intent,mask), readback.flags & (hiding ? 1 : 2) == 0,
                  membershipMatches
            else { freeze(); throw StageSwitchError.incomplete }
            witness.expectVisibility(c,nativeID:readback.nativeID,frame:readback.frame)
            if let continuation {
                guard let frame = readback.frame,
                      [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite), frame.width > 0, frame.height > 0,
                      hiding ? frame == c.before.frame : c.restoreFrame.map({ abs($0.x-frame.x) <= 1 && abs($0.y-frame.y) <= 1 &&
                          abs($0.width-frame.width) <= 1 && abs($0.height-frame.height) <= 1 }) == true
                else { freeze(); throw StageSwitchError.incomplete }
                let after = StageWindowState(window: c.before.window, lifetime: c.before.lifetime, frame: frame,
                    visibility: hiding ? .stageSpace : .visible, hiddenSpaceID: hiding ? readback.nativeID : nil)
                let result = try await primitiveResult(after, focus: continuation.focus)
                if !hiding, case .primitive(let receipt) = result { visibleRegistrations[c.before.window] = .init(c, state: receipt.after) }
                return result
            }
            let independentlyRead: StageWindowSample
            if let retirement {
                func readPost() async throws -> StageWindowSample {
                    try await readMinimizationTransition(c.scope, intent: retirement.intent,
                        baseline: retirement.baseline, within: metadata)
                }
                func confirmedContext() -> Bool {
                    guard let metadata else { return false }
                    return eligible(settling: true) && hasMetadataReadScope(metadata) &&
                        minimizationIsCurrent(retirement.intent)
                }
                func confirmedPost() async throws -> StageWindowSample {
                    do { return try await readPost() }
                    catch let pending as StageMinimizationClassificationPending {
                        // Only the successful original HIDE/READBACK above may
                        // replace this specific rejected first classification.
                        // No retry for identity, frame, membership, permission,
                        // topology, another window or a generic incomplete read.
                        guard c.before.visibility == .minimized, pending.owner == owner,
                              pending.intent == retirement.intent, pending.metadata == metadata,
                              pending.baselineSequence == retirement.baseline.sequence,
                              pending.window == c.before.window, pending.lifetime == c.before.lifetime,
                              pending.membership == readback.nativeID, pending.frame == readback.frame,
                              pending.frame == c.before.frame,
                              let deadline = sent.minimizationObservationDeadline, deadline.isFinite,
                              minimizationObservationUptime() < deadline else { throw StageSwitchError.incomplete }
                        guard confirmedContext() else { throw StageSwitchError.interrupted }
                        StageEngineLifecycleTrace.record("minimization-classification-reread", [
                            "window": pending.window.number, "intent": c.intent.uuidString,
                            "metadata": pending.metadata.id.uuidString, "deadline": deadline])
                        let sample: StageWindowSample
                        do { sample = try await readPost() }
                        catch is StageMinimizationClassificationPending { throw StageSwitchError.incomplete }
                        guard confirmedContext(), minimizationObservationUptime() < deadline else {
                            throw StageSwitchError.interrupted
                        }
                        return sample
                    }
                }
                independentlyRead = try await confirmedPost()
            } else { independentlyRead = try await read(c.scope, within: metadata) }
            guard eligible(settling: true), independentlyRead.generation == pre.generation, independentlyRead.nativeID == pre.nativeID,
                  independentlyRead.sequence > lastReadSequence, let result = independentlyRead.windows[c.before.window],
                  result.lifetime == c.before.lifetime, let measured = readback.frame,
                  [measured.x,measured.y,measured.width,measured.height].allSatisfy(\.isFinite),
                  abs(measured.x-result.frame.x) <= 1, abs(measured.y-result.frame.y) <= 1,
                  abs(measured.width-result.frame.width) <= 1, abs(measured.height-result.frame.height) <= 1,
                  (hiding && owner.backend == .spaces
                    ? result.visibility == .stageSpace && result.hiddenSpaceID == readback.nativeID
                    : result.hiddenSpaceID == nil) else {
                freeze(); throw StageSwitchError.incomplete
            }
            if !hiding, owner.backend == .spaces, !c.restoring,
               result.visibility == .visible, result.hiddenSpaceID == nil {
                // SHOW has already re-enrolled the worker's original binding,
                // passed its target proof and a new complete Host witness.
                // Reuse that registration on the next selection. The coordinator
                // still verifies the whole group before sealing this step.
                visibleRegistrations[c.before.window] = .init(c, state: result)
            }
            // This is the same full Host witness that just checked Rust's
            // target proof, not a cached receipt. The coordinator validates its
            // entire baseline; the final window state still needs two independent
            // Host observations before committing the selection.
            if (coordinatedPreflight != nil || retirement != nil), owner.backend == .spaces, !c.restoring {
                var handoff: StageMinimizationHandoff?
                if let endpoint = sent.minimizationHandoffEndpoint {
                    guard let retirement, let deadline = sent.minimizationObservationDeadline,
                          c.action == .hide, c.before.visibility == .minimized else { throw StageSwitchError.incomplete }
                    let proof = StageMinimizationHandoff(endpoint: endpoint, deadline: deadline)
                    guard proof.confirms(source: c.before.window, before: retirement.baseline,
                                         after: independentlyRead, now: minimizationObservationUptime())
                    else { throw StageSwitchError.incomplete }
                    handoff = proof
                }
                return .observation(.init(sample: independentlyRead, handoff: handoff))
            }
        }
        return nil
    }
    func returnMeasured(_ proof: MeasuredCornerHide, intent: UUID, baseline: StageWindowSample) async throws {
        let c = proof.command
        func permitted() -> Bool {
            owner == proof.owner && c.generation == owner.generation && !closed && !frozen && intentIsCurrent() &&
                !Task.isCancelled && c.action == .hide && !c.restoring && mayManage(c.before) && witness.permits(owner, restoring: false)
        }
        guard permitted(), baseline.windows[c.before.window] == c.before, baseline.focus != nil,
              baseline.focus != c.before.window, baseline.generation == owner.generation, baseline.nativeID == c.nativeID,
              baseline.scope == c.scope else { throw StageSwitchError.interrupted }
        var sequence = baseline.sequence
        func verify(_ sample: StageWindowSample, windows: [NativeSpaceWindow: StageWindowState]) throws {
            guard permitted(), sample.scope == baseline.scope, sample.nativeID == baseline.nativeID,
                  sample.generation == baseline.generation, sample.workArea == baseline.workArea, sample.sequence > sequence,
                  sample.focus == baseline.focus, sample.foreignFocusScope == baseline.foreignFocusScope,
                  sample.windows == windows else { throw StageSwitchError.interrupted }
            sequence = sample.sequence
        }
        let others = baseline.windows.filter { $0.key != c.before.window }
        for _ in 0..<2 {
            try verify(try await witness.readBystanders(of: c, measured: proof.landing, owner: owner), windows: others)
        }
        let result = try await transport.returnMeasured(proof, intent: intent, valid: permitted)
        guard result.verifies(intent, 1 | 4 | 8 | 32), result.flags == (1 | 4 | 8 | 32),
              result.nativeID == c.nativeID, result.frame == c.before.frame else { throw StageSwitchError.incomplete }
        for _ in 0..<2 { try verify(try await read(c.scope), windows: baseline.windows) }
        try await transport.confirmMeasuredReturn(proof, intent: intent)
    }

    public func didVerify(_ command: StageWindowCommand, after: StageWindowState) async throws {
        guard command.generation == owner.generation, command.before.window == after.window,
              command.before.lifetime == after.lifetime else { throw StageSwitchError.ownership }
        try await transport.verified(command,after:after,owner:owner)
    }
    public func readsFinalRelease(_ command: StageWindowCommand) async -> Bool {
        guard recovering, !closed, command.generation == owner.generation,
              command.restoring, command.action == .show, command.before.visibility == (owner.backend == .spaces ? .stageSpace : .parked),
              command.restoreFrame != nil, witness.permits(owner, restoring: true) else { return false }
        return await transport.readsFinalRelease(command, owner: owner)
    }
    func beginRelease(source: String = #function, file: StaticString = #fileID, line: UInt = #line) {
        StageEngineLifecycleTrace.record("session-begin-release", [
            "source": StageEngineLifecycleTrace.source(source, file, line), "generation": owner.generation.uuidString,
            "frozen": frozen, "closed": closed, "recovering": recovering, "cancelled": Task.isCancelled])
        preparedDispatch = nil; visibleRegistrations.removeAll()
        recovering = true; witness.cancelMetadataReadScopes(); witness.beginRelease()
    }
    func freeze(source: String = #function, file: StaticString = #fileID, line: UInt = #line) {
        StageEngineLifecycleTrace.record("session-freeze", [
            "source": StageEngineLifecycleTrace.source(source, file, line), "generation": owner.generation.uuidString,
            "frozen": frozen, "closed": closed, "recovering": recovering, "cancelled": Task.isCancelled])
        preparedDispatch = nil
        preparedActivation = nil
        preparedBackendHome = nil
        visibleRegistrations.removeAll()
        witness.cancelMetadataReadScopes()
        guard !frozen, !closed else { return }
        frozen = true; transport.revoke()
    }
    /// System surfaces may change the active desktop before the Host receives their
    /// notification. Return each engine-owned window to its retained home without
    /// switching the user's desktop, then independently verify that home twice.
    func returnToSystem(_ requirements: [StageWindowReturn], systemOverviewReturn: Bool = false) async throws {
        guard owner.backend == .spaces else { throw StageSwitchError.unavailable }
        StageEngineLifecycleTrace.record("system-return-started", ["generation": owner.generation.uuidString,
            "requirements": requirements.count, "closed": closed])
        freeze()
        if !closed {
            let returned = await transport.close(systemOverviewReturn: systemOverviewReturn)
            StageEngineLifecycleTrace.record("system-return-worker-closed", [
                "generation": owner.generation.uuidString, "confirmed": returned])
            guard returned else { throw StageSwitchError.recoveryRequired }
            closed = true
        }
        for window in requirements {
            for confirmation in 1...2 {
                let confirmed = await witness.confirmsSystemReturn(window)
                StageEngineLifecycleTrace.record("system-return-window-confirmed", [
                    "generation": owner.generation.uuidString, "pid": window.original.window.pid,
                    "birth": window.original.window.birth, "window": window.original.window.number,
                    "lifetime": window.original.lifetime.uuidString, "home": window.nativeID,
                    "originalVisibility": window.original.visibility.rawValue,
                    "confirmation": confirmation, "confirmed": confirmed])
                guard confirmed else { throw StageSwitchError.recoveryRequired }
            }
        }
        StageEngineLifecycleTrace.record("system-return-completed", [
            "generation": owner.generation.uuidString, "requirements": requirements.count])
    }

    func close() async throws {
        guard !closed else { return }
        freeze()
        // Rust serializes this transfer with running tickets, retained owners, unresolved writes and lost health.
        guard await transport.close() else { throw StageSwitchError.recoveryRequired }
        closed = true
    }
}

/// Host-scoped authority and lifecycle. Re-arbitration is serialized with switch and recovery, and an old
/// owner with an uncertain window/readback is never replaced by a newly available backend.
@MainActor public final class StageWindowEngineController {
    public let coordinator: StageGroupCoordinator
    public private(set) var session: StageEngineSession?
    public private(set) var lastFailure: StageSwitchError?
    private var busy = false, releaseRequested = false, revision = UUID()
    private var coldOpeningRevision = UUID()
    private var failedEvidence = Set<UUID>()
    private let selectRecord: ([StageEngineQualification], StageEngineEnvironment, Set<UUID>) -> StageEngineQualification?
    public func preferredRecord(_ records: [StageEngineQualification], in environment: StageEngineEnvironment) -> StageEngineQualification? {
        var unavailable = failedEvidence
        if let session, session.backendFailed { unavailable.insert(session.owner.evidence) }
        return selectRecord(records, environment, unavailable)
    }
    public var canObserve: Bool { !busy && !releaseRequested && session?.qualifiedHiddenState != nil }
    /// Read the retained original to classify native full screen or minimization.
    /// An already changed desktop cannot grant ordinary writes here.
    package var canObserveNativeFullScreenHandoff: Bool {
        !busy && !releaseRequested && session?.hasActiveSpacesChannel == true
    }
    /// Diagnostic storage only. Reading these facts does not evaluate a permit.
    package var observationSchedulingFacts: [String: Bool] {
        ["busy": busy, "releaseRequested": releaseRequested, "hasSession": session != nil]
    }
    public var canAttemptOwnedRelease: Bool { !busy && session?.canAttemptRelease == true }
    public var holdsWindowDispatch: Bool { busy || releaseRequested || session != nil || coordinator.hasWindowAuthority }
    /// This seal grants a read opportunity only. A later empty state cannot
    /// revive it after a configure attempt, even when that attempt had no writer.
    package func coldOpeningCurrent() -> (@MainActor () -> Bool)? {
        guard !holdsWindowDispatch, let coordinatorCurrent = coordinator.coldOpeningCurrent() else { return nil }
        let originalRevision = revision, originalColdRevision = coldOpeningRevision
        return { [weak self] in
            guard let self else { return false }
            return self.revision == originalRevision && self.coldOpeningRevision == originalColdRevision &&
                !self.holdsWindowDispatch && coordinatorCurrent()
        }
    }
    public init(coordinator: StageGroupCoordinator) {
        self.coordinator = coordinator
        selectRecord = { StageEngineQualification.choose($0, in: $1, excluding: $2) }
    }
    /// Dependency injection keeps historical recovery regression tests independent of the
    /// current product route. The shipping initializer always uses IndependentStagePolicy.
    package init(coordinator: StageGroupCoordinator,
                 selection: @escaping ([StageEngineQualification], StageEngineEnvironment, Set<UUID>) -> StageEngineQualification?) {
        self.coordinator = coordinator; selectRecord = selection
    }

    public func invalidate(source: String = #function, file: StaticString = #fileID, line: UInt = #line) {
        StageEngineLifecycleTrace.record("controller-invalidate", [
            "source": StageEngineLifecycleTrace.source(source, file, line), "revision": revision.uuidString,
            "generation": session.map { $0.owner.generation.uuidString as Any } ?? NSNull(),
            "busy": busy, "releaseRequested": releaseRequested, "cancelled": Task.isCancelled])
        revision = UUID(); session?.freeze(source: source, file: file, line: line); coordinator.invalidate()
        do { try coordinator.withdrawVerifiedActivity() }
        catch { lastFailure = .recoveryRequired }
    }

    /// Only the old driver may perform recovery, never the newly preferred driver. When there is no
    /// executable authority after restart the durable records block every replacement until reconciliation.
    public func release() async throws {
        guard !releaseRequested else { throw StageSwitchError.busy }
        releaseRequested = true
        defer { releaseRequested = false }
        invalidate()
        // A native takeover or normal quit can occur while the accepted worker command is awaiting its
        // terminal receipt. Give its write-ahead record time to settle. Never replay a timed-out command.
        let deadline = ContinuousClock.now.advanced(by:.seconds(12))
        while busy {
            guard ContinuousClock.now < deadline else { throw StageSwitchError.recoveryRequired }
            try await Task.sleep(for:.milliseconds(12))
        }
        busy = true
        defer { busy = false }
        try await releaseCurrent()
    }

    public func handoffToSystem() async throws {
        try await handoffToSystem(confirmOverviewReturn: { false })
    }

    /// The system observer confirms presentation changes after prior writes settle.
    /// Ordinary release never supplies this context.
    package func handoffToSystem(confirmOverviewReturn: @MainActor () async -> Bool) async throws {
        guard !releaseRequested else { throw StageSwitchError.busy }
        releaseRequested = true
        defer { releaseRequested = false }
        invalidate()
        let deadline = ContinuousClock.now.advanced(by:.seconds(12))
        while busy {
            guard ContinuousClock.now < deadline else { throw StageSwitchError.recoveryRequired }
            try await Task.sleep(for:.milliseconds(12))
        }
        busy = true
        defer { busy = false }
        guard let previous = session else {
            guard !coordinator.hasWindowAuthority else { throw StageSwitchError.recoveryRequired }
            return
        }
        guard previous.owner.backend == .spaces else { try await releaseCurrent(); return }
        let requirements = try coordinator.systemReturnRequirements(for: previous.owner)
        let overview = await confirmOverviewReturn()
        guard session === previous else { throw StageSwitchError.ownership }
        try await previous.returnToSystem(requirements, systemOverviewReturn: overview)
        try coordinator.confirmSystemReturn(requirements, owner: previous.owner)
        session = nil
        lastFailure = nil
    }

    private func releaseCurrent() async throws {
        guard let previous = session else {
            guard !coordinator.hasWindowAuthority else { throw StageSwitchError.recoveryRequired }
            return
        }
        if previous.backendFailed { failedEvidence.insert(previous.owner.evidence) }
        let token = revision
        do {
            previous.beginRelease()
            if coordinator.hasWindowAuthority { try await coordinator.releaseOwned(previous) }
            try await previous.close()
            try coordinator.confirmReleased(previous.owner)
            session = nil
            guard revision == token else { throw StageSwitchError.interrupted }
        } catch {
            lastFailure = .recoveryRequired
            throw error
        }
    }

    @discardableResult public func configure(for environment: StageEngineEnvironment, records: [StageEngineQualification],
        exclusive: () -> Bool, make: (StageEngineQualification) -> StageEngineSession?) async throws -> Bool {
        guard !busy, !releaseRequested else { throw StageSwitchError.busy }
        busy = true
        coldOpeningRevision = UUID()
        defer { busy = false }
        let next = preferredRecord(records, in: environment)
        if let session, let next, session.owner.environment == environment && session.owner.evidence == next.evidence &&
                session.owner.backend == next.backend && session.qualifiedHiddenState != nil && exclusive() { return true }
        if session != nil {
            invalidate()
            try await releaseCurrent()
        }
        guard let next, exclusive(), !coordinator.hasWindowAuthority else {
            if coordinator.hasWindowAuthority { throw StageSwitchError.recoveryRequired }
            return false
        }
        guard let candidate = make(next) else { return false }
        session = candidate
        guard candidate.owner.environment == environment, candidate.owner.evidence == next.evidence,
              candidate.owner.backend == next.backend, candidate.qualifiedHiddenState != nil else {
            try await releaseCurrent()
            return false
        }
        lastFailure = nil
        return true
    }

    /// Explicit isolated execution of the real product path. This is separate from
    /// physical release qualification and never manufactures passing evidence.
    @discardableResult public func configureSpacesCandidate(for environment: StageEngineEnvironment,
        exclusive: () -> Bool, make: (StageEngineEnvironment) -> StageEngineSession?) async throws -> Bool {
        try await configureIsolatedSpaces(for:environment,cohort:nil,exclusive:exclusive,make:make)
    }

    @discardableResult package func configureSignedCohort(for environment: StageEngineEnvironment, admission: StageR4CohortAdmission,
        exclusive: () -> Bool, make: (StageEngineEnvironment) -> StageEngineSession?) async throws -> Bool {
        guard admission.matchesLiveProfile(URL(fileURLWithPath:admission.request.profile)) else { throw StageSwitchError.ownership }
        return try await configureIsolatedSpaces(for:environment,cohort:admission,exclusive:exclusive,make:make)
    }

    private func configureIsolatedSpaces(for environment: StageEngineEnvironment, cohort: StageR4CohortAdmission?,
        exclusive: () -> Bool, make: (StageEngineEnvironment) -> StageEngineSession?) async throws -> Bool {
        guard !busy, !releaseRequested else { throw StageSwitchError.busy }
        busy = true
        coldOpeningRevision = UUID()
        defer { busy = false }
        if let session, session.measurementCohort === cohort, session.owner.backend == .spaces, session.owner.environment == environment,
           session.qualifiedHiddenState == .stageSpace, exclusive() { return true }
        if session != nil { invalidate(); try await releaseCurrent() }
        guard exclusive(), !coordinator.hasWindowAuthority else { throw StageSwitchError.recoveryRequired }
        guard let candidate = make(environment), candidate.measurementCohort === cohort, candidate.owner.backend == .spaces,
              candidate.owner.environment == environment, candidate.qualifiedHiddenState == .stageSpace else { return false }
        session = candidate
        lastFailure = nil
        return true
    }

    public func retireMinimized(_ window: NativeSpaceWindow, in scope: StageGroupScope,
                                revalidation: StageMinimizationRevalidation? = nil, originalNotice: StageWindowMinimization? = nil,
                                current: @escaping @MainActor () -> Bool) async throws {
        guard !busy, !releaseRequested, let session, session.owner.backend == .spaces,
              session.qualifiedHiddenState == .stageSpace, current() else { throw StageSwitchError.unavailable }
        busy = true; session.intentIsCurrent = current
        defer { busy = false; session.intentIsCurrent = { false } }
        try await coordinator.retireMinimized(window, in: scope, session: session,
            revalidation: revalidation, originalNotice: originalNotice, current: current)
    }

    public func activate(_ group: UUID, member: UUID?, in scope: StageGroupScope, consent: Bool,
                         resumingFrom: StageWindowSample? = nil,
                         onRetiredMemberFocus: (@MainActor (StageGroupDirectory.Group) -> Void)? = nil,
                         onActivityWithdrawal: (@MainActor (UUID) -> Void)? = nil,
                         current: @escaping @MainActor () -> Bool,
                         newerChoice: @escaping @MainActor () -> Bool = { false }) async throws {
        try await activate(group, member: member, in: scope, consent: consent, preparation: nil,
            resumingFrom: resumingFrom, onRetiredMemberFocus: onRetiredMemberFocus,
            onActivityWithdrawal: onActivityWithdrawal, current: current, newerChoice: newerChoice)
    }

    package func activate(_ group: UUID, member: UUID?, in scope: StageGroupScope, consent: Bool,
                         preparation: PreparedStageActivation?, resumingFrom: StageWindowSample? = nil,
                         onRetiredMemberFocus: (@MainActor (StageGroupDirectory.Group) -> Void)? = nil,
                         onActivityWithdrawal: (@MainActor (UUID) -> Void)? = nil,
                         current: @escaping @MainActor () -> Bool,
                         inputChanged: @escaping @MainActor () -> Bool = { false },
                         renewInput: @escaping @MainActor () -> Bool = { false },
                         newerChoice: @escaping @MainActor () -> Bool = { false }) async throws {
        guard !busy, !releaseRequested else { throw StageSwitchError.busy }
        guard let session, session.qualifiedHiddenState != nil, current() else { throw StageSwitchError.unavailable }
        let token = revision; busy = true; session.intentIsCurrent = current
        session.newerSelectionWaiting = { self.revision == token && !Task.isCancelled && newerChoice() }
        session.selectionInputChanged = {
            self.revision == token && !Task.isCancelled && !newerChoice() && inputChanged()
        }
        defer {
            busy = false; session.intentIsCurrent = { false }
            session.newerSelectionWaiting = { false }; session.selectionInputChanged = { false }
        }
        do {
            try await coordinator.activate(group, member: member, in: scope, consent: consent, session: session,
                                          preparation: preparation, resumingFrom: resumingFrom,
                                          onRetiredMemberFocus: onRetiredMemberFocus, current: { token == self.revision && current() },
                                          inputChanged: session.selectionInputChanged, renewInput: {
                                              token == self.revision && !Task.isCancelled && !newerChoice() && renewInput()
                                          }, newerChoice: session.newerSelectionWaiting)
            // Completion has no remaining window write. Input immediately after
            // the final actual group proof must not turn success into a release.
            guard token == revision, current() || session.selectionInputChanged() else { throw StageSwitchError.interrupted }
        } catch {
            if session.qualifiedHiddenState == nil || coordinator.requiresRecovery {
                if let notify = onActivityWithdrawal, error as? StageSwitchError == .unavailable,
                   session.owner.backend == .spaces, !session.backendFailed,
                   revision == token, !Task.isCancelled, !newerChoice(),
                   let previous = coordinator.verifiedActivity(in: scope, ownedBy: session.owner) {
                    notify(previous)
                }
                invalidate()
            }
            lastFailure = error as? StageSwitchError ?? .incomplete
            throw error
        }
    }
}
