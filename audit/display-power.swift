import AppKit
import ApplicationServices
import Foundation

// Measure display power on the disposable runner. A successful pmset exit alone
// establishes neither a sleep transition nor app recovery.
guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
      ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
      CommandLine.arguments.count == 3 else { exit(2) }
let appURL = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
let out = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let identity = ProcessInfo.processInfo.environment
guard let candidate = Bundle(url: appURL) else { exit(2) }
if let source = identity["USAGE_SOURCE"], let version = identity["USAGE_VERSION"], let build = identity["USAGE_BUILD"] {
    guard candidate.object(forInfoDictionaryKey: "CFBundleVersion") as? String == build,
          candidate.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
          candidate.object(forInfoDictionaryKey: "NearpaneSourceRevision") as? String == source else { exit(2) }
} else {
    guard candidate.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "128",
          candidate.object(forInfoDictionaryKey: "NearpaneStageEngineSourceRevision") as? String == "a1b712f2e72da91b042ff990adf2519bc446fd4c" else { exit(2) }
}
func running() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.resolvingSymlinksInPath() == appURL && !$0.isTerminated }
}
guard running().count == 1, let host = running().first else { exit(3) }
let pid = host.processIdentifier
let screen = CGMainDisplayID()
var events: [[String: Any]] = []
var powerSamples: [[String: Any]] = []
let start = ProcessInfo.processInfo.systemUptime
func age() -> Double { ProcessInfo.processInfo.systemUptime - start }
func sample() -> Bool {
    let asleep = CGDisplayIsAsleep(screen) != 0
    powerSamples.append(["t":age(), "asleep":asleep, "active":CGDisplayIsActive(screen) != 0])
    return asleep
}
func wait(_ seconds: Double, until predicate: () -> Bool) -> Bool {
    let end = age() + seconds
    while age() < end {
        if predicate() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    }
    return predicate()
}
func panels() -> [[String: Any]] {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
    return list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == pid }.map { window in
        ["id":window[kCGWindowNumber as String] ?? -1, "layer":window[kCGWindowLayer as String] ?? -1, "bounds":window[kCGWindowBounds as String] ?? [:]]
    }
}
@discardableResult func command(_ path: String, _ arguments: [String]) -> Int32 {
    let task = Process(); task.executableURL = URL(fileURLWithPath:path); task.arguments = arguments
    do { try task.run(); task.waitUntilExit(); return task.terminationStatus } catch { return -1 }
}
let center = NSWorkspace.shared.notificationCenter
let tokens = [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification].map { name in
    center.addObserver(forName: name, object: nil, queue: .main) { _ in events.append(["t":age(),"name":name.rawValue]) }
}
let before = panels()
let beforeCapture = command("/usr/sbin/screencapture", ["-x",out.appendingPathComponent("before-sleep.png").path])
let initialSleep = sample()
let sleepExit = command("/usr/bin/pmset", ["displaysleepnow"])
let slept = wait(10, until: { sample() })
let wake = Process()
wake.executableURL = URL(fileURLWithPath:"/usr/bin/caffeinate")
wake.arguments = ["-u", "-t", "4"]
try? wake.run()
let awake = wait(12, until: { !sample() })
RunLoop.current.run(until: Date().addingTimeInterval(2))
let after = panels()
let screenshotExit = command("/usr/sbin/screencapture", ["-x",out.appendingPathComponent("after-wake.png").path])
let sameProcess = running().contains { $0.processIdentifier == pid }
let powered = !initialSleep && slept && awake
let status = powered ? "DISPLAY_TRANSITION_OBSERVED" : "DISPLAY_SLEEP_NOT_VERIFIED"
let result: [String:Any] = ["status":status, "beforeCaptureExit":beforeCapture, "startUptime":start, "scope":"Display idle/wake only. Whole-machine sleep, lock and unlock are separate.", "pid":pid, "screen":screen, "initiallyAsleep":initialSleep, "sleepRequestExit":sleepExit, "sampledAsleep":slept, "sampledAwakeAfterRequest":awake, "sameProcess":sameProcess, "beforeWindows":before, "afterWindows":after, "notifications":events, "powerSamples":powerSamples, "screenshotExit":screenshotExit, "elapsedSeconds":age()]
try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("result.json"),options:.atomic)
tokens.forEach { center.removeObserver($0) }
