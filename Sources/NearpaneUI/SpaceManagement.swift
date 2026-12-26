import Foundation
import NearpaneCore

/// A gesture is consumed once, by the same live pair and divider. No window
/// titles, document paths, event coordinates or process IDs go to disk.
struct SpaceManagementInput: Sendable {
    struct Drag: Sendable {
        let from, to: CGPoint
        let uptime: TimeInterval

        // Allow the next three-second inventory when the first AX read
        // was interrupted. Delayed reads must prove the exact displacement.
        static let lifetime: TimeInterval = 6

        func matches(_ layout: SpaceManagementLayout, ratio: Double, now: TimeInterval) -> Bool {
            guard now >= uptime, now - uptime < Self.lifetime, layout.isDividerPoint(from, tolerance: 6) else { return false }
            let horizontal = layout.axis == .horizontal
            let delta = horizontal ? to.x - from.x : to.y - from.y
            let area = layout.workArea.integralInterior
            let span = (horizontal ? area.width : area.height) - DesktopWorkArea.avoidanceClearance
            let movement = (ratio - layout.ratio) * span
            guard abs(delta) > 1, delta * movement > 0 else { return false }
            // A prompt read can be shortened by an application's minimum.
            // A small drag cannot explain a much larger programmatic resize.
            if now - uptime < 2, layout.isEndStop(ratio) { return abs(movement) <= abs(delta) + 2 }
            return abs(movement - delta) <= 2
        }
    }
    var drag: Drag?
}

struct SpaceManagementMember: Equatable, Sendable {
    let id, bundle: String
    let number: UInt32
    let frame: SurfaceRect
    let size: SpaceManagementLayout.Size
}

struct SpaceManagementPair: Codable, Equatable, Sendable {
    let first, second: String
    var valid: Bool {
        [first, second].allSatisfy { !$0.isEmpty && $0.utf8.count <= 255 }
    }
}

/// A bounded, ordered application-pair preference, separate from the original
/// edge setting. Corrupt, foreign or concurrently replaced records stay intact.
struct SpaceManagementRatios {
    private struct Entry: Codable, Sendable {
        let pair: SpaceManagementPair
        let ratio: Double
    }
    private struct File: Codable, Sendable {
        var format = 1
        var entries: [Entry] = []
    }

    private static let limit = 256 * 1024
    private let file: URL
    private var values: File?
    private var original: Data?
    // Only confirmed drag results enter this list. Keep the latest choice
    // per pair until an explicit retry or a subsequent edit can save it.
    private var pending: [Entry] = []

    init(directory: URL) {
        file = directory.appendingPathComponent("split-ratios.json")
    }

    private mutating func load() throws {
        if values == nil {
            let data = try PublicBoundaryAvoidance.readPreference(file, limit: Self.limit)
            let saved = try data.map { try JSONDecoder().decode(File.self, from: $0) } ?? File()
            guard saved.format == 1, saved.entries.count <= 128,
                  saved.entries.allSatisfy({ $0.pair.valid && $0.ratio > 0 && $0.ratio < 1 })
            else { throw CocoaError(.fileReadCorruptFile) }
            original = data
            values = saved
        }
    }

    mutating func ratio(for pair: SpaceManagementPair) throws -> Double {
        if let live = pending.first(where: { $0.pair == pair }) { return live.ratio }
        try load()
        return values?.entries.first(where: { $0.pair == pair })?.ratio ?? 0.5
    }

    mutating func retry() throws {
        // A failed write must still compare against its original bytes.
        // Reloading first could silently replace a concurrent writer's data.
        if !pending.isEmpty { try flush(); return }
        values = nil
        original = nil
    }

    mutating func save(_ ratio: Double, for pair: SpaceManagementPair) throws {
        guard pair.valid, ratio > 0, ratio < 1 else { throw CocoaError(.fileWriteInvalidFileName) }
        // Never queue an edit without a known baseline. A later repair
        // of an unreadable file may contain a newer choice for this pair.
        try load()
        pending.removeAll { $0.pair == pair }
        pending.insert(Entry(pair: pair, ratio: ratio), at: 0)
        if pending.count > 128 { pending.removeLast() }
        try flush()
    }

    private mutating func flush() throws {
        guard var updated = values else { throw CocoaError(.fileReadCorruptFile) }
        updated.entries.removeAll { entry in pending.contains { $0.pair == entry.pair } }
        updated.entries = Array((pending + updated.entries).prefix(128))
        let data = try JSONEncoder().encode(updated)
        let folder = file.deletingLastPathComponent()
        guard data.count <= Self.limit, isUnredirectedBoundaryPath(folder),
              try PublicBoundaryAvoidance.readPreference(file, limit: Self.limit) == original
        else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: original == nil ? .withoutOverwriting : .atomic)
        values = updated
        original = data
        pending.removeAll()
    }
}

/// One session per reserved display. Existing members keep their slots through
/// focus changes. Coalesced arrivals use window number as a stable tie-breaker.
struct SpaceManagementSession {
    struct Plan: Sendable {
        let first, second: SpaceManagementMember
        let pair: SpaceManagementPair
        let layout: SpaceManagementLayout
        let learned: Double?
        var awaitingPeer = false
    }
    enum Decision {
        case edgesOnly, noRoom, refused, split(Plan)
    }
    private var order: [String] = []
    private var confirmed: SpaceManagementLayout?
    private var displacedRail: SurfaceRect?
    private var confirmedRatio: Double?
    private var consumedDrag: TimeInterval?
    private var pending: (layout: SpaceManagementLayout, ratio: Double)?
    private var refused: (area: SurfaceRect, members: [SpaceManagementMember])?

    mutating func retryAdjustments() {
        // A retry is not a new arrival. Keep the original left/right
        // identities, the last confirmed split, and the consumed gesture.
        refused = nil
    }

    mutating func propose(_ members: [SpaceManagementMember], area: SurfaceRect, displacedRail: SurfaceRect? = nil,
                          drag: SpaceManagementInput.Drag?, now: TimeInterval,
                          ratio: (SpaceManagementPair) -> Double) -> Decision {
        let ids = Set(members.map(\.id))
        let remaining = order.filter { ids.contains($0) }
        let arrivals = members.filter { !remaining.contains($0.id) }.sorted { $0.number < $1.number }
        let next = remaining + arrivals.map(\.id)
        if order != next || members.count != 2 {
            confirmed = nil
            confirmedRatio = nil
            consumedDrag = drag?.uptime
            pending = nil
            refused = nil
        }
        order = next
        guard members.count == 2, ids.count == 2,
              let first = members.first(where: { $0.id == order.first }),
              let second = members.first(where: { $0.id == order.last }) else { return .edgesOnly }
        if self.displacedRail != displacedRail {
            // A moved rail changes the feasible slots, not the saved divider.
            self.displacedRail = displacedRail
            confirmed = nil
            consumedDrag = drag?.uptime
            pending = nil
            refused = nil
        }
        if let refused, refused.area == area, refused.members == [first, second] { return .refused }
        refused = nil
        if pending?.layout.workArea != area { pending = nil }
        let pair = SpaceManagementPair(first: first.bundle, second: second.bundle)
        var learned = pending?.ratio
        // A second drag can begin after the first AX writes but before the
        // final compositor acknowledgement. Test its two live frames against
        // that provisional cut, never against the older persisted divider.
        if let baseline = pending?.layout ?? confirmed, baseline.workArea == area,
           let drag, consumedDrag != drag.uptime, baseline.isDividerPoint(drag.from, tolerance: 6) {
            if PublicBoundaryPolicy.close(first.frame, baseline.first),
               PublicBoundaryPolicy.close(second.frame, baseline.second) {
                // Both AX and WindowServer have already reported the old pair.
                // An unrelated future resize cannot inherit this mouse-up.
                consumedDrag = drag.uptime
            } else if let value = baseline.adjustedRatio(workArea: area, first: first.frame, second: second.frame,
                                                         dividerGesture: true),
                      drag.matches(baseline, ratio: value, now: now) {
                consumedDrag = drag.uptime
                learned = value
            } else if let pending, let previous = confirmed {
                // A second user edge movement is visible, but its peer still
                // presents the previous cut. Neither overwrite nor save it.
                let onlyA = baseline.adjustedRatio(workArea: area, first: first.frame,
                                                   second: baseline.second, dividerGesture: true)
                let onlyB = baseline.adjustedRatio(workArea: area, first: baseline.first,
                                                   second: second.frame, dividerGesture: true)
                let laggingA = PublicBoundaryPolicy.close(first.frame, previous.first) &&
                    onlyB.map { drag.matches(baseline, ratio: $0, now: now) } == true
                let laggingB = PublicBoundaryPolicy.close(second.frame, previous.second) &&
                    onlyA.map { drag.matches(baseline, ratio: $0, now: now) } == true
                if laggingA || laggingB {
                    return .split(.init(first: first, second: second, pair: pair, layout: pending.layout,
                                        learned: nil, awaitingPeer: true))
                }
            }
        }
        guard let layout = SpaceManagementLayout(workArea: area, first: first.size, second: second.size,
                                                  ratio: learned ?? confirmedRatio ?? ratio(pair),
                                                  avoiding: displacedRail) else {
            pending = nil
            confirmed = nil
            return .noRoom
        }
        pending = learned.map { (layout, $0) }
        return .split(.init(first: first, second: second, pair: pair, layout: layout, learned: learned))
    }

    /// Wait for both AX and WindowServer to agree before learning a drag.
    mutating func confirm(_ plan: Plan) -> Double? {
        guard !plan.awaitingPeer, order == [plan.first.id, plan.second.id], plan.learned == pending?.ratio,
              pending == nil || pending?.layout == plan.layout else { return nil }
        confirmed = plan.layout
        // A failed disk save must never snap this live pair back on the next tick.
        if let learned = plan.learned { confirmedRatio = learned }
        pending = nil
        return plan.learned
    }

    mutating func decline(_ plan: Plan) {
        confirmed = nil
        pending = nil
        refused = (plan.layout.workArea, [plan.first, plan.second])
    }
}
