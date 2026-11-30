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
private func desktop() -> Row? {
    guard let raw = NPReadInventory() as? [Row], raw.count == 1, let display = raw[0]["Display Identifier"] as? String,
          let displayUUID = UUID(uuidString: display), let screen = NSScreen.screens.first, NSScreen.screens.count == 1,
          let number = screen.deviceDescription[.init("NSScreenNumber")] as? UInt32,
          let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
          UUID(uuidString: CFUUIDCreateString(nil, uuid) as String) == displayUUID,
          let active = raw[0]["Current Space"] as? Row, let current = active["id64"] as? UInt64,
          let rows = raw[0]["Spaces"] as? [Row], rows.count <= 64 else { return nil }
    var ordinary = [[String: Any]]()
    for row in rows {
        guard let id = row["id64"] as? UInt64, id > 0, let type = row["type"] as? Int else { return nil }
        if type == 0 {
            guard let uuid = row["uuid"] as? String, let valid = UUID(uuidString: uuid) else { return nil }
            ordinary.append(["id": id, "uuid": valid.uuidString])
        }
    }
    guard Set(ordinary.compactMap { $0["id"] as? UInt64 }).count == ordinary.count,
          let activeUUID = active["uuid"] as? String, let valid = UUID(uuidString: activeUUID), active["type"] as? Int == 0,
          ordinary.contains(where: { $0["id"] as? UInt64 == current && $0["uuid"] as? String == valid.uuidString }) else { return nil }
    return ["display": displayUUID.uuidString, "ordinary": ordinary, "current": current]
}
// A third-party ordinary surface would make this an uncontrolled user desktop.
// Preserve the exact visibility rejection without collecting window titles or content.
private func ordinaryCohort(_ members: Set<UInt32>, host: pid_t) -> [Row]? {
    guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [Row] else { return nil }
    var extra = [Row]()
    for row in rows {
        guard let layer = row[kCGWindowLayer as String] as? Int, let number = row[kCGWindowNumber as String] as? UInt32 else { return nil }
        guard layer == 0, !members.contains(number) else { continue }
        guard let pid = row[kCGWindowOwnerPID as String] as? pid_t,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        let app = NSRunningApplication(processIdentifier: pid)
        let system = app?.bundleURL?.path.hasPrefix("/System/Library/") == true
        extra.append(["window": number, "pid": pid, "owner": pid == host ? "originalHost" : system ? app?.bundleIdentifier ?? "system" : "other",
                      "alpha": row[kCGWindowAlpha as String] ?? NSNull(), "width": frame.width, "height": frame.height])
    }
    return extra
}
private func origin(_ host: pid_t) -> String {
    guard let screen = NSScreen.screens.first else { return "unknown" }
    let pointer = NSEvent.mouseLocation
    let point = CGPoint(x: pointer.x, y: screen.frame.maxY - pointer.y)
    var actual: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &actual) == .success,
          var current = actual, let pid = owner(current) else { return "unknown" }
    if pid == host {
        for _ in 0..<14 {
            guard owner(current) == pid else { break }
            let id = attr(current, kAXIdentifierAttribute) as? String ?? ""
            if ["sidebar-module-scroll", "sidebar-clock", "nearpane-open-panel"].contains(id)
                || id.hasPrefix("stage-group-select:") || id.hasPrefix("sidebar-visual-group:") { return "sidebar" }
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
    guard let hit, let background = hit[kCGWindowOwnerPID as String] as? pid_t,
          let layer = hit[kCGWindowLayer as String] as? Int,
          layer >= CGWindowLevelForKey(.desktopWindow), layer <= CGWindowLevelForKey(.desktopIconWindow),
          let axPath = NSRunningApplication(processIdentifier: pid)?.bundleURL?.path,
          let cgPath = NSRunningApplication(processIdentifier: background)?.bundleURL?.path else { return "unknown" }
    let system = ["/System/Library/CoreServices/Finder.app", "/System/Library/CoreServices/Dock.app",
                  "/System/Library/CoreServices/WallpaperAgent.app"]
    guard system.contains(axPath), system.contains(cgPath) else { return "unknown" }
    return "desktop"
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
private func main() {
    let args = CommandLine.arguments
    guard args.count == 6, let pid = pid_t(args[1]), let stamp = birth(pid),
          appPath(pid) == args[2], let code = cdhash(pid), code == args[3],
          let fixtureBytes = FileManager.default.contents(atPath: args[4]),
          let config = try? JSONDecoder().decode(Config.self, from: fixtureBytes),
          ["com.apple.driver.AppleBluetoothMultitouch.trackpad", "com.apple.AppleMultitouchTrackpad"].contains(args[5]),
          AXIsProcessTrusted(), NPReadOnlySpacesOpen() == 1,
          let start = desktop(), let home = start["current"] as? UInt64, let members = enroll(config) else {
        emit(["status": "BLOCKED", "reason": "hostFixtureOrDesktopEnrollmentUnavailable"]); return
    }
    func sample() -> Row {
        let began = ProcessInfo.processInfo.systemUptime
        guard birth(pid) == stamp, appPath(pid) == args[2], cdhash(pid) == code else { return ["status": "BLOCKED", "reason": "hostIdentityChanged"] }
        let first = desktop(), front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let hit = origin(pid), observed = members.map { $0.read(home, front: front) }
        let state = metrics(pid), extras = ordinaryCohort(Set(members.map(\.number)), host: pid), last = desktop()
        let stable = first != nil && last != nil && NSDictionary(dictionary: first!).isEqual(to: last!)
        return ["status": "SAMPLE", "start": began, "end": ProcessInfo.processInfo.systemUptime,
                "desktop": stable ? first! : NSNull() as Any, "origin": hit, "metrics": state ?? NSNull() as Any,
                "members": observed.map { $0 ?? NSNull() as Any }, "onlyEnrolledOrdinaryVisible": extras?.isEmpty == true, "additionalOrdinarySurfaces": extras as Any? ?? NSNull(),
                "focusStable": front != nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == front]
    }
    let initial = sample()
    guard initial["onlyEnrolledOrdinaryVisible"] as? Bool == true, let rows = initial["members"] as? [Row], rows.count == 3,
          rows.allSatisfy({ $0["atHome"] as? Bool == true && $0["visible"] as? Bool == true &&
              $0["minimized"] as? Bool == false && $0["frameMatches"] as? Bool == true }),
          let admitted = initial["desktop"] as? Row, NSDictionary(dictionary: start).isEqual(to: admitted) else {
        emit(["status": "BLOCKED", "reason": "originalWindowsNotAllAtHome", "sample": initial]); return
    }
    emit(["status": "READY", "nonce": config.nonce.uuidString, "pid": pid, "birth": stamp, "cdhash": code,
          "home": home, "initial": initial, "preferences": preferences(args[5])])
    while let command = readLine() {
        if command == "preferences" { emit(preferences(args[5])) }
        else if command == "observe" { emit(sample()) }
        else { return }
    }
}
main()
