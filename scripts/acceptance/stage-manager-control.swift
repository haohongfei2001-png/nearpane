// Disposable cloud fixture: only public AppKit and Accessibility APIs.
// The Stage Manager setting is changed through its real System Settings switch.
import AppKit
import ApplicationServices

typealias Facts = [String: Any]
func emit(_ value: Facts) {
    let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    FileHandle.standardOutput.write(data + Data([10]))
}
func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func pump(_ interval: TimeInterval) {
    RunLoop.current.run(until: Date().addingTimeInterval(interval))
}
func stageSwitch(_ application: NSRunningApplication) -> AXUIElement? {
    let root = AXUIElementCreateApplication(application.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    var queue = (attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    var seen = Set<AXUIElement>()
    var matches: [AXUIElement] = []
    while let element = queue.popLast(), seen.count < 3000 {
        guard seen.insert(element).inserted else { continue }
        if attribute(element, kAXIdentifierAttribute) as? String == "stage-manager-on" { matches.append(element) }
        queue.append(contentsOf: attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
    }
    return matches.count == 1 ? matches[0] : nil
}

let arguments = CommandLine.arguments
guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" else {
    emit(["status": "NOT_RUN", "reason": "Disposable GitHub Actions desktop required"])
    exit(0)
}
let application = NSApplication.shared
if arguments.count == 4, arguments[1] == "window" {
    application.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: 300, y: 170, width: 560, height: 380),
        styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = arguments[2]
    window.isReleasedWhenClosed = false
    window.backgroundColor = arguments[2].hasSuffix("A") ? .systemBlue : .systemPurple
    let text = NSTextField(labelWithString: arguments[2] + "\nDisposable Stage Manager fixture")
    text.font = .systemFont(ofSize: 28, weight: .medium)
    text.textColor = .white
    text.frame = NSRect(x: 35, y: 130, width: 490, height: 130)
    window.contentView?.addSubview(text)
    window.makeKeyAndOrderFront(nil)
    application.activate(ignoringOtherApps: true)
    let data = try JSONSerialization.data(withJSONObject: ["pid": getpid(), "windowNumber": window.windowNumber])
    try data.write(to: URL(fileURLWithPath: arguments[3]), options: .atomic)
    application.run()
    exit(0)
}

func controlStage() -> Int {
    guard arguments.count == 3, arguments[1] == "stage", ["read", "on", "off"].contains(arguments[2]) else {
        emit(["status": "FAIL", "reason": "Expected stage read/on/off or window title receipt"])
        return 1
    }
    guard AXIsProcessTrusted() else {
        emit(["status": "NOT_RUN", "reason": "The cloud runner has no Accessibility permission for the System Settings control"])
        return 0
    }
    let identifier = "com.apple.systempreferences"
    let originallyOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty
    let pane = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension?stageManager")!
    guard NSWorkspace.shared.open(pane) else {
        emit(["status": "NOT_RUN", "reason": "System Settings could not open its Desktop and Dock pane"])
        return 0
    }
    var settings: NSRunningApplication?
    var control: AXUIElement?
    let deadline = Date().addingTimeInterval(15)
    repeat {
        settings = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first
        if let settings { control = stageSwitch(settings) }
        if control != nil { break }
        pump(0.15)
    } while Date() < deadline
    defer {
        if !originallyOpen, let settings {
            _ = settings.terminate()
            let closing = Date().addingTimeInterval(3)
            while !settings.isTerminated && Date() < closing { pump(0.1) }
        }
    }
    guard let control, let original = (attribute(control, kAXValueAttribute) as? NSNumber)?.boolValue else {
        emit(["status": "NOT_RUN", "reason": "The real stage-manager-on switch is unavailable in System Settings"])
        return 0
    }
    let target = arguments[2] == "read" ? original : arguments[2] == "on"
    if original == target {
        emit(["status": "OK", "original": original, "current": original, "changed": false])
        return 0
    }
    guard attribute(control, kAXEnabledAttribute) as? Bool == true else {
        emit(["status": "NOT_RUN", "original": original, "changed": false,
              "reason": "Stage Manager is disabled in this cloud desktop; separate display Spaces or platform support may be unavailable"])
        return 0
    }
    let pressed = AXUIElementPerformAction(control, kAXPressAction as CFString)
    guard pressed == .success else {
        emit(["status": "FAIL", "original": original, "changed": false,
              "reason": "System Settings rejected AXPress", "axError": pressed.rawValue])
        return 1
    }
    let end = Date().addingTimeInterval(8)
    repeat {
        if let settings, let fresh = stageSwitch(settings),
           let current = (attribute(fresh, kAXValueAttribute) as? NSNumber)?.boolValue, current == target {
            emit(["status": "OK", "original": original, "current": current, "changed": true])
            return 0
        }
        pump(0.15)
    } while Date() < end
    emit(["status": "FAIL", "original": original, "changed": true,
          "reason": "The requested Stage Manager state was not confirmed by System Settings; a confirmation pane may require attention"])
    return 1
}
exit(Int32(controlStage()))
