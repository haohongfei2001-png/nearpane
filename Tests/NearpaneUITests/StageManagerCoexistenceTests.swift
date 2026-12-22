import AppKit
import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

/// Opt-in observation on the disposable macOS runner. This uses the production
/// panel, real application activation and real system thumbnails. It deliberately
/// does not infer thumbnail clearance from window collection flags.
@MainActor struct StageManagerCoexistenceTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_STAGE_MANAGER_NATIVE"] == "1"))
    func observeActualPanelAcrossStageManagerApplications() async throws {
        let environment = ProcessInfo.processInfo.environment
        let output = URL(fileURLWithPath: try #require(environment["NEARPANE_STAGE_MANAGER_OUTPUT"]))
        var receipt = StageManagerObservationReceipt(output: output,
            sourceCommit: environment["NEARPANE_STAGE_MANAGER_SOURCE"] ?? "unknown")
        try receipt.write()
        defer {
            do { try receipt.write() }
            catch { Issue.record(error, "Could not preserve the partial Stage Manager observation") }
        }
        let targetsURL = output.appendingPathComponent("targets.json")
        let targets = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: targetsURL)) as? [[String: Any]])
        let app = NSApplication.shared
        let initialPolicy = app.activationPolicy()
        defer { _ = app.setActivationPolicy(initialPolicy) }

        let root = output.appendingPathComponent("isolated-notebook", isDirectory: true)
        let modules = EmbeddedModules(support: root, testSession: root)
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.manifests.map {
            .init(id: $0.id, enabled: $0.id == BuiltinCatalog.memo)
        }
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        await host.start()
        defer { host.stop() }
        _ = modules.notebook.updateContinuousText("Stage Manager coexistence\n\nThis is disposable fixture text.\n\nThe system thumbnails and the Nearpane panel are real native windows.\n\nNo user documents are opened.")
        let screen = try #require(SystemScreens.geometry().first)
        var settings = DisplaySettings()
        settings.edge = .left
        await host.setDisplaySettings(settings, id: screen.id)
        for primaryOpen in [false, true] {
            _ = app.setActivationPolicy(primaryOpen ? .regular : .accessory)
            let primary = NSWindow(contentRect: NSRect(x: screen.visibleFrame.x + 300, y: screen.visibleFrame.y + 150,
                width: 520, height: 360), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            primary.isReleasedWhenClosed = false
            primary.title = "Nearpane coexistence fixture main window"
            if primaryOpen { primary.makeKeyAndOrderFront(nil) }
            defer { primary.close() }

            for auxiliary in [false, true] {
                let controller = EdgeWindowController(host: host, modules: modules)
                defer { controller.close() }
                let panel = try #require(controller.window)
                let productionBehavior = panel.collectionBehavior
                if auxiliary {
                    var behavior = productionBehavior
                    behavior.remove(.canJoinAllApplications)
                    behavior.remove(.primary)
                    behavior.insert([.auxiliary, .fullScreenNone])
                    panel.collectionBehavior = behavior
                }
                controller.place(on: screen, primary: screen.id, content: .toolsOnly)
                controller.presentIfNeeded()
                app.activate(ignoringOtherApps: true)
                pump(for: 0.5)
                for target in targets {
                    let pid = try #require((target["pid"] as? NSNumber)?.int32Value)
                    let label = try #require(target["label"] as? String)
                    let name = (primaryOpen ? "main-open" : "sidebar-only") + "-" +
                        (auxiliary ? "auxiliary" : "join-all") + "-" + label
                    let appURL = URL(fileURLWithPath: try #require(target["appPath"] as? String)).resolvingSymlinksInPath()
                    let bundleID = try #require(target["bundleIdentifier"] as? String)
                    let application = try #require(NSRunningApplication(processIdentifier: pid))
                    func owns(_ candidate: NSRunningApplication) -> Bool {
                        candidate.bundleIdentifier == bundleID &&
                            candidate.bundleURL?.resolvingSymlinksInPath().path == appURL.path
                    }
                    try #require(owns(application) && Bundle(url: appURL)?.bundleIdentifier == bundleID,
                                 "The original target must still belong to the driver-created bundle")
                    let previousPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                        .map(\.processIdentifier))
                    var activation: [String: Any] = ["name": name, "requestedPID": pid,
                        "appPath": appURL.path, "bundleIdentifier": bundleID,
                        "method": "NSWorkspace.openApplication"]
                    let open = NSWorkspace.OpenConfiguration()
                    open.activates = true
                    open.addsToRecentItems = false
                    open.promptsUserIfNeeded = false
                    open.createsNewApplicationInstance = false
                    open.allowsRunningApplicationSubstitution = false
                    let activated: NSRunningApplication
                    do {
                        // Launch Services coordinates the handoff even when the test
                        // host is in the background after activating the first target.
                        activated = try await NSWorkspace.shared.openApplication(at: appURL, configuration: open)
                    } catch {
                        activation["error"] = String(describing: error)
                        receipt.activationAttempts.append(activation)
                        try receipt.write()
                        throw error
                    }
                    let identityConfirmed = activated.processIdentifier == pid && owns(activated)
                    activation["returnedPID"] = activated.processIdentifier
                    activation["returnedBundleIdentifier"] = activated.bundleIdentifier ?? "unknown"
                    activation["returnedAppPath"] = activated.bundleURL?.path ?? "unknown"
                    activation["identityConfirmed"] = identityConfirmed
                    if activated.processIdentifier != pid, owns(activated), !previousPIDs.contains(activated.processIdentifier) {
                        // Never adopt an accidentally launched replacement. Only this
                        // newly observed process in our exact temporary bundle is ours.
                        activation["unexpectedOwnedProcessTerminateRequested"] = activated.terminate()
                        let deadline = Date().addingTimeInterval(2)
                        while !activated.isTerminated && Date() < deadline { pump(for: 0.03) }
                        if !activated.isTerminated {
                            activation["unexpectedOwnedProcessForceTerminateRequested"] = activated.forceTerminate()
                            let forceDeadline = Date().addingTimeInterval(2)
                            while !activated.isTerminated && Date() < forceDeadline { pump(for: 0.03) }
                        }
                        activation["unexpectedOwnedProcessTerminated"] = activated.isTerminated
                    }
                    receipt.activationAttempts.append(activation)
                    try receipt.write()
                    try #require(identityConfirmed, "Activation must return the original target PID and bundle")
                    pump(for: 1.2)
                    let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
                    #expect(frontmost == pid)
                    let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
                    let actual = rows.first { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == panel.windowNumber }
                    let picture = output.appendingPathComponent(name + ".png")
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", picture.path]
                    try capture.run()
                    capture.waitUntilExit()
                    let screenshotCaptured = capture.terminationStatus == 0 && FileManager.default.fileExists(atPath: picture.path)
                    #expect(screenshotCaptured)
                    receipt.samples.append([
                        "name": name, "primaryWindowOpen": primaryOpen, "auxiliary": auxiliary,
                        "activationPolicy": app.activationPolicy().rawValue,
                        "productionBehavior": productionBehavior.rawValue,
                        "observedBehavior": panel.collectionBehavior.rawValue,
                        "requestedPanelFrame": NSStringFromRect(controller.requestedFrame ?? .zero),
                        "actualPanelFrame": NSStringFromRect(panel.frame),
                        "appKitVisible": panel.isVisible, "windowServerVisible": actual != nil,
                        "windowServerPanel": actual ?? [:], "frontmostPID": frontmost ?? -1,
                        "targetPID": pid, "targetActivated": frontmost == pid,
                        "activationIdentityConfirmed": identityConfirmed,
                        "screenshot": picture.lastPathComponent, "screenshotCaptured": screenshotCaptured,
                        "systemWindows": rows.filter {
                            ["Dock", "WindowManager"].contains($0[kCGWindowOwnerName as String] as? String ?? "")
                        }
                    ])
                    try receipt.write()
                    // Keep the original A/B observation, then measure the same
                    // target with actual notebook content on the production panel.
                    let expanded = try expandedNotebook(controller: controller, screen: screen,
                        pid: pid, picture: output.appendingPathComponent(name + "-notebook.png"))
                    receipt.samples[receipt.samples.count - 1]["expandedNotebook"] = expanded
                    try receipt.write()
                    #expect(expanded["editorVisible"] as? Bool == true)
                    #expect(expanded["sameForeground"] as? Bool == true)
                    #expect(expanded["windowServerVisible"] as? Bool == true)
                    #expect(expanded["screenshotCaptured"] as? Bool == true)
                    #expect(expanded["clearanceViolations"] as? Int == 0)
                }
            }
        }
        receipt.completed = true
    }

    private func expandedNotebook(controller: EdgeWindowController, screen: ScreenGeometry,
                                  pid: pid_t, picture: URL) throws -> [String: Any] {
        let panel = try #require(controller.window)
        let content = try #require(panel.contentView)
        let top = try #require(NSScreen.screens.first?.frame.maxY)
        let before = try #require(StageManagerThumbnailObservation.read(menuBarScreenTop: top))
        controller.nativeStageThumbnailFrames = before
        controller.domainSelection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        defer {
            controller.domainSelection.closeDomain()
            controller.nativeStageThumbnailFrames = []
            controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        }
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        controller.presentIfNeeded()
        func containsPaper(_ view: NSView) -> Bool {
            if let paper = view as? NSTextView, !paper.isHiddenOrHasHiddenAncestor,
               !paper.visibleRect.isEmpty, paper.string.contains("Stage Manager coexistence") { return true }
            return view.subviews.contains { containsPaper($0) }
        }
        let deadline = Date().addingTimeInterval(2)
        repeat {
            content.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            if containsPaper(content) { break }
            pump(for: 0.03)
        } while Date() < deadline
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", picture.path]
        try capture.run()
        capture.waitUntilExit()
        let rows = try #require(CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]])
        let after = StageManagerThumbnailObservation.frames(in: rows, menuBarScreenTop: top)
        let visible = try #require(NSScreen.screens.first?.visibleFrame)
        let candidates = after.filter { frame in
            frame.width <= visible.width / 4 && frame.height <= visible.height / 2 &&
            visible.contains(CGPoint(x: frame.midX, y: frame.midY)) &&
            (frame.maxX <= visible.minX + visible.width / 4 || frame.minX >= visible.maxX - visible.width / 4)
        }
        let gap = CGFloat(DesktopWorkArea.avoidanceClearance)
        let forbidden = panel.frame.insetBy(dx: -gap, dy: -gap)
        let violations = candidates.filter { !$0.intersection(forbidden).isEmpty }
        let windowVisible = rows.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == panel.windowNumber }
        return ["editorVisible": panel.isVisible && containsPaper(content),
                "sameForeground": NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                "windowServerVisible": windowVisible, "actualPanelFrame": NSStringFromRect(panel.frame),
                "thumbnailFrames": candidates.map { NSStringFromRect($0) },
                "clearancePoints": Double(gap), "clearanceViolations": violations.count,
                "clearanceObserved": !candidates.isEmpty && violations.isEmpty,
                "screenshot": picture.lastPathComponent,
                "screenshotCaptured": capture.terminationStatus == 0 && NSImage(contentsOf: picture) != nil]
    }

    @Test func nonFiniteWindowDiagnosticsRemainExplicitAndJSONSafe() throws {
        let input: [String: Any] = ["window": ["bounds": ["X": Double.infinity,
            "Y": -Double.infinity, "Width": Double.nan, "Height": 120.5]],
            "visible": true, "pid": 123, "names": ["A", "B"]]
        var diagnostics: [[String: String]] = []
        let encoded = StageManagerObservationReceipt.jsonSafe(input, path: "", diagnostics: &diagnostics)
        #expect(JSONSerialization.isValidJSONObject(encoded))
        let data = try JSONSerialization.data(withJSONObject: encoded)
        let decoded = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(decoded["visible"] as? Bool == true && decoded["pid"] as? Int == 123)
        let window = try #require(decoded["window"] as? [String: Any])
        let bounds = try #require(window["bounds"] as? [String: Any])
        #expect(bounds["Height"] as? Double == 120.5)
        #expect((bounds["X"] as? [String: String])?["nonFiniteNumber"] == "+Infinity")
        #expect((bounds["Y"] as? [String: String])?["nonFiniteNumber"] == "-Infinity")
        #expect((bounds["Width"] as? [String: String])?["nonFiniteNumber"] == "NaN")
        #expect(Set(diagnostics.compactMap { $0["path"] }) ==
                Set(["/window/bounds/X", "/window/bounds/Y", "/window/bounds/Width"]))
        #expect(diagnostics.allSatisfy { !($0["originalType"] ?? "").isEmpty && $0["objCType"] == "d" })
    }

    @Test func partialObservationIsReadableAndCannotBecomeACompleteExperiment() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var receipt = StageManagerObservationReceipt(output: directory, sourceCommit: "fixture")
        let sample: [String: Any] = ["name": "first", "targetActivated": true,
            "activationIdentityConfirmed": true, "screenshotCaptured": true,
            "systemWindows": [["bounds": ["X": Double.infinity]]]]
        receipt.samples.append(sample)
        try receipt.write()
        let partial = try #require(JSONSerialization.jsonObject(with:
            Data(contentsOf: directory.appendingPathComponent("native-observations.json"))) as? [String: Any])
        #expect(partial["status"] as? String == "INCOMPLETE")
        #expect((partial["samples"] as? [[String: Any]])?.count == 1)
        let diagnostics = try #require(partial["nonFiniteDiagnostics"] as? [[String: String]])
        #expect(diagnostics.first?["path"] == "/samples/0/systemWindows/0/bounds/X")
        receipt.completed = true
        #expect(receipt.status == "FAIL") // A partial or failed frontmost observation never passes.
        receipt.samples = Array(repeating: sample, count: 8)
        receipt.samples[7]["targetActivated"] = false
        #expect(receipt.status == "FAIL")
        receipt.samples[7]["targetActivated"] = true
        #expect(receipt.status == "OBSERVED")
    }

    private func pump(for interval: TimeInterval) {
        let end = Date().addingTimeInterval(interval)
        repeat {
            while let event = NSApp.nextEvent(matching: .any, until: Date(), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            RunLoop.current.run(until: min(end, Date().addingTimeInterval(0.03)))
        } while Date() < end
    }
}

/// Receipt encoding is confined to diagnostic WindowServer data. Non-finite
/// values are evidence, not usable geometry; keep their path and type instead
/// of replacing them with zero or letting NSJSONSerialization raise an exception.
private struct StageManagerObservationReceipt {
    let output: URL
    let sourceCommit: String
    var samples: [[String: Any]] = []
    var activationAttempts: [[String: Any]] = []
    var completed = false

    var status: String {
        guard completed else { return "INCOMPLETE" }
        return samples.count == 8 && samples.allSatisfy {
            $0["targetActivated"] as? Bool == true && $0["activationIdentityConfirmed"] as? Bool == true &&
                $0["screenshotCaptured"] as? Bool == true
        } ? "OBSERVED" : "FAIL"
    }

    func write() throws {
        let raw: [String: Any] = [
            "schema": 2, "status": status, "sourceCommit": sourceCommit,
            "scope": "Production EdgeWindowController; disposable content; real Stage Manager and application activation",
            "thumbnailClearance": "REQUIRES_VISUAL_REVIEW", "exactSystemThumbnailPlacement": "NOT_PROMISED",
            "samples": samples, "activationAttempts": activationAttempts
        ]
        var diagnostics: [[String: String]] = []
        var receipt = Self.jsonSafe(raw, path: "", diagnostics: &diagnostics) as! [String: Any]
        receipt["nonFiniteDiagnostics"] = diagnostics
        guard JSONSerialization.isValidJSONObject(receipt) else {
            throw CocoaError(.propertyListWriteInvalid)
        }
        let data = try JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: output.appendingPathComponent("native-observations.json"), options: .atomic)
    }

    static func jsonSafe(_ value: Any, path: String, diagnostics: inout [[String: String]]) -> Any {
        if let number = value as? NSNumber, !number.doubleValue.isFinite {
            let token = number.doubleValue.isNaN ? "NaN" : (number.doubleValue > 0 ? "+Infinity" : "-Infinity")
            let type = String(reflecting: Swift.type(of: value))
            let objCType = String(cString: number.objCType)
            diagnostics.append(["path": path, "value": token, "originalType": type, "objCType": objCType])
            return ["nonFiniteNumber": token, "originalType": type, "objCType": objCType]
        }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for key in dictionary.keys.sorted() {
                let component = key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
                result[key] = jsonSafe(dictionary[key]!, path: path + "/" + component, diagnostics: &diagnostics)
            }
            return result
        }
        if let array = value as? [Any] {
            return array.enumerated().map { index, item in
                jsonSafe(item, path: path + "/" + String(index), diagnostics: &diagnostics)
            }
        }
        return value
    }
}
