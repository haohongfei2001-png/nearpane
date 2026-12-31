// Runs only on a fresh ephemeral Actions desktop. Draw the target in a separate process.
import Cocoa
import Darwin

guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
      ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
      NSScreen.screens.count == 1, let screen = NSScreen.main else { exit(3) }

let colors: [[Int]] = [[232,44,46],[36,185,95],[40,95,220],[228,187,45]]
let bounds = CGDisplayBounds(CGMainDisplayID())
let size = [CGDisplayPixelsWide(CGMainDisplayID()), CGDisplayPixelsHigh(CGMainDisplayID())]
let args = CommandLine.arguments
func send(_ data: [String:Any]) {
    FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: data))
    FileHandle.standardOutput.write(Data([10]))
}
if args[1] == "inspect" {
    let url = URL(fileURLWithPath: args[2])
    guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
          let image = CGImageSourceCreateImageAtIndex(src,0,nil),
          image.width == size[0], image.height == size[1] else { exit(5) }
    var pixels:[[Int]] = []
    for y in [0.08,0.35,0.65,0.92] {
        for i in 0..<4 {
            let box = CGRect(x: Int((Double(i)+0.5)*Double(image.width)/4),y: Int(y*Double(image.height)),width:1,height:1)
            guard let patch = image.cropping(to: box) else {exit(7)}
            var pixel = [UInt8](repeating:0,count:4)
            pixel.withUnsafeMutableBytes { p in
                let c = CGContext(data:p.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                    space:CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
                c.draw(patch,in:CGRect(x:0,y:0,width:1,height:1))
            }
            let rgb = pixel.prefix(3).map { Int($0) }
            guard pixel[3] >= 245, zip(rgb,colors[i]).allSatisfy({ abs($0.0 - $0.1) <= 25 }) else {exit(8)}
            pixels.append(rgb)
        }
    }
    send(["pixels":size,"matches":pixels.count])
    exit(0)
}
if args[1] == "prove" {
    let own = Int32(args[2])!, host = Int32(args[3])!, win = Int(args[4])!
    for _ in 0..<3 {
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]]
                else {exit(9)}
        var owned = false, hit = false
        for r in rows {
            guard let pid = r[kCGWindowOwnerPID as String] as? Int32, let level = r[kCGWindowLayer as String] as? Int,
                  let id = r[kCGWindowNumber as String] as? Int, let alpha = r[kCGWindowAlpha as String] as? Double,
                  let raw = r[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: raw) else {exit(10)}
            if alpha == 0 || !rect.intersects(bounds) {continue}
            if pid == own && id == win && alpha == 1 && rect == bounds && level == NSWindow.Level.popUpMenu.rawValue {
                owned = true
                break
            }
            if pid == host {
                if rect == bounds && level > NSWindow.Level.popUpMenu.rawValue {hit = true}
                continue
            }
            // Only the actual WindowServer cursor may sit above this target. No other apps.
            var path = [CChar](repeating: 0,count:4096)
            let n = proc_pidpath(pid,&path,4096)
            guard level == Int(CGWindowLevelForKey(.cursorWindow)), rect.width <= 128, rect.height <= 128,
                  n > 0, String(cString:path).hasPrefix("/System/Library/"), String(cString:path).hasSuffix("/WindowServer")
            else { send(["unknownLayer":level,"identified":n>0]);exit(11) }
        }
        guard owned && hit else {send(["owned":owned,"overlay":hit]);exit(12)}
        usleep(30000)
    }
    send(["covered":true,"observations":3])
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let cover = NSPanel(contentRect:screen.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
cover.level = .popUpMenu
cover.hidesOnDeactivate = false
cover.isOpaque = true
cover.hasShadow = false
cover.ignoresMouseEvents = false
cover.backgroundColor = .black
cover.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
for i in 0..<4 {
    let w = screen.frame.width/4
    let view = NSView(frame:CGRect(x:CGFloat(i)*w,y:0,width:w,height:screen.frame.height))
    let c = colors[i].map { CGFloat($0)/255 }
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor(srgbRed:c[0],green:c[1],blue:c[2],alpha:1).cgColor
    cover.contentView!.addSubview(view)
}
cover.setFrame(screen.frame,display:true)
cover.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline:.now()+0.4) {
    send(["id":cover.windowNumber,"point":[bounds.midX,bounds.midY],"size":size])
}
DispatchQueue.main.asyncAfter(deadline:.now()+45) { exit(0) }
app.run()
