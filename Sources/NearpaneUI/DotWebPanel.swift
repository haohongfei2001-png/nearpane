import AppKit
import WebKit
import NearpaneCore

/// Top-level navigation stays inside Nearpane, including sign-in popups.
enum DotWebNavigation {
    static let home = URL(string: "https://chatgpt.com/dots")!
    enum Destination { case embedded, blocked }

    static func destination(_ url: URL) -> Destination {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return .blocked }
        switch host {
        case "chatgpt.com", "www.chatgpt.com", "auth.openai.com", "auth0.openai.com",
             "auth.chatgpt.com", "accounts.google.com", "appleid.apple.com",
             "account.apple.com", "login.live.com", "login.microsoftonline.com":
            return .embedded
        default: return .blocked
        }
    }
}

extension DotPlacement {
    /// The web layout needs room for the composer even on a 240 pt rail.
    /// Prefer the space below the board. A short screen can use the side.
    func webFrame(preferred: CGSize? = nil) -> CGRect {
        let width = min(visible.width, preferred?.width ?? min(560, max(420, board.width)))
        let height = min(visible.height, preferred?.height ?? 700)
        let size = CGSize(width: width, height: height)
        if let point = origin(for: size) { return CGRect(origin: point, size: size) }
        let room = max(visible.maxY - board.maxY, board.minY - visible.minY) - DualSurfacePolicy.boardGap
        if room >= 320 {
            let reduced = CGSize(width: width, height: min(height, room))
            if let point = origin(for: reduced) { return CGRect(origin: point, size: reduced) }
        }
        return CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
    }
}

@MainActor final class DotWebPanel: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    let panel: NSPanel
    let web: WKWebView
    private let status = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let back = NSButton()
    private var userSize: CGSize?
    private var observingBack: NSKeyValueObservation?
    private var processExited = false
    private(set) var popup: WKWebView?
    private var active: WKWebView { popup ?? web }
    private let refreshPage = NSButton()
    private let closePopup = NSButton()

    override init() {
        let config = WKWebViewConfiguration()
        // Keep the same persistent WebKit store across launches. WebKit owns
        // sign-in data and expiry. Never import, export or replay credentials.
        config.websiteDataStore = .default()
        web = WKWebView(frame: .zero, configuration: config)
        panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 420, height: 660),
                        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        super.init()
        panel.title = "dot"
        panel.identifier = .init("nearpane-dot-web")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.minSize = CGSize(width: 350, height: 320)
        panel.delegate = self
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.setAccessibilityIdentifier("nearpane-dot-web-content")
        let controls = NSStackView()
        controls.spacing = 8
        let actions: [(NSButton, String, String, Selector)] = [
            (back, "chevron.backward", "后退", #selector(previous)),
            (NSButton(), "bubble.left", "回到 dot", #selector(home)),
            (refreshPage, "arrow.clockwise", "重新载入", #selector(refresh)),
            (NSButton(), "arrow.left.and.right", "切换宽度", #selector(widen)),
            (closePopup, "xmark.circle", "关闭弹窗并返回", #selector(endPopup))
        ]
        for (button, symbol, title, action) in actions {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.target = self
            button.action = action
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.widthAnchor.constraint(equalToConstant: 25).isActive = true
            controls.addArrangedSubview(button)
        }
        refreshPage.setAccessibilityIdentifier("nearpane-dot-refresh")
        closePopup.isHidden = true
        back.isEnabled = false
        observingBack = web.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.back.isEnabled = self.popup == nil && self.web.canGoBack
            }
        }
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        controls.addArrangedSubview(progress)
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .right
        accessory.view = controls
        controls.frame.size = NSSize(width: 200, height: 26)
        panel.addTitlebarAccessoryViewController(accessory)
        status.isHidden = true
        status.alignment = .center
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        let root = NSView()
        panel.contentView = root
        for view in [web, status] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: root.topAnchor), web.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: root.leadingAnchor), web.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            status.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24)
        ])
    }

    func show(at placement: DotPlacement?) {
        if let placement, let top = NSScreen.screens.first?.frame.maxY {
            let target = placement.webFrame(preferred: userSize)
            panel.setFrame(CGRect(x: target.minX, y: top - target.maxY,
                                  width: target.width, height: target.height), display: false)
        } else { panel.center() }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(active)
        // A login popup owns the foreground until it closes. Its opener may
        // still be navigating when the user returns from device confirmation.
        guard popup == nil else { return }
        if web.url == nil && !web.isLoading { home() }
        else if processExited { refresh() }
    }

    func hide() { panel.orderOut(nil) }

    func stop() {
        hide()
        endPopup()
        web.stopLoading()
    }

    func windowDidEndLiveResize(_ notification: Notification) { userSize = panel.frame.size }

    @objc private func widen() {
        guard let screen = panel.screen else { return }
        let bounds = screen.visibleFrame
        var rect = panel.frame
        let width = min(bounds.width, rect.width < 720 ? 960 : 420)
        let x = rect.midX > bounds.midX ? rect.maxX - width : rect.minX
        rect.origin.x = max(bounds.minX, min(x, bounds.maxX - width))
        rect.size.width = width
        userSize = rect.size
        panel.setFrame(rect, display: true)
    }

    @objc private func previous() { web.goBack() }
    @objc func home() {
        endPopup()
        web.load(URLRequest(url: DotWebNavigation.home))
    }
    @objc private func refresh() {
        // Do not dismiss an active sign-in or replay a provider form.
        guard popup == nil else { return }
        if web.url == nil || !status.isHidden { home() }
        else { web.reload() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.absoluteString == "about:blank", webView === popup || action.targetFrame == nil {
            decisionHandler(.allow)
            return
        }
        guard DotWebNavigation.destination(url) == .embedded else {
            decisionHandler(.cancel)
            if webView === active && action.targetFrame != nil && action.navigationType != .linkActivated {
                failed("此页面不在 dot 的登录范围内。请关闭弹窗或返回 dot 后重试。")
            } else { NSSound.beep() }
            return
        }
        // Targetless navigations must reach createWebViewWith. Replaying
        // their request on the opener would discard its sign-in context.
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard webView === web, popup == nil, action.targetFrame == nil,
              let origin = action.sourceFrame.request.url,
              DotWebNavigation.destination(origin) == .embedded,
              let url = action.request.url,
              url.absoluteString == "about:blank" || DotWebNavigation.destination(url) == .embedded,
              let root = panel.contentView else { return nil }
        // Use the exact configuration supplied by WebKit, preserving opener,
        // postMessage and the website data store for the provider's callback.
        let child = WKWebView(frame: root.bounds, configuration: configuration)
        child.autoresizingMask = [.width, .height]
        child.navigationDelegate = self
        child.uiDelegate = self
        popup = child
        refreshPage.isHidden = true
        closePopup.isHidden = false
        back.isEnabled = false
        root.addSubview(child, positioned: .below, relativeTo: status)
        web.isHidden = true
        status.isHidden = true
        panel.makeFirstResponder(child)
        return child
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView === popup { endPopup() }
    }

    @objc private func endPopup() {
        guard let child = popup else { return }
        popup = nil
        child.navigationDelegate = nil
        child.uiDelegate = nil
        child.stopLoading()
        child.removeFromSuperview()
        closePopup.isHidden = true
        refreshPage.isHidden = false
        back.isEnabled = web.canGoBack
        status.isHidden = true
        web.isHidden = false
        panel.title = web.url?.host ?? "dot"
        if !web.isLoading { progress.stopAnimation(nil) }
        if panel.isVisible { panel.makeFirstResponder(web) }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === active else { return }
        progress.startAnimation(nil)
        status.isHidden = true
        webView.isHidden = false
        if webView === web { processExited = false }
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === active { panel.title = webView.url?.host ?? "dot" }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === active { progress.stopAnimation(nil) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === popup { endPopup(); return }
        endPopup()
        processExited = true
        failed("网页已停止运行。点右上角的刷新按钮重新打开 dot。")
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === active { navigationFailed(error) }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === active { navigationFailed(error) }
    }
    private func navigationFailed(_ error: Error) {
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled { return }
        if failure.domain == "WebKitErrorDomain" && failure.code == 102 { return }
        failed("暂时无法载入页面。请检查网络后重试，或点击气泡图标回到 dot。")
    }
    private func failed(_ message: String) {
        progress.stopAnimation(nil)
        status.stringValue = message
        status.isHidden = false
        active.isHidden = true
    }
}
