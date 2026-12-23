import AppKit
import Testing
@testable import NearpaneHost

@MainActor @Suite(.serialized)
struct DesktopPresentationPauseTests {
    @Test func privacyWinsOverExpiryAndPreservesOwnerVisibility() async throws {
        let controller = DesktopPresentationPause()
        var changes = 0
        controller.changed = { changes += 1 }
        #expect(controller.resumeTitle == nil)
        controller.pause(for: .zero)
        controller.togglePrivacy()
        #expect(controller.resumeTitle == "结束演示模式")
        let limit = ContinuousClock.now.advanced(by: .seconds(2))
        while controller.pausesAvoidance && ContinuousClock.now < limit { await Task.yield() }
        #expect(!controller.pausesAvoidance)
        #expect(controller.isActive && controller.isPrivate)
        controller.togglePrivacy()
        #expect(!controller.isActive && controller.resumeTitle == nil && changes == 4)
    }

    @Test func staleTimeoutCannotUndoReplacementOrManualResume() async {
        let controller = DesktopPresentationPause()
        var changes = 0
        controller.changed = { changes += 1 }
        controller.pause(for: .zero)
        controller.pause(for: nil)
        for _ in 0..<16 { await Task.yield() }
        #expect(controller.pausesAvoidance && changes == 2)
        #expect(controller.resumeTitle == "恢复侧栏与避让")
        controller.togglePrivacy()
        controller.togglePrivacy()
        #expect(controller.pausesAvoidance && !controller.isPrivate)
        controller.resumeSidebar()
        controller.resumeSidebar()
        #expect(!controller.isActive && changes == 5)
        #expect(controller.resumeTitle == nil)
    }
}
