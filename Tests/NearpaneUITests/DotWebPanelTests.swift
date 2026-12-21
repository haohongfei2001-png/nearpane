import AppKit
import Testing
import WebKit
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DotWebPanelTests {
    @Test func desktopPreferenceIsResolvedAgainOnEveryOpen() {
        for desktop in [false, true] {
            for permission in [false, true] {
                let pid = DotPanelBridge.nativePID(desktopRunning: desktop, helpers: [42], trusted: permission)
                #expect(pid == (desktop && permission ? 42 : nil))
            }
        }
        #expect(DotPanelBridge.nativePID(desktopRunning: true, helpers: [], trusted: true) == nil)
        #expect(DotPanelBridge.nativePID(desktopRunning: true, helpers: [42, 43], trusted: true) == nil)
    }

    @Test func browserFallbackUsesOnlyTheOfficialURLAndResolvesOnEachPress() {
        var opened: [URL] = []
        var checks = 0
        let bridge = DotPanelBridge(resolveDesktop: { checks += 1; return nil }, launchBrowser: { url in
            opened.append(url)
            return true
        })
        bridge.toggle(from: nil, edge: .right, useBrowser: true)
        bridge.toggle(from: nil, edge: .left, useBrowser: true)
        #expect(checks == 2)
        #expect(bridge.webpage == nil)
        #expect(opened.map(\.absoluteString) == ["https://chatgpt.com/dots", "https://chatgpt.com/dots"])
    }

    @Test func webDestinationPersistsIndependentlyOfVisibility() async throws {
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        #expect(host.configuration.dotUsesDefaultBrowser)
        let chosen = await host.setDotUsesDefaultBrowser(false)
        let visible = await host.setShowsDotShortcut(true)
        let hidden = await host.setShowsDotShortcut(false)
        #expect(chosen && visible && hidden)
        #expect(!store.value.dotUsesDefaultBrowser && !store.value.showsDotShortcut)
        let data = try JSONEncoder().encode(store.value)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old.removeValue(forKey: "dotUsesDefaultBrowser")
        let legacy = try JSONDecoder().decode(HostConfiguration.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(legacy.dotUsesDefaultBrowser)
    }

    @Test func redirectsStayInTheExpectedLoginFlow() throws {
        for host in ["chatgpt.com", "auth.openai.com", "appleid.apple.com",
                     "accounts.google.com", "login.microsoftonline.com"] {
            let url = try #require(URL(string: "https://" + host + "/"))
            #expect(DotWebNavigation.destination(url, userLink: false) == .embedded)
        }
        for address in ["file:///tmp/test", "http://chatgpt.com", "javascript:void(0)",
                        "https://chatgpt.com:444/dots", "https://example.org@chatgpt.com/"] {
            let url = try #require(URL(string: address))
            #expect(DotWebNavigation.destination(url, userLink: true) == .blocked)
        }
        let other = try #require(URL(string: "https://chatgpt.com.example.org/"))
        #expect(DotWebNavigation.destination(other, userLink: false) == .blocked)
        #expect(DotWebNavigation.destination(other, userLink: true) == .external)
    }

    @Test(arguments: [188.0, 240, 350, 480, 680])
    func narrowRailsDoNotConstrainThePageOrCoverTheSelector(width: CGFloat) {
        let visible = CGRect(x: -1920, y: 30, width: 1920, height: 1050)
        for edge in SurfaceEdge.allCases {
            let board = CGRect(x: edge == .left ? visible.minX : -width,
                               y: edge == .bottom ? visible.maxY - 68 : 30, width: width, height: 68)
            let placement = DotPlacement(board: board, visible: visible, edge: edge)
            let rect = placement.webFrame()
            #expect(rect.width >= 420 && rect.width <= 560)
            #expect(visible.contains(rect))
            #expect(!rect.intersects(board))
            #expect(placement.webFrame(preferred: CGSize(width: 960, height: 700)).width == 960)
        }
    }

    @Test func smallScreensReduceHeightBeforeOverlappingTheButton() {
        let visible = CGRect(x: 0, y: 26, width: 660, height: 560)
        let board = CGRect(x: 420, y: 26, width: 240, height: 68)
        let placement = DotPlacement(board: board, visible: visible, edge: .right)
        let rect = placement.webFrame(preferred: CGSize(width: 960, height: 700))
        #expect(rect.width == 660 && rect.height == 484)
        #expect(rect.minY == board.maxY + 8)
        #expect(visible.contains(rect))
    }

    @Test func panelRetainsItsPersistentWebViewWhenHidden() async throws {
        _ = NSApplication.shared
        let page = DotWebPanel()
        defer { page.panel.close() }
        #expect(page.web.configuration.websiteDataStore.isPersistent)
        #expect(page.web.configuration.userContentController.userScripts.isEmpty)
        #expect(page.panel.canBecomeKey)
        #expect(page.panel.minSize.width == 350)
        #expect(page.panel.collectionBehavior.contains(.fullScreenAuxiliary))
        // Local markup only. No remote account, network or user data in this fixture.
        let view = page.web
        view.navigationDelegate = nil
        view.loadHTMLString("<input id='fixture' value='unsent draft'>", baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(5)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!view.isLoading)
        let area = DotPlacement(board: .init(x: 1290, y: 60, width: 240, height: 68),
                                visible: .init(x: 0, y: 30, width: 1540, height: 930), edge: .right)
        page.show(at: area)
        #expect(page.panel.isVisible)
        page.hide()
        #expect(!page.panel.isVisible)
        page.show(at: area)
        #expect(page.panel.isVisible && !view.isLoading)
        #expect(page.panel.frame.width == 420)
        page.hide()
        #expect(page.web === view)
        let draft = try await page.web.evaluateJavaScript("document.getElementById('fixture').value") as? String
        #expect(draft == "unsent draft")
    }
}
