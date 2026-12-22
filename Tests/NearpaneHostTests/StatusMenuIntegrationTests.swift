import AppKit
import Testing
@testable import NearpaneHost

@MainActor @Suite(.serialized)
struct StatusMenuIntegrationTests {
    @Test func hostActionsAndPresentationRecoveryAreReachable() throws {
        let host = HostAppDelegate()
        let menu = host.makeStatusMenu()
        let actions = menu.items.filter { !$0.isSeparatorItem }
        #expect(actions.map(\.title) == ["打开 Nearpane", "设置", "侧栏最小化", "检查更新", "退出 Nearpane"])
        let presentation = host.presentationPause
        for item in actions {
            let target = try #require(item.target as? NSObject)
            let action = try #require(item.action)
            #expect(target.responds(to: action))
        }
        presentation.togglePrivacy()
        host.menuNeedsUpdate(menu)
        #expect(actions.filter { !$0.isHidden }.map(\.title) == ["结束演示模式", "退出 Nearpane"])
        let resume = actions[2]
        _ = host.perform(try #require(resume.action))
        host.menuNeedsUpdate(menu)
        #expect(!presentation.isActive && actions.allSatisfy { !$0.isHidden })
        presentation.pause(for: nil)
        host.menuNeedsUpdate(menu)
        #expect(resume.title == "恢复侧栏与避让" && resume.isEnabled)
        // Before the panels have mounted the real menu action queues the main
        // window. A normal pause stays in effect and never opens a resume alert.
        #expect(!host.pendingMainWindow)
        _ = host.perform(try #require(actions[0].action))
        #expect(host.pendingMainWindow && presentation.pausesAvoidance && !presentation.isPrivate)
        _ = host.perform(try #require(resume.action))
        host.menuNeedsUpdate(menu)
        #expect(!presentation.isActive && resume.title == "侧栏最小化")
    }
}
