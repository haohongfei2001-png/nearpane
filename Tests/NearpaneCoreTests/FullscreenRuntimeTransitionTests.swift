import Foundation
import NearpaneCore
import Testing

struct FullscreenRuntimeTransitionTests {
    let session = UUID()
    let window = ManagedWindowID(pid: 91, launch: 101, number: 12, element: UUID())
    var source: WorkspaceID { .native(session: session, scope: "display", record: "witnessed") }

    func sample(_ revision: UInt64, _ observation: DesktopFullscreenObservation,
                members: Set<ManagedWindowID> = [], until: Double = 120) -> FullscreenDisplaySample {
        .init(session: session, revision: revision, validUntil: until, observation: observation, ordinaryMembers: members)
    }

    func enter() -> FullscreenTransitionCoordinator {
        var state = FullscreenTransitionCoordinator()
        state.observe(sample(1, .ordinary(workspace: source), members: [window]), uptime: 100)
        state.observe(sample(2, .native(window: window)), uptime: 101)
        return state
    }

    @Test func activeAppPresentationCanOpenTheRailWithoutMakingAWindowWitness() {
        var state = FullscreenTransitionCoordinator()
        state.setAppPresentationOnly(true)
        #expect(state.presentsOwnTools && !state.toolsOpen)
        #expect(state.phase == .ordinary && state.displayedWindow == nil && !state.permitsTool(at: 100))
        state.openOwnTools()
        let generation = state.selectionGeneration
        state.observe(nil, uptime: 101)
        state.setAppPresentationOnly(true)
        #expect(state.toolsOpen && state.selectionGeneration == generation)
        state.setAppPresentationOnly(false)
        #expect(!state.toolsOpen && !state.presentsOwnTools && state.selectionGeneration != generation)
        #expect(state.origin == nil && state.returnEvidence == .none)

        state.setAppPresentationOnly(true)
        state.openOwnTools()
        state.invalidatePresentation()
        #expect(!state.presentsOwnTools && !state.toolsOpen)
        state.setAppPresentationOnly(true)
        state.openOwnTools()
        state.observe(sample(1, .native(window: window)), uptime: 102)
        state.setAppPresentationOnly(false)
        #expect(state.toolsOpen && state.phase == .native && state.permitsTool(at: 103))
        state.observe(sample(2, .ordinary(workspace: source), members: [window]), uptime: 104)
        #expect(!state.presentsOwnTools && state.returnEvidence == .unconfirmedSource)
    }

    @Test func unavailableFirstReadDoesNotSuppressOrdinaryToolsOrReleaseKnownFullscreen() {
        var fresh = FullscreenTransitionCoordinator()
        let firstUnavailable = fresh.observe(nil, uptime: 100)
        #expect(!firstUnavailable)
        #expect(fresh.phase == .ordinary && !fresh.permitsTool(at: 100))
        let firstUnknown = fresh.observe(sample(1, .unknown), uptime: 101)
        #expect(!firstUnknown)
        #expect(fresh.phase == .ordinary && !fresh.toolsOpen)

        // A reader gap preserves the current presentation until its existing
        // deadline. An actual permission/session loss invalidates it explicitly.
        var native = enter()
        native.clickStatusStrip()
        let nativeUnavailable = native.observe(nil, uptime: 102)
        #expect(!nativeUnavailable)
        #expect(native.phase == .native && native.toolsOpen && native.permitsTool(at: 102))
        let nativeUnknown = native.observe(sample(3, .unknown), uptime: 103)
        #expect(!nativeUnknown)
        #expect(native.phase == .native && native.toolsOpen)
        native.invalidatePresentation()
        #expect(!native.toolsOpen && !native.permitsTool(at: 103))
    }

    @Test func toolSelectionIsExplicitAndOnlyAnIntactReturnEmitsASingleSourceWitness() {
        var state = enter()
        #expect(!state.toolsOpen && state.permitsTool(at: 101))
        state.clickStatusStrip()
        #expect(state.toolsOpen)
        let ordinary = sample(3, .ordinary(workspace: source), members: [window])
        let accepted = state.observe(ordinary, uptime: 105)
        #expect(accepted && state.phase == .ordinary && !state.toolsOpen)
        #expect(state.returnEvidence == .witnessedSource)
        let replay = state.observe(ordinary, uptime: 106)
        #expect(!replay)
        state.observe(sample(4, .ordinary(workspace: source), members: [window]), uptime: 106)
        #expect(state.returnEvidence == .none)
        state.observe(sample(5, .native(window: window)), uptime: 107)
        #expect(state.phase == .native && !state.toolsOpen)
    }

    @Test func transientReaderGapsKeepTheExpandedSurfaceWithoutExtendingItsDeadline() {
        var state = enter()
        state.clickStatusStrip()
        let presentation = state.selectionGeneration
        state.observe(sample(3, .unknown, until: 300), uptime: 103)
        state.observe(nil, uptime: 104)
        #expect(state.toolsOpen && state.selectionGeneration == presentation)
        #expect(state.permitsTool(at: 119))
        #expect(!state.permitsTool(at: 120))
        state.observe(nil, uptime: 120)
        #expect(!state.toolsOpen && state.displayedWindow == nil)
        // The next positively known fullscreen starts collapsed.
        state.observe(sample(4, .native(window: window), until: 140), uptime: 121)
        #expect(state.permitsTool(at: 121) && !state.toolsOpen)
    }

    @Test func expiredExternalObservationLeavesAnOwnedRailThatCanStayExplicitlyOpen() {
        var state = enter()
        state.clickStatusStrip()
        let original = state.selectionGeneration
        state.observe(nil, uptime: 121)
        #expect(state.presentsOwnTools && !state.toolsOpen && !state.permitsTool(at: 121))
        #expect(state.selectionGeneration != original && state.displayedWindow == nil)

        state.openOwnTools()
        let reopened = state.selectionGeneration
        state.observe(sample(3, .unknown, until: 140), uptime: 122)
        state.observe(nil, uptime: 123)
        state.observe(sample(4, .native(window: window), until: 120), uptime: 124)
        #expect(state.toolsOpen && state.selectionGeneration == reopened)
        #expect(!state.permitsTool(at: 124) && state.returnEvidence == .none)

        // A fresh native observation does not discard work explicitly resumed
        // from the own-tools rail, nor recreate the interrupted return witness.
        state.observe(sample(5, .native(window: window), until: 145), uptime: 125)
        #expect(state.toolsOpen && state.selectionGeneration == reopened)
        #expect(state.permitsTool(at: 125))
        state.observe(sample(6, .ordinary(workspace: source), members: [window], until: 145), uptime: 126)
        #expect(state.phase == .ordinary && !state.toolsOpen && !state.presentsOwnTools)
        #expect(state.returnEvidence == .unconfirmedSource)
    }

    @Test func resumedUnknownDesktopKeepsOwnToolsButCannotReuseAnOldWindowWitness() {
        var state = enter()
        state.clickStatusStrip()
        state.invalidatePresentation()
        #expect(state.presentsOwnTools && !state.toolsOpen && !state.permitsTool(at: 102))
        state.openOwnTools()
        let generation = state.selectionGeneration
        state.observe(sample(3, .unknown), uptime: 103)
        state.observe(nil, uptime: 104)
        #expect(state.toolsOpen && state.selectionGeneration == generation)
        #expect(state.displayedWindow == nil && state.returnEvidence == .none)
        // A real lock/topology boundary still closes the expanded surface.
        state.invalidatePresentation()
        #expect(!state.toolsOpen && state.selectionGeneration != generation)
        state.observe(sample(4, .ordinary(workspace: source), members: [window]), uptime: 105)
        #expect(state.phase == .ordinary && state.returnEvidence == .unconfirmedSource)
    }

    @Test func ownOrdinaryWindowRestoresPresentationWithoutInventingSpaceOrReturnEvidence() {
        var state = enter()
        state.openOwnTools()
        state.restoreOwnOrdinaryPresentation()
        #expect(state.phase == .ordinary && !state.presentsOwnTools && !state.toolsOpen)
        #expect(state.displayedWindow == nil && state.origin == nil && state.returnEvidence == .none)
        let replayed = state.observe(sample(2, .native(window: window)), uptime: 102)
        #expect(!replayed && state.phase == .ordinary)
        state.observe(sample(3, .native(window: window)), uptime: 103)
        #expect(state.presentsOwnTools && !state.toolsOpen && state.permitsTool(at: 103))
        state.observe(sample(4, .ordinary(workspace: source), members: [window]), uptime: 104)
        #expect(state.returnEvidence == .unconfirmedSource)
    }

    @Test func lockedUnknownExpiredAndReplacedWitnessesCannotRestoreThePreviousLayout() {
        for cause in ["lock", "unknown", "expired", "same-number-new-AX", "same-number-new-PID-generation"] {
            var state = enter()
            state.clickStatusStrip()
            var returned = window
            let t: Double
            switch cause {
            case "lock":
                state.invalidatePresentation(); t = 104
            case "unknown":
                state.observe(sample(3, .unknown), uptime: 103); t = 104
            case "expired":
                t = 121 // no intermediate timer notification
            default:
                returned = .init(pid: window.pid, launch: cause.hasSuffix("generation") ? 102 : 101,
                    number: window.number, element: UUID())
                state.observe(sample(3, .native(window: returned)), uptime: 103); t = 104
            }
            let accepted = state.observe(sample(4, .ordinary(workspace: source), members: [returned], until: 130), uptime: t)
            #expect(accepted && state.phase == .ordinary && !state.toolsOpen)
            #expect(state.returnEvidence == .unconfirmedSource)
        }
    }

    @Test func closedMemberOtherWorkspaceVirtualOrMissingSourceCannotManufactureAReturn() {
        let other = WorkspaceID.native(session: session, scope: "display", record: "elsewhere")
        let returns: [(WorkspaceID, Set<ManagedWindowID>)] = [(source, []), (other, [window]), (.virtual(UUID()), [window])]
        for (workspace, members) in returns {
            var state = enter()
            state.observe(sample(3, .ordinary(workspace: workspace), members: members), uptime: 105)
            #expect(state.returnEvidence == .unconfirmedSource)
        }
        var fresh = FullscreenTransitionCoordinator()
        fresh.observe(sample(1, .native(window: window)), uptime: 101)
        fresh.observe(sample(2, .ordinary(workspace: source), members: [window]), uptime: 102)
        #expect(fresh.returnEvidence == .unconfirmedSource)
    }

    @Test func lateAndDuplicateReadCannotReopenOrSignalAnOrdinaryDesktop() {
        var state = enter()
        state.clickStatusStrip()
        let old = state.observe(sample(1, .ordinary(workspace: source), members: [window]), uptime: 101)
        let duplicate = state.observe(sample(2, .ordinary(workspace: nil)), uptime: 102)
        let foreign = state.observe(.init(session: UUID(), revision: 7, validUntil: 115,
            observation: .ordinary(workspace: nil)), uptime: 103)
        #expect(!old && !duplicate && !foreign && state.toolsOpen)
        state.invalidatePresentation()
        let replay = state.observe(sample(2, .native(window: window)), uptime: 104)
        state.clickStatusStrip()
        #expect(!replay && !state.toolsOpen && !state.permitsTool(at: 104))
        state.observe(sample(4, .native(window: window)), uptime: 105)
        #expect(!state.toolsOpen && state.permitsTool(at: 105))
    }
}
