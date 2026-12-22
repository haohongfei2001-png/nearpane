// One-shot public-release UI evidence. No launch, activation, keys, clicks,
// permission request, or System Events. Hover posts one mouseMoved event only.
// Reuse capture-panel.swift for window PNGs.
// Build: swiftc -parse-as-library scripts/acceptance/public-000-ui.swift -o /tmp/nearpane-000-ui
// Usage: nearpane-000-ui PID BUNDLE_ID /absolute/Nearpane.app preflight|windows
//        nearpane-000-ui PID BUNDLE_ID /absolute/Nearpane.app tree WINDOW_ID
//        nearpane-000-ui PID BUNDLE_ID /absolute/Nearpane.app press WINDOW_ID AX_IDENTIFIER
//        nearpane-000-ui PID BUNDLE_ID /absolute/Nearpane.app press-described WINDOW_ID ROLE DESCRIPTION
//        nearpane-000-ui PID BUNDLE_ID /absolute/Nearpane.app hover WINDOW_ID
import AppKit
import ApplicationServices
import Darwin

private struct Refusal: Error {
    let reason: String
    let geometryWitness: String?
    init(_ reason: String, geometryWitness: String? = nil) {
        self.reason = reason
        self.geometryWitness = geometryWitness
    }
}

#if !NEARPANE_PUBLIC_UI_LIBRARY
@main
#endif
@MainActor struct PublicReleaseUI {
    struct Target {
        let pid: pid_t
        let bundleID: String
        let bundle: URL
        let executable: URL
        let birth: UInt64

        init(_ args: [String]) throws {
            guard args.count >= 4, let pid = pid_t(args[0]), pid > 1, !args[1].isEmpty,
                  args[2].hasPrefix("/"), args[2].hasSuffix(".app") else { throw Refusal("arguments") }
            let bundle = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath()
            guard let disk = Bundle(url: bundle), disk.bundleIdentifier == args[1],
                  let executable = disk.executableURL?.resolvingSymlinksInPath() else { throw Refusal("bundleIdentity") }
            self.pid = pid; bundleID = args[1]; self.bundle = bundle; self.executable = executable
            birth = try Self.processBirth(pid)
            try validate()
        }

        static func processBirth(_ pid: pid_t) throws -> UInt64 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  info.pbi_pid == UInt32(pid), info.pbi_uid == getuid() else { throw Refusal("processOwner") }
            return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
        }

        func validate() throws {
            var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard try Self.processBirth(pid) == birth, proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
                  URL(fileURLWithPath: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)).resolvingSymlinksInPath().path == executable.path,
                  let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                  app.executableURL?.resolvingSymlinksInPath().path == executable.path,
                  app.bundleURL?.resolvingSymlinksInPath().path == bundle.path,
                  app.bundleIdentifier.map({ $0 == bundleID }) ?? true,
                  Bundle(url: bundle)?.bundleIdentifier == bundleID,
                  Bundle(url: bundle)?.executableURL?.resolvingSymlinksInPath().path == executable.path else { throw Refusal("processIdentityChanged") }
        }
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    static func text(_ element: AXUIElement, _ name: String) -> String { attribute(element, name) as? String ?? "" }
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let point = attribute(element, kAXPositionAttribute), let size = attribute(element, kAXSizeAttribute),
              CFGetTypeID(point) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(point as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
    static func numbers(_ frame: CGRect) -> [Double] { [frame.minX, frame.minY, frame.width, frame.height].map(Double.init) }
    static func actions(_ element: AXUIElement) -> [String] {
        var values: CFArray?
        guard AXUIElementCopyActionNames(element, &values) == .success else { return [] }
        return values as? [String] ?? []
    }
    static func windows(_ target: Target) -> [[String: Any]] {
        (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []).filter {
            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == target.pid
        }
    }
    static func window(_ number: UInt32, target: Target) throws -> (record: [String: Any], bounds: CGRect) {
        let matches = windows(target).filter { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number }
        guard matches.count == 1, let row = matches.first,
              (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
              let raw = row[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: raw), !bounds.isEmpty else { throw Refusal("selectedWindowUnavailable") }
        return (row, bounds)
    }
    static func root(_ target: Target, number: UInt32, bounds: CGRect) throws -> AXUIElement {
        let app = AXUIElementCreateApplication(target.pid)
        _ = AXUIElementSetMessagingTimeout(app, 1)
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { throw Refusal("AXWindowsUnavailable") }
        let numbered = windows.filter { (attribute($0, "AXWindowNumber") as? NSNumber)?.uint32Value == number }
        let matches = numbered.isEmpty ? windows.filter {
            attribute($0, "AXWindowNumber") == nil && frame($0) == bounds
        } : numbered
        guard matches.count == 1, let match = matches.first, frame(match) == bounds else {
            let samples = windows.prefix(8).map { candidate in
                let n = (attribute(candidate, "AXWindowNumber") as? NSNumber)?.stringValue ?? "unavailable"
                let geometry = frame(candidate).map { String(describing: numbers($0)) } ?? "unavailable"
                return "number=\(n),frame=\(geometry)"
            }.joined(separator: "; ")
            throw Refusal("AXWindowAmbiguousOrChanged",
                          geometryWitness: "CG number=\(number),frame=\(numbers(bounds)); AX numbered=\(numbered.count),matched=\(matches.count),samples=[\(samples)]")
        }
        return match
    }

    static func firstWindowAt(_ point: CGPoint) -> [String: Any]? {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        // Diagnostic bounding boxes only: a window can be transparent at this
        // point or ignore mouse events even when its overall alpha is nonzero.
        for row in rows {
            guard (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw), bounds.contains(point) else { continue }
            return row
        }
        return nil
    }

    static func isTargetWindow(_ row: [String: Any]?, number: UInt32, target: Target) -> Bool {
        guard let row else { return false }
        return (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == target.pid &&
            (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number
    }

    static func ownsTopmostPoint(_ point: CGPoint, number: UInt32, target: Target) -> Bool {
        pointHit(point).matches(number: number, pid: target.pid)
    }

    struct PointHit {
        let windowNumber: UInt32?
        let windowOwnerPID: pid_t?
        let axOwnerPID: pid_t?

        func matches(number: UInt32, pid: pid_t) -> Bool {
            windowNumber == number && windowOwnerPID == pid && axOwnerPID == pid
        }

        var fields: [String: Any] {
            ["mouseDownWindowNumber": windowNumber.map { $0 as Any } ?? NSNull(),
             "mouseDownWindowOwnerPID": windowOwnerPID.map { $0 as Any } ?? NSNull(),
             "axHitOwnerPID": axOwnerPID.map { $0 as Any } ?? NSNull()]
        }
    }

    // AX and Quartz use the menu-bar display's top-left origin; AppKit uses
    // that same display's bottom-left origin. Do not flip relative to the
    // display containing the point: that breaks stacked and negative displays.
    static func appKitPoint(_ point: CGPoint, primaryFrame: CGRect) -> NSPoint? {
        guard point.x.isFinite, point.y.isFinite, !primaryFrame.isEmpty,
              primaryFrame.origin == .zero, primaryFrame.width.isFinite,
              primaryFrame.height.isFinite else { return nil }
        return NSPoint(x: point.x, y: primaryFrame.maxY - point.y)
    }

    static func pointHit(_ point: CGPoint) -> PointHit {
        var hitNumber: UInt32?, owner: pid_t?
        if let primary = NSScreen.screens.first?.frame,
           let native = appKitPoint(point, primaryFrame: primary) {
            // Public AppKit mouse-down hit-testing skips point transparency
            // and ignoresMouseEvents. CG bounding-box intersection does not.
            let number = NSWindow.windowNumber(at: native, belowWindowWithWindowNumber: 0)
            if number > 0, number <= Int(UInt32.max) {
                hitNumber = UInt32(number)
                if let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, UInt32(number)) as? [[String: Any]] {
                    let matches = rows.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == hitNumber }
                    if matches.count == 1, let row = matches.first,
                       (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
                       let raw = row[kCGWindowBounds as String] as? NSDictionary,
                       let bounds = CGRect(dictionaryRepresentation: raw), bounds.contains(point) {
                        owner = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
                    }
                }
            }
        }
        // Read AX even when the rectangle inventory disagrees, so a refused
        // point records both independent system witnesses rather than a nil
        // value that only means the second witness was never requested.
        return PointHit(windowNumber: hitNumber, windowOwnerPID: owner, axOwnerPID: hitOwner(point))
    }

    static func hitOwner(_ point: CGPoint) -> pid_t? {
        guard point.x.isFinite, point.y.isFinite,
              Float(point.x).isFinite, Float(point.y).isFinite else { return nil }
        let system = AXUIElementCreateSystemWide()
        _ = AXUIElementSetMessagingTimeout(system, 1)
        var hit: AXUIElement?, owner: pid_t = 0
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit, AXUIElementGetPid(hit, &owner) == .success else { return nil }
        return owner
    }

    static func requireConsole() throws {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true else { throw Refusal("unlockedConsoleRequired") }
    }

    static func run(_ args: [String]) throws -> ([String: Any], Int32) {
        let target = try Target(args)
        try requireConsole()
        var receipt: [String: Any] = ["schema": 1, "pid": target.pid, "bundleID": target.bundleID,
            "bundlePath": target.bundle.path, "processBirth": target.birth,
            "uptime": ProcessInfo.processInfo.systemUptime, "command": args[3], "issued": false]
        let command = args[3]
        if command == "preflight", args.count == 4 {
            receipt["accessibility"] = AXIsProcessTrusted(); receipt["screenCapture"] = CGPreflightScreenCaptureAccess()
            receipt["ok"] = true; return (receipt, 0)
        }
        if command == "windows", args.count == 4 {
            receipt["windows"] = windows(target).map { row -> [String: Any] in
                var result: [String: Any] = ["number": row[kCGWindowNumber as String] ?? NSNull(),
                    "title": row[kCGWindowName as String] ?? "", "layer": row[kCGWindowLayer as String] ?? NSNull(),
                    "onScreen": row[kCGWindowIsOnscreen as String] ?? false]
                if let raw = row[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: raw) {
                    result["bounds"] = numbers(bounds)
                }
                return result
            }
            try target.validate(); receipt["ok"] = true; return (receipt, 0)
        }
        guard ((command == "tree" || command == "hover") && args.count == 5) ||
                ((command == "press" || command == "management-scroll") && args.count == 6) || (command == "press-described" && args.count == 7),
              let number = UInt32(args[4]), number > 0 else { throw Refusal("arguments") }
        guard AXIsProcessTrusted() else { throw Refusal("accessibilityNotGranted") }
        let selected = try window(number, target: target)
        receipt["windowID"] = number; receipt["bounds"] = numbers(selected.bounds)
        if command == "hover" {
            let point = CGPoint(x: selected.bounds.midX, y: selected.bounds.midY)
            guard point.x.isFinite, point.y.isFinite, CGPreflightPostEventAccess(), NSEvent.pressedMouseButtons == 0,
                  let prior = CGEvent(source: nil)?.location, prior.x.isFinite, prior.y.isFinite,
                  ownsTopmostPoint(point, number: number, target: target),
                  let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                      mouseCursorPosition: point, mouseButton: .left) else {
                throw Refusal("hoverPermissionInputOrPointOwnershipUnavailable")
            }
            try target.validate()
            try requireConsole()
            guard try window(number, target: target).bounds == selected.bounds,
                  ownsTopmostPoint(point, number: number, target: target),
                  CGPreflightPostEventAccess(), NSEvent.pressedMouseButtons == 0,
                  CGEvent(source: nil)?.location == prior else { throw Refusal("hoverTargetOrPointerChanged") }
            receipt["priorCursor"] = [Double(prior.x), Double(prior.y)]
            receipt["targetPoint"] = [Double(point.x), Double(point.y)]
            receipt["event"] = "mouseMoved"; receipt["actionUptime"] = ProcessInfo.processInfo.systemUptime
            event.post(tap: .cghidEventTap)
            receipt["issued"] = true; receipt["ok"] = true
            receipt["outcome"] = "movePostedObserveHoverSeparately"
            // No warp, click, retry or automatic cursor restoration.
            return (receipt, 0)
        }
        let selectedRoot = try root(target, number: number, bounds: selected.bounds)
        var nodes: [AXUIElement] = [], records: [[String: Any]] = [], seen = Set<AXUIElement>(), truncated = false
        func visit(_ element: AXUIElement, parent: Int?, depth: Int) {
            guard seen.insert(element).inserted else { return }
            guard nodes.count < 1600, depth < 48 else { truncated = true; return }
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == target.pid else { return }
            let index = nodes.count, role = text(element, kAXRoleAttribute)
            nodes.append(element)
            var row: [String: Any] = ["index": index, "parent": parent.map { $0 as Any } ?? NSNull(), "depth": depth,
                "role": role, "identifier": text(element, kAXIdentifierAttribute),
                "title": String(text(element, kAXTitleAttribute).prefix(256)),
                "description": String(text(element, kAXDescriptionAttribute).prefix(256)), "actions": actions(element)]
            if let enabled = attribute(element, kAXEnabledAttribute) as? Bool { row["enabled"] = enabled }
            if let bounds = frame(element) {
                row["bounds"] = numbers(bounds)
                if let id = row["identifier"] as? String, id.hasPrefix("np.quit.window-recovery.") {
                    let point = CGPoint(x: bounds.midX, y: bounds.midY)
                    let inside = !bounds.isEmpty && selected.bounds.contains(bounds)
                    let first = firstWindowAt(point)
                    let topmost = isTargetWindow(first, number: number, target: target)
                    let hit = pointHit(point)
                    row["unobstructed"] = inside && hit.matches(number: number, pid: target.pid)
                    // Distinguish stale AX/CG geometry, another window at the hit
                    // point and an AX refusal without capturing another app's text.
                    var witness: [String: Any] = hit.fields.merging([
                        "panelContainsControl": inside, "topmostWindowMatches": topmost,
                        "mouseDownWindowMatches": hit.matches(number: number, pid: target.pid),
                        "point": [Double(point.x), Double(point.y)]
                    ]) { _, new in new }
                    if let first {
                        var surface: [String: Any] = [:]
                        for (key, field) in [(kCGWindowNumber as String, "windowID"),
                                             (kCGWindowOwnerPID as String, "pid"),
                                             (kCGWindowLayer as String, "level")] {
                            if let value = first[key] as? NSNumber { surface[field] = value }
                        }
                        if let raw = first[kCGWindowBounds as String] as? NSDictionary,
                           let frame = CGRect(dictionaryRepresentation: raw) { surface["bounds"] = numbers(frame) }
                        witness["firstIntersectingWindow"] = surface
                    }
                    row["visibilityWitness"] = witness
                }
            }
            if text(element, kAXSubroleAttribute) != "AXSecureTextField" {
                if let value = attribute(element, kAXValueAttribute) as? String { row["value"] = String(value.prefix(256)) }
                else if let value = attribute(element, kAXValueAttribute) as? NSNumber { row["value"] = value }
            }
            records.append(row)
            for child in attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(child, parent: index, depth: depth + 1) }
        }
        visit(selectedRoot, parent: nil, depth: 0)
        try target.validate()
        guard try window(number, target: target).bounds == selected.bounds else { throw Refusal("selectedWindowMoved") }
        if command == "tree" {
            receipt["nodes"] = records; receipt["truncated"] = truncated; receipt["ok"] = true; return (receipt, 0)
        }
        guard !truncated else { throw Refusal("AXTreeTruncated") }
        if command == "management-scroll" {
            let env = ProcessInfo.processInfo.environment
            let destination = args[5]
            let pages = nodes.filter { text($0, kAXIdentifierAttribute) == "module-management" }
            guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
                  env["GITHUB_REPOSITORY"] == "haohongfei2001-png/nearpane",
                  target.bundle.path == "/Applications/Nearpane.app", target.bundleID == "com.holdsnow.nearpane.alpha",
                  text(selectedRoot, kAXIdentifierAttribute) == "nearpane-main-window",
                  pages.count == 1, let page = pages.first,
                  destination == "middle" || destination == "end" else { throw Refusal("hostedPublicManagementRequired") }
            // The native vertical scrollbar must belong to the same retained module page.
            func pageBar() -> AXUIElement? {
                var candidates = Set<AXUIElement>()
                for node in nodes where text(node, kAXRoleAttribute) == kAXScrollAreaRole {
                    var item: AXUIElement? = node
                    for _ in 0..<48 {
                        guard let current = item else { break }
                        if CFEqual(current, page) {
                            if let bar = attribute(node, kAXVerticalScrollBarAttribute),
                               CFGetTypeID(bar) == AXUIElementGetTypeID() { candidates.insert(bar as! AXUIElement) }
                            break
                        }
                        guard let parent = attribute(current, kAXParentAttribute),
                              CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
                        item = (parent as! AXUIElement)
                    }
                }
                return candidates.count == 1 ? candidates.first : nil
            }
            try target.validate()
            try requireConsole()
            var writable: DarwinBoolean = false, owner: pid_t = 0
            guard try window(number, target: target).bounds == selected.bounds,
                  CFEqual(try root(target, number: number, bounds: selected.bounds), selectedRoot)
            else { throw Refusal("originalModuleWindowChanged") }
            guard let bar = pageBar() else { throw Refusal("originalModulePageScrollbarUnavailable") }
            guard let bounds = frame(page), bounds.intersects(selected.bounds) else { throw Refusal("modulePageOutsideOriginalWindow") }
            let visible = bounds.intersection(selected.bounds)
            guard ownsTopmostPoint(CGPoint(x: visible.midX, y: visible.midY), number: number, target: target)
            else { throw Refusal("originalModulePageOccluded") }
            guard AXUIElementGetPid(bar,&owner) == .success, owner == target.pid,
                  AXUIElementIsAttributeSettable(bar, kAXValueAttribute as CFString, &writable) == .success,
                  writable.boolValue, let prior = attribute(bar, kAXValueAttribute) as? NSNumber,
                  let low = attribute(bar, kAXMinValueAttribute) as? NSNumber,
                  let high = attribute(bar, kAXMaxValueAttribute) as? NSNumber,
                  low.doubleValue.isFinite, high.doubleValue.isFinite, low.doubleValue < high.doubleValue else {
                throw Refusal("originalModuleScrollbarValueUnavailable")
            }
            let value = destination == "end" ? high.doubleValue : low.doubleValue + (high.doubleValue - low.doubleValue)/2
            let result = AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: value))
            receipt["prior"] = prior; receipt["requested"] = value; receipt["issued"] = true
            receipt["axError"] = result.rawValue; receipt["ok"] = result == .success
            // Only the separate, retained element's screen hit establishes that a control became visible.
            try target.validate()
            return (receipt, result == .success ? 0 : 3)
        }
        var matches: [AXUIElement] = []
        for node in nodes {
            if command == "press" {
                if text(node, kAXIdentifierAttribute) == args[5] { matches.append(node) }
            } else if text(node, kAXRoleAttribute) == args[5], text(node, kAXDescriptionAttribute) == args[6] {
                matches.append(node)
            }
        }
        guard matches.count == 1, let control = matches.first,
              attribute(control, kAXEnabledAttribute) as? Bool == true,
              actions(control).contains(kAXPressAction), let bounds = frame(control), !bounds.isEmpty,
              selected.bounds.contains(bounds) else { throw Refusal("controlMissingAmbiguousDisabledOrOffscreen") }
        let actualRole = text(control, kAXRoleAttribute), actualDescription = text(control, kAXDescriptionAttribute)
        try target.validate()
        try requireConsole()
        var owner: pid_t = 0
        guard try window(number, target: target).bounds == selected.bounds,
              AXUIElementGetPid(control, &owner) == .success, owner == target.pid,
              frame(control) == bounds, selected.bounds.contains(bounds),
              text(control, kAXRoleAttribute) == actualRole, text(control, kAXDescriptionAttribute) == actualDescription,
              attribute(control, kAXEnabledAttribute) as? Bool == true, actions(control).contains(kAXPressAction) else {
            throw Refusal("controlChanged")
        }
        if command == "press" {
            guard text(control, kAXIdentifierAttribute) == args[5] else { throw Refusal("controlChanged") }
            receipt["identifier"] = args[5]
        } else {
            guard actualRole == args[5], actualDescription == args[6] else { throw Refusal("controlChanged") }
        }
        if text(control, kAXIdentifierAttribute).hasPrefix("np.quit.window-recovery.") {
            let hit = pointHit(CGPoint(x: bounds.midX, y: bounds.midY))
            guard hit.matches(number: number, pid: target.pid) else { throw Refusal("recoveryControlPointChanged") }
            receipt["pointOwnershipBeforePress"] = hit.fields
        }
        receipt["role"] = actualRole; receipt["description"] = actualDescription
        receipt["controlBounds"] = numbers(bounds); receipt["actionUptime"] = ProcessInfo.processInfo.systemUptime
        let result = AXUIElementPerformAction(control, kAXPressAction as CFString)
        receipt["issued"] = true; receipt["axError"] = result.rawValue
        receipt["ok"] = result == .success
        // An error reply can follow a completed action (notably Quit). Never retry
        // automatically; independently read the resulting process/UI state.
        return (receipt, result == .success ? 0 : 3)
    }

    static func main() {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let result: ([String: Any], Int32)
        do { result = try run(Array(CommandLine.arguments.dropFirst())) }
        catch {
            let refusal = error as? Refusal
            var failure: [String: Any] = ["schema": 1, "ok": false, "issued": false,
                                          "reason": refusal?.reason ?? "nativeError"]
            if let witness = refusal?.geometryWitness { failure["geometryWitness"] = witness }
            result = (failure, 2)
        }
        if let bytes = try? JSONSerialization.data(withJSONObject: result.0, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(bytes + Data("\n".utf8))
        }
        exit(result.1)
    }
}
