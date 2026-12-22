import AppKit

/// Session-only intent. No profile preference, module setting or saved frame is
/// changed. A sidebar timer can expire during a presentation but must never
/// expose the desktop until the user explicitly leaves presentation mode.
@MainActor
final class DesktopPresentationPause: NSObject {
    private(set) var isPrivate = false
    private(set) var pausesAvoidance = false
    var isActive: Bool { isPrivate || pausesAvoidance }
    private var expiry: Task<Void, Never>?
    var changed: (() -> Void)?
    private var offeringResume = false

    var resumeTitle: String? {
        if isPrivate { return "结束演示模式" }
        return pausesAvoidance ? "恢复侧栏与避让" : nil
    }

    func togglePrivacy() {
        isPrivate.toggle()
        changed?()
    }

    func pause(for duration: Duration?) {
        guard !isPrivate else { return }
        expiry?.cancel()
        expiry = nil
        pausesAvoidance = true
        if let duration {
            let deadline = ContinuousClock.now.advanced(by: duration)
            expiry = Task { [weak self] in
                do { try await ContinuousClock().sleep(until: deadline) } catch { return }
                guard !Task.isCancelled else { return }
                self?.resumeSidebar()
            }
        }
        changed?()
    }

    func resumeSidebar() {
        guard pausesAvoidance else { return }
        expiry?.cancel()
        expiry = nil
        pausesAvoidance = false
        changed?()
    }

    /// Finder/Dock fallback when the status item is not reachable. Reopening
    /// the app alone must not disclose the user's current notebook or archive.
    func offerResume() {
        guard isActive, !offeringResume else { return }
        offeringResume = true
        defer { offeringResume = false }
        let alert = NSAlert()
        alert.messageText = isPrivate ? "结束演示模式？" : "恢复侧栏与窗口避让？"
        alert.informativeText = "恢复后，桌面可能显示之前打开的内容。"
        alert.addButton(withTitle: "保持隐藏")
        alert.addButton(withTitle: "恢复")
        if alert.runModal() == .alertSecondButtonReturn {
            if isPrivate { togglePrivacy() }
            else { resumeSidebar() }
        }
    }
}
