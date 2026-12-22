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
    private var deadline: ContinuousClock.Instant?
    private var changed: (() -> Void)?
    private var offeringResume = false

    func install(in menu: NSMenu, changed: @escaping () -> Void) {
        self.changed = changed
        let privacy = menu.addItem(withTitle: "演示模式", action: #selector(togglePrivacy), keyEquivalent: "")
        privacy.target = self
        privacy.toolTip = "隐藏 Nearpane 侧栏、主窗口和内嵌面板，暂停系统截图收录。独立应用的窗口仍需自行隐藏。"
        let pause = menu.addItem(withTitle: "暂停侧栏与避让", action: nil, keyEquivalent: "")
        pause.identifier = .init("Nearpane.pauseSidebar")
        let choices = NSMenu()
        choices.autoenablesItems = false
        for (title, minutes) in [("15 分钟", 15), ("1 小时", 60), ("直到重新启动", 0)] {
            let choice = choices.addItem(withTitle: title, action: #selector(chooseDuration(_:)), keyEquivalent: "")
            choice.tag = minutes
            choice.target = self
        }
        pause.submenu = choices
    }

    func refresh(_ menu: NSMenu, available: Bool) {
        for item in menu.items {
            if item.action == #selector(togglePrivacy) {
                item.title = isPrivate ? "结束演示模式" : "演示模式"
                item.state = isPrivate ? .on : .off
                item.isEnabled = isPrivate || available
            } else if item.identifier?.rawValue == "Nearpane.pauseSidebar", let choices = item.submenu {
                item.isHidden = isPrivate
                item.isEnabled = pausesAvoidance || available
                let resume = choices.items.first { $0.action == #selector(resumeSidebar) }
                if pausesAvoidance {
                    if resume == nil {
                        let entry = choices.insertItem(withTitle: "立即恢复", action: #selector(resumeSidebar),
                                                       keyEquivalent: "", at: 0)
                        entry.target = self
                    }
                    if let deadline {
                        let seconds = max(0, ContinuousClock.now.duration(to: deadline).components.seconds)
                        item.title = "侧栏与避让已暂停（剩余 \(seconds / 60 + 1) 分钟）"
                    } else { item.title = "侧栏与避让已暂停" }
                } else {
                    if let resume { choices.removeItem(resume) }
                    item.title = "暂停侧栏与避让"
                }
            } else if item.action != NSSelectorFromString("quit") {
                // Only hide entries which we ourselves hid. Leave unrelated
                // disabled/hidden states in the hands of their respective owners.
                if isPrivate && !item.isHidden {
                    concealed.add(item)
                    item.isHidden = true
                } else if !isPrivate && concealed.contains(item) {
                    item.isHidden = false
                    concealed.remove(item)
                }
            }
        }
    }

    private let concealed = NSHashTable<NSMenuItem>.weakObjects()

    @objc func togglePrivacy() {
        isPrivate.toggle()
        changed?()
    }

    @objc private func chooseDuration(_ sender: NSMenuItem) {
        guard [0, 15, 60].contains(sender.tag) else { return }
        pause(for: sender.tag == 0 ? nil : .seconds(sender.tag * 60))
    }

    func pause(for duration: Duration?) {
        guard !isPrivate else { return }
        expiry?.cancel()
        expiry = nil
        pausesAvoidance = true
        deadline = duration.map { ContinuousClock.now.advanced(by: $0) }
        if let deadline {
            expiry = Task { [weak self] in
                do { try await ContinuousClock().sleep(until: deadline) } catch { return }
                guard !Task.isCancelled else { return }
                self?.resumeSidebar()
            }
        }
        changed?()
    }

    @objc func resumeSidebar() {
        guard pausesAvoidance else { return }
        expiry?.cancel()
        expiry = nil
        deadline = nil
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
