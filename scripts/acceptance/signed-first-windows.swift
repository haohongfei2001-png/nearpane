// Disposable hosted Mac only. No window titles, contents, or screenshots.
import AppKit
import Foundation
import Darwin

let start = ProcessInfo.processInfo.systemUptime
var previous = Set<Int>()
while ProcessInfo.processInfo.systemUptime - start < 110 {
    autoreleasepool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { exit(3) }
        var current = Set<Int>()
        var added = [[String: Any]]()
        for window in windows {
            guard let number = window["kCGWindowNumber"] as? Int, let pid = window["kCGWindowOwnerPID"] as? Int32,
                  let frame = window["kCGWindowBounds"] as? [String: Any] else { exit(4) }
            current.insert(number)
            guard !previous.contains(number) else { continue }
            let app = NSRunningApplication(processIdentifier: pid)
            added.append(["id":number, "pid":Int(pid), "owner":window["kCGWindowOwnerName"] as? String ?? "",
                          "bundle":app?.bundleIdentifier ?? "", "bounds":frame, "layer":window["kCGWindowLayer"] ?? 0])
        }
        previous = current
        let sample: [String: Any] = ["time":ProcessInfo.processInfo.systemUptime-start, "new":added, "count":current.count]
        guard var data = try? JSONSerialization.data(withJSONObject:sample) else { exit(5) }
        data.append(10)
        FileHandle.standardOutput.write(data)
    }
    usleep(50000)
}
