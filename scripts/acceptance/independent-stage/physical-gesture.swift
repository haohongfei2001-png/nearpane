// Read-only observer for an explicitly enrolled Host and the three independent R4 fixture windows.
// Input is a sampling request on stdin. No events, focus changes, preference writes or screen capture.
import AppKit
import ApplicationServices
import Foundation
import Security

private typealias Row = [String: Any]
private struct Config: Decodable {
    struct Fixture: Decodable {
        struct Window: Decodable { let number: UInt32 }
        let pid: pid_t, birth: UInt64, executable: String, windows: [Window]
    }
    let schema: Int, nonce: UUID, fixtures: [Fixture]
}
private func birth(_ pid: pid_t) -> UInt64? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout.size(ofValue: info))
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { return nil }
    return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
}
private func appPath(_ pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
    return String(cString: buffer)
}
private func cdhash(_ pid: pid_t) -> String? {
    var guest: SecCode?, code: SecStaticCode?, details: CFDictionary?
    guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &guest) == errSecSuccess,
          let guest, SecCodeCheckValidity(guest, [], nil) == errSecSuccess,
          SecCodeCopyStaticCode(guest, [], &code) == errSecSuccess, let code,
          SecCodeCopySigningInformation(code, [], &details) == errSecSuccess,
          let data = (details as? Row)?[kSecCodeInfoUnique as String] as? Data else { return nil }
    return data.map { String(format: "%02x", $0) }.joined()
}
private func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}
private func element(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}
private func owner(_ element: AXUIElement) -> pid_t? {
    var pid: pid_t = 0
    return AXUIElementGetPid(element, &pid) == .success ? pid : nil
}
private func bounds(_ element: AXUIElement) -> CGRect? {
    guard let p = attr(element, kAXPositionAttribute), let s = attr(element, kAXSizeAttribute),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
          [point.x, point.y, size.width, size.height].allSatisfy(\.isFinite), size.width > 0, size.height > 0 else { return nil }
    return CGRect(origin: point, size: size)
}
private func matches(_ a: CGRect, _ b: CGRect) -> Bool {
    zip([a.minX,a.minY,a.width,a.height], [b.minX,b.minY,b.width,b.height]).allSatisfy { abs($0 - $1) <= 2 }
}
private var boundDisplay: UUID?, protectedTopology: NSDictionary?
private func screenUUID(_ screen: NSScreen) -> UUID? {
    guard let number = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
          let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
    return UUID(uuidString: CFUUIDCreateString(nil, uuid) as String)
}
private func selectedScreen() -> NSScreen? { NSScreen.screens.first { screenUUID($0) == boundDisplay } }
private func selectedBounds() -> CGRect? {
    (selectedScreen()?.deviceDescription[.init("NSScreenNumber")] as? UInt32).map(CGDisplayBounds)
}
private func desktop(home: UInt64? = nil) -> Row? {
    guard let raw = NPReadInventory() as? [Row], !raw.isEmpty else { return nil }
    let liveScreens = NSScreen.screens, ids = raw.compactMap { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) }
    let physical = liveScreens.compactMap(screenUUID)
    guard physical.count == liveScreens.count, Set(physical).count == physical.count,
          ids.count == raw.count, Set(ids).count == ids.count, Set(ids) == Set(physical),
          let main = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID())?.takeRetainedValue() else { return nil }
    let requested = boundDisplay ?? UUID(uuidString: CFUUIDCreateString(nil, main) as String)
    let candidates = raw.filter { row in
        if let home { return (row["Current Space"] as? Row)?["id64"] as? UInt64 == home }
        return (row["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) == requested
    }
    guard candidates.count == 1, let selected = candidates.first, let display = selected["Display Identifier"] as? String,
          let displayUUID = UUID(uuidString: display), boundDisplay == nil || boundDisplay == displayUUID,
          let active = selected["Current Space"] as? Row, let current = active["id64"] as? UInt64,
          let rows = selected["Spaces"] as? [Row], rows.count <= 64 else { return nil }
    let others = raw.filter { ($0["Display Identifier"] as? String).flatMap(UUID.init(uuidString:)) != displayUUID }.compactMap { row -> Row? in
        guard let id = row["Display Identifier"] as? String, let active = row["Current Space"] as? Row,
              let spaces = row["Spaces"] as? [Row] else { return nil }
        return ["display": id, "current": active.filter { ["id64", "uuid", "type"].contains($0.key) },
                "spaces": spaces.map { $0.filter { ["id64", "uuid", "type"].contains($0.key) } }]
    }.sorted { ($0["display"] as! String) < ($1["display"] as! String) }
    let screens = liveScreens.compactMap { screen -> Row? in
        guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32, let uuid = screenUUID(screen) else { return nil }
        let box = CGDisplayBounds(id)
        return ["display": uuid.uuidString, "bounds": [box.minX, box.minY, box.width, box.height],
                "scale": screen.backingScaleFactor, "rotation": CGDisplayRotation(id)]
    }.sorted { ($0["display"] as! String) < ($1["display"] as! String) }
    let topology: Row = ["screens": screens, "otherDisplays": others]
    guard screens.count == liveScreens.count, others.count == raw.count - 1,
          protectedTopology?.isEqual(to: topology) != false else { return nil }
    var ordinary = [[String: Any]](), navigationOrder = [UInt64]()
    for row in rows {
        guard let id = row["id64"] as? UInt64, id > 0, let type = row["type"] as? Int else { return nil }
        if type == 0 || type == 4 { navigationOrder.append(id) }
        if type == 0 {
            guard let uuid = row["uuid"] as? String, let valid = UUID(uuidString: uuid) else { return nil }
            ordinary.append(["id": id, "uuid": valid.uuidString])
        }
    }
    guard Set(ordinary.compactMap { $0["id"] as? UInt64 }).count == ordinary.count,
          let activeUUID = active["uuid"] as? String, let valid = UUID(uuidString: activeUUID), active["type"] as? Int == 0,
          ordinary.contains(where: { $0["id"] as? UInt64 == current && $0["uuid"] as? String == valid.uuidString }) else { return nil }
    boundDisplay = displayUUID; protectedTopology = NSDictionary(dictionary: topology)
    return ["display": displayUUID.uuidString, "ordinary": ordinary, "current": current, "navigationOrder": navigationOrder,
            "protectedTopology": topology]
}
// A third-party ordinary surface would make this an uncontrolled user desktop.
// Preserve the exact visibility rejection without collecting window titles or content.
private func ordinaryCohort(_ members: Set<UInt32>, host: pid_t) -> [Row]? {
    guard let selected = selectedBounds(),
          let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [Row] else { return nil }
    var extra = [Row]()
    for row in rows {
        guard let layer = row[kCGWindowLayer as String] as? Int, let number = row[kCGWindowNumber as String] as? UInt32 else { return nil }
        guard layer == 0, !members.contains(number) else { continue }
        guard let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds),
              [frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite),
              frame.width > 0, frame.height > 0 else { return nil }
        // Include any visible overlap, including windows crossing a display edge.
        guard !frame.intersection(selected).isEmpty else { continue }
        guard let pid = row[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        let app = NSRunningApplication(processIdentifier: pid)
        let system = app?.bundleURL?.path.hasPrefix("/System/Library/") == true
        extra.append(["window": number, "pid": pid, "owner": pid == host ? "originalHost" : system ? app?.bundleIdentifier ?? "system" : "other",
                      "alpha": row[kCGWindowAlpha as String] ?? NSNull(), "width": frame.width, "height": frame.height])
    }
    return extra
}
// Read only enabled normal card controls from this Host's actual visible AX windows.
private func fixtureCards(_ pid: pid_t, numbers: Set<String>) -> Row? {
    let app = AXUIElementCreateApplication(pid)
    guard let windows = attr(app, kAXWindowsAttribute) as? [AXUIElement],
          let cg = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [Row] else { return nil }
    let onscreen = Set(cg.compactMap { row -> UInt32? in
        guard row[kCGWindowOwnerPID as String] as? pid_t == pid else { return nil }
        return row[kCGWindowNumber as String] as? UInt32
    })
    var cards = [String](), management = [UInt32]()
    for window in windows where owner(window) == pid && onscreen.contains(NPReadAXWindowNumber(window)) {
        if attr(window, kAXIdentifierAttribute) as? String == "nearpane-main-window" {
            if attr(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole {
                management.append(NPReadAXWindowNumber(window))
            }
            continue
        }
        var queue = [window], index = 0
        while index < queue.count {
            guard queue.count <= 2048 else { return nil }
            let item = queue[index]
            index += 1
            guard owner(item) == pid else { continue }
            let id = attr(item, kAXIdentifierAttribute) as? String ?? ""
            if numbers.contains(id), attr(item, kAXRoleAttribute) as? String == kAXButtonRole,
               attr(item, kAXEnabledAttribute) as? Bool == true, let frame = bounds(item) {
                var actions: CFArray?
                if AXUIElementCopyActionNames(item, &actions) == .success,
                   (actions as? [String])?.contains(kAXPressAction) == true {
                    // A composed group's center belongs to its member pixels.
                    // Probe only its actual 8 pt outer glass, retaining the same
                    // original AX button as the required receiver at every point.
                    let points = id.hasPrefix("stage-group-select:") ? [
                        CGPoint(x: frame.minX + min(4, frame.width / 2), y: frame.midY),
                        CGPoint(x: frame.maxX - min(4, frame.width / 2), y: frame.midY),
                        CGPoint(x: frame.midX, y: frame.minY + min(4, frame.height / 2)),
                        CGPoint(x: frame.midX, y: frame.maxY - min(4, frame.height / 2))
                    ] : [CGPoint(x: frame.midX, y: frame.midY)]
                    let system = AXUIElementCreateSystemWide()
                    var matched = false
                    for point in points {
                        var hit: AXUIElement?
                        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
                              var current = hit else { continue }
                        for _ in 0..<14 {
                            guard owner(current) == pid else { break }
                            if CFEqual(current, item) { matched = true; break }
                            guard let parent = element(attr(current, kAXParentAttribute)) else { break }
                            current = parent
                        }
                        if matched { cards.append(id); break }
                    }
                }
            }
            if let children = attr(item, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: children) }
        }
    }
    return ["fixtureCards": cards.sorted(), "ordinaryManagement": management.sorted()]
}
private func origin(_ host: pid_t, cards: Set<String>, appKitPoint: CGPoint? = nil) -> String {
    // Global AppKit-to-Quartz Y conversion uses the menu-bar display, even for a selected secondary display.
    guard let screen = NSScreen.screens.first else { return "unknown" }
    let pointer = appKitPoint ?? NSEvent.mouseLocation
    let point = CGPoint(x: pointer.x, y: screen.frame.maxY - pointer.y)
    guard selectedBounds()?.contains(point) == true else { return "unknown" }
    var actual: AXUIElement?
    if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &actual) == .success,
       var current = actual, let pid = owner(current), pid == host {
        for _ in 0..<14 {
            guard owner(current) == pid else { break }
            let id = attr(current, kAXIdentifierAttribute) as? String ?? ""
            // Member buttons and the background are siblings. Only the exact
            // ancestor of an enrolled group may identify a member as sidebar.
            let groupPrefix = "native-window-group:"
            let enrolledGroup = id.hasPrefix(groupPrefix) &&
                cards.contains("stage-group-select:" + String(id.dropFirst(groupPrefix.count)))
            if cards.contains(id) || enrolledGroup ||
               ["desktop-reserved-region", "sidebar-module-scroll", "sidebar-clock", "nearpane-open-panel"].contains(id) { return "sidebar" }
            guard let parent = element(attr(current, kAXParentAttribute)) else { break }
            current = parent
        }
    }
    // Only a system desktop layer under the pointer can satisfy the other origin.
    // AppKit can exclude the wallpaper from windowNumber(at:). The frontmost
    // nontransparent WindowServer surface under the point must be a real desktop layer.
    guard let ordered = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [Row] else { return "unknown" }
    var hit: Row?
    for row in ordered {
        guard let alpha = row[kCGWindowAlpha as String] as? Double,
              let dict = row[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: dict) else { return "unknown" }
        if alpha > 0 && rect.contains(point) { hit = row; break }
    }
    guard let number = hit?[kCGWindowNumber as String] as? Int, Thread.isMainThread else { return "unknown" }
    return MainActor.assumeIsolated {
        WallpaperRevealMonitor.isBlankDesktop(at: point, windowNumber: number) ? "desktop" : "unknown"
    }
}
private func blankRegion(_ pid: pid_t) -> String? {
    guard let screen = selectedScreen() else { return nil }
    let f = screen.visibleFrame
    for (name, x, y): (String, CGFloat, CGFloat) in [
        ("upper-left", 0.12, 0.8), ("upper-right", 0.85, 0.8), ("lower-left", 0.12, 0.15),
        ("lower-right", 0.85, 0.15), ("upper-center", 0.5, 0.8), ("lower-center", 0.5, 0.15)] {
        let point = CGPoint(x: f.minX + x * f.width, y: f.minY + y * f.height)
        if origin(pid, cards: [], appKitPoint: point) == "desktop" { return name }
    }
    return nil
}
private func metrics(_ pid: pid_t) -> Row? {
    let center = DistributedNotificationCenter.default(), nonce = UUID().uuidString
    var reply: Row?
    let token = center.addObserver(forName: .init("com.holdsnow.nearpane.preview-metrics.reply"), object: nonce, queue: .main) { notice in
        guard let fields = notice.userInfo, fields["pid"] as? Int32 == pid,
              let eligible = fields["windowDispatchEligible"] as? NSNumber,
              let stage = fields["stageManagerOwnsDispatch"] as? NSNumber,
              let mode = fields["missionControlPresented"] as? NSNumber,
              let reason = fields["missionControlObservation"] as? String,
              (mode.intValue == 0 && reason == "signedDockAXListWithoutMC") || (mode.intValue == 1 && reason == "signedDockMCIdentifier"),
              let start = fields["missionControlReadStartUptime"] as? Double,
              let end = fields["missionControlReadEndUptime"] as? Double,
              end >= start, start > 0, ProcessInfo.processInfo.systemUptime - start <= 1.25,
              end <= ProcessInfo.processInfo.systemUptime else { return }
        reply = ["eligible": eligible.boolValue, "stageManager": stage.boolValue, "overview": mode.intValue, "dockEvidence": reason,
                 "start": start, "end": end]
    }
    defer { center.removeObserver(token) }
    center.postNotificationName(.init("com.holdsnow.nearpane.preview-metrics.request"), object: String(pid),
                                userInfo: ["nonce": nonce], deliverImmediately: true)
    let deadline = ProcessInfo.processInfo.systemUptime + 0.4
    while reply == nil && ProcessInfo.processInfo.systemUptime < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.012)) }
    return reply
}
private func preferences(_ domain: String) -> Row {
    var result: Row = [:]
    for key in ["TrackpadThreeFingerHorizSwipeGesture","TrackpadFourFingerHorizSwipeGesture",
                "TrackpadThreeFingerVertSwipeGesture","TrackpadFourFingerVertSwipeGesture"] {
        result[key] = CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber ?? NSNull() as Any
    }
    for key in ["showMissionControlGestureEnabled","showAppExposeGestureEnabled"] {
        result[key] = CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? NSNumber ?? NSNull() as Any
    }
    return result
}
private struct Member {
    let pid: pid_t, birth: UInt64, path: String, number: UInt32, ax: AXUIElement, frame: CGRect
    func read(_ home: UInt64, front: pid_t?) -> Row? {
        guard Self.sameProcess(self), owner(ax) == pid, NPReadAXWindowNumber(ax) == number,
              let mini = attr(ax, kAXMinimizedAttribute) as? Bool, let frameNow = bounds(ax),
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [Row], rows.count == 1,
              rows[0][kCGWindowOwnerPID as String] as? pid_t == pid, rows[0][kCGWindowNumber as String] as? UInt32 == number,
              let cgBounds = rows[0][kCGWindowBounds as String] as? NSDictionary, let cg = CGRect(dictionaryRepresentation: cgBounds),
              rows[0][kCGWindowLayer as String] as? Int == 0,
              let memberships = NPReadWindowSpacesIncludingHidden(number) as? [UInt64], memberships.count == 1,
              let space = memberships.first, let reverse = NPReadCatalogSpaceWindowNumbers(space) as? [UInt32],
              reverse.filter({ $0 == number }).count == 1 else { return nil }
        var enrolled = number
        guard let visible = NPReadVisibleWindowDescriptions(&enrolled, 1) as? [Row], visible.count <= 1,
              visible.allSatisfy({ $0[kCGWindowNumber as String] as? UInt32 == number && $0[kCGWindowOwnerPID as String] as? pid_t == pid }) else { return nil }
        let focused = front == pid ? element(attr(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute)) : nil
        return ["pid": pid, "birth": birth, "number": number, "space": space, "atHome": space == home,
                "visible": visible.count == 1, "minimized": mini,
                "cgFrame": [cg.minX, cg.minY, cg.width, cg.height],
                "frameMatches": matches(frame, frameNow) && matches(frame, cg),
                "focused": focused.map { CFEqual($0, ax) && NPReadAXWindowNumber($0) == number } ?? false]
    }
    static func sameProcess(_ member: Member) -> Bool { started(member.pid) == member.birth && appPath(member.pid) == member.path }
}
private func started(_ pid: pid_t) -> UInt64? { birth(pid) }
private func emit(_ row: Row) {
    guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { exit(2) }
    FileHandle.standardOutput.write(data + Data([10]))
}
private func enroll(_ config: Config) -> [Member]? {
    guard config.schema == 1, config.fixtures.count == 2, config.fixtures.map({ $0.windows.count }).sorted() == [1, 2] else { return nil }
    var result = [Member]()
    for fixture in config.fixtures {
        let path = URL(fileURLWithPath: fixture.executable).resolvingSymlinksInPath().path
        let app = NSRunningApplication(processIdentifier: fixture.pid)
        guard birth(fixture.pid) == fixture.birth, appPath(fixture.pid) == path, cdhash(fixture.pid) != nil,
              ["com.holdsnow.stage-engine-fixture-a","com.holdsnow.stage-engine-fixture-b"].contains(app?.bundleIdentifier),
              let list = attr(AXUIElementCreateApplication(fixture.pid), kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        for window in fixture.windows {
            let matches = list.filter { owner($0) == fixture.pid && NPReadAXWindowNumber($0) == window.number }
            guard matches.count == 1, let entry = matches.first, let frame = bounds(entry) else { return nil }
            result.append(.init(pid: fixture.pid, birth: fixture.birth, path: path, number: window.number, ax: entry, frame: frame))
        }
    }
    return Set(result.map(\.number)).count == 3 && Set(result.map(\.pid)).count == 2 ? result : nil
}
// Read the existing project census only for the operator's declared test desktops.
// Publish counts and signed system classifications, never third-party window numbers or titles.
private func operatorInventory(_ ids: [UInt64], host: pid_t = 0) -> Row {
    guard AXIsProcessTrusted(), NPReadOnlySpacesOpen() == 1, let first = desktop(),
          ids.count <= 2, Set(ids).count == ids.count,
          let ordinary = first["ordinary"] as? [Row], ids.allSatisfy({ id in ordinary.contains { $0["id"] as? UInt64 == id } })
    else { return ["status": "UNAVAILABLE"] }
    var occupancy = Row()
    if !ids.isEmpty {
        guard let census = NPContractMemberReport(ids.map { NSNumber(value: $0) } as CFArray, host) as? [String: Row] else {
            return ["status": "UNAVAILABLE"]
        }
        for id in ids {
            guard let report = census[String(id)], let ordinary = report["ordinary"] as? [Row],
                  let unknown = report["unresolved"] as? Int, let others = report["otherMembers"] as? Int,
                  let rows = report["otherDetails"] as? [Row], rows.count == others else { return ["status": "UNAVAILABLE"] }
            let verified = rows.allSatisfy { detail in
                guard let code = detail["code"] as? Row, code["apple"] as? Bool == true,
                      let identifier = code["identifier"] as? String, let layer = detail["layer"] as? Int,
                      let reverse = detail["reverse"] as? [UInt64], let forward = detail["forward"] as? [UInt64],
                      reverse == [id], forward == [id] else { return false }
                return (identifier == "com.apple.dock" && layer == -1) ||
                       (identifier == "com.apple.WindowServer" && layer == 24)
            }
            occupancy[String(id)] = ["ordinaryCount": ordinary.count, "unresolved": unknown,
                "otherCount": others, "otherVerifiedSystem": verified,
                "empty": ordinary.isEmpty && unknown == 0 && verified]
        }
    }
    guard let last = desktop(), NSDictionary(dictionary: first).isEqual(to: last) else { return ["status": "UNAVAILABLE"] }
    let stage = CFPreferencesCopyAppValue("GloballyEnabled" as CFString, "com.apple.WindowManager" as CFString) as? NSNumber
    return ["status": "OBSERVED", "desktop": last, "occupancy": occupancy,
            "stageManagerPreference": stage as Any? ?? NSNull(), "uptime": ProcessInfo.processInfo.systemUptime]
}

// Cross-check a native thumbnail with a fresh system AX hit and the foremost CG
// surface at the same point. No system or fixture surface is activated.
private func nativeThumbnail(in windows: [Row], enrolled: Set<UInt32>) -> Row? {
    let identifier = "com.apple.WindowManager"
    let executable = "/System/Library/CoreServices/WindowManager.app/Contents/MacOS/WindowManager"
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
    guard apps.count == 1, let app = apps.first else { return nil }
    let pid = app.processIdentifier
    var guest: SecCode?, requirement: SecRequirement?
    guard !app.isTerminated, let stamp = birth(pid), appPath(pid) == executable, let code = cdhash(pid),
          SecRequirementCreateWithString("anchor apple and identifier \"com.apple.WindowManager\"" as CFString, [], &requirement) == errSecSuccess,
          let requirement, SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: pid] as CFDictionary, [], &guest) == errSecSuccess,
          let guest, SecCodeCheckValidity(guest, [], requirement) == errSecSuccess, windows.count <= 4096 else { return nil }

    func box(_ row: Row) -> CGRect? {
        guard let raw = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: raw)
    }
    func hits(_ point: CGPoint, _ twin: UInt32, _ rows: [Row]) -> Bool {
        for row in rows {
            guard let frame = box(row) else { return false }
            if frame.contains(point) {
                return row[kCGWindowNumber as String] as? UInt32 == twin && row[kCGWindowOwnerPID as String] as? pid_t == pid
                    && row[kCGWindowLayer as String] as? Int == 0
            }
        }
        return false
    }
    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system, 0.08)
    for row in windows where row[kCGWindowOwnerPID as String] as? pid_t == pid && row[kCGWindowLayer as String] as? Int == 0 {
        guard let frame = box(row), !frame.isEmpty, let twin = row[kCGWindowNumber as String] as? UInt32 else { continue }
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard hits(point, twin, windows) else { continue }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, var node = hit else { continue }
        var originals: [UInt32]?, button: CGRect?
        for _ in 0..<10 {
            guard owner(node) == pid else { break }
            AXUIElementSetMessagingTimeout(node, 0.08)
            if let raw = attr(node, "AXWindowsIDs") as? [NSNumber] {
                let numbers = raw.compactMap { UInt32($0.stringValue) }
                guard attr(node, kAXRoleAttribute) as? String == kAXButtonRole, !numbers.isEmpty,
                      numbers.count == raw.count, Set(numbers).count == numbers.count, Set(numbers).isSubset(of: enrolled),
                      let rect = bounds(node), rect.contains(point) else { break }
                originals = numbers.sorted(); button = rect
            }
            if attr(node, kAXIdentifierAttribute) as? String == "sm.strip" {
                guard let originals, let button,
                      let after = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [Row], after.count <= 4096,
                      hits(point, twin, after), !app.isTerminated, birth(pid) == stamp,
                      appPath(pid) == executable, cdhash(pid) == code else { break }
                return ["managerPID": pid, "managerBirth": stamp, "managerExecutable": executable, "managerCDHash": code,
                        "twin": twin, "point": [point.x,point.y], "buttonFrame": [button.minX,button.minY,button.width,button.height],
                        "members": originals, "role": kAXButtonRole, "strip": "sm.strip", "cgAndAXHit": true,
                        "uptime": ProcessInfo.processInfo.systemUptime]
            }
            guard let parent = element(attr(node, kAXParentAttribute)) else { break }
            node = parent
        }
    }
    return nil
}

// Read the original production sidebar without activating a panel or requesting pixels.
// Only identifiers for the enrolled group controls and fixture window geometry leave this observer.
private func sidebarGroupSample(host: pid_t, stamp: UInt64, code: String, path: String, nonce: UUID,
                                members: [Member], controlsOnly: Bool = false, retainPanel: ((AXUIElement) -> Bool)? = nil) -> Row? {
    func stageMode() -> Bool? {
        let domain = "com.apple.WindowManager" as CFString, key = "GloballyEnabled" as CFString
        guard CFPreferencesAppSynchronize(domain) else { return nil }
        if let value = CFPreferencesCopyAppValue(key, domain) {
            return CFGetTypeID(value) == CFBooleanGetTypeID() ? value as? Bool : nil
        }
        let keys = [key] as CFArray
        guard !CFPreferencesAppValueIsForced(key, domain), [kCFPreferencesCurrentHost, kCFPreferencesAnyHost].allSatisfy({
            CFDictionaryGetCount(CFPreferencesCopyMultiple(keys, domain, kCFPreferencesCurrentUser, $0)) == 0
        }), CFPreferencesCopyAppValue(key, domain) == nil else { return nil }
        return false
    }
    func frame(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height] }
    // Read the typography of one character from a named transcript field.
    // Only a boolean and the numerical size leave this process.
    func transcriptRead(_ node: AXUIElement, clippedTo clip: CGRect) -> Row {
        guard attr(node, kAXRoleAttribute) as? String == kAXTextAreaRole,
              let count = attr(node, kAXNumberOfCharactersAttribute) as? Int, count > 0,
              let visible = attr(node, kAXVisibleCharacterRangeAttribute), CFGetTypeID(visible) == AXValueGetTypeID() else { return [:] }
        var shown = CFRange()
        guard AXValueGetValue(visible as! AXValue, .cfRange, &shown), shown.location >= 0, shown.location < count,
              shown.length > 0, shown.length <= count - shown.location else { return [:] }
        var range = CFRange(location: shown.location, length: 1), output: CFTypeRef?, glyph = CGRect.zero
        guard let parameter = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(node, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          parameter, &output) == .success,
              let box = output, CFGetTypeID(box) == AXValueGetTypeID(), AXValueGetValue(box as! AXValue, .cgRect, &glyph),
              !glyph.intersection(clip).isEmpty else { return [:] }
        output = nil
        guard AXUIElementCopyParameterizedAttributeValue(node, kAXAttributedStringForRangeParameterizedAttribute as CFString,
                                                          parameter, &output) == .success,
              let text = output as? NSAttributedString, text.length > 0 else { return [:] }
        let attributes = text.attributes(at: 0, effectiveRange: nil)
        let axFont = attributes[.init(kAXFontTextAttribute.takeUnretainedValue() as String)] as? NSDictionary
        let points = (axFont?[kAXFontSizeKey.takeUnretainedValue() as String] as? NSNumber)?.doubleValue
            ?? (attributes[.font] as? NSFont).map { Double($0.pointSize) }
        guard let points, points.isFinite, points > 0 else { return ["positiveVisibleTextRange": true] }
        return ["positiveVisibleTextRange": true, "readableFontPoints": points]
    }
    func viewport(_ node: AXUIElement, in panel: AXUIElement) -> [Double]? {
        guard var clip = bounds(panel) else { return nil }
        var current = node, scrolls = 0
        for _ in 0..<48 {
            guard owner(current) == host else { return nil }
            if CFEqual(current,panel) { return scrolls > 0 && !clip.isEmpty ? frame(clip) : nil }
            if attr(current,kAXRoleAttribute) as? String == kAXScrollAreaRole {
                guard let box = bounds(current), !box.isEmpty else { return nil }
                clip = clip.intersection(box)
                scrolls += 1
            }
            guard let parent = element(attr(current,kAXParentAttribute)) else { return nil }
            current = parent
        }
        return nil
    }
    let began = ProcessInfo.processInfo.systemUptime
    let app = AXUIElementCreateApplication(host)
    guard birth(host) == stamp, appPath(host) == path, cdhash(host) == code,
          let mode = stageMode(), let first = desktop(), let home = first["current"] as? UInt64,
          let displayID = first["display"] as? String, let displayBounds = selectedBounds(),
          let windows = attr(app, kAXWindowsAttribute) as? [AXUIElement],
          let cg = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [Row] else { return nil }
    let hostWindows = Set(cg.compactMap { row in
        row[kCGWindowOwnerPID as String] as? pid_t == host ? row[kCGWindowNumber as String] as? UInt32 : nil
    })
    var cards = [Row](), controls = [Row](), panels = [Row](), tiles = [(String, CGRect, UInt32)]()
    let native = retainPanel != nil
    let groupRead = !controlsOnly && !native
    var regions = [UInt32](), notices = [UInt32]()
    for window in windows where owner(window) == host && hostWindows.contains(NPReadAXWindowNumber(window)) {
        guard let panel = bounds(window) else { return nil }
        guard panel.intersects(displayBounds) else { continue }
        let panelNumber = NPReadAXWindowNumber(window)
        panels.append(["window": panelNumber, "frame": frame(panel)])
        var queue: [(AXUIElement, String?)] = [(window, nil)], i = 0
        while i < queue.count {
            guard queue.count <= 2048 else { return nil }
            let (node, parentGroup) = queue[i]
            i += 1
            guard owner(node) == host else { return nil }
            if native, let box = bounds(node), box.intersects(panel) {
                if attr(node, kAXIdentifierAttribute) as? String == "desktop-reserved-region" {
                    guard retainPanel?(window) == true else { return nil }
                    regions.append(panelNumber)
                }
                if attr(node, kAXRoleAttribute) as? String == kAXStaticTextRole,
                   [kAXValueAttribute, kAXTitleAttribute].contains(where: {
                        attr(node, $0) as? String == "使用 Nearpane 窗口组前，请关闭系统台前调度。"
                   }) { notices.append(panelNumber) }
            }
            let identifier = attr(node, kAXIdentifierAttribute) as? String
            let childGroup = groupRead && identifier?.hasPrefix("native-window-group:") == true ? identifier : parentGroup
            let grouped = groupRead && (identifier?.hasPrefix("native-window-group:") == true ||
                                        identifier?.hasPrefix("native-space-window:") == true)
            if let id = identifier,
               grouped || ["native-held-group:", "held-window:", "observed-window-group:", "current-desktop-window:", "stage-group-select:"].contains(where: id.hasPrefix),
               let box = bounds(node), !box.isEmpty, box.intersects(panel) {
                var row: Row = ["identifier": id, "frame": frame(box), "panel": panelNumber,
                                "viewport": viewport(node,in:window) as Any? ?? NSNull()]
                if let parentGroup { row["parentGroup"] = parentGroup }
                cards.append(row)
                if id.hasPrefix("held-window:") || (groupRead && id.hasPrefix("native-space-window:")) {
                    tiles.append((id, box, panelNumber))
                }
            }
            if controlsOnly, let id = attr(node, kAXIdentifierAttribute) as? String,
               ["voice-", "tray-", "file-board-", "quick-notes-"].contains(where: id.hasPrefix),
               let box = bounds(node), !box.isEmpty, box.intersects(panel) {
                var row: Row = ["identifier": id, "frame": frame(box), "panel": panelNumber,
                                "role": (attr(node, kAXRoleAttribute) as? String) ?? "",
                                "enabled": (attr(node, kAXEnabledAttribute) as? Bool) as Any? ?? NSNull(),
                                "viewport": viewport(node,in:window) as Any? ?? NSNull()]
                if id == "voice-capture-toggle", let value = attr(node, kAXValueAttribute) as? String {
                    row["captureState"] = ["暂停": "paused", "待命": "standby", "正在识别": "recognizing"][value]
                }
                if id.hasPrefix("voice-transcript-"), UUID(uuidString: String(id.dropFirst("voice-transcript-".count))) != nil {
                    let clip = viewport(node,in:window).map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) } ?? panel
                    row.merge(transcriptRead(node, clippedTo: clip.intersection(panel).intersection(box))) { _, new in new }
                }
                controls.append(row)
            }
            var children: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &children)
            if status == .success, let list = children as? [AXUIElement] { queue += list.map { ($0, childGroup) } }
            else if status != .attributeUnsupported && status != .noValue { return nil }
        }
    }
    var intersections = [Row]()
    for (index, a) in tiles.enumerated() {
        for b in tiles.dropFirst(index + 1) where a.2 == b.2 {
            let overlap = a.1.intersection(b.1)
            guard !overlap.isEmpty, overlap.width > 2, overlap.height > 2 else { continue }
            var hit: AXUIElement?, receiver: String?
            let rc = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(overlap.midX), Float(overlap.midY), &hit)
            if rc == .success, var node = hit {
                for _ in 0..<14 {
                    guard owner(node) == host else { break }
                    if let id = attr(node, kAXIdentifierAttribute) as? String, id == a.0 || id == b.0 {
                        receiver = id; break
                    }
                    guard let parent = element(attr(node, kAXParentAttribute)) else { break }
                    node = parent
                }
            }
            intersections.append(["members": [a.0, b.0], "point": [overlap.midX, overlap.midY],
                                  "axStatus": rc.rawValue, "receiver": receiver as Any? ?? NSNull()])
        }
    }
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    var originals = [Row]()
    for member in members where !controlsOnly {
        guard let state = member.read(home, front: front), let box = bounds(member.ax) else { return nil }
        originals.append(state.merging(["frame": frame(box), "birth": member.birth]) { _, new in new })
    }
    // The pressure fixture may close its last document or create more while the
    // originally enrolled fixture process and executable remain the same.
    var documents = [Row]()
    if controlsOnly {
        var visited = Set<pid_t>()
        for member in members where visited.insert(member.pid).inserted {
            guard Member.sameProcess(member) else { return nil }
            let source = AXUIElementCreateApplication(member.pid)
            guard let windows = attr(source, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
            for window in windows {
                guard owner(window) == member.pid else { return nil }
                guard attr(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else { continue }
                let number = NPReadAXWindowNumber(window)
                guard number != 0, let box = bounds(window),
                      let mini = attr(window, kAXMinimizedAttribute) as? Bool,
                      let membership = NPReadWindowSpacesIncludingHidden(number) as? [UInt64] else { return nil }
                documents.append(["pid": member.pid, "birth": member.birth, "number": number, "frame": frame(box),
                                  "minimized": mini, "spaces": membership,
                                  "onscreen": cg.contains { $0[kCGWindowOwnerPID as String] as? pid_t == member.pid &&
                                      $0[kCGWindowNumber as String] as? UInt32 == number }])
            }
            guard Member.sameProcess(member) else { return nil }
        }
    }
    // Collect only the count of out-of-scope ordinary surfaces. A zero must
    // be proven by a complete read of the physical desktop.
    let pressureDocs = Set(documents.compactMap { $0["number"] as? UInt32 })
    let bystanders = controlsOnly ? ordinaryCohort(pressureDocs,host:host)?.count : nil
    let enrolled = Set(members.map(\.number))
    let strip = native && mode ? nativeThumbnail(in: cg, enrolled: enrolled) : nil
    let order = cg.compactMap { $0[kCGWindowNumber as String] as? UInt32 }.filter(enrolled.contains)
    guard birth(host) == stamp, appPath(host) == path, cdhash(host) == code, stageMode() == mode,
          let last = desktop(), NSDictionary(dictionary: first).isEqual(to: last),
          NSWorkspace.shared.frontmostApplication?.processIdentifier == front else { return nil }
    return ["schema": 1, "event": controlsOnly ? "sidebarControlRead" : "sidebarGroupRead", "nonce": nonce.uuidString, "hostPID": host,
            "hostBirth": stamp, "hostCDHash": code, "hostExecutable": path, "stageManagerEnabled": mode,
            "home": home, "start": began, "end": ProcessInfo.processInfo.systemUptime,
            "display": frame(displayBounds), "displayID": displayID, "cards": cards,
            "frontToBack": order, "members": originals, "intersections": intersections,
            "panels": panels, "controls": controls, "documents": documents,
            "regions": regions, "retainedPanelAX": native && regions.count == 1, "nativeNotices": notices, "nativeThumbnail": strip as Any? ?? NSNull(),
            "additionalOrdinaryCount": bystanders as Any? ?? NSNull()]
}

private func observe() {
    let args = CommandLine.arguments
    if args.dropFirst().first == "--operator-inventory" {
        let values = args.dropFirst(2).compactMap(UInt64.init)
        guard values.count == args.count - 2 else { emit(["status": "UNAVAILABLE"]); return }
        emit(operatorInventory(values))
        return
    }
    guard args.count == 6, let pid = pid_t(args[1]), let stamp = birth(pid),
          appPath(pid) == args[2], let code = cdhash(pid), code == args[3],
          let fixtureBytes = FileManager.default.contents(atPath: args[4]),
          let config = try? JSONDecoder().decode(Config.self, from: fixtureBytes),
          ["com.apple.driver.AppleBluetoothMultitouch.trackpad", "com.apple.AppleMultitouchTrackpad"].contains(args[5]),
          AXIsProcessTrusted(), NPReadOnlySpacesOpen() == 1,
          let members = enroll(config), let firstMember = members.first,
          let homes = NPReadWindowSpacesIncludingHidden(firstMember.number) as? [UInt64], homes.count == 1,
          let home = homes.first, members.allSatisfy({ NPReadWindowSpacesIncludingHidden($0.number) as? [UInt64] == homes }),
          let start = desktop(home: home) else {
        emit(["status": "BLOCKED", "reason": "hostFixtureOrDesktopEnrollmentUnavailable"]); return
    }
    let ids = Set(members.map { "current-desktop-window:\($0.pid):\($0.number)" })
    let groupPrefixes = ["stage-group-select:", "native-held-group:"]
    var scopedCards = ids
    var operatorNeighbor: UInt64?
    func sample() -> Row {
        let began = ProcessInfo.processInfo.systemUptime
        guard birth(pid) == stamp, appPath(pid) == args[2], cdhash(pid) == code else { return ["status": "BLOCKED", "reason": "hostIdentityChanged"] }
        let first = desktop()
        if let operatorNeighbor, let first, let current = first["current"] as? UInt64, current != home && current != operatorNeighbor {
            return ["status": "OUTSIDE_OPERATOR_PAIR", "desktop": first]
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let hit = origin(pid, cards: scopedCards), observed = members.map { $0.read(home, front: front) }
        let state = metrics(pid), extras = ordinaryCohort(Set(members.map(\.number)), host: pid), last = desktop()
        let stable = first != nil && last != nil && NSDictionary(dictionary: first!).isEqual(to: last!)
        return ["status": "SAMPLE", "start": began, "end": ProcessInfo.processInfo.systemUptime,
                "desktop": stable ? first! : NSNull() as Any, "origin": hit, "metrics": state ?? NSNull() as Any,
                "members": observed.map { $0 ?? NSNull() as Any }, "onlyEnrolledOrdinaryVisible": extras?.isEmpty == true, "additionalOrdinarySurfaces": extras as Any? ?? NSNull(),
                "focusStable": front != nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == front]
    }
    var nativePanel: AXUIElement?
    func retainNativePanel(_ window: AXUIElement) -> Bool {
        if let original = nativePanel { return CFEqual(original, window) }
        nativePanel = window
        return true
    }
    let initial = sample()
    guard let admitted = initial["desktop"] as? Row, NSDictionary(dictionary: start).isEqual(to: admitted) else {
        emit(["status": "BLOCKED", "reason": "originalDesktopUnavailable", "sample": initial]); return
    }
    emit(["status": "ENROLLED", "nonce": config.nonce.uuidString, "pid": pid, "birth": stamp, "cdhash": code,
          "home": home, "initial": initial, "preferences": preferences(args[5])])
    while let command = readLine() {
        guard birth(pid) == stamp, appPath(pid) == args[2], cdhash(pid) == code else {
            emit(["status": "BLOCKED", "reason": "hostIdentityChanged"]); return
        }
        if command == "sidebar-groups" || command == "sidebar-controls" || command == "sidebar-native" {
            emit(sidebarGroupSample(host: pid, stamp: stamp, code: code, path: args[2],
                                    nonce: config.nonce, members: members, controlsOnly: command == "sidebar-controls",
                                    retainPanel: command == "sidebar-native" ? retainNativePanel : nil) ?? ["status": "UNAVAILABLE"])
        } else if command == "preferences" { emit(preferences(args[5])) }
        else if command == "observe" { emit(sample()) }
        else if command.hasPrefix("bind-neighbor "), let id = UInt64(command.dropFirst(14)) {
            let order = start["navigationOrder"] as? [UInt64], candidates = start["ordinary"] as? [Row]
            guard operatorNeighbor == nil, let order, let a = order.firstIndex(of: home), let b = order.firstIndex(of: id),
                  abs(a - b) == 1, candidates?.contains(where: { $0["id"] as? UInt64 == id }) == true else {
                emit(["bound": NSNull()]); continue
            }
            operatorNeighbor = id
            emit(["bound": id])
        }
        else if command.hasPrefix("neighbor "), let dest = UInt64(command.dropFirst(9)), dest == operatorNeighbor {
            emit(operatorInventory([dest], host: pid))
        }
        else if command == "permissions" {
            let nonce = UUID().uuidString
            DistributedNotificationCenter.default().postNotificationName(.init("com.holdsnow.nearpane.preview-metrics.request"),
                object: String(pid), userInfo: ["nonce": nonce, "check": "permissions"], deliverImmediately: true)
            emit(["request": nonce])
        }
        else if command.hasPrefix("opening ") {
            let values = command.dropFirst(8).split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            guard values.count <= members.count else { return }
            scopedCards = ids.union(values.flatMap { group in groupPrefixes.map { $0 + group.uuidString } })
            var opening = fixtureCards(pid, numbers: scopedCards) ?? ["status": "UNAVAILABLE"]
            opening["blankDesktopRegion"] = blankRegion(pid) as Any? ?? NSNull()
            emit(opening)
        }
        else { return }
    }
}
@main private enum Observer { static func main() { observe() } }
