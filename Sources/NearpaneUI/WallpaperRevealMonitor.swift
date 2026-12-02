import AppKit

/// Observes the native wallpaper gesture. It never consumes an event, sets an OS preference
/// or identifies the user's documents. Only ordinary window numbers, owner PIDs and points
/// inside the current display are retained for the duration of the system animation.
@MainActor final class WallpaperRevealMonitor {
    struct Witness: Equatable {
        let number: Int, pid: pid_t, point: CGPoint
    }
    private var monitor: Any?
    // Scoped to a marked fixture click while the acceptance Host is observing.
    // The normal product never arms a marker or retains unmarked input.
    private var testClickMarker: Int64?
    private(set) var testClickReceipt: [String: Any]?
    func armTestClick(_ marker: Int64?) { testClickReceipt = nil; testClickMarker = marker }

    private var witnesses = [Witness]()
    private var started: ContinuousClock.Instant?
    private var consecutive = 0
    private var held = false
    private let changed: (Bool) -> Void

    init(changed: @escaping (Bool) -> Void) {
        self.changed = changed
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self, let cg = event.cgEvent else { return }
            let marker = cg.getIntegerValueField(.eventSourceUserData)
            let measured = testClickMarker == marker
            let plain = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            let number = cg.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
            let underPointer = cg.getIntegerValueField(.mouseEventWindowUnderMousePointer)
            var finderEvidence: [String: Any]?
            let result = event.clickCount == 1 && plain
                ? clicked(number: number, underPointer: underPointer, point: cg.location,
                          recordFinder: measured ? { finderEvidence = $0 } : nil) : "clickStateRejected"
            if measured {
                let current = NSWindow.windowNumber(at: Self.appKit(cg.location), belowWindowWithWindowNumber: 0)
                testClickReceipt = ["marker": marker, "senderPID": cg.getIntegerValueField(.eventSourceUnixProcessID),
                    "uptime": ProcessInfo.processInfo.systemUptime, "result": result, "singleClick": event.clickCount == 1,
                    "plainClick": plain, "eventReportedWindow": number > 0, "reportedMatchesObservedWindow": current > 0 && current == number,
                    "eventWindowsAgree": number > 0 && number == underPointer,
                    "observedBlankAtEventPoint": Self.isBlankDesktop(at: cg.location, windowNumber: current), "heldAfterEvent": held]
                if let finderEvidence { testClickReceipt?["originalFinderHit"] = finderEvidence }
            }
        }
    }

    private static func appKit(_ cg: CGPoint) -> CGPoint {
        CGPoint(x: cg.x, y: CGDisplayBounds(CGMainDisplayID()).maxY - cg.y)
    }
    private static func row(_ number: Int) -> [String: Any]? {
        guard number > 0, let n = UInt32(exactly: number),
              let rows = CGWindowListCopyWindowInfo(.optionIncludingWindow, n) as? [[String: Any]], rows.count == 1,
              let row = rows.first, row[kCGWindowNumber as String] as? Int == number else { return nil }
        return row
    }
    private static func eligible(_ row: [String: Any]) -> Bool {
        guard row[kCGWindowLayer as String] as? Int == 0, row[kCGWindowIsOnscreen as String] as? Bool == true,
              let pid = row[kCGWindowOwnerPID as String] as? Int32, pid != getpid(),
              let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { return false }
        return true
    }
    static func isBlankDesktop(at point: CGPoint, windowNumber: Int) -> Bool {
        guard let row = row(windowNumber) else { return false }
        return isBlankDesktop(at: point, row: row)
    }

    private static func isBlankDesktop(at point: CGPoint, row: [String: Any], eventWindow: Int64? = nil,
                                       recordFinder: (([String: Any]) -> Void)? = nil) -> Bool {
        guard let layer = row[kCGWindowLayer as String] as? Int,
              layer <= CGWindowLevelForKey(.desktopIconWindow),
              let pid = row[kCGWindowOwnerPID as String] as? pid_t, let app = NSRunningApplication(processIdentifier: pid),
              let bundle = app.bundleIdentifier,
              desktopOwners.contains(bundle), AXIsProcessTrusted() else { return false }
        var hit: AXUIElement?, hitPID: pid_t = 0, role: CFTypeRef?
        let result = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        guard result == .success, let hit else {
            // The original mouse-down can precede WindowManager's reveal overlay.
            // A system-wide miss has no authority. Ask the original Finder process
            // at the same point only when both event destinations named its desktop.
            if result == .noValue, hit == nil, let eventWindow, let number = row[kCGWindowNumber as String] as? Int,
               eventWindow == number, bundle == "com.apple.finder",
               app.bundleURL?.standardizedFileURL.path == "/System/Library/CoreServices/Finder.app",
               layer == CGWindowLevelForKey(.desktopIconWindow), row[kCGWindowIsOnscreen as String] as? Bool == true,
               let started = app.launchDate, let raw = row[kCGWindowBounds as String] as? NSDictionary,
               let bounds = CGRect(dictionaryRepresentation: raw), let display = displayBounds(at: point),
               coversDesktop(bounds, display: display, at: point) {
                return finderBackground(at: point, display: display, app: app, birth: started, record: recordFinder)
            }
            // With files concealed WindowManager owns a desktop-level click surface which
            // exposes no AX item. Confirm this physical hit again in WindowServer.
            guard bundle == "com.apple.WindowManager",
                  app.bundleURL?.standardizedFileURL.path == "/System/Library/CoreServices/WindowManager.app",
                  layer == CGWindowLevelForKey(.desktopIconWindow), row[kCGWindowIsOnscreen as String] as? Bool == true,
                  let n = row[kCGWindowNumber as String] as? Int, NSWindow.windowNumber(at: appKit(point), belowWindowWithWindowNumber: 0) == n,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: raw),
                  let screen = displayBounds(at: point) else { return false }
            return coversDesktop(bounds, display: screen, at: point)
        }
        guard AXUIElementGetPid(hit, &hitPID) == .success, let hitOwner = NSRunningApplication(processIdentifier: hitPID)?.bundleIdentifier,
              AXUIElementCopyAttributeValue(hit, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String else { return false }
        var fullDesktopGroup = false
        if hitOwner == "com.apple.finder", role == kAXGroupRole, let frame = elementFrame(hit), let screen = displayBounds(at: point) {
            fullDesktopGroup = coversDesktop(frame, display: screen, at: point)
        }
        return isDesktopBackground(windowOwner: bundle, hitOwner: hitOwner, role: role, fullDesktopGroup: fullDesktopGroup)
    }

    static func finderEventWindow(receiver: Int64, underPointer: Int64) -> Int64? {
        receiver > 0 && receiver == underPointer && UInt32(exactly: receiver) != nil ? receiver : nil
    }

    private static func finderBackground(at point: CGPoint, display: CGRect, app: NSRunningApplication,
                                         birth: Date, record: (([String: Any]) -> Void)?) -> Bool {
        let pid = app.processIdentifier
        let finder = AXUIElementCreateApplication(pid)
        guard AXUIElementSetMessagingTimeout(finder, 0.1) == .success else { return false }
        var hit: AXUIElement?, hitPID: pid_t = 0, role: CFTypeRef?
        let status = AXUIElementCopyElementAtPosition(finder, Float(point.x), Float(point.y), &hit)
        let confirmed: Bool
        if status == .success, let hit, AXUIElementGetPid(hit, &hitPID) == .success, hitPID == pid,
           AXUIElementSetMessagingTimeout(hit, 0.1) == .success,
           AXUIElementCopyAttributeValue(hit, kAXRoleAttribute as CFString, &role) == .success,
           (role as? String) == kAXGroupRole, let frame = elementFrame(hit) {
            // An ordinary Finder window can contain a large AXGroup too. Rule
            // out any such window at this point using the independent CG list.
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                  kCGNullWindowID) as? [[String: Any]]
            confirmed = coversDesktop(frame, display: display, at: point) && finderDocumentsClear(rows, pid: pid, point: point) &&
                !app.isTerminated && NSRunningApplication(processIdentifier: pid)?.launchDate == birth
        } else {
            confirmed = false
        }
        record?(["systemHitError": AXError.noValue.rawValue, "finderHitError": status.rawValue,
                 "sameOwner": hitPID == pid, "finderGroup": (role as? String) == kAXGroupRole,
                 "confirmedFullDesktopGroup": confirmed])
        return confirmed
    }

    static func finderDocumentsClear(_ rows: [[String: Any]]?, pid: pid_t, point: CGPoint) -> Bool {
        guard let rows, !rows.isEmpty else { return false }
        return rows.allSatisfy { row in
            guard let owner = row[kCGWindowOwnerPID as String] as? pid_t else { return false }
            if owner != pid { return true }
            guard let layer = row[kCGWindowLayer as String] as? Int else { return false }
            if layer != 0 { return true }
            guard let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw), !bounds.isNull else { return false }
            return !bounds.contains(point)
        }
    }

    private static func displayBounds(at point: CGPoint) -> CGRect? {
        var id: CGDirectDisplayID = 0, count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &id, &count) == .success, count == 1 else { return nil }
        return CGDisplayBounds(id)
    }
    private static let desktopOwners: Set<String> = ["com.apple.finder", "com.apple.dock", "com.apple.wallpaper.agent", "com.apple.WindowManager"]
    static func coversDesktop(_ frame: CGRect, display: CGRect, at point: CGPoint) -> Bool {
        // Finder may exclude the menu bar and Dock, or span several physical displays.
        !display.isEmpty && display.contains(point) && frame.contains(point)
            && frame.contains(display.insetBy(dx: display.width * 0.12, dy: display.height * 0.12))
    }
    static func elementFrame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
    static func isDesktopBackground(windowOwner: String, hitOwner: String, role: String, fullDesktopGroup: Bool = false) -> Bool {
        guard desktopOwners.contains(windowOwner), desktopOwners.contains(hitOwner) else { return false }
        // Desktop items and the Finder background share one CG window. An item, widget or Dock
        // control must never become a background click on the strength of that window number.
        if hitOwner == "com.apple.finder" {
            return [kAXScrollAreaRole, kAXListRole, kAXWindowRole, kAXApplicationRole].contains(role)
                || (role == kAXGroupRole && fullDesktopGroup)
        }
        return [kAXWindowRole, kAXApplicationRole].contains(role)
    }

    private func clicked(number: Int64, underPointer: Int64, point: CGPoint,
                         recordFinder: (([String: Any]) -> Void)?) -> String {
        let actual = number > 0 ? Int(number) : NSWindow.windowNumber(at: Self.appKit(point), belowWindowWithWindowNumber: 0)
        guard let row = Self.row(actual) else { return "windowUnavailable" }
        if Self.isBlankDesktop(at: point, row: row, eventWindow: Self.finderEventWindow(receiver: number, underPointer: underPointer),
                               recordFinder: recordFinder) {
            if !held {
                witnesses = visibleWitnesses()
                held = true; changed(true)
            }
            started = .now; consecutive = 0
            return "verifiedBlankDesktop"
        } else if held, Self.eligible(row), let pid = row[kCGWindowOwnerPID as String] as? Int32 {
            // A newly opened foreground window may replace every witness on the old desktop.
            witnesses = [.init(number: actual, pid: pid, point: point)]
            consecutive = 0
        }
        return "unverifiedDesktop"
    }

    private func visibleWitnesses() -> [Witness] {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], 0) as? [[String: Any]] else { return [] }
        var result = [Witness]()
        for row in rows where Self.eligible(row) {
            guard let n = row[kCGWindowNumber as String] as? Int, let p = row[kCGWindowOwnerPID as String] as? Int32,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width > 4, rect.height > 4 else { continue }
            let point = CGPoint(x: rect.midX, y: rect.midY)
            if NSWindow.windowNumber(at: Self.appKit(point), belowWindowWithWindowNumber: 0) == n {
                result.append(.init(number: n, pid: p, point: point))
                if result.count == 4 { break }
            }
        }
        return result
    }

    private func visiblyOrdinary(_ w: Witness) -> Bool {
        guard let row = Self.row(w.number), Self.eligible(row), row[kCGWindowOwnerPID as String] as? pid_t == w.pid,
              NSWindow.windowNumber(at: Self.appKit(w.point), belowWindowWithWindowNumber: 0) == w.number else { return false }
        var hit: AXUIElement?, pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(w.point.x), Float(w.point.y), &hit) == .success,
              let hit, AXUIElementGetPid(hit, &pid) == .success else { return false }
        return pid == w.pid
    }

    func poll() {
        guard held, let started, ContinuousClock.now - started >= .milliseconds(700), AXIsProcessTrusted() else { return }
        if witnesses.isEmpty { witnesses = visibleWitnesses() }
        consecutive = !witnesses.isEmpty && witnesses.allSatisfy(visiblyOrdinary) ? consecutive + 1 : 0
        if consecutive >= 2 { reset() }
    }
    func reset() {
        witnesses.removeAll(); consecutive = 0; started = nil
        if held { held = false; changed(false) }
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        reset()
    }
}
