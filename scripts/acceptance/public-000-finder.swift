// On a disposable Actions Mac only. Paste the one verified mounted bundle
// into the empty task folder through Finder. Do not edit quarantine or TCC.
import AppKit
import ApplicationServices
import Foundation

func stop(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(1)
}

let env = ProcessInfo.processInfo.environment
guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_OS"] == "macOS",
      env["GITHUB_REPOSITORY"] == "haohongfei2001-png/nearpane",
      let root = env["RUNNER_TEMP"], CommandLine.arguments.count == 3,
      AXIsProcessTrusted(), CGPreflightPostEventAccess() else { stop("Requires accessible fresh CI desktop") }

let manager = FileManager.default
let source = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
let dest = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
let work = dest.deletingLastPathComponent()
let target = dest.appendingPathComponent("Nearpane.app")
guard work.deletingLastPathComponent().path == URL(fileURLWithPath: root).resolvingSymlinksInPath().path,
      work.lastPathComponent.range(of: "^nearpane-install-[a-f0-9]{32}$", options: .regularExpression) != nil,
      dest.lastPathComponent == "Applications",
      source.path == work.appendingPathComponent("mount/Nearpane.app").path,
      try source.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly == true,
      try manager.contentsOfDirectory(atPath: dest.path).isEmpty,
      !manager.fileExists(atPath: target.path) else { stop("Unexpected copy path") }

let marker = dest.appendingPathComponent("Check-" + UUID().uuidString)
try Data("Finder installation test".utf8).write(to: marker, options: .withoutOverwriting)
var seen = Set<String>()
func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success else { return nil }
    return result
}
func document(_ app: NSRunningApplication) -> String? {
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    guard let window = value(ax,kAXFocusedWindowAttribute) ?? value(ax,kAXMainWindowAttribute),
          CFGetTypeID(window) == AXUIElementGetTypeID() else { seen.insert("No window");return nil }
    let w = window as! AXUIElement
    let title = value(w,kAXTitleAttribute) as? String ?? "no title"
    seen.insert("window: " + title)
    if let raw = value(w,kAXDocumentAttribute) as? String, let url = URL(string: raw), url.isFileURL {
        return url.resolvingSymlinksInPath().path
    }
    // Finder often exposes no AXDocument. The unique marker is a sibling
    // of the intended copy and only exists in this empty task folder.
    var count = 0
    func visible(_ element: AXUIElement, _ depth: Int) -> Bool {
        count += 1
        if depth > 21 || count > 520 { return false }
        for key in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute, kAXFilenameAttribute] {
            if let text = value(element,key) as? String, text == marker.lastPathComponent { return true }
        }
        let children = value(element,kAXChildrenAttribute) as? [AXUIElement] ?? []
        return children.contains { visible($0, depth+1) }
    }
    return title == "Applications" && visible(w,0) ? dest.path : nil
}

let ws = NSWorkspace.shared
ws.activateFileViewerSelecting([marker])
let end = Date().addingTimeInterval(15)
var pasted = false
while Date() < end {
    RunLoop.current.run(until: Date().addingTimeInterval(0.18))
    guard let app = ws.frontmostApplication, app.bundleIdentifier == "com.apple.finder",
          document(app) == dest.path else { continue }
    let board = NSPasteboard.general
    board.clearContents()
    guard board.writeObjects([source as NSURL]), let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false),
          ws.frontmostApplication?.processIdentifier == app.processIdentifier, document(app) == dest.path,
          try manager.contentsOfDirectory(atPath: dest.path).allSatisfy({ $0 == ".DS_Store" || $0 == marker.lastPathComponent })
    else { stop("Finder target changed") }
    for event in [down, up] {
        event.flags = .maskCommand
        event.postToPid(app.processIdentifier)
    }
    pasted = true
    break
}
guard pasted else { stop("Could not establish Finder target \(seen), foreground \(ws.frontmostApplication?.bundleIdentifier ?? "-")") }
let deadline = Date().addingTimeInterval(50)
while Date() < deadline {
    if manager.fileExists(atPath: target.appendingPathComponent("Contents/MacOS/NearpaneHost").path) {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        check.arguments = ["--verify", "--deep", "--strict", target.path]
        check.standardError = FileHandle.nullDevice
        try check.run()
        check.waitUntilExit()
        if check.terminationStatus == 0 {
            try manager.removeItem(at: marker)
            print("Finder completed copy to exact isolated Applications folder")
            exit(0)
        }
    }
    Thread.sleep(forTimeInterval: 0.5)
}
stop("No complete signed Finder copy")
