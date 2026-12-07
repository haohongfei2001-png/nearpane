import AppKit
import ApplicationServices
import Foundation

// Run as its own GUI client on an ephemeral macOS runner. Nearpane remains an
// unmodified external process. Only the helper's own ordinary window is a Space witness.
typealias Row = [String: Any]
let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
let argv = CommandLine.arguments
guard argv.count == 3, env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted" else {
    exit(2)
}
let target = URL(fileURLWithPath: argv[1]).standardizedFileURL.resolvingSymlinksInPath()
let out = URL(fileURLWithPath: argv[2], isDirectory: true)
try fm.createDirectory(at: out, withIntermediateDirectories: true)
let source = "a1b712f2e72da91b042ff990adf2519bc446fd4c"
guard let bundle = Bundle(url: target), let executable = bundle.executableURL,
      bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "128",
      bundle.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == "0.0.8",
      bundle.object(forInfoDictionaryKey: "NearpaneSourceRevision") as? String == source else { exit(2) }
let start = ProcessInfo.processInfo.systemUptime
func elapsed() -> Double { ProcessInfo.processInfo.systemUptime - start }
func waitFor(_ sec: Double, _ condition: () -> Bool) -> Bool {
    let end = elapsed() + sec
    repeat {
        if condition() { return true }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12))
    } while elapsed() < end
    return condition()
}
func nap(_ sec: Double) { _ = waitFor(sec) { false } }
func write(_ value: Any, _ name: String) {
    if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted]) {
        try? bytes.write(to: out.appendingPathComponent(name), options: .atomic)
    }
}
let eventsURL = out.appendingPathComponent("events.jsonl")
guard !fm.fileExists(atPath: eventsURL.path) else { exit(2) }
fm.createFile(atPath: eventsURL.path, contents: Data())
let log = try FileHandle(forWritingTo: eventsURL)
func record(_ name: String, _ fields: Row = [:]) {
    var r = fields; r["event"] = name; r["elapsedSeconds"] = elapsed()
    if let d = try? JSONSerialization.data(withJSONObject: r, options: [.sortedKeys]) {
        try? log.write(contentsOf: d + Data([10])); try? log.synchronize()
    }
}
func systemCall(_ path: String, _ args: [String]) -> Int32 {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    do { try p.run(); p.waitUntilExit(); return p.terminationStatus } catch { return -1 }
}
func snap(_ name: String) {
    guard CGPreflightScreenCaptureAccess() else { record("noScreenshotPermission", ["name": name]); return }
    record("screenshot", ["file": name + ".png", "exit": systemCall("/usr/sbin/screencapture", ["-x", out.appendingPathComponent(name+".png").path])])
}
func list(_ visibleOnly: Bool) -> [Row] {
    var options: CGWindowListOption = .excludeDesktopElements
    if visibleOnly { options.insert(.optionOnScreenOnly) }
    return CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [Row] ?? []
}
func cgID(_ row: Row) -> Int { (row[kCGWindowNumber as String] as? NSNumber)?.intValue ?? -1 }
func cgRect(_ row: Row) -> CGRect? {
    guard let bounds = row[kCGWindowBounds as String] as? NSDictionary else { return nil }
    return CGRect(dictionaryRepresentation: bounds as CFDictionary)
}
func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success else { return nil }
    return v
}
func axRect(_ e: AXUIElement) -> CGRect? {
    guard let rawP = value(e,kAXPositionAttribute), let rawS = value(e,kAXSizeAttribute),
          CFGetTypeID(rawP) == AXValueGetTypeID(), CFGetTypeID(rawS) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero, s = CGSize.zero
    guard AXValueGetValue(rawP as! AXValue,.cgPoint,&p), AXValueGetValue(rawS as! AXValue,.cgSize,&s) else { return nil }
    return CGRect(origin:p,size:s)
}
func walk(_ initial: [AXUIElement], budget: Int = 900, match: (String, AXUIElement) -> Bool) -> [AXUIElement] {
    var queue = initial, index = 0, seen = Set<AXUIElement>(), found: [AXUIElement] = []
    while index < queue.count && seen.count < budget {
        let e = queue[index]; index += 1
        guard seen.insert(e).inserted else { continue }
        let id = value(e,kAXIdentifierAttribute) as? String ?? ""
        if match(id,e) { found.append(e) }
        queue += value(e,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    return found
}
func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
    for down in [true,false] {
        let e = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
        e?.flags = flags; e?.post(tap:.cghidEventTap)
    }
}
func click(_ p: CGPoint) {
    for t in [CGEventType.mouseMoved,.leftMouseDown,.leftMouseUp] {
        CGEvent(mouseEventSource:nil,mouseType:t,mouseCursorPosition:p,mouseButton:.left)?.post(tap:.cghidEventTap)
    }
}
func visibleHostControls(_ pid: pid_t) -> [(String, CGRect, Int)] {
    guard AXIsProcessTrusted() else { return [] }
    let r = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(r,0.16)
    let wins = value(r,kAXWindowsAttribute) as? [AXUIElement] ?? []
    let on = list(true).filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid }
    var result: [(String,CGRect,Int)] = []
    for w in wins {
        guard let wr = axRect(w) else { continue }
        let candidates = on.filter { row in
            guard let cg = cgRect(row) else { return false }
            return abs(cg.minX-wr.minX)<3 && abs(cg.minY-wr.minY)<3 && abs(cg.width-wr.width)<3 && abs(cg.height-wr.height)<3
        }
        guard candidates.count == 1 else { continue }
        for e in walk([w], match:{ id,_ in id == "nearpane-open-panel" || id.hasPrefix("np.sidebar.open.") || id.hasPrefix("np.fullscreen.open.") || (id.hasPrefix("nearpane-domain-") && !id.hasPrefix("nearpane-domain-workspace")) }) {
            guard let rr = axRect(e), rr.width >= 8, rr.height >= 8, wr.contains(CGPoint(x:rr.midX,y:rr.midY)),
                  (value(e,kAXRoleAttribute) as? String) == "AXButton" else { continue }
            result.append((value(e,kAXIdentifierAttribute) as? String ?? "",rr,cgID(candidates[0])))
        }
    }
    return result
}
let app = NSApplication.shared; app.setActivationPolicy(.accessory); app.finishLaunching()
var report: Row = ["source":source,"build":128,"os":ProcessInfo.processInfo.operatingSystemVersionString,
                   "ax":AXIsProcessTrusted(),"event":CGPreflightPostEventAccess(),"screen":CGPreflightScreenCaptureAccess(),
                   "spaceStatus":"NOT_COVERED","returnStatus":"NOT_COVERED","domainAfterReturn":"NOT_COVERED"]
let privateHome = fm.temporaryDirectory.appendingPathComponent("nearpane-desktop-patrol-" + UUID().uuidString)
try fm.createDirectory(at: privateHome,withIntermediateDirectories:true)
let p = Process(); p.executableURL = executable; p.environment = env.merging(["CFFIXED_USER_HOME":privateHome.path]) { _,v in v }
let appLog = out.appendingPathComponent("nearpane.log"); fm.createFile(atPath:appLog.path,contents:Data())
let hostLog = try FileHandle(forWritingTo:appLog); p.standardOutput = hostLog; p.standardError = hostLog
try p.run()
let pid = p.processIdentifier
func witness(_ marker: NSWindow) -> Row {
    ["active":marker.isOnActiveSpace,"onScreen":list(true).contains { cgID($0)==marker.windowNumber },
     "ordered":marker.isVisible,"minimized":marker.isMiniaturized,"window":marker.windowNumber]
}
func take(_ label: String, marker: NSWindow) -> [(String,CGRect,Int)] {
    let controls=visibleHostControls(pid)
    let windows = list(false).filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid }.map { w -> Row in
        ["id":cgID(w),"name":w[kCGWindowName as String] as? String ?? "", "layer":w[kCGWindowLayer as String] as? Int ?? -1,
         "on":w[kCGWindowIsOnscreen as String] as? Bool ?? false,"bounds":w[kCGWindowBounds as String] ?? [:]]
    }
    record(label,["hostAlive":p.isRunning,"marker":witness(marker),"windows":windows,
                  "controls":controls.map { ["id":$0.0,"window":$0.2,"frame":NSStringFromRect($0.1)] as Row }])
    return controls
}
func runScenario() {
    guard waitFor(15, { NSRunningApplication(processIdentifier:pid)?.isFinishedLaunching == true }) else {
        report["reason"]="Candidate failed to register a launched process"; return
    }
    let marker = NSWindow(contentRect:NSRect(x:240,y:190,width:250,height:135),
                          styleMask:[.titled,.closable],backing:.buffered,defer:false)
    marker.title = "Nearpane audit — Desktop A marker"
    marker.isReleasedWhenClosed = false; marker.collectionBehavior = [.managed]
    marker.backgroundColor = NSColor.systemTeal
    marker.orderFrontRegardless()
    defer { marker.orderOut(nil); marker.close() }
    final class SpaceChanges: @unchecked Sendable { var count = 0 }
    let changes = SpaceChanges()
    let token = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.activeSpaceDidChangeNotification,object:nil,queue:.main) { _ in
        changes.count += 1
    }
    defer { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    func atA() -> Bool { marker.isOnActiveSpace && list(true).contains {cgID($0) == marker.windowNumber} && !marker.isMiniaturized }
    func offA() -> Bool { !marker.isOnActiveSpace && !list(true).contains {cgID($0) == marker.windowNumber} && !marker.isMiniaturized && list(false).contains {cgID($0) == marker.windowNumber} }
    guard waitFor(5,atA) else { report["reason"]="Initial ordinary marker was not on current desktop";return }
    let a = take("ordinaryA",marker:marker); snap("01-desktop-A")
    guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first else { report["reason"]="Dock unavailable"; return }
    let dockRoot = AXUIElementCreateApplication(dock.processIdentifier); AXUIElementSetMessagingTimeout(dockRoot,0.16)
    func dockNode(_ id: String) -> AXUIElement? {
        guard AXIsProcessTrusted() else { return nil }
        return walk([dockRoot],budget:300,match:{$0 == id && CFGetTypeID($1)==AXUIElementGetTypeID()}).first
    }
    func tileList() -> [AXUIElement] {
        guard let item=dockNode("mc.spaces.list") else {return []}
        return (value(item,kAXChildrenAttribute) as? [AXUIElement] ?? []).filter { value($0,kAXRoleAttribute) as? String == "AXButton" }
    }
    func overview() {
        _ = systemCall("/usr/bin/open",["-g","-a","/System/Applications/Mission Control.app"])
        nap(0.9)
        let b=CGDisplayBounds(CGMainDisplayID())
        CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:CGPoint(x:b.midX,y:b.minY+2),mouseButton:.left)?.post(tap:.cghidEventTap)
        nap(0.55)
    }
    overview()
    var tiles=tileList()
    report["missionControlAXVerified"] = dockNode("mc") != nil || !tiles.isEmpty
    report["initialTileCount"] = tiles.count; snap("02-mission-control")
    if tiles.count == 1, let add = dockNode("mc.spaces.add") {
        let ret = AXUIElementPerformAction(add,kAXPressAction as CFString)
        record("addDesktopUsingSystemUI",["ax":ret.rawValue])
        _ = waitFor(5) { tileList().count >= 2 }; tiles=tileList()
    }
    report["tileCountAfterAdd"] = tiles.count
    report["systemTileLabels"] = tiles.map { item in
        [kAXTitleAttribute,kAXDescriptionAttribute].compactMap { value(item,$0) as? String }
    }
    // A fresh hosted session normally begins on its first desktop. Prefer a
    // named second thumbnail. If the current one was already #2, the independent
    // witness below prevents counting it as a successful change.
    if tiles.count >= 2 {
        let targetTile = tiles[1]
        let action = AXUIElementPerformAction(targetTile,kAXPressAction as CFString)
        record("selectSecondSystemTile",["ax":action.rawValue])
        if !waitFor(3,offA), let rect = axRect(targetTile), rect.width > 8, rect.height > 8,
           dockNode("mc.spaces.list") != nil, CGDisplayBounds(CGMainDisplayID()).contains(CGPoint(x:rect.midX,y:rect.midY)) {
            click(CGPoint(x:rect.midX,y:rect.midY)); record("clickSecondSystemTile"); nap(0.6)
        }
    }
    if dockNode("mc.spaces.list") != nil || tiles.isEmpty {
        key(53); nap(0.6)
    }
    if !offA() {
        key(124,flags:.maskControl); record("systemControlRight")
    }
    let switched = waitFor(6) { offA() && changes.count > 0 }
    if !switched && atA() {
        key(123,flags:.maskControl); record("systemControlLeftAlternative")
    }
    guard switched || waitFor(4,{ offA() && changes.count > 0 }) else {
        _=take("switchUnverified",marker:marker); snap("03-switch-unverified")
        report["reason"]="No normal Space switch with a matching active-Space notification and off-Space ordinary window"; return
    }
    if dockNode("mc.spaces.list") != nil { key(53); nap(0.8) }
    guard offA() else {report["reason"]="The marker returned when Mission Control closed"; return}
    report["spaceStatus"]="VERIFIED_WITH_MARKER_AND_NOTIFICATION"
    let b = take("ordinaryB",marker:marker); snap("03-desktop-B")
    report["controlsOnA"]=a.map{ $0.0 }; report["controlsOnB"]=b.map{ $0.0 }
    let changeCount = changes.count
    // Try the adjacent directions separately; count a return only if the same
    // witness is back on screen, on the active Space and still not minimized.
    key(123,flags:.maskControl); record("returnControlLeft")
    if !waitFor(4,{ atA() && changes.count > changeCount }) {
        key(124,flags:.maskControl); record("returnControlRightAlternative")
    }
    guard waitFor(5, {atA() && changes.count > changeCount}) else {
        report["returnStatus"]="UNVERIFIED";_ = take("returnUnverified",marker:marker); return
    }
    report["returnStatus"]="VERIFIED_WITH_MARKER_AND_NOTIFICATION"
    let back = take("ordinaryAAfterReturn",marker:marker); snap("04-desktop-A-return")
    report["controlsAfterReturn"]=back.map{$0.0}
    guard let control=back.first(where:{$0.0=="nearpane-open-panel"}) ?? back.first(where:{$0.0.hasPrefix("nearpane-domain-com.")}) else { return }
    let point=CGPoint(x:control.1.midX,y:control.1.midY)
    var hit: AXUIElement?; var hitPid: pid_t = -1
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success,
          let hit, AXUIElementGetPid(hit,&hitPid) == .success, hitPid == pid else {report["domainAfterReturn"]="CONTROL_NOT_HIT";return}
    click(point); nap(0.8)
    let after=take("afterControlClick",marker:marker); snap("05-entry-clicked")
    report["domainAfterReturn"]="CLICK_SENT_READBACK_RECORDED"; report["clickedControl"]=control.0
    if control.0 == "nearpane-open-panel" && after.contains(where:{$0.0.hasPrefix("nearpane-domain-com.")}) {
        report["domainAfterReturn"]="RAIL_RESTORED_VISIBLE_DOMAIN_BUTTONS"
    }
}
runScenario()
if let host=NSRunningApplication(processIdentifier:pid) { _=host.terminate() }
_ = waitFor(4) { !p.isRunning }
if p.isRunning { p.terminate() }
report["elapsedSeconds"]=elapsed()
write(report,"summary.json")
