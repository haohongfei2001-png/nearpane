// Scratch acceptance input only. No launch, activation, capture, browser control, TCC request or retry.
// Build: swiftc -sdk <26.5-sdk> -parse-as-library public-000-sck-input.swift -o public-000-sck-input
// Usage: public-000-sck-input preflight|perform /absolute/task/request.json
// One request is one native gesture. Request is bound to exact live app/fixture identities and observed windows.
import AppKit
import ApplicationServices
import Darwin
import Security
private struct Refusal: Error { let reason: String; init(_ value: String) { reason = value } }
@main @MainActor struct SCKAcceptanceInput {
    struct Identity {
        let pid: pid_t
        let birthSeconds, birthMicros: UInt64
        let bundleID, bundlePath, executablePath, liveCDHash: String
        let app: NSRunningApplication

        var receipt: [String: Any] {
            ["pid": pid, "uid": getuid(), "birthSeconds": birthSeconds, "birthMicros": birthMicros,
             "bundleID": bundleID, "bundlePath": bundlePath, "executablePath": executablePath,
             "liveCDHash": liveCDHash, "liveSignatureValid": true]
        }
    }

    static func birth(_ pid: pid_t) throws -> (seconds: UInt64, micros: UInt64) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(),
              info.pbi_start_tvsec > 0, info.pbi_start_tvusec < 1_000_000 else { throw Refusal("processOwnerOrBirth") }
        return (info.pbi_start_tvsec, info.pbi_start_tvusec)
    }

    static func liveHash(_ pid: pid_t) throws -> String {
        var live: SecCode?, code: SecStaticCode?, signing: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary,
                                            [], &live) == errSecSuccess, let live,
              SecCodeCheckValidity(live, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(live, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
              let fields = signing as? [String: Any], let hash = fields[kSecCodeInfoUnique as String] as? Data,
              !hash.isEmpty else { throw Refusal("liveSignatureUnavailableOrInvalid") }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    static func identity(_ pid: pid_t) throws -> Identity {
        let first = try birth(pid)
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let bundle = app.bundleURL?.resolvingSymlinksInPath(), bundle.path.hasSuffix(".app"),
              let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
              let executable = app.executableURL?.resolvingSymlinksInPath(),
              let disk = Bundle(url: bundle), disk.bundleIdentifier == bundleID,
              disk.executableURL?.resolvingSymlinksInPath().path == executable.path else { throw Refusal("applicationIdentityUnavailable") }
        var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
              URL(fileURLWithPath: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
                .resolvingSymlinksInPath().path == executable.path else { throw Refusal("kernelExecutableMismatch") }
        let hash = try liveHash(pid)
        let last = try birth(pid)
        guard first == last, !app.isTerminated else { throw Refusal("processChangedDuringInspection") }
        return .init(pid: pid, birthSeconds: first.seconds, birthMicros: first.micros,
                     bundleID: bundleID, bundlePath: bundle.path, executablePath: executable.path,
                     liveCDHash: hash, app: app)
    }


    struct Pin: Decodable {
        let pid: Int32, birthSeconds: UInt64, birthMicros: UInt64
        let bundleID: String, bundlePath: String, liveCDHash: String
        @MainActor func validate(host: Bool) throws {
            guard pid > 1, pid != getpid(), birthMicros < 1_000_000,
                  bundleID == (host ? "com.holdsnow.nearpane.alpha" : "com.holdsnow.nearpane.acceptance.sck-target.20261129"),
                  bundlePath.hasPrefix("/private/tmp/nearpane-public-000-20261129/"), bundlePath.hasSuffix(".app")
            else { throw Refusal("taskApplicationScope") }
            if !host {
                guard bundlePath == "/private/tmp/nearpane-public-000-20261129/OwnedFilteredCaptureTarget-20261129.app" else { throw Refusal("fixedFixtureIdentity") }
            }
            let observed = try SCKAcceptanceInput.identity(pid)
            guard observed.birthSeconds == birthSeconds, observed.birthMicros == birthMicros,
                  observed.bundleID == bundleID, observed.bundlePath == bundlePath,
                  observed.liveCDHash == liveCDHash else { throw Refusal("pinnedProcessChanged") }
        }
    }
    struct WindowPin: Decodable {
        let number: UInt32, bounds: [Double]
        func rect() throws -> CGRect {
            guard number > 0, bounds.count == 4, bounds.allSatisfy({ $0.isFinite }),
                  bounds[2] > 0, bounds[3] > 0 else { throw Refusal("windowArguments") }
            return CGRect(x: bounds[0], y: bounds[1], width: bounds[2], height: bounds[3])
        }
    }
    struct Request: Decodable {
        let action: String, mode: String, expiresUptime: Double
        let host: Pin, board: WindowPin, selection: [WindowPin]
        let fixture: Pin?, fixtureWindows: [WindowPin]?, displayID: UInt32?
    }
    static func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success ? result : nil
    }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = attr(element, kAXPositionAttribute), let s = attr(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func rowBounds(_ row: [String: Any]) -> CGRect? {
        guard let raw = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: raw)
    }
    static func window(_ pin: WindowPin, pid: Int32, rows: [[String: Any]], visible: Bool = true, level: Int? = nil) throws -> CGRect {
        let matches = rows.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == pin.number }
        let expected = try pin.rect()
        guard matches.count == 1, let row = matches.first,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid, rowBounds(row) == expected,
              level == nil || (row[kCGWindowLayer as String] as? NSNumber)?.intValue == level,
              !visible || ((row[kCGWindowIsOnscreen as String] as? Bool) == true &&
                  (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1) else { throw Refusal("pinnedWindowChangedOrNotVisible") }
        return expected
    }
    static func consoleAndInput() throws {
        let modifiers: CGEventFlags = [.maskAlphaShift, .maskShift, .maskControl, .maskAlternate, .maskCommand, .maskHelp, .maskSecondaryFn]
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              AXIsProcessTrusted(), CGPreflightPostEventAccess(), NSEvent.pressedMouseButtons == 0,
              CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty
        else { throw Refusal("consolePermissionOrHeldInput") }
        for type: CGEventType in [.keyDown, .keyUp, .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                  .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel] {
            guard CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: type) >= 0.25 else { throw Refusal("physicalInputRecentlyActive") }
        }
    }
    static func button(_ request: Request, board: CGRect) throws -> AXUIElement {
        let app = AXUIElementCreateApplication(request.host.pid)
        _ = AXUIElementSetMessagingTimeout(app, 1)
        let roots = (attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter { element in
            if let number = attr(element, "AXWindowNumber") as? NSNumber { return number.uint32Value == request.board.number && frame(element) == board }
            return frame(element) == board
        }
        guard roots.count == 1 else { throw Refusal("boardAXIdentity") }
        var nodes: [AXUIElement] = [], seen = Set<AXUIElement>()
        func visit(_ node: AXUIElement) throws {
            guard seen.insert(node).inserted else { return }
            guard seen.count <= 1200 else { throw Refusal("boardAXLimit") }
            var pid: pid_t = 0
            guard AXUIElementGetPid(node, &pid) == .success, pid == request.host.pid else { throw Refusal("foreignAXElement") }
            nodes.append(node)
            for child in attr(node, kAXChildrenAttribute) as? [AXUIElement] ?? [] { try visit(child) }
        }
        try visit(roots[0])
        let buttons = nodes.filter { attr($0, kAXRoleAttribute) as? String == kAXButtonRole }
        let modes = ["region", "window", "fullScreen", "defaultMode"]
        guard modes.contains(request.mode) else { throw Refusal("modeArgument") }
        for mode in modes {
            let count = buttons.filter { attr($0, kAXIdentifierAttribute) as? String == "tray-capture-mode-" + mode }.count
            guard count == (mode == request.mode ? 0 : 1) else { throw Refusal("activePhysicalModeMismatch") }
        }
        let cancel = buttons.filter { attr($0, kAXIdentifierAttribute) as? String == "tray-capture-cancel" }
        guard cancel.count == 1, let value = cancel.first, attr(value, kAXEnabledAttribute) as? Bool == true,
              let box = frame(value), !box.isEmpty, board.contains(box) else { throw Refusal("uniqueEnabledCancelUnavailable") }
        var actions: CFArray?
        guard AXUIElementCopyActionNames(value, &actions) == .success,
              (actions as? [String])?.contains(kAXPressAction) == true else { throw Refusal("cancelNotActionable") }
        return value
    }
    static func topmost(_ point: CGPoint, rows: [[String: Any]]) -> [String: Any]? {
        rows.first { ($0[kCGWindowIsOnscreen as String] as? Bool) == true &&
            (($0[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0 && rowBounds($0)?.contains(point) == true }
    }
    static func requirePoint(_ point: CGPoint, allowed: Set<UInt32>, request: Request, rows: [[String: Any]], identifier: String? = nil) throws {
        guard let row = topmost(point, rows: rows), (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == request.host.pid,
              let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, allowed.contains(id) else { throw Refusal("inputPointNotOwnedByEnrolledWindow") }
        let system = AXUIElementCreateSystemWide(); _ = AXUIElementSetMessagingTimeout(system, 1)
        var hit: AXUIElement?, owner: pid_t = 0
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit, AXUIElementGetPid(hit, &owner) == .success, owner == request.host.pid else { throw Refusal("inputAXHitOwnerMismatch") }
        if let identifier {
            var node = hit
            for _ in 0..<8 {
                if attr(node, kAXIdentifierAttribute) as? String == identifier { return }
                guard let parent = attr(node, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
                node = parent as! AXUIElement
                guard AXUIElementGetPid(node, &owner) == .success, owner == request.host.pid else { break }
            }
            throw Refusal("cancelHitDoesNotResolveToObservedButton")
        }
    }
    static func subtract(_ rect: CGRect, _ cover: CGRect) -> [CGRect] {
        let overlap = rect.intersection(cover)
        if overlap.isNull || overlap.isEmpty { return [rect] }
        return [CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: overlap.minY - rect.minY),
                CGRect(x: rect.minX, y: overlap.maxY, width: rect.width, height: rect.maxY - overlap.maxY),
                CGRect(x: rect.minX, y: overlap.minY, width: overlap.minX - rect.minX, height: overlap.height),
                CGRect(x: overlap.maxX, y: overlap.minY, width: rect.maxX - overlap.maxX, height: overlap.height)]
            .filter { $0.width > 0 && $0.height > 0 }
    }
    static func fixtureCoverage(_ rect: CGRect, request: Request, rows: [[String: Any]]) throws {
        guard let fixture = request.fixture, let pins = request.fixtureWindows, !pins.isEmpty else { throw Refusal("fixtureRequired") }
        try fixture.validate(host: false)
        // Final 7f readbacks show selection CG layer 3; targets share that observed level.
        for pin in pins { _ = try window(pin, pid: fixture.pid, rows: rows, level: NSWindow.Level.floating.rawValue) }
        let allowed = Set(pins.map(\.number)); var uncovered = [rect]
        for row in rows {
            guard row[kCGWindowIsOnscreen as String] as? Bool == true,
                  ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0,
                  (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != request.host.pid,
                  let box = rowBounds(row), uncovered.contains(where: { !$0.intersection(box).isEmpty && !$0.intersection(box).isNull }) else { continue }
            guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == fixture.pid,
                  let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value, allowed.contains(id),
                  (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1 else { throw Refusal("captureRectangleNotExclusivelyCoveredByOwnedFixture") }
            uncovered = uncovered.flatMap { subtract($0, box) }
            if uncovered.isEmpty { return }
        }
        throw Refusal("ownedFixtureDoesNotCoverCompleteCaptureRectangle")
    }
    static func validate(_ r: Request) throws -> [CGPoint] {
        let remaining = r.expiresUptime - ProcessInfo.processInfo.systemUptime
        guard remaining > 0, remaining <= 120, ["drag-cross", "full-click", "cancel-click", "escape"].contains(r.action)
        else { throw Refusal("expiredOrUnsupportedRequest") }
        try r.host.validate(host: true); try consoleAndInput()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == r.host.pid else { throw Refusal("hostNotFrontmost") }
        guard let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { throw Refusal("windowCensusUnavailable") }
        let board = try window(r.board, pid: r.host.pid, rows: rows, level: NSWindow.Level.statusBar.rawValue + 1)
        let cancel = try button(r, board: board)
        if r.action == "cancel-click" {
            guard let rect = frame(cancel) else { throw Refusal("cancelFrame") }
            let p = CGPoint(x: rect.midX, y: rect.midY)
            try requirePoint(p, allowed: [r.board.number], request: r, rows: rows, identifier: "tray-capture-cancel"); return [p]
        }
        guard !r.selection.isEmpty, Set(r.selection.map(\.number)).count == r.selection.count else { throw Refusal("selectionWindowsRequired") }
        var selectionRects: [CGRect] = []
        // Bind the observed 7f level, not the controller's declared pre-initialization level.
        for pin in r.selection { selectionRects.append(try window(pin, pid: r.host.pid, rows: rows, visible: r.action != "escape", level: NSWindow.Level.floating.rawValue)) }
        for rect in selectionRects {
            guard NSScreen.screens.contains(where: { screen in
                guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return false }
                return CGDisplayBounds(id) == rect
            }) else { throw Refusal("selectionWindowDoesNotMatchDisplay") }
        }
        if r.action == "escape" {
            let app = AXUIElementCreateApplication(r.host.pid); _ = AXUIElementSetMessagingTimeout(app, 1)
            guard let raw = attr(app, kAXFocusedWindowAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID(),
                  let rect = frame(raw as! AXUIElement), selectionRects.contains(rect) else { throw Refusal("focusedSelectionReceiverUnavailable") }
            if let number = attr(raw as! AXUIElement, "AXWindowNumber") as? NSNumber {
                guard r.selection.contains(where: { $0.number == number.uint32Value && (try? $0.rect()) == rect }) else { throw Refusal("focusedSelectionIdentityMismatch") }
            }
            return []
        }
        let points: [CGPoint], captureRect: CGRect
        if r.action == "drag-cross" {
            guard r.mode == "region" else { throw Refusal("regionModeRequired") }
            captureRect = CGRect(x: -128, y: 200, width: 256, height: 128)
            points = [CGPoint(x: -128, y: 200), CGPoint(x: -64, y: 232), CGPoint(x: 0, y: 264),
                      CGPoint(x: 64, y: 296), CGPoint(x: 128, y: 328)]
        } else {
            guard r.mode == "fullScreen", let display = r.displayID, [UInt32(2), UInt32(3)].contains(display),
                  CGDisplayIsActive(display) != 0, CGDisplayIsAsleep(display) == 0 else { throw Refusal("fullScreenDisplayRequired") }
            captureRect = CGDisplayBounds(display)
            points = [CGPoint(x: captureRect.midX, y: captureRect.midY)]
        }
        try fixtureCoverage(captureRect, request: r, rows: rows)
        for point in points { try requirePoint(point, allowed: Set(r.selection.map(\.number)), request: r, rows: rows) }
        return points
    }
    static func events(_ r: Request, points: [CGPoint]) throws -> [CGEvent] {
        var result: [CGEvent] = []
        let source = CGEventSource(stateID: .privateState)
        if r.action == "escape" {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false) else { throw Refusal("eventAllocation") }
            result = [down, up]
        } else {
            guard let start = points.first, let end = points.last else { throw Refusal("pointPlan") }
            var plan: [(CGEventType, CGPoint)] = [(.mouseMoved, start), (.leftMouseDown, start)]
            if r.action == "drag-cross" { plan += points.dropFirst().map { (.leftMouseDragged, $0) } }
            plan.append((.leftMouseUp, end))
            for (type, point) in plan {
                guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { throw Refusal("eventAllocation") }
                event.setIntegerValueField(.mouseEventClickState, value: 1); result.append(event)
            }
        }
        for event in result { event.flags = [] }
        return result
    }
    static func postGesture(_ prepared: [CGEvent], receipt: inout [String: Any]) throws {
        guard let release = prepared.last,
              release.type == .leftMouseUp || release.type == .keyUp,
              prepared.filter({ $0.type == .leftMouseDown || $0.type == .keyDown }).count == 1,
              prepared.filter({ $0.type == .leftMouseUp || $0.type == .keyUp }).count == 1
        else { throw Refusal("unbalancedPreparedGesture") }
        var releasePending = false
        defer {
            // Only balance this invocation's own down. Never release unrelated keys,
            // click again, restore the pointer, or retry a refused action.
            if releasePending {
                release.post(tap: .cghidEventTap)
                receipt["ownedReleaseIssuedOnEarlyExit"] = true
            }
        }
        receipt["issued"] = true
        receipt["ownedReleaseIssuedOnEarlyExit"] = false
        // There are no guards, allocation, waits, AX calls or throwing operations after down.
        for event in prepared {
            if event.type == .leftMouseDown || event.type == .keyDown { releasePending = true }
            event.post(tap: .cghidEventTap)
            if event.type == .leftMouseUp || event.type == .keyUp { releasePending = false }
        }
        receipt["postedEventCount"] = prepared.count
    }
    static func main() {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        var receipt: [String: Any] = ["issued": false, "startedAt": ISO8601DateFormatter().string(from: Date())]
        var status: Int32 = 2
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            guard args.count == 2, ["preflight", "perform"].contains(args[0]) else { throw Refusal("usage: preflight|perform REQUEST.json") }
            let file = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
            guard file.path.hasPrefix("/private/tmp/nearpane-public-000-20261129/"), file.pathExtension == "json" else { throw Refusal("requestPathOutsideTask") }
            let request = try JSONDecoder().decode(Request.self, from: Data(contentsOf: file))
            let points = try validate(request); let prepared = try events(request, points: points)
            receipt["action"] = request.action; receipt["mode"] = request.mode; receipt["pid"] = request.host.pid
            receipt["processBirth"] = [request.host.birthSeconds, request.host.birthMicros]
            receipt["liveCDHash"] = request.host.liveCDHash; receipt["boardWindow"] = request.board.number
            receipt["points"] = points.map { [$0.x, $0.y] }; receipt["plannedEventCount"] = prepared.count
            if let prior = CGEvent(source: nil)?.location { receipt["priorCursor"] = [prior.x, prior.y] }
            if args[0] == "perform" {
                let repeated = try validate(request)
                guard repeated == points else { throw Refusal("gesturePlanChangedBeforeInput") }
                receipt["issuedAt"] = ISO8601DateFormatter().string(from: Date()); receipt["issuedUptime"] = ProcessInfo.processInfo.systemUptime
                // All validation and event allocation precede the first down.
                try postGesture(prepared, receipt: &receipt)
                receipt["outcome"] = "inputIssuedObserveActualResultSeparately"
            } else { receipt["outcome"] = "preflightOnlyNoInput" }
            receipt["ok"] = true; status = 0
        } catch { receipt["ok"] = false; receipt["reason"] = (error as? Refusal)?.reason ?? "decodeOrNativeError" }
        receipt["finishedAt"] = ISO8601DateFormatter().string(from: Date())
        if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]) { FileHandle.standardOutput.write(data + Data([10])) }
        exit(status)
    }
}
