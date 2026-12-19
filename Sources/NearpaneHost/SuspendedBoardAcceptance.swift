#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import Foundation
import NearpaneCore
import NearpaneUI

/// Isolated native journey. The shipping NSStatusItem opens its actual NSMenu;
/// the menu item is invoked through AppKit while tracking, not by pointer.
@MainActor
enum SuspendedBoardAcceptance {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    @MainActor
    private final class Tracking: NSObject {
        let menu: NSMenu
        let title: String
        let deadline: TimeInterval
        var opened = false
        var invoked = false
        var finished = false

        init(menu: NSMenu, title: String, deadline: TimeInterval) {
            self.menu = menu
            self.title = title
            self.deadline = deadline
            super.init()
        }

        @objc func began(_ notification: Notification) { opened = true }

        func tick() {
            guard !finished else { return }
            if opened, let index = menu.items.firstIndex(where: {
                $0.title == title && $0.isEnabled && !$0.isHidden &&
                    $0.action.map(NSStringFromSelector) == "toggleSurface"
            }) {
                finished = true
                invoked = true
                menu.performActionForItem(at: index)
                menu.cancelTrackingWithoutAnimation()
            } else if ProcessInfo.processInfo.systemUptime >= deadline {
                finished = true
                menu.cancelTrackingWithoutAnimation()
            }
        }
    }

    private static func choose(_ title: String, from status: NSStatusItem) async throws {
        guard status.isVisible, let button = status.button, let menu = status.menu else {
            throw Failure("The retained Nearpane status item is not visible.")
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        let probe = Tracking(menu: menu, title: title, deadline: deadline)
        NotificationCenter.default.addObserver(probe, selector: #selector(Tracking.began(_:)),
            name: NSMenu.didBeginTrackingNotification, object: menu)
        // The timer runs only on RunLoop.main. Its sendable callback captures
        // a main-actor object, not the mutable AppKit menu.
        let timer = Timer(timeInterval: 0.05, repeats: true) { [probe] _ in
            MainActor.assumeIsolated { probe.tick() }
        }
        RunLoop.main.add(timer, forMode: .default)
        RunLoop.main.add(timer, forMode: .eventTracking)
        defer {
            timer.invalidate()
            NotificationCenter.default.removeObserver(probe)
            menu.cancelTrackingWithoutAnimation()
        }
        button.performClick(nil)
        while !probe.finished && ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        guard probe.opened && probe.invoked else {
            let observed = menu.items.filter { $0.action.map(NSStringFromSelector) == "toggleSurface" }
                .map { "\($0.title) enabled=\($0.isEnabled) hidden=\($0.isHidden)" }.joined(separator: ", ")
            throw Failure("Native menu expected \(title); tracking=\(probe.opened), item=\(observed)")
        }
    }

    private static func eventually(_ message: String, _ test: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while ContinuousClock.now < deadline {
            if test() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure(message)
    }

    static func run(session: NativeAcceptanceSession, host: HostSession, surface: EdgeWindowController,
                    panels: DisplayPanels, status: NSStatusItem) async throws {
        let output = session.directory.appendingPathComponent("workbench", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        var receipt: [String: Any] = [
            "schema": 1,
            "status": "FAIL",
            "scope": "Disposable profile; actual tracked Nearpane NSMenu and AppKit menu item action; Quartz domain-button input; native text client; no real-player or physical menu click claim",
            "menuActions": [String]()
        ]
        var commands: [String] = []
        func save() throws {
            receipt["menuActions"] = commands
            let data = try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: output.appendingPathComponent("native-workbench-receipt.json"), options: .atomic)
        }
        func menu(_ title: String, minimized: Bool) async throws {
            try await choose(title, from: status)
            try await eventually("Menu action did not update the saved minimized state: " + title) {
                host.configuration.surfaceMinimized == minimized && surface.window?.isVisible == true
            }
            commands.append(title)
        }
        do {
            try await eventually("Native side panel not available for physical input") {
                surface.window?.isVisible == true && !host.configuration.surfaceMinimized
            }
            guard let panel = surface.window else { throw Failure("Native panel missing.") }
            try await UnifiedWorkbenchAcceptance.selectDomain(BuiltinCatalog.memo, in: panel)
            let token = "侧栏收起后应保留的正文 NP20"
            guard try await UnifiedWorkbenchAcceptance.replaceText(token, identifier: "quick-notes-editor",
                in: panel, diagnostics: output) else { throw Failure("Failed to edit the native notebook.") }
            try await menu("侧栏最小化", minimized: true)
            try await UnifiedWorkbenchAcceptance.waitForDomains([], in: panel)
            try await menu("恢复侧栏", minimized: false)
            try await UnifiedWorkbenchAcceptance.waitForDomains([BuiltinCatalog.memo], in: panel)
            guard UnifiedWorkbenchAcceptance.nativeTextEditor("quick-notes-editor", in: panel)?.string == token else {
                throw Failure("Manually opened Notes did not resume with its original document.")
            }
            receipt["manuallyOpenedNotebookResumed"] = true

            try await menu("侧栏最小化", minimized: true)
            try await UnifiedWorkbenchAcceptance.waitForDomains([], in: panel)
            try await UnifiedWorkbenchAcceptance.selectDomain(BuiltinCatalog.tasks, in: panel)
            guard host.configuration.surfaceMinimized else { throw Failure("Tasks changed the saved rail state.") }
            try await ExperienceV24Acceptance.click("nearpane-domain-" + BuiltinCatalog.tasks, in: panel)
            try await UnifiedWorkbenchAcceptance.waitForDomains([], in: panel)
            receipt["savedMinimizedAfterClosingTasks"] = host.configuration.surfaceMinimized
            // A SwiftUI domain can disappear before the deferred native refit.
            // Only restore after the actual menu's state reports a collapsed rail.
            do {
                try await eventually("Closing Tasks did not settle back to the minimized rail") {
                    panels.isSidebarMinimized && host.configuration.surfaceMinimized && panel.isVisible
                }
            } catch {
                receipt["effectiveMinimizedAfterClosingTasks"] = panels.isSidebarMinimized
                receipt["panelFrameAfterClosingTasks"] = NSStringFromRect(panel.frame)
                throw error
            }
            receipt["effectiveMinimizedAfterClosingTasks"] = true
            try await menu("恢复侧栏", minimized: false)
            // Wait for the actual SwiftUI/AppKit layout before inspecting the
            // domain. Waiting for an expected empty view immediately could
            // read the unchanged frame from the minimized rail.
            try await Task.sleep(for: .milliseconds(850))
            panel.contentView?.layoutSubtreeIfNeeded()
            let restored = UnifiedWorkbenchAcceptance.visibleDomainIDs(in: panel)
            receipt["restoredDomainsAfterClosingTasks"] = restored.sorted()
            receipt["closedReplacementStayedClosed"] = restored.isEmpty
            try await UnifiedWorkbenchAcceptance.selectDomain(BuiltinCatalog.memo, in: panel)
            let textRetained = UnifiedWorkbenchAcceptance.nativeTextEditor("quick-notes-editor", in: panel)?.string == token
            receipt["explicitReopenRetainedNotebookText"] = textRetained
            guard textRetained else { throw Failure("Reopening Notes did not retain its original document.") }
            guard restored.isEmpty else { throw Failure("Restore resurrected a board after Tasks had been explicitly closed.") }
            receipt["status"] = "PASS"
            try save()
        } catch {
            receipt["error"] = error.localizedDescription
            try save()
            throw error
        }
    }
}
#endif
