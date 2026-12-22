import AppKit
import Testing
@testable import NearpaneHost

@MainActor @Suite(.serialized)
struct DesktopPresentationPauseTests {
    @Test func privacyWinsOverExpiryAndPreservesOwnerVisibility() async throws {
        let controller = DesktopPresentationPause()
        let menu = NSMenu()
        let settings = menu.addItem(withTitle: "设置", action: nil, keyEquivalent: "")
        let hidden = menu.addItem(withTitle: "不可见", action: nil, keyEquivalent: "")
        hidden.isHidden = true
        var changes = 0
        controller.install(in: menu) { changes += 1 }
        let quit = menu.addItem(withTitle: "退出", action: NSSelectorFromString("quit"), keyEquivalent: "")
        let privacy = menu.items[2], pause = menu.items[3]
        #expect(pause.submenu?.items.map(\.tag) == [15, 60, 0])
        controller.pause(for: .zero)
        controller.togglePrivacy()
        controller.refresh(menu, available: false)
        #expect(settings.isHidden && hidden.isHidden && pause.isHidden && !quit.isHidden)
        #expect(privacy.isEnabled && !privacy.isHidden && privacy.state == .on)
        let limit = ContinuousClock.now.advanced(by: .seconds(2))
        while controller.pausesAvoidance && ContinuousClock.now < limit { await Task.yield() }
        #expect(!controller.pausesAvoidance)
        #expect(controller.isActive && controller.isPrivate)
        controller.togglePrivacy()
        controller.refresh(menu, available: true)
        #expect(!controller.isActive && !settings.isHidden && hidden.isHidden && changes == 4)
        #expect(pause.submenu?.items.count == 3)
    }

    @Test func staleTimeoutCannotUndoReplacementOrManualResume() async {
        let controller = DesktopPresentationPause()
        let menu = NSMenu()
        var changes = 0
        controller.install(in: menu) { changes += 1 }
        controller.pause(for: .zero)
        controller.pause(for: nil)
        for _ in 0..<16 { await Task.yield() }
        controller.refresh(menu, available: true)
        controller.refresh(menu, available: true)
        #expect(controller.pausesAvoidance && changes == 2)
        #expect(menu.items[1].submenu?.items.count == 4)
        controller.togglePrivacy()
        controller.togglePrivacy()
        #expect(controller.pausesAvoidance && !controller.isPrivate)
        controller.resumeSidebar()
        controller.resumeSidebar()
        controller.refresh(menu, available: true)
        #expect(!controller.isActive && changes == 5)
        #expect(menu.items[1].submenu?.items.count == 3)
    }
}
