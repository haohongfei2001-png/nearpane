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
            guard now >= uptime, now - uptime < Self.lifetime, layout.isDividerPoint(from) else { return false }
            let horizontal = layout.axis == .horizontal
            let delta = horizontal ? to.x - from.x : to.y - from.y
            let area = layout.workArea.integralInterior
            let span = (horizontal ? area.width : area.height) - DesktopWorkArea.avoidanceClearance
            let movement = (ratio - layout.ratio) * span
            guard abs(delta) > 1, delta * movement > 0 else { return false }
            // A prompt read can reflect a clamp at an application's minimum.
            return now - uptime < 2 || abs(movement - delta) <= 2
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

    init(directory: URL) {
        file = directory.appendingPathComponent("split-ratios.json")
    }

    mutating func ratio(for pair: SpaceManagementPair) throws -> Double {
        if values == nil {
            let data = try PublicBoundaryAvoidance.readPreference(file, limit: Self.limit)
            let saved = try data.map { try JSONDecoder().decode(File.self, from: $0) } ?? File()
            guard saved.format == 1, saved.entries.count <= 128,
                  saved.entries.allSatisfy({ $0.pair.valid && $0.ratio > 0 && $0.ratio < 1 })
            else { throw CocoaError(.fileReadCorruptFile) }
            original = data
            values = saved
        }
        return values?.entries.first(where: { $0.pair == pair })?.ratio ?? 0.5
    }

    mutating func reload() {
        values = nil
        original = nil
    }

    mutating func save(_ ratio: Double, for pair: SpaceManagementPair) throws {
        guard pair.valid, ratio > 0, ratio < 1 else { throw CocoaError(.fileWriteInvalidFileName) }
        guard try self.ratio(for: pair) != ratio, var updated = values else { return }
        updated.entries.removeAll { $0.pair == pair }
        updated.entries.insert(Entry(pair: pair, ratio: ratio), at: 0)
        updated.entries = Array(updated.entries.prefix(128))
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
    }
    enum Decision {
        case edgesOnly, noRoom, refused, split(Plan)
    }
    private var order: [String] = []
    private var confirmed: SpaceManagementLayout?
    private var confirmedRatio: Double?
    private var consumedDrag: TimeInterval?
    private var pending: (area: SurfaceRect, ratio: Double)?
    private var refused: (area: SurfaceRect, members: [SpaceManagementMember])?

    mutating func propose(_ members: [SpaceManagementMember], area: SurfaceRect,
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
        if let refused, refused.area == area, refused.members == [first, second] { return .refused }
        refused = nil
        if pending?.area != area { pending = nil }
        let pair = SpaceManagementPair(first: first.bundle, second: second.bundle)
        if let confirmed, let drag, consumedDrag != drag.uptime,
           let value = confirmed.adjustedRatio(workArea: area, first: first.frame, second: second.frame),
           drag.matches(confirmed, ratio: value, now: now) {
            consumedDrag = drag.uptime
            pending = (area, value)
        }
        guard let layout = SpaceManagementLayout(workArea: area, first: first.size, second: second.size,
                                                  ratio: pending?.ratio ?? confirmedRatio ?? ratio(pair)) else {
            pending = nil
            confirmed = nil
            return .noRoom
        }
        return .split(.init(first: first, second: second, pair: pair, layout: layout, learned: pending?.ratio))
    }

    /// Wait for both AX and WindowServer to agree before learning a drag.
    mutating func confirm(_ plan: Plan) -> Double? {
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
