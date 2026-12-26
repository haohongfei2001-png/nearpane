import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

struct SpaceManagementSessionTests {
    private let area = SurfaceRect(x: -500, y: 32, width: 1008, height: 600)
    private func member(_ name: String, _ number: UInt32, _ frame: SurfaceRect? = nil,
                        bundle: String? = nil) -> SpaceManagementMember {
        .init(id: name, bundle: bundle ?? name, number: number,
              frame: frame ?? .init(x: 0, y: 100, width: 420, height: 320),
              size: .flexible(minimum: .init(width: 200, height: 120)))
    }

    @Test func appearanceWinsOverFocusAndEnumerationAndReverseIsIndependent() throws {
        let a = member("a", 90), b = member("b", 33), c = member("c", 12)
        var session = SpaceManagementSession()
        func read(_ windows: [SpaceManagementMember]) -> SpaceManagementSession.Plan? {
            let result = session.propose(windows, area: area, drag: nil, now: 2) { pair in
                pair == .init(first: "a", second: "b") ? 0.63 : 0.5
            }
            guard case .split(let plan) = result else { return nil }
            return plan
        }
        #expect(read([a]) == nil)
        let ab = try #require(read([b, a]))
        #expect(ab.first.id == "a" && ab.layout.first.width == 630)
        #expect(read([a, b])?.layout == ab.layout)
        #expect(read([b, c, a]) == nil)
        #expect(read([b, a])?.layout == ab.layout)
        #expect(read([b]) == nil)
        let ba = try #require(read([a, b]))
        #expect(ba.first.id == "b" && ba.layout.first.width == 500)
        #expect(read([]) == nil)
        #expect(read([member("newA", 50, bundle: "a"), member("newB", 88, bundle: "b")])?.layout == ab.layout)
        #expect(read([a, a]) == nil)
    }

    @Test func aRailMoveIsNotADividerGestureAndDoesNotPersistAClippedRatio() throws {
        var session = SpaceManagementSession()
        let members = [member("a", 1), member("b", 2)]
        let rail = SurfaceRect(x: -30, y: 50, width: 68, height: 240)
        func propose(_ obstacle: SurfaceRect?) throws -> SpaceManagementSession.Plan {
            let result = session.propose(members, area: area, displacedRail: obstacle, drag: nil, now: 1) { _ in 0.5 }
            guard case .split(let plan) = result else { throw CocoaError(.featureUnsupported) }
            return plan
        }
        let original = try propose(nil)
        #expect(session.confirm(original) == nil)
        let clipped = try propose(rail)
        #expect(clipped.layout.first.width < original.layout.first.width)
        #expect(clipped.layout.second.width < original.layout.second.width)
        #expect(session.confirm(clipped) == nil)
        session.decline(clipped)
        let expanded = try propose(nil)
        #expect(expanded.layout == original.layout && expanded.learned == nil)
    }

    @Test func onlyAConfirmedGestureCanChangeTheSavedSplit() throws {
        var session = SpaceManagementSession()
        let a = member("a", 1), b = member("b", 2)
        let edited = member("a", 1, .init(x: -500, y: 32, width: 600, height: 600))
        func plan(_ first: SpaceManagementMember) throws -> SpaceManagementSession.Plan {
            let result = session.propose([b, first], area: area, drag: nil, now: 10) { _ in 0.5 }
            guard case .split(let plan) = result else { throw CocoaError(.featureUnsupported) }
            return plan
        }
        let baseline = try plan(a)
        let near = SpaceManagementInput.Drag(from: .init(x: 0, y: 200), to: .init(x: 100, y: 200), uptime: 9.9)
        let wrong = SpaceManagementInput.Drag(from: .init(x: 44, y: 200), to: near.to, uptime: 9.9)
        let stale = SpaceManagementInput.Drag(from: near.from, to: near.to, uptime: 2)
        let movedB = member("b", 2, baseline.layout.second)
        func update(_ drag: SpaceManagementInput.Drag?, _ work: SurfaceRect? = nil) throws -> SpaceManagementSession.Plan {
            let result = session.propose([edited, movedB], area: work ?? area, drag: drag, now: 10) { _ in 0.5 }
            guard case .split(let next) = result else { throw CocoaError(.featureUnsupported) }
            return next
        }
        #expect(try update(near).learned == nil)
        #expect(session.confirm(baseline) == nil)
        #expect(try update(nil).learned == nil)
        #expect(try update(wrong).learned == nil)
        #expect(try update(stale).learned == nil)
        #expect(try update(near, .init(x: -500, y: 32, width: 908, height: 600)).learned == nil)
        let proposal = try update(near)
        #expect(proposal.layout.first.width == 600 && proposal.layout.second.width == 400)
        let followup = try update(nil)
        #expect(session.confirm(followup) == 0.6)
        // The next refresh still sees an old disk value (e.g. a failed save).
        let retained = try update(near)
        #expect(retained.layout.first.width == 600)
        #expect(retained.learned == nil)
        #expect(try update(nil).learned == nil)
    }

    @Test func delayedInventoryRequiresTheSameMeasuredDividerMovement() throws {
        var session = SpaceManagementSession()
        let a = member("a", 1), b = member("b", 2)
        guard case .split(let original) = session.propose([a, b], area: area, drag: nil, now: 1, ratio: { _ in 0.5 })
        else { Issue.record("Missing original pair"); return }
        _ = session.confirm(original)
        let resized = member("a", 1, .init(x: area.x, y: area.y, width: 600, height: area.height))
        let peer = member("b", 2, original.layout.second)
        func learn(_ delta: Double, after delay: Double) throws -> Double? {
            let gesture = SpaceManagementInput.Drag(from: .init(x: 0, y: 120), to: .init(x: delta, y: 120), uptime: 2)
            let decision = session.propose([resized, peer], area: area, drag: gesture, now: 2 + delay) { _ in 0.5 }
            guard case .split(let plan) = decision else { throw CocoaError(.featureUnsupported) }
            return plan.learned
        }
        #expect(try learn(-100, after: 0.1) == nil)
        #expect(try learn(45, after: 0.1) == nil)
        #expect(try learn(45, after: 3.1) == nil)
        #expect(try learn(100, after: 6.1) == nil)
        #expect(try learn(100, after: 3.1) == 0.6)
    }

    @Test func promptDragCanClampInEitherDirectionButCannotAmplifyMotion() throws {
        let normal = SpaceManagementLayout.Size.flexible(minimum: .init(width: 200, height: 120))
        let layout = try #require(SpaceManagementLayout(workArea: area, first: normal, second: normal))
        for sign in [-1.0, 1.0] {
            let drag = SpaceManagementInput.Drag(from: .init(x: 0, y: 200), to: .init(x: sign * 400, y: 200), uptime: 1)
            let clamped = 0.5 + sign * 0.3
            #expect(drag.matches(layout, ratio: clamped, now: 1.1))
            #expect(!drag.matches(layout, ratio: clamped, now: 4.1))
            let small = SpaceManagementInput.Drag(from: drag.from, to: .init(x: sign * 8, y: 200), uptime: 1)
            #expect(!small.matches(layout, ratio: clamped, now: 1.1))
        }
    }

    @Test func rejectedPairWaitsForGeometryChangeAndImpossiblePairHasNoPlan() {
        var session = SpaceManagementSession()
        let a = member("a", 1), b = member("b", 2)
        func decision(_ work: SurfaceRect) -> SpaceManagementSession.Decision {
            session.propose([a, b], area: work, drag: nil, now: 1) { _ in 0.5 }
        }
        guard case .split(let plan) = decision(area) else { Issue.record("Missing initial pair"); return }
        session.decline(plan)
        guard case .refused = decision(area) else { Issue.record("Retried unchanged refusal"); return }
        guard case .noRoom = decision(.init(width: 390, height: 220)) else { Issue.record("Forced overlap"); return }
        guard case .split = decision(area) else { Issue.record("Did not recover"); return }
    }

    @Test func retryDoesNotReverseAnExistingPairOrForgetItsConfirmedDrag() throws {
        let a = member("a", 90), b = member("b", 33)
        var session = SpaceManagementSession()
        _ = session.propose([a], area: area, drag: nil, now: 0) { _ in 0.5 }
        func plan(_ first: SpaceManagementMember, _ second: SpaceManagementMember,
                  drag: SpaceManagementInput.Drag? = nil) throws -> SpaceManagementSession.Plan {
            let result = session.propose([second, first], area: area, drag: drag, now: 2) { _ in 0.5 }
            guard case .split(let plan) = result else { throw CocoaError(.featureUnsupported) }
            return plan
        }
        let original = try plan(a, b)
        _ = session.confirm(original)
        let edited = member("a", 90, .init(x: area.x, y: area.y, width: 600, height: area.height))
        let peer = member("b", 33, original.layout.second)
        let drag = SpaceManagementInput.Drag(from: .init(x: 0, y: 120), to: .init(x: 100, y: 120), uptime: 1.9)
        let moved = try plan(edited, peer, drag: drag)
        #expect(session.confirm(moved) == 0.6)
        session.decline(moved)
        session.retryAdjustments()
        let retried = try plan(edited, peer, drag: drag)
        #expect(retried.first.id == "a" && retried.second.id == "b")
        #expect(retried.layout.first.width == 600 && retried.learned == nil)
    }

    @Test func retryWritesTheLastConfirmedSplitWithoutReplacingAnotherWritersFile() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pair = SpaceManagementPair(first: "a", second: "b")
        let file = root.appendingPathComponent("split-ratios.json")
        var store = SpaceManagementRatios(directory: root)
        try store.save(0.52, for: pair)
        let original = try Data(contentsOf: file)
        var peer = SpaceManagementRatios(directory: root)
        try peer.save(0.44, for: pair)
        let changed = try Data(contentsOf: file)
        #expect(throws: (any Error).self) { try store.save(0.52, for: pair) }
        #expect(throws: (any Error).self) { try store.save(0.62, for: pair) }
        #expect(throws: (any Error).self) { try store.save(0.63, for: pair) }
        #expect(throws: (any Error).self) { try store.retry() }
        #expect(try Data(contentsOf: file) == changed)
        #expect(try store.ratio(for: pair) == 0.63)
        try original.write(to: file, options: .atomic)
        try store.retry()
        var reopened = SpaceManagementRatios(directory: root)
        #expect(try reopened.ratio(for: pair) == 0.63)
    }

    @Test func orderedRatiosSurviveRelaunchButNeverOverwriteAnUnknownFile() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ab = SpaceManagementPair(first: "com.example.notes", second: "com.example.web")
        let ba = SpaceManagementPair(first: ab.second, second: ab.first)
        var store = SpaceManagementRatios(directory: root)
        #expect(try store.ratio(for: ab) == 0.5)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        try store.save(0.62, for: ab)
        var opened = SpaceManagementRatios(directory: root)
        #expect(try opened.ratio(for: ab) == 0.62)
        #expect(try opened.ratio(for: ba) == 0.5)
        try opened.save(0.46, for: ba)
        #expect(throws: (any Error).self) { try store.save(0.55, for: ab) }
        var restored = SpaceManagementRatios(directory: root)
        #expect(try restored.ratio(for: ba) == 0.46)
        #expect(try restored.ratio(for: ab) == 0.62)
        let file = root.appendingPathComponent("split-ratios.json")
        let future = Data(#"{"format":2,"entries":[]}"#.utf8)
        try future.write(to: file, options: .atomic)
        var unknown = SpaceManagementRatios(directory: root)
        #expect(throws: (any Error).self) { try unknown.save(0.4, for: ab) }
        #expect(try Data(contentsOf: file) == future)
        // Repair by another writer must not be mistaken for the original.
        try FileManager.default.removeItem(at: file)
        var repaired = SpaceManagementRatios(directory: root)
        try repaired.save(0.7, for: ab)
        let bytes = try Data(contentsOf: file)
        try unknown.retry()
        #expect(try Data(contentsOf: file) == bytes)
        #expect(try unknown.ratio(for: ab) == 0.7)
    }
}
