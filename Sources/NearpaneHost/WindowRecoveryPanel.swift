import AppKit
import Observation

/// A sheet can be stranded on the settings window's Space. Keep every refused
/// termination reachable while accepted saving or window recovery finishes.
@MainActor
final class WindowRecoveryPanel: NSPanel {
    enum Choice { case keepWorking, settings, retry }

    private var completion: (@MainActor (Choice) -> Void)?
    private let detail = NSTextField(wrappingLabelWithString: "")
    private var detailHeightFloor: NSLayoutConstraint?
    private var stableContentSize: NSSize?
    let retryButton = NSButton()
    let settingsButton = NSButton()
    private let readStatus: @MainActor () -> String
    var isPrivatePresentation: @MainActor () -> Bool = { false } {
        didSet { presentationChanged() }
    }
    private let privateStatus: String
    var offerCopy: (@MainActor (NSWindow) -> Void)?
    private let retryOpensSettings: Bool
    var displayedStatus: String { detail.stringValue }

    init(installing: Bool, canResumeInstall: Bool, detailsTitle: String? = "查看设置",
         privateStatus: String? = nil,
         status: @escaping @MainActor () -> String,
         completion: @escaping @MainActor (Choice) -> Void) {
        self.completion = completion
        retryOpensSettings = installing && !canResumeInstall
        readStatus = status
        self.privateStatus = privateStatus ?? "演示模式已隐藏详情。请先结束演示模式，再查看详情或另存文字。"
        super.init(contentRect: NSRect(x: 0, y: 0, width: 420, height: 160),
                   styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: true)
        identifier = .init("np.quit.window-recovery")
        title = installing ? "更新安装已暂缓" : "暂时无法退出 Nearpane"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if #available(macOS 15.0, *) { collectionBehavior.insert(.canJoinAllApplications) }
        tabbingMode = .disallowed

        let keep = NSButton(title: "继续使用", target: self, action: #selector(keepWorking))
        keep.keyEquivalent = "\r"
        settingsButton.title = detailsTitle ?? "查看设置"
        settingsButton.target = self
        settingsButton.action = #selector(openSettings)
        settingsButton.bezelStyle = .rounded
        settingsButton.isHidden = detailsTitle == nil
        settingsButton.setAccessibilityIdentifier("np.quit.window-recovery.settings")
        retryButton.title = installing ? (canResumeInstall ? "继续安装" : "查看更新") : "重试退出"
        retryButton.bezelStyle = .rounded
        retryButton.target = self
        retryButton.action = #selector(retry)
        retryButton.identifier = .init("np.quit.window-recovery.retry")
        retryButton.setAccessibilityIdentifier("np.quit.window-recovery.retry")
        keep.setAccessibilityIdentifier("np.quit.window-recovery.keep")
        retryButton.isEnabled = false
        let actions = NSStackView(views: (detailsTitle == nil ? [] : [settingsButton])
            + [NSView(), keep, retryButton])
        actions.spacing = 8
        detail.preferredMaxLayoutWidth = 380
        detail.setContentCompressionResistancePriority(.required, for: .vertical)
        let stack = NSStackView(views: [detail, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 16, right: 20)
        detail.widthAnchor.constraint(equalToConstant: 380).isActive = true
        let floor = detail.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        floor.isActive = true
        detailHeightFloor = floor
        actions.widthAnchor.constraint(equalTo: detail.widthAnchor).isActive = true
        contentView = stack
        observeStatus()
    }

    private func observeStatus() {
        guard completion != nil else { return }
        let message = withObservationTracking {
            readStatus()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
        display(message)
    }

    func presentationChanged() {
        guard completion != nil else { return }
        if isPrivatePresentation() { cancelCopyForPrivacy() }
        display(readStatus())
    }

    private func display(_ status: String) {
        let message = isPrivatePresentation() ? privateStatus : status
        guard detail.stringValue != message else { return }
        // A recovering window or journal can change the message while the user
        // is trying to press Retry. Keep the already displayed message area and
        // action row stable on shorter updates, growing only when text needs it.
        if let contentView, let floor = detailHeightFloor, stableContentSize != nil {
            contentView.layoutSubtreeIfNeeded()
            floor.constant = max(floor.constant, detail.frame.height)
        }
        detail.stringValue = message
        detail.invalidateIntrinsicContentSize()
        if let contentView, let floor = detailHeightFloor {
            let measured = contentView.fittingSize
            guard measured.width.isFinite, measured.height.isFinite,
                  measured.width > 0, measured.height > 0 else { return }
            let next = NSSize(width: max(stableContentSize?.width ?? 0, measured.width),
                              height: max(stableContentSize?.height ?? 0, measured.height))
            if next != stableContentSize {
                setContentSize(next)
                stableContentSize = next
            }
            contentView.layoutSubtreeIfNeeded()
            floor.constant = max(floor.constant, detail.frame.height)
        }
    }

    override var canBecomeKey: Bool { true }

    func present() {
        guard completion != nil else { return }
        // A refusal can arrive asynchronously after the pointer has moved to
        // another display. Keep the decision with our active fullscreen window.
        let activeScreen = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }.first {
            $0 !== self && $0.isVisible && $0.isOnActiveSpace && $0.styleMask.contains(.fullScreen)
        }?.screen
        let pointer = NSEvent.mouseLocation
        if let frame = (activeScreen ?? NSScreen.screens.first { $0.frame.contains(pointer) })?.visibleFrame {
            setFrameOrigin(NSPoint(x: frame.midX - self.frame.width / 2, y: frame.midY - self.frame.height / 2))
        } else { center() }
        if NSApp.isHidden { NSApp.unhide(nil) }
        // Activating the whole app here may switch to the settings Space.
        makeKeyAndOrderFront(nil)
    }

    func preparationDidFinish() { retryButton.isEnabled = completion != nil }

    // A fresh menu/Sparkle request supersedes the old prompt, never its checks.
    func invalidate() {
        cancelCopyForPrivacy()
        completion = nil
        retryButton.isEnabled = false
        orderOut(nil)
    }

    private func resolve(_ choice: Choice) {
        guard let action = completion else { return }
        invalidate()
        action(choice)
    }

    func cancelCopyForPrivacy() {
        if let sheet = attachedSheet as? NSSavePanel { sheet.cancel(nil) }
    }

    private func mayRevealDetails() -> Bool {
        guard completion != nil else { return false }
        guard isPrivatePresentation() else { return true }
        presentationChanged()
        return false
    }

    @objc private func retry() {
        guard retryButton.isEnabled else { return }
        if retryOpensSettings && !mayRevealDetails() { return }
        resolve(.retry)
    }
    @objc private func openSettings() {
        guard mayRevealDetails() else { return }
        if let offerCopy { offerCopy(self) }
        else { resolve(.settings) }
    }
    @objc private func keepWorking() { resolve(.keepWorking) }
    override func cancelOperation(_ sender: Any?) { keepWorking() }
    override func close() { keepWorking(); super.close() }
}
