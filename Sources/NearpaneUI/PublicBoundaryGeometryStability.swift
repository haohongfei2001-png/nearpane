import Foundation
import NearpaneCore

/// A missing or changing Dock observation never authorizes geometry work. Its
/// generation also invalidates window samples taken before a system overview.
struct PublicBoundaryDesktopGate: Sendable {
    private(set) var generation: UInt64 = 0
    private(set) var visibility = MissionControlVisibility.unknown

    mutating func observe(_ reading: MissionControlVisibilityProbe.Reading, now: TimeInterval) -> Bool {
        let fresh = reading.startUptime.isFinite && reading.endUptime.isFinite && now.isFinite &&
            reading.endUptime >= reading.startUptime && now >= reading.endUptime && now - reading.startUptime <= 0.75
        visibility = fresh ? reading.visibility : .unknown
        guard visibility == .ordinary else { generation &+= 1; return false }
        return true
    }
}

/// A single non-owned frame may be a system transition. Only two separate
/// ordinary rounds with the same record, AX element generation and agreeing
/// AX/WindowServer geometry establish a later user move or resize.
struct PublicBoundaryGeometryStability: Sendable {
    private struct Observation: Sendable {
        let record: PublicBoundaryRecord
        let sample: PublicBoundaryRecoverySample
        let axFrame: SurfaceRect?
        let elementGeneration: UUID
        let desktopGeneration: UInt64
        var round: UInt64
        let uptime: TimeInterval
    }
    private var observations: [String: Observation] = [:]
    private static let separation: TimeInterval = 0.3

    /// Only an existing, ordinary sample can schedule the last read on quit.
    /// An unavailable window or an old Space must never delay or release quit.
    func confirmationDelay(for record: PublicBoundaryRecord, round: UInt64, desktopGeneration: UInt64,
                           now: TimeInterval) -> TimeInterval? {
        guard let first = observations[record.id], first.record == record,
              first.round == round, first.desktopGeneration == desktopGeneration,
              now.isFinite, now >= first.uptime, now - first.uptime <= 2 else { return nil }
        return max(0, Self.separation - (now - first.uptime))
    }

    mutating func reset() { observations.removeAll() }
    mutating func remove(_ key: String) { observations.removeValue(forKey: key) }
    mutating func retain(_ keys: Set<String>) { observations = observations.filter { keys.contains($0.key) } }

    mutating func observe(record: PublicBoundaryRecord, sample: PublicBoundaryRecoverySample?,
                         axFrame: SurfaceRect, ordinaryConfirmed: Bool, elementGeneration: UUID,
                         desktopGeneration: UInt64, round: UInt64, uptime: TimeInterval) -> Bool {
        guard record.valid, ordinaryConfirmed, uptime.isFinite, let sample,
              sample.pid == record.pid, sample.launch == record.launch, sample.window == record.window,
              sample.frame.geometry.isValid, axFrame.geometry.isValid,
              PublicBoundaryPolicy.close(sample.frame, axFrame), !record.owns(axFrame) else {
            remove(record.id); return false
        }
        return stable(record: record, sample: sample, axFrame: axFrame, elementGeneration: elementGeneration,
            desktopGeneration: desktopGeneration, round: round, uptime: uptime)
    }

    /// Completion has the existing stronger target/identity policy, including
    /// an AX-frame conflict veto when that frame is readable. It still needs
    /// two ordinary rounds, so a transient original-sized surface cannot retire
    /// a record during the tail of a system overview animation.
    mutating func observeCompleted(record: PublicBoundaryRecord, sample: PublicBoundaryRecoverySample,
                                   readableAXFrame: SurfaceRect?, visibleAreas: [SurfaceRect], ordinaryConfirmed: Bool,
                                   elementGeneration: UUID, desktopGeneration: UInt64, round: UInt64, uptime: TimeInterval) -> Bool {
        guard uptime.isFinite, PublicBoundaryPolicy.recoveryAlreadyCompleted(record, before: sample, after: sample,
            visibleAreas: visibleAreas, ordinaryConfirmed: ordinaryConfirmed, readableAXFrame: readableAXFrame) else {
            remove(record.id); return false
        }
        return stable(record: record, sample: sample, axFrame: readableAXFrame, elementGeneration: elementGeneration,
            desktopGeneration: desktopGeneration, round: round, uptime: uptime)
    }

    /// AX may accept an adjustment before WindowServer publishes its final frame.
    /// Confirm that existing target on later ordinary rounds without retiring the
    /// original recovery obligation or accepting a partially written phase.
    /// The caller supplies only its exact, durably prepared adjustment this session.
    mutating func confirmApplied(record: PublicBoundaryRecord, preparedAdjustment: PublicBoundaryRecord?, sample: PublicBoundaryRecoverySample?,
                                axFrame: SurfaceRect, ordinaryConfirmed: Bool, elementGeneration: UUID,
                                desktopGeneration: UInt64, round: UInt64, uptime: TimeInterval) -> PublicBoundaryRecord? {
        guard preparedAdjustment == record, record.valid, !record.pendingFrames.isEmpty, ordinaryConfirmed, uptime.isFinite, let sample,
              sample.pid == record.pid, sample.launch == record.launch, sample.window == record.window,
              sample.frame.geometry.isValid, axFrame.geometry.isValid,
              PublicBoundaryPolicy.close(sample.frame, axFrame),
              PublicBoundaryPolicy.close(sample.frame, record.applied),
              PublicBoundaryPolicy.close(axFrame, record.applied) else {
            remove(record.id); return nil
        }
        guard stable(record: record, sample: sample, axFrame: axFrame, elementGeneration: elementGeneration,
            desktopGeneration: desktopGeneration, round: round, uptime: uptime) else { return nil }
        var confirmed = record
        confirmed.pendingFrames = []
        return confirmed
    }

    private mutating func stable(record: PublicBoundaryRecord, sample: PublicBoundaryRecoverySample, axFrame: SurfaceRect?,
                                 elementGeneration: UUID, desktopGeneration: UInt64, round: UInt64, uptime: TimeInterval) -> Bool {
        let next = Observation(record: record, sample: sample, axFrame: axFrame,
            elementGeneration: elementGeneration, desktopGeneration: desktopGeneration, round: round, uptime: uptime)
        guard let previous = observations[record.id], previous.record == record,
              previous.elementGeneration == elementGeneration, previous.desktopGeneration == desktopGeneration,
              PublicBoundaryPolicy.close(previous.sample.frame, sample.frame),
              Self.sameAXFrame(previous.axFrame, axFrame),
              round == previous.round || round == (previous.round &+ 1),
              uptime >= previous.uptime, uptime - previous.uptime <= 2 else {
            observations[record.id] = next; return false
        }
        // Repeated checks within one actor operation are not another sample.
        guard round > previous.round else { return false }
        // AX notifications may arrive much faster than the settling interval.
        // Advance the round so a missed observation still breaks the proof,
        // but compare to the first frame and time. Replacing the anchor on
        // every event starves confirmation and also permits gradual drift.
        observations[record.id]?.round = round
        guard uptime - previous.uptime >= Self.separation else { return false }
        return true
    }

    private static func sameAXFrame(_ first: SurfaceRect?, _ second: SurfaceRect?) -> Bool {
        switch (first, second) {
        case (nil, nil): true
        case let (first?, second?): PublicBoundaryPolicy.close(first, second)
        default: false
        }
    }
}
