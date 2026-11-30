import AppKit
import CoreGraphics
import Darwin
import Foundation

// Acceptance fixture only. Does not capture, post input, change displays or activate other apps.
// --screens: read-only topology. --cross-display: two owned opaque halves of Quartz R(-128,200,256,128).
// --full-screen DISPLAY_ID: one owned opaque display-sized window. Root performs all actual capture/input.
private struct Failure: Error { let reason: String }
private func numbers(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height] }
private func output(_ record: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
       let text = String(data: data, encoding: .utf8) { print(text); fflush(stdout) }
}
@MainActor private struct Display {
    let id: CGDirectDisplayID
    let screen: NSScreen
    var quartz: CGRect { CGDisplayBounds(id) }
    var metadata: [String: Any] {
        ["id": id, "appKitFrame": numbers(screen.frame), "quartzFrame": numbers(quartz),
         "scale": screen.backingScaleFactor, "nativePixels": [CGDisplayPixelsWide(id), CGDisplayPixelsHigh(id)]]
    }
    func appKitRect(_ quartzRect: CGRect) -> CGRect {
        CGRect(x: screen.frame.minX + quartzRect.minX - quartz.minX,
               y: screen.frame.maxY - (quartzRect.minY - quartz.minY) - quartzRect.height,
               width: quartzRect.width, height: quartzRect.height)
    }
    static var current: [Display] {
        NSScreen.screens.compactMap { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
            return Display(id: id, screen: screen)
        }
    }
}
@MainActor private final class TargetWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
@MainActor private final class TargetView: NSView {
    let side: String
    let displayID: UInt32
    let full: Bool
    init(frame: CGRect, side: String, displayID: UInt32, full: Bool) {
        self.side = side; self.displayID = displayID; self.full = full
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill(); bounds.fill()
        let leftTop = NSColor(srgbRed: 0.86, green: 0.12, blue: 0.13, alpha: 1)
        let leftBottom = NSColor(srgbRed: 0.12, green: 0.30, blue: 0.90, alpha: 1)
        let rightTop = NSColor(srgbRed: 0.11, green: 0.72, blue: 0.25, alpha: 1)
        let rightBottom = NSColor(srgbRed: 1.0, green: 0.79, blue: 0.12, alpha: 1)
        let columns = full ? 2 : 1
        for column in 0..<columns {
            let isLeft = full ? column == 0 : side == "LEFT"
            for row in 0..<2 {
                let upper = row == 1
                let rect = CGRect(x: CGFloat(column) * bounds.width / CGFloat(columns),
                                  y: CGFloat(row) * bounds.height / 2,
                                  width: bounds.width / CGFloat(columns), height: bounds.height / 2)
                let color = isLeft ? (upper ? leftTop : leftBottom) : (upper ? rightTop : rightBottom)
                color.setFill(); rect.fill()
                let name = (isLeft ? "LEFT" : "RIGHT") + (upper ? " TOP" : " BOTTOM")
                let label = full ? "NEARPANE OWNED TARGET\n\(name)\nDisplay \(displayID)\nNo personal content" : name
                let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedSystemFont(ofSize: full ? 32 : 12, weight: .bold),
                    .foregroundColor: isLeft ? NSColor.white : NSColor.black,
                    .paragraphStyle: paragraph
                ]
                let text = label as NSString
                let height = full ? 160.0 : 24.0
                text.draw(in: CGRect(x: rect.minX + 4, y: rect.midY - height / 2,
                                     width: max(1, rect.width - 8), height: height), withAttributes: attributes)
                // Asymmetric corner marks distinguish horizontal mirroring and vertical inversion.
                NSColor.black.setFill()
                CGRect(x: rect.minX + 3, y: rect.maxY - 9, width: 6, height: 6).fill()
                NSColor.white.setFill()
                CGRect(x: rect.maxX - 12, y: rect.minY + 3, width: 9, height: 6).fill()
            }
        }
    }
}
@MainActor private final class TargetDelegate: NSObject, NSApplicationDelegate {
    let args: [String]
    var windows: [NSWindow] = []
    init(args: [String]) { self.args = args }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let displays = Display.current
            var requests: [(Display, CGRect, String, Bool)] = []
            if args == ["--cross-display"] {
                let r = CGRect(x: -128, y: 200, width: 256, height: 128)
                let left = CGRect(x: -128, y: 200, width: 128, height: 128)
                let right = CGRect(x: 0, y: 200, width: 128, height: 128)
                guard let l = displays.first(where: { $0.quartz.contains(left) }),
                      let t = displays.first(where: { $0.quartz.contains(right) }), l.id != t.id,
                      left.union(right) == r else { throw Failure(reason: "expectedTwoDisplayBoundaryNotPresent") }
                requests = [(l, left, "LEFT", false), (t, right, "RIGHT", false)]
            } else if args.count == 2, args[0] == "--full-screen", let id = UInt32(args[1]),
                      let display = displays.first(where: { $0.id == id }), !display.quartz.isEmpty {
                requests = [(display, display.quartz, "FULL", true)]
            } else { throw Failure(reason: "usage: --screens | --cross-display | --full-screen DISPLAY_ID") }
            var records: [[String: Any]] = []
            for (display, rect, side, full) in requests {
                let appKit = display.appKitRect(rect)
                let id = "nearpane-owned-filtered-target-" + side.lowercased() + "-" + String(display.id)
                let window = TargetWindow(contentRect: appKit, styleMask: .borderless,
                                          backing: .buffered, defer: false, screen: display.screen)
                window.title = "Nearpane Acceptance Owned Target " + side
                window.identifier = NSUserInterfaceItemIdentifier(id)
                window.setAccessibilityIdentifier(id)
                window.setAccessibilityLabel(window.title)
                window.isReleasedWhenClosed = false; window.isOpaque = true
                window.backgroundColor = .black; window.hasShadow = false
                window.animationBehavior = .none
                // Create targets before Host selection; final 7f selectors were observed at CG layer 3.
                window.level = .floating
                window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
                window.contentView = TargetView(frame: CGRect(origin: .zero, size: rect.size), side: side, displayID: display.id, full: full)
                window.setFrame(appKit, display: true)
                window.orderFrontRegardless(); window.displayIfNeeded()
                windows.append(window)
                guard window.frame == appKit else { throw Failure(reason: "ownedWindowGeometryChanged") }
                var record: [String: Any] = ["windowNumber": window.windowNumber, "identifier": id,
                    "side": side, "displayID": display.id, "quartzTarget": numbers(rect),
                    "appKitFrame": numbers(window.frame), "backingScale": window.backingScaleFactor,
                    "opaque": window.isOpaque, "windowLevel": window.level.rawValue]
                if let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]],
                   let info = list.first(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == window.windowNumber }),
                   let owner = info[kCGWindowOwnerPID as String] as? NSNumber, owner.int32Value == getpid() {
                    record["observedCGWindowBounds"] = info[kCGWindowBounds as String]
                    record["onScreen"] = info[kCGWindowIsOnscreen as String]
                }
                records.append(record)
            }
            output(["status": "ready", "pid": getpid(), "bundleID": Bundle.main.bundleIdentifier ?? "",
                    "bundlePath": Bundle.main.bundleURL.resolvingSymlinksInPath().path,
                    "mode": args[0], "windows": records, "screens": displays.map(\.metadata),
                    "captureIssued": false, "inputIssued": false])
        } catch {
            for window in windows { window.orderOut(nil) }
            output(["status": "refused", "reason": (error as? Failure)?.reason ?? "initializationFailed", "pid": getpid()])
            NSApp.terminate(nil)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
@main @MainActor private enum Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let app = NSApplication.shared
        if args == ["--screens"] {
            output(["screens": Display.current.map(\.metadata), "windowsCreated": 0, "captureIssued": false, "inputIssued": false]); return
        }
        let delegate = TargetDelegate(args: args)
        app.delegate = delegate; app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
