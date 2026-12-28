import AppKit
let app = NSApplication.shared
let dir=URL(fileURLWithPath:CommandLine.arguments[1])
app.setActivationPolicy(.regular)
func make(_ x:Int,_ name:String)->NSWindow {
 let w=NSWindow(contentRect:NSRect(x:x,y:100,width:225,height:150),styleMask:[.titled,.miniaturizable,.closable,.resizable],backing:.buffered,defer:false)
 w.title=name;w.tabbingMode = .disallowed;w.isReleasedWhenClosed=false;w.makeKeyAndOrderFront(nil);return w
}
let a=make(360,"147 Control")
let b=make(625,"147 Document")
var last=""
var events=[String]()
for n in [NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification]{
 _ = NotificationCenter.default.addObserver(forName:n,object:b,queue:.main){_ in events.append(n.rawValue)}
}
Timer.scheduledTimer(withTimeInterval:0.12,repeats:true){_ in
 let req=(try? String(contentsOf:dir.appendingPathComponent("peer.req"),encoding:.utf8)) ?? ""
 if req != last {
 last=req
 if req.hasPrefix("min") {b.miniaturize(nil)}
 if req.hasPrefix("quit"){app.terminate(nil)}
 }
 let obj:[String:Any]=["time":Date().timeIntervalSince1970,"pid":ProcessInfo.processInfo.processIdentifier,"events":events,"control":a.windowNumber,"target":b.windowNumber,"mini":b.isMiniaturized,"controlMini":a.isMiniaturized,"active":app.isActive,"request":last]
 if let d=try? JSONSerialization.data(withJSONObject:obj){try? d.write(to:dir.appendingPathComponent("peer.json"),options:.atomic)}
}
app.activate(ignoringOtherApps:true)
DispatchQueue.main.asyncAfter(deadline:.now()+1100){app.terminate(nil)}
app.run()
