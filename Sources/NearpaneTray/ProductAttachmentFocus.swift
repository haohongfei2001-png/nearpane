import AppKit
import RiftletAdapters
import RiftletCore

/// Remembers only the application displaced by our own surface. A different
/// user-selected application clears the browser; it is never a fallback target.
@MainActor
final class ProductAttachmentFocus {
    private var previousBrowser: ChromeProcessIdentity?
    private var activation: NSObjectProtocol?
    private let notifications: NotificationCenter

    init(notifications: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.notifications = notifications
        remember(NSWorkspace.shared.frontmostApplication)
        activation = notifications.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            // The observer is explicitly on the main queue. Remember this
            // activation before the next mouse event can focus our sidebar.
            MainActor.assumeIsolated { self?.remember(app) }
        }
    }

    deinit {
        if let activation { notifications.removeObserver(activation) }
    }

    private func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        previousBrowser = Self.browser(app)
    }

    static func choosesPreviousBrowser(frontPID: Int32?, hostPID: Int32) -> Bool {
        frontPID == hostPID
    }

    func processForClick() -> ChromeProcessIdentity? {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, let browser = Self.browser(front) { return browser }
        guard Self.choosesPreviousBrowser(frontPID: front?.processIdentifier,
                                         hostPID: ProcessInfo.processInfo.processIdentifier),
              let previousBrowser, previousBrowser.isCurrent() else { return nil }
        return previousBrowser
    }

    private static func browser(_ app: NSRunningApplication) -> ChromeProcessIdentity? {
        guard !app.isTerminated, let bundle = app.bundleIdentifier,
              AttachmentBrowser(rawValue: bundle) != nil else { return nil }
        return ChromeProcessIdentity.read(pid: app.processIdentifier, applicationID: bundle)
    }
}
