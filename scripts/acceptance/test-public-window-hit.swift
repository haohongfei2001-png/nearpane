// Native regression for the public acceptance helper's real mouse-down target.
// Creates only temporary owned windows, posts no input, and reads no foreign text.
// Build with public-000-ui.swift and -D NEARPANE_PUBLIC_UI_LIBRARY.
import AppKit
import ApplicationServices
import QuartzCore
import Darwin

private struct HitFailure: Error { let message: String }

@MainActor private final class HitRegression: NSObject, NSApplicationDelegate {
    let output: URL, directory: URL, foreign: Bool
    var timer: Timer?, panel: NSPanel?, process: Process?
    var sequence = 0, seenSequence = 0
    var samples: [[String: Any]] = []

    init(output: URL, directory: URL, foreign: Bool) {
        self.output = output; self.directory = directory; self.foreign = foreign
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if foreign {
            let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.readForeignCommand() }
            }
            RunLoop.main.add(timer, forMode: .common); self.timer = timer
        } else { Task { await run() } }
    }

    private func json(_ path: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: path) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func save(_ value: [String: Any], to path: URL) throws {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .prettyPrinted]).write(to: path, options: .atomic)
    }

    private func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw HitFailure(message: message) }
    }

    private func wait(_ predicate: () -> Bool) async -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + 3
        while !predicate(), ProcessInfo.processInfo.systemUptime < end {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return predicate()
    }

    private func makePanel(frame: CGRect, level: Int) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.hasShadow = false
        panel.animationBehavior = .none
        panel.isOpaque = true; panel.backgroundColor = .systemBlue
        panel.level = NSWindow.Level(rawValue: level)
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if #available(macOS 15.0, *) { panel.collectionBehavior.insert(.canJoinAllApplications) }
        return panel
    }

    private func readForeignCommand() {
        guard let command = json(directory.appendingPathComponent("command.json")),
              let number = command["sequence"] as? Int, number != seenSequence,
              let mode = command["mode"] as? String else { return }
        seenSequence = number
        if mode == "quit" { panel?.orderOut(nil); panel?.close(); NSApp.terminate(nil); return }
        guard let frame = command["frame"] as? [Double], frame.count == 4 else { return }
        let rect = CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
        if panel == nil { panel = makePanel(frame: rect, level: 101) }
        guard let panel else { return }
        panel.ignoresMouseEvents = mode == "ignored"
        // A clear custom view does not promise click-through on every AppKit
        // version. Use explicit whole-window transparency for this case;
        // ignoresMouseEvents below separately tests an alpha-one rectangle.
        panel.alphaValue = mode == "transparent" ? 0 : 1
        panel.isOpaque = mode != "transparent"
        panel.backgroundColor = mode == "transparent" ? .clear : .systemPurple
        panel.contentView = NSView()
        panel.setFrame(rect, display: true)
        panel.orderFrontRegardless(); panel.displayIfNeeded(); CATransaction.flush()
        try? save(["sequence": number, "mode": mode, "pid": getpid(), "window": panel.windowNumber,
                   "alpha": panel.alphaValue, "ignoresMouseEvents": panel.ignoresMouseEvents],
                  to: directory.appendingPathComponent("foreign.json"))
    }

    private func command(_ mode: String, frame: CGRect) async throws -> UInt32 {
        sequence += 1
        try save(["sequence": sequence, "mode": mode,
                  "frame": [frame.minX, frame.minY, frame.width, frame.height]],
                 to: directory.appendingPathComponent("command.json"))
        try require(await wait { self.json(self.directory.appendingPathComponent("foreign.json"))?["sequence"] as? Int == self.sequence },
                    "Owned foreign process did not acknowledge its mode")
        let receipt = json(directory.appendingPathComponent("foreign.json"))
        guard let pid = receipt?["pid"] as? Int32, pid == process?.processIdentifier,
              let number = receipt?["window"] as? Int, number > 0 else {
            throw HitFailure(message: "Foreign fixture identity changed")
        }
        return UInt32(number)
    }

    // Observe from another process so AX requests never wait on this same
    // main thread that owns the test windows and serves their AX responses.
    private func observe(_ point: CGPoint) async throws -> PublicReleaseUI.PointHit {
        let path = directory.appendingPathComponent("point-" + UUID().uuidString + ".json")
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        reader.arguments = ["--point-hit", String(Double(point.x)), String(Double(point.y)), path.path]
        try reader.run()
        if !(await wait { !reader.isRunning }) {
            reader.terminate(); _ = await wait { !reader.isRunning }
            throw HitFailure(message: "Independent point reader timed out")
        }
        guard reader.terminationStatus == 0, let value = json(path) else {
            throw HitFailure(message: "Independent point reader did not produce a receipt")
        }
        return .init(windowNumber: (value["mouseDownWindowNumber"] as? NSNumber)?.uint32Value,
                     windowOwnerPID: (value["mouseDownWindowOwnerPID"] as? NSNumber)?.int32Value,
                     axOwnerPID: (value["axHitOwnerPID"] as? NSNumber)?.int32Value)
    }

    private func run() async {
        var failure: String?, secondary: NSPanel?
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        do {
            let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
            for (quartz, appKit) in [(CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 800)),
                                     (CGPoint(x: -800, y: -120), CGPoint(x: -800, y: 1020)),
                                     (CGPoint(x: 1700, y: 1400), CGPoint(x: 1700, y: -500))] {
                try require(PublicReleaseUI.appKitPoint(quartz, primaryFrame: primary) == appKit,
                            "Primary-origin transform broke a stacked or negative display")
            }
            try require(PublicReleaseUI.appKitPoint(CGPoint(x: CGFloat.nan, y: 0), primaryFrame: primary) == nil,
                        "Nonfinite point was accepted")
            try require(AXIsProcessTrusted(), "Native hit regression requires existing Accessibility access")
            guard let screen = NSScreen.screens.first else { throw HitFailure(message: "No live primary display") }
            let area = screen.visibleFrame
            let frame = CGRect(x: area.midX - 140, y: area.midY - 100, width: 280, height: 200)
            let target = makePanel(frame: frame, level: 100); panel = target
            let button = NSButton(title: "Owned hit target", target: nil, action: nil)
            button.frame = CGRect(x: 50, y: 80, width: 180, height: 40)
            button.setAccessibilityIdentifier("nearpane.owned-hit-regression")
            target.contentView?.addSubview(button)
            target.orderFrontRegardless(); target.displayIfNeeded(); CATransaction.flush()
            let number = UInt32(target.windowNumber)
            let point = CGPoint(x: frame.midX, y: screen.frame.maxY - frame.midY)
            let appKit = NSPoint(x: frame.midX, y: frame.midY)
            try require(await wait { NSWindow.windowNumber(at: appKit, belowWindowWithWindowNumber: 0) == Int(number) },
                        "Owned baseline target did not reach native hit-testing")
            let baseline = try await observe(point)
            try require(baseline.matches(number: number, pid: getpid()), "Owned baseline did not receive both target proofs")
            samples.append(["case": "baseline", "hit": baseline.fields])
            for incomplete in [
                PublicReleaseUI.PointHit(windowNumber: nil, windowOwnerPID: getpid(), axOwnerPID: getpid()),
                PublicReleaseUI.PointHit(windowNumber: number, windowOwnerPID: nil, axOwnerPID: getpid()),
                PublicReleaseUI.PointHit(windowNumber: number, windowOwnerPID: getpid(), axOwnerPID: nil),
                PublicReleaseUI.PointHit(windowNumber: number, windowOwnerPID: getpid() + 1, axOwnerPID: getpid()),
                PublicReleaseUI.PointHit(windowNumber: number, windowOwnerPID: getpid(), axOwnerPID: getpid() + 1)
            ] {
                try require(!incomplete.matches(number: number, pid: getpid()), "An incomplete or disagreeing target proof was accepted")
            }

            let child = Process(); process = child
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
            child.arguments = ["--foreign", directory.path]
            try child.run()
            for mode in ["opaque", "transparent", "ignored"] {
                let other = try await command(mode, frame: frame)
                if mode == "opaque" {
                    try require(await wait { NSWindow.windowNumber(at: appKit, belowWindowWithWindowNumber: 0) == Int(other) },
                                "Opaque foreign cover did not reach native hit-testing")
                }
                let hit = try await observe(point)
                let foreignRect = PublicReleaseUI.firstWindowAt(point)
                samples.append(["case": mode, "foreignPID": child.processIdentifier, "foreignWindow": other,
                    "hit": hit.fields, "acceptedOwnedTarget": hit.matches(number: number, pid: getpid()),
                    "foreignProperties": json(directory.appendingPathComponent("foreign.json")) ?? [:],
                    "independentNativeWindowNumber": NSWindow.windowNumber(at: appKit, belowWindowWithWindowNumber: 0),
                    "firstBoundingRectanglePID": foreignRect?[kCGWindowOwnerPID as String] ?? NSNull()])
                if mode == "opaque" {
                    try require(!hit.matches(number: number, pid: getpid()), "Foreign opaque cover was accepted")
                }
                // Record the two real system witnesses for transparent and
                // mouse-ignoring windows. Neither setting promises that AX
                // agrees with mouse delivery; disagreement stays a refusal.
                try require(!hit.matches(number: number, pid: child.processIdentifier), "Wrong PID was accepted")
                try require(!hit.matches(number: other, pid: getpid()), "Wrong window number was accepted")
            }
            sequence += 1
            try save(["sequence": sequence, "mode": "quit"], to: directory.appendingPathComponent("command.json"))
            try require(await wait { !child.isRunning }, "Foreign fixture did not close normally")
            let sibling = makePanel(frame: frame, level: 101); secondary = sibling
            sibling.orderFrontRegardless(); sibling.displayIfNeeded(); CATransaction.flush()
            try require(await wait { NSWindow.windowNumber(at: appKit, belowWindowWithWindowNumber: 0) == sibling.windowNumber },
                        "Same-process covering window was not observed")
            let siblingHit = try await observe(point)
            try require(!siblingHit.matches(number: number, pid: getpid()), "A different window in the same process was accepted")
            samples.append(["case": "same-process-cover", "hit": siblingHit.fields])
        } catch { failure = String(describing: error) }

        if let process, process.isRunning {
            sequence += 1
            try? save(["sequence": sequence, "mode": "quit"], to: directory.appendingPathComponent("command.json"))
            if !(await wait { !process.isRunning }) { process.terminate(); _ = await wait { !process.isRunning } }
        }
        secondary?.orderOut(nil); secondary?.close(); panel?.orderOut(nil); panel?.close()
        let clean = process?.isRunning != true && NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground
        let receipt: [String: Any] = ["status": failure == nil && clean ? "PASS" : "FAIL", "samples": samples,
            "error": failure as Any? ?? NSNull(), "cleanupComplete": clean, "inputEventsPosted": 0,
            "scope": "Owned native windows and one owned foreign process; no Host or user windows modified"]
        try? save(receipt, to: output)
        try? FileManager.default.removeItem(at: directory)
        exit(failure == nil && clean ? 0 : 1)
    }
}

@main @MainActor private enum HitRegressionMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.count == 4, args[0] == "--point-hit", let x = Double(args[1]), let y = Double(args[2]) {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let hit = PublicReleaseUI.pointHit(CGPoint(x: x, y: y))
            guard let data = try? JSONSerialization.data(withJSONObject: hit.fields, options: [.sortedKeys]) else { exit(2) }
            do { try data.write(to: URL(fileURLWithPath: args[3]), options: .atomic); exit(0) }
            catch { exit(2) }
        }
        guard args.count == 1 || (args.count == 2 && args[0] == "--foreign") else { exit(2) }
        let foreign = args.count == 2
        let directory = foreign ? URL(fileURLWithPath: args[1]) : FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-hit-" + UUID().uuidString)
        let output = foreign ? directory.appendingPathComponent("unused.json") : URL(fileURLWithPath: args[0])
        if !foreign {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let delegate = HitRegression(output: output, directory: directory, foreign: foreign)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
