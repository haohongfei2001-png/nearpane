// Observe only an explicitly enrolled Host and one of its owned on-screen windows.
// All content comparisons happen in memory. Never output note/voice/pasteboard text.
import AppKit
import ApplicationServices
import Security
import Darwin

@_silgen_name("_AXUIElementGetWindow")
private func number(_ element: AXUIElement, _ number: UnsafeMutablePointer<CGWindowID>) -> AXError
private struct Refused: Error { let reason: String; init(_ reason: String) { self.reason = reason } }
private typealias Row = [String: Any]
private func need(_ test: Bool, _ reason: String) throws { if !test { throw Refused(reason) } }
private func stamp(_ pid: pid_t) -> UInt64 {
    var p = proc_bsdinfo()
    let n = Int32(MemoryLayout.size(ofValue: p))
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &p, n) == n, p.pbi_uid == getuid() else { return 0 }
    return p.pbi_start_tvsec * 1_000_000 + p.pbi_start_tvusec
}
@discardableResult private func verified(_ pid: pid_t, _ born: UInt64, _ path: String, _ hash: String, _ requirement: SecRequirement? = nil) throws -> Row {
    var b = [CChar](repeating: 0, count: 4096)
    var live: SecCode?, code: SecStaticCode?, info: CFDictionary?
    try need(stamp(pid) == born && born > 0 && proc_pidpath(pid, &b, UInt32(b.count)) > 0 &&
             String(cString: b) == path && SecCodeCopyGuestWithAttributes(nil,
             [kSecGuestAttributePid as String: pid] as CFDictionary, [], &live) == errSecSuccess, "hostIdentity")
    guard let live, SecCodeCheckValidity(live, [], requirement) == errSecSuccess,
          SecCodeCopyStaticCode(live, [], &code) == errSecSuccess, let code,
          SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
          let hashData = (info as? Row)?[kSecCodeInfoUnique as String] as? Data,
          hashData.map({ String(format: "%02x", $0) }).joined() == hash, stamp(pid) == born else { throw Refused("liveCode") }
    return ["hostExecutable":String(cString:b),"hostCDHash":hashData.map { String(format:"%02x",$0) }.joined(),
            "signingIdentifier":(info as? Row)?[kSecCodeInfoIdentifier as String] ?? NSNull(),
            "team":(info as? Row)?[kSecCodeInfoTeamIdentifier as String] ?? NSNull(),"hostPID":pid,"hostBirth":born]

}
private func value(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &result) == .success ? result : nil
}
private func children(_ el: AXUIElement) throws -> [AXUIElement] {
    var result: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &result)
    if status == .noValue || status == .attributeUnsupported { return [] }
    guard status == .success, let arr = result as? [AXUIElement] else { throw Refused("childrenUnavailable") }
    return arr
}
private func frame(_ e: AXUIElement) -> CGRect? {
    var p = CGPoint.zero, s = CGSize.zero
    guard let pos = value(e, kAXPositionAttribute), let size = value(e, kAXSizeAttribute),
          CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
          AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
    return CGRect(origin:p, size:s)
}
/// SwiftUI may export the file tiles through an AXOpaqueProviderGroup without
/// naming the tray container. Identify the real inner viewport from the tiles.
private func originalTrayViewport(_ cells: [AXUIElement], panel: AXUIElement, owner: pid_t) throws -> (AXUIElement, CGRect) {
    guard !cells.isEmpty, let panelFrame = frame(panel) else { throw Refused("trayFixtureCellsRequired") }
    var saved: AXUIElement?, clipped: CGRect?
    for cell in cells {
        var current = cell, scrolls = [(AXUIElement,CGRect)](), reachedPanel = false
        for _ in 0..<48 {
            var pid: pid_t = 0
            try need(AXUIElementGetPid(current,&pid) == .success && pid == owner,"foreignTrayAncestor")
            if CFEqual(current,panel) { reachedPanel = true; break }
            if value(current,kAXRoleAttribute) as? String == kAXScrollAreaRole {
                guard let rect = frame(current), !rect.isEmpty else { throw Refused("trayScrollFrameUnavailable") }
                scrolls.append((current,rect))
            }
            guard let parent = value(current,kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else {
                throw Refused("trayPanelAncestryIncomplete")
            }
            current = parent as! AXUIElement
        }
        guard reachedPanel, scrolls.count >= 2, let (inner,rect) = scrolls.first,
              !CFEqual(inner,scrolls.last!.0) else { throw Refused("innerTrayScrollViewUnconfirmed") }
        let visible = scrolls.dropFirst().reduce(rect.intersection(panelFrame)) { $0.intersection($1.1) }
        guard !visible.isEmpty, saved.map({ CFEqual($0,inner) }) != false, clipped.map({ $0 == visible }) != false else {
            throw Refused("trayViewportChangedOrAmbiguous")
        }
        saved = inner; clipped = visible
    }
    guard let saved, let clipped else { throw Refused("trayViewportMissing") }
    return (saved,clipped)
}

private func nodes(_ root: AXUIElement, _ pid: pid_t) throws -> [AXUIElement] {
    var queue = [root], seen = Set<AXUIElement>(), result: [AXUIElement] = []
    while let e = queue.popLast() {
        guard seen.insert(e).inserted else { continue }
        var owner: pid_t = 0
        try need(seen.count <= 2500 && AXUIElementGetPid(e, &owner) == .success && owner == pid, "foreignOrTruncatedTree")
        result.append(e); queue.append(contentsOf: try children(e))
    }
    return result
}
private func unique(_ a: [AXUIElement], _ id: String) throws -> AXUIElement {
    let matches = a.filter { value($0, kAXIdentifierAttribute) as? String == id }
    guard matches.count == 1 else { throw Refused("missingOrAmbiguousControl") }
    return matches[0]
}
private func panel(_ app: AXUIElement, _ pid: pid_t, _ id: UInt32) throws -> AXUIElement {
    let cg = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [Row]
    try need(cg?.contains { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
                            ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id } == true, "ownedVisibleWindowMissing")
    guard let all = value(app, kAXWindowsAttribute) as? [AXUIElement] else { throw Refused("windowListUnavailable") }
    let selected = all.filter { var n: CGWindowID = 0; return number($0, &n) == .success && n == id }
    guard selected.count == 1 else { throw Refused("ambiguousAXWindow") }
    return selected[0]
}
private func bounds(_ e: AXUIElement, in p: AXUIElement) throws -> CGRect {
    guard let r = frame(e), let f = frame(p), !r.isEmpty, f.contains(r) else { throw Refused("controlOutsidePanel") }
    return r
}
private func rect(_ r: CGRect) -> [Double] { [r.minX,r.minY,r.width,r.height] }
private func until<T>(_ read: () throws -> T?) throws -> T {
    let deadline = ProcessInfo.processInfo.systemUptime + 2
    repeat {
        if let value = try read() { return value }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.025))
    } while ProcessInfo.processInfo.systemUptime < deadline
    throw Refused("controlTransitionTimedOut")
}
// This action is on a retained scrollbar in the original signed Host. The
// independent observer must subsequently show newly visible real cards/files.
private func pressureScroll(_ a: [String]) throws -> Row {
    guard (a.count == 10 || a.count == 11), let pid = pid_t(a[1]), let born = UInt64(a[2]), let win = UInt32(a[5]),
          let nonce = UUID(uuidString:a[6]), let challenge = UUID(uuidString:a[7]), AXIsProcessTrusted(),
          a[3] == "/Applications/Nearpane.app/Contents/MacOS/NearpaneHost",
          a[8] == "horizontal" || a[8] == "vertical",
          a[9].hasPrefix("current-desktop-window:") || a[9].hasPrefix("tray-saved-file-") else { throw Refused("pressureContext") }
    let forward = a.count == 10 || a[10] == "forward"
    guard forward || (a[9].hasPrefix("tray-saved-file-") && a[10] == "backward") else { throw Refused("pressureDirection") }
    let dir = URL(fileURLWithPath:"/private/tmp/nearpane-r4-product." + nonce.uuidString.lowercased())
        .appendingPathComponent("host." + challenge.uuidString.lowercased())
    let grant = try JSONSerialization.jsonObject(with:Data(contentsOf:dir.appendingPathComponent("r4-cohort-request.json"))) as? Row
    let start = ProcessInfo.processInfo.systemUptime
    let app = AXUIElementCreateApplication(pid)
    var rule: SecRequirement?
    let text = #"anchor apple generic and identifier "com.holdsnow.nearpane.alpha" and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
    guard SecRequirementCreateWithString(text as CFString,[],&rule) == errSecSuccess, let rule else { throw Refused("pressureHostRule") }
    let validate = {
        try verified(pid,born,a[3],a[4],rule)
        try need(grant?["hostPID"] as? pid_t == pid && grant?["hostBirth"] as? UInt64 == born &&
                 grant?["hostCDHash"] as? String == a[4] &&
                 (grant?["nonce"] as? String).flatMap(UUID.init(uuidString:)) == nonce &&
                 (grant?["challenge"] as? String).flatMap(UUID.init(uuidString:)) == challenge, "pressureGrantIdentity")
    }
    try validate()
    let p = try panel(app,pid,win), entries = try nodes(p,pid)
    let tiles = entries.filter { (value($0,kAXIdentifierAttribute) as? String)?.lowercased() == a[9].lowercased() }
    try need(tiles.count == 1,"pressureAnchorMissingOrAmbiguous")
    let (inner,clip) = try originalTrayViewport(tiles,panel:p,owner:pid)
    guard let position = frame(tiles[0]), clip.contains(position) else { throw Refused("pressureAnchorClipped") }
    let axis = a[8] == "horizontal" ? kAXHorizontalScrollBarAttribute : kAXVerticalScrollBarAttribute
    var rawBar: CFTypeRef?
    let barStatus = AXUIElementCopyAttributeValue(inner,axis as CFString,&rawBar)
    if barStatus == .attributeUnsupported || barStatus == .noValue { throw Refused("innerScrollbarAbsent") }
    guard barStatus == .success, let ref = rawBar, CFGetTypeID(ref) == AXUIElementGetTypeID() else { throw Refused("innerScrollbarUnreadable") }
    let bar = ref as! AXUIElement
    var owner: pid_t = 0
    guard AXUIElementGetPid(bar,&owner) == .success, owner == pid,
          value(bar,kAXRoleAttribute) as? String == kAXScrollBarRole,
          let parent = value(bar,kAXParentAttribute), CFEqual(parent,inner),
          let before = value(bar,kAXValueAttribute) as? Double,
          let low = value(bar,kAXMinValueAttribute) as? Double, let high = value(bar,kAXMaxValueAttribute) as? Double,
          before.isFinite, low.isFinite, high.isFinite, low <= before, before <= high else { throw Refused("innerScrollRange") }
    guard forward ? before < high : low < before else { throw Refused("innerScrollAtBoundary") }
    try validate()
    guard CFEqual(try panel(app,pid,win),p), CFEqual(value(inner,axis),bar) else { throw Refused("pressureScrollChanged") }
    var names: CFArray?, settable = DarwinBoolean(false)
    let method: String, result: AXError
    let step = forward ? kAXIncrementAction : kAXDecrementAction
    if AXUIElementCopyActionNames(bar,&names) == .success, (names as? [String])?.contains(step) == true {
        method=step; result=AXUIElementPerformAction(bar,step as CFString)
    } else if AXUIElementIsAttributeSettable(bar,kAXValueAttribute as CFString,&settable) == .success, settable.boolValue {
        method="AXValue"; result=AXUIElementSetAttributeValue(bar,kAXValueAttribute as CFString,
                                                               NSNumber(value:forward ? min(high,before+(high-low)/8) : max(low,before-(high-low)/8)))
    } else { throw Refused("scrollActionUnavailable") }
    guard result == .success else { throw Refused("innerScrollDeclined") }
    let after: Double = try until {
        guard let pos = value(bar,kAXValueAttribute) as? Double, pos.isFinite, low <= pos, pos <= high, forward ? before < pos : pos < before else { return nil }
        return pos
    }
    try validate()
    guard CFEqual(try panel(app,pid,win),p) else { throw Refused("pressurePanelChanged") }
    return ["schema":1,"event":"signedSidebarScroll","nonce":nonce.uuidString,"challenge":challenge.uuidString,
            "hostPID":pid,"hostBirth":born,"hostCDHash":a[4],"window":win,"anchor":a[9],"axis":a[8],"action":method,
            "before":before,"after":after,"minimum":low,"maximum":high,"direction":forward ? "forward":"backward",
            "anchorFrame":rect(position),"viewport":rect(clip),"start":start,"end":ProcessInfo.processInfo.systemUptime]
}

// The normal public management window can be inspected before dispatch qualification.
// This path only reads the original installed app; it never opens a window or changes a module.
private func ordinaryManagement(_ arguments: [String]) throws -> Row {
    guard arguments.count == 3, let nonce = UUID(uuidString: arguments[1]), AXIsProcessTrusted() else {
        throw Refused("ordinaryManagementEnrollmentOrAX")
    }
    let code = arguments[2], path = "/Applications/Nearpane.app/Contents/MacOS/NearpaneHost"
    let identifier = "com.holdsnow.nearpane.alpha"
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { $0.executableURL?.path == path }
    guard apps.count == 1, let process = apps.first, !process.isTerminated else { throw Refused("oneRunningCanonicalHostRequired") }
    let pid = process.processIdentifier, born = stamp(pid), app = AXUIElementCreateApplication(pid)
    var rule: SecRequirement?
    let text = #"anchor apple generic and identifier "com.holdsnow.nearpane.alpha" and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
    guard SecRequirementCreateWithString(text as CFString,[],&rule) == errSecSuccess, let rule else { throw Refused("ordinaryManagementSigningRule") }
    func normalLaunch() throws -> Row {
        try verified(pid,born,path,code,rule)
        let ps = Process(), output = Pipe()
        ps.executableURL = URL(fileURLWithPath:"/bin/ps")
        ps.arguments = ["-ww","-p",String(pid),"-o","command="]
        ps.standardOutput = output
        try ps.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        try need(ps.terminationStatus == 0 && String(data:data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines) == path,
                 "ordinaryLaunchWithoutMeasurementArgumentsRequired")
        var identity = try verified(pid,born,path,code,rule)
        identity["command"] = String(data:data,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines)
        identity["uptime"] = ProcessInfo.processInfo.systemUptime
        return identity
    }
    _ = NSApplication.shared.setActivationPolicy(.prohibited)
    let openingIdentity = try normalLaunch()
    func opened() throws -> (AXUIElement,AXUIElement,CGWindowID)? {
        guard let list = value(app,kAXWindowsAttribute) as? [AXUIElement] else { throw Refused("ordinaryManagementWindowsUnavailable") }
        let matches = list.filter { value($0,kAXIdentifierAttribute) as? String == "nearpane-main-window" }
        if matches.isEmpty { return nil }
        try need(matches.count == 1,"ambiguousManagementWindow")
        let p = matches[0]
        var win: CGWindowID = 0
        guard number(p,&win) == .success, win > 0, value(p,kAXRoleAttribute) as? String == kAXWindowRole,
              value(p,kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              value(p,kAXTitleAttribute) as? String == "Nearpane" else { throw Refused("publicManagementWindowRequired") }
        let pages = try nodes(p,pid).filter { value($0,kAXIdentifierAttribute) as? String == "module-management" }
        if pages.isEmpty { return nil }
        try need(pages.count == 1,"ambiguousManagementPage")
        return (p,pages[0],win)
    }
    var binding = try opened()
    let openDeadline = ProcessInfo.processInfo.systemUptime+25
    while binding == nil && ProcessInfo.processInfo.systemUptime < openDeadline {
        RunLoop.current.run(until:Date(timeIntervalSinceNow:0.25))
        try verified(pid,born,path,code,rule)
        binding = try opened()
    }
    guard let (original,root,win) = binding else { throw Refused("publicManagementPageNotOpened") }
    let prefixes = ["module-enabled-","module-download-","module-delete-"]
    let expected = Set(["com.holdsnow.nearpane.lyrictile","com.holdsnow.nearpane.riftlet","com.holdsnow.nearpane.desktop"])
    var seen = Set<String>(), count = 0
    let deadline = ProcessInfo.processInfo.systemUptime+65
    while ProcessInfo.processInfo.systemUptime < deadline {
        try verified(pid,born,path,code,rule)
        let start = ProcessInfo.processInfo.systemUptime
        let p = try panel(app,pid,win)
        try need(CFEqual(p, original) && CFEqual(try unique(try nodes(p,pid),"module-management"),root), "originalManagementPageChanged")
        let members = try nodes(root,pid)
        guard let screenFrame = frame(p),
              let cg = CGWindowListCopyWindowInfo(.optionOnScreenOnly,0) as? [Row], cg.count <= 4096 else { throw Refused("managementSurfaceUnavailable") }
        guard cg.allSatisfy({ row in
            guard let raw = row[kCGWindowBounds as String] as? NSDictionary else { return false }
            return CGRect(dictionaryRepresentation:raw) != nil
        }) else { throw Refused("incompleteManagementStack") }
        var controls = [Row](), candidates = [Row]()
        let system = AXUIElementCreateSystemWide()
        _ = AXUIElementSetMessagingTimeout(system,1)
        var counts = ["matchedID": 0, "insideWindow": 0, "topWindow": 0, "hitRead": 0, "ancestryMatch": 0]
        for item in members {
            guard let id = value(item,kAXIdentifierAttribute) as? String, let prefix = prefixes.first(where:id.hasPrefix) else { continue }
            let module = String(id.dropFirst(prefix.count))
            try need(expected.contains(module),"unexpectedManagedModule")
            counts["matchedID", default: 0] += 1
            guard let box = frame(item), !box.isEmpty, screenFrame.contains(box) else { continue }
            counts["insideWindow", default: 0] += 1
            let point = CGPoint(x:box.midX,y:box.midY)
            let top = cg.first { row in
                guard (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
                      let raw = row[kCGWindowBounds as String] as? NSDictionary, let box = CGRect(dictionaryRepresentation:raw) else { return false }
                return box.contains(point)
            }
            let topPID = (top?[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let topNumber = (top?[kCGWindowNumber as String] as? NSNumber)?.uint32Value
            let exactWindow = topPID == pid && topNumber == win
            var detail: Row = ["module":module,"identifier":id,"frame":rect(box),"originalTopWindow":exactWindow]
            if let topPID {
                detail["topPID"] = topPID
                detail["topBundle"] = NSRunningApplication(processIdentifier:topPID)?.bundleIdentifier
            }
            detail["topNumber"] = topNumber
            detail["topLayer"] = top?[kCGWindowLayer as String]
            detail["topAlpha"] = top?[kCGWindowAlpha as String]
            if exactWindow { counts["topWindow", default: 0] += 1 }
            var hit: AXUIElement?, matched = false
            let result = AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit)
            detail["hitError"] = result.rawValue
            if result == .success, var target = hit {
                var hitPID: pid_t = 0
                if AXUIElementGetPid(target,&hitPID) == .success {
                    detail["hitPID"] = hitPID
                    detail["hitBundle"] = NSRunningApplication(processIdentifier:hitPID)?.bundleIdentifier
                }
                if exactWindow { counts["hitRead", default: 0] += 1 }
                for _ in 0..<24 {
                    var owner: pid_t = 0
                    guard AXUIElementGetPid(target,&owner) == .success, owner==pid else { break }
                    if CFEqual(target,item) { matched = true; break }
                    guard let raw = value(target,kAXParentAttribute), CFGetTypeID(raw)==AXUIElementGetTypeID() else { break }
                    target = raw as! AXUIElement
                }
            }
            detail["originalControlHit"] = matched
            candidates.append(detail)
            guard exactWindow, matched, let role = value(item,kAXRoleAttribute) as? String else { continue }
            counts["ancestryMatch", default: 0] += 1
            controls.append(["identifier":id,"module":module,"role":role,"frame":rect(box),"topWindow":win,"exactAXHit":true])
            seen.insert(module)
        }
        try verified(pid,born,path,code,rule)
        try need(CFEqual(try panel(app,pid,win),original), "managementPanelLeftScreen")
        let sample: Row = ["schema":1,"event":"ordinaryManagementRead","nonce":nonce.uuidString,"hostPID":pid,"hostBirth":born,
            "hostCDHash":code,"hostExecutable":path,"window":win,"windowIdentifier":"nearpane-main-window",
            "windowRole":kAXStandardWindowSubrole,"management":"module-management","originalAX":true,"windowFrame":rect(screenFrame),
            "start":start,"end":ProcessInfo.processInfo.systemUptime,"controls":controls,"controlCounts":counts,"visibleCandidates":candidates,
            "frontPID":NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0]
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:sample,options:.sortedKeys)+Data([10]))
        count += 1
        if count >= 2 && seen==expected {
            let closingIdentity = try normalLaunch()
            return ["schema":1,"event":"ordinaryManagementFinished","openingIdentity":openingIdentity,"closingIdentity":closingIdentity,"nonce":nonce.uuidString,"hostPID":pid,"hostBirth":born,
                    "hostCDHash":code,"hostExecutable":path,"window":win,"readCount":count,"ordinaryLaunch":true,"windowWrites":0]
        }
        RunLoop.current.run(until:Date(timeIntervalSinceNow:0.25))
    }
    throw Refused("allThreeVisibleManagedModulesNotObserved")
}

private func run() throws -> Row {
    let a = Array(CommandLine.arguments.dropFirst())
    if a.first == "ordinary-management" { return try ordinaryManagement(a) }
    if a.first == "pressure-scroll" { return try pressureScroll(a) }
    guard a.count == 9, let pid = pid_t(a[1]), let born = UInt64(a[2]), let window = UInt32(a[5]),
          let nonce = UUID(uuidString:a[6]), let workerPID = pid_t(a[7]), let workerBirth = UInt64(a[8]),
          pid != workerPID, pid > 1, workerPID > 1, workerBirth > 0, AXIsProcessTrusted() else { throw Refused("enrollmentOrAX") }
    let action = a[0], app = AXUIElementCreateApplication(pid), start = ProcessInfo.processInfo.systemUptime
    let validate = { try verified(pid,born,a[3],a[4]); try need(stamp(workerPID) == workerBirth,"originalWorkerGone") }
    try validate()
    let p = try panel(app,pid,window), entries = try nodes(p,pid)
    var out: Row = ["schema":1,"case":action,"nonce":nonce.uuidString,"hostPID":pid,"hostBirth":born,
                    "hostCDHash":a[4],"hostExecutable":a[3],"workerPID":workerPID,"workerBirth":workerBirth,
                    "window":window,"start":start]
    switch action {
    case "workspace-copy":
        let toggle = try unique(entries,"voice-capture-toggle"), copy = try unique(entries,"voice-copy")
        _ = try bounds(toggle,in:p); _ = try bounds(copy,in:p)
        try need(value(toggle,kAXValueAttribute) as? String == "暂停" && value(copy,kAXEnabledAttribute) as? Bool == true, "voiceNotPausedOrCopyDisabled")
        let lines = entries.filter { (value($0,kAXIdentifierAttribute) as? String)?.hasPrefix("voice-transcript-") == true }
        guard lines.count == 1, let id = value(lines[0],kAXIdentifierAttribute) as? String,
              let uuid = UUID(uuidString:String(id.dropFirst("voice-transcript-".count))),
              value(lines[0],kAXRoleAttribute) as? String == kAXTextAreaRole,
              let text = value(lines[0],kAXValueAttribute) as? String, !text.isEmpty else { throw Refused("needSingleControlledVoiceLine") }
        guard let textFrame = frame(lines[0]), let panelFrame = frame(p), textFrame.intersects(panelFrame) else { throw Refused("voiceLineNotVisible") }
        let pasteboard = NSPasteboard.general, old = pasteboard.changeCount
        try validate()
        let pressed = ProcessInfo.processInfo.systemUptime
        try need(AXUIElementPerformAction(copy,kAXPressAction as CFString) == .success, "voiceCopyPressRefused")
        let new: Int = try until { pasteboard.changeCount > old ? pasteboard.changeCount : nil }
        try need(pasteboard.changeCount == new && pasteboard.string(forType:.string) == text && pasteboard.changeCount == new &&
                 value(lines[0],kAXValueAttribute) as? String == text && value(toggle,kAXValueAttribute) as? String == "暂停", "changedVoiceOrIncorrectBoard")
        out.merge(["captureState":"paused","line":uuid.uuidString,"lineFrame":rect(textFrame),"panelFrame":rect(panelFrame),
                   "copyControl":"voice-copy","press":pressed,"axError":0,"clipboardBefore":old,"clipboardAfter":new,
                   "newStringEqualsOriginalSingleAXLine":true]) { _,n in n }
    case "workspace-note":
        let editor = try unique(entries,"quick-notes-editor")
        let box = try bounds(editor,in:p)
        try need(value(editor,kAXRoleAttribute) as? String == kAXTextAreaRole, "notSidebarNoteEditor")
        let shown = ProcessInfo.processInfo.systemUptime
        try validate()
        try need(AXUIElementPerformAction(editor,kAXShowMenuAction as CFString) == .success, "noteContextMenuRefused")
        let item: AXUIElement = try until {
            // A presented context menu may be attached to its application or editor.
            var roots = [editor]
            if let appChildren = try? children(app) { roots += appChildren.filter { value($0,kAXRoleAttribute) as? String == kAXMenuRole } }
            let items = try roots.flatMap { try nodes($0,pid) }
            let exact = Set(items.filter { value($0,kAXRoleAttribute) as? String == kAXMenuItemRole &&
                value($0,kAXTitleAttribute) as? String == "结束当前记录" &&
                value($0,kAXEnabledAttribute) as? Bool == true })
            return exact.count == 1 ? exact.first : nil
        }
        try validate()
        let press = ProcessInfo.processInfo.systemUptime
        try need(AXUIElementPerformAction(item,kAXPressAction as CFString) == .success, "noteEndRefused")
        let _: AXUIElement = try until {
            let live = try nodes(try panel(app,pid,window),pid)
            guard !live.contains(where: { value($0,kAXIdentifierAttribute) as? String == "quick-notes-editor" }) else { return nil }
            return try? unique(live,"quick-notes-start")
        }
        out.merge(["editor":"quick-notes-editor","editorFrame":rect(box),"showMenu":shown,"press":press,"action":"结束当前记录",
                   "axError":0,"returnedControl":"quick-notes-start"]) { _,n in n }
    case "release-preset":
        _ = try unique(entries,"module-management")
        let prefixes = ["module-enabled-","module-download-","module-delete-"]
        let ids = entries.compactMap { e -> String? in
            guard let id = value(e,kAXIdentifierAttribute) as? String, let prefix = prefixes.first(where:id.hasPrefix) else { return nil }
            return String(id.dropFirst(prefix.count))
        }
        out["managedModuleIDs"] = Array(Set(ids)).sorted()
        out["managementControl"] = "module-management"
    case "release-files":
        let cells = entries.filter { (value($0,kAXIdentifierAttribute) as? String)?.hasPrefix("tray-saved-file-") == true }
        let named = entries.filter { value($0,kAXIdentifierAttribute) as? String == "tray-content" }
        let tray: AXUIElement, box: CGRect
        if named.count == 1 {
            tray = named[0]; box = try bounds(tray,in:p)
        } else {
            try need(named.isEmpty,"duplicateTrayContainer")
            (tray,box) = try originalTrayViewport(cells,panel:p,owner:pid)
        }
        let clip = try nodes(tray,pid)
        try need(!cells.isEmpty && cells.allSatisfy { cell in clip.contains { CFEqual(cell,$0) } }, "fileOutsideOriginalTray")
        var files = [Row](), screenshots = 0, voice = 0, notes = 0
        for e in entries {
            let id = value(e,kAXIdentifierAttribute) as? String ?? ""
            if id.hasPrefix("voice-") { voice += 1 }
            if id.hasPrefix("quick-notes-") { notes += 1 }
        }
        for e in clip {
            let id = value(e,kAXIdentifierAttribute) as? String ?? ""
            if id.hasPrefix("tray-saved-screenshot-") { screenshots += 1 }
            if id.hasPrefix("tray-saved-file-"), let uuid = UUID(uuidString:String(id.dropFirst("tray-saved-file-".count))), let r = frame(e), !r.isEmpty {
                files.append(["id":uuid.uuidString,"frame":rect(r),"fullyVisible":box.contains(r)])
            }
        }
        out.merge(["trayFrame":rect(box),"fileCells":files,"screenshotCells":screenshots,"voiceControls":voice,"noteControls":notes]) { _,n in n }
    default: throw Refused("unknownCase")
    }
    try validate()
    _ = try panel(app,pid,window)
    out["end"] = ProcessInfo.processInfo.systemUptime
    return out
}
@main private enum Main {
    static func main() {
        do {
            let result = try run()
            FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:result, options:.sortedKeys))
        } catch {
            FileHandle.standardError.write(Data(((error as? Refused)?.reason ?? "observationUnavailable").utf8))
            exit(2)
        }
    }
}
