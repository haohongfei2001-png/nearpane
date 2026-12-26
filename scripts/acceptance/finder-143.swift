import AppKit
import Foundation
import ApplicationServices

@main @MainActor struct FinderInstall {
    static func attr(_ n: AXUIElement,_ key:String) -> CFTypeRef? {
        var out:CFTypeRef?
        return AXUIElementCopyAttributeValue(n,key as CFString,&out) == .success ? out : nil
    }
    static func box(_ n:AXUIElement) -> CGRect? {
        guard let p=attr(n,kAXPositionAttribute), let s=attr(n,kAXSizeAttribute),
              CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID() else { return nil }
        var pt=CGPoint.zero, wh=CGSize.zero
        guard AXValueGetValue(p as! AXValue,.cgPoint,&pt), AXValueGetValue(s as! AXValue,.cgSize,&wh), wh.width>=6,wh.height>=6 else {return nil}
        return CGRect(origin:pt,size:wh)
    }
    static func path(_ n:AXUIElement)->String? {
        let v=attr(n,kAXURLAttribute)
        let u=(v as? URL) ?? (v as? String).flatMap{URL(string:$0)}
        guard let u, u.isFileURL else {return nil}
        return u.standardizedFileURL.path
    }
    static func stop(_ why:String)->Never {
        FileHandle.standardError.write(Data((why+"\n").utf8))
        exit(2)
    }
    static func pause(_ s: Double) { RunLoop.current.run(until:Date(timeIntervalSinceNow:s)) }
    static func main() {
        let env=ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"]=="true",env["RUNNER_ENVIRONMENT"]=="github-hosted",
              env["GITHUB_REPOSITORY"]=="haohongfei2001-png/nearpane",
              env["GITHUB_REF"]=="refs/heads/qa/021-finder-143",
              CommandLine.arguments.count==2,let tmp=env["RUNNER_TEMP"],
              AXIsProcessTrusted(),CGPreflightPostEventAccess() else {stop("Not an isolated interactive runner")}
        let source=URL(fileURLWithPath:CommandLine.arguments[1]).standardizedFileURL
        let root=source.deletingLastPathComponent()
        let alias=root.appendingPathComponent("Applications")
        let fm=FileManager.default
        guard source.lastPathComponent=="Nearpane.app", root.lastPathComponent=="mount",
              root.deletingLastPathComponent().lastPathComponent.hasPrefix("nearpane-install-"),
              root.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath().path==URL(fileURLWithPath:tmp).resolvingSymlinksInPath().path,
              (try? fm.destinationOfSymbolicLink(atPath:alias.path))=="/Applications",
              !fm.fileExists(atPath:"/Applications/Nearpane.app"), fm.isWritableFile(atPath:"/Applications") else {stop("Unsafe Finder copy target")}
        NSWorkspace.shared.activateFileViewerSelecting([source])
        for _ in 0..<36 {
            pause(0.35)
            guard let app=NSWorkspace.shared.frontmostApplication,app.bundleIdentifier=="com.apple.finder",
                  let w=attr(AXUIElementCreateApplication(app.processIdentifier),kAXFocusedWindowAttribute),CFGetTypeID(w)==AXUIElementGetTypeID() else {continue}
            let window=w as! AXUIElement
            var points:[String:[CGRect]]=[:]
            var count=0
            func visit(_ n:AXUIElement,_ depth:Int) {
                count+=1
                guard count<1500,depth<20 else {return}
                if let file=path(n),[source.path,alias.path,"/Applications"].contains(file),let frame=box(n) {
                    points[file,default:[]].append(frame)
                }
                for k in attr(n,kAXChildrenAttribute) as? [AXUIElement] ?? [] { visit(k,depth+1) }
            }
            visit(window,0)
            if let sr=points[source.path]?.first,let to=(points[alias.path] ?? points["/Applications"])?.first,
               let wf=box(window),wf.contains(sr),wf.contains(to),!sr.intersects(to) {
                let a=CGPoint(x:sr.midX,y:sr.midY), b=CGPoint(x:to.midX,y:to.midY)
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier,
                      !fm.fileExists(atPath:"/Applications/Nearpane.app") else {stop("Window changed")}
                func post(_ kind:CGEventType,_ point:CGPoint){
                    CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:point,mouseButton:.left)?.post(tap:.cghidEventTap)
                }
                post(.mouseMoved,a);pause(0.15);post(.leftMouseDown,a);pause(0.12)
                for i in 1...34 {
                    let t=CGFloat(i)/34
                    post(.leftMouseDragged,CGPoint(x:a.x+t*(b.x-a.x),y:a.y+t*(b.y-a.y)))
                    pause(0.023)
                }
                pause(0.32);post(.leftMouseUp,b)
                print("Finder drag from verified mounted Nearpane.app to Applications")
                for _ in 0..<90 {
                    pause(0.5)
                    if fm.fileExists(atPath:"/Applications/Nearpane.app/Contents/MacOS/NearpaneHost") {
                        pause(2)
                        if let close=attr(window,kAXCloseButtonAttribute), CFGetTypeID(close)==AXUIElementGetTypeID() {
                            _=AXUIElementPerformAction(close as! AXUIElement,kAXPressAction as CFString)
                        }
                        return
                    }
                }
                stop("Finder drag did not yield an installed app")
            }
        }
        stop("Exact Finder source and destination not observed")
    }
}
