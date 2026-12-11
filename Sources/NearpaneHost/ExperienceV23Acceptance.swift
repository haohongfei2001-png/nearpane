#if DEBUG && canImport(RiftletCore)
import AppKit
import CryptoKit
import Foundation
import ImageIO
import ScreenCaptureKit
import NearpaneCore
import NearpaneUI
import RiftletCore
import RiftletCapture

/// Executable-bound disposable profile, real production board, owned fixture pixels.
@MainActor enum ExperienceV23Acceptance {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
    private struct TargetManifest: Decodable {
        struct Window: Decodable {
            let index: Int
            let windowID: Int
            let ownerPID: Int32
            let visible: Bool
            let frame: [Double]
            let scale: Double
            let displayID: UInt32
            let level: Int
            var rect: CGRect { CGRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]) }
        }
        let nonce: String
        let pid: Int32
        let command: String
        let windows: [Window]
        let backdrops: [Window]
    }
    private struct AnimationFrame: Sendable {
        let file: String
        let elapsedMS: Double
        let sha256: String
        var receipt: [String: Any] {
            ["file": file, "method": "WindowServer SCScreenshotManager", "elapsedMS": elapsedMS, "sha256": sha256]
        }
    }
    static func run(session: NativeAcceptanceSession, host: HostSession, modules: EmbeddedModules, mainWindow: NSWindow) async throws {
        guard ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V23"] == session.directory.lastPathComponent,
              let screen = SystemScreens.geometry().first, let nativeScreen = NSScreen.screens.first else { throw Failure("Isolated fixture/display missing") }
        let output = session.directory.appendingPathComponent("experience-v23")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let library = session.support.appendingPathComponent("Riftlet")
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        guard let targetPath = ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_TARGETS"] else {
            throw Failure("Independent target manifest missing")
        }
        let targetURL = URL(fileURLWithPath: targetPath)
        var pictures: [[String: Any]] = [], checks: [[String: Any]] = [], targets: [NSWindow] = []
        var positiveControl: ExperienceV23DesktopPrivacy.PositiveControl?
        var privacyScope: ExperienceV23DesktopPrivacy.Scope?
        let edge = EdgeWindowController(host: host, modules: modules), pointer = NSEvent.mouseLocation
        defer {
            edge.hide(); edge.close(); targets.forEach { $0.close() }
            CGWarpMouseCursorPosition(CGPoint(x: pointer.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - pointer.y))
        }
        func receipt(_ status: String, error: String? = nil) {
            var value: [String: Any] = ["schema": 1, "status": status, "checks": checks, "pictures": pictures,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "capturePermission": CGPreflightScreenCaptureAccess(), "moduleScope": ["screenshots", "lyrics"],
                "nativeUI": "Production EdgeWindowController/TraySurface; CGEvent desktop routing with observed delivery; independent-process windows; raw WindowServer images",
                "playbackScope": "Authored lyric fixture, not real-player or online-content qualification",
                "feedbackScope": "Real default-setting persistence failure in the nonce-owned profile produces generalIssue; native geometry/pixels and physical entry/cancel input are checked. This is not the signed-app attachment-error qualification.",
                "countdownScope": "Production entry uses delay=0; countdown cancellation is covered by controller component tests, not claimed as native runtime verification",
                "fullScreenPrivacy": "Independent-process opaque covers; foreign visible surfaces rejected; bounded authenticated menu bars and fresh all-zero-alpha proofs for the exact live Apple Screenshot overlay are the only system exceptions; screen captures checked before and after",
                "visualReview": "Native cancel-cover keyframes and hover highlights require visual review; frame counts and hashes alone do not qualify their appearance or motion",
                "profile": "Disposable NativeAcceptanceSession only; installed app and user profile untouched"]
            if let error { value["error"] = error }
            if let positiveControl { value["nativeCapturePositiveControl"] = positiveControl.receipt }
            if let privacyScope { value["desktopPrivacy"] = privacyScope.receipt }
            if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? bytes.write(to: output.appendingPathComponent("receipt.json"), options: .atomic)
            }
        }
        func require(_ name: String, _ passed: Bool, detail: [String: Any] = [:]) throws {
            checks.append(["name": name, "passed": passed, "detail": detail])
            if !passed { throw Failure(name) }
        }
        func settle(_ phase: String = "native-state", line: UInt = #line,
                    _ predicate: @MainActor () async throws -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            while ContinuousClock.now < deadline {
                if try await predicate() { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            var detail: [String: Any] = ["phase": phase, "sourceLine": line,
                "captureMode": modules.tray.captureSelection.map { String(describing: $0) } ?? "idle",
                "visibleScreenshotCount": modules.tray.visibleIDs.count, "rowCount": modules.tray.rowCount,
                "feedbackHeight": modules.tray.feedbackHeight,
                "productIssue": modules.tray.issue ?? "none"]
            if let panel = edge.window {
                detail["panelFrame"] = NSStringFromRect(panel.frame)
                detail["semanticFrames"] = UnifiedWorkbenchAcceptance.nativeSemanticFrames(in: panel).map {
                    ["identifier": $0.identifier, "role": $0.role,
                     "frame": $0.frame.map(NSStringFromRect) ?? "unavailable"]
                }
                if let scroll = collectionScroll(panel.contentView), let viewport = try? warehouseViewport(scroll) {
                    detail["warehouse"] = viewport.receipt
                }
            }
            checks.append(["name": "timeout-" + phase, "passed": false, "detail": detail])
            throw Failure("Native state timed out at \(phase) (line \(line)): " + (modules.tray.issue ?? "no product error reported"))
        }
        func picture(_ name: String, _ window: NSWindow, detail: [String: Any] = [:]) async throws {
            var item = try await UnifiedWorkbenchAcceptance.capture(window, name: name, to: output)
            try require(name + "-real-pixels", item["method"] as? String == "WindowServer screencapture")
            item.merge(detail) { _, new in new }
            pictures.append(item)
        }
        func readTargets() throws -> TargetManifest {
            let value = try JSONDecoder().decode(TargetManifest.self, from: Data(contentsOf: targetURL))
            guard value.nonce == session.directory.lastPathComponent, value.pid != getpid(),
                  (value.windows + value.backdrops).allSatisfy({ $0.ownerPID == value.pid && $0.frame.count == 4 && $0.frame.allSatisfy(\.isFinite) }) else {
                throw Failure("Target identity invalid")
            }
            return value
        }
        func targetCommand(_ action: String, index: Int = 0) async throws {
            let id = UUID().uuidString
            let bytes = try JSONSerialization.data(withJSONObject: ["id": id, "nonce": session.directory.lastPathComponent,
                "action": action, "index": index])
            try bytes.write(to: targetURL.deletingLastPathComponent().appendingPathComponent("targets-command.json"), options: .atomic)
            try await settle("target-command-" + action) { try readTargets().command == id }
        }
        func awaitPublishedCover(_ target: TargetManifest.Window) async throws {
            guard target.visible, target.windowID > 0, target.ownerPID > 0 else {
                throw Failure("Controlled capture manifest has no visible native window identity")
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            var reads = 0
            while true {
                guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] else {
                    throw Failure("WindowServer unavailable while awaiting the controlled capture surface")
                }
                reads += 1
                if rows.contains(where: {
                    ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == target.windowID &&
                    ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == target.ownerPID
                }) { return }
                guard ContinuousClock.now < deadline else {
                    // Record only identities/geometry, never other window titles.
                    // An ACK after orderFront is not a compositor visibility proof.
                    let all = CGWindowListCopyWindowInfo(.optionAll, 0) as? [[String: Any]]
                    func related(_ list: [[String: Any]]) -> [[String: Any]] {
                        list.filter {
                            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == target.ownerPID ||
                            ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == target.windowID
                        }.map { row in
                            ["windowID": row[kCGWindowNumber as String] ?? NSNull(),
                             "ownerPID": row[kCGWindowOwnerPID as String] ?? NSNull(),
                             "layer": row[kCGWindowLayer as String] ?? NSNull(),
                             "alpha": row[kCGWindowAlpha as String] ?? NSNull(),
                             "onscreen": row[kCGWindowIsOnscreen as String] ?? NSNull(),
                             "quartzBounds": row[kCGWindowBounds as String] as? [String: Any] ?? [:]]
                        }
                    }
                    checks.append(["name": "controlled-cover-publication-timeout", "passed": false,
                        "detail": ["waitLimitMS": 2_000, "onscreenReads": reads,
                            "manifest": ["windowID": target.windowID, "ownerPID": target.ownerPID,
                                "visible": target.visible, "appKitFrame": NSStringFromRect(target.rect),
                                "displayID": target.displayID, "level": target.level],
                            "onscreenRelatedWindows": related(rows), "allWindowsQuerySucceeded": all != nil,
                            "allRelatedWindows": related(all ?? [])]])
                    throw Failure("Controlled capture surface was not published on screen within 2 seconds")
                }
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        func selectionOverlay(at point: NSPoint) throws -> NSWindow {
            guard let overlay = NSApp.windows.first(where: {
                $0.isVisible && $0.frame.contains(point) && String(describing: type(of: $0)).contains("Selection")
            }) else { throw Failure("Actual selection overlay missing") }
            return overlay
        }
        func latestCapture() async throws -> URL {
            guard let row = try await store.assets(includeUsed: true).max(by: { $0.sequence < $1.sequence }) else {
                throw Failure("Captured asset missing")
            }
            return library.appendingPathComponent("media").appendingPathComponent(row.image.fileName)
        }
        func retainOriginal(_ url: URL, name: String) throws {
            let data = try Data(contentsOf: url)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure("Captured PNG unreadable") }
            let file = name + ".png"
            try data.write(to: output.appendingPathComponent(file), options: .withoutOverwriting)
            pictures.append(["file": file, "method": "Original product capture bytes; comparison outcome recorded separately",
                "pixelsWide": image.width, "pixelsHigh": image.height,
                "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()])
        }
        func target(_ name: String, rect: CGRect, color: NSColor, backdrop: Bool = false) -> NSWindow {
            let result = NSWindow(contentRect: rect, styleMask: backdrop ? [.borderless] : [.titled], backing: .buffered, defer: false)
            result.title = name; result.isReleasedWhenClosed = false; result.backgroundColor = color; result.isOpaque = true
            if !backdrop {
                let label = NSTextField(labelWithString: name + "\nNearpane owned capture fixture\nABCDEFG 0123456789")
                label.frame = CGRect(x: 20, y: 35, width: rect.width - 40, height: rect.height - 60)
                label.font = .systemFont(ofSize: 22); label.textColor = .black; label.lineBreakMode = .byWordWrapping
                result.contentView?.addSubview(label)
            }
            targets.append(result); result.orderFront(nil); return result
        }
        func settingsFeedback(_ phase: String) throws {
            // Synchronous, confined to this nonce's own profile. Exercise the
            // real public settings error path, then restore the original file
            // before yielding; no attachment result or production state is set.
            let settings = library.appendingPathComponent("capture-entry-settings.json")
            let values = try settings.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw Failure("Owned capture settings are not a regular file")
            }
            let original = try Data(contentsOf: settings)
            let backup = library.appendingPathComponent("feedback-settings-" + UUID().uuidString + ".json")
            let manager = FileManager.default
            try manager.moveItem(at: settings, to: backup)
            var blocked = false, restored = false
            defer {
                if !restored {
                    if blocked { try? manager.removeItem(at: settings) }
                    try? manager.moveItem(at: backup, to: settings)
                }
            }
            try manager.createDirectory(at: settings, withIntermediateDirectories: false)
            blocked = true
            modules.tray.setDefaultCapture(.region)
            let issue = modules.tray.issue
            try manager.removeItem(at: settings); blocked = false
            try manager.moveItem(at: backup, to: settings); restored = true
            try require(phase + "-real-settings-failure",
                issue == "未能保存默认截图方式，原设置保持不变。" && modules.tray.defaultCapture == .window &&
                    modules.tray.feedbackHeight == WorkbenchVisualPolicy.trayFeedbackHeight &&
                    (try Data(contentsOf: settings)) == original,
                detail: ["producer": "setDefaultCapture(.region) with nonce-owned settings path temporarily occupied by a directory",
                         "errorKind": "generalIssue, not an attachment result", "settingsRestoredByteForByte": true])
        }
        func clipFrame(_ scroll: NSScrollView, in panel: NSWindow) -> CGRect {
            panel.convertToScreen(scroll.contentView.convert(scroll.contentView.bounds, to: nil))
        }
        func observeFeedback(_ phase: String, in panel: NSWindow, scroll: NSScrollView,
                             originalPanelHeight: CGFloat, originalRequestedHeight: CGFloat, latest: Bool,
                             anchor: WarehouseViewport.Item? = nil) async throws {
            let expectedViewport: CGFloat = latest ? 52 : 144
            // EdgeWindowController retains the requested and accepted frame:
            // AppKit may round the original fractional placement by one point.
            // Require the exact requested growth and the actual unchanged clip;
            // bound only that native outer-frame rounding, not the visible cells.
            try await settle(phase + "-layout") {
                modules.tray.feedbackHeight == WorkbenchVisualPolicy.trayFeedbackHeight &&
                    abs((edge.requestedFrame?.height ?? -1) - originalRequestedHeight - WorkbenchVisualPolicy.trayFeedbackHeight) < 0.01 &&
                    abs(panel.frame.height - originalPanelHeight - WorkbenchVisualPolicy.trayFeedbackHeight) <= 1.01 &&
                    abs(clipFrame(scroll, in: panel).height - expectedViewport) < 0.75
            }
            guard modules.tray.captureSelection == nil, let message = modules.tray.issue,
                  message == "未能保存默认截图方式，原设置保持不变。" else { throw Failure("Expected settings feedback disappeared") }
            let frame = panel.frame, clip = clipFrame(scroll, in: panel), viewport = try warehouseViewport(scroll)
            let camera = UnifiedWorkbenchAcceptance.nativeControlFrame("tray-camera-entry", in: panel)
            let retiredFileControl = UnifiedWorkbenchAcceptance.nativeControlFrame("tray-file-drop", in: panel)
            let controlsContained = retiredFileControl == nil && [camera].allSatisfy { value in
                value.map { $0.width >= 20 && $0.height >= 20 && clip.insetBy(dx: -0.5, dy: -0.5).contains($0) } == true
            }
            // Derive the separate area from the observed AppKit viewport and
            // the measured window growth, not a SwiftUI text identifier. The
            // original pixels and physical entry/cancel actions remain required.
            let feedbackHeight = frame.height - originalPanelHeight
            let footer = CGRect(x: clip.minX, y: clip.minY - feedbackHeight,
                                width: clip.width, height: feedbackHeight)
            let feedback = footer.insetBy(dx: 6, dy: 6)
            try await picture(phase, panel, detail: ["clipFrame": NSStringFromRect(clip),
                "feedbackRegion": NSStringFromRect(footer), "producer": "generalIssue from real settings failure",
                "feedbackObservation": "Native clip/window geometry plus original interior pixels; message appearance requires visual review"])
            try require(phase + "-separate-native-layout", panel.frame == frame && modules.tray.captureSelection == nil && modules.tray.issue == message &&
                frame.contains(footer) && !feedback.isEmpty && !feedback.intersects(clip) &&
                (latest ? viewport.cameraOnlyEntry && controlsContained : !viewport.cameraVisible && anchor.map { viewport.retains($0) } == true),
                detail: ["feedbackPixelRegion": NSStringFromRect(feedback), "clipFrame": NSStringFromRect(clip),
                         "originalNativePanelHeight": originalPanelHeight, "originalRequestedHeight": originalRequestedHeight,
                         "requestedHeight": edge.requestedFrame?.height ?? -1, "actualNativeHeight": frame.height,
                         "maximumNativeOuterFrameRounding": 1.01,
                         "footerFrame": NSStringFromRect(footer), "expectedMessage": message,
                         "textSemanticReview": "Required on the retained unmodified native image",
                         "cameraFrame": camera.map(NSStringFromRect) ?? "not visible", "retiredFileControlAbsent": retiredFileControl == nil,
                         "naturalTrayHeight": expectedViewport + WorkbenchVisualPolicy.trayFeedbackHeight,
                         "warehouse": viewport.receipt])
            // Inspect the original native pixels inside the independently
            // observed feedback area, excluding its rounded/material edges.
            // Contrast establishes visible ink, not semantic correctness; retain
            // the complete PNG for review of the actual message and full buttons.
            guard let bitmap = NSBitmapImageRep(data: try Data(contentsOf: output.appendingPathComponent(phase + ".png"))) else {
                throw Failure("Original feedback PNG missing")
            }
            let scale = panel.backingScaleFactor
            guard abs(CGFloat(bitmap.pixelsWide) - frame.width * scale) <= 1,
                  abs(CGFloat(bitmap.pixelsHigh) - frame.height * scale) <= 1 else { throw Failure("Feedback PNG geometry changed") }
            let x0 = max(0, Int(ceil((feedback.minX - frame.minX) * scale)))
            let x1 = min(bitmap.pixelsWide, Int(floor((feedback.maxX - frame.minX) * scale)))
            let y0 = max(0, Int(ceil((frame.maxY - feedback.maxY) * scale)))
            let y1 = min(bitmap.pixelsHigh, Int(floor((frame.maxY - feedback.minY) * scale)))
            guard x1 > x0, y1 > y0 else { throw Failure("Feedback text has no native pixel area") }
            var minimum = 1.0, maximum = 0.0, samples = 0
            for y in stride(from: y0, to: y1, by: 2) {
                for x in stride(from: x0, to: x1, by: 2) {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
                    let value = Double(0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent)
                    minimum = min(minimum, value); maximum = max(maximum, value); samples += 1
                }
            }
            try require(phase + "-native-feedback-pixels", samples >= 12 && maximum - minimum > 0.15,
                detail: ["sampledVisiblePixels": samples, "luminanceRange": maximum - minimum,
                         "pixelBounds": [x0, y0, x1 - x0, y1 - y0], "visualReviewRequired": true])
        }
        do {
            for pref in host.registry.preferences { await host.handle(.setEnabled(pref.id, [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics].contains(pref.id))) }
            await modules.tray.connect()
            modules.tray.setDefaultCapture(.window); modules.tray.setScreenshotDisplaySeconds(120)
            mainWindow.orderOut(nil)
            let safe = nativeScreen.visibleFrame
            for display in NSScreen.screens {
                _ = target("Opaque evidence backdrop", rect: display.frame, color: .windowBackgroundColor, backdrop: true)
            }
            _ = modules.installLyricsVerificationState("playing")
            edge.place(on: screen, primary: screen.id, content: .toolsOnly); edge.presentIfNeeded()
            guard let panel = edge.window else { throw Failure("Production panel missing") }
            panel.appearance = NSAppearance(named: .aqua)
            try await picture("01-empty-two-modules", panel)
            guard let emptyScroll = collectionScroll(panel.contentView) else { throw Failure("Empty warehouse missing") }
            let empty = try warehouseViewport(emptyScroll)
            try require("empty-board-one-camera-in-normal-grid-cell", empty.cameraOnlyEntry, detail: empty.receipt)
            try require("only-two-modules", Set(host.registry.preferences.filter(\.enabled).map(\.id)) == PublicReleasePreset.moduleIDs)
            try require("safe-edge-position", abs(safe.maxX - panel.frame.maxX - WorkbenchVisualPolicy.outerEdgeInset) <= 1,
                        detail: ["panel": NSStringFromRect(panel.frame), "safeFrame": NSStringFromRect(safe)])
            try require("safe-top-position", abs(safe.maxY - panel.frame.maxY - WorkbenchVisualPolicy.menuBarGap) <= 1)
            _ = modules.installLyricsVerificationState("paused")
            try await settle("paused-lyrics-retained") { modules.lyricsVerificationHeight > 0 }
            try await picture("02-paused-retained", panel)
            _ = modules.installLyricsVerificationState("playing")
            guard CGPreflightScreenCaptureAccess() else { throw Failure("Screen capture permission unavailable; no synthetic PASS or permission bypass") }
            guard CGPreflightPostEventAccess() else { throw Failure("Desktop input permission unavailable; no direct window dispatch substituted") }
            let emptyPanelHeight = panel.frame.height
            guard let emptyRequestedHeight = edge.requestedFrame?.height else { throw Failure("Native requested frame missing") }
            try settingsFeedback("empty-feedback")
            try await observeFeedback("02-empty-feedback-separated", in: panel, scroll: emptyScroll,
                                      originalPanelHeight: emptyPanelHeight, originalRequestedHeight: emptyRequestedHeight, latest: true)
            try await click("tray-camera-entry", in: panel)
            try await settle("feedback-physical-default-entry") {
                modules.tray.captureSelection == .window && modules.tray.feedbackHeight == 0 &&
                    abs((edge.requestedFrame?.height ?? -1) - emptyRequestedHeight) < 0.01 &&
                    abs(panel.frame.height - emptyPanelHeight) <= 1.01 &&
                    UnifiedWorkbenchAcceptance.nativeControlFrame("tray-capture-cancel", in: panel) != nil
            }
            try await picture("02-feedback-default-window-cancel", panel)
            try await click("tray-capture-cancel", in: panel)
            try await settle("feedback-physical-cancel-ended-session") {
                modules.tray.captureSelection == nil && modules.tray.feedbackHeight == 0 &&
                    !NSApp.windows.contains { $0.isVisible && String(describing: type(of: $0)).contains("Selection") }
            }
            let feedbackCaptures = try await store.assets(includeUsed: true).count
            try require("feedback-entry-cancel-no-capture", feedbackCaptures == 0 &&
                (try warehouseViewport(emptyScroll)).cameraOnlyEntry && abs(clipFrame(emptyScroll, in: panel).height - 52) < 0.75)
            try await targetCommand("front")
            let external = try readTargets()
            panel.orderFrontRegardless()
            try await click("tray-camera-entry", in: panel)
            try await settle("default-window-session-started") { modules.tray.captureSelection == .window }
            try await picture("03-default-window-cancel", panel)
            let captures = external.windows.map(\.index) + [0]
            for (index, targetIndex) in captures.enumerated() {
                try await targetCommand("front", index: targetIndex)
                var stationaryPoint: NSPoint?
                if index == external.windows.count {
                    guard let original = try readTargets().windows.first(where: { $0.index == targetIndex && $0.visible }) else {
                        throw Failure("Moving target missing")
                    }
                    let point = try await visibleFixturePoint(original)
                    _ = await UnifiedWorkbenchAcceptance.movePointer(to: point)
                    try await picture("03-highlight-before-window-move", selectionOverlay(at: point),
                        detail: ["expectedTargetWindowID": original.windowID, "expectedTargetFrame": NSStringFromRect(original.rect)])
                    try await targetCommand("move", index: targetIndex)
                    // Keep the actual pointer still: the production selection
                    // refresh must follow the moving window without a new event.
                    try await Task.sleep(for: .milliseconds(180))
                    guard let moved = try readTargets().windows.first(where: { $0.index == targetIndex }) else { throw Failure("Moved target missing") }
                    try await picture("03-highlight-after-window-move", selectionOverlay(at: point),
                        detail: ["expectedTargetWindowID": moved.windowID, "expectedTargetFrame": NSStringFromRect(moved.rect)])
                    stationaryPoint = point
                    try require("stationary-pointer-retained-during-window-move", hypot(NSEvent.mouseLocation.x - point.x,
                        NSEvent.mouseLocation.y - point.y) < 1)
                }
                guard let item = try readTargets().windows.first(where: { $0.index == targetIndex && $0.visible }) else { throw Failure("Target disappeared") }
                let observed = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
                try require("independent-target-\(index)", observed.contains { ($0[kCGWindowNumber as String] as? Int) == item.windowID &&
                    ($0[kCGWindowOwnerPID as String] as? Int32) == item.ownerPID },
                    detail: ["windowID": item.windowID, "ownerPID": item.ownerPID, "actualFrame": NSStringFromRect(item.rect)])
                let point = try await visibleFixturePoint(item, stationary: stationaryPoint)
                let overlay = try selectionOverlay(at: point)
                let overlayLayer = observed.first { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == overlay.windowNumber }
                    .flatMap { ($0[kCGWindowLayer as String] as? NSNumber)?.intValue }
                let controlsLayer = observed.first { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == panel.windowNumber }
                    .flatMap { ($0[kCGWindowLayer as String] as? NSNumber)?.intValue }
                try require("window-\(index + 1)-native-input-layers",
                    overlayLayer == InteractiveScreenshotController.selectionWindowLevel.rawValue &&
                    controlsLayer == InteractiveScreenshotController.controlsWindowLevel.rawValue && (overlayLayer ?? -1) > item.level,
                    detail: ["selection": overlayLayer ?? -1, "cancelBoard": controlsLayer ?? -1, "target": item.level])
                if index == 0 || item.level == NSWindow.Level.modalPanel.rawValue || item.level == NSWindow.Level.popUpMenu.rawValue {
                    _ = await UnifiedWorkbenchAcceptance.movePointer(to: point)
                    try await picture("03-highlight-window-\(index + 1)", overlay,
                        detail: ["expectedTargetWindowID": item.windowID, "expectedTargetFrame": NSStringFromRect(item.rect)])
                }
                var hitEvidence: [String: Any] = [:]
                try await mouse(in: overlay, at: point, movePointer: stationaryPoint == nil, betweenButtons: {
                    hitEvidence = windowHitEvidence(at: NSEvent.mouseLocation)
                })
                try await settle("window-\(index + 1)-asset-arrived") { try await store.assets(includeUsed: true).count == index + 1 }
                try require("continuous-shot-\(index + 1)", modules.tray.captureSelection == .window)
                guard let row = try await store.assets(includeUsed: true).max(by: { $0.sequence < $1.sequence }) else { throw Failure("Captured asset missing") }
                let actual = library.appendingPathComponent("media").appendingPathComponent(row.image.fileName)
                // Preserve the original even when comparison fails; a thumbnail
                // and a false sameSize flag cannot diagnose wrong-window capture.
                try retainOriginal(actual, name: "window-\(index + 1)-product")
                let reference = output.appendingPathComponent("window-\(index + 1)-system-reference.png")
                try systemCapture(number: item.windowID, to: reference)
                let match = try compare(actual, reference)
                try require("window-\(index + 1)-native-match", match.sameSize && match.difference < 0.015,
                    detail: ["windowID": item.windowID, "ownerPID": item.ownerPID, "displayID": item.displayID,
                             "backingScale": item.scale, "windowLevel": item.level,
                             "expectedFrame": NSStringFromRect(item.rect), "mouseDown": hitEvidence,
                             "actualPixels": match.actualPixels, "referencePixels": match.referencePixels,
                             "sameSize": match.sameSize, "pixelDifferenceFraction": match.difference])
                if index == 0 {
                    positiveControl = try ExperienceV23DesktopPrivacy.qualifyReference(reference,
                        windowID: item.windowID, ownerPID: item.ownerPID, pixels: match.referencePixels)
                }
                try await picture("04-shot-\(index + 1)-natural-layout", panel)
                if index == 0 {
                    // Exercise the compact latest end with exactly one expired
                    // asset, before a larger warehouse can mask a scroll clamp.
                    try await click("tray-capture-cancel", in: panel)
                    try await settle("single-shot-session-cancelled") { modules.tray.captureSelection == nil }
                    modules.tray.setScreenshotDisplaySeconds(10)
                    try await settle("single-shot-expired") { modules.tray.visibleIDs.isEmpty }
                    try await Task.sleep(for: .milliseconds(200))
                    guard let singleScroll = collectionScroll(panel.contentView) else { throw Failure("Single-asset warehouse missing") }
                    let compact = try warehouseViewport(singleScroll)
                    try require("single-expired-compact-latest", compact.cameraVisible && compact.shots.isEmpty && compact.cameraOnlyEntry && modules.tray.rowCount == 1,
                        detail: compact.receipt)
                    try await picture("04-single-expired-latest-empty", panel)
                    try await scrollWarehouse(singleScroll, in: panel, towardHistory: true) {
                        guard let state = try? warehouseViewport(singleScroll) else { return false }
                        return !state.cameraVisible && state.shots.count == 1
                    }
                    let singleHistory = try warehouseViewport(singleScroll)
                    try require("single-expired-native-history", !singleHistory.cameraVisible && singleHistory.shots.count == 1 && modules.tray.rowCount == 2,
                        detail: singleHistory.receipt)
                    try await picture("04-single-expired-history-no-camera", panel)
                    try await scrollWarehouse(singleScroll, in: panel, towardHistory: false) {
                        singleScroll.contentView.bounds.minY <= 0.5
                    }
                    try await settle("single-shot-returned-to-compact-latest") { modules.tray.rowCount == 1 }
                    let returned = try warehouseViewport(singleScroll)
                    let singleRetained = try await store.assets(includeUsed: true).count
                    try require("single-expired-return-to-latest", returned.cameraVisible && returned.shots.isEmpty && returned.cameraOnlyEntry && singleRetained == 1,
                        detail: returned.receipt)
                    try await picture("04-single-expired-latest-restored", panel)
                    // Restore the fixture's chosen setting through the same
                    // production API, then start a new explicit user session.
                    modules.tray.setScreenshotDisplaySeconds(120)
                    try await settle("single-shot-visibility-restored") { modules.tray.visibleIDs.count == 1 }
                    try await click("tray-camera-entry", in: panel)
                    try await settle("window-session-restarted-after-expiry") { modules.tray.captureSelection == .window }
                }
            }
            var expectedCaptures = captures.count
            // Close an overlapping modal after the real down event. Releasing
            // on the now-exposed sibling must not silently capture that sibling.
            guard let closingIndex = try readTargets().windows.first(where: { $0.visible && $0.level == NSWindow.Level.modalPanel.rawValue })?.index else {
                throw Failure("Overlapping modal target missing")
            }
            try await targetCommand("front", index: closingIndex)
            guard let closing = try readTargets().windows.first(where: { $0.index == closingIndex && $0.visible }) else {
                throw Failure("Positioned modal target missing")
            }
            let closingPoint = try await visibleFixturePoint(closing)
            try await mouse(in: selectionOverlay(at: closingPoint), at: closingPoint, betweenButtons: {
                try await targetCommand("close", index: closing.index)
                try await settle {
                    let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
                    return !rows.contains { ($0[kCGWindowNumber as String] as? Int) == closing.windowID &&
                        ($0[kCGWindowOwnerPID as String] as? Int32) == closing.ownerPID }
                }
            })
            try await Task.sleep(for: .milliseconds(300))
            let afterClosedWindow = try await store.assets(includeUsed: true).count
            try require("closed-window-never-falls-through-to-sibling", afterClosedWindow == expectedCaptures && modules.tray.captureSelection == .window,
                detail: ["closedWindowID": closing.windowID, "ownerPID": closing.ownerPID])
            // Dock identity has now been exercised while the Dock was visible.
            // End that real session before changing the fixture presentation;
            // screen-parameter notifications must not invalidate a live gesture.
            try await click("tray-capture-cancel", in: panel)
            try await settle("window-session-ended-before-private-desktop") { modules.tray.captureSelection == nil }
            guard let positiveControl else { throw Failure("Native capture positive control missing") }
            let privacy = try await ExperienceV23DesktopPrivacy.begin(positiveControl: positiveControl, output: output)
            privacyScope = privacy
            defer { privacy.restore() }
            try require("temporary-protected-desktop", NSApp.isActive && NSApp.currentSystemPresentationOptions.contains(.hideDock),
                detail: privacy.receipt)
            try await click("tray-camera-entry", in: panel)
            try await settle("window-session-for-protected-region") { modules.tray.captureSelection == .window }
            guard let regionFrame = UnifiedWorkbenchAcceptance.nativeControlFrame("tray-capture-mode-region", in: panel) else {
                throw Failure("Region mode hit frame missing")
            }
            _ = await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(x: regionFrame.midX, y: regionFrame.midY))
            let frames = try await animationFrames(panel, output: output) {
                try await mouse(in: panel, at: NSPoint(x: regionFrame.midX, y: regionFrame.midY), movePointer: false, settle: false)
            }
            pictures.append(contentsOf: frames.map(\.receipt))
            try require("cancel-cover-native-frames-retained", frames.count == 8,
                        detail: ["frames": frames.count, "elapsedMS": frames.last?.elapsedMS ?? 0,
                                 "assessment": "Actual cancel-cover movement must be visually reviewed; whole-window hash changes are not an animation assertion"])
            try require("cancel-cover-switches-mode", modules.tray.captureSelection == .region)
            try await picture("05-region-cancel", panel)
            guard let regionWindow = try readTargets().windows.first(where: { $0.index == 0 && $0.visible }) else {
                throw Failure("Region fixture missing")
            }
            let region = CGRect(x: regionWindow.rect.minX + 12, y: regionWindow.rect.minY + 32,
                width: min(128, floor(regionWindow.rect.width * 0.30)),
                height: min(96, floor(regionWindow.rect.height * 0.40))).integral
            guard let regionScreen = NSScreen.screens.first(where: {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == regionWindow.displayID
            }) else { throw Failure("Region target display unavailable") }
            try await ExperienceV23DesktopPrivacy.parkPointerForOwnedCapture(on: regionScreen)
            try requireControlledSurface(regionWindow, covering: region, ignoringHost: true)
            let start = NSPoint(x: region.minX, y: region.minY), end = NSPoint(x: region.maxX, y: region.maxY)
            try await drag(in: selectionOverlay(at: start), from: start, to: end)
            expectedCaptures += 1
            try await settle { try await store.assets(includeUsed: true).count == expectedCaptures }
            let regionProduct = try await latestCapture()
            try await ExperienceV23DesktopPrivacy.parkPointerForOwnedCapture(on: regionScreen)
            try requireControlledSurface(regionWindow, covering: region, ignoringHost: true)
            try require("real-region-drag-keeps-session", modules.tray.captureSelection == .region)
            try await click("tray-capture-cancel", in: panel)
            try await settle { modules.tray.captureSelection == nil }
            // With the real selection session ended, a native screen rectangle
            // is an independent reference containing only this owned window.
            try await ExperienceV23DesktopPrivacy.parkPointerForOwnedCapture(on: regionScreen)
            try requireControlledSurface(regionWindow, covering: region, ignoringHost: false)
            let regionReference = output.appendingPathComponent("region-system-reference.png")
            try systemCapture(rect: region, to: regionReference)
            do { try requireControlledSurface(regionWindow, covering: region, ignoringHost: false) }
            catch { try? FileManager.default.removeItem(at: regionReference); throw error }
            try retainOriginal(regionProduct, name: "region-product")
            let regionMatch = try compare(regionProduct, regionReference)
            try require("region-native-pixels-and-bounds", regionMatch.sameSize && regionMatch.difference < 0.015,
                detail: ["rect": NSStringFromRect(region), "displayID": regionWindow.displayID,
                         "actualPixels": regionMatch.actualPixels, "referencePixels": regionMatch.referencePixels,
                         "sameSize": regionMatch.sameSize, "pixelDifferenceFraction": regionMatch.difference])
            let before = try await store.assets(includeUsed: true).count
            try await Task.sleep(for: .milliseconds(300))
            let after = try await store.assets(includeUsed: true).count
            try require("real-cancel-no-late-image", modules.tray.captureSelection == nil && before == after)

            try await click("tray-camera-entry", in: panel)
            try await settle { modules.tray.captureSelection == .window }
            try await click("tray-capture-mode-fullScreen", in: panel)
            try await settle { modules.tray.captureSelection == .fullScreen }
            try await picture("05b-full-screen-cancel-active", panel,
                detail: ["captureMode": "fullScreen", "sessionActive": true,
                         "scope": "Actual original board before the full-screen capture; cancel remains reachable"])
            // Do not use the host's backdrop here: production ScreenCaptureKit
            // correctly excludes all host windows. An independent opaque cover
            // must physically hide the user's desktop before any full capture.
            try await targetCommand("protect")
            let covers = try readTargets().backdrops.filter(\.visible)
            try require("protected-screen-count", covers.count == NSScreen.screens.count && !covers.isEmpty)
            var fullScreens: [(TargetManifest.Window, URL)] = []
            for cover in covers {
                guard let coveredScreen = NSScreen.screens.first(where: {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == cover.displayID
                }), coveredScreen.frame == cover.rect else { throw Failure("Privacy cover does not match the complete physical display") }
                // The helper ACKs its own AppKit command before WindowServer may
                // publish it. Wait only for this exact ID/PID, then immediately
                // run every unchanged coverage/alpha/foreign-window guard below.
                try await awaitPublishedCover(cover)
                try await ExperienceV23DesktopPrivacy.parkPointerForOwnedCapture(on: coveredScreen)
                try requireControlledSurface(cover, covering: cover.rect, ignoringHost: true)
                let point = NSPoint(x: cover.rect.minX + min(120, cover.rect.width / 4),
                                    y: cover.rect.minY + min(100, cover.rect.height / 4))
                try await mouse(in: selectionOverlay(at: point), at: point)
                expectedCaptures += 1
                try await settle { try await store.assets(includeUsed: true).count == expectedCaptures }
                // Recheck the same live WindowServer cover before retaining any
                // evidence. Foreign windows above it fail this run honestly.
                try await ExperienceV23DesktopPrivacy.parkPointerForOwnedCapture(on: coveredScreen)
                try requireControlledSurface(cover, covering: cover.rect, ignoringHost: true)
                fullScreens.append((cover, try await latestCapture()))
                try require("full-screen-\(cover.displayID)-continuous", modules.tray.captureSelection == .fullScreen)
            }
            try await click("tray-capture-cancel", in: panel)
            try await settle { modules.tray.captureSelection == nil }
            for (cover, product) in fullScreens {
                guard let coveredScreen = NSScreen.screens.first(where: {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == cover.displayID
                }) else { throw Failure("Captured display disconnected before reference") }
                try await ExperienceV23DesktopPrivacy.parkPointerForOwnedCapture(on: coveredScreen)
                try requireControlledSurface(cover, covering: cover.rect, ignoringHost: false)
                let reference = output.appendingPathComponent("full-screen-\(cover.displayID)-system-reference.png")
                try systemCapture(rect: cover.rect, to: reference)
                do { try requireControlledSurface(cover, covering: cover.rect, ignoringHost: false) }
                catch { try? FileManager.default.removeItem(at: reference); throw error }
                try retainOriginal(product, name: "full-screen-\(cover.displayID)-product")
                let match = try compare(product, reference)
                try require("full-screen-\(cover.displayID)-native-match", match.sameSize && match.difference < 0.015,
                    detail: ["displayID": cover.displayID, "backingScale": cover.scale,
                        "screenRect": NSStringFromRect(cover.rect), "sameSize": match.sameSize,
                        "actualPixels": match.actualPixels, "referencePixels": match.referencePixels,
                        "pixelDifferenceFraction": match.difference])
            }
            try await targetCommand("unprotect")
            privacy.restore()
            panel.appearance = NSAppearance(named: .darkAqua)
            try await picture("06-populated-dark", panel)
            let importer = PrivateAssetImporter(privateRoot: library, store: store)
            let fixture = output.appendingPathComponent("window-1-system-reference.png")
            let input = session.directory.appendingPathComponent("warehouse-input")
            try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
            for index in 0..<12 {
                let copy = input.appendingPathComponent("owned-\(index).png")
                try FileManager.default.copyItem(at: fixture, to: copy)
                try await importer.importFile(at: copy, origin: .synthetic)
            }
            await modules.tray.refresh(); try await Task.sleep(for: .milliseconds(250))
            guard let scroll = collectionScroll(panel.contentView) else { throw Failure("Real warehouse scroll missing") }
            try await scrollWarehouse(scroll, in: panel, towardHistory: true) {
                guard let state = try? warehouseViewport(scroll) else { return false }
                return !state.cameraVisible && !state.shots.isEmpty
            }
            let history = try warehouseViewport(scroll)
            guard let anchor = history.shots.first else { throw Failure("Actual historical thumbnail not visible") }
            try require("native-continuous-history-no-camera", !history.cameraVisible && !history.shots.isEmpty,
                detail: history.receipt)
            try await picture("07-history-no-camera", panel)
            let incoming = input.appendingPathComponent("new-while-browsing.png")
            try FileManager.default.copyItem(at: fixture, to: incoming)
            try await importer.importFile(at: incoming, origin: .synthetic)
            await modules.tray.refresh(); try await Task.sleep(for: .milliseconds(200))
            let arrival = try warehouseViewport(scroll)
            try require("arrival-keeps-history", !arrival.cameraVisible && arrival.retains(anchor), detail: arrival.receipt)
            modules.tray.setScreenshotDisplaySeconds(10)
            try await settle { modules.tray.visibleIDs.isEmpty }
            try await Task.sleep(for: .milliseconds(200))
            let retained = try await store.assets(includeUsed: true).count
            let expired = try warehouseViewport(scroll)
            try require("expiry-keeps-data-and-history", retained == expectedCaptures + 13 && !expired.cameraVisible && expired.retains(anchor),
                detail: expired.receipt)
            try await picture("08-expired-history-retained", panel)
            let historyPanelHeight = panel.frame.height
            guard let historyRequestedHeight = edge.requestedFrame?.height else { throw Failure("History native requested frame missing") }
            try settingsFeedback("history-feedback")
            try await observeFeedback("09-history-feedback-separated", in: panel, scroll: scroll,
                                      originalPanelHeight: historyPanelHeight, originalRequestedHeight: historyRequestedHeight,
                                      latest: false, anchor: anchor)
            // Return through real scrolling/input so this scoped error cannot
            // leak into the separately executed visual-layout fixture.
            try await scrollWarehouse(scroll, in: panel, towardHistory: false) {
                (try? warehouseViewport(scroll).cameraOnlyEntry) == true
            }
            try await click("tray-camera-entry", in: panel)
            try await settle("history-feedback-default-entry") { modules.tray.captureSelection == .window && modules.tray.feedbackHeight == 0 }
            try await click("tray-capture-cancel", in: panel)
            try await settle("history-feedback-cancelled") { modules.tray.captureSelection == nil && modules.tray.feedbackHeight == 0 }
            let afterFeedback = try await store.assets(includeUsed: true).count
            try require("history-feedback-keeps-original-assets", afterFeedback == retained)
            receipt("PASS")
        } catch {
            if let evidence = ExperienceV23DesktopPrivacy.failureMetadata(error) {
                checks.append(["name": "protected-desktop-refusal", "passed": false, "detail": evidence])
            }
            if let panel = edge.window, panel.isVisible { try? await picture("failed-native-state", panel) }
            receipt("FAIL", error: error.localizedDescription); throw error
        }
    }
    private static func click(_ identifier: String, in window: NSWindow) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        func same(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= 0.5 && abs(a.minY - b.minY) <= 0.5 &&
                abs(a.width - b.width) <= 0.5 && abs(a.height - b.height) <= 0.5
        }
        // Moving the pointer yields for real AppKit hover delivery. A model
        // predicate may pass before its SwiftUI/collection reflow has finished,
        // so re-read the exact native control after that yield, before clicking.
        while ContinuousClock.now < deadline {
            guard window.isVisible, let frame = UnifiedWorkbenchAcceptance.nativeControlFrame(identifier, in: window),
                  frame.width >= 20, frame.height >= 20 else {
                try await Task.sleep(for: .milliseconds(40)); continue
            }
            let panelFrame = window.frame, point = NSPoint(x: frame.midX, y: frame.midY)
            guard await UnifiedWorkbenchAcceptance.movePointer(to: point) else { throw Failure("Pointer could not reach " + identifier) }
            try await Task.sleep(for: .milliseconds(60))
            guard let current = UnifiedWorkbenchAcceptance.nativeControlFrame(identifier, in: window),
                  same(frame, current), same(panelFrame, window.frame),
                  hypot(NSEvent.mouseLocation.x - point.x, NSEvent.mouseLocation.y - point.y) <= 1 else { continue }
            try await mouse(in: window, at: point, movePointer: false, expectedControl: identifier)
            return
        }
        throw Failure("Visible hit frame did not stabilize before physical click: " + identifier)
    }
    private static func mouse(in window: NSWindow, at point: NSPoint, movePointer: Bool = true, settle: Bool = true,
        expectedControl: String? = nil, betweenButtons: (@MainActor () async throws -> Void)? = nil) async throws {
        try await gesture(in: window, points: [point], movePointer: movePointer, settle: settle,
                          expectedControl: expectedControl, betweenButtons: betweenButtons)
    }
    static func drag(in window: NSWindow, from start: NSPoint, to end: NSPoint,
                     trackingPanel: Bool = false,
                     beforeRelease: (@MainActor () async throws -> Void)? = nil) async throws {
        let points = (0...6).map { step in
            NSPoint(x: start.x + (end.x - start.x) * CGFloat(step) / 6,
                    y: start.y + (end.y - start.y) * CGFloat(step) / 6)
        }
        try await gesture(in: window, points: points, movePointer: true, settle: true,
                          trackingPanel: trackingPanel, beforeRelease: beforeRelease)
    }
    private static func gesture(in window: NSWindow, points: [NSPoint], movePointer: Bool, settle: Bool,
        expectedControl: String? = nil, betweenButtons: (@MainActor () async throws -> Void)? = nil,
        trackingPanel: Bool = false, beforeRelease: (@MainActor () async throws -> Void)? = nil) async throws {
        guard let start = points.first, let end = points.last, let content = window.contentView else { throw Failure("Gesture target missing") }
        if movePointer, !(await UnifiedWorkbenchAcceptance.movePointer(to: start)) { throw Failure("Pointer could not reach gesture target") }
        let hits = trackingPanel ? [start] : points
        guard hits.allSatisfy({ content.bounds.contains(content.convert(window.convertPoint(fromScreen: $0), from: nil)) }),
              !trackingPanel || (window is NSPanel && window.isVisible && window.isOnActiveSpace &&
                  points.allSatisfy { window.screen?.frame.contains($0) == true }) else {
            throw Failure("Hit outside window")
        }
        var downDelivered = false, upDelivered = false, intendedControlHit = expectedControl == nil
        let expectedNumber = window.windowNumber
        let started = ProcessInfo.processInfo.systemUptime
        var received: [String] = []
        let observer = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
            MainActor.assumeIsolated {
                if trackingPanel {
                    let ms = Int((ProcessInfo.processInfo.systemUptime - started) * 1_000)
                    received.append("\(event.type)@\(ms)ms window=\(event.windowNumber) point=\(event.locationInWindow)")
                }
                if event.windowNumber == expectedNumber {
                    if event.type == .leftMouseDown {
                        downDelivered = true
                        if let expectedControl {
                            let point = window.convertPoint(toScreen: event.locationInWindow)
                            intendedControlHit = UnifiedWorkbenchAcceptance.nativeControlFrame(expectedControl, in: window)?.contains(point) == true
                        }
                    }
                    if event.type == .leftMouseUp { upDelivered = true }
                }
            }
            return event
        }
        func post(_ kind: CGEventType, at point: NSPoint) throws {
            let quartz = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
            guard let event = CGEvent(mouseEventSource: nil, mouseType: kind,
                mouseCursorPosition: quartz, mouseButton: .left) else { throw Failure("Mouse event unavailable") }
            event.post(tap: .cghidEventTap)
        }
        var pressed = false, released = false
        var lastPosted = start
        let hit = NSWindow.windowNumber(at: start, belowWindowWithWindowNumber: 0)
        let startFrame = window.frame
        func diagnostic() -> String {
            "expected=\(expectedNumber) hit=\(hit) from=\(start) to=\(end) initial=\(startFrame) final=\(window.frame) events=\(received)"
        }
        defer {
            if pressed && !released { try? post(.leftMouseUp, at: lastPosted) }
            if let observer { NSEvent.removeMonitor(observer) }
            if trackingPanel { print("Native panel drag " + diagnostic()) }
        }
        // Never turn a failed panel hit into a resize of the adjacent app.
        // Keep the original point and fail before dispatching anything.
        if trackingPanel && hit != expectedNumber {
            let samples = (-6...6).map { offset in
                NSWindow.windowNumber(at: NSPoint(x: start.x + CGFloat(offset), y: start.y),
                                      belowWindowWithWindowNumber: 0)
            }
            throw Failure("Panel margin not exposed: " + diagnostic() + " x[-6...6]=\(samples)")
        }
        try post(.leftMouseDown, at: start)
        pressed = true
        // Posting is asynchronous. Wait for delivery to the original window
        // before moving the pointer. Never repeat or retarget a missed press.
        let downDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        repeat { try await Task.sleep(for: .milliseconds(10)) }
        while !downDelivered && ContinuousClock.now < downDeadline
        guard downDelivered else { throw Failure("Desktop mouse-down missed: " + diagnostic()) }
        guard intendedControlHit else { throw Failure("Physical mouse-down missed current control frame: " + (expectedControl ?? "unknown")) }
        try await betweenButtons?()
        for point in points.dropFirst() {
            try post(.leftMouseDragged, at: point)
            lastPosted = point
            try await Task.sleep(for: .milliseconds(30))
        }
        try await beforeRelease?()
        try post(.leftMouseUp, at: end); released = true
        let upDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        repeat { try await Task.sleep(for: .milliseconds(10)) }
        while !upDelivered && ContinuousClock.now < upDeadline
        if settle { try await Task.sleep(for: .milliseconds(100)) }
        guard upDelivered else { throw Failure("Desktop mouse-up missed: " + diagnostic()) }
    }
    /// Fixture placement is not an assumption about what the desktop exposes.
    /// Prefer the center (including owned-window overlap), then other inset
    /// points; the expected ID/PID must actually be first in compositor order.
    /// A stationary-pointer scenario is never repaired by choosing a new point.
    private static func visibleFixturePoint(_ target: TargetManifest.Window, stationary: NSPoint? = nil) async throws -> NSPoint {
        let fractions: [CGFloat] = [0.5, 0.15, 0.85]
        let candidates: [NSPoint] = stationary.map { [$0] } ?? fractions.flatMap { y in
            fractions.map { x in
                NSPoint(x: target.rect.minX + target.rect.width * x, y: target.rect.minY + target.rect.height * y)
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            if let primary = NSScreen.screens.first,
               let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] {
                let windows: [(id: Int, pid: Int32, frame: CGRect)] = rows.compactMap { row in
                    guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.intValue,
                          let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid > 0, pid != getpid(),
                          let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue, layer >= 0,
                          ![Int(CGWindowLevelForKey(.dockWindow)), NSWindow.Level.mainMenu.rawValue,
                            NSWindow.Level.statusBar.rawValue].contains(layer),
                          let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, alpha.isFinite, alpha > 0.001,
                          let values = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
                    var quartz = CGRect.zero
                    guard CGRectMakeWithDictionaryRepresentation(values as CFDictionary, &quartz) else { return nil }
                    let frame = CGRect(x: quartz.minX, y: primary.frame.maxY - quartz.maxY, width: quartz.width, height: quartz.height)
                    return (id, pid, frame)
                }
                if windows.contains(where: { $0.id == target.windowID && $0.pid == target.ownerPID && $0.frame == target.rect }) {
                    for point in candidates where target.rect.contains(point) {
                        if let top = windows.first(where: { $0.frame.contains(point) }), top.id == target.windowID, top.pid == target.ownerPID {
                            return point
                        }
                    }
                }
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw Failure("Owned fixture window \(target.windowID) has no verified reachable hit point at \(NSStringFromRect(target.rect)); product capture was not requested")
    }
    /// Record compositor candidates at the actual down point, preserving z-order
    /// without retaining other applications' titles or pixel contents.
    private static func windowHitEvidence(at point: NSPoint) -> [String: Any] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let quartz = CGPoint(x: point.x, y: top - point.y)
        let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
        let hits: [[String: Any]] = rows.enumerated().compactMap { order, row in
            guard let values = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
            var frame = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(values as CFDictionary, &frame), frame.contains(quartz) else { return nil }
            let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
            return ["frontToBack": order, "windowID": (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0,
                    "ownerPID": pid, "hostOwned": pid == getpid(), "layer": layer,
                    "alpha": alpha.isFinite ? alpha : 0, "quartzBounds": NSStringFromRect(frame),
                    "reservedSystemLayer": [Int(CGWindowLevelForKey(.dockWindow)), NSWindow.Level.mainMenu.rawValue,
                        NSWindow.Level.statusBar.rawValue].contains(layer)]
        }
        return ["appKitPoint": NSStringFromPoint(point), "quartzPoint": NSStringFromPoint(quartz), "frontToBackHits": hits]
    }
    /// Validate actual compositor coverage before any screen/region capture.
    /// Host surfaces may be ignored only by the production host-excluding path,
    /// never by the independent raw screen reference captured after cancellation.
    private static func requireControlledSurface(_ target: TargetManifest.Window, covering rect: CGRect, ignoringHost: Bool) throws {
        guard target.visible, target.windowID > 0, target.rect.contains(rect),
              let primary = NSScreen.screens.first,
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]],
              let index = rows.firstIndex(where: {
                  ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == target.windowID &&
                  ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == target.ownerPID
              }) else { throw Failure("Controlled capture surface unavailable") }
        func bounds(_ row: [String: Any]) -> CGRect? {
            guard let values = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
            var result = CGRect.zero
            return CGRectMakeWithDictionaryRepresentation(values as CFDictionary, &result) ? result : nil
        }
        let quartz = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        guard let actual = bounds(rows[index]), actual.contains(quartz),
              ((rows[index][kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) >= 0.999 else {
            throw Failure("Controlled capture surface does not fully cover requested pixels")
        }
        for row in rows.prefix(index) {
            if ignoringHost, (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() { continue }
            guard ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0.001,
                  let frame = bounds(row), frame.intersects(quartz) else { continue }
            if ExperienceV23DesktopPrivacy.allowsSystemMenuWindow(row) { continue }
            if try ExperienceV23DesktopPrivacy.allowsVerifiedZeroContributionScreenshot(row) { continue }
            throw ExperienceV23DesktopPrivacy.obstruction(row)
        }
    }
    private static func systemCapture(number: Int, to url: URL) throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-l", String(number), url.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        if process.terminationStatus != 0 { throw Failure("Native reference capture failed") }
    }
    private static func systemCapture(rect: CGRect, to url: URL) throws {
        guard let primary = NSScreen.screens.first, rect == rect.integral else { throw Failure("Native reference geometry invalid") }
        let quartz = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-t", "png", "-R", "\(Int(quartz.minX)),\(Int(quartz.minY)),\(Int(quartz.width)),\(Int(quartz.height))", url.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        if process.terminationStatus != 0 { throw Failure("Native screen reference capture failed") }
    }
    private static func compare(_ a: URL, _ b: URL) throws ->
        (sameSize: Bool, difference: Double, actualPixels: [Int], referencePixels: [Int]) {
        func image(_ url: URL) throws -> CGImage {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure("Image decode failed") }
            return image
        }
        let first = try image(a), second = try image(b)
        let actual = [first.width, first.height], reference = [second.width, second.height]
        guard actual == reference else { return (false, 1, actual, reference) }
        func pixels(_ image: CGImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            bytes.withUnsafeMutableBytes { memory in
                let context = CGContext(data: memory.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return bytes
        }
        let x = pixels(first), y = pixels(second)
        let different = zip(x, y).reduce(into: 0) { count, values in
            if abs(Int(values.0) - Int(values.1)) > 8 { count += 1 }
        }
        return (true, Double(different) / Double(x.count), actual, reference)
    }
    private static func animationFrames(_ window: NSWindow, output: URL,
        switchMode: @MainActor () async throws -> Void) async throws -> [AnimationFrame] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let source = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else { throw Failure("Animation window not shareable") }
        let filter = SCContentFilter(desktopIndependentWindow: source), configuration = SCStreamConfiguration()
        configuration.width = Int(window.frame.width * window.backingScaleFactor)
        configuration.height = Int(window.frame.height * window.backingScaleFactor); configuration.showsCursor = false
        let began = ProcessInfo.processInfo.systemUptime
        var frames: [AnimationFrame] = []
        for index in 0..<8 {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            guard let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw Failure("Animation PNG failed") }
            let name = "animation-\(index).png"
            try bytes.write(to: output.appendingPathComponent(name), options: .atomic)
            frames.append(.init(file: name, elapsedMS: (ProcessInfo.processInfo.systemUptime - began) * 1000,
                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()))
            if index == 0 { try await switchMode() }
            try await Task.sleep(for: .milliseconds(12))
        }
        return frames
    }
    private struct WarehouseViewport {
        struct Item {
            let identity: String
            let frame: CGRect
            let relativeY: CGFloat
        }
        let frame: CGRect
        let items: [Item]
        var cameraVisible: Bool { items.contains { $0.identity == "camera" } }
        var cameraOnlyEntry: Bool {
            // V2.4 keeps one normal camera grid cell. The board itself receives
            // file drops; the retired folder cell must not return through a test.
            let content = items.filter { $0.identity != "spacer" }
            guard content.count == 1, let camera = content.first, camera.identity == "camera" else { return false }
            return frame.contains(camera.frame) && abs(camera.frame.minX - frame.minX - 6) <= 0.75 &&
                abs(camera.frame.minY - frame.minY - 6) <= 0.75 &&
                abs(camera.frame.width - (frame.width - 18) / 2) <= 0.75 &&
                abs(camera.frame.height - 40) <= 0.75
        }
        var shots: [Item] { items.filter { $0.identity.hasPrefix("shot(") } }
        func retains(_ anchor: Item) -> Bool {
            items.contains { $0.identity == anchor.identity && abs($0.relativeY - anchor.relativeY) <= 1.5 }
        }
        var receipt: [String: Any] {
            ["viewport": NSStringFromRect(frame), "cameraIntersectsViewport": cameraVisible,
             "visibleItems": items.map { ["identity": $0.identity, "frame": NSStringFromRect($0.frame), "relativeY": $0.relativeY] }]
        }
    }
    /// Metadata identifies an actual reusable item; native view geometry decides
    /// whether it is physically visible. AX presence/absence is not this test.
    private static func warehouseViewport(_ scroll: NSScrollView) throws -> WarehouseViewport {
        guard scroll.window?.isVisible == true, let collection = scroll.documentView as? NSCollectionView else {
            throw Failure("Visible warehouse collection missing")
        }
        let viewport = collection.convert(scroll.contentView.bounds, from: scroll.contentView)
        let items = collection.indexPathsForVisibleItems().compactMap { index -> WarehouseViewport.Item? in
            guard let item = collection.item(at: index), !item.view.isHiddenOrHasHiddenAncestor,
                  item.view.alphaValue > 0, let identity = item.representedObject as? String else { return nil }
            let frame = collection.convert(item.view.bounds, from: item.view)
            let shown = frame.intersection(viewport)
            guard !shown.isNull, shown.width > 0.5, shown.height > 0.5 else { return nil }
            return .init(identity: identity, frame: frame, relativeY: frame.minY - viewport.minY)
        }.sorted { $0.frame.minY == $1.frame.minY ? $0.frame.minX < $1.frame.minX : $0.frame.minY < $1.frame.minY }
        guard viewport.width > 0, viewport.height > 0, !items.isEmpty else { throw Failure("Warehouse has no actual visible cells") }
        return .init(frame: viewport, items: items)
    }
    private static func scrollWarehouse(_ scroll: NSScrollView, in window: NSWindow, towardHistory: Bool,
        until predicate: @MainActor () -> Bool) async throws {
        var delivered = 0
        let observer = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { if event.windowNumber == window.windowNumber { delivered += 1 } }
            return event
        }
        defer { if let observer { NSEvent.removeMonitor(observer) } }
        for _ in 0..<32 {
            if predicate() {
                try await Task.sleep(for: .milliseconds(200))
                if predicate() { return }
            }
            guard scroll.window === window else { throw Failure("Warehouse left the production window") }
            let viewport = window.convertToScreen(scroll.convert(scroll.bounds, to: nil))
            if !viewport.contains(NSEvent.mouseLocation) {
                guard await UnifiedWorkbenchAcceptance.movePointer(to: NSPoint(x: viewport.midX, y: viewport.midY)) else {
                    throw Failure("Pointer could not reach warehouse")
                }
            }
            let point = NSEvent.mouseLocation
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: towardHistory ? -160 : 160, wheel2: 0, wheel3: 0) else { throw Failure("Native scroll event unavailable") }
            event.location = CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            let before = delivered
            event.post(tap: .cghidEventTap)
            try await Task.sleep(for: .milliseconds(60))
            guard delivered > before else { throw Failure("Desktop scroll did not reach the intended production window") }
        }
        // Legacy wheels have no ended phase. Observe the production quiet-interval
        // recovery after the final input, using the same actual-visibility predicate.
        try await Task.sleep(for: .milliseconds(250))
        if predicate() {
            try await Task.sleep(for: .milliseconds(200))
            if predicate() { return }
        }
        throw Failure("Native scrolling did not reach the required visible warehouse state")
    }
    private static func collectionScroll(_ root: NSView?) -> NSScrollView? {
        guard let root else { return nil }
        if let scroll = root as? NSScrollView, scroll.documentView is NSCollectionView { return scroll }
        return root.subviews.lazy.compactMap { collectionScroll($0) }.first
    }
}
#endif
