import ApplicationServices
import Foundation
import Testing
@testable import NearpaneUI

struct IndependentStageMinimizeObserverTests {
    private let window = DesktopWindowKey(pid: 42, birth: 17, number: 100)
    private let sibling = DesktopWindowKey(pid: 42, birth: 17, number: 101)

    @MainActor @Test(arguments: ["same", "sameAXIdentity", "receiver", "lifetime", "birth", "number"])
    func subscriptionReuseKeepsTheOriginalReceiverAndWindowLifetime(_ change: String) {
        typealias Target = IndependentStageMinimizeObserver.Target
        let receiver = AXUIElementCreateApplication(window.pid), lifetime = UUID()
        let original = Target(key: window, lifetime: lifetime, element: receiver)
        let changedKey = DesktopWindowKey(pid: window.pid, birth: change == "birth" ? window.birth + 1 : window.birth,
            number: change == "number" ? window.number + 1 : window.number)
        let changedReceiver = change == "sameAXIdentity" ? AXUIElementCreateApplication(window.pid) :
            (change == "receiver" ? AXUIElementCreateApplication(window.pid + 1) : receiver)
        let next = Target(key: changedKey, lifetime: change == "lifetime" ? UUID() : lifetime, element: changedReceiver)
        let registered = IndependentStageMinimizeObserver.admitted([original], ownPID: 1)
        let requested = IndependentStageMinimizeObserver.admitted([next], ownPID: 1)
        #expect(registered[window.pid]?[window] == original)
        #expect((registered == requested) == (change == "same" || change == "sameAXIdentity"))
    }

    @MainActor @Test(arguments: ["same", "receiver", "lifetime", "birth"])
    func conflictingOriginalReceiversAreNotCollapsedIntoOneSubscription(_ change: String) {
        typealias Target = IndependentStageMinimizeObserver.Target
        let receiver = AXUIElementCreateApplication(window.pid), lifetime = UUID()
        let original = Target(key: window, lifetime: lifetime, element: receiver)
        let nextKey = DesktopWindowKey(pid: window.pid, birth: change == "birth" ? window.birth + 1 : window.birth,
                                      number: window.number)
        let next = Target(key: nextKey, lifetime: change == "lifetime" ? UUID() : lifetime,
                          element: change == "receiver" ? AXUIElementCreateApplication(window.pid + 1) : receiver)
        let valid = IndependentStageMinimizeObserver.admitted([original], ownPID: 1)
        let requested = IndependentStageMinimizeObserver.admitted([original, next], ownPID: 1)
        #expect((requested == valid) == (change == "same"))
        #expect(requested.isEmpty == (change != "same"))
    }

    @MainActor @Test(arguments: ["new", "existing", "duplicate", "wrongPID", "wrongBirth", "noBaseline"])
    func applicationCreationNoticesKeepTheirOriginalProcessAndPreexistingInventory(_ change: String) {
        let created = DesktopWindowKey(pid: change == "wrongPID" ? 43 : window.pid,
            birth: change == "wrongBirth" ? 18 : window.birth, number: 102)
        let old: Set<UInt32>? = change == "noBaseline" ? nil : (change == "existing" ? [100, 101, 102] : [100, 101])
        let seen: Set<UInt32> = change == "duplicate" ? [102] : []
        #expect(IndependentStageMinimizeObserver.acceptsCreatedWindow(created, registered: [window, sibling],
            existing: old, seen: seen) == (change == "new"))
    }

    @MainActor @Test(arguments: ["nonordinary", "ordinary", "unavailable", "identityChangedBeforeRead", "identityChangedDuringRead"])
    func onlyAnExplicitNonordinaryRoleFromTheSameOriginalDismissesCreation(_ change: String) {
        enum ReadFailure: Error { case unavailable }
        var current = change != "identityChangedBeforeRead", reads = 0
        let dismissed = IndependentStageMinimizeObserver.confirmsNonordinaryCreation(current: { current }) {
            reads += 1
            if change == "unavailable" { throw ReadFailure.unavailable }
            if change == "identityChangedDuringRead" { current = false }
            return change == "ordinary"
        }
        #expect(dismissed == (change == "nonordinary"))
        #expect(reads == (change == "identityChangedBeforeRead" ? 0 : 1))
    }

    @MainActor @Test(arguments: ["current", "detachedBeforeRead", "detachedDuringRead", "notFullScreen"])
    func environmentHandoffNeedsARealFullScreenReadFromTheStillRetainedOriginal(_ change: String) {
        let original = AXUIElementCreateApplication(window.pid)
        let transition = NativeSplitMenuHandoff(key: window, source: original, selection: nil)
        var retained = change != "detachedBeforeRead", reads = 0
        let result = IndependentStageMinimizeObserver.readFullScreenTransition(current: { retained }) {
            reads += 1
            if change == "detachedDuringRead" { retained = false }
            return change == "notFullScreen" ? nil : transition
        }
        let expectedReads = change == "detachedBeforeRead" ? 0 : 1
        let matchedOriginal = result.map { $0.key == window && CFEqual($0.source, original) && $0.selection == nil } ?? false
        #expect(reads == expectedReads)
        #expect(matchedOriginal == (change == "current"))
    }

    @Test func preexistingMinimizedWindowsNeverBecomeARequest() {
        var order = IndependentStageMinimizeOrder()
        let snapshot = order.observe(window, event: .snapshot, minimized: true, onscreen: false)
        let notice = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        #expect(!snapshot && !notice)
    }

    @Test func aYellowButtonEventActsOnlyOnThePreviouslyVisibleExactWindow() {
        var order = IndependentStageMinimizeOrder()
        let visible = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        let unrelated = order.observe(sibling, event: .miniaturized, minimized: true, onscreen: false)
        let first = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        let duplicate = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        #expect(!visible && !unrelated && first && !duplicate)
    }

    @Test func aCatalogReadCannotConsumeThePendingNativeEvent() {
        var order = IndependentStageMinimizeOrder()
        _ = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        let snapshot = order.observe(window, event: .snapshot, minimized: true, onscreen: false)
        let notice = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        #expect(!snapshot && notice)
    }

    @Test func clearingMinimizationInHiddenSpaceDoesNotRearmTheWindow() {
        var order = IndependentStageMinimizeOrder()
        _ = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        let first = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        let clearedWhileHidden = order.observe(window, event: .deminiaturized, minimized: false, onscreen: false)
        let repeatedWhileHidden = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        _ = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        let afterVisibleRestore = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        #expect(first && !clearedWhileHidden && !repeatedWhileHidden && afterVisibleRestore)
    }

    @Test func delayedMiniNoticeAfterRestoreCannotHideAVisibleWindow() {
        var order = IndependentStageMinimizeOrder()
        _ = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        let restored = order.observe(window, event: .miniaturized, minimized: false, onscreen: true)
        let animation = order.observe(window, event: .miniaturized, minimized: true, onscreen: true)
        #expect(!restored && !animation)
    }

    @Test func closedOrReplacedIdentityLosesItsPriorObservation() {
        var order = IndependentStageMinimizeOrder()
        _ = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        order.remove(window)
        let removed = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        let replacement = DesktopWindowKey(pid: window.pid, birth: window.birth + 1, number: window.number)
        _ = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        order.retain([replacement])
        let previous = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        let replaced = order.observe(replacement, event: .miniaturized, minimized: true, onscreen: false)
        #expect(!removed && !previous && !replaced)
    }

    @MainActor @Test(arguments: ["complete", "opening-window", "opening-focus", "closing-window", "closing-focus", "expired"])
    func idleFocuslessCueRequiresTwoCurrentOriginalObservations(_ boundary: String) {
        var windows = 0, focuses = 0
        let confirmed = IndependentStageMinimizeObserver.confirmsFocuslessMinimization(current: {
            boundary != "expired" || focuses < 2
        }, originalIsMinimized: {
            windows += 1
            return boundary != (windows == 1 ? "opening-window" : "closing-window")
        }, originalOwnerIsFocusless: {
            focuses += 1
            return boundary != (focuses == 1 ? "opening-focus" : "closing-focus")
        })
        #expect(confirmed == (boundary == "complete"))
        #expect(windows <= 2 && focuses <= 2)
        if boundary == "opening-window" { #expect(windows == 1 && focuses == 0) }
        if boundary == "opening-focus" { #expect(windows == 1 && focuses == 1) }
    }

    @Test func onlyConfirmedWholeStateTransitionConsumesTheOriginalVisibleArm() {
        var order = IndependentStageMinimizeOrder()
        _ = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        _ = order.observe(window, event: .snapshot, minimized: true, onscreen: false)
        #expect(order.hasVisibleOriginal(window))
        #expect(!order.hasVisibleOriginal(sibling))
        order.confirmPhysicalTransition(window)
        #expect(!order.hasVisibleOriginal(window))
        let repeatedNotice = order.observe(window, event: .miniaturized, minimized: true, onscreen: false)
        #expect(!repeatedNotice)
        // SHOW must be physically witnessed again before another transition.
        _ = order.observe(window, event: .deminiaturized, minimized: false, onscreen: false)
        #expect(!order.hasVisibleOriginal(window))
        _ = order.observe(window, event: .snapshot, minimized: false, onscreen: true)
        #expect(order.hasVisibleOriginal(window))
    }
}
