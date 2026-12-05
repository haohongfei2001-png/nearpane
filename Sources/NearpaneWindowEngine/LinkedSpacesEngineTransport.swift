import CNearpaneWindowEngine
import Foundation
import NearpaneCore

/// The independent scheduler's candidate transport. Its only window-retirement
/// mechanism is a process-owned hidden Space; there is no visual cover, event tap,
/// Corner fallback, or control of Apple's thumbnail strip in this implementation.
@MainActor final class LinkedSpacesEngineTransport: StageEngineTransport {
    private let engine: SpacesEngineWorker
    private let owner: StageEngineOwner
    private let acquisitionEpoch: UInt64
    private var started = false
    private let cohort: StageR4CohortAdmission?
    private let receiver: (@MainActor (NativeSpaceWindow) -> Bool)?

    init?(owner: StageEngineOwner, profile: URL, executable: URL,
          cohort: StageR4CohortAdmission? = nil, receiver: (@MainActor (NativeSpaceWindow) -> Bool)? = nil) {
        guard owner.backend == .spaces,
              let engine = SpacesEngineWorker(owner: owner, profile: profile, executable: executable) else { return nil }
        self.engine = engine
        self.cohort = cohort; self.receiver = receiver
        self.owner = owner
        acquisitionEpoch = engine.acquisitionEpoch
    }

    private func epoch(for requested: StageEngineOwner, restoring: Bool = false) throws -> UInt64 {
        guard requested == owner else { throw StageSwitchError.ownership }
        let current = try engine.currentEpoch()
        guard restoring || current == acquisitionEpoch else { throw StageSwitchError.interrupted }
        return current
    }

    func ownsActiveChannel(_ requested: StageEngineOwner) -> Bool {
        started && (try? epoch(for: requested)) != nil
    }

    func observesSingleMinimizedOwner(_ window: NativeSpaceWindow, home: UInt64) -> Bool {
        (try? epoch(for: owner)) != nil && np_spaces_single_minimized_owner(window.number, window.pid, window.birth, home) == 1
    }

    func observesEnrolledMinimizedOwner(_ source: StageWindowState, home: UInt64, held: StageWindowCommand.HeldOwnerPeer?) -> Bool {
        guard (try? epoch(for: owner)) != nil else { return false }
        if held == nil, observesSingleMinimizedOwner(source.window, home: home) { return true }
        func rect(_ frame: SurfaceRect) -> NPRect { .init(x:frame.x, y:frame.y, width:frame.width, height:frame.height) }
        return np_spaces_enrolled_minimized_owner(source.window.number, source.window.pid, source.window.birth, home, rect(source.frame),
            held?.state.window.number ?? 0, held?.state.hiddenSpaceID ?? 0, held.map { rect($0.state.frame) } ?? .init()) == 1
    }

    func start(_ owner: StageEngineOwner, nativeID: UInt64) async throws {
        guard nativeID > 0, cohort.map({ $0.request.home == nativeID }) != false else { throw StageSwitchError.incomplete }
        let expected = try epoch(for: owner)
        if started { return }
        let result = try await engine.launchSpaces(expectedEpoch: expected)
        let observed = try engine.currentEpoch()
        guard SpacesResearchReceipt.launchConfirmed(result, expectedEpoch: expected,
                                                     observedEpoch: observed, expectedHome: cohort?.request.home)
        else { throw StageSwitchError.unavailable }
        // This means only the own-window launch check succeeded. The first external
        // hide still has to establish exclusive hidden membership and invisibility.
        started = true
    }

    func checkRetirementSurface(_ scope: StageGroupScope, nativeID: UInt64,
                                bottomOnly: Bool, owner: StageEngineOwner) async throws {
        _ = try epoch(for: owner)
        guard nativeID > 0 else { throw StageSwitchError.incomplete }
    }

    func prepareHide(_ command: StageWindowCommand, owner: StageEngineOwner) async throws {
        _ = try epoch(for: owner)
        guard started, command.action == .hide, command.generation == owner.generation,
              command.before.visibility == .visible || command.before.visibility == .minimized
        else { throw StageSwitchError.ownership }
    }

    func submit(_ operation: UInt32, owner: StageEngineOwner,
                _ command: StageWindowCommand) async throws -> StageEngineReply {
        if let cohort {
            let targets = [command.before.window, command.minimizationSibling?.state.window, command.minimizationOrigin?.heldPeer?.state.window].compactMap { $0 }
            guard command.scope == cohort.request.scope, command.nativeID == cohort.request.home,
                  targets.allSatisfy({ cohort.permits(window:$0,in:command.scope) && receiver?($0) == true })
            else { throw StageSwitchError.ownership }
        }
        let restoring = command.restoring && command.action == .show
        guard operation != NP_RESTORE || restoring else { throw StageSwitchError.ownership }
        let expected = try epoch(for: owner, restoring: restoring)
        let nativeOperation = operation == NP_HIDE && command.before.visibility == .minimized
            ? UInt32(NP_HIDE_MINIMIZED) : operation
        let request = NativeStageEngineRequest(backend: UInt32(NP_SPACES), operation: nativeOperation,
            intent: command.intent, group: command.group, scope: command.scope,
            member: command.member, lifetime: command.before.lifetime, generation: command.generation,
            window: command.before.window, nativeID: command.nativeID ?? 0,
            frame: command.before.frame, target: command.restoreFrame)
        // The ticket starts when enqueued: an in-flight passive health read can
        // use 1000 ms before this command starts. Active deminiaturization then
        // needs its own 1000 ms plus the 120 ms Space ack and AX/readback work.
        // These share one deadline; this upper bound adds no fixed wait.
        let timeout: UInt32 = nativeOperation == UInt32(NP_HIDE_MINIMIZED) ? 3_000 : 2_000
        // Capture before submit can enqueue the native ticket. This deadline is
        // conservatively earlier than that ticket's own start + timeout, not a
        // new budget beginning when its clear-min receipt reaches the Host.
        let observationDeadline = nativeOperation == UInt32(NP_HIDE_MINIMIZED)
            ? ProcessInfo.processInfo.systemUptime + Double(timeout) / 1000 : nil
        let sibling = nativeOperation == UInt32(NP_HIDE_MINIMIZED) ? command.minimizationSibling.map {
            let descriptor = NativeStageEngineRequest(backend: UInt32(NP_SPACES), operation: UInt32(NP_READBACK),
                intent: command.intent, group: $0.group, scope: command.scope, member: $0.member,
                lifetime: $0.state.lifetime, generation: command.generation, window: $0.state.window,
                nativeID: command.nativeID ?? 0, frame: $0.state.frame)
            return SpacesEngineWorker.MinimizationSibling(descriptor: descriptor, inputCounters: $0.inputCounters)
        } : nil
        let held = nativeOperation == NP_HIDE_MINIMIZED ? command.minimizationOrigin?.heldPeer.map {
            NativeStageEngineRequest(backend: UInt32(NP_SPACES), operation: nativeOperation, intent:command.intent,
                group:$0.group, scope:command.scope, member:$0.member, lifetime:$0.state.lifetime, generation:command.generation,
                window:$0.state.window, nativeID:$0.state.hiddenSpaceID ?? 0, frame:$0.state.frame)
        } : nil
        let result = try await engine.submit(request, timeoutMilliseconds: timeout, expectedEpoch: expected,
                                             minimizationSibling: sibling, originalInput: nativeOperation == NP_HIDE_MINIMIZED ? command.minimizationOrigin?.inputCounters : nil, originalHeld: held)
        guard try engine.currentEpoch() == expected else { throw StageSwitchError.interrupted }
        if nativeOperation == NP_HIDE_MINIMIZED, command.minimizationOrigin != nil, result.status == NP_PASS,
           result.minimizationHandoffEndpoint == nil { throw StageSwitchError.incomplete }
        return Self.reply(result, minimizationObservationDeadline: observationDeadline)
    }

    func verified(_ command: StageWindowCommand, after: StageWindowState,
                  owner: StageEngineOwner) async throws {
        _ = try epoch(for: owner, restoring: command.restoring)
        guard command.before.window == after.window, command.before.lifetime == after.lifetime else {
            throw StageSwitchError.ownership
        }
        switch command.action {
        case .hide:
            guard after.visibility == .stageSpace, let hidden = after.hiddenSpaceID,
                  hidden > 0, hidden != command.nativeID else { throw StageSwitchError.incomplete }
        case .show:
            guard after.visibility == .visible, after.hiddenSpaceID == nil else { throw StageSwitchError.incomplete }
        case .place, .focus:
            // The ordinary controller and coordinator independently verify these.
            break
        }
    }

    func health(_ owner: StageEngineOwner, intent: UUID) async throws -> StageEngineReply {
        let expected = try epoch(for: owner)
        // Include queue time behind an in-flight passive health read.
        let result = try await engine.submit(.init(backend: UInt32(NP_SPACES), operation: UInt32(NP_HEALTH),
                                                  intent: intent), timeoutMilliseconds: 2_000, expectedEpoch: expected)
        guard try engine.currentEpoch() == expected else { throw StageSwitchError.interrupted }
        return Self.reply(result)
    }

    func revoke() { engine.revoke() }

    func close() async -> Bool { await close(systemOverviewReturn: false) }

    func close(systemOverviewReturn: Bool) async -> Bool {
        // Cleanup must outlive cancellation of the UI action. The worker restores only
        // its retained original leases and refuses to destroy a Space with occupants.
        let engine = engine
        return await Task.detached {
            do {
                let current = try engine.currentEpoch()
                let result = try await engine.releaseSpaces(expectedEpoch: current, systemOverviewReturn: systemOverviewReturn)
                guard result.status == NP_PASS, result.owned == 0, result.flags & UInt32(NP_OWNED) == 0 else { return false }
                return await engine.close()
            } catch {
                // A broken pipe already started the original worker's release.
                // close accepts only that worker's normal zero exit; the session
                // still requires independent returned-home observations.
                return await engine.close()
            }
        }.value
    }

    private static func reply(_ receipt: NativeStageEngineReceipt, minimizationObservationDeadline: TimeInterval? = nil) -> StageEngineReply {
        .init(status: receipt.status, flags: receipt.flags, intent: receipt.intent,
              nativeID: receipt.nativeID, frame: receipt.frame, minimizationObservationDeadline: minimizationObservationDeadline,
              minimizationHandoffEndpoint: receipt.minimizationHandoffEndpoint)
    }
}
