import ApplicationServices
import Testing
@testable import NearpaneUI

@MainActor struct NativeSplitMenuHandoffTests {
    // Identity tokens only: these tests never send AX messages or open a menu.
    private let windowItem = AXUIElementCreateApplication(71_001)
    private let windowMenu = AXUIElementCreateApplication(71_002)
    private let fullItem = AXUIElementCreateApplication(71_003)
    private let submenu = AXUIElementCreateApplication(71_004)
    private let otherItem = AXUIElementCreateApplication(71_005)

    private var selection: NativeSplitMenuHandoff.Selection {
        .init(windowItem: windowItem, windowMenu: windowMenu, fullItem: fullItem, submenu: submenu)
    }

    @Test func openingWindowMenuOnlyPreparesItsNativeCommandChain() {
        #expect(selection.action(for: windowMenu, notification: kAXMenuOpenedNotification) == .prepare)
        #expect(selection.action(for: windowItem, notification: kAXMenuItemSelectedNotification) == nil)
        #expect(selection.action(for: otherItem, notification: kAXMenuItemSelectedNotification) == nil)
        #expect(selection.action(for: otherItem, notification: kAXMenuOpenedNotification) == nil)
    }

    @Test func onlyOriginalFullScreenSelectionOrSubmenuOpeningHandsOff() {
        #expect(selection.action(for: fullItem, notification: kAXMenuItemSelectedNotification) == .handoff)
        #expect(selection.action(for: submenu, notification: kAXMenuOpenedNotification) == .handoff)
        #expect(selection.action(for: fullItem, notification: kAXMenuOpenedNotification) == nil)
        #expect(selection.action(for: submenu, notification: kAXMenuItemSelectedNotification) == nil)
    }

    @Test func closingParentDiscardsPreparationAndRebuiltMenuCannotUseOldChain() {
        #expect(selection.action(for: windowMenu, notification: kAXMenuClosedNotification) == .discard)
        #expect(selection.action(for: submenu, notification: kAXMenuClosedNotification) == nil)
        #expect(selection.matches(selection))
        let replacement = NativeSplitMenuHandoff.Selection(windowItem: windowItem, windowMenu: windowMenu,
                                                          fullItem: otherItem, submenu: submenu)
        #expect(!replacement.matches(selection))
        #expect(replacement.action(for: fullItem, notification: kAXMenuItemSelectedNotification) == nil)
    }

    @Test func cancellationNeedsOrdinaryHomeAcrossSeparateDirectoryObservations() {
        var state = NativeSplitResumeStability()
        // The existing operation's synchronous current checks may reuse its
        // settled observation, but each still reads the actual native state.
        let outcomes = [state.permits(.ordinary, observation: 100), state.permits(.ordinary, observation: 100),
                        state.permits(.ordinary, observation: 101), state.permits(.ordinary, observation: 101)]
        #expect(outcomes == [false, false, true, true])
    }

    @Test func nativeTransitionReopenedMenuOrMissingReadRevokesOrdinarySettlement() {
        var state = NativeSplitResumeStability()
        let outcomes = [state.permits(.ordinary, observation: 100), state.permits(.ordinary, observation: 101),
                        state.permits(.unavailable, observation: 102), state.permits(.ordinary, observation: 102),
                        state.permits(.ordinary, observation: 102), state.permits(.ordinary, observation: 103)]
        #expect(outcomes == [false, true, false, false, false, true])
    }

    @Test(arguments: [NativeSplitResumeStability.Source.minimized, .closed, .exited])
    func aPositiveEndOfTheOriginalSplitIntentDoesNotRetainItsHold(_ source: NativeSplitResumeStability.Source) {
        var state = NativeSplitResumeStability()
        let outcomes = [state.permits(.ordinary, observation: 100), state.permits(source, observation: 100),
                        state.permits(.unavailable, observation: 101)]
        #expect(outcomes == [false, true, false])
    }

    @Test func anOlderDirectoryCannotConfirmTheReturn() {
        var state = NativeSplitResumeStability()
        let outcomes = [state.permits(.ordinary, observation: 100), state.permits(.ordinary, observation: 99),
                        state.permits(.ordinary, observation: 99), state.permits(.ordinary, observation: 100)]
        #expect(outcomes == [false, false, false, true])
    }
}
