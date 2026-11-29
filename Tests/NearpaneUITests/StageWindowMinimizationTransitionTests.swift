import Foundation
import NearpaneCore
@testable import NearpaneUI
import Testing

@MainActor struct StageWindowMinimizationTransitionTests {
    private func display(id: String = "A", frame: SurfaceRect = .init(width: 1024, height: 768),
                         usable: SurfaceRect? = .init(x: 0, y: 31, width: 1024, height: 679),
                         scale: Double = 1, rotation: Int = 0) -> DisplayObservation {
        .init(id: id, frame: frame, rotationDegrees: rotation, backingScale: scale, usable: usable)
    }

    private func allows(_ old: [DisplayObservation], _ new: [DisplayObservation], separate: Bool = true) -> Bool {
        StageWindowEngineWitness.permitsMinimizationTopology(from: old, separateSpaces: true,
            to: new, currentSeparateSpaces: separate)
    }

    @Test func aCompleteSecondPostMayOnlySupplyTheExactOriginalMinimizedCue() {
        let visible = StageWindowState(window: .init(pid: 42, birth: 17, number: 100), lifetime: UUID(),
            frame: .init(x: 120, y: 386, width: 250, height: 202), visibility: .visible)
        func allows(_ latest: StageWindowState?) -> Bool {
            StageWindowEngineHost.minimizationCueMatches(original: visible, latest: latest)
        }
        var minimized = visible; minimized.visibility = .minimized
        #expect(allows(visible) && allows(minimized))
        #expect(!allows(nil))
        var changedFrame = minimized; changedFrame.frame.x += 1
        #expect(!allows(changedFrame))
        #expect(!allows(.init(window: visible.window, lifetime: UUID(), frame: visible.frame, visibility: .minimized)))
        #expect(!allows(.init(window: .init(pid: 42, birth: 18, number: 100), lifetime: visible.lifetime,
            frame: visible.frame, visibility: .minimized)))
        var hidden = minimized; hidden.hiddenSpaceID = 99
        #expect(!allows(hidden))
        for other in [StageWindowState.Visibility.parked, .orderedOut, .stageSpace] {
            var changed = visible; changed.visibility = other
            #expect(!allows(changed))
        }
        #expect(!StageWindowEngineHost.minimizationCueMatches(original: minimized, latest: minimized))
    }

    @Test func idleNoticeCapturesOnlyTheExactPreviouslyVisibleFocusedWholeSample() {
        let scope = StageGroupScope(display: UUID(), nativeSpace: UUID()), generation = UUID()
        let visible = StageWindowState(window: .init(pid: 42, birth: 17, number: 100), lifetime: UUID(),
            frame: .init(x: 120, y: 386, width: 250, height: 202), visibility: .visible)
        let intent = StageWindowMinimization(event: UUID(), window: visible.window, lifetime: visible.lifetime)
        func sample(_ state: StageWindowState, focus: NativeSpaceWindow?, foreign: StageGroupScope? = nil,
                    work: SurfaceRect = .init(x: 0, y: 31, width: 1024, height: 679)) -> StageWindowSample {
            .init(scope: scope, generation: generation, sequence: 25, workArea: work,
                windows: [state.window: state], focus: focus, nativeID: 12,
                foreignFocusScope: foreign, frontToBack: [state.window])
        }
        func allows(_ state: StageWindowSample, _ event: StageWindowMinimization? = nil) -> Bool {
            StageWindowEngineWitness.minimizationBaselineHasVisibleTarget(state, intent: event ?? intent)
        }
        let original = sample(visible, focus: visible.window)
        #expect(allows(original))
        var minimized = visible; minimized.visibility = .minimized
        #expect(!allows(sample(minimized, focus: nil)))
        #expect(!allows(sample(visible, focus: nil)))
        #expect(!allows(sample(visible, focus: .init(pid: 43, birth: 17, number: 101))))
        #expect(!allows(sample(visible, focus: visible.window, foreign: .init(display: UUID(), nativeSpace: UUID()))))
        var hidden = visible; hidden.hiddenSpaceID = 99
        #expect(!allows(sample(hidden, focus: visible.window)))
        #expect(!allows(original, .init(event: intent.event, window: visible.window, lifetime: UUID())))
        #expect(!allows(original, .init(event: intent.event, window: visible.window, lifetime: visible.lifetime, source: .physicalTransition)))
        #expect(!allows(sample(visible, focus: visible.window, work: .init(width: 0, height: 679))))
    }

    @Test func usableExpansionRetainsEveryPreviouslyUsablePoint() {
        let old = display()
        let expanded = display(usable: .init(x: 0, y: 31, width: 1024, height: 680))
        #expect(allows([old], [old]))
        #expect(allows([old], [expanded]))
        #expect(!allows([expanded], [old]))
        #expect(!allows([old], [display(usable: .init(x: 0, y: 32, width: 1024, height: 680))]))
        #expect(!allows([old], [display(usable: .init(x: 1, y: 31, width: 1023, height: 680))]))
    }

    @Test func physicalDisplayChangesCannotBecomeUsableAreaRevalidation() {
        let old = [display()]
        #expect(!allows(old, [display(frame: .init(x: 1, width: 1024, height: 768))]))
        #expect(!allows(old, [display(frame: .init(width: 1025, height: 768))]))
        #expect(!allows(old, [display(scale: 2)]))
        #expect(!allows(old, [display(rotation: 90)]))
        #expect(!allows(old, [display(id: "B")]))
        #expect(!allows(old, old, separate: false))
        #expect(!allows(old, []))
        #expect(!allows([], []))
        #expect(!allows(old, old + old))
    }

    @Test func invalidOrOutsideUsableGeometryIsRejectedOnEveryDisplay() {
        let old = display()
        #expect(!allows([old], [display(usable: nil)]))
        #expect(!allows([old], [display(usable: .init(x: 0, y: 31, width: 1024, height: 738))]))
        #expect(!allows([old], [display(usable: .init(x: -1, y: 31, width: 1025, height: 680))]))
        #expect(!allows([old], [display(usable: .init(x: 0, y: 31, width: .infinity, height: 680))]))
        let left = display(id: "B", frame: .init(x: -1024, width: 1024, height: 768))
        let leftExpanded = display(id: "B", frame: .init(x: -1024, width: 1024, height: 768),
            usable: .init(x: 0, y: 30, width: 1024, height: 680))
        #expect(allows([old, left], [old, leftExpanded]))
        #expect(!allows([old, left], [leftExpanded, old]))
        #expect(!allows([old, old], [old, old]))
    }

    private struct Context: Equatable {
        var revision: UInt64 = 1
        var navigation = UUID(), originalRegistration = UUID(), lifetime = UUID(), owner = UUID()
        var input: [UInt32] = [0, 0]
        var permitted = true
    }
    enum Revocation: CaseIterable, Sendable { case revision, navigation, input, originalRegistration, lifetime, owner, permission }

    @Test(arguments: Revocation.allCases)
    func aLateGoodOriginalReadCannotRecreateTheCapturedContext(_ change: Revocation) async {
        var context = Context()
        let captured = context
        var reads = 0
        let result = await IndependentStageMinimizeObserver.readTransitionCandidate(current: { context == captured }) {
            reads += 1
            await Task.yield()
            switch change {
            case .revision: context.revision += 1
            case .navigation: context.navigation = UUID()
            case .input: context.input[0] += 1
            case .originalRegistration: context.originalRegistration = UUID()
            case .lifetime: context.lifetime = UUID()
            case .owner: context.owner = UUID()
            case .permission: context.permitted = false
            }
            return true
        }
        #expect(reads == 1)
        #expect(!result)
    }

    @Test func revokedContextDoesNotIssueAProbeAndUnknownPhysicalStateDoesNotCreateACandidate() async {
        var reads = 0
        let revoked = await IndependentStageMinimizeObserver.readTransitionCandidate(current: { false }) {
            reads += 1; return true
        }
        #expect(!revoked && reads == 0)
        let unavailable = await IndependentStageMinimizeObserver.readTransitionCandidate(current: { true }) {
            reads += 1; await Task.yield(); return false
        }
        #expect(!unavailable && reads == 1)
        let candidate = await IndependentStageMinimizeObserver.readTransitionCandidate(current: { true }) {
            reads += 1; await Task.yield(); return true
        }
        #expect(candidate && reads == 2)
    }
}
