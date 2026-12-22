import AppKit
import Testing
@testable import NearpaneHost

@MainActor @Suite(.serialized)
struct StatusMenuIntegrationTests {
    @Test func hostActionsAndPresentationRecoveryAreReachable() throws {
        let host = HostAppDelegate()
        let menu = host.makeStatusMenu()
        let actions = menu.items.filter { !$0.isSeparatorItem }
        #expect(actions.map(\.title) == ["打开 Nearpane", "设置", "侧栏最小化", "演示模式", "暂停侧栏与避让",
                                        "数据与存储…", "使用帮助", "启动诊断…", "检查更新", "退出 Nearpane"])
        let presentation = try #require(menu.item(withTitle: "演示模式")?.target as? DesktopPresentationPause)
        let pause = try #require(menu.item(withTitle: "暂停侧栏与避让")?.submenu)
        #expect(pause.items.map(\.tag) == [15, 60, 0])
        for item in (actions.filter { !$0.hasSubmenu } + pause.items) {
            let target = try #require(item.target as? NSObject)
            let action = try #require(item.action)
            #expect(target.responds(to: action))
        }
        presentation.togglePrivacy()
        host.menuNeedsUpdate(menu)
        #expect(actions.filter { !$0.isHidden }.map(\.title) == ["结束演示模式", "退出 Nearpane"])
        presentation.togglePrivacy()
        host.menuNeedsUpdate(menu)
        #expect(actions.allSatisfy { !$0.isHidden })
    }
}
