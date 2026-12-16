// Disposable cloud fixture. Records metadata only, captures no screen pixels.
import AppKit
import ApplicationServices
@preconcurrency import ScreenCaptureKit
import QuartzCore

private typealias Fields = [String: Any]
private struct OwnedPickerSource: Sendable {
    let windowID: UInt32
    let pid: Int32
    let bundleID: String
}
private func rectangle(_ value: CGRect) -> [Double] {
    [value.minX, value.minY, value.width, value.height].map(Double.init)
}

@MainActor private final class ControlPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor private final class CancelControl: NSView {
    var eventTag: Int64 = 0
    var downs = 0, ups = 0, actions = 0
    var invoke: (() -> Void)?
    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.magenta.setFill(); bounds.fill()
    }
    override func mouseDown(with event: NSEvent) {
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == eventTag { downs += 1 }
    }
    override func mouseUp(with event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == eventTag else { return }
        ups += 1
        if downs == 1, ups == 1, bounds.contains(convert(event.locationInWindow, from: nil)) {
            actions += 1; invoke?()
        }
    }
    func reset() { eventTag = Int64.random(in: 1...Int64.max); downs = 0; ups = 0; actions = 0 }
    var fields: Fields { ["mouseDown": downs, "mouseUp": ups, "actions": actions] }
}

@available(macOS 15.2, *)
private final class PickerObserver: NSObject, SCContentSharingPickerObserver {
    let callback: @MainActor @Sendable (String, [UInt32], [Int32], [UInt32]) -> Void
    init(_ callback: @escaping @MainActor @Sendable (String, [UInt32], [Int32], [UInt32]) -> Void) {
        self.callback = callback
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        let event = stream == nil ? "cancel-nil-stream" : "cancel-stream"
        Task { @MainActor [callback] in callback(event, [], [], []) }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        let ids = filter.includedWindows.map(\.windowID)
        let pids = filter.includedWindows.compactMap { $0.owningApplication?.processID }
        let displays = filter.includedDisplays.map(\.displayID)
        let event = stream == nil ? "selected-nil-stream" : "selected-stream"
        Task { @MainActor [callback] in callback(event, ids, pids, displays) }
    }
    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor [callback] in callback("start-failed", [], [], []) }
    }
}

@available(macOS 15.2, *)
@MainActor private final class PickerProbe: NSObject, NSApplicationDelegate {
    let receipt: URL
    let target: OwnedPickerSource
    let picker = SCContentSharingPicker.shared
    let identifier = "nearpane.native-picker-probe.cancel"
    var panel: ControlPanel!, control: CancelControl!
    var observer: PickerObserver?
    var generation = 0
    var events: [Fields] = [], cases: [Fields] = [], report: Fields = [:]
    var baseline: Set<UInt32> = []
    var started = 0.0
    var point = CGPoint.zero
    var now: Double { ProcessInfo.processInfo.systemUptime }
    init(_ receipt: URL, target: OwnedPickerSource) { self.receipt = receipt; self.target = target }
    private func pause(_ seconds: Double = 0.05) async { try? await Task.sleep(for: .seconds(seconds)) }
    private func save() {
        report["cases"] = cases; report["events"] = events
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
            try? data.write(to: receipt, options: .atomic)
        }
    }
    private func surfaces() -> [Fields] {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Fields] else { return [] }
        return rows.compactMap { row in
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let level = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw) else { return nil }
            let app = NSRunningApplication(processIdentifier: pid)
            return ["id": id, "pid": pid, "level": level, "bounds": rectangle(bounds),
                    "bundleID": app?.bundleIdentifier ?? "", "executable": app?.executableURL?.path ?? ""]
        }
    }
    private func newSurfaces() -> [Fields] {
        surfaces().filter { row in
            guard let id = row["id"] as? UInt32 else { return false }
            return !baseline.contains(id)
        }
    }
    private func verifyOwnedSource() async -> Bool {
        guard CGPreflightScreenCaptureAccess(), target.pid != getpid(),
              target.bundleID != Bundle.main.bundleIdentifier else { return false }
        let target = target
        let result: (Bool, String) = await withCheckedContinuation { continuation in
            SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, error in
                let found = content?.windows.filter {
                    $0.windowID == target.windowID && $0.owningApplication?.processID == target.pid &&
                    $0.owningApplication?.bundleIdentifier == target.bundleID && $0.isOnScreen
                } ?? []
                continuation.resume(returning: (found.count == 1, error.map { String(describing: $0) } ?? ""))
            }
        }
        let matches = surfaces().filter {
            $0["id"] as? UInt32 == target.windowID && $0["pid"] as? Int32 == target.pid && $0["level"] as? Int == 0
        }
        report["ownedSource"] = ["windowID": target.windowID, "pid": target.pid, "bundleID": target.bundleID,
            "CGNormalWindowMatched": matches.count == 1, "SCShareableContentMatched": result.0,
            "SCShareableContentError": result.1]
        save()
        return matches.count == 1 && result.0
    }
    private func ownedHit() -> Fields {
        let hit = PublicReleaseUI.pointHit(point)
        let system = AXUIElementCreateSystemWide(); AXUIElementSetMessagingTimeout(system, 0.2)
        var node: AXUIElement?, value: CFTypeRef?
        let result = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &node)
        var pid: pid_t = 0
        if let node {
            AXUIElementGetPid(node, &pid)
            AXUIElementCopyAttributeValue(node, kAXIdentifierAttribute as CFString, &value)
        }
        let matches = panel.windowNumber > 0 && hit.matches(number: UInt32(panel.windowNumber), pid: getpid())
            && result == .success && pid == getpid() && value as? String == identifier
        return hit.fields.merging(["matchesOwnedControl": matches, "AXIdentifierMatches": value as? String == identifier]) { _, new in new }
    }
    private func present(_ mode: String) {
        generation += 1
        let current = generation
        let observer = PickerObserver { [weak self] event, windows, pids, displays in
            guard let self else { return }
            self.events.append(["generation": current, "currentGeneration": self.generation,
                "event": event, "windowIDs": windows, "ownerPIDs": pids, "displayIDs": displays,
                "elapsed": self.now - self.started])
            self.save()
        }
        self.observer = observer
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = mode == "window" ? .singleWindow : .singleDisplay
        config.allowsChangingSelectedContent = false
        if let id = Bundle.main.bundleIdentifier { config.excludedBundleIDs = [id] }
        picker.defaultConfiguration = config
        picker.add(observer); picker.isActive = true
        picker.present(using: mode == "window" ? .window : .display)
    }
    private func dismiss() {
        if let observer { picker.remove(observer) }
        observer = nil; picker.isActive = false
    }
    private func waitForNewUI() async -> [Fields] {
        let deadline = now + 4
        while now < deadline {
            let rows = newSurfaces()
            if !rows.isEmpty { await pause(0.3); return newSurfaces() }
            if events.contains(where: { $0["event"] as? String == "start-failed" && $0["generation"] as? Int == generation }) { break }
            await pause()
        }
        return newSurfaces()
    }
    private func clickOwned() -> Bool {
        guard CGPreflightPostEventAccess(), ownedHit()["matchesOwnedControl"] as? Bool == true,
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else { return false }
        for event in [down, up] {
            event.setIntegerValueField(.eventSourceUserData, value: control.eventTag)
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
        return true
    }
    private func positionControl(_ mode: String) {
        let x: CGFloat = mode == "window" ? 0 : 112.0 / 3
        control.frame = CGRect(x: x, y: 0, width: 56.0 / 3, height: 56)
        let center = panel.convertPoint(toScreen: CGPoint(x: control.frame.midX, y: control.frame.midY))
        point = CGPoint(x: center.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - center.y)
        panel.displayIfNeeded(); CATransaction.flush()
    }
    private func cancellation(_ mode: String) async -> Bool {
        positionControl(mode)
        control.reset(); control.invoke = { [weak self] in self?.dismiss() }
        var result: Fields = ["mode": mode, "status": "NOT_RUN", "hitBefore": ownedHit()]
        present(mode)
        let ui = await waitForNewUI()
        result["selectorSurfaces"] = ui; result["hitDuring"] = ownedHit()
        if !ui.isEmpty, clickOwned() {
            result["eventPairsPosted"] = 1
            let deadline = now + 3
            while now < deadline, control.actions == 0 || !newSurfaces().isEmpty { await pause() }
            result["status"] = "OBSERVED"
        } else { result["eventPairsPosted"] = 0; result["reason"] = "system-ui-or-owned-hit-unavailable" }
        result["received"] = control.fields
        result["activeAfterClick"] = picker.isActive
        result["surfacesAfterClick"] = newSurfaces()
        let passed = control.actions == 1 && !picker.isActive && newSurfaces().isEmpty
        result["cancelControlDismissedPicker"] = passed
        if !passed {
            dismiss()
            let deadline = now + 3
            while now < deadline, !newSurfaces().isEmpty { await pause() }
            result["surfacesAfterProgrammaticDeactivation"] = newSurfaces()
        }
        cases.append(result); save(); return passed
    }
    private func switchMode() async {
        var result: Fields = ["mode": "window-to-display", "status": "NOT_RUN"]
        positionControl("display")
        control.reset()
        control.invoke = { [weak self] in self?.dismiss(); self?.present("display") }
        present("window"); result["beforeSwitch"] = await waitForNewUI()
        result["hitDuring"] = ownedHit()
        if !newSurfaces().isEmpty, clickOwned() {
            await pause(1)
            result["eventPairsPosted"] = 1; result["status"] = "OBSERVED"
        }
        result["received"] = control.fields
        result["afterSwitch"] = newSurfaces()
        result["activeAfterSwitch"] = picker.isActive
        result["eventsAfterSwitch"] = events
        dismiss(); await pause(1)
        result["afterDismiss"] = newSurfaces()
        cases.append(result); save()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        started = now
        report = ["schema": 1, "status": "RUNNING", "operatingSystem": ProcessInfo.processInfo.operatingSystemVersionString,
                  "screenCapturePreflight": CGPreflightScreenCaptureAccess(), "postEventPreflight": CGPreflightPostEventAccess(),
                  "accessibilityTrusted": AXIsProcessTrusted(), "imagesCreated": false,
                  "releaseGate": false, "pid": getpid(), "uncovered": ["capture completion", "original pixel exclusion", "multiple displays"]]
        guard let primary = NSScreen.screens.first else { report["status"] = "NOT_RUN"; save(); NSApp.terminate(nil); return }
        let f = primary.visibleFrame
        let frame = CGRect(x: f.maxX - 72, y: f.midY - 28, width: 56, height: 56)
        panel = ControlPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .init(rawValue: 103); panel.isOpaque = true; panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        control = CancelControl(frame: CGRect(origin: .zero, size: frame.size))
        control.setAccessibilityElement(true); control.setAccessibilityRole(.button); control.setAccessibilityIdentifier(identifier)
        let content = NSView(frame: CGRect(origin: .zero, size: frame.size))
        content.addSubview(control); panel.contentView = content
        panel.backgroundColor = .windowBackgroundColor
        panel.orderFrontRegardless(); panel.displayIfNeeded(); CATransaction.flush()
        point = CGPoint(x: frame.midX, y: primary.frame.maxY - frame.midY)
        report["controlFrame"] = rectangle(frame); report["controlID"] = panel.windowNumber
        report["controlLevel"] = panel.level.rawValue
        let previousFrontmost = NSWorkspace.shared.frontmostApplication
        report["frontmostBeforeActivation"] = previousFrontmost?.processIdentifier as Any? ?? NSNull()
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            let activationDeadline = now + 2
            while NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid(), now < activationDeadline {
                await pause()
            }
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let activated = frontmost == getpid()
            report["frontmostAfterActivation"] = frontmost as Any? ?? NSNull()
            report["activationConfirmed"] = activated
            baseline = Set(surfaces().compactMap { $0["id"] as? UInt32 })
            report["baselineSurfaces"] = surfaces(); save()
            let sourceVerified = activated ? await verifyOwnedSource() : false
            if activated && sourceVerified {
                let first = await cancellation("window")
                // An empty, clean system presentation can be compared with
                // singleDisplay. A real residual layer stops following cases.
                if newSurfaces().isEmpty {
                    let second = await cancellation("display")
                    if first && second { await switchMode() }
                }
            } else {
                report["reason"] = activated ? "owned-normal-window-not-shareable" : "probe-did-not-become-frontmost"
            }
            dismiss()
            report["surfacesBeforeRestoringFrontmost"] = newSurfaces()
            panel.orderOut(nil)
            NSApp.deactivate()
            if let previousFrontmost, previousFrontmost.processIdentifier != getpid(), !previousFrontmost.isTerminated {
                _ = previousFrontmost.activate(options: [.activateIgnoringOtherApps])
                let restoreDeadline = now + 1
                while NSWorkspace.shared.frontmostApplication?.processIdentifier != previousFrontmost.processIdentifier,
                      now < restoreDeadline { await pause() }
            }
            report["frontmostAfterRestore"] = NSWorkspace.shared.frontmostApplication?.processIdentifier as Any? ?? NSNull()
            report["frontmostRestored"] = NSWorkspace.shared.frontmostApplication?.processIdentifier == previousFrontmost?.processIdentifier
            report["status"] = activated && sourceVerified ? "OBSERVED" : "NOT_RUN"
            report["desktopReadyForFollowingGUI"] = newSurfaces().isEmpty
            report["residualSurfaces"] = newSurfaces()
            report["elapsedSeconds"] = now - started
            save(); NSApp.terminate(nil)
        }
    }
}

@main private struct NativePickerProbeMain {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 3, #available(macOS 15.2, *),
              let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])),
              let manifest = (try? JSONSerialization.jsonObject(with: data)) as? Fields,
              let window = manifest["windowID"] as? NSNumber, window.int64Value > 0, window.uint64Value <= UInt64(UInt32.max),
              let pid = manifest["pid"] as? NSNumber, pid.int32Value > 0,
              let bundleID = manifest["bundleID"] as? String, !bundleID.isEmpty else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let source = OwnedPickerSource(windowID: window.uint32Value, pid: pid.int32Value, bundleID: bundleID)
        let delegate = PickerProbe(URL(fileURLWithPath: CommandLine.arguments[1]), target: source)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
