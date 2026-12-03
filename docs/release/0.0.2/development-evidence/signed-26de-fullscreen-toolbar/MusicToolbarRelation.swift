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

func relation(_ e:AXUIElement,_ key:String)->[String:Any]{
 var raw:CFTypeRef?;let status=AXUIElementCopyAttributeValue(e,key as CFString,&raw)
 var row:[String:Any]=["status":status.rawValue]
 if let raw,CFGetTypeID(raw)==AXUIElementGetTypeID(){let x=raw as! AXUIElement;var owner:pid_t=0;_=AXUIElementGetPid(x,&owner);row["ownerPID"]=owner;row["sameMainWindow"]=CFEqual(x,window);row["role"]=v(x,kAXRoleAttribute) as? String;row["frame"]=frame(x)}
 return row
}
var toolbars=[[String:Any]]()
let children=v(window,kAXChildrenAttribute) as? [AXUIElement] ?? []
for child in children.prefix(32){
 let candidates=v(child,kAXRoleAttribute) as? String==kAXToolbarRole ? [child] : (v(child,kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(32).map{$0}
 for toolbar in candidates where v(toolbar,kAXRoleAttribute) as? String==kAXToolbarRole {
  var owner:pid_t=0;_=AXUIElementGetPid(toolbar,&owner)
  toolbars.append(["frame":frame(toolbar) as Any? ?? NSNull(),"ownerPID":owner,"window":relation(toolbar,kAXWindowAttribute),"topLevel":relation(toolbar,kAXTopLevelUIElementAttribute),"parent":relation(toolbar,kAXParentAttribute),"wrapperParentIsMain":relation(child,kAXParentAttribute)])
 }
}
let sys=AXUIElementCreateSystemWide();_=AXUIElementSetMessagingTimeout(sys,0.1);var hit:AXUIElement?;let status=AXUIElementCopyElementAtPosition(sys,735,59,&hit)
var hitRows=[[String:Any]]();var current=hit
for _ in 0..<6{guard let e=current else{break};var owner:pid_t=0;_=AXUIElementGetPid(e,&owner);hitRows.append(["role":v(e,kAXRoleAttribute) as Any? ?? NSNull(),"ownerPID":owner,"frame":frame(e) as Any? ?? NSNull(),"window":relation(e,kAXWindowAttribute),"sameMainWindow":CFEqual(e,window)]);let parent=v(e,kAXParentAttribute);current=parent.flatMap{CFGetTypeID($0)==AXUIElementGetTypeID() ? ($0 as! AXUIElement):nil}}
print(String(decoding:try JSONSerialization.data(withJSONObject:["pid":pid,"mainWindow":131928,"mainFullscreen":before,"toolbarRelations":toolbars,"hitStatus":status.rawValue,"hitAncestry":hitRows,"scope":"role, geometry, PID and native AX parent identity only; no title/content or action"],options:[.sortedKeys]),as:UTF8.self))
