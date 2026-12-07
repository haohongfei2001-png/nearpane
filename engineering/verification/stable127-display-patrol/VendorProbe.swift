import AppKit
import CoreGraphics
import Vision

let args=CommandLine.arguments
let id=args[1]
let apps=NSRunningApplication.runningApplications(withBundleIdentifier:id)
var items=[[String:Any]]()
for app in apps {
    let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
    let owned=windows.filter { ($0[kCGWindowOwnerPID as String] as? Int32)==app.processIdentifier && ($0[kCGWindowLayer as String] as? Int)==0 }
    var strings=[String]()
    if args.contains("inspect"), CGPreflightScreenCaptureAccess() {
        for window in owned.prefix(4) {
            guard let n=window[kCGWindowNumber as String] as? NSNumber else {continue}
            let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
            defer {try? FileManager.default.removeItem(at:url)}
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture");p.arguments=["-x","-o","-l",n.stringValue,url.path]
            guard (try? p.run()) != nil else {continue};p.waitUntilExit()
            let req=VNRecognizeTextRequest();req.recognitionLevel = .fast
            guard p.terminationStatus==0,(try? VNImageRequestHandler(url:url).perform([req])) != nil else {continue}
            strings += (req.results ?? []).compactMap{$0.topCandidates(1).first?.string}
        }
    }
    let s=strings.joined(separator:" ").lowercased()
    let consent=["隐私政策","用户协议","同意并","同意后","服务条款","privacy policy","terms of service","terms and conditions","license agreement","同意并继续","wants access to","想要访问","登录以继续","sign in to continue","log in to continue"]
    items.append(["pid":app.processIdentifier,"path":app.bundleURL?.path ?? "","windows":owned.count,"screen":CGPreflightScreenCaptureAccess(),"ocrRead":strings.count,"consentText":consent.contains(where:s.contains),"amber":s.contains("np127amber"),"indigo":s.contains("np127indigo")])
}
let data=try JSONSerialization.data(withJSONObject:items);print(String(data:data,encoding:.utf8)!)
