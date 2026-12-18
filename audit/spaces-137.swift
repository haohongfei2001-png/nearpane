import AppKit
import ApplicationServices
import Foundation

// Run as its own GUI client on an ephemeral macOS runner. Nearpane remains an
// unmodified external process. Two independent ordinary marker windows establish Space membership.
typealias Row = [String: Any]
let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
let argv = CommandLine.arguments
guard (argv.count == 3 || (argv.count == 4 && argv[3] == "rail")), env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted" else {
    exit(2)
}
let railMode = argv.count == 4
let target = URL(fileURLWithPath: argv[1]).standardizedFileURL.resolvingSymlinksInPath()
let out = URL(fileURLWithPath: argv[2], isDirectory: true)
try fm.createDirectory(at: out, withIntermediateDirectories: true)
let existing = env["USAGE_SOURCE"] != nil
let source = env["USAGE_SOURCE"] ?? "a1b712f2e72da91b042ff990adf2519bc446fd4c"
let version = existing ? (env["USAGE_VERSION"] ?? "") : "0.0.8"
let build = existing ? (env["USAGE_BUILD"] ?? "") : "128"
guard let bundle = Bundle(url: target), let executable = bundle.executableURL,
      bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == build,
      bundle.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == version,
      bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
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
        for e in walk([w], match:{ id,_ in id == "nearpane-open-panel" || id.hasPrefix("np.sidebar.open.") || id.hasPrefix("np.fullscreen.open.") || (id.hasPrefix("nearpane-domain-") && !id.hasPrefix("nearpane-domain-workspace")) || id == "quick-notes-editor" }) {
            guard let rr = axRect(e), rr.width >= 8, rr.height >= 8, wr.contains(CGPoint(x:rr.midX,y:rr.midY)),
                  ["AXButton", "AXTextArea"].contains(value(e,kAXRoleAttribute) as? String ?? "") else { continue }
            result.append((value(e,kAXIdentifierAttribute) as? String ?? "",rr,cgID(candidates[0])))
        }
    }
    return result
}
let app = NSApplication.shared; app.setActivationPolicy(.accessory); app.finishLaunching()
var report: Row = ["source":source,"build":Int(build) ?? 0,"version":version,"os":ProcessInfo.processInfo.operatingSystemVersionString,
                   "ax":AXIsProcessTrusted(),"event":CGPreflightPostEventAccess(),"screen":CGPreflightScreenCaptureAccess(),
                   "spaceStatus":"NOT_COVERED","returnStatus":"NOT_COVERED","domainAfterReturn":"NOT_COVERED"]
guard AXIsProcessTrusted(), CGPreflightPostEventAccess(), CGPreflightScreenCaptureAccess() else {
    report["reason"] = "Hosted desktop observer lacks AX, event posting, or screen capture permission"
    write(report, "summary.json")
    exit(4)
}
let p = Process()
let pid: pid_t
if existing {
    let hosts = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL.resolvingSymlinksInPath() == target && !$0.isTerminated }
    guard hosts.count == 1 else { record("ambiguousHost",["count":hosts.count]); exit(3) }
    pid = hosts[0].processIdentifier
    report["launch"]="ordinary LaunchServices"
} else {
let privateHome = fm.temporaryDirectory.appendingPathComponent("nearpane-desktop-patrol-" + UUID().uuidString)
try fm.createDirectory(at: privateHome,withIntermediateDirectories:true)
p.executableURL = executable; p.environment = env.merging(["CFFIXED_USER_HOME":privateHome.path]) { _,v in v }
let appLog = out.appendingPathComponent("nearpane.log"); fm.createFile(atPath:appLog.path,contents:Data())
let hostLog = try FileHandle(forWritingTo:appLog); p.standardOutput = hostLog; p.standardError = hostLog
try p.run()
pid = p.processIdentifier
}
report["pid"]=pid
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
    record(label,["hostAlive":NSRunningApplication(processIdentifier:pid) != nil,"marker":witness(marker),"windows":windows,
                  "controls":controls.map { ["id":$0.0,"window":$0.2,"frame":NSStringFromRect($0.1)] as Row }])
    return controls
}
func openMinimizedRail(_ pid: pid_t) -> Bool {
    let processRoot=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(processRoot,0.20)
    func roots() -> [AXUIElement] {
        var result=[processRoot]
        for key in ["AXExtrasMenuBar","AXMenuBar","AXFocusedUIElement","AXFocusedWindow","AXShownMenu"] {
            if let raw=value(processRoot,key),CFGetTypeID(raw)==AXUIElementGetTypeID() {result.append(raw as! AXUIElement)}
        }
        return result
    }
    func belongs(_ e:AXUIElement) -> Bool {
        var owner:pid_t = -1; return AXUIElementGetPid(e,&owner) == .success && owner==pid
    }
    func isStatus(_ e:AXUIElement) -> Bool {
        let role=value(e,kAXRoleAttribute) as? String ?? ""
        guard role=="AXMenuBarItem" || role=="AXButton" || role=="AXMenuExtra", belongs(e),
              let f=axRect(e),f.minY<30, f.width>4,f.height>4 else{return false}
        return [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute,kAXIdentifierAttribute].contains {k in
            (value(e,k) as? String)?.localizedCaseInsensitiveContains("Nearpane") == true
        }
    }
    var item=walk(roots(),match:{_,e in isStatus(e)}).first
    if item == nil {
        // NSStatusItem can be nested in macOS's menu extra host. Locate the
        // product's own element, with its actual identity, at the top edge.
        let desktop=CGDisplayBounds(CGMainDisplayID())
        for x in stride(from:Int(desktop.maxX)-6,through:Int(desktop.midX),by:-5) {
            var hit:AXUIElement?
            if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(x),Float(desktop.minY+13),&hit) == .success,
               let hit,isStatus(hit) {item=hit;break}
        }
    }
    guard let item,let f=axRect(item) else {record("nearPaneStatusItemUnavailable");return false}
    var statusHit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(f.midX), Float(f.midY), &statusHit) == .success, let statusHit, isStatus(statusHit) else {record("statusHitMiss");return false}
    click(CGPoint(x:f.midX,y:f.midY));record("statusItemClick",["frame":NSStringFromRect(f)])
    var entry:AXUIElement?
    _ = waitFor(3) {
        var trees=roots()+[item]
        if let raw=value(item,"AXShownMenu"),CFGetTypeID(raw)==AXUIElementGetTypeID() {trees.append(raw as! AXUIElement)}
        entry=walk(trees,match:{_,e in
            value(e,kAXRoleAttribute) as? String=="AXMenuItem" &&
            value(e,kAXTitleAttribute) as? String=="侧栏最小化" && belongs(e)
        }).first
        return entry != nil
    }
    // Current macOS may expose a status menu only to hit testing, outside the
    // app's ordinary windows tree. Match the exact menu item before any click.
    if entry==nil {
        let disp=CGDisplayBounds(CGMainDisplayID())
        for y in stride(from:Int(f.maxY)+6,through:Int(f.maxY)+190,by:5) {
            for dx in [-80,-35,0,35,80] {
                let x=min(disp.maxX-4,max(disp.minX+4,f.midX+CGFloat(dx)))
                var hit:AXUIElement?
                if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(x),Float(y),&hit)==AXError.success,
                   let hit,belongs(hit),value(hit,kAXRoleAttribute) as? String=="AXMenuItem",
                   value(hit,kAXTitleAttribute) as? String=="侧栏最小化" {entry=hit;break}
            }
            if entry != nil {break}
        }
    }
    guard let entry else {snap("00-minimize-menu-unavailable");key(53);record("minimizeMenuItemUnavailable");return false}
    snap("00-minimize-menu")
    if let mf=axRect(entry),mf.width>2,mf.height>2 {
        var menuHit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(mf.midX), Float(mf.midY), &menuHit) == .success, let menuHit, belongs(menuHit), value(menuHit,kAXTitleAttribute) as? String == "侧栏最小化" else {key(53);record("menuHitMiss");return false}
        record("minimizeMenuHit",["pid":pid,"frame":NSStringFromRect(mf)])
        click(CGPoint(x:mf.midX,y:mf.midY))
    }
    else {let code=AXUIElementPerformAction(entry,kAXPressAction as CFString);record("minimizeMenuAX",["ax":code.rawValue])}
    return waitFor(6){ !railSnapshot(pid).isEmpty }
}
func railSnapshot(_ pid:pid_t)->[Int] {
    let ids=visibleHostControls(pid).filter{$0.0=="nearpane-open-panel" || $0.0.hasPrefix("np.sidebar.open.")}.map{$0.2}
    return list(true).compactMap{w in
        let id=cgID(w)
        guard ids.contains(id),let r=cgRect(w),r.width > 0, r.width < 120, r.height > 0, r.height < 220 else{return nil}
        return id
    }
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
    // A registered NSRunningApplication can precede publication of its panels.
    // Start sampling the user scenario after the external surface has appeared.
    let beforeReady = waitFor(20) { !visibleHostControls(pid).isEmpty }
    report["hostSurfaceObservedBeforeSwitch"] = beforeReady
    report["requestedForm"]=railMode ? "minimizedRail":"expandedButtons"
    if railMode {
        guard openMinimizedRail(pid) else {
            report["reason"]="Could not establish a compact WindowServer surface with a visible product restore control through the actual status menu"
            _=take("railUnavailable",marker:marker);snap("01-rail-unavailable");return
        }
        report["railWindowIDsOnA"]=railSnapshot(pid)
    }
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
    func overviewVisible() -> Bool { dockNode("mc.spaces.list") != nil || dockNode("mc") != nil }
    func selectTile(_ index: Int, label: String) -> Bool {
        let available = tileList()
        guard available.indices.contains(index) else { return false }
        let tile=available[index], title = value(tile,kAXTitleAttribute) as? String ?? ""
        // Hit-test through the system before clicking the thumbnail's visible body.
        // Fresh AX objects and geometry avoid acting on a closed overview.
        if let rect=axRect(tile), rect.width>10, rect.height>10 {
            let point=CGPoint(x:rect.midX,y:rect.midY)
            var hit:AXUIElement?
            var belongs=false
            if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success {
                var ancestor=hit
                for _ in 0..<10 {
                    guard let node=ancestor else {break}
                    if CFEqual(node,tile) {belongs=true;break}
                    guard let raw=value(node,kAXParentAttribute), CFGetTypeID(raw)==AXUIElementGetTypeID() else {break}
                    ancestor=(raw as! AXUIElement)
                }
            }
            record("tileBodyHitTest",["label":label,"title":title,"frame":NSStringFromRect(rect),"matched":belongs])
            if belongs {
                click(point); record("tileBodyClick",["title":title,"label":label])
                if waitFor(3,{!overviewVisible()}) {return true}
            }
        }
        guard let fresh=tileList().enumerated().first(where:{$0.offset==index})?.element else {return !overviewVisible()}
        let result=AXUIElementPerformAction(fresh,kAXPressAction as CFString)
        record("systemTileAXPress",["label":label,"title":title,"ax":result.rawValue])
        return waitFor(4,{!overviewVisible()})
    }
    // In a one-desktop baseline, the two system-labeled ordinary tiles have
    // stable identities. If there were already multiple, disjoint marker pairs
    // still govern whether a transfer has occurred.
    guard tiles.count >= 2 else { report["reason"]="No pair of actual system desktop tiles was enumerated";return }
    snap("02b-two-system-tiles")
    let hiddenAfterSelect=selectTile(1,label:"B")
    record("afterSelectB",["overviewGone":hiddenAfterSelect,"marker":witness(marker),"notifications":changes.count])
    if !hiddenAfterSelect && overviewVisible() {key(53);nap(0.8)}
    if !offA() && !overviewVisible() {
        key(124,flags:.maskControl);record("systemControlRight")
    }
    guard waitFor(6,{offA() && !overviewVisible()}) else {
        _=take("switchUnverified",marker:marker); snap("03-switch-unverified")
        report["reason"]="Ordinary marker A did not leave screen and the active Space after the overview closed";return
    }
    // Use another ordinary, non-activating window on the newly selected
    // desktop. AppKit's own Space membership and WindowServer's visibility are
    // independent observations. A notification is supplemental, not a prerequisite.
    let markerB=NSWindow(contentRect:NSRect(x:360,y:265,width:275,height:135),styleMask:[.titled,.closable],backing:.buffered,defer:false)
    markerB.title="Nearpane audit — Desktop B marker";markerB.isReleasedWhenClosed=false
    markerB.collectionBehavior=[.managed];markerB.backgroundColor = .systemPurple;markerB.orderFrontRegardless()
    defer {markerB.orderOut(nil);markerB.close()}
    func membership(_ w:NSWindow,on:Bool) -> Bool {
        let present=list(true).contains{cgID($0)==w.windowNumber}
        return w.isOnActiveSpace==on && present==on && !w.isMiniaturized && list(false).contains{cgID($0)==w.windowNumber}
    }
    func pair(_ onB:Bool) -> Bool {
        !overviewVisible() && membership(marker,on:!onB) && membership(markerB,on:onB)
    }
    func steady(_ onB:Bool) -> Bool {
        guard waitFor(7,{pair(onB)}) else{return false}
        for i in 0..<3 {nap(0.22);guard pair(onB) else{return false}
            record("markerPair",["expected":onB ? "B":"A","sample":i,"A":witness(marker),"B":witness(markerB),"notifications":changes.count])}
        return true
    }
    guard steady(true) else {report["reason"]="The two independent ordinary marker windows did not establish mutually exclusive native Space membership on B";snap("03-pair-unverified");return}
    report["spaceStatus"]="VERIFIED_BY_TWO_MARKERS_AND_CLOSED_OVERVIEW"
    let b = take("ordinaryB",marker:marker); snap("03-desktop-B")
    report["controlsOnA"]=a.map{$0.0};report["controlsOnB"]=b.map{$0.0}
    if railMode {
        report["railWindowIDsOnB"]=railSnapshot(pid)
        for (expected,frame,window) in visibleHostControls(pid) {
            var hit:AXUIElement?
            var owner:pid_t = -1
            if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(frame.midX),Float(frame.midY),&hit) == .success, let hit {
                _=AXUIElementGetPid(hit,&owner)
                record("pointOnB",["owner":owner,"expected":expected,"actual":value(hit,kAXIdentifierAttribute) as? String ?? "","window":window])
            }
        }
    }
    let writeOnB = env["NP_SPACE_NOTE"]=="1"
    let client=AXUIElementCreateApplication(pid)
    func editor(_ identifier:String) -> AXUIElement? {
        let roots=value(client,kAXWindowsAttribute) as? [AXUIElement] ?? []
        return walk(roots,match: { id,_ in id==identifier }).first
    }
    func observeEdit(_ label:String) {
        let main=editor("notebook-editor-document")
        let side=editor("quick-notes-editor")
        record(label,["onB":pair(true),"onA":pair(false),"A":witness(marker),"B":witness(markerB),
          "main":main.flatMap{value($0,kAXValueAttribute) as? String} ?? "<not mounted>",
          "side":side.flatMap{value($0,kAXValueAttribute) as? String} ?? "<not mounted>",
          "front":NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1])
        snap(label)
    }
    func pressOnB(_ id:String,_ frame:CGRect)->Bool {
        let pt=CGPoint(x:frame.midX,y:frame.midY)
        var hit:AXUIElement?; var owner:pid_t = -1
        guard pair(true),AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(pt.x),Float(pt.y),&hit) == .success, let hit, AXUIElementGetPid(hit,&owner) == .success else {return false}
        let actual=value(hit,kAXIdentifierAttribute) as? String ?? ""
        record("B-click-check",["id":id,"hit":actual,"pid":owner,"point":NSStringFromPoint(pt)])
        guard owner==pid,actual==id else {return false}
        click(pt); nap(1.25)
        return true
    }
    var tePID:pid_t = -1
    var external:AXUIElement?
    func textEditor()->String { external.flatMap{ value($0,kAXValueAttribute) as? String } ?? "<absent>" }
    if writeOnB {
        let file=fm.temporaryDirectory.appendingPathComponent("Bridge-"+UUID().uuidString+".txt")
        do { try "OnlyTextEdit".write(to:file,atomically:true,encoding:.utf8) } catch {return}
        _=systemCall("/usr/bin/open",["-a","TextEdit",file.path])
        guard waitFor(12,{
            guard let app=NSWorkspace.shared.frontmostApplication,app.bundleIdentifier=="com.apple.TextEdit" else {return false}
            tePID=app.processIdentifier
            let wins=value(AXUIElementCreateApplication(tePID),kAXWindowsAttribute) as? [AXUIElement] ?? []
            external=walk(wins,match:{_,e in value(e,kAXRoleAttribute) as? String=="AXTextArea" && value(e,kAXValueAttribute) as? String=="OnlyTextEdit"}).first
            return external != nil && pair(true)
        }) else {record("TextEdit-unavailable");snap("03-blocked");return}
        nap(0.5);key(7);nap(0.6)
        let original=textEditor()
        record("TextEdit-B",["pid":tePID,"content":original,"pair":pair(true)])
        observeEdit("03-TextEdit")
        guard pair(true), original.count==13,original.contains("x") else {return}
        if let rail=b.first(where:{$0.0=="nearpane-open-panel" || $0.0.hasPrefix("np.sidebar.open.")}) {
            if pressOnB(rail.0,rail.1) { observeEdit("03a-expanded") }
        }
        if let note=visibleHostControls(pid).first(where:{$0.0.hasSuffix(".memo")}), pressOnB(note.0,note.1) {
            observeEdit("03b-note")
            if let side=editor("quick-notes-editor"),let box=axRect(side),pressOnB("quick-notes-editor",box) {
                observeEdit("03c-focus")
                if pair(true),let focus=value(client,kAXFocusedUIElementAttribute),CFGetTypeID(focus)==AXUIElementGetTypeID(),
                   value(focus as! AXUIElement,kAXIdentifierAttribute) as? String == "quick-notes-editor",
                   (value(side,kAXValueAttribute) as? String)=="" {
                    for k:CGKeyCode in [1,35,0,8,14] {
                        let front=NSWorkspace.shared.frontmostApplication
                        guard pair(true),front?.processIdentifier==pid || front?.processIdentifier==tePID,
                             let current=value(client,kAXFocusedUIElementAttribute), CFGetTypeID(current)==AXUIElementGetTypeID(),
                             value(current as! AXUIElement,kAXIdentifierAttribute) as? String=="quick-notes-editor" else {
                             record("key-not-sent",["front":front?.bundleIdentifier ?? ""]);break
                        }
                        key(k);nap(0.24);record("key-on-B",["key":Int(k),"front":front?.bundleIdentifier ?? "", "side":value(side,kAXValueAttribute) as? String ?? ""])
                    }
                    nap(0.45);observeEdit("03d-typed")
                    func focused()->Bool {
                        guard pair(true),let f=NSWorkspace.shared.frontmostApplication,[tePID,pid].contains(f.processIdentifier),
                              let cur=value(client,kAXFocusedUIElementAttribute), CFGetTypeID(cur)==AXUIElementGetTypeID() else {return false}
                        return value(cur as! AXUIElement,kAXIdentifierAttribute) as? String=="quick-notes-editor"
                    }
                    for (step,code,flags) in [("select",0,CGEventFlags.maskCommand)] {
                        guard focused(), textEditor()==original else {record("blocked-shortcut",["step":step,"other":textEditor()]);break}
                        key(CGKeyCode(code),flags:flags);nap(0.75)
                        record("shortcut",["step":step,"other":textEditor(),"side":value(side,kAXValueAttribute) as? String ?? "","selected":value(side,kAXSelectedTextAttribute) as? String ?? "","otherSelected":external.flatMap{value($0,kAXSelectedTextAttribute) as? String} ?? "","clipMatches":NSPasteboard.general.string(forType:.string)=="space","focus":focused()])
                        observeEdit("03d-"+step)
                    }
                    if let other=external,let area=axRect(other),focused() {
                        func checkedPoint(_ p:CGPoint,_ expected:pid_t)->Bool {
                            var item:AXUIElement?;var holder:pid_t = -1
                            guard pair(true),AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(p.x),Float(p.y),&item) == .success,let item,AXUIElementGetPid(item,&holder) == .success else{return false}
                            let role=value(item,kAXRoleAttribute) as? String ?? ""
                            record("drag-point",["target":expected,"actual":holder,"role":role,"id":value(item,kAXIdentifierAttribute) as? String ?? "","point":NSStringFromPoint(p)])
                            return holder==expected && role=="AXTextArea"
                        }
                        func transfer(_ label:String,_ src:AXUIElement,_ dst:CGPoint,_ from:pid_t,_ to:pid_t) {
                            let selected=value(src,kAXSelectedTextAttribute) as? String ?? ""
                            var rect=CGRect.zero;var result:CFTypeRef?
                            guard !selected.isEmpty,let rng=value(src,kAXSelectedTextRangeAttribute),AXUIElementCopyParameterizedAttributeValue(src,kAXBoundsForRangeParameterizedAttribute as CFString,rng,&result) == .success,let result,CFGetTypeID(result)==AXValueGetTypeID(),AXValueGetValue(result as! AXValue,.cgRect,&rect),rect.width>0 else {record("no-drag-bounds",["selected":selected]);return}
                            let start=CGPoint(x:rect.midX,y:rect.midY)
                            guard checkedPoint(start,from),checkedPoint(dst,to) else{return}
                            func mouse(_ t:CGEventType,_ p:CGPoint) {
                                let e=CGEvent(mouseEventSource:nil,mouseType:t,mouseCursorPosition:p,mouseButton:.left)
                                e?.setIntegerValueField(.mouseEventClickState,value:1)
                                e?.post(tap:.cghidEventTap)
                            }
                            record("drag-start",["label":label,"text":selected,"source":NSStringFromRect(rect),"other":textEditor(),"side":value(side,kAXValueAttribute) as? String ?? ""])
                            mouse(.mouseMoved,start);nap(0.2);mouse(.leftMouseDown,start);nap(0.85)
                            for i in 1...36 {
                                let f=CGFloat(i)/36
                                mouse(.leftMouseDragged,CGPoint(x:start.x+(dst.x-start.x)*f,y:start.y+(dst.y-start.y)*f));Thread.sleep(forTimeInterval:0.023)
                            }
                            nap(0.45);snap(label+"-held");mouse(.leftMouseUp,dst)
                            for _ in 1...3 {
                                nap(0.43)
                                record("drag-result",["label":label,"side":value(side,kAXValueAttribute) as? String ?? "","other":textEditor(),"onB":pair(true)])
                            }
                            observeEdit(label+"-drop")
                        }
                        let target=CGPoint(x:area.minX+116,y:area.minY+12)
                        // Isolate a single incoming drag and the first keystroke after it.
                        if checkedPoint(target,tePID) {
                            click(target);nap(0.55)
                            if NSWorkspace.shared.frontmostApplication?.processIdentifier==tePID && pair(true) {
                                key(0,flags:.maskCommand);nap(0.56);observeEdit("03g-selected")
                                transfer("03h-in",other,CGPoint(x:box.midX,y:box.midY),tePID,pid)
                                func checkOwner(_ label:String){
                                    var owner:pid_t = -1
                                    var ident=""
                                    if let cur=value(AXUIElementCreateSystemWide(),kAXFocusedUIElementAttribute),CFGetTypeID(cur)==AXUIElementGetTypeID() {
                                        let item=cur as! AXUIElement
                                        _=AXUIElementGetPid(item,&owner)
                                        ident=value(item,kAXIdentifierAttribute) as? String ?? ""
                                    }
                                    record("key-target",["stage":label,"system":owner,"identifier":ident,"te":tePID,"sidePID":pid,"appFocus":focused(),"front":NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1,"other":textEditor(),"selectedSide":value(side,kAXSelectedTextAttribute) as? String ?? "","selectedOther":value(other,kAXSelectedTextAttribute) as? String ?? "","side":value(side,kAXValueAttribute) as? String ?? ""])
                                    observeEdit(label)
                                }
                                checkOwner("03i-before")

                            }
                        }
                    }

                }
            }
        }
        observeEdit("03e-settled")
    }
    report["workspaceNotificationsOnB"]=changes.count
    // Return through the system tile, not only through a shortcut. Re-check
    // that A is visible and B is not, both windows retain their original IDs,
    // and the overview has closed, before inspecting the product again.
    overview();let gone=selectTile(0,label:"A")
    record("afterSelectA",["overviewGone":gone,"A":witness(marker),"B":witness(markerB),"notifications":changes.count])
    if !gone && overviewVisible() {key(53);nap(0.8)}
    if !pair(false) && !overviewVisible(){key(123,flags:.maskControl);record("returnControlLeft")}
    guard steady(false) else {report["returnStatus"]="UNVERIFIED";_=take("returnUnverified",marker:marker);snap("04-return-unverified");return}
    report["returnStatus"]="VERIFIED_BY_TWO_MARKERS_AND_CLOSED_OVERVIEW"
    report["workspaceNotificationsOnReturn"]=changes.count
    let back = take("ordinaryAAfterReturn",marker:marker); snap("04-desktop-A-return")
    report["controlsAfterReturn"]=back.map{$0.0}
    if writeOnB {
        observeEdit("04a-body-return")
        let eid="notebook-editor-document"
        guard let e=editor(eid),let box=axRect(e),value(e,kAXValueAttribute) as? String=="spacexOnlyTextEdit" else{return}
        let pt=CGPoint(x:box.minX+70,y:box.minY+35)
        var h:AXUIElement?
        var hp:pid_t = -1
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(pt.x),Float(pt.y),&h) == .success,let h,AXUIElementGetPid(h,&hp) == .success else{return}
        let actual=value(h,kAXIdentifierAttribute) as? String ?? ""
        record("mainPoint",["hit":actual,"pid":hp,"pt":NSStringFromPoint(pt)])
        guard hp==pid,actual==eid else{return}
        click(pt);nap(0.8)
        for (label,redo) in [("05-undo-drop",false),("06-undo-typing",false),("07-redo-typing",true),("08-redo-drop",true)] {
            guard pair(false),let curr=value(AXUIElementCreateSystemWide(),kAXFocusedUIElementAttribute),CFGetTypeID(curr)==AXUIElementGetTypeID(),value(curr as! AXUIElement,kAXIdentifierAttribute) as? String==eid,
                NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else {record("cross-no-focus");return}
            record("cross-key",["stage":label,"selected":value(e,kAXSelectedTextAttribute) as? String ?? "","source":textEditor()])
            key(6,flags:redo ? [.maskCommand,.maskShift] : .maskCommand)
            nap(0.82);observeEdit(label)
        }
        return
    }
    let restore=back.first(where:{$0.0=="nearpane-open-panel" || $0.0.hasPrefix("np.sidebar.open.")})
    let notebookButton = "nearpane-domain-com.holdsnow.nearpane.memo"
    let notebookEditor = "quick-notes-editor"
    var chosen=back.first(where:{$0.0 == notebookButton})
    if !railMode && back.contains(where:{$0.0 == notebookEditor}) {
        report["domainAfterReturn"]="NOTEBOOK_ALREADY_OPEN_BASELINE"
        return
    }
    if railMode {
        let ids=railSnapshot(pid);report["railWindowIDsOnReturn"]=ids
        chosen=restore.flatMap { ids.contains($0.2) ? $0 : nil }
    }
    guard let control=chosen else {return}
    let point=CGPoint(x:control.1.midX,y:control.1.midY)
    var hit: AXUIElement?; var hitPid: pid_t = -1
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(point.x),Float(point.y),&hit) == .success,
          let hit, AXUIElementGetPid(hit,&hitPid) == .success, hitPid == pid else {report["domainAfterReturn"]="CONTROL_NOT_HIT";return}
    var ancestor: AXUIElement? = hit
    var exact = false
    for _ in 0..<10 {
        guard let element = ancestor else { break }
        if value(element,kAXIdentifierAttribute) as? String == control.0 { exact = true; break }
        guard let parent = value(element,kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
        ancestor = (parent as! AXUIElement)
    }
    guard exact else { report["domainAfterReturn"]="CONTROL_NOT_HIT"; return }
    record("restorePoint",["pid":hitPid,"expected":control.0,"hit":value(hit,kAXIdentifierAttribute) as? String ?? "", "point":NSStringFromPoint(point)])
    click(point)
    if !railMode && waitFor(4, {
        pair(false) && visibleHostControls(pid).contains { $0.0 == notebookEditor && $0.2 == control.2 }
    }) {
        report["domainAfterReturn"]="NOTEBOOK_OPENED_IN_SAME_PANEL"
        report["clickedControl"]=control.0
        _=take("afterControlClick",marker:marker); snap("05-entry-clicked")
        return
    }
    let after=take("afterControlClick",marker:marker); snap("05-entry-clicked")
    report["domainAfterReturn"]="CLICK_SENT_READBACK_RECORDED"; report["clickedControl"]=control.0
    if (control.0 == "nearpane-open-panel" || control.0.hasPrefix("np.sidebar.open.")) && after.contains(where:{$0.0.hasPrefix("nearpane-domain-com.")}) {
        report["domainAfterReturn"]="RAIL_RESTORED_VISIBLE_DOMAIN_BUTTONS"
    }
}
runScenario()
if !existing {
if let host=NSRunningApplication(processIdentifier:pid) { _=host.terminate() }
_ = waitFor(4) { !p.isRunning }
if p.isRunning { p.terminate() }
}
report["elapsedSeconds"]=elapsed()
write(report,"summary.json")
