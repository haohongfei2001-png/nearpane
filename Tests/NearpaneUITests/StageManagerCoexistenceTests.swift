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
        var observations: [[String: Any]] = []
        defer {
            let receipt: [String: Any] = [
                "schema": 1, "status": "OBSERVED", "sourceCommit": environment["NEARPANE_STAGE_MANAGER_SOURCE"] ?? "unknown",
                "scope": "Production EdgeWindowController; disposable content; real Stage Manager and application activation",
                "thumbnailClearance": "REQUIRES_VISUAL_REVIEW", "exactSystemThumbnailPlacement": "NOT_PROMISED",
                "samples": observations
            ]
            if let data = try? JSONSerialization.data(withJSONObject: receipt, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: output.appendingPathComponent("native-observations.json"), options: .atomic)
            }
        }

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
                    let application = try #require(NSRunningApplication(processIdentifier: pid))
                    #expect(application.activate(options: [.activateIgnoringOtherApps]))
                    pump(for: 1.2)
                    let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
                    #expect(frontmost == pid)
                    let name = (primaryOpen ? "main-open" : "sidebar-only") + "-" +
                        (auxiliary ? "auxiliary" : "join-all") + "-" + label
                    let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
                    let actual = rows.first { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == panel.windowNumber }
                    let picture = output.appendingPathComponent(name + ".png")
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", picture.path]
                    try capture.run()
                    capture.waitUntilExit()
                    #expect(capture.terminationStatus == 0 && FileManager.default.fileExists(atPath: picture.path))
                    observations.append([
                        "name": name, "primaryWindowOpen": primaryOpen, "auxiliary": auxiliary,
                        "activationPolicy": app.activationPolicy().rawValue,
                        "productionBehavior": productionBehavior.rawValue,
                        "observedBehavior": panel.collectionBehavior.rawValue,
                        "requestedPanelFrame": NSStringFromRect(controller.requestedFrame ?? .zero),
                        "actualPanelFrame": NSStringFromRect(panel.frame),
                        "appKitVisible": panel.isVisible, "windowServerVisible": actual != nil,
                        "windowServerPanel": actual ?? [:], "frontmostPID": frontmost ?? -1,
                        "targetPID": pid, "targetActivated": frontmost == pid,
                        "screenshot": picture.lastPathComponent,
                        "systemWindows": rows.filter {
                            ["Dock", "WindowManager"].contains($0[kCGWindowOwnerName as String] as? String ?? "")
                        }
                    ])
                }
            }
        }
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
