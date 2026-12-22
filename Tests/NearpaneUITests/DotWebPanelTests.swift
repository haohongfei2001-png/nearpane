import AppKit
import Testing
import WebKit
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DotWebPanelTests {
    @Test func optionalChromiumHostKeepsPlacementAndUsesOnlyBundleOptIn() throws {
        let board = CGRect(x: -240, y: 30, width: 240, height: 68)
        let visible = CGRect(x: -1540, y: 30, width: 1540, height: 930)
        let placement = DotPlacement(board: board, visible: visible, edge: .right)
        #expect(DotChromiumPanel.command(at: placement) == "show -420 106 420 700")
        #expect(DotChromiumPanel.command(at: nil) == "show")
        // An ordinary Swift test process has no bundled Chromium.
        #expect(DotChromiumPanel.executable(in: .main) == nil)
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

    @Test func missingDesktopUsesOneEmbeddedPanelAndRechecksOnOpen() async throws {
        _ = NSApplication.shared
        let page = DotWebPanel()
        defer { page.panel.close() }
        page.web.navigationDelegate = nil
        page.web.loadHTMLString("<p>Nearpane local fixture</p>", baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(5)
        while page.web.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(page.web.url != nil)
        var checks = 0
        var creations = 0
        let bridge = DotPanelBridge(resolveDesktop: { checks += 1; return nil }, makeWebPanel: {
            creations += 1
            return page
        })
        bridge.toggle(from: nil, edge: .right)
        #expect(page.panel.isVisible && bridge.webpage === page)
        bridge.toggle(from: nil, edge: .right)
        #expect(!page.panel.isVisible && checks == 1)
        bridge.toggle(from: nil, edge: .right)
        #expect(page.panel.isVisible && checks == 2 && creations == 1)
        bridge.dismiss(discard: true)
        #expect(bridge.webpage == nil && !page.panel.isVisible)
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

    @Test func redirectsStayInTheExpectedLoginFlow() throws {
        for host in ["chatgpt.com", "auth.openai.com", "appleid.apple.com",
                     "accounts.google.com", "login.microsoftonline.com"] {
            let url = try #require(URL(string: "https://" + host + "/"))
            #expect(DotWebNavigation.destination(url) == .embedded)
        }
        for address in ["file:///tmp/test", "http://chatgpt.com", "javascript:void(0)",
                        "https://chatgpt.com:444/dots", "https://example.org@chatgpt.com/"] {
            let url = try #require(URL(string: address))
            #expect(DotWebNavigation.destination(url) == .blocked)
        }
        let other = try #require(URL(string: "https://chatgpt.com.example.org/"))
        #expect(DotWebNavigation.destination(other) == .blocked)
        #expect(DotWebNavigation.destination(DotWebNavigation.home) == .embedded)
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

    @Test func signInPopupPreservesTheOpenerAndReturnsToTheSamePage() async throws {
        _ = NSApplication.shared
        let page = DotWebPanel()
        defer { page.stop(); page.panel.close() }
        let parent = page.web
        // Offline markup with no network subresources or real account. Only
        // this fixture permits a programmatic popup in place of a user click.
        parent.configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let html = """
        <html><head><meta http-equiv="Content-Security-Policy"
        content="default-src 'none'; script-src 'unsafe-inline'"></head>
        <body>Local opener</body></html>
        """
        parent.loadHTMLString(html, baseURL: URL(string: "https://auth.openai.com/"))
        let deadline = ContinuousClock.now + .seconds(6)
        while parent.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(!parent.isLoading)
        _ = try await parent.evaluateJavaScript("window.sample = window.open('about:blank'); !!window.sample")
        while (page.popup == nil || page.popup?.isLoading == true) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let popup = try #require(page.popup)
        let hasOpener = try await popup.evaluateJavaScript("!!window.opener") as? Bool
        #expect(hasOpener == true)
        #expect(popup.configuration.websiteDataStore === parent.configuration.websiteDataStore)
        #expect(parent.isHidden && !popup.isHidden)
        let refresh = try #require(page.panel.titlebarAccessoryViewControllers
            .flatMap { $0.view.subviews }.compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == "nearpane-dot-refresh" })
        #expect(refresh.isHidden)
        page.show(at: nil)
        page.hide()
        page.show(at: nil)
        #expect(page.popup === popup && parent.isHidden && !popup.isHidden)
        // Even an already queued refresh action must not cancel the login.
        let action = try #require(refresh.action)
        _ = NSApp.sendAction(action, to: refresh.target, from: refresh)
        #expect(page.popup === popup && parent.isHidden)
        let keptOpener = try await popup.evaluateJavaScript("!!window.opener") as? Bool
        #expect(keptOpener == true)
        _ = try await popup.evaluateJavaScript("window.close(); true")
        while page.popup != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(page.popup == nil && !parent.isHidden)
        #expect(page.web === parent && !refresh.isHidden)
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
