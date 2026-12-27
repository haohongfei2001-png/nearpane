import AppKit
@preconcurrency import ScreenCaptureKit
import Foundation
import Testing
@testable import NearpaneHost

/// Opt-in production component observation. No Host, journal, updater or user document is opened.
@MainActor @Suite(.serialized)
struct TerminationRecoveryDesktopTests {
    @Test func unpublishedRecoveryWindowsAreNotReadyOrAFinalVerdict() {
        _ = NSApplication.shared
        let panel = WindowRecoveryPanel(installing: false, canResumeInstall: false,
                                        status: { "Test" }, completion: { _ in })
        let fixture = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        fixture.isReleasedWhenClosed = false
        defer { panel.invalidate(); panel.close(); fixture.close() }
        let sample = try? visibleControls(panel, fixture: fixture, controls: [panel.retryButton])
        #expect(sample == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_TERMINATION_RECOVERY_DESKTOP"] == "1"))
    func recoveryControlsStayVisibleOnTheOwnedNativeFullscreenSpace() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["NEARPANE_TERMINATION_RECOVERY_OUTPUT"])
        try require(path.hasPrefix("/") && !FileManager.default.fileExists(atPath: path), "An unused absolute receipt path is required")
        let output = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        var receipt: [String: Any] = ["schema": 1, "status": "RUNNING",
            "scope": "Production WindowRecoveryPanel with a same-process owned native fullscreen window. No Host quit, recovery journal or signed update qualification.",
            "interaction": "NSButton.performClick, not physical input", "pid": ProcessInfo.processInfo.processIdentifier]
        func write() throws {
            try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys, .prettyPrinted]).write(to: output, options: .atomic)
        }
        try write()
        let app = NSApplication.shared
        let policy = app.activationPolicy(), originallyHidden = app.isHidden
        let previous = NSWorkspace.shared.frontmostApplication
        let screen = try #require(NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)
        let visible = screen.visibleFrame
        let fixture = NSWindow(contentRect: NSRect(x: visible.midX - 260, y: visible.midY - 160, width: 520, height: 320),
                               styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        fixture.title = "Nearpane recovery verification"
        fixture.isReleasedWhenClosed = false
        fixture.collectionBehavior = [.fullScreenPrimary]
        let label = NSTextField(labelWithString: "Temporary recovery test window\nNo user documents")
        label.alignment = .center
        label.frame = NSRect(x: 40, y: 140, width: 440, height: 45)
        fixture.contentView?.addSubview(label)
        let transitions = RecoveryDesktopTransitions()
        fixture.delegate = transitions
        var panels: [WindowRecoveryPanel] = []
        var ownedNumbers = Set<Int>()
        // Synchronous fallback also covers an error while preserving the final receipt.
        defer {
            for panel in panels { panel.invalidate(); panel.close() }
            fixture.orderOut(nil); fixture.close()
            _ = app.setActivationPolicy(policy)
            if originallyHidden { app.hide(nil) }
            if let previous, !previous.isTerminated, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                _ = previous.activate(options: [.activateIgnoringOtherApps])
            }
        }
        var failure: Error?
        do {
            try require(NSEvent.pressedMouseButtons == 0, "A pointer drag is already active")
            try require(app.setActivationPolicy(.regular), "Test application activation policy could not be set")
            fixture.makeKeyAndOrderFront(nil)
            ownedNumbers.insert(fixture.windowNumber)
            app.activate(ignoringOtherApps: true)
            try require(await wait(seconds: 4) { fixture.isOnActiveSpace && app.isActive }, "Owned fixture did not become active")
            fixture.toggleFullScreen(nil)
            try require(await wait(seconds: 12) {
                transitions.entered > 0 && !transitions.animating && fixture.styleMask.contains(.fullScreen) && fixture.isOnActiveSpace
            }, "Native didEnterFullScreen was not observed on the active Space")
            let fullscreenFrame = fixture.frame
            var samples: [[String: Any]] = []
            for action in ["keep", "retry"] {
                var selected: [WindowRecoveryPanel.Choice] = []
                let panel = WindowRecoveryPanel(installing: false, canResumeInstall: false,
                    status: { "窗口恢复测试。可以继续使用，或在收尾完成后重试退出。" }, completion: { selected.append($0) })
                panels.append(panel)
                panel.present()
                ownedNumbers.insert(panel.windowNumber)
                try require(!panel.retryButton.isEnabled, "Retry was enabled before preparation finished")
                panel.preparationDidFinish()
                try require(await wait(seconds: 4) {
                    panel.isVisible && panel.isOnActiveSpace && windowRows().contains {
                        number($0) == panel.windowNumber
                            && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == ProcessInfo.processInfo.processIdentifier
                    }
                }, "Recovery panel did not reach WindowServer on the active Space")
                panel.contentView?.layoutSubtreeIfNeeded()
                let keep = try #require(button(in: panel.contentView, identifier: "np.quit.window-recovery.keep"))
                receipt["placement"] = ["fixture": values(fixture.frame), "panel": values(panel.frame),
                    "activeFullscreen": fixture.isOnActiveSpace && fixture.styleMask.contains(.fullScreen),
                    "activePanel": panel.isOnActiveSpace, "sameDisplay": panel.screen == fixture.screen]
                // The Space transition may still have a WindowServer overlay
                // after didEnterFullScreen. Require the real buttons to clear it.
                _ = await wait(seconds: 3) {
                    (try? visibleControls(panel, fixture: fixture, controls: [keep, panel.retryButton])) != nil
                }
                let controls = [keep, panel.retryButton]
                var verified: [String: [Int]] = [:]
                if (try? visibleControls(panel, fixture: fixture, controls: controls)) == nil,
                   #available(macOS 26.0, *), CGPreflightScreenCaptureAccess() {
                    for control in controls {
                        let ids = try await verifyPixels(control, panel: panel, fixture: fixture)
                        verified[control.accessibilityIdentifier()] = ids
                    }
                }
                let sample = try visibleControls(panel, fixture: fixture, controls: controls, verified: verified)
                try require(fixture.frame == fullscreenFrame, "Presenting recovery changed the fullscreen fixture frame")
                samples.append(["action": action, "observation": sample])
                receipt["samples"] = samples
                try write()
                let panelNumber = panel.windowNumber
                (action == "keep" ? keep : panel.retryButton).performClick(nil)
                try require(selected == (action == "keep" ? [.keepWorking] : [.retry]), "The component invoked the wrong action")
                try require(await wait(seconds: 2) { !panel.isVisible && !windowRows().contains { number($0) == panelNumber } },
                            "Recovery panel remained on screen after its action")
                try require(fixture.styleMask.contains(.fullScreen) && fixture.isOnActiveSpace,
                            "A component action left the owned fullscreen Space")
            }
        } catch { failure = error; receipt["error"] = String(describing: error) }

        for panel in panels { panel.invalidate(); panel.close() }
        // Let an accepted transition settle even after test cancellation, then request its native inverse.
        _ = await wait(seconds: 8) { !transitions.animating }
        if fixture.styleMask.contains(.fullScreen), !transitions.animating { fixture.toggleFullScreen(nil) }
        let exited = await wait(seconds: 12) {
            !fixture.styleMask.contains(.fullScreen) && !transitions.animating && (transitions.entered == 0 || transitions.exited > 0)
        }
        fixture.orderOut(nil); fixture.close()
        let closed = await wait(seconds: 3) { !windowRows().contains { ownedNumbers.contains(number($0)) } }
        let policyRestored = app.setActivationPolicy(policy)
        if originallyHidden { app.hide(nil) }
        var foregroundRestored = previous == nil || previous?.isTerminated == true
        if let previous, !previous.isTerminated {
            if previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                _ = previous.activate(options: [.activateIgnoringOtherApps])
            }
            foregroundRestored = await wait(seconds: 4) { NSWorkspace.shared.frontmostApplication?.processIdentifier == previous.processIdentifier }
        }
        let clean = exited && closed && policyRestored && foregroundRestored
        receipt["transitions"] = ["entered": transitions.entered, "exited": transitions.exited, "events": transitions.events]
        receipt["cleanup"] = ["nativeExitConfirmed": exited, "ownedWindowsClosed": closed,
            "activationPolicyRestored": policyRestored, "previousForegroundRestored": foregroundRestored]
        receipt["status"] = failure == nil && clean ? "PASS" : "FAIL"
        try write()
        if let failure { throw failure }
        try require(clean, "Owned-window or original-foreground cleanup was not confirmed")
    }

    private func require(_ condition: Bool, _ reason: String) throws {
        if !condition { throw RecoveryDesktopError(description: reason) }
    }

    private func wait(seconds: Double, until predicate: () -> Bool) async -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while !predicate(), ProcessInfo.processInfo.systemUptime < end {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { continuation.resume() }
            }
        }
        return predicate()
    }

    private func button(in view: NSView?, identifier: String) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.accessibilityIdentifier() == identifier { return button }
        return view.subviews.lazy.compactMap { button(in: $0, identifier: identifier) }.first
    }

    private func windowRows() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [])
            .filter { ($0[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0 }
    }
    private func number(_ row: [String: Any]) -> Int { (row[kCGWindowNumber as String] as? NSNumber)?.intValue ?? -1 }
    private func bounds(_ row: [String: Any]) -> CGRect? {
        guard let value = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: value)
    }
    private func values(_ rect: CGRect) -> [Double] { [rect.minX, rect.minY, rect.width, rect.height].map(Double.init) }

    /// Some click-through system overlays span the display. Never assume they
    /// are transparent. Compare only the owned button rectangle with a render
    /// restricted to our two windows. No pixels are stored in the receipt.
    @available(macOS 26.0, *)
    private func verifyPixels(_ control: NSButton, panel: NSWindow, fixture: NSWindow) async throws -> [Int] {
        let screen = try #require(panel.screen)
        let top = try #require(NSScreen.screens.first?.frame.maxY)
        let area = panel.convertToScreen(control.convert(control.bounds, to: nil))
        let crop = CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height)
        let rows = windowRows()
        let index = try #require(rows.firstIndex { number($0) == panel.windowNumber })
        let front = rows.prefix(index).filter { bounds($0)?.intersects(crop) == true }
        guard !front.isEmpty else { return [] }
        try require(front.allSatisfy { ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 },
                    "An ordinary window intersects the test control")
        for x in [area.minX + 5, area.midX, area.maxX - 5] {
            for y in [area.minY + 5, area.midY, area.maxY - 5] {
                try require(NSWindow.windowNumber(at: CGPoint(x: x, y: y), belowWindowWithWindowNumber: 0)
                            == panel.windowNumber, "Another window intercepts the button")
            }
        }
        let content = try await SCShareableContent.currentProcess
        let display = try #require(content.displays.first { $0.frame.contains(crop) })
        let owned = content.windows.filter { [panel.windowNumber, fixture.windowNumber].contains(Int($0.windowID)) }
        try require(owned.count == 2, "Both fixture windows must be published")
        let filter = SCContentFilter(display: display, including: owned)
        let config = SCStreamConfiguration()
        config.width = Int(area.width * screen.backingScaleFactor)
        config.height = Int(area.height * screen.backingScaleFactor)
        config.showsCursor = false
        config.sourceRect = crop.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        let expected = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let actual = try await SCScreenshotManager.captureImage(in: crop)
        func pixels(_ image: CGImage) throws -> [UInt8] {
            try require(image.width == config.width && image.height == config.height, "Unexpected pixel dimensions")
            var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
            try data.withUnsafeMutableBytes { bytes in
                let ctx = try #require(CGContext(data: bytes.baseAddress, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return data
        }
        let a = try pixels(expected), b = try pixels(actual)
        let maxDelta = zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 255
        let red = stride(from: 0, to: a.count, by: 4).map { Int(a[$0]) }
        let range = (red.max() ?? 0) - (red.min() ?? 0)
        try require(range > 40 && maxDelta <= 3, "Control pixel comparison failed. range=\(range), maxDelta=\(maxDelta)")
        return front.map(number)
    }

    private func visibleControls(_ panel: WindowRecoveryPanel, fixture: NSWindow, controls: [NSButton],
                                 verified: [String: [Int]] = [:]) throws -> [String: Any] {
        let rows = windowRows(), pid = ProcessInfo.processInfo.processIdentifier
        // This probe is also polled during a Space transition. Throw on an
        // incomplete sample without recording a test issue until the final read.
        func owned(_ row: [String: Any], _ window: NSWindow) -> Bool {
            number(row) == window.windowNumber && (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
        }
        guard let index = rows.firstIndex(where: { owned($0, panel) }),
              let panelFrame = bounds(rows[index]),
              let fixtureRow = rows.first(where: { owned($0, fixture) }),
              let fixtureFrame = bounds(fixtureRow),
              let top = NSScreen.screens.first?.frame.maxY else {
            throw RecoveryDesktopError(description: "Owned windows not both on screen. fullscreen=\(fixture.isOnActiveSpace) panel=\(panel.isOnActiveSpace)")
        }
        try require(fixture.isOnActiveSpace && fixture.styleMask.contains(.fullScreen) && panel.isOnActiveSpace
                    && panel.screen == fixture.screen, "The panel and native fullscreen fixture are not on the same active display")
        var observations: [[String: Any]] = []
        for control in controls {
            let screenRect = panel.convertToScreen(control.convert(control.bounds, to: nil))
            let rect = CGRect(x: screenRect.minX, y: top - screenRect.maxY, width: screenRect.width, height: screenRect.height)
            let blockers = rows.prefix(index).filter { bounds($0)?.intersects(rect) == true }
            let fitted = control.window === panel && !control.isHiddenOrHasHiddenAncestor && control.isEnabled
                && !rect.isEmpty && panelFrame.contains(rect) && control.visibleRect.contains(control.bounds)
            let hit = NSWindow.windowNumber(at: CGPoint(x: screenRect.midX, y: screenRect.midY),
                                             belowWindowWithWindowNumber: 0) == panel.windowNumber
            let clear = blockers.isEmpty || verified[control.accessibilityIdentifier()] == blockers.map(number)
            try require(fitted && hit && clear, "Recovery control is clipped, disabled or covered in the actual window stack. fitted=\(fitted) hit=\(hit) rect=\(rect) frame=\(panelFrame) visible=\(control.visibleRect) bounds=\(control.bounds) blockers=\(blockers.map { ($0[kCGWindowLayer as String] as? Int) ?? -1 })")
            observations.append(["identifier": control.accessibilityIdentifier(), "bounds": values(rect),
                                 "fullyVisible": fitted, "hitWindow": hit, "pixelsVerified": !blockers.isEmpty && clear, "windowsInFrontIntersectingControl": blockers.count])
        }
        return ["panelWindow": panel.windowNumber, "panelBounds": values(panelFrame), "fixtureWindow": fixture.windowNumber,
                "fixtureBounds": values(fixtureFrame), "sameActiveSpace": true, "controls": observations]
    }
}

private struct RecoveryDesktopError: Error, CustomStringConvertible { let description: String }

@MainActor private final class RecoveryDesktopTransitions: NSObject, NSWindowDelegate {
    var entered = 0, exited = 0, animating = false
    var events: [String] = []
    func windowWillEnterFullScreen(_ notification: Notification) { animating = true; events.append("willEnterFullScreen") }
    func windowDidEnterFullScreen(_ notification: Notification) { entered += 1; animating = false; events.append("didEnterFullScreen") }
    func windowWillExitFullScreen(_ notification: Notification) { animating = true; events.append("willExitFullScreen") }
    func windowDidExitFullScreen(_ notification: Notification) { exited += 1; animating = false; events.append("didExitFullScreen") }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { animating = false; events.append("failedToEnterFullScreen") }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { animating = false; events.append("failedToExitFullScreen") }
}
