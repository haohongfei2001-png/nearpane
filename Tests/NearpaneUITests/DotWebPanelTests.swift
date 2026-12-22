import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DotWebPanelTests {
    @Test func hidingShortcutSuspendsTheBoardWithoutDiscardingTheWebSession() async {
        @MainActor final class Recorder: DotPanelLifecycle {
            var events: [String] = []
            func hide() { events.append("hide") }
            func stop() { events.append("stop") }
        }
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let controller = EdgeWindowController(host: host)
        let renderer = Recorder()
        let panels = DisplayPanels(host: host, primary: controller, dotPanel: renderer, present: { _ in })
        defer { panels.stop(); controller.close(); host.stop() }
        for visible in [true, false, true] {
            let changed = await host.setShowsDotShortcut(visible)
            #expect(changed)
            panels.update(screens: [])
        }
        #expect(renderer.events == ["hide"])
        panels.setSuspended(true)
        #expect(renderer.events == ["hide", "hide"])
        panels.withdrawForTermination()
        #expect(renderer.events.last == "stop")
    }

    @Test func onlyUseBundledRendererAndRejectInvalidFrames() {
        #expect(DotChromiumPanel.executable(in: .main) == nil)
        for size in [CGSize(width: 127, height: 400), CGSize(width: 240, height: 95),
                     CGSize(width: 8200, height: 500), CGSize(width: 200, height: CGFloat.infinity)] {
            #expect(DotChromiumPanel.boardCommand(.init(origin: .zero, size: size), desktopTop: 900) == nil)
        }
    }

    @Test func oldBrowserSelectionCannotReenableExternalLaunch() throws {
        var config = HostConfiguration()
        config.showsDotShortcut = true
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        for old in [true, false] {
            json["dotUsesDefaultBrowser"] = old
            let decoded = try JSONDecoder().decode(HostConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
            #expect(decoded.showsDotShortcut)
            let saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
            #expect(saved["dotUsesDefaultBrowser"] == nil)
        }
    }

    @Test(arguments: [188.0, 240, 350, 480, 680])
    func frameTracksBoardWidthOnDisplaysLeftOfThePrimary(width: CGFloat) {
        let rect = CGRect(x: -width, y: 120, width: width, height: 540)
        #expect(DotChromiumPanel.boardCommand(rect, desktopTop: 900)
                == "board -\(Int(width)) 240 \(Int(width)) 540")
    }

    @Test func boardIsBoundedOnEveryEdgeAndDoesNotSpendAnOverflowSlot() throws {
        let id = DualSurfacePolicy.dot
        for edge in [SurfaceEdge.left, .right, .top, .bottom] {
            for column in [nil, SurfaceEdge.left, .right] {
                let horizontal = edge.isHorizontal && column == nil
                let w = horizontal ? 800.0 : 240
                let h = horizontal ? 300.0 : 540
                let layout = DualSurfaceLayout(width: w, height: h, settings: .init(), content: .full,
                    enabledModuleIDs: [], favoriteButtonCount: 0, activeModuleID: id,
                    showsDotShortcut: true, edge: edge, viewport: .init(width: w, height: h, column: column))
                let board = try #require(layout.buttonBoard)
                let rect = try #require(layout.content.frame(for: id))
                #expect(layout.activeModuleID == id && layout.overflowBoard == nil)
                #expect(rect.width >= 240 && rect.height >= 300)
                #expect(rect.x >= 0 && rect.y >= 0 && rect.x + rect.width <= layout.width &&
                        rect.y + rect.height <= layout.height)
                #expect(rect.x >= board.x + board.width || rect.y >= board.y + board.height ||
                        rect.x + rect.width <= board.x || rect.y + rect.height <= board.y)
            }
        }
        #expect(DotChromiumPanel.boardCommand(.init(x: -480, y: 90, width: 240, height: 540),
                                               desktopTop: 900) == "board -480 270 240 540")
        #expect(DotChromiumPanel.boardCommand(.zero, desktopTop: 900) == nil)
    }
}
