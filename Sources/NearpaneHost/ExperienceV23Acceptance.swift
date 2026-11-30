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
                "countdownScope": "Production entry uses delay=0; countdown cancellation is covered by controller component tests, not claimed as native runtime verification",
                "fullScreenPrivacy": "Independent-process opaque covers; actual WindowServer coverage and absence of foreign surfaces above them required before capture",
                "visualReview": "Native cancel-cover keyframes and hover highlights require visual review; frame counts and hashes alone do not qualify their appearance or motion",
                "profile": "Disposable NativeAcceptanceSession only; installed app and user profile untouched"]
            if let error { value["error"] = error }
            if let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
                try? bytes.write(to: output.appendingPathComponent("receipt.json"), options: .atomic)
            }
        }
        func require(_ name: String, _ passed: Bool, detail: [String: Any] = [:]) throws {
            checks.append(["name": name, "passed": passed, "detail": detail])
            if !passed { throw Failure(name) }
        }
        func settle(_ predicate: @MainActor () async throws -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            while ContinuousClock.now < deadline {
                if try await predicate() { return }
                try await Task.sleep(for: .milliseconds(40))
            }
            throw Failure("Native state timed out: " + (modules.tray.issue ?? "no product error reported"))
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
            try await settle { try readTargets().command == id }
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
        do {
            for pref in host.registry.preferences { host.handle(.setEnabled(pref.id, [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics].contains(pref.id))) }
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
            try require("only-two-modules", Set(host.registry.preferences.filter(\.enabled).map(\.id)) == PublicReleasePreset.moduleIDs)
            try require("safe-edge-position", abs(safe.maxX - panel.frame.maxX - WorkbenchVisualPolicy.outerEdgeInset) <= 1,
                        detail: ["panel": NSStringFromRect(panel.frame), "safeFrame": NSStringFromRect(safe)])
            try require("safe-top-position", abs(safe.maxY - panel.frame.maxY - WorkbenchVisualPolicy.menuBarGap) <= 1)
            _ = modules.installLyricsVerificationState("paused")
            try await settle { modules.lyricsVerificationHeight > 0 }
            try await picture("02-paused-retained", panel)
            _ = modules.installLyricsVerificationState("playing")
            guard CGPreflightScreenCaptureAccess() else { throw Failure("Screen capture permission unavailable; no synthetic PASS or permission bypass") }
            guard CGPreflightPostEventAccess() else { throw Failure("Desktop input permission unavailable; no direct window dispatch substituted") }
            try await targetCommand("front")
            let external = try readTargets()
            panel.orderFrontRegardless()
            try await click("tray-camera-entry", in: panel)
            try await settle { modules.tray.captureSelection == .window }
            try await picture("03-default-window-cancel", panel)
            let captures = external.windows.map(\.index) + [0]
            for (index, targetIndex) in captures.enumerated() {
                var stationaryPoint: NSPoint?
                if index == external.windows.count {
                    guard let original = try readTargets().windows.first(where: { $0.index == targetIndex && $0.visible }) else {
                        throw Failure("Moving target missing")
                    }
                    let point = NSPoint(x: original.rect.minX + 35, y: original.rect.minY + 40)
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
                    ($0[kCGWindowOwnerPID as String] as? Int32) == item.ownerPID })
                let point = stationaryPoint ?? CGPoint(x: item.rect.minX + 35, y: item.rect.minY + 40)
                let overlay = try selectionOverlay(at: point)
                if index == 0 || item.level == NSWindow.Level.modalPanel.rawValue {
                    _ = await UnifiedWorkbenchAcceptance.movePointer(to: point)
                    try await picture("03-highlight-window-\(index + 1)", overlay,
                        detail: ["expectedTargetWindowID": item.windowID, "expectedTargetFrame": NSStringFromRect(item.rect)])
                }
                var hitEvidence: [String: Any] = [:]
                try await mouse(in: overlay, at: point, movePointer: stationaryPoint == nil, betweenButtons: {
                    hitEvidence = windowHitEvidence(at: NSEvent.mouseLocation)
                })
                try await settle { try await store.assets(includeUsed: true).count == index + 1 }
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
                try await picture("04-shot-\(index + 1)-natural-layout", panel)
                if index == 0 {
                    // Exercise the compact latest end with exactly one expired
                    // asset, before a larger warehouse can mask a scroll clamp.
                    try await click("tray-capture-cancel", in: panel)
                    try await settle { modules.tray.captureSelection == nil }
                    modules.tray.setScreenshotDisplaySeconds(10)
                    try await settle { modules.tray.visibleIDs.isEmpty }
                    try await Task.sleep(for: .milliseconds(200))
                    guard let singleScroll = collectionScroll(panel.contentView) else { throw Failure("Single-asset warehouse missing") }
                    let compact = try warehouseViewport(singleScroll)
                    try require("single-expired-compact-latest", compact.cameraVisible && compact.shots.isEmpty && modules.tray.rowCount == 1,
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
                    try await settle { modules.tray.rowCount == 1 }
                    let returned = try warehouseViewport(singleScroll)
                    let singleRetained = try await store.assets(includeUsed: true).count
                    try require("single-expired-return-to-latest", returned.cameraVisible && returned.shots.isEmpty && singleRetained == 1,
                        detail: returned.receipt)
                    try await picture("04-single-expired-latest-restored", panel)
                    // Restore the fixture's chosen setting through the same
                    // production API, then start a new explicit user session.
                    modules.tray.setScreenshotDisplaySeconds(120)
                    try await settle { modules.tray.visibleIDs.count == 1 }
                    try await click("tray-camera-entry", in: panel)
                    try await settle { modules.tray.captureSelection == .window }
                }
            }
            var expectedCaptures = captures.count
            // Close an overlapping modal after the real down event. Releasing
            // on the now-exposed sibling must not silently capture that sibling.
            guard let closing = try readTargets().windows.first(where: { $0.visible && $0.level == NSWindow.Level.modalPanel.rawValue }) else {
                throw Failure("Overlapping modal target missing")
            }
            let closingPoint = NSPoint(x: closing.rect.minX + 35, y: closing.rect.minY + 40)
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
            try requireControlledSurface(regionWindow, covering: region, ignoringHost: true)
            let start = NSPoint(x: region.minX, y: region.minY), end = NSPoint(x: region.maxX, y: region.maxY)
            try await drag(in: selectionOverlay(at: start), from: start, to: end)
            expectedCaptures += 1
            try await settle { try await store.assets(includeUsed: true).count == expectedCaptures }
            let regionProduct = try await latestCapture()
            try retainOriginal(regionProduct, name: "region-product")
            try require("real-region-drag-keeps-session", modules.tray.captureSelection == .region)
            try await click("tray-capture-cancel", in: panel)
            try await settle { modules.tray.captureSelection == nil }
            // With the real selection session ended, a native screen rectangle
            // is an independent reference containing only this owned window.
            try requireControlledSurface(regionWindow, covering: region, ignoringHost: false)
            let regionReference = output.appendingPathComponent("region-system-reference.png")
            try systemCapture(rect: region, to: regionReference)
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
                try requireControlledSurface(cover, covering: cover.rect, ignoringHost: true)
                let point = NSPoint(x: cover.rect.minX + min(120, cover.rect.width / 4),
                                    y: cover.rect.minY + min(100, cover.rect.height / 4))
                try await mouse(in: selectionOverlay(at: point), at: point)
                expectedCaptures += 1
                try await settle { try await store.assets(includeUsed: true).count == expectedCaptures }
                // Recheck the same live WindowServer cover before retaining any
                // evidence. Foreign windows above it fail this run honestly.
                try requireControlledSurface(cover, covering: cover.rect, ignoringHost: true)
                fullScreens.append((cover, try await latestCapture()))
                try require("full-screen-\(cover.displayID)-continuous", modules.tray.captureSelection == .fullScreen)
            }
            try await click("tray-capture-cancel", in: panel)
            try await settle { modules.tray.captureSelection == nil }
            for (cover, product) in fullScreens {
                try requireControlledSurface(cover, covering: cover.rect, ignoringHost: false)
                try retainOriginal(product, name: "full-screen-\(cover.displayID)-product")
                let reference = output.appendingPathComponent("full-screen-\(cover.displayID)-system-reference.png")
                try systemCapture(rect: cover.rect, to: reference)
                let match = try compare(product, reference)
                try require("full-screen-\(cover.displayID)-native-match", match.sameSize && match.difference < 0.015,
                    detail: ["displayID": cover.displayID, "backingScale": cover.scale,
                        "screenRect": NSStringFromRect(cover.rect), "sameSize": match.sameSize,
                        "actualPixels": match.actualPixels, "referencePixels": match.referencePixels,
                        "pixelDifferenceFraction": match.difference])
            }
            try await targetCommand("unprotect")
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
            receipt("PASS")
        } catch {
            if let panel = edge.window, panel.isVisible { try? await picture("failed-native-state", panel) }
            receipt("FAIL", error: error.localizedDescription); throw error
        }
    }
    private static func click(_ identifier: String, in window: NSWindow) async throws {
        guard let frame = UnifiedWorkbenchAcceptance.nativeControlFrame(identifier, in: window), frame.width >= 20, frame.height >= 20 else { throw Failure("Missing hit frame: " + identifier) }
        try await mouse(in: window, at: NSPoint(x: frame.midX, y: frame.midY))
    }
    private static func mouse(in window: NSWindow, at point: NSPoint, movePointer: Bool = true, settle: Bool = true,
        betweenButtons: (@MainActor () async throws -> Void)? = nil) async throws {
        try await gesture(in: window, points: [point], movePointer: movePointer, settle: settle, betweenButtons: betweenButtons)
    }
    private static func drag(in window: NSWindow, from start: NSPoint, to end: NSPoint) async throws {
        let points = (0...6).map { step in
            NSPoint(x: start.x + (end.x - start.x) * CGFloat(step) / 6,
                    y: start.y + (end.y - start.y) * CGFloat(step) / 6)
        }
        try await gesture(in: window, points: points, movePointer: true, settle: true)
    }
    private static func gesture(in window: NSWindow, points: [NSPoint], movePointer: Bool, settle: Bool,
        betweenButtons: (@MainActor () async throws -> Void)? = nil) async throws {
        guard let start = points.first, let end = points.last, let content = window.contentView else { throw Failure("Gesture target missing") }
        if movePointer, !(await UnifiedWorkbenchAcceptance.movePointer(to: start)) { throw Failure("Pointer could not reach gesture target") }
        guard points.allSatisfy({ content.bounds.contains(content.convert(window.convertPoint(fromScreen: $0), from: nil)) }) else {
            throw Failure("Hit outside window")
        }
        var downDelivered = false, upDelivered = false
        let observer = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            MainActor.assumeIsolated {
                if event.windowNumber == window.windowNumber {
                    if event.type == .leftMouseDown { downDelivered = true }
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
        var released = false
        defer {
            if !released { try? post(.leftMouseUp, at: end) }
            if let observer { NSEvent.removeMonitor(observer) }
        }
        try post(.leftMouseDown, at: start)
        try await Task.sleep(for: .milliseconds(30))
        guard downDelivered else { throw Failure("Desktop mouse-down did not reach the intended visible window") }
        try await betweenButtons?()
        for point in points.dropFirst() {
            try post(.leftMouseDragged, at: point)
            try await Task.sleep(for: .milliseconds(30))
        }
        try post(.leftMouseUp, at: end); released = true
        try await Task.sleep(for: .milliseconds(30))
        if settle { try await Task.sleep(for: .milliseconds(100)) }
        guard upDelivered else { throw Failure("Desktop mouse-up did not reach the intended visible window") }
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
            throw Failure("Another visible surface overlaps the protected capture; no screenshot was requested")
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
        throw Failure("Native scrolling did not reach the required visible warehouse state")
    }
    private static func collectionScroll(_ root: NSView?) -> NSScrollView? {
        guard let root else { return nil }
        if let scroll = root as? NSScrollView, scroll.documentView is NSCollectionView { return scroll }
        return root.subviews.lazy.compactMap { collectionScroll($0) }.first
    }
}
#endif
