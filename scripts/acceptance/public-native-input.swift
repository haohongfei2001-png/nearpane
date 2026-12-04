// One externally observed control, one stable hover, physical click or bounded drag. No activation,
// AXPress, application launch, permission request, retry, or cursor restoration.
// Build: xcrun swiftc -parse-as-library public-native-input.swift -o public-native-input
// Usage: public-native-input preflight|perform /absolute/request.json
// Copy target from public-000-session inspect, window from public-000-ui windows,
// and selector from its tree. Coordinates are read from that live AX node.
// Request: {"schema":1,"action":"click","expiresUptime":UPTIME_PLUS_60,
//   "target":{"pid":PID,"birthSeconds":SECONDS,"birthMicros":MICROS,
//     "bundleID":"ID","bundlePath":"/canonical/App.app","liveCDHash":"HASH"},
//   "window":{"number":WINDOW_ID,"bounds":[X,Y,WIDTH,HEIGHT]},
//   "selector":{"identifier":"OBSERVED_AX_IDENTIFIER"}}
// action:"hover" uses the same identity, live-hit and hover-stability checks,
// then returns HOVER_POSTED without any mouse-button event. It accepts no destination.
// For action:"drag", add "destination":{"target":{...},"window":{...},"selector":{...}}.
// Source is an observed Nearpane thumbnail. Destination must be a real editable
// AXTextArea/AXTextField; generic groups, unverified drop zones and buttons are refused.
// A selector may instead contain exactly role + description. Neither is a regex.
// A successful receipt means CGEvent.post returned, not that business work passed.
import AppKit
import ApplicationServices
import Darwin
import Security

private struct Refusal: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

@main @MainActor struct PublicNativeInput {
    private static var lastInputState: [String: Any] = [:]

    struct Pin: Decodable {
        let pid: Int32
        let birthSeconds, birthMicros: UInt64
        let bundleID, bundlePath, liveCDHash: String

        func validateShape() throws {
            guard pid > 1, pid != getpid(), birthSeconds > 0, birthMicros < 1_000_000,
                  !bundleID.isEmpty, bundleID.count <= 256,
                  bundlePath.hasPrefix("/"), bundlePath.hasSuffix(".app"),
                  [40, 64].contains(liveCDHash.count),
                  liveCDHash.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw Refusal("invalidProcessPin") }
        }
    }
    struct WindowPin: Decodable {
        let number: UInt32
        let bounds: [Double]
        func rect() throws -> CGRect {
            guard number > 0, bounds.count == 4, bounds.allSatisfy(\.isFinite), bounds[2] > 0, bounds[3] > 0 else {
                throw Refusal("invalidWindowPin")
            }
            return CGRect(x: bounds[0], y: bounds[1], width: bounds[2], height: bounds[3])
        }
    }
    struct Selector: Decodable {
        let identifier, role, description: String?
        func validate() throws {
            if let identifier {
                guard !identifier.isEmpty, identifier.count <= 512, role == nil, description == nil else {
                    throw Refusal("selectorMustBeIdentifierOrRoleAndDescription")
                }
            } else {
                guard let role, !role.isEmpty, role.count <= 128,
                      let description, !description.isEmpty, description.count <= 512 else {
                    throw Refusal("selectorMustBeIdentifierOrRoleAndDescription")
                }
            }
        }
    }
    struct Request: Decodable {
        let schema: Int
        let action: String
        let expiresUptime: Double
        let target: Pin
        let window: WindowPin
        let selector: Selector
        let destination: Endpoint?
    }
    struct Endpoint: Decodable {
        let target: Pin
        let window: WindowPin
        let selector: Selector
        func request(expires: Double) -> Request {
            Request(schema: 1, action: "click", expiresUptime: expires, target: target,
                    window: window, selector: selector, destination: nil)
        }
    }
    struct Snapshot {
        let control: AXUIElement
        let bounds: CGRect
        let identifier, role, description: String
        var point: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
        func matches(_ other: Snapshot) -> Bool {
            bounds == other.bounds && identifier == other.identifier && role == other.role && description == other.description
        }
    }

    static func birth(_ pid: pid_t) throws -> (UInt64, UInt64) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid() else { throw Refusal("processOwnerOrBirthUnavailable") }
        return (info.pbi_start_tvsec, info.pbi_start_tvusec)
    }
    static func validate(_ pin: Pin) throws {
        try pin.validateShape()
        let expected = (pin.birthSeconds, pin.birthMicros)
        guard try birth(pin.pid) == expected,
              let app = NSRunningApplication(processIdentifier: pin.pid), !app.isTerminated,
              let bundle = app.bundleURL?.resolvingSymlinksInPath(), bundle.path == pin.bundlePath,
              app.bundleIdentifier == pin.bundleID,
              let executable = app.executableURL?.resolvingSymlinksInPath(),
              let disk = Bundle(url: bundle), disk.bundleIdentifier == pin.bundleID,
              disk.executableURL?.resolvingSymlinksInPath().path == executable.path else {
            throw Refusal("pinnedProcessChanged")
        }
        var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pin.pid, &bytes, UInt32(bytes.count)) > 0,
              URL(fileURLWithPath: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
                .resolvingSymlinksInPath().path == executable.path else { throw Refusal("kernelExecutableMismatch") }
        var live: SecCode?, code: SecStaticCode?, signing: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pin.pid] as CFDictionary,
                  [], &live) == errSecSuccess, let live,
              SecCodeCheckValidity(live, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(live, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let fields = signing as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data,
              hash.map({ String(format: "%02x", $0) }).joined() == pin.liveCDHash,
              try birth(pin.pid) == expected, !app.isTerminated else { throw Refusal("liveSignatureOrProcessChanged") }
    }
    static func consoleAndInput(ownedLeftButton: Bool = false) throws {
        // On the observed macOS 27 session the Fn flag remained set while every
        // key, including Fn (63), was up. A flag alone is not evidence of an
        // operator holding Fn; the actual key-state check below still refuses it.
        let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskHelp]
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let heldKeys = (UInt16(0)...UInt16(127)).filter { CGEventSource.keyState(.combinedSessionState, key: $0) }
        let buttons = NSEvent.pressedMouseButtons
        let accessibilityTrusted = AXIsProcessTrusted()
        let eventPostPermitted = CGPreflightPostEventAccess()
        lastInputState = [
            "flagsRaw": flags.rawValue, "blockingModifierFlagsRaw": flags.intersection(modifiers).rawValue,
            "secondaryFnFlag": flags.contains(.maskSecondaryFn), "numericPadFlag": flags.contains(.maskNumericPad),
            "nonCoalescedFlag": flags.contains(.maskNonCoalesced), "fnKeyCode": 63,
            "fnKeyDown": heldKeys.contains(63), "heldKeyCodes": heldKeys.map { Int($0) },
            "mouseButtons": buttons, "expectedMouseButtons": ownedLeftButton ? 1 : 0,
            "accessibilityTrusted": accessibilityTrusted, "eventPostPermitted": eventPostPermitted
        ]
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              accessibilityTrusted, eventPostPermitted,
              buttons == (ownedLeftButton ? 1 : 0), flags.intersection(modifiers).isEmpty else {
            throw Refusal("consolePermissionOrHeldInput")
        }
        guard heldKeys.isEmpty else { throw Refusal("keyboardKeyHeld") }
        // During our drag, our own down/move events must not be mistaken for
        // another operator. Held keys, console and cursor checks remain active.
        if ownedLeftButton { return }
        for type: CGEventType in [.keyDown, .keyUp, .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                  .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel] {
            guard CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type) >= 0.25 else {
                throw Refusal("physicalInputRecentlyActive")
            }
        }
    }
    static func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }
    static func text(_ element: AXUIElement, _ key: String) -> String { attr(element, key) as? String ?? "" }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = attr(element, kAXPositionAttribute), let s = attr(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
              point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func checkWindow(_ request: Request) throws -> CGRect {
        let expected = try request.window.rect()
        guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            throw Refusal("windowServerUnavailable")
        }
        let matches = rows.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == request.window.number }
        guard matches.count == 1, let row = matches.first,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == request.target.pid,
              (row[kCGWindowIsOnscreen as String] as? Bool) == true,
              ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
              let raw = row[kCGWindowBounds as String] as? NSDictionary,
              CGRect(dictionaryRepresentation: raw) == expected else { throw Refusal("pinnedWindowChangedOrHidden") }
        return expected
    }
    static func node(_ request: Request, window: CGRect) throws -> Snapshot {
        let application = AXUIElementCreateApplication(request.target.pid)
        _ = AXUIElementSetMessagingTimeout(application, 1)
        guard let windows = attr(application, kAXWindowsAttribute) as? [AXUIElement] else { throw Refusal("AXWindowsUnavailable") }
        let numbered = windows.filter { (attr($0, "AXWindowNumber") as? NSNumber)?.uint32Value == request.window.number }
        let roots = numbered.isEmpty ? windows.filter { attr($0, "AXWindowNumber") == nil && frame($0) == window } : numbered
        guard roots.count == 1, let root = roots.first, frame(root) == window else { throw Refusal("AXWindowAmbiguousOrChanged") }
        var seen = Set<AXUIElement>(), matches: [AXUIElement] = []
        func visit(_ element: AXUIElement, depth: Int) throws {
            guard seen.insert(element).inserted else { return }
            guard seen.count <= 4000, depth <= 48 else { throw Refusal("AXTreeExceededBound") }
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == request.target.pid else { throw Refusal("foreignAXElement") }
            if let identifier = request.selector.identifier {
                if text(element, kAXIdentifierAttribute) == identifier { matches.append(element) }
            } else if text(element, kAXRoleAttribute) == request.selector.role,
                      text(element, kAXDescriptionAttribute) == request.selector.description { matches.append(element) }
            for child in attr(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { try visit(child, depth: depth + 1) }
        }
        try visit(root, depth: 0)
        guard matches.count == 1, let control = matches.first, attr(control, kAXEnabledAttribute) as? Bool != false,
              text(control, kAXSubroleAttribute) != "AXSecureTextField", let box = frame(control), window.contains(box) else {
            throw Refusal("controlMissingAmbiguousDisabledOrOffscreen")
        }
        return Snapshot(control: control, bounds: box, identifier: text(control, kAXIdentifierAttribute),
                        role: text(control, kAXRoleAttribute), description: text(control, kAXDescriptionAttribute))
    }
    static func hit(_ snapshot: Snapshot, target: Pin) throws {
        let point = snapshot.point
        guard NSScreen.screens.contains(where: { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayBounds(id.uint32Value).contains(point)
        }) else { throw Refusal("controlPointOutsideActiveDisplays") }
        let system = AXUIElementCreateSystemWide()
        _ = AXUIElementSetMessagingTimeout(system, 1)
        var value: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &value) == .success,
              var current = value else { throw Refusal("actualAXHitUnavailable") }
        // A display-sized Dock backing surface may precede an interactive app in
        // CGWindowList. The system AX hit must resolve to this exact control or
        // its descendant, in addition to the separately pinned CG window frame.
        var seen = Set<AXUIElement>()
        for _ in 0..<64 {
            var owner: pid_t = 0
            guard seen.insert(current).inserted, AXUIElementGetPid(current, &owner) == .success,
                  owner == target.pid else { break }
            if [kAXTextAreaRole, kAXTextFieldRole].contains(snapshot.role), text(current, kAXRoleAttribute) == kAXButtonRole { break }
            if CFEqual(current, snapshot.control) { return }
            guard let parent = attr(current, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = parent as! AXUIElement
        }
        throw Refusal("actualAXHitDoesNotResolveToSelectedControl")
    }
    static func inspect(_ request: Request, duringDrag: Bool = false) throws -> Snapshot {
        let remaining = request.expiresUptime - ProcessInfo.processInfo.systemUptime
        guard request.schema == 1, ["hover", "click", "drag"].contains(request.action), remaining.isFinite, remaining > 0, remaining <= 120 else {
            throw Refusal("unsupportedOrExpiredRequest")
        }
        try request.selector.validate()
        try validate(request.target)
        try consoleAndInput(ownedLeftButton: duringDrag)
        let window = try checkWindow(request)
        let snapshot = try node(request, window: window)
        try hit(snapshot, target: request.target)
        try validate(request.target)
        _ = try checkWindow(request)
        try consoleAndInput(ownedLeftButton: duringDrag)
        return snapshot
    }
    static func editableDrop(_ snapshot: Snapshot) throws {
        var settable = DarwinBoolean(false)
        guard [kAXTextAreaRole, kAXTextFieldRole].contains(snapshot.role),
              AXUIElementIsAttributeSettable(snapshot.control, kAXValueAttribute as CFString, &settable) == .success,
              settable.boolValue else { throw Refusal("destinationMustBeAnObservedEditableInput") }
    }
    static func unchanged(_ snapshot: Snapshot, request: Request) throws {
        _ = try checkWindow(request)
        var owner: pid_t = 0
        guard try birth(request.target.pid) == (request.target.birthSeconds, request.target.birthMicros),
              AXUIElementGetPid(snapshot.control, &owner) == .success, owner == request.target.pid,
              frame(snapshot.control) == snapshot.bounds,
              text(snapshot.control, kAXIdentifierAttribute) == snapshot.identifier,
              text(snapshot.control, kAXRoleAttribute) == snapshot.role,
              text(snapshot.control, kAXDescriptionAttribute) == snapshot.description,
              attr(snapshot.control, kAXEnabledAttribute) as? Bool != false else { throw Refusal("dragEndpointChanged") }
    }
    static func numbers(_ rect: CGRect) -> [Double] { [rect.minX, rect.minY, rect.width, rect.height].map(Double.init) }
    static func requireCursor(_ point: CGPoint) throws {
        guard let actual = CGEvent(source: nil)?.location, abs(actual.x - point.x) <= 0.5, abs(actual.y - point.y) <= 0.5 else {
            throw Refusal("pointerChangedAfterOwnedHover")
        }
    }
    static func mouse(_ type: CGEventType, point: CGPoint, source: CGEventSource? = nil) throws -> CGEvent {
        guard let eventSource = source ?? CGEventSource(stateID: .combinedSessionState),
              let event = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else {
            throw Refusal("eventAllocationFailed")
        }
        event.flags = []
        event.setIntegerValueField(.mouseEventClickState, value: 1)
        return event
    }
    static func post(_ event: CGEvent, name: String, receipt: inout [String: Any]) {
        event.post(tap: .cghidEventTap)
        var events = receipt["postedEvents"] as? [[String: Any]] ?? []
        events.append(["type": name, "uptime": ProcessInfo.processInfo.systemUptime])
        receipt["postedEvents"] = events
    }
    static func drag(_ source: Snapshot, request: Request, destination: Request, baseline: Snapshot,
                     receipt: inout [String: Any]) throws {
        guard request.target.bundleID == "com.holdsnow.nearpane.alpha",
              [kAXImageRole, kAXButtonRole].contains(source.role),
              destination.target.pid != request.target.pid else { throw Refusal("dragRequiresObservedNearpaneThumbnailAndExternalInput") }
        let target = try inspect(destination)
        try editableDrop(target)
        guard target.matches(baseline) else { throw Refusal("destinationChangedDuringSourceHover") }
        let dx = target.point.x - source.point.x, dy = target.point.y - source.point.y
        let distance = hypot(dx, dy)
        guard distance >= 16 else { throw Refusal("dragEndpointsTooClose") }
        // Cross the production thumbnail's four-point drag threshold first,
        // then one short, finite path. All events exist before MouseDown.
        let fractions = [CGFloat(5) / distance, CGFloat(9) / distance] + (1...24).map { CGFloat($0) / 24 }
        let points = fractions.sorted().map { CGPoint(x: source.point.x + dx * $0, y: source.point.y + dy * $0) }
        guard let eventSource = CGEventSource(stateID: .combinedSessionState) else { throw Refusal("eventSourceAllocationFailed") }
        let events = try points.map { try mouse(.leftMouseDragged, point: $0, source: eventSource) }
        let down = try mouse(.leftMouseDown, point: source.point, source: eventSource)
        let up = try mouse(.leftMouseUp, point: target.point, source: eventSource)
        up.setIntegerValueField(.mouseEventNumber, value: down.getIntegerValueField(.mouseEventNumber))
        guard try inspect(request).matches(source), try inspect(destination).matches(target) else { throw Refusal("dragEndpointChangedBeforeDown") }
        try requireCursor(source.point)
        receipt["destination"] = ["pid": destination.target.pid, "birthSeconds": destination.target.birthSeconds,
            "birthMicros": destination.target.birthMicros, "bundleID": destination.target.bundleID,
            "bundlePath": destination.target.bundlePath, "liveCDHash": destination.target.liveCDHash,
            "windowID": destination.window.number, "windowBounds": destination.window.bounds,
            "controlBounds": numbers(target.bounds), "role": target.role] as [String: Any]
        receipt["dragSteps"] = events.count
        receipt["gestureStarted"] = true
        var ownsDown = false
        defer {
            if ownsDown {
                // Release only this helper's own outstanding down, at the current
                // pointer. No Escape, target retry or automatic cursor restoration.
                if let point = CGEvent(source: nil)?.location, point.x.isFinite, point.y.isFinite { up.location = point }
                post(up, name: "leftMouseUpAfterInterruption", receipt: &receipt)
                receipt["status"] = "INCOMPLETE"
            }
        }
        post(down, name: "leftMouseDown", receipt: &receipt); ownsDown = true
        let deadline = min(request.expiresUptime, ProcessInfo.processInfo.systemUptime + 3)
        var previous = source.point
        for (index, event) in events.enumerated() {
            usleep(25_000)
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw Refusal("boundedDragDeadline") }
            try consoleAndInput(ownedLeftButton: true)
            try requireCursor(previous)
            try unchanged(source, request: request)
            try unchanged(target, request: destination)
            post(event, name: "leftMouseDragged", receipt: &receipt)
            previous = points[index]
        }
        usleep(40_000)
        try consoleAndInput(ownedLeftButton: true)
        try unchanged(source, request: request)
        try unchanged(target, request: destination)
        try editableDrop(target)
        try hit(target, target: destination.target)
        guard ProcessInfo.processInfo.systemUptime < deadline else { throw Refusal("dropTargetChanged") }
        try requireCursor(target.point)
        post(up, name: "leftMouseUp", receipt: &receipt); ownsDown = false
        receipt["gestureCompleted"] = true
        // The mouse is released before traversing the browser tree or checking
        // its complete live signature again. A changed endpoint is INCOMPLETE,
        // never evidence that the product accepted or rejected the attachment.
        usleep(300_000)
        let after = try inspect(destination)
        guard after.matches(target) else { throw Refusal("destinationChangedAfterMouseUp") }
        try validate(request.target)
        receipt["status"] = "EVENTS_POSTED"
    }
    static func run(_ args: [String], receipt: inout [String: Any]) async throws {
        guard args.count == 2, ["preflight", "perform"].contains(args[0]), args[1].hasPrefix("/") else { throw Refusal("arguments") }
        let attributes = try FileManager.default.attributesOfItem(atPath: args[1])
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let size = attributes[.size] as? NSNumber, size.intValue > 0, size.intValue <= 65_536 else { throw Refusal("requestMustBeSmallOwnedRegularFile") }
        let request = try JSONDecoder().decode(Request.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
        let initial = try inspect(request)
        let destination = request.destination?.request(expires: request.expiresUptime)
        guard (request.action == "drag") == (destination != nil) else { throw Refusal("dragNeedsExactlyOneDestination") }
        let drop = try destination.map { target -> Snapshot in
            let snapshot = try inspect(target); try editableDrop(snapshot); return snapshot
        }
        receipt["command"] = args[0]; receipt["action"] = request.action
        receipt["target"] = ["pid": request.target.pid, "birthSeconds": request.target.birthSeconds,
            "birthMicros": request.target.birthMicros, "bundleID": request.target.bundleID,
            "bundlePath": request.target.bundlePath, "liveCDHash": request.target.liveCDHash] as [String: Any]
        receipt["windowID"] = request.window.number; receipt["windowBounds"] = request.window.bounds
        receipt["initialControlBounds"] = numbers(initial.bounds)
        if let drop { receipt["destinationControlBounds"] = numbers(drop.bounds); receipt["destinationRole"] = drop.role }
        if args[0] == "preflight" { receipt["status"] = "READY_NO_EVENTS"; return }
        let hover = try mouse(.mouseMoved, point: initial.point)
        post(hover, name: "mouseMoved", receipt: &receipt)
        try await Task.sleep(for: .milliseconds(400))
        try requireCursor(initial.point)
        let hovered = try inspect(request)
        guard hovered.identifier == initial.identifier, hovered.role == initial.role,
              hovered.description == initial.description else { throw Refusal("controlIdentityChangedDuringHover") }
        if hovered.point != initial.point {
            // One bounded hover relocation, never a repeated click attempt.
            post(try mouse(.mouseMoved, point: hovered.point), name: "mouseMoved", receipt: &receipt)
        }
        try await Task.sleep(for: .milliseconds(300))
        try requireCursor(hovered.point)
        let stable = try inspect(request)
        guard stable.matches(hovered) else { throw Refusal("controlDidNotSettleAfterHover") }
        receipt["finalControlBounds"] = numbers(stable.bounds)
        receipt["pointFromLiveAX"] = [Double(stable.point.x), Double(stable.point.y)]
        if request.action == "hover" {
            receipt["status"] = "HOVER_POSTED"
            return
        }
        if let destination, let drop {
            try drag(stable, request: request, destination: destination, baseline: drop, receipt: &receipt)
            return
        }
        guard let eventSource = CGEventSource(stateID: .combinedSessionState) else { throw Refusal("eventSourceAllocationFailed") }
        let down = try mouse(.leftMouseDown, point: stable.point, source: eventSource)
        let up = try mouse(.leftMouseUp, point: stable.point, source: eventSource)
        up.setIntegerValueField(.mouseEventNumber, value: down.getIntegerValueField(.mouseEventNumber))
        let final = try inspect(request)
        guard final.matches(stable) else { throw Refusal("controlChangedBeforeMouseDown") }
        try requireCursor(final.point)
        receipt["finalControlBounds"] = numbers(final.bounds)
        receipt["pointFromLiveAX"] = [Double(final.point.x), Double(final.point.y)]
        receipt["gestureStarted"] = true
        // Both events exist before Down. No fallible work, wait for a target, or
        // control retry occurs while the helper owns this mouse-button sequence.
        post(down, name: "leftMouseDown", receipt: &receipt)
        usleep(40_000)
        post(up, name: "leftMouseUp", receipt: &receipt)
        receipt["status"] = "EVENTS_POSTED"
    }
    static func main() async {
        NSApplication.shared.setActivationPolicy(.prohibited)
        var receipt: [String: Any] = ["schema": 1, "status": "REFUSED", "postedEvents": [[String: Any]](),
            "gestureStarted": false, "businessResult": "NOT_OBSERVED", "automaticRetry": false,
            "scope": "External native event posting only; independently observe visible and business results"]
        var code: Int32 = 0
        do { try await run(Array(CommandLine.arguments.dropFirst()), receipt: &receipt) }
        catch {
            receipt["status"] = receipt["gestureStarted"] as? Bool == true ? "INCOMPLETE" : "REFUSED"
            receipt["reason"] = (error as? Refusal)?.reason ?? "requestOrNativeReadFailed"
            code = 2
        }
        receipt["inputState"] = lastInputState
        if let bytes = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(bytes + Data("\n".utf8))
        }
        exit(code)
    }
}
