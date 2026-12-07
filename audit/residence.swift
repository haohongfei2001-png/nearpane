// The arguments are the unmodified Stable .app, an evidence directory, and a wall-time budget.
// Use only inside a fresh hosted macOS runner. The account owns all state used here.
import AppKit
import CoreGraphics
import Foundation

typealias Payload = [String: Any]

func monotonic() -> Double { ProcessInfo.processInfo.systemUptime }
func pause(_ seconds: Double) {
    if seconds > 0 { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
}
func canonical(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }
func json(_ payload: Payload) -> Data {
    // Every field is an ordinary JSON scalar, array, or object.
    try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
}
func save(_ name: String, _ value: Payload, inside directory: URL) throws {
    try json(value).write(to: directory.appendingPathComponent(name), options: .atomic)
}
func availableTarget(_ url: URL, bundleID: String) -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
        guard let actual = $0.bundleURL else { return false }
        return canonical(actual) == url && !$0.isTerminated
    }
}
func windowRows(_ pid: pid_t) -> [Payload] {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    let dictionaries = windows as? [NSDictionary] ?? []
    return dictionaries.compactMap { window in
        guard (window[kCGWindowOwnerPID] as? NSNumber)?.int32Value == pid,
              let bounds = window[kCGWindowBounds] as? NSDictionary else { return nil }
        return ["id": window[kCGWindowNumber] as? NSNumber ?? 0,
                "layer": window[kCGWindowLayer] as? NSNumber ?? 0,
                "alpha": window[kCGWindowAlpha] as? NSNumber ?? 0,
                "x": bounds["X"] as? NSNumber ?? 0, "y": bounds["Y"] as? NSNumber ?? 0,
                "width": bounds["Width"] as? NSNumber ?? 0, "height": bounds["Height"] as? NSNumber ?? 0]
    }
}
func run(_ executable: String, _ args: [String]) -> (Int32, String) {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = args
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    } catch { return (-1, error.localizedDescription) }
}
func resourceSample(_ pid: pid_t) -> Payload {
    let (code, value) = run("/bin/ps", ["-p", String(pid), "-o", "rss=,%cpu=,time="])
    let fields = value.split(whereSeparator: { $0.isWhitespace })
    guard code == 0, fields.count == 3, let rss = Int(fields[0]), let cpu = Double(fields[1]) else {
        return ["available": false]
    }
    return ["available": true, "rssKiB": rss, "cpuPercentPS": cpu, "cumulativeCPUTimePS": String(fields[2])]
}
func frontPID() -> pid_t { NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1 }
func screen(_ name: String, _ out: URL) -> Payload {
    let path = out.appendingPathComponent(name + ".png")
    guard CGPreflightScreenCaptureAccess() else { return ["status": "unavailable", "reason": "screen recording unavailable"] }
    let (code, message) = run("/usr/sbin/screencapture", ["-x", path.path])
    return ["status": code == 0 ? "captured" : "failed", "file": path.lastPathComponent, "exit": code, "diagnostic": message]
}
func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data((reason + "\n").utf8))
    exit(2)
}

let args = CommandLine.arguments
guard args.count == 4, let budget = Double(args[3]), budget.isFinite, budget > 0,
      ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
      ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted"
else { fail("Usage on an ephemeral GitHub-hosted macOS desktop: swift residence.swift <app> <new-output-dir> <seconds>") }
let target = canonical(URL(fileURLWithPath: args[1], isDirectory: true))
let out = URL(fileURLWithPath: args[2], isDirectory: true)
let source = "a1b712f2e72da91b042ff990adf2519bc446fd4c"
guard let bundle = Bundle(url: target), let bid = bundle.bundleIdentifier,
      bundle.object(forInfoDictionaryKey: "NearpaneReleasePreset") as? String == "0.0.8",
      bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == "128",
      bundle.object(forInfoDictionaryKey: "NearpaneSourceRevision") as? String == source
else { fail("Candidate metadata does not identify the frozen 0.0.8(128) Stable app.") }
let output = out.appendingPathComponent("events.jsonl")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
guard !FileManager.default.fileExists(atPath: output.path) else { fail("Choose a fresh output directory.") }
_ = FileManager.default.createFile(atPath: output.path, contents: Data())
let log = try FileHandle(forWritingTo: output)
let start = monotonic()
let deadline = start + budget
var hostPID: pid_t = -1
var firstReady: Double?
var lastAlive: Double?
var completed = 0
var misses = 0
var maxRSS = 0
func record(_ name: String, _ payload: Payload = [:]) {
    var row = payload
    row["event"] = name
    row["utc"] = ISO8601DateFormatter().string(from: Date())
    row["elapsedSeconds"] = monotonic() - start
    try? log.write(contentsOf: json(row) + Data([10]))
}
func summary(_ status: String) throws {
    let observed = firstReady.flatMap { first in lastAlive.map { max(0, $0 - first) } } ?? 0
    try save("summary.json", ["status": status, "source": source, "version": "0.0.8", "build": "128",
                              "os": ProcessInfo.processInfo.operatingSystemVersionString,
                              "architecture": run("/usr/bin/uname", ["-m"]).1,
                              "machineSession": "ephemeral GitHub-hosted desktop",
                              "scope": "Unmodified Stable candidate; repeated application open, app switching, hide/unhide and dwell in one native PID",
                              "requestedWallSeconds": budget, "wallSeconds": monotonic() - start,
                              "samePIDObservedSpanSeconds": observed, "pid": hostPID,
                              "completedRounds": completed, "unconfirmedObservations": misses,
                              "maxSampledHostRSSKiB": maxRSS], inside: out)
}
func snapshot(_ name: String, _ actual: NSRunningApplication) {
    let metrics = resourceSample(actual.processIdentifier)
    maxRSS = max(maxRSS, metrics["rssKiB"] as? Int ?? 0)
    record(name, ["pid": actual.processIdentifier, "isFront": frontPID() == actual.processIdentifier,
                  "hidden": actual.isHidden, "windows": windowRows(actual.processIdentifier), "resources": metrics])
    lastAlive = monotonic()
}
let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bid).filter { !$0.isTerminated }
guard existing.allSatisfy({ $0.bundleURL.map(canonical) == target }) else {
    try summary("BLOCKED_DIFFERENT_COPY_ALREADY_RUNNING")
    exit(2)
}
let launch = run("/usr/bin/open", ["-a", target.path])
record("launch_request", ["result": launch.0, "diagnostic": launch.1, "wasAlreadyRunning": !existing.isEmpty])
let startupDeadline = min(deadline, monotonic() + 15)
while availableTarget(target, bundleID: bid) == nil && monotonic() < startupDeadline { pause(0.05) }
guard let host = availableTarget(target, bundleID: bid) else {
    try summary("BLOCKED_LAUNCH")
    exit(2)
}
hostPID = host.processIdentifier
firstReady = monotonic()
snapshot("initial", host)
record("initial_desktop", screen("initial-desktop", out))
func transition(_ name: String, _ action: () -> (Int32, String), _ expected: () -> Bool) {
    let before = monotonic()
    let already = expected()
    let result = action()
    let stop = min(deadline, before + 5)
    while !host.isTerminated && !expected() && monotonic() < stop { pause(0.05) }
    let confirmed = expected() && !host.isTerminated
    var row: Payload = ["pid": hostPID, "round": completed + 1, "issued": result.0 == 0, "diagnostic": result.1,
                        "alreadyInObservedState": already, "confirmed": confirmed,
                        "hostVisibleWindows": windowRows(hostPID), "hostIsFront": frontPID() == hostPID, "hostHidden": host.isHidden]
    if !already && confirmed { row["requestToReadbackMilliseconds"] = (monotonic() - before) * 1000 }
    record(name, row)
    if !confirmed {
        if misses < 2 { record("unconfirmed_desktop", screen("unconfirmed-\(misses + 1)", out)) }
        misses += 1
    }
}
let finderID = "com.apple.finder"
while monotonic() < deadline && !host.isTerminated {
    let round = completed + 1
    transition("switch_to_finder", { run("/usr/bin/open", ["-b", finderID]) }) {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == finderID
    }
    if round.isMultiple(of: 2), monotonic() < deadline {
        transition("hide_host", { (host.hide() ? 0 : 1, "NSRunningApplication.hide") }) { host.isHidden }
    }
    if monotonic() >= deadline || host.isTerminated { break }
    // Alternating reads record whether a companion surface remains during ordinary foreground work.
    pause(min(Double([2, 7, 3, 5][(round - 1) % 4]), deadline - monotonic()))
    guard !host.isTerminated else { break }
    snapshot("foreground_away_dwell", host)
    if monotonic() >= deadline { break }
    transition("reopen_via_launchservices", { run("/usr/bin/open", ["-a", target.path]) }) {
        frontPID() == hostPID && !host.isHidden && !windowRows(hostPID).isEmpty
    }
    if round.isMultiple(of: 3), monotonic() < deadline {
        transition("repeat_open_already_visible", { run("/usr/bin/open", ["-a", target.path]) }) {
            frontPID() == hostPID && !host.isHidden && !windowRows(hostPID).isEmpty
        }
    }
    if host.isTerminated { break }
    snapshot("after_reopen", host)
    completed += 1
    if completed == 1 { record("reopened_desktop", screen("reopened-desktop", out)) }
    try summary("IN_PROGRESS")
    // Natural dwell; this is a residency duration, not input-active time.
    pause(min(Double([5, 2, 6, 10][(round - 1) % 4]), deadline - monotonic()))
}
if !host.isTerminated { snapshot("final", host) }
record("finish", ["samePIDStillRunning": !host.isTerminated])
try summary(host.isTerminated ? "HOST_EXITED" : (misses > 0 ? "COMPLETED_WITH_UNCONFIRMED_OBSERVATIONS" : "COMPLETED"))
try log.close()
