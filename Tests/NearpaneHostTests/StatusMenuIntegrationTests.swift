import AppKit
import Testing
@testable import NearpaneHost

@MainActor @Suite(.serialized)
struct StatusMenuIntegrationTests {
    @Test func aDisplayedCommandCannotEndADifferentKindOfPause() throws {
        let host = HostAppDelegate()
        let menu = host.makeStatusMenu()
        let pause = host.presentationPause
        let surface = try #require(menu.item(withTitle: "侧栏最小化"))
        let minimize = try #require(surface.action)
        pause.pause(for: nil)
        host.menuNeedsUpdate(menu)
        let restore = try #require(menu.item(withTitle: "恢复侧栏与避让"))
        let resume = try #require(restore.action)
        #expect(!surface.isEnabled && surface.action == minimize)
        pause.togglePrivacy()
        // The menu was tracking the ordinary pause when privacy took over.
        _ = host.perform(resume)
        #expect(pause.isPrivate && pause.pausesAvoidance)
        _ = host.perform(minimize)
        #expect(pause.isPrivate && pause.pausesAvoidance)
        host.menuNeedsUpdate(menu)
        let endPresentation = try #require(menu.item(withTitle: "结束演示模式")?.action)
        _ = host.perform(endPresentation)
        #expect(!pause.isPrivate && pause.pausesAvoidance)
        _ = host.perform(endPresentation)
        #expect(!pause.isPrivate && pause.pausesAvoidance)
        host.menuNeedsUpdate(menu)
        _ = host.perform(try #require(restore.action))
        #expect(!pause.isActive)
        host.menuNeedsUpdate(menu)
        #expect(surface.action == minimize && surface.title == "侧栏最小化")
        #expect(surface.action != resume)
    }

    @Test func expiredResumeCannotDismissPresentation() async throws {
        let host = HostAppDelegate()
        let menu = host.makeStatusMenu()
        let pause = host.presentationPause
        pause.pause(for: .zero)
        host.menuNeedsUpdate(menu)
        let resume = try #require(menu.item(withTitle: "恢复侧栏与避让")?.action)
        pause.togglePrivacy()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while pause.pausesAvoidance && ContinuousClock.now < deadline { await Task.yield() }
        try #require(!pause.pausesAvoidance)
        _ = host.perform(resume)
        #expect(pause.isPrivate && pause.isActive)
        host.menuNeedsUpdate(menu)
        #expect(menu.items.filter { !$0.isHidden }.map(\.title) == ["结束演示模式", "退出 Nearpane"])
    }

    @Test func hostActionsAndPresentationRecoveryAreReachable() throws {
        let host = HostAppDelegate()
        let menu = host.makeStatusMenu()
        let actions = menu.items.filter { !$0.isSeparatorItem }
        #expect(actions.map(\.title) == ["打开 Nearpane", "设置", "侧栏最小化", "暂停侧栏与避让", "开始演示模式", "检查更新", "退出 Nearpane"])
        let presentation = host.presentationPause
        let application = NSMenu()
        host.installSurfaceCommands(in: application, at: 0)
        #expect(application.items.map(\.title) == Array(actions[2...4]).map(\.title))
        #expect(actions[3].submenu?.items.map(\.tag) == [900, 3600, 0])
        for item in actions.filter({ $0.submenu == nil }) + (actions[3].submenu?.items ?? []) {
            let target = try #require(item.target as? NSObject)
            let action = try #require(item.action)
            #expect(target.responds(to: action))
        }
        presentation.togglePrivacy()
        host.menuNeedsUpdate(menu)
        #expect(actions.filter { !$0.isHidden }.map(\.title) == ["结束演示模式", "退出 Nearpane"])
        let resume = actions[3]
        _ = host.perform(try #require(actions[4].action))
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
        #expect(!presentation.isActive && resume.submenu != nil && actions[2].title == "侧栏最小化")
    }
}
