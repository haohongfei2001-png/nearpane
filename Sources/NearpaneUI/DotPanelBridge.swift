import AppKit
import ApplicationServices
import NearpaneCore
import SwiftUI

@MainActor final class DotPanelAnchor {
    weak var window: NSWindow?
}

struct DotWindowReader: NSViewRepresentable {
    let anchor: DotPanelAnchor
    final class Reader: NSView {
        weak var anchor: DotPanelAnchor?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            anchor?.window = window
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) {
        view.anchor = anchor
        anchor.window = view.window
    }
}

/// AX and this geometry use top-left screen coordinates in points. Never
/// resize the native chat or let the conversation cover the return button.
struct DotPlacement: Sendable {
    let board: CGRect
    let visible: CGRect
    let edge: SurfaceEdge

    func origin(for size: CGSize) -> CGPoint? {
        guard size.width > 0, size.height > 0, size.width <= visible.width, size.height <= visible.height,
              visible.intersects(board) else { return nil }
        let gap = DualSurfacePolicy.boardGap
        let x = edge == .right ? board.maxX - size.width : board.minX
        let below = CGPoint(x: x, y: board.maxY + gap)
        let above = CGPoint(x: x, y: board.minY - size.height - gap)
        let left = CGPoint(x: board.minX - size.width - gap, y: board.minY)
        let right = CGPoint(x: board.maxX + gap, y: board.minY)
        let candidates: [CGPoint]
        switch edge {
        case .right: candidates = [below, left, above, right]
        case .left: candidates = [below, right, above, left]
        case .top: candidates = [below, right, left, above]
        case .bottom: candidates = [above, right, left, below]
        }
        for point in candidates {
            let target = CGPoint(x: min(max(visible.minX, point.x), visible.maxX - size.width),
                                 y: min(max(visible.minY, point.y), visible.maxY - size.height))
            if !CGRect(origin: target, size: size).intersects(board.insetBy(dx: -gap + 0.5, dy: -gap + 0.5)) {
                return target
            }
        }
        return nil
    }

    @MainActor static func current(_ window: NSWindow?, edge: SurfaceEdge) -> Self? {
        guard let window, window.isVisible, let screen = window.screen,
              let top = NSScreen.screens.first?.frame.maxY else { return nil }
        func convert(_ frame: CGRect) -> CGRect {
            CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
        }
        return Self(board: convert(window.frame), visible: convert(screen.visibleFrame), edge: edge)
    }
}

@MainActor final class DotPanelBridge {
    static let shared = DotPanelBridge()
    private var pending: Task<Void, Never>?
    private(set) var webpage: DotWebPanel?
    let chromium = DotChromiumPanel()
    private let resolveDesktop: () -> pid_t?
    private let makeWebPanel: () -> DotWebPanel

    init(resolveDesktop: @escaping () -> pid_t? = { DotPanelBridge.desktopPID() },
         makeWebPanel: @escaping () -> DotWebPanel = { DotWebPanel() }) {
        self.resolveDesktop = resolveDesktop
        self.makeWebPanel = makeWebPanel
    }

    // A stale helper can outlive ChatGPT. Only prefer it while both processes
    // are running and the user's existing accessibility permission is present.
    static func nativePID(desktopRunning: Bool, helpers: [pid_t], trusted: Bool) -> pid_t? {
        guard desktopRunning, trusted, helpers.count == 1 else { return nil }
        return helpers.first
    }

    private static func desktopPID() -> pid_t? {
        let desktop = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
        let helpers = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.app")
        return nativePID(desktopRunning: desktop.contains { !$0.isTerminated && $0.isFinishedLaunching },
                         helpers: helpers.filter { !$0.isTerminated }.map(\.processIdentifier),
                         trusted: AXIsProcessTrusted())
    }

    func cancelPending() {
        pending?.cancel()
        pending = nil
    }

    func desktop(from window: NSWindow?, edge: SurfaceEdge, fallback: @escaping @MainActor () -> Void) {
        dismiss()
        guard let pid = resolveDesktop() else { fallback(); return }
        let placement = DotPlacement.current(window, edge: edge)
        pending = Task { [weak window] in
            let handled = await Task.detached(priority: .userInitiated) {
                DotMenu.toggle(pid: pid, placement: placement)
            }.value
            guard !Task.isCancelled else { return }
            pending = nil
            if !handled && window?.isVisible == true { fallback() }
        }
    }

    func toggle(from window: NSWindow?, edge: SurfaceEdge) {
        guard pending == nil else { return }
        // If ChatGPT started while the web panel was open, close the visible
        // surface first. The next open resolves the running apps afresh.
        if chromium.isVisible { chromium.hide(); return }
        if let webpage, webpage.panel.isVisible {
            webpage.hide()
            return
        }
        desktop(from: window, edge: edge) { [weak self, weak window] in
            self?.openWeb(DotPlacement.current(window, edge: edge))
        }
    }

    func showEmbedded(from window: NSWindow?, edge: SurfaceEdge) {
        guard pending == nil else { return }
        openWeb(DotPlacement.current(window, edge: edge))
    }

    private func openWeb(_ placement: DotPlacement?) {
        if webpage == nil && chromium.show(at: placement) { return }
        let page = webpage ?? makeWebPanel()
        webpage = page
        page.show(at: placement)
    }

    func dismiss(discard: Bool = false) {
        pending?.cancel()
        pending = nil
        if discard { chromium.stop() } else { chromium.hide() }
        webpage?.hide()
        if discard {
            webpage?.stop()
            webpage = nil
        }
    }
}

/// The menu extra owns the conversation. No keyboard events, message access,
/// clipboard transfers or background monitoring. AX calls stay off the UI thread.
enum DotMenu {
    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    static func matches(_ description: String) -> Bool {
        description == "Dot" || description.hasPrefix("Dot,") || description.hasPrefix("Dot，")
    }

    /// A notification may share the same dialog as the chat. Look only at
    /// container roles leading to the composer, never the list or text values.
    private static func chatPanel(_ app: AXUIElement) -> AXUIElement? {
        let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        for window in windows where value(window, kAXSubroleAttribute) as? String == kAXSystemDialogSubrole
            && value(window, kAXModalAttribute) as? Bool != true {
            var parents = [window]
            for role in [kAXGroupRole, kAXGroupRole, kAXScrollAreaRole, kAXTextAreaRole] {
                parents = parents.flatMap { value($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
                    .filter { value($0, kAXRoleAttribute) as? String == role }
                if parents.isEmpty { break }
            }
            if !parents.isEmpty { return window }
        }
        return nil
    }

    static func toggle(pid: pid_t, placement: DotPlacement?) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let bar = value(app, kAXExtrasMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let items = value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return false }
        let dots = items.filter {
            value($0, kAXRoleAttribute) as? String == kAXMenuBarItemRole &&
            matches(value($0, kAXDescriptionAttribute) as? String ?? "")
        }
        guard dots.count == 1, let dot = dots.first else { return false }
        let closing = chatPanel(app) != nil
        // Spot can return AXError.failure even on a successful AXPress.
        // Never repeat an ambiguous action or also launch the web page.
        let result = AXUIElementPerformAction(dot, kAXPressAction as CFString)
        guard result == .success || result == .failure || result == .cannotComplete else { return false }
        guard let placement, !closing else { return true }
        let deadline = ContinuousClock.now + .milliseconds(800)
        var lastSize: CGSize?
        repeat {
            if let panel = chatPanel(app) {
                guard let raw = value(panel, kAXSizeAttribute),
                      CFGetTypeID(raw) == AXValueGetTypeID() else { return true }
                var size = CGSize.zero
                guard AXValueGetValue(raw as! AXValue, .cgSize, &size) else { return true }
                if size == lastSize {
                    var writable = DarwinBoolean(false)
                    guard var origin = placement.origin(for: size),
                          AXUIElementIsAttributeSettable(panel, kAXPositionAttribute as CFString, &writable) == .success,
                          writable.boolValue, let point = AXValueCreate(.cgPoint, &origin) else { return true }
                    AXUIElementSetAttributeValue(panel, kAXPositionAttribute as CFString, point)
                    return true
                }
                lastSize = size
            } else if lastSize != nil { return true }
            Thread.sleep(forTimeInterval: 0.04)
        } while ContinuousClock.now < deadline
        return true
    }
}
