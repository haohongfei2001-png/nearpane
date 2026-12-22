// Disposable cloud fixture: only public AppKit and Accessibility APIs.
// The Stage Manager setting is changed through its real System Settings switch.
import AppKit
import ApplicationServices
import Darwin
import Security

typealias Facts = [String: Any]
var diagnosticErrors: [String] = []
func emit(_ value: Facts) {
    var value = value
    if !diagnosticErrors.isEmpty { value["diagnosticErrors"] = diagnosticErrors }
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
func descendants(_ roots: [AXUIElement]) -> [AXUIElement] {
    var queue = roots
    var seen = Set<AXUIElement>()
    var result: [AXUIElement] = []
    while let element = queue.popLast(), seen.count < 3000 {
        guard seen.insert(element).inserted else { continue }
        result.append(element)
        queue.append(contentsOf: attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
    }
    return result
}
func applicationElements(_ pid: pid_t) -> [AXUIElement] {
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.3)
    var roots = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
    // First-run panels can be exposed through the application/focus tree
    // before their host includes them in AXWindows.
    roots += attribute(root, kAXChildrenAttribute) as? [AXUIElement] ?? []
    for name in [kAXFocusedWindowAttribute, kAXFocusedUIElementAttribute] {
        if let value = attribute(root, name), CFGetTypeID(value) == AXUIElementGetTypeID() {
            roots.append(value as! AXUIElement)
        }
    }
    return descendants(roots)
}
func windowElements(_ application: NSRunningApplication) -> [AXUIElement] {
    applicationElements(application.processIdentifier)
}
func stageSwitch(_ application: NSRunningApplication) -> AXUIElement? {
    let matches = windowElements(application).filter {
        attribute($0, kAXIdentifierAttribute) as? String == "stage-manager-on"
    }
    return matches.count == 1 ? matches[0] : nil
}
func frame(_ element: AXUIElement) -> CGRect? {
    guard let position = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute),
          CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var extent = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
          AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
    return CGRect(origin: point, size: extent)
}
func actionNames(_ element: AXUIElement) -> (names: [String], error: AXError) {
    var names: CFArray?
    let error = AXUIElementCopyActionNames(element, &names)
    return (error == .success ? (names as? [String] ?? []) : [], error)
}
func nodeFacts(_ element: AXUIElement) -> Facts {
    var facts: Facts = [:]
    for (key, name) in [("role", kAXRoleAttribute), ("subrole", kAXSubroleAttribute),
                        ("title", kAXTitleAttribute), ("description", kAXDescriptionAttribute), ("identifier", kAXIdentifierAttribute),
                        ("value", kAXValueAttribute), ("enabled", kAXEnabledAttribute), ("modal", kAXModalAttribute)] {
        let value = attribute(element, name)
        facts[key] = (value as? String).map { $0 as Any } ?? (value as? NSNumber).map { $0 as Any } ?? NSNull()
    }
    let actions = actionNames(element)
    facts["actionNames"] = actions.names
    facts["actionNamesError"] = actions.error.rawValue
    facts["frame"] = frame(element).map(NSStringFromRect) ?? "unavailable"
    return facts
}
func observedText(_ elements: [AXUIElement]) -> [String] {
    var seen = Set<String>()
    return elements.flatMap { element in
        [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute].compactMap {
            (attribute(element, $0) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }.filter { !$0.isEmpty && seen.insert($0).inserted }
}
func mentionsStageManager(_ text: [String]) -> Bool {
    text.joined(separator: " ").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        .range(of: "Stage Manager", options: .caseInsensitive) != nil
}
func buttonLabels(_ element: AXUIElement) -> [String] {
    guard attribute(element, kAXRoleAttribute) as? String == kAXButtonRole else { return [] }
    return observedText(descendants([element]))
}
func hasButtonLabel(_ element: AXUIElement, _ choices: [String]) -> Bool {
    buttonLabels(element).contains { label in choices.contains { label.caseInsensitiveCompare($0) == .orderedSame } }
}
struct StageModal {
    let elements: [AXUIElement]
    let text: [String]
    var facts: Facts {
        var pid: pid_t = 0
        _ = AXUIElementGetPid(elements[0], &pid)
        return ["pid": pid, "owner": systemUIIdentity(pid) ?? ["verifiedAppleSystemUI": false],
                "observedText": text, "elements": elements.map(nodeFacts)]
    }
}
func stageModals(_ elements: [AXUIElement]) -> [StageModal] {
    var result: [StageModal] = []
    var candidates = elements.filter { element in
        let role = attribute(element, kAXRoleAttribute) as? String
        let subrole = attribute(element, kAXSubroleAttribute) as? String
        return role == kAXWindowRole || role == kAXSheetRole || subrole == kAXDialogSubrole
            || subrole == kAXSystemDialogSubrole || attribute(element, kAXModalAttribute) as? Bool == true
    }
    // Some first-run surfaces are an AXGroup beneath the application rather
    // than an AXWindow. Follow the explicit introduction button to the smallest
    // shared container with Not Now instead of rescanning every Settings group.
    for button in elements where hasButtonLabel(button, ["Turn On Stage Manager"]) {
        var current = button
        var seen = Set<AXUIElement>()
        for _ in 0..<16 {
            guard seen.insert(current).inserted,
                  let parent = attribute(current, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = parent as! AXUIElement
            guard attribute(current, kAXRoleAttribute) as? String == kAXGroupRole else { continue }
            if descendants([current]).contains(where: { hasButtonLabel($0, ["Not Now"]) }) {
                candidates.append(current)
                break
            }
        }
    }
    var seen = Set<AXUIElement>()
    for element in candidates where seen.insert(element).inserted {
        let role = attribute(element, kAXRoleAttribute) as? String
        let subrole = attribute(element, kAXSubroleAttribute) as? String
        let modal = role == kAXSheetRole || subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole
            || attribute(element, kAXModalAttribute) as? Bool == true
        guard modal || role == kAXWindowRole || role == kAXGroupRole else { continue }
        let contents = descendants([element])
        // The ordinary Desktop & Dock page itself mentions Stage Manager.
        // A non-modal window must contain an explicit Stage Manager confirmation.
        let explicitIntroduction = contents.contains { hasButtonLabel($0, ["Turn On Stage Manager"]) }
        guard modal || explicitIntroduction else { continue }
        if role == kAXGroupRole, !contents.contains(where: { hasButtonLabel($0, ["Not Now"]) }) { continue }
        let text = observedText(contents)
        guard mentionsStageManager(text) else { continue }
        result.append(StageModal(elements: contents, text: text))
    }
    // A containing window may also report AXModal; keep the Stage sheet/dialog itself.
    return result.filter { candidate in
        !result.contains { other in
            other.elements[0] != candidate.elements[0] && candidate.elements.contains(other.elements[0])
        }
    }
}
// Discover the live system UI owner instead of assuming a particular bundle
// hosts the first-run panel on every macOS release. Signing/path checks and AX
// element ownership are repeated before any confirmation action.
func processPath(_ pid: pid_t) -> String? {
    var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
    guard pid > 1, proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
    return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
}
func systemUIIdentity(_ pid: pid_t) -> Facts? {
    guard let path = processPath(pid) else { return nil }
    var live: SecCode?, requirement: SecRequirement?
    guard path.hasPrefix("/System/Library/") || path.hasPrefix("/System/Applications/System Settings.app/"),
          SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &live) == errSecSuccess,
          let live, SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
          let requirement, SecCodeCheckValidity(live, [], requirement) == errSecSuccess else { return nil }
    return ["pid": pid, "executablePath": path, "verifiedAppleSystemUI": true,
            "bundleIdentifier": NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "unavailable"]
}
var systemStageHostFacts: [Facts] = []
func systemStageModals(excluding excludedPID: pid_t? = nil) -> [StageModal] {
    var result: [StageModal] = []
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Facts] ?? []
    var candidates = Set(windows.compactMap { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value })
    if let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier { candidates.insert(foreground) }
    let system = AXUIElementCreateSystemWide()
    if let focused = attribute(system, kAXFocusedApplicationAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() {
        var pid: pid_t = 0
        if AXUIElementGetPid(focused as! AXUIElement, &pid) == .success { candidates.insert(pid) }
    }
    for id in ["com.apple.WindowManager", "com.apple.controlcenter", "com.apple.dock"] {
        for host in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
            candidates.insert(host.processIdentifier)
        }
    }
    systemStageHostFacts = []
    for pid in candidates.sorted() where pid != excludedPID {
        let identity = systemUIIdentity(pid)
        var facts = identity ?? ["pid": pid, "verifiedAppleSystemUI": false,
                                  "executablePath": processPath(pid) ?? "unavailable",
                                  "bundleIdentifier": NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "unavailable"]
        let modals: [StageModal]
        if identity != nil {
            let elements = applicationElements(pid)
            modals = stageModals(elements)
            facts["axElementCount"] = elements.count
            facts["stageModalCount"] = modals.count
        } else { modals = [] }
        facts["onScreenWindows"] = windows.filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid }.map { row -> Facts in
            ["windowID": row[kCGWindowNumber as String] ?? NSNull(), "bounds": row[kCGWindowBounds as String] ?? NSNull(),
             "layer": row[kCGWindowLayer as String] ?? NSNull()]
        }
        systemStageHostFacts.append(facts)
        result.append(contentsOf: modals)
    }
    return result
}
func pendingStageModals(_ settings: NSRunningApplication) -> [StageModal] {
    let candidates = stageModals(windowElements(settings)) + systemStageModals(excluding: settings.processIdentifier)
    var result: [StageModal] = []
    for candidate in candidates where !result.contains(where: { CFEqual($0.elements[0], candidate.elements[0]) }) {
        result.append(candidate)
    }
    return result
}

func prepareStageModal(_ modal: StageModal) -> Facts {
    var pid: pid_t = 0
    guard AXUIElementGetPid(modal.elements[0], &pid) == .success, let owner = systemUIIdentity(pid) else {
        return ["prepared": false, "reason": "Stage Manager introduction owner is not a verified Apple system UI process"]
    }
    var facts: Facts = ["owner": owner, "prepared": true]
    if let host = NSRunningApplication(processIdentifier: pid) { facts["activationRequested"] = host.activate(options: [.activateIgnoringOtherApps]) }
    let root = modal.elements[0]
    let window = attribute(root, kAXWindowAttribute).flatMap { value -> AXUIElement? in
        CFGetTypeID(value) == AXUIElementGetTypeID() ? (value as! AXUIElement) : nil
    } ?? root
    if actionNames(window).names.contains(kAXRaiseAction) {
        facts["raiseError"] = AXUIElementPerformAction(window, kAXRaiseAction as CFString).rawValue
    }
    return facts
}

// A frontmost Settings PID and a point inside AXFrame do not establish
// that a physical click would reach the switch. Record the system hit,
// without copying titles or text from any overlying window.
func switchHit(_ control: AXUIElement, at point: CGPoint) -> Facts {
    let root = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(root, 0.3)
    var hit: AXUIElement?
    let status = AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit)
    var facts: Facts = ["axError": status.rawValue, "matches": false, "point": [point.x, point.y]]
    guard status == .success, var element = hit else { return facts }
    var pid: pid_t = 0
    if AXUIElementGetPid(element, &pid) == .success { facts["hitPID"] = pid }
    for _ in 0..<8 {
        if CFEqual(element, control) {
            facts["matches"] = true
            break
        }
        guard let parent = attribute(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
        element = parent as! AXUIElement
    }
    return facts
}
func saveJSON(_ name: String, _ facts: Facts) {
    guard let path = ProcessInfo.processInfo.environment["NEARPANE_STAGE_MANAGER_DIAGNOSTICS"] else { return }
    do {
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: facts, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent(name), options: .atomic)
    } catch { diagnosticErrors.append("\(name): \(error)") }
}
func stageViewport(_ control: AXUIElement) -> (area: AXUIElement?, visible: CGRect?, facts: Facts) {
    var scrollAreas: [AXUIElement] = []
    var window: AXUIElement?
    var current = control
    var seen = Set<AXUIElement>()
    while seen.insert(current).inserted, seen.count <= 40 {
        let role = attribute(current, kAXRoleAttribute) as? String
        if role == kAXScrollAreaRole { scrollAreas.append(current) }
        if role == kAXWindowRole { window = current; break }
        guard let parent = attribute(current, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
        current = parent as! AXUIElement
    }
    if window == nil, let owner = attribute(control, kAXWindowAttribute), CFGetTypeID(owner) == AXUIElementGetTypeID() {
        window = (owner as! AXUIElement)
    }
    var visible = window.flatMap(frame)
    for area in scrollAreas {
        if let bounds = frame(area), let previous = visible { visible = previous.intersection(bounds) }
        else { visible = nil }
    }
    if scrollAreas.isEmpty { visible = nil }
    // Only an actual ancestor of this unique Stage control can receive a page action.
    let area = scrollAreas.first { actionNames($0).names.contains("AXScrollDownByPage") } ?? scrollAreas.first
    return (area, visible, ["scrollAncestors": scrollAreas.map(nodeFacts),
                           "windowFrame": window.flatMap(frame).map(NSStringFromRect) ?? "unavailable",
                           "visibleFrame": visible.map(NSStringFromRect) ?? "unavailable"])
}
func scrollStageViewport(_ settings: NSRunningApplication, _ viewport: CGRect?) -> Facts {
    var facts: Facts = ["action": "CGEventPixelScroll", "deltaPixels": -150, "posted": false,
                        "postEventPermitted": CGPreflightPostEventAccess(), "settingsPID": settings.processIdentifier,
                        "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1,
                        "visibleFrame": viewport.map(NSStringFromRect) ?? "unavailable"]
    guard CGPreflightPostEventAccess(), let viewport, !viewport.isEmpty,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == settings.processIdentifier,
          let previous = CGEvent(source: nil)?.location else {
        facts["reason"] = "Existing event permission, visible Stage viewport or frontmost Settings is unavailable"
        return facts
    }
    let point = CGPoint(x: viewport.midX, y: viewport.midY)
    facts["point"] = [point.x, point.y]
    facts["previousCursor"] = [previous.x, previous.y]
    guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
          let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -150, wheel2: 0, wheel3: 0) else {
        facts["reason"] = "The public mouse/scroll event could not be allocated"
        return facts
    }
    defer {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: previous, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    move.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.05)
    guard let actual = CGEvent(source: nil)?.location, viewport.contains(actual),
          hypot(actual.x - point.x, actual.y - point.y) <= 2,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == settings.processIdentifier else {
        facts["reason"] = "The pointer did not reach the Stage viewport in frontmost Settings"
        return facts
    }
    scroll.location = point
    scroll.flags = []
    scroll.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    scroll.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.35)
    facts["posted"] = true // CGEvent.post has no return status; subsequent AX geometry verifies its effect.
    return facts
}
func clickStageSwitch(_ settings: NSRunningApplication, original: Bool) -> Facts {
    var facts: Facts = ["action": "CGEventMouseClick", "posted": false,
                        "postEventPermitted": CGPreflightPostEventAccess(), "settingsPID": settings.processIdentifier,
                        "frontmostPID": NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1]
    guard CGPreflightPostEventAccess(),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == settings.processIdentifier,
          let previous = CGEvent(source: nil)?.location,
          let control = stageSwitch(settings), let bounds = frame(control), !bounds.isEmpty else {
        facts["reason"] = "Existing event permission, the unique Stage switch or frontmost Settings is unavailable"
        return facts
    }
    let viewport = stageViewport(control)
    facts["control"] = nodeFacts(control)
    facts["visibleFrame"] = viewport.visible.map(NSStringFromRect) ?? "unavailable"
    guard viewport.visible?.contains(bounds) == true,
          attribute(control, kAXEnabledAttribute) as? Bool == true,
          (attribute(control, kAXValueAttribute) as? NSNumber)?.boolValue == original else {
        facts["reason"] = "The Stage switch is no longer visible, enabled or at its observed original value"
        return facts
    }
    let point = CGPoint(x: bounds.midX, y: bounds.midY)
    facts["point"] = [point.x, point.y]
    facts["previousCursor"] = [previous.x, previous.y]
    guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left),
          let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
          let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
        facts["reason"] = "The public mouse click events could not be allocated"
        return facts
    }
    defer {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: previous, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    move.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.05)
    guard let actual = CGEvent(source: nil)?.location, bounds.contains(actual),
          hypot(actual.x - point.x, actual.y - point.y) <= 2,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == settings.processIdentifier,
          let latest = stageSwitch(settings), frame(latest) == bounds,
          stageViewport(latest).visible?.contains(bounds) == true,
          attribute(latest, kAXEnabledAttribute) as? Bool == true,
          (attribute(latest, kAXValueAttribute) as? NSNumber)?.boolValue == original else {
        facts["reason"] = "The pointer or latest visible Stage switch no longer matches the intended click"
        return facts
    }
    let hit = switchHit(latest, at: point)
    facts["hit"] = hit
    guard hit["matches"] as? Bool == true else {
        facts["reason"] = "The actual hit is not the unique Stage Manager switch"
        return facts
    }
    for event in [down, up] {
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 1)
    }
    down.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.05)
    up.post(tap: .cghidEventTap)
    facts["posted"] = true // Posting is an attempt; only the later native value readback establishes the result.
    return facts
}
func revealStageSwitch(_ settings: NSRunningApplication) -> AXUIElement? {
    var steps: [Facts] = []
    var triedScrollToVisible = false
    var triedWheelFallback = false
    for index in 0...6 {
        guard let control = stageSwitch(settings) else {
            steps.append(["reason": "The unique stage-manager-on control disappeared during reveal"])
            break
        }
        let viewport = stageViewport(control)
        let actions = actionNames(control)
        var step = viewport.facts
        step["index"] = index
        step["control"] = nodeFacts(control)
        let contained = frame(control).map { bounds in
            !bounds.isEmpty && viewport.visible?.contains(bounds) == true
        } ?? false
        step["contained"] = contained
        if contained {
            steps.append(step)
            saveJSON("reveal.json", ["status": "VISIBLE", "steps": steps])
            diagnose("visible", settings: settings, details: step)
            return control
        }
        guard index < 6, !triedWheelFallback else { steps.append(step); break }
        let element: AXUIElement
        let action: String
        if !triedScrollToVisible, actions.names.contains("AXScrollToVisible") {
            triedScrollToVisible = true
            element = control
            action = "AXScrollToVisible"
        } else if let area = viewport.area, actionNames(area).names.contains("AXScrollDownByPage") {
            element = area
            action = "AXScrollDownByPage"
        } else {
            step["reason"] = "Neither the Stage control nor its scroll ancestors advertise a supported reveal action"
            steps.append(step)
            break
        }
        let result = AXUIElementPerformAction(element, action as CFString)
        step["action"] = action
        step["axError"] = result.rawValue
        steps.append(step)
        saveJSON("reveal.json", ["status": "REVEALING", "steps": steps])
        if result != .success, action == "AXScrollDownByPage" {
            guard result == .cannotComplete else { break }
            triedWheelFallback = true
            let fallback = scrollStageViewport(settings, viewport.visible)
            steps.append(fallback)
            saveJSON("reveal.json", ["status": "REVEALING", "steps": steps])
            diagnose("scroll-fallback", settings: settings, details: fallback)
            guard fallback["posted"] as? Bool == true else { break }
        }
        pump(0.25)
    }
    saveJSON("reveal.json", ["status": "FAIL", "steps": steps])
    return nil
}
func submitStageSwitch(_ settings: NSRunningApplication, expected: Bool) -> Facts {
    guard revealStageSwitch(settings) != nil,
          let control = stageSwitch(settings), let bounds = frame(control), !bounds.isEmpty,
          stageViewport(control).visible?.contains(bounds) == true,
          attribute(control, kAXEnabledAttribute) as? Bool == true,
          (attribute(control, kAXValueAttribute) as? NSNumber)?.boolValue == expected else {
        return ["submitted": false, "reason": "The unique Stage switch was not visible, enabled and at the latest observed value"]
    }
    if actionNames(control).names.contains(kAXPressAction) {
        let hit = switchHit(control, at: CGPoint(x: bounds.midX, y: bounds.midY))
        let before = nodeFacts(control)
        guard settings.isActive, let fresh = stageSwitch(settings), frame(fresh) == bounds,
              stageViewport(fresh).visible?.contains(bounds) == true,
              attribute(fresh, kAXEnabledAttribute) as? Bool == true,
              (attribute(fresh, kAXValueAttribute) as? NSNumber)?.boolValue == expected else {
            return ["submitted": false, "reason": "System Settings or the switch changed before AXPress"]
        }
        let action = AXUIElementPerformAction(fresh, kAXPressAction as CFString)
        return ["action": kAXPressAction, "axError": action.rawValue, "control": before, "hit": hit,
                "submitted": action == .success || action == .cannotComplete]
    }
    var facts = clickStageSwitch(settings, original: expected)
    facts["submitted"] = facts["posted"] as? Bool == true
    return facts
}
func diagnose(_ name: String, settings: NSRunningApplication?, details: Facts = [:]) {
    let elements = settings.map(windowElements) ?? []
    let controls = elements.filter {
        let identifier = attribute($0, kAXIdentifierAttribute) as? String ?? ""
        return identifier.hasPrefix("stage-manager") || mentionsStageManager(observedText([$0]))
    }
    let modals = settings.map(pendingStageModals) ?? []
    var facts: Facts = ["stageControls": controls.map(nodeFacts), "stageModals": modals.map(\.facts),
                        "systemUIHosts": systemStageHostFacts, "details": details, "accessibilityTrusted": AXIsProcessTrusted()]
    saveJSON(name + ".json", facts)
    guard let settings, let path = ProcessInfo.processInfo.environment["NEARPANE_STAGE_MANAGER_DIAGNOSTICS"] else { return }
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Facts] ?? []
    let modalOwners = Set(modals.compactMap { modal -> pid_t? in
        var pid: pid_t = 0
        return AXUIElementGetPid(modal.elements[0], &pid) == .success ? pid : nil
    })
    var captures: [Facts] = []
    for window in windows {
        guard let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              owner == settings.processIdentifier || modalOwners.contains(owner) else { continue }
        guard let number = window[kCGWindowNumber as String] as? NSNumber,
              let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let width = bounds["Width"] as? NSNumber, let height = bounds["Height"] as? NSNumber,
              width.doubleValue > 20, height.doubleValue > 20 else { continue }
        let kind = owner == settings.processIdentifier ? "settings" : "stage-introduction"
        let filename = "\(name)-\(kind)-\(number.uint32Value).png"
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-l", number.stringValue, URL(fileURLWithPath: path).appendingPathComponent(filename).path]
        capture.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        capture.standardError = errors
        do {
            try capture.run()
            capture.waitUntilExit()
            captures.append(["file": filename, "ownerPID": owner, "windowID": number, "bounds": bounds, "exitStatus": capture.terminationStatus,
                             "stderr": String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""])
        } catch { captures.append(["file": filename, "windowID": number, "error": String(describing: error)]) }
    }
    facts["screenshots"] = captures
    saveJSON(name + ".json", facts)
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
        diagnose("unavailable", settings: nil, details: ["reason": "Accessibility permission is unavailable"])
        emit(["status": "NOT_RUN", "reason": "The cloud runner has no Accessibility permission for the System Settings control"])
        return 0
    }
    let identifier = "com.apple.systempreferences"
    let originallyOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty
    let pane = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension?stageManager")!
    guard NSWorkspace.shared.open(pane) else {
        diagnose("unavailable", settings: NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first,
                 details: ["reason": "System Settings did not open its Desktop and Dock pane"])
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
        diagnose("unavailable", settings: settings, details: ["reason": "The stage-manager-on switch is unavailable"])
        emit(["status": "NOT_RUN", "reason": "The real stage-manager-on switch is unavailable in System Settings"])
        return 0
    }
    let target = arguments[2] == "read" ? original : arguments[2] == "on"
    // Persist the original value before any action, including if the caller later times out.
    saveJSON("state.json", ["original": original, "requested": target, "settingsOriginallyOpen": originallyOpen])
    guard diagnosticErrors.isEmpty else {
        emit(["status": "FAIL", "original": original, "changed": false,
              "reason": "Could not checkpoint the original Stage Manager setting"])
        return 1
    }
    guard let settings else { return 1 }
    diagnose("before", settings: settings, details: ["original": original, "requested": target])
    let initialModals = pendingStageModals(settings)
    if arguments[2] == "read", !initialModals.isEmpty {
        emit(["status": "NOT_RUN", "original": original, "current": original, "changed": false,
              "pendingStageManagerModalCount": initialModals.count,
              "reason": "A Stage Manager introduction is pending; the read command does not dismiss or confirm it"])
        return 0
    }
    if original != target, initialModals.isEmpty, attribute(control, kAXEnabledAttribute) as? Bool != true {
        emit(["status": "NOT_RUN", "original": original, "changed": false,
              "reason": "Stage Manager is disabled in this cloud desktop; separate display Spaces or platform support may be unavailable"])
        return 0
    }
    var switchAction: Facts?
    var end = Date().addingTimeInterval(15)
    var lastReadback: Bool?
    var confirmation: Facts?
    var observedModal = false
    var prepared = Set<AXUIElement>()
    var pendingCount = initialModals.count
    var consecutiveReadbacks = 0
    var observations: [Facts] = []
    repeat {
        lastReadback = stageSwitch(settings).flatMap { (attribute($0, kAXValueAttribute) as? NSNumber)?.boolValue }
        let modals = pendingStageModals(settings)
        pendingCount = modals.count
        observations.append(["current": lastReadback.map { $0 as Any } ?? NSNull(), "pendingStageManagerModalCount": pendingCount])
        saveJSON("readbacks.json", ["observations": observations])
        if !modals.isEmpty, !observedModal {
            observedModal = true
            saveJSON("stage-confirmations.json", ["modals": modals.map(\.facts), "systemUIHosts": systemStageHostFacts])
            diagnose("modal-observed", settings: settings)
        }
        if arguments[2] != "read", confirmation == nil, modals.count == 1 {
            let modal = modals[0]
            if prepared.insert(modal.elements[0]).inserted {
                // The introduction can be inactive and its buttons disabled
                // until raised. Re-read its real controls on the next sample.
                let preparation = prepareStageModal(modal)
                saveJSON("confirmation-preparation.json", preparation)
                if preparation["prepared"] as? Bool != true { break }
            } else {
                let choices = target ? ["Turn On Stage Manager", "Turn On"] : ["Not Now"]
                let buttons = modal.elements.filter {
                    hasButtonLabel($0, choices) && attribute($0, kAXEnabledAttribute) as? Bool == true
                        && actionNames($0).names.contains(kAXPressAction)
                }
                // Each candidate is one AX element, even when title, value and
                // description expose the same label. Ambiguity never clicks.
                if buttons.count == 1 {
                    var owner: pid_t = 0
                    guard AXUIElementGetPid(buttons[0], &owner) == .success, let identity = systemUIIdentity(owner) else { break }
                    let button = nodeFacts(buttons[0])
                    let action = AXUIElementPerformAction(buttons[0], kAXPressAction as CFString)
                    confirmation = ["observedText": modal.text, "owner": identity, "button": button,
                                    "action": kAXPressAction, "requested": target, "axError": action.rawValue]
                    saveJSON("confirmation-action.json", confirmation!)
                    if action != .success && action != .cannotComplete { break }
                    end = Date().addingTimeInterval(8)
                }
            }
        }
        if lastReadback == target, modals.isEmpty {
            consecutiveReadbacks += 1
            if consecutiveReadbacks >= 2 {
                var result: Facts = ["status": "OK", "original": original, "current": target, "changed": original != target,
                                     "pendingStageManagerModalCount": 0, "readbackConfirmations": consecutiveReadbacks,
                                     "stageManagerModalObserved": observedModal]
                if let switchAction { result["switchAction"] = switchAction }
                if let confirmation { result["confirmation"] = confirmation }
                diagnose("confirmed", settings: settings, details: result)
                // Diagnostic capture also yields to the system. A late first-
                // run panel must not slip past the final successful receipt.
                guard stageSwitch(settings).flatMap({ (attribute($0, kAXValueAttribute) as? NSNumber)?.boolValue }) == target,
                      pendingStageModals(settings).isEmpty else {
                    consecutiveReadbacks = 0
                    continue
                }
                emit(result)
                return 0
            }
        } else { consecutiveReadbacks = 0 }
        if arguments[2] != "read", modals.isEmpty, let current = lastReadback, current != target,
           switchAction == nil, confirmation == nil || !target {
            // One switch attempt only. A submitted Turn On confirmation owns
            // the transition; a delayed readback must not toggle it again.
            if !settings.isActive {
                settings.activate(options: [.activateIgnoringOtherApps])
                let focusDeadline = Date().addingTimeInterval(2)
                while !settings.isActive && Date() < focusDeadline { pump(0.1) }
            }
            switchAction = submitStageSwitch(settings, expected: current)
            saveJSON("switch-action.json", switchAction!)
            if switchAction?["submitted"] as? Bool != true { break }
            end = Date().addingTimeInterval(15)
        }
        pump(0.15)
    } while Date() < end
    var result: Facts = ["status": "FAIL", "original": original,
                         "changeRequested": (switchAction?["submitted"] as? Bool == true) || confirmation != nil, "requested": target,
                         "lastReadback": lastReadback.map { $0 as Any } ?? NSNull(),
                         "pendingStageManagerModalCount": pendingCount, "readbackConfirmations": consecutiveReadbacks,
                         "stageManagerModalObserved": observedModal,
                         "reason": "System Settings did not confirm the requested Stage Manager state with its native control and no pending Stage Manager modal"]
    if let switchAction { result["switchAction"] = switchAction }
    if let confirmation { result["confirmation"] = confirmation }
    diagnose("failed", settings: settings, details: result)
    emit(result)
    return 1
}
exit(Int32(controlStage()))
