// Standalone platform observation, not Nearpane product acceptance.
// Build: xcrun swiftc -swift-version 6 -parse-as-library <this-file>
//   Sources/NearpaneUI/StageManagerPanelPlacement.swift
//   Sources/NearpaneUI/StageManagerThumbnailObservation.swift -o StageProbe
// Run:   StageProbe observe /absolute/path/to/new-results-directory
//        StageProbe observe-adjusted /absolute/path/to/new-results-directory
// Stage Manager must already be enabled. No system preferences or permissions
// are changed. Screenshots include only this probe's own opaque windows.
import AppKit
import CoreGraphics
import Darwin

private typealias Facts = [String: Any]
private struct ProbeError: Error { let message: String }

@MainActor private final class ProbePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@main struct StageManagerNativeObservation {
    @MainActor static func main() throws {
        let arguments = CommandLine.arguments
        if arguments.count == 5, arguments[1] == "target", let parent = Int32(arguments[4]) {
            try target(label: arguments[2], ready: URL(fileURLWithPath: arguments[3]), parent: parent)
        } else if arguments.count == 3, ["observe", "observe-adjusted"].contains(arguments[1]) {
            guard #available(macOS 15.0, *) else { throw ProbeError(message: "macOS 15 or newer is required.") }
            try observe(output: URL(fileURLWithPath: arguments[2], isDirectory: true),
                        coordinated: arguments[1] == "observe-adjusted")
        } else {
            throw ProbeError(message: "Use StageProbe observe /absolute/path/to/new-results-directory")
        }
    }

    private static func write(_ facts: Facts, to url: URL) throws {
        try JSONSerialization.data(withJSONObject: facts, options: [.prettyPrinted, .sortedKeys])
            .write(to: url, options: .atomic)
    }

    @MainActor private static func pump(_ interval: TimeInterval) {
        let end = Date().addingTimeInterval(interval)
        repeat {
            while let event = NSApp.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            RunLoop.current.run(until: min(end, Date().addingTimeInterval(0.02)))
        } while Date() < end
    }

    @MainActor private static func window(_ label: String, frame: NSRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = label
        window.backgroundColor = .white
        let text = NSTextField(labelWithString: label + "\nDisposable blank diagnostic window")
        text.textColor = .black
        text.frame = NSRect(x: 24, y: 24, width: max(1, frame.width - 48), height: 50)
        window.contentView?.addSubview(text)
        return window
    }

    @MainActor private static func target(label: String, ready: URL, parent: Int32) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let screen = NSScreen.main else { throw ProbeError(message: "No display is available.") }
        let frame = screen.visibleFrame
        let window = window("Stage diagnostic target " + label, frame: NSRect(
            x: frame.midX - 280, y: frame.midY - 190, width: 560, height: 380))
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        try write(["pid": getpid(), "windowNumber": window.windowNumber], to: ready)
        // If the observer is interrupted, these two disposable apps still exit.
        let deadline = Date().addingTimeInterval(180)
        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            if getppid() != parent || Date() > deadline { exit(0) }
        }
        withExtendedLifetime((window, timer)) { app.run() }
    }

    private static func bundle(label: String, at root: URL, runID: String) throws -> URL {
        let app = root.appendingPathComponent("Stage target " + label + ".app")
        let contents = app.appendingPathComponent("Contents")
        let binary = contents.appendingPathComponent("MacOS/StageProbe")
        try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL, to: binary)
        let info: Facts = ["CFBundleIdentifier": "com.holdsnow.stage-observation." + runID + "." + label.lowercased(),
            "CFBundleExecutable": "StageProbe", "CFBundleName": "Stage diagnostic " + label,
            "CFBundlePackageType": "APPL", "CFBundleVersion": "1", "CFBundleShortVersionString": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let seal = Process()
        seal.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        seal.arguments = ["--force", "--sign", "-", "--timestamp=none", app.path]
        seal.standardOutput = FileHandle.nullDevice
        seal.standardError = FileHandle.nullDevice
        try seal.run()
        seal.waitUntilExit()
        guard seal.terminationStatus == 0 else { throw ProbeError(message: "Could not seal a disposable target app.") }
        return binary
    }

    private static func bounds(_ row: Facts) -> CGRect? {
        guard let value = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
        return CGRect(dictionaryRepresentation: value as CFDictionary)
    }

    // Deliberately exclude kCGWindowName and all other apps' window dictionaries.
    private static func geometry(_ row: Facts) -> Facts {
        ["windowNumber": row[kCGWindowNumber as String] ?? NSNull(),
         "frame": bounds(row).map(NSStringFromRect) ?? "unavailable",
         "layer": row[kCGWindowLayer as String] ?? NSNull(),
         "alpha": row[kCGWindowAlpha as String] ?? NSNull()]
    }

    private static func captureOwnWindow(_ number: Int, to url: URL) -> Facts {
        guard CGPreflightScreenCaptureAccess() else {
            return ["status": "SKIPPED", "reason": "Existing screen capture access is unavailable; no request was made."]
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        task.arguments = ["-x", "-o", "-l", String(number), url.path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
            task.waitUntilExit()
            return ["status": task.terminationStatus == 0 ? "CAPTURED" : "FAILED",
                "exitStatus": task.terminationStatus, "file": url.lastPathComponent,
                "scope": "Own opaque diagnostic window only"]
        } catch { return ["status": "FAILED", "error": String(describing: error)] }
    }

    @available(macOS 15.0, *)
    @MainActor private static func observe(output: URL, coordinated: Bool) throws {
        let originalFrontmost = NSWorkspace.shared.frontmostApplication
        let app = NSApplication.shared
        let originalPolicy = app.activationPolicy()
        let runID = UUID().uuidString.lowercased()
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-stage-observation-" + runID)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        var children: [Process] = []
        var samples: [Facts] = []
        var report: Facts = ["schema": 1, "status": "INCOMPLETE", "observationOnly": true,
            "platform": ProcessInfo.processInfo.operatingSystemVersionString,
            "scope": "Standalone AppKit collection-behavior comparison; not product acceptance",
            "stageManagerSetting": "Preexisting; neither read nor modified by this probe",
            "thumbnailClearance": "Not determined from system-window geometry alone",
            "windowTitlesOrContentsFromOtherAppsRecorded": false,
            "screenCapturePreflight": CGPreflightScreenCaptureAccess(),
            "productionGeometryCoordination": coordinated]
        defer {
            app.windows.forEach { $0.close() }
            for child in children where child.isRunning { child.terminate() }
            let deadline = Date().addingTimeInterval(2)
            while children.contains(where: \.isRunning), Date() < deadline { pump(0.05) }
            for child in children where child.isRunning { _ = kill(child.processIdentifier, SIGKILL) }
            children.forEach { $0.waitUntilExit() }
            app.setActivationPolicy(originalPolicy)
            let restored = originalFrontmost?.activate(options: [.activateIgnoringOtherApps]) ?? false
            pump(0.2)
            report["cleanup"] = ["ownedTargetPIDs": children.map(\.processIdentifier),
                "allOwnedTargetsExited": children.allSatisfy { !$0.isRunning },
                "originalFrontmostActivationRequested": restored,
                "originalFrontmostRestored": NSWorkspace.shared.frontmostApplication?.processIdentifier == originalFrontmost?.processIdentifier]
            try? FileManager.default.removeItem(at: temporary)
            report["samples"] = samples
            try? write(report, to: output.appendingPathComponent("observations.json"))
        }
        do {
            var targets: [(label: String, app: NSRunningApplication, windowNumber: Int)] = []
            for label in ["A", "B"] {
                let binary = try bundle(label: label, at: temporary, runID: runID)
                let ready = temporary.appendingPathComponent(label + ".json")
                let child = Process()
                child.executableURL = binary
                child.arguments = ["target", label, ready.path, String(getpid())]
                child.standardOutput = FileHandle.nullDevice
                child.standardError = FileHandle.nullDevice
                try child.run()
                children.append(child)
                let deadline = Date().addingTimeInterval(6)
                while !FileManager.default.fileExists(atPath: ready.path), child.isRunning, Date() < deadline { pump(0.05) }
                let data = try Data(contentsOf: ready)
                guard let facts = try JSONSerialization.jsonObject(with: data) as? Facts,
                      let pid = (facts["pid"] as? NSNumber)?.int32Value, pid == child.processIdentifier,
                      let number = facts["windowNumber"] as? Int,
                      let running = NSRunningApplication(processIdentifier: pid) else {
                    throw ProbeError(message: "A disposable target did not create its own window.")
                }
                targets.append((label, running, number))
            }
            guard let screen = NSScreen.main else { throw ProbeError(message: "No display is available.") }
            let safe = screen.visibleFrame
            report["displayFrame"] = NSStringFromRect(screen.frame)
            report["displayVisibleFrame"] = NSStringFromRect(safe)
            let initialRows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Facts] ?? []
            let initialSystem = initialRows.filter { $0[kCGWindowOwnerName as String] as? String == "WindowManager" }
            let systemRects = initialSystem.compactMap(bounds)
            let rightCount = systemRects.filter { $0.midX > screen.frame.midX }.count
            let leftCount = systemRects.count - rightCount
            let observeRight = rightCount > leftCount
            report["observedEdge"] = observeRight ? "right" : "left"
            report["initialWindowManagerWindows"] = initialSystem.map(geometry)
            for primaryOpen in [false, true] {
                app.setActivationPolicy(primaryOpen ? .regular : .accessory)
                let primary = primaryOpen ? window("Stage diagnostic primary window", frame: NSRect(
                    x: safe.midX - 260, y: safe.midY - 180, width: 520, height: 360)) : nil
                primary?.makeKeyAndOrderFront(nil)
                defer { primary?.close() }
                for auxiliary in (coordinated ? [false] : [false, true]) {
                    let height = min(320, safe.height * 0.4)
                    let requested = NSRect(x: observeRight ? safe.maxX - 248 : safe.minX + 8,
                        y: safe.maxY - height - 8, width: 240, height: height)
                    let menuBarTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
                    func desiredFrame() -> CGRect {
                        coordinated ? StageManagerPanelPlacement.frame(requested, in: safe,
                            avoiding: StageManagerThumbnailObservation.read(menuBarScreenTop: menuBarTop),
                            horizontal: false) : requested
                    }
                    let panel = ProbePanel(contentRect: desiredFrame(), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
                    defer { panel.close() }
                    panel.animationBehavior = .none
                    panel.title = ""
                    panel.titleVisibility = .hidden
                    panel.titlebarAppearsTransparent = true
                    panel.isOpaque = false
                    panel.backgroundColor = .clear
                    panel.hasShadow = true
                    panel.level = .floating
                    panel.isFloatingPanel = true
                    panel.hidesOnDeactivate = false
                    panel.becomesKeyOnlyIfNeeded = true
                    panel.isReleasedWhenClosed = false
                    panel.isMovable = false
                    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone, .transient, .ignoresCycle]
                    panel.collectionBehavior.insert(auxiliary ? .auxiliary : .canJoinAllApplications)
                    // Opaque disposable content prevents behind-window user content from entering screenshots.
                    let content = NSView(frame: NSRect(origin: .zero, size: requested.size))
                    content.wantsLayer = true
                    content.layer?.backgroundColor = NSColor.white.cgColor
                    let text = NSTextField(labelWithString: "Disposable edge panel\n" + (auxiliary ? "auxiliary" : "joinAllApplications"))
                    text.textColor = .black
                    text.frame = NSRect(x: 16, y: requested.height - 70, width: requested.width - 32, height: 50)
                    content.addSubview(text)
                    panel.contentView = content
                    panel.orderFrontRegardless()
                    app.activate(ignoringOtherApps: true)
                    pump(0.4)
                    for target in targets {
                        app.activate()
                        pump(0.2)
                        app.yieldActivation(to: target.app)
                        let accepted = target.app.activate(from: .current, options: [.activateAllWindows])
                        pump(1.2)
                        if coordinated {
                            panel.setFrame(desiredFrame(), display: false)
                            pump(0.2)
                        }
                        let name = (primaryOpen ? "main-open" : "sidebar-only") + "-" +
                            (coordinated ? "coordinated" : auxiliary ? "auxiliary" : "join-all") + "-" + target.label
                        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [Facts] ?? []
                        let own = rows.first { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == panel.windowNumber
                            && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() }
                        let system = rows.filter { $0[kCGWindowOwnerName as String] as? String == "WindowManager" }
                        var sample: Facts = ["name": name, "primaryWindowOpen": primaryOpen, "auxiliary": auxiliary,
                            "activationPolicy": app.activationPolicy().rawValue, "collectionBehavior": panel.collectionBehavior.rawValue,
                            "requestedPanelFrame": NSStringFromRect(requested), "appKitPanelFrame": NSStringFromRect(panel.frame),
                            "appKitVisible": panel.isVisible, "windowServerVisible": own != nil,
                            "appKitOcclusionVisible": panel.occlusionState.contains(.visible),
                            "targetActivationRequested": accepted,
                            "targetTerminated": target.app.isTerminated,
                            "targetProcessAlive": kill(target.app.processIdentifier, 0) == 0,
                            "targetActivated": NSWorkspace.shared.frontmostApplication?.processIdentifier == target.app.processIdentifier,
                            "windowServerPanel": own.map(geometry) ?? [:], "windowManagerWindows": system.map(geometry)]
                        if let panelBounds = own.flatMap(bounds) {
                            sample["intersectingWindowManagerWindows"] = system.filter {
                                bounds($0).map { !$0.intersection(panelBounds).isEmpty } ?? false
                            }.map(geometry)
                        }
                        if own != nil { sample["panelCapture"] = captureOwnWindow(panel.windowNumber,
                            to: output.appendingPathComponent(name + "-panel.png")) }
                        sample["targetCapture"] = captureOwnWindow(target.windowNumber,
                            to: output.appendingPathComponent(name + "-target.png"))
                        samples.append(sample)
                        try write(["status": "OBSERVING", "samples": samples], to: output.appendingPathComponent("samples.json"))
                    }
                }
            }
            report["status"] = "OBSERVED"
        } catch { report["status"] = "FAIL"; report["error"] = String(describing: error) }
    }
}
