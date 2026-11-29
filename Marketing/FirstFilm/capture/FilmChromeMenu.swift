import AppKit
import ApplicationServices
import Foundation

// Owned cloud-VM setup only. Reads the actual Chrome menu, toggles only a
// positively observed unchecked Apple Events JavaScript item, then rereads it.
let argv=Array(CommandLine.arguments.dropFirst())
guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true", argv.count == 1 else { exit(2) }
let output=URL(fileURLWithPath:argv[0])
var report:[String:Any]=["status":"BLOCKED","source":"actual native Chrome Accessibility menu","actions":[]]
var actions:[[String:Any]]=[]
func value(_ e:AXUIElement,_ name:String)->CFTypeRef? {
    AXUIElementSetMessagingTimeout(e,0.3)
    var v:CFTypeRef?;return AXUIElementCopyAttributeValue(e,name as CFString,&v) == .success ? v:nil
}
func children(_ e:AXUIElement)->[AXUIElement] { value(e,kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func title(_ e:AXUIElement)->String { value(e,kAXTitleAttribute) as? String ?? "" }
func find(_ root:AXUIElement,_ wanted:(String)->Bool,_ depth:Int=0)->AXUIElement? {
    if wanted(title(root)) { return root }
    guard depth<6 else { return nil }
    for child in children(root).prefix(100) { if let found=find(child,wanted,depth+1) { return found } }
    return nil
}
func pause(_ seconds:Double=0.18) { RunLoop.main.run(until:Date().addingTimeInterval(seconds)) }
func press(_ item:AXUIElement)->Bool {
    let r=AXUIElementPerformAction(item,kAXPressAction as CFString)
    actions.append(["title":title(item),"action":"AXPress","result":r.rawValue]);pause();return r == .success
}
func escapeMenu() {
    for down in [true,false] { CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:down)?.post(tap:.cghidEventTap) }
    pause(0.08)
}
func checked(_ item:AXUIElement)->Bool? {
    var v:CFTypeRef?;let result=AXUIElementCopyAttributeValue(item,"AXMenuItemMarkChar" as CFString,&v)
    if result == .noValue { return false }
    if result == .success {
        if let s=v as? String { return !s.isEmpty }
        if v == nil { return false }
    }
    var alternate:CFTypeRef?;let fallback=AXUIElementCopyAttributeValue(item,kAXValueAttribute as CFString,&alternate)
    if fallback == .success, let n=alternate as? NSNumber { return n.boolValue }
    return nil
}
func finish(_ status:String,_ reason:String) {
    report["status"]=status;report["reason"]=reason;report["actions"]=actions
    report["uptime"]=ProcessInfo.processInfo.systemUptime
    if let data=try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]) { try? data.write(to:output,options:.atomic) }
}
let apps=NSRunningApplication.runningApplications(withBundleIdentifier:"com.google.Chrome").filter{!$0.isTerminated}
guard AXIsProcessTrusted(),apps.count == 1 else { finish("BLOCKED","Need existing AX permission and exactly one actual Chrome process");exit(0) }
let app=apps[0];report["pid"]=app.processIdentifier
_ = app.activate(options:[.activateIgnoringOtherApps]);pause(0.25)
let root=AXUIElementCreateApplication(app.processIdentifier)
guard let raw=value(root,kAXMenuBarAttribute),CFGetTypeID(raw)==AXUIElementGetTypeID() else { finish("BLOCKED","Chrome menubar unavailable");exit(0) }
let bar=raw as! AXUIElement
report["observedTopMenuTitles"]=children(bar).map(title)
func openedTarget()->AXUIElement? {
    guard let view=find(bar,{["View","显示","视图"].contains($0)}),press(view) else { return nil }
    guard let developer=find(view,{["Developer","开发者","开发人员"].contains($0)}),press(developer) else { return nil }
    return find(developer,{ $0 == "Allow JavaScript from Apple Events" || ($0.contains("JavaScript") && ($0.contains("Apple") || $0.contains("苹果"))) })
}
guard let item=openedTarget() else { escapeMenu();finish("BLOCKED","Observed Chrome View/Developer menu did not expose the expected JavaScript item");exit(0) }
report["observedItemTitle"]=title(item)
guard let before=checked(item) else { escapeMenu();finish("BLOCKED","Native checkbox state could not be established; did not toggle");exit(0) }
report["checkedBefore"]=before
if before { escapeMenu();report["checkedAfter"]=true;finish("READY","Already enabled in actual Chrome menu");exit(0) }
guard (value(item,kAXEnabledAttribute) as? NSNumber)?.boolValue != false,press(item) else {
    escapeMenu();finish("BLOCKED","Observed unchecked JavaScript menu item could not be activated");exit(0)
}
escapeMenu()
guard let afterItem=openedTarget(),let after=checked(afterItem) else { escapeMenu();finish("BLOCKED","Checkbox readback unavailable after native menu action");exit(0) }
report["checkedAfter"]=after;escapeMenu();finish(after ? "READY":"BLOCKED",after ? "Enabled through actual native menu and verified":"Native menu remains unchecked")
