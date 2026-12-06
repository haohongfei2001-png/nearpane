// Bounded native observations and ordinary application actions for the boundary
// runner. No AX geometry setter, TCC prompt, journal write, force quit or Host hook.
// Build: xcrun swiftc -parse-as-library public-boundary-107-native.swift -o native
import AppKit
import ApplicationServices
import Darwin
import Foundation
import Security

private struct Refusal: Error {
    let reason: String
    // Errors cross the async main boundary. Store only Sendable encoded data;
    // the receipt decodes the owned-window diagnostics after the refusal.
    let observation: Data?
    init(_ reason: String, observation: [String: Any]? = nil) {
        self.reason = reason
        self.observation = observation.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
    }
}

@main @MainActor struct BoundaryNative {
    static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }
    static func numbers(_ rectangle: CGRect) -> [Double] {
        [rectangle.minX, rectangle.minY, rectangle.width, rectangle.height]
    }
    static func birth(_ pid: pid_t) throws -> UInt64 {
        var value = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &value, size) == size,
              value.pbi_pid == UInt32(pid), value.pbi_uid == getuid() else { throw Refusal("processBirthOrOwner") }
        return value.pbi_start_tvsec * 1_000_000 + value.pbi_start_tvusec
    }
    static func pin(_ app: NSRunningApplication) throws -> [String: Any] {
        let pid = app.processIdentifier, before = try birth(pid)
        guard !app.isTerminated, let bundle = app.bundleURL?.resolvingSymlinksInPath(),
              let executable = app.executableURL?.resolvingSymlinksInPath(),
              let identifier = app.bundleIdentifier else { throw Refusal("applicationIdentityUnavailable") }
        var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0,
              URL(fileURLWithPath: String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
                .resolvingSymlinksInPath() == executable, try birth(pid) == before else { throw Refusal("kernelImageChanged") }
        return ["pid": pid, "birth": before, "bundleID": identifier,
                "bundlePath": bundle.path, "executablePath": executable.path]
    }
    static func pinned(_ expected: [String: Any], application: NSRunningApplication? = nil) throws -> NSRunningApplication {
        guard let pid = (expected["pid"] as? NSNumber)?.int32Value,
              let app = application ?? NSRunningApplication(processIdentifier: pid),
              app.processIdentifier == pid else { throw Refusal("pinnedApplicationGone") }
        // Within one command retain the already resolved application. A second
        // AppKit PID lookup can transiently return nil for that live process.
        // pin() still re-reads the kernel owner, birth and executable and checks
        // isTerminated before comparing every original identity field.
        let current = try pin(app)
        for key in ["pid", "birth", "bundleID", "bundlePath", "executablePath"] {
            guard let first = expected[key] as? NSObject, let second = current[key] as? NSObject,
                  first == second else { throw Refusal("pinnedApplicationChanged:" + key) }
        }
        return app
    }
    static func console() throws {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true else { throw Refusal("unlockedConsoleRequired") }
    }
    static func inputReady() throws {
        try console()
        guard AXIsProcessTrusted(), CGPreflightPostEventAccess(), NSEvent.pressedMouseButtons == 0,
              NSEvent.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else {
            throw Refusal("existingAXAndPostEventPermissionsAndIdleInputRequired")
        }
    }
    static func hostApplications() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && ($0.bundleIdentifier?.hasPrefix("com.holdsnow.nearpane") == true ||
                                $0.executableURL?.lastPathComponent == "NearpaneHost")
        }
    }
    static func scene(_ allowed: Set<pid_t>, tracked: Set<pid_t>) throws -> [String: Any] {
        try console()
        let applications = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { throw Refusal("WindowServerInventoryUnavailable") }
        var foreign: [[String: Any]] = []
        var visibleOwners = Set<pid_t>()
        for row in rows {
            guard (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let number = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .regular { continue }
            visibleOwners.insert(pid)
            if allowed.contains(pid) { continue }
            foreign.append(["pid": pid, "windowID": number])
        }
        // Only apps that occupy this scene, plus the exact previously hidden
        // generations, participate in isolation. An unrelated background app
        // may legitimately retain an older code-sign clone after an update.
        // Its absence from this pin list never erases a visible CG owner.
        let relevant = visibleOwners.union(tracked)
        var appRows: [[String: Any]] = []
        for app in applications where relevant.contains(app.processIdentifier) {
            var row = try pin(app)
            row["hidden"] = app.isHidden
            appRows.append(row)
        }
        let current = NSWorkspace.shared.frontmostApplication
        return ["applications": appRows, "foreignVisibleOrdinaryWindows": foreign,
                "frontmost": current.flatMap { try? pin($0) } as Any? ?? NSNull(),
                "accessibility": AXIsProcessTrusted(), "postEvent": CGPreflightPostEventAccess(),
                "hostProcesses": try hostApplications().map { try pin($0) },
                "uptime": ProcessInfo.processInfo.systemUptime]
    }

    static func appleCode(_ pid: pid_t, identifier: String) -> Bool {
        var code: SecCode?, requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecRequirementCreateWithString(("anchor apple and identifier \"" + identifier + "\"") as CFString,
                                                       [], &requirement) == errSecSuccess, let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
    struct DockRead {
        let root: AXUIElement
        let children: [AXUIElement]
        let receipt: [String: Any]
        let marker: String?
    }
    static func dock() throws -> DockRead {
        let began = ProcessInfo.processInfo.systemUptime
        guard AXIsProcessTrusted() else { throw Refusal("AXPermissionUnavailable") }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        guard apps.count == 1, let app = apps.first,
              app.executableURL?.path == "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock",
              appleCode(app.processIdentifier, identifier: "com.apple.dock") else { throw Refusal("signedDockUnavailable") }
        let identity = try pin(app)
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard AXUIElementSetMessagingTimeout(root, 0.12) == .success else { throw Refusal("DockTimeoutUnavailable") }
        var count = 0, afterCount = 0
        var raw: CFArray?, after: CFArray?
        guard AXUIElementGetAttributeValueCount(root, kAXChildrenAttribute as CFString, &count) == .success,
              (1...16).contains(count),
              AXUIElementCopyAttributeValues(root, kAXChildrenAttribute as CFString, 0, count, &raw) == .success,
              let children = raw as? [AXUIElement], children.count == count else { throw Refusal("boundedDockChildrenUnavailable") }
        var markers: [String] = [], lists = 0
        for child in children {
            var pid: pid_t = 0
            guard AXUIElementGetPid(child, &pid) == .success, pid == app.processIdentifier else { throw Refusal("DockChildOwnerChanged") }
            let identifier = attribute(child, kAXIdentifierAttribute) as? String
            if identifier == "mc" || identifier == "appexpose" { markers.append(identifier!); continue }
            guard let role = attribute(child, kAXRoleAttribute) as? String else { throw Refusal("DockChildRoleUnavailable") }
            if role == kAXListRole { lists += 1 }
        }
        guard AXUIElementGetAttributeValueCount(root, kAXChildrenAttribute as CFString, &afterCount) == .success,
              afterCount == count,
              AXUIElementCopyAttributeValues(root, kAXChildrenAttribute as CFString, 0, count, &after) == .success,
              let raw, let after, CFEqual(raw, after), (try pin(app) as NSDictionary) == (identity as NSDictionary),
              ProcessInfo.processInfo.systemUptime - began <= 0.75 else { throw Refusal("DockReadChangedOrExpired") }
        let visibility = markers.count == 1 ? "exposed" : markers.isEmpty && lists > 0 ? "ordinary" : "unknown"
        return DockRead(root: root, children: children, receipt: ["visibility": visibility,
            "marker": markers.first as Any? ?? NSNull(), "dock": identity,
            "directChildrenStable": true, "startUptime": began, "endUptime": ProcessInfo.processInfo.systemUptime],
            marker: markers.count == 1 ? markers.first : nil)
    }

    static func target(_ request: [String: Any]) throws -> (NSRunningApplication, [String: Any]) {
        guard let manifestPath = request["manifest"] as? String, let nonce = request["nonce"] as? String,
              let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)), data.count <= 2_000_000,
              let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              manifest["nonce"] as? String == nonce, manifest["bundleNonce"] as? String == nonce,
              manifest["bundleID"] as? String == "com.nearpane.acceptance.boundary107",
              let pid = (manifest["pid"] as? NSNumber)?.int32Value,
              let app = NSRunningApplication(processIdentifier: pid),
              let bundlePath = manifest["bundlePath"] as? String, app.bundleURL?.resolvingSymlinksInPath().path == bundlePath,
              let bundle = Bundle(path: bundlePath), bundle.bundleIdentifier == manifest["bundleID"] as? String,
              bundle.object(forInfoDictionaryKey: "NearpaneAcceptanceNonce") as? String == nonce,
              try birth(pid) == (manifest["birth"] as? NSNumber)?.uint64Value else { throw Refusal("ownedTargetIdentityUnavailable") }
        return (app, manifest)
    }
    static func axFrame(_ element: AXUIElement) -> [Double]? {
        guard let p = attribute(element, kAXPositionAttribute), let s = attribute(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return numbers(CGRect(origin: point, size: size))
    }
    static func observeTarget(_ request: [String: Any]) throws -> [String: Any] {
        let (app, manifest) = try target(request), identity = try pin(app)
        guard let windows = manifest["windows"] as? [[String: Any]], windows.count == 2 else { throw Refusal("ownedTargetCountChanged") }
        var observed: [[String: Any]] = []
        var diagnostics: [[String: Any]] = []
        for window in windows {
            guard let number = (window["windowID"] as? NSNumber)?.uint32Value,
                  let identifier = window["identifier"] as? String, let title = window["title"] as? String else { throw Refusal("ownedManifestMalformed") }
            var detail: [String: Any] = ["manifestWindowNumber": number, "manifestIdentifier": identifier,
                "manifestMinimized": window["minimized"] ?? NSNull(),
                "manifestNativeFullscreen": window["nativeFullscreen"] ?? NSNull(),
                "manifestUptime": manifest["uptime"] ?? NSNull(), "target": identity]
            // Read the exact WindowServer row even if AX subsequently refuses.
            // No other window's title, owner name or pixels are collected.
            let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]]
            let exact = rows?.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == number } ?? []
            detail["cgReadSucceeded"] = rows != nil
            detail["cgExactRows"] = exact.map { cg -> [String: Any] in
                var value: [String: Any] = [:]
                for key in [kCGWindowNumber, kCGWindowOwnerPID, kCGWindowLayer, kCGWindowIsOnscreen, kCGWindowAlpha] {
                    value[key as String] = cg[key as String] ?? NSNull()
                }
                if let bounds = cg[kCGWindowBounds as String] as? NSDictionary,
                   let frame = CGRect(dictionaryRepresentation: bounds), numbers(frame).allSatisfy(\.isFinite) {
                    value["frame"] = numbers(frame)
                } else { value["frame"] = NSNull() }
                return value
            }
            guard rows != nil else { throw Refusal("WindowServerReadFailed", observation: detail) }
            guard exact.count <= 1, exact.isEmpty || (exact[0][kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier else {
                throw Refusal("ownedWindowServerOwnerChanged", observation: detail)
            }
            var attempts: [[String: Any]] = []
            var selected: (AXUIElement, [String: Any])?
            var reason = "ownedAXWindowsUnavailable"
            // AppKit can invalidate an AX object during miniaturization. Discard
            // it and obtain one fresh array; a retry still needs every original
            // positive identity predicate. Unknown roles never become a pass.
            for attempt in 0..<2 {
                _ = try pinned(identity, application: app)
                let root = AXUIElementCreateApplication(app.processIdentifier)
                _ = AXUIElementSetMessagingTimeout(root, 0.3)
                var raw: CFTypeRef?
                let status = AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &raw)
                let elements = raw as? [AXUIElement]
                var sample: [String: Any] = ["attempt": attempt, "uptime": ProcessInfo.processInfo.systemUptime,
                    "windowsStatus": status.rawValue, "windowCount": elements?.count as Any? ?? NSNull()]
                if status == .success, let elements, elements.count <= 8 {
                    let values = elements.enumerated().map { index, element -> [String: Any] in
                        _ = AXUIElementSetMessagingTimeout(element, 0.06)
                        var owner: pid_t = 0
                        let ownerStatus = AXUIElementGetPid(element, &owner)
                        var value: [String: Any] = ["index": index, "elementHash": String(CFHash(element)),
                            "pidStatus": ownerStatus.rawValue, "pid": owner]
                        for key in [kAXIdentifierAttribute, kAXTitleAttribute, kAXRoleAttribute,
                                    kAXSubroleAttribute, kAXMinimizedAttribute, "AXFullScreen"] {
                            var rawValue: CFTypeRef?
                            let code = AXUIElementCopyAttributeValue(element, key as CFString, &rawValue)
                            value[key + "Status"] = code.rawValue
                            if code == .success, let text = rawValue as? String { value[key] = text }
                            else if code == .success, let boolean = rawValue as? Bool { value[key] = boolean }
                            else { value[key] = NSNull() }
                        }
                        value["axFrame"] = axFrame(element) as Any? ?? NSNull()
                        return value
                    }
                    sample["elements"] = values
                    let matches = values.indices.filter {
                        values[$0][kAXIdentifierAttribute] as? String == identifier && values[$0][kAXTitleAttribute] as? String == title
                    }
                    sample["matchingIndices"] = matches
                    reason = "ownedAXWindowNotUnique"
                    if matches.count == 1, let index = matches.first {
                        let value = values[index]
                        reason = "ownedAXWindowIdentityChanged"
                        let subrole = value[kAXSubroleAttribute] as? String
                        // The target's nonce-bound manifest retains the same
                        // NSWindow and WindowServer number across miniaturize.
                        // macOS 26 exposes that minimized standard window as
                        // AXDialog and may omit its CG row. Require both the
                        // target's real AppKit state and its actual AX state;
                        // this observer never writes geometry or adopts dialogs.
                        let knownMinimized = window["minimized"] as? Bool == true &&
                            value[kAXMinimizedAttribute] as? Bool == true &&
                            value["AXFullScreen"] as? Bool == false && subrole == kAXDialogSubrole
                        if value["pidStatus"] as? Int32 == AXError.success.rawValue,
                           value["pid"] as? Int32 == app.processIdentifier,
                           value[kAXRoleAttribute] as? String == kAXWindowRole,
                           subrole == kAXStandardWindowSubrole || knownMinimized {
                            selected = (elements[index], value)
                        }
                    }
                } else { reason = "ownedAXWindowsUnavailable" }
                attempts.append(sample)
                if selected != nil { break }
            }
            detail["axAttempts"] = attempts
            guard let (element, value) = selected else { throw Refusal(reason, observation: detail) }
            diagnostics.append(detail)
            var row: [String: Any] = ["windowID": number, "identifier": identifier,
                "axFrame": axFrame(element) as Any? ?? NSNull(),
                "axFullscreen": value["AXFullScreen"] ?? NSNull(),
                "axSubrole": value[kAXSubroleAttribute] ?? NSNull(),
                "axMinimized": value[kAXMinimizedAttribute] ?? NSNull(),
                "cgPresent": exact.count == 1, "cgOnScreen": false,
                "cgFrame": NSNull(), "appKitMinimized": window["minimized"] ?? NSNull()]
            if let cg = exact.first, let bounds = cg[kCGWindowBounds as String] as? NSDictionary,
               let frame = CGRect(dictionaryRepresentation: bounds) {
                row["cgFrame"] = numbers(frame)
                row["cgOnScreen"] = (cg[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true
            }
            observed.append(row)
        }
        _ = try pinned(identity, application: app)
        return ["target": identity, "windows": observed, "targetCommand": manifest["command"] ?? "",
                "geometryMutatorsAfterInitialPlacement": manifest["geometryMutatorsAfterInitialPlacement"] ?? NSNull(),
                "uptime": ProcessInfo.processInfo.systemUptime, "observationDiagnostics": diagnostics]
    }

    static func run(_ request: [String: Any]) async throws -> [String: Any] {
        try console()
        guard let action = request["action"] as? String else { throw Refusal("actionRequired") }
        switch action {
        case "scene":
            return try scene(Set((request["allowedPIDs"] as? [NSNumber] ?? []).map(\.int32Value)),
                tracked: Set((request["trackedPIDs"] as? [NSNumber] ?? []).map(\.int32Value)))
        case "dock": return try dock().receipt
        case "observe-target": return try observeTarget(request)
        case "visibility-state":
            guard let expected = request["target"] as? [String: Any] else { throw Refusal("applicationPinRequired") }
            guard let app = try? pinned(expected) else { return ["sameProcess": false] }
            return ["sameProcess": true, "target": expected, "hidden": app.isHidden,
                    "uptime": ProcessInfo.processInfo.systemUptime]
        case "visibility", "activate":
            guard let expected = request["target"] as? [String: Any] else { throw Refusal("applicationPinRequired") }
            let app = try pinned(expected), before = app.isHidden
            let accepted: Bool
            if action == "activate" { accepted = app.activate(options: []) }
            else if request["hidden"] as? Bool == true { accepted = app.hide() }
            else if request["hidden"] as? Bool == false { accepted = app.unhide() }
            else { throw Refusal("visibilityChoiceRequired") }
            return ["target": expected, "issued": true, "accepted": accepted, "beforeHidden": before,
                    "afterHidden": app.isHidden, "uptime": ProcessInfo.processInfo.systemUptime]
        case "launch-host":
            guard let path = request["app"] as? String, let home = request["home"] as? String,
                  let build = request["build"] as? String, let bundle = Bundle(path: path),
                  bundle.bundleIdentifier == "com.holdsnow.nearpane.alpha",
                  bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == build,
                  hostApplications().isEmpty else { throw Refusal("ordinaryHostLaunchPrecondition") }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.createsNewApplicationInstance = true
            config.arguments = []
            config.environment = ["CFFIXED_USER_HOME": home]
            let app = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config)
            return ["target": try pin(app), "normalLaunch": true, "arguments": [], "environmentKeys": ["CFFIXED_USER_HOME"]]
        case "enter-overview":
            try inputReady()
            let (app, _) = try target(request), identity = try pin(app), before = try dock()
            guard before.receipt["visibility"] as? String == "ordinary",
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let mode = request["mode"] as? String else { throw Refusal("ownedOrdinaryForegroundRequired") }
            if mode == "appexpose" {
                var tiles: [AXUIElement] = []
                for list in before.children where attribute(list, kAXRoleAttribute) as? String == kAXListRole {
                    guard let children = attribute(list, kAXChildrenAttribute) as? [AXUIElement], children.count <= 128 else { throw Refusal("boundedDockItemsUnavailable") }
                    tiles += children.filter {
                        // Do not inspect file/recent-document Dock URLs.
                        guard attribute($0, kAXSubroleAttribute) as? String == "AXApplicationDockItem" else { return false }
                        guard let url = attribute($0, "AXURL") as? URL, url.isFileURL else { return false }
                        return url.resolvingSymlinksInPath() == app.bundleURL?.resolvingSymlinksInPath()
                    }
                }
                guard tiles.count == 1, let tile = tiles.first else { throw Refusal("ownedDockTileNotUnique") }
                var raw: CFArray?
                guard AXUIElementCopyActionNames(tile, &raw) == .success,
                      (raw as? [String])?.contains("AXShowExpose") == true else { throw Refusal("standardAppExposeActionUnavailable") }
                _ = try pinned(identity, application: app)
                let result = AXUIElementPerformAction(tile, "AXShowExpose" as CFString)
                return ["issued": true, "accepted": result == .success, "axError": result.rawValue,
                        "mode": mode, "before": before.receipt, "uptime": ProcessInfo.processInfo.systemUptime]
            }
            guard mode == "mc", let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher"),
                  url.path.hasPrefix("/System/Applications/"), Bundle(url: url)?.bundleIdentifier == "com.apple.exposelauncher" else { throw Refusal("systemMissionControlApplicationUnavailable") }
            var code: SecStaticCode?, requirement: SecRequirement?
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                  SecRequirementCreateWithString("anchor apple and identifier \"com.apple.exposelauncher\"" as CFString, [], &requirement) == errSecSuccess,
                  let requirement, SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { throw Refusal("systemMissionControlSignatureUnavailable") }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            return ["issued": true, "accepted": true, "mode": mode, "before": before.receipt, "uptime": ProcessInfo.processInfo.systemUptime]
        case "exit-overview":
            try inputReady()
            let (app, _) = try target(request), current = try dock()
            guard let mode = request["mode"] as? String, current.marker == mode,
                  let dockPID = (current.receipt["dock"] as? [String: Any])?["pid"] as? NSNumber,
                  let front = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  [app.processIdentifier, dockPID.int32Value].contains(front) else { throw Refusal("ownedOverviewAndForegroundRequired") }
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false) else { throw Refusal("escapeEventUnavailable") }
            down.flags = []; up.flags = []
            down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap)
            return ["issued": true, "before": current.receipt, "key": "Escape", "uptime": ProcessInfo.processInfo.systemUptime]
        default: throw Refusal("unsupportedAction")
        }
    }

    static func main() async {
        var receipt: [String: Any] = ["schema": 1, "ok": false, "issued": false,
            "os": ProcessInfo.processInfo.operatingSystemVersionString]
        var result: Int32 = 0
        do {
            guard CommandLine.arguments.count == 2 else { throw Refusal("oneRequestFileRequired") }
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
            guard data.count <= 65_536, let request = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  request["schema"] as? Int == 1 else { throw Refusal("boundedRequestRequired") }
            receipt.merge(try await run(request)) { _, new in new }
            receipt["ok"] = true
        } catch {
            receipt["reason"] = (error as? Refusal)?.reason ?? String(describing: error)
            if let data = (error as? Refusal)?.observation,
               let observation = try? JSONSerialization.jsonObject(with: data) {
                receipt["observationDiagnostics"] = observation
            }
            result = 2
        }
        if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        exit(result)
    }
}
