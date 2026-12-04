import AppKit
import ApplicationServices
import Darwin
import Security
func refuse(_ s:String)->Never{print("REFUSED "+s);exit(2)}
guard CommandLine.arguments.count==2,["read","enter","exit"].contains(CommandLine.arguments[1]) else{refuse("mode")}
let mode=CommandLine.arguments[1],pid:pid_t=71702
var info=proc_bsdinfo();let size=Int32(MemoryLayout<proc_bsdinfo>.size)
guard proc_pidinfo(pid,PROC_PIDTBSDINFO,0,&info,size)==size,info.pbi_start_tvsec==1796110017,info.pbi_start_tvusec==81177,
let app=NSRunningApplication(processIdentifier:pid),app.bundleIdentifier=="com.apple.Music",
app.bundleURL?.path=="/System/Applications/Music.app",AXIsProcessTrusted() else{refuse("Original Music process required")}
var code:SecCode?,req:SecRequirement?
guard SecCodeCopyGuestWithAttributes(nil,[kSecGuestAttributePid as String:pid] as CFDictionary,[],&code)==errSecSuccess,let code,
SecRequirementCreateWithString("anchor apple and identifier \"com.apple.Music\"" as CFString,[],&req)==errSecSuccess,let req,
SecCodeCheckValidity(code,[],req)==errSecSuccess else{refuse("Apple Music identity")}
func v(_ e:AXUIElement,_ k:String)->CFTypeRef?{var x:CFTypeRef?;return AXUIElementCopyAttributeValue(e,k as CFString,&x) == .success ? x:nil}
func frame(_ e:AXUIElement)->[Double]?{
 guard let a=v(e,kAXPositionAttribute),let b=v(e,kAXSizeAttribute),CFGetTypeID(a)==AXValueGetTypeID(),CFGetTypeID(b)==AXValueGetTypeID()else{return nil}
 var p=CGPoint.zero,s=CGSize.zero;AXValueGetValue(a as! AXValue,.cgPoint,&p);AXValueGetValue(b as! AXValue,.cgSize,&s);return[p.x,p.y,s.width,s.height]
}
let rows=(CGWindowListCopyWindowInfo(.optionAll,kCGNullWindowID) as? [[String:Any]] ?? []).filter{($0[kCGWindowOwnerPID as String] as? NSNumber)?.intValue==Int(pid)&&($0[kCGWindowNumber as String] as? NSNumber)?.intValue==131928}
guard rows.count==1,let raw=rows[0][kCGWindowBounds as String] as? NSDictionary,let bounds=CGRect(dictionaryRepresentation:raw as CFDictionary)else{refuse("Original Music window")}
let expected=[bounds.minX,bounds.minY,bounds.width,bounds.height].map(Double.init)
let windows=v(AXUIElementCreateApplication(pid),kAXWindowsAttribute) as? [AXUIElement] ?? []
let matches=windows.filter{ (v($0,"AXWindowNumber") as? NSNumber)?.intValue==131928 || (v($0,"AXWindowNumber")==nil && frame($0)==expected) }
guard matches.count==1,let window=matches.first,v(window,kAXSubroleAttribute) as? String==kAXStandardWindowSubrole,
let before=v(window,"AXFullScreen") as? Bool else{refuse("Unique native standard window")}

var nodes=[[String:Any]]();let until=ProcessInfo.processInfo.systemUptime+1.8
func scan(_ e:AXUIElement,_ depth:Int,_ path:String){
 guard nodes.count<80,depth<4,ProcessInfo.processInfo.systemUptime<until else{return}
 _=AXUIElementSetMessagingTimeout(e,0.06)
 let role=v(e,kAXRoleAttribute) as? String ?? "unknown"
 nodes.append(["path":path,"role":role,"subrole":v(e,kAXSubroleAttribute) as Any? ?? NSNull(),"frame":frame(e) as Any? ?? NSNull()])
 guard let children=v(e,kAXChildrenAttribute) as? [AXUIElement],children.count<=80 else{return}
 for(i,c) in children.enumerated(){scan(c,depth+1,path+"/"+String(i))}
}
scan(window,0,"window")
let p=CGEvent(source:nil)?.location ?? .zero
var output:[String:Any]=["pid":pid,"number":131928,"fullscreen":before,"AXRoleGeometry":nodes,"pointerBefore":[p.x,p.y],"dateUTC":ISO8601DateFormatter().string(from:Date())]
guard AXIsProcessTrusted(),CGPreflightPostEventAccess(),NSEvent.pressedMouseButtons==0,NSEvent.modifierFlags.intersection([.shift,.control,.option,.command]).isEmpty else{refuse("idle trusted pointer required")}
let center=CGPoint(x:expected[0]+expected[2]/2,y:expected[1]+expected[3]/2)
guard let event=CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:center,mouseButton:.left)else{refuse("pointer event")}
event.post(tap:.cghidEventTap)
output["pointerRequest"]=[center.x,center.y];output["action"]="mouseMoved only; no button or key"
print(String(decoding:try JSONSerialization.data(withJSONObject:output,options:[.sortedKeys]),as:UTF8.self))
