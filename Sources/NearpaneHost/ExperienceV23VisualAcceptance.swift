#if DEBUG && canImport(SaytileKit) && canImport(RiftletCore)
import AppKit
import CryptoKit
import NearpaneCore
import NearpaneUI

/// Production windows on actual displays. Disposable profile only; no OS appearance/display-mode changes.
@MainActor enum ExperienceV23VisualAcceptance {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    private struct MissingModuleFrame: LocalizedError {
        let errorDescription: String?
    }
    @MainActor private final class MenuProbe: NSObject {
        let menu: NSMenu
        var beganAt: TimeInterval?, picture: [String: Any]?, error: Error?
        var finished = false
        var onTick: (@MainActor () -> Void)?
        init(_ menu: NSMenu) { self.menu = menu }
        @objc func tick(_ timer: Timer) { onTick?() }
        @objc func began(_ note: Notification) {
            if note.object as? NSMenu === menu { beganAt = ProcessInfo.processInfo.systemUptime }
        }
    }
    static func run(session: NativeAcceptanceSession, host: HostSession, modules: EmbeddedModules,
                    mainWindow: NSWindow, statusItem: NSStatusItem) async throws {
        guard ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_V23"] == session.directory.lastPathComponent,
              CGPreflightScreenCaptureAccess(), !NSScreen.screens.isEmpty else { throw Failure("Authenticated visual session/display/capture permission missing") }
        let output = session.directory.appendingPathComponent("experience-v23")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let original = host.configuration, preferences = host.registry.preferences, mainVisible = mainWindow.isVisible
        let edge = EdgeWindowController(host: host, modules: modules)
        var backdrops: [NSWindow] = [], pictures: [[String: Any]] = [], checks: [[String: Any]] = [], menuScope: [String: Any] = [:]
        var privacyScope: ExperienceV23DesktopPrivacy.Scope?
        var externalPID: Int32?
        if let path = ProcessInfo.processInfo.environment["NEARPANE_EXPERIENCE_TARGETS"] {
            let value = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as? [String: Any]
            guard value?["nonce"] as? String == session.directory.lastPathComponent,
                  let pid = (value?["pid"] as? NSNumber)?.int32Value, pid > 0, pid != getpid(), kill(pid, 0) == 0 else { throw Failure("External target nonce/PID invalid") }
            externalPID = pid
        }
        defer {
            edge.hide(); edge.close(); backdrops.forEach { $0.close() }
            for preference in preferences { host.handle(.setEnabled(preference.id, preference.enabled)) }
            for screen in SystemScreens.geometry() { host.setDisplaySettings(original.displays[screen.id] ?? DisplaySettings(), id: screen.id) }
            if mainVisible { mainWindow.orderFront(nil) }
        }
        func receipt(_ status: String, error: Error? = nil) throws {
            var result: [String: Any] = ["schema": 1, "status": status, "checks": checks, "pictures": pictures, "menu": menuScope,
                "sourceCommit": Bundle.main.object(forInfoDictionaryKey: "NearpaneUnifiedWorkbenchCommit") as? String ?? "unknown",
                "scope": "Production EdgeWindowController with Dock temporarily hidden; actual native material frames and WindowServer pixels; isolated lyric fixture, not real-player or normal-Dock avoidance qualification",
                "profile": "Same nonce-bound disposable host; module/display preferences and application presentation options restored; user profile and persistent OS settings untouched",
                "privacy": "Opaque owned floating-level cover; own PID, nonce-authenticated targets, authenticated bounded menu bars and fresh all-zero-alpha proofs for the exact live Apple Screenshot overlay may precede it; every screenshot has pre/post guards",
                "desktopPrivacy": privacyScope?.receipt ?? [:],
                "availableDisplays": NSScreen.screens.map { ["frame": NSStringFromRect($0.frame), "visibleFrame": NSStringFromRect($0.visibleFrame), "backingScale": $0.backingScaleFactor] },
                "renderFallback": false, "composited": false, "reduceTransparency": NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency]
            if let error {
                result["error"] = error.localizedDescription
                result["privacyObstruction"] = ExperienceV23DesktopPrivacy.failureMetadata(error)
            }
            try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("visual-receipt.json"), options: .atomic)
        }
        func require(_ name: String, _ passed: Bool, _ detail: [String: Any]) throws {
            checks.append(["name": name, "passed": passed, "detail": detail])
            if !passed { throw Failure(name) }
        }
        do {
            let positiveControl = try ExperienceV23DesktopPrivacy.qualifiedReference(in: output)
            let privacy = try await ExperienceV23DesktopPrivacy.begin(positiveControl: positiveControl, output: output)
            defer { privacy.restore() }
            privacyScope = privacy
            guard let pointerScreen = NSScreen.screens.first else { throw Failure("Native pointer display unavailable") }
            try await ExperienceV23DesktopPrivacy.parkPointerForOwnedCapture(on: pointerScreen)
            mainWindow.orderOut(nil)
            for screen in NSScreen.screens {
                let cover = NSWindow(contentRect: CGRect(origin: .zero, size: screen.frame.size),
                    styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
                cover.setFrame(screen.frame, display: false)
                cover.isReleasedWhenClosed = false; cover.isOpaque = true; cover.hasShadow = false
                cover.backgroundColor = NSColor(white: 0.84, alpha: 1); cover.level = .floating; cover.ignoresMouseEvents = true
                cover.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone]; cover.orderFront(nil); backdrops.append(cover)
            }
            let configurations: [(String, Set<String>)] = [("both", [BuiltinCatalog.screenshots, BuiltinCatalog.lyrics]),
                ("music", [BuiltinCatalog.lyrics]), ("tray", [BuiltinCatalog.screenshots])]
            for (displayIndex, native) in NSScreen.screens.enumerated() {
                guard let number = native.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                      let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
                      let screen = SystemScreens.geometry().first(where: { $0.id == CFUUIDCreateString(nil, uuid) as String }) else { throw Failure("Actual display identity unavailable") }
                for (configuration, enabled) in configurations {
                    for preference in host.registry.preferences { host.handle(.setEnabled(preference.id, enabled.contains(preference.id))) }
                    if enabled.contains(BuiltinCatalog.screenshots) { await modules.tray.connect() }
                    if enabled.contains(BuiltinCatalog.lyrics), !modules.installLyricsVerificationState("playing") { throw Failure("Isolated lyric fixture unavailable") }
                    let sides: [SurfaceEdge] = configuration == "both" ? [.right, .left, .top, .bottom] : [.right]
                    for side in sides {
                        var settings = DisplaySettings(); settings.edge = side
                        host.setDisplaySettings(settings, id: screen.id)
                        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                            guard let panel = edge.window else { throw Failure("Production panel unavailable") }
                            backdrops[displayIndex].backgroundColor = NSColor(white: appearance == .aqua ? 0.84 : 0.16, alpha: 1)
                            panel.appearance = NSAppearance(named: appearance)
                            edge.place(on: screen, primary: screen.id, content: .toolsOnly); edge.presentIfNeeded(); panel.orderFront(nil)
                            try await Task.sleep(for: .milliseconds(350))
                            panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded()
                            let warehouse: WarehouseViewport?
                            if enabled.contains(BuiltinCatalog.screenshots) {
                                warehouse = try await settledWarehouse(panel) {
                                    modules.tray.visibleIDs.isEmpty && modules.tray.hasRecentHistory &&
                                    modules.tray.rowCount == 1 && modules.tray.captureSelection == nil
                                }
                            } else { warehouse = nil }
                            let frame = panel.frame, safe = native.visibleFrame
                            guard let requested = edge.requestedFrame else { throw Failure("Production requested frame unavailable") }
                            let name = "visual-\(displayIndex)-\(configuration)-\(side.rawValue)-\(appearance == .aqua ? "light" : "dark")"
                            let materials = materialFrames(panel, horizontal: side.isHorizontal)
                            let reduced = materials.isEmpty && NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                            let firstPicture = pictures.count
                            var frameSource = "Actual NSVisualEffectView material frames"
                            var frameObservation: [String: Any] = [:]
                            let cards: [CGRect]
                            if reduced {
                                // Geometry must come from the native surface even when
                                // SwiftUI omits the semantic container from its AX tree.
                                // Retain these guarded originals before any observation fails.
                                for window in [panel as NSWindow?, nil] {
                                    pictures.append(try capture(name + (window == nil ? "-desktop" : "-panel"),
                                        window: window, screen: native, backdrop: backdrops[displayIndex],
                                        externalPID: externalPID, output: output, observing: panel))
                                }
                                guard panel.frame == frame else { throw Failure("Native panel moved during its pixel observation") }
                                frameSource = "Bounded real module AX frames plus native warehouse clip and original WindowServer alpha/content verification"
                                do {
                                    cards = try reducedTransparencyFrames(panel, enabled: enabled, warehouse: warehouse, horizontal: side.isHorizontal)
                                } catch let error as MissingModuleFrame {
                                    for index in firstPicture..<pictures.count {
                                        pictures[index]["missingSemanticFrames"] = error.localizedDescription
                                    }
                                    let measured = try opaqueModuleFrames(output.appendingPathComponent(name + "-panel.png"),
                                        panel: panel, enabled: enabled, warehouse: warehouse, horizontal: side.isHorizontal)
                                    cards = measured.frames
                                    frameObservation = measured.detail
                                    frameObservation["missingSemanticFrames"] = error.localizedDescription
                                    frameSource = "Independent opaque components measured in the original WindowServer PNG; tray identified by actual clip and native entry controls"
                                }
                            } else { cards = materials }
                            let clearance: CGFloat, requestedClearance: CGFloat
                            switch side {
                            case .left: clearance = frame.minX - safe.minX; requestedClearance = requested.minX - safe.minX
                            case .right: clearance = safe.maxX - frame.maxX; requestedClearance = safe.maxX - requested.maxX
                            case .top: clearance = safe.maxY - frame.maxY; requestedClearance = safe.maxY - requested.maxY
                            case .bottom: clearance = frame.minY - safe.minY; requestedClearance = requested.minY - safe.minY
                            }
                            // AppKit can round the requested fractional panel extent
                            // by one point. Keep the design request exact, and bound
                            // only the accepted outer window frame; module geometry,
                            // native hit targets and gaps retain their strict checks.
                            let acceptedFrameMatchesRequest = abs(frame.minX - requested.minX) <= 1.01 &&
                                abs(frame.minY - requested.minY) <= 1.01 &&
                                abs(frame.maxX - requested.maxX) <= 1.01 &&
                                abs(frame.maxY - requested.maxY) <= 1.01
                            let gap = cards.count == 2 ? (side.isHorizontal ? cards[1].minX - cards[0].maxX : cards[0].minY - cards[1].maxY) : nil
                            let trayCards = warehouse.map { viewport in
                                cards.indices.filter { cards[$0].insetBy(dx: -0.75, dy: -0.75).contains(viewport.screenFrame) }
                            } ?? []
                            let expectedTrayHeight = min(frame.height, CGFloat(modules.tray.rowCount > 1 ? 144 : WorkbenchVisualPolicy.emptyTrayHeight))
                            let dimensions = cards.indices.allSatisfy { index in
                                side.isHorizontal
                                    ? abs(cards[index].height - (trayCards.contains(index) ? expectedTrayHeight : frame.height)) < 0.75
                                    : abs(cards[index].width - frame.width) < 0.75
                            }
                            let aligned = cards.allSatisfy { card in
                                if side == .top { return abs(card.maxY - frame.maxY) < 0.75 }
                                if side == .bottom { return abs(card.minY - frame.minY) < 0.75 }
                                return abs(card.minX - frame.minX) < 0.75 && abs(card.maxX - frame.maxX) < 0.75
                            }
                            let detail: [String: Any] = ["panel": NSStringFromRect(frame), "safeFrame": NSStringFromRect(safe), "edgeInset": clearance,
                                "requestedFrame": NSStringFromRect(requested), "requestedEdgeInset": requestedClearance,
                                "requestedTopInset": safe.maxY - requested.maxY, "acceptedFrameMatchesRequestWithinOnePoint": acceptedFrameMatchesRequest,
                                "topInset": safe.maxY - frame.maxY, "moduleFrames": cards.map(NSStringFromRect), "moduleGap": gap as Any? ?? NSNull(),
                                "commonOuterEdge": side.rawValue, "trayCardIndices": trayCards,
                                "expectedHorizontalTrayHeight": expectedTrayHeight,
                                "frameSource": frameSource, "frameObservation": frameObservation,
                                "backingScale": panel.backingScaleFactor, "panelLevel": panel.level.rawValue]
                            try require(name, panel.isVisible && panel.level == .floating && safe.contains(frame) && cards.count == enabled.count && aligned && dimensions &&
                                (warehouse == nil || trayCards.count == 1) &&
                                acceptedFrameMatchesRequest &&
                                abs(requestedClearance - WorkbenchVisualPolicy.outerEdgeInset) < 0.01 &&
                                abs(clearance - WorkbenchVisualPolicy.outerEdgeInset) <= 1.01 &&
                                (side.isHorizontal || (abs(safe.maxY - requested.maxY - WorkbenchVisualPolicy.menuBarGap) < 0.01 &&
                                    abs(safe.maxY - frame.maxY - WorkbenchVisualPolicy.menuBarGap) <= 1.01)) &&
                                (gap == nil || abs(gap! - WorkbenchVisualPolicy.moduleGap) <= 0.75), detail)
                            if !reduced {
                                for window in [panel as NSWindow?, nil] {
                                    pictures.append(try capture(name + (window == nil ? "-desktop" : "-panel"), window: window, screen: native,
                                        backdrop: backdrops[displayIndex], externalPID: externalPID, output: output, observing: panel))
                                }
                            }
                            for index in firstPicture..<pictures.count {
                                pictures[index]["geometry"] = detail
                            }
                            if reduced {
                                let proof = try reducedTransparencyPixels(output.appendingPathComponent(name + "-panel.png"),
                                    panel: frame, cards: cards, horizontal: side.isHorizontal, scale: panel.backingScaleFactor)
                                try require(name + "-reduced-transparency-pixels", proof.passed, proof.detail)
                            }
                            if let warehouse {
                                var state = warehouse.receipt
                                state["visibleScreenshotIDs"] = modules.tray.visibleIDs.map(\.uuidString)
                                state["retainedWarehouse"] = modules.tray.hasRecentHistory
                                state["rowCount"] = modules.tray.rowCount
                                try require(name + "-expired-latest-viewport", modules.tray.visibleIDs.isEmpty &&
                                    modules.tray.hasRecentHistory && modules.tray.rowCount == 1 &&
                                    modules.tray.captureSelection == nil && warehouse.onlyLatestEntriesVisible, state)
                            }
                        }
                    }
                }
            }
            guard statusItem.isVisible, let button = statusItem.button, let window = button.window, let screen = window.screen,
                  let index = NSScreen.screens.firstIndex(of: screen), button.image?.isTemplate == true else { throw Failure("Installed template menu-bar item is not visible") }
            menuScope = ["input": "NSStatusBarButton.performClick(nil), actual installed menu; not a physical pointer test",
                "appearanceObserved": button.effectiveAppearance.name.rawValue, "scaleObserved": window.backingScaleFactor,
                "appKitProxyWindowNumber": window.windowNumber,
                "unobservedRequestedMenuScales": [1.0, 2.0].filter { abs($0 - window.backingScaleFactor) > 0.01 },
                "appearanceScope": "Current real system menu-bar appearance only; no forced OS theme or resampled 1x/2x image"]
            let menuBefore = try statusSurface(statusItem, screen: screen, backdrop: backdrops[index])
            pictures.append(try capture("visual-menu-normal-desktop", window: nil, screen: screen, backdrop: backdrops[index], externalPID: externalPID, output: output))
            let menuAfter = try statusSurface(statusItem, screen: screen, backdrop: backdrops[index])
            try require("menu-normal-native-visibility", menuBefore == menuAfter, menuAfter.receipt)
            menuScope["nativeSurface"] = menuAfter.receipt
            pictures.append(try captureStatusItem(statusItem, screen: screen, backdrop: backdrops[index], externalPID: externalPID, output: output))
            pictures.append(try await menuPicture(statusItem, screen: screen, backdrop: backdrops[index], externalPID: externalPID, output: output))
            try receipt("PASS")
        } catch { try? receipt("FAIL", error: error); throw error }
    }
    private static func materialFrames(_ panel: NSWindow, horizontal: Bool) -> [CGRect] {
        var pending = panel.contentView.map { [$0] } ?? [], frames: [CGRect] = []
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            guard let material = view as? NSVisualEffectView, material.material == .underWindowBackground,
                  !material.isHiddenOrHasHiddenAncestor, material.alphaValue > 0.01 else { continue }
            let rect = panel.convertToScreen(material.convert(material.bounds, to: nil))
            // Horizontal tray cards have their own natural height. Their
            // dimensions and common outer edge are checked against the actual
            // collection viewport above, not inferred from the full panel.
            if rect.width > 0, rect.height > 0 { frames.append(rect) }
        }
        return frames.sorted { horizontal ? $0.minX < $1.minX : $0.maxY > $1.maxY }
    }
    private static func reducedTransparencyFrames(_ panel: NSWindow, enabled: Set<String>,
        warehouse: WarehouseViewport?, horizontal: Bool) throws -> [CGRect] {
        let observations = UnifiedWorkbenchAcceptance.nativeSemanticFrames(in: panel)
        // The Host's existing scroll area is the whole music card. The older
        // inner lyric-panel group is only a compatibility observation source;
        // it is no longer manufactured around the lyric/control children.
        let musicCard = "nearpane-lyrics-card"
        let hasMusicCard = observations.contains { $0.identifier == musicCard && $0.role == "AXScrollArea" }
        let expected = [BuiltinCatalog.screenshots: "tray-content",
                        BuiltinCatalog.lyrics: hasMusicCard ? musicCard : "lyric-panel"]
        var found: [String: CGRect] = [:]
        for observation in observations where expected.values.contains(observation.identifier) {
            if observation.identifier == musicCard && observation.role != "AXScrollArea" { continue }
            guard let rect = observation.frame, !rect.isNull,
                  rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite,
                  rect.width > 20, rect.height > 20,
                  panel.frame.insetBy(dx: -0.75, dy: -0.75).contains(rect) else { continue }
            if let previous = found[observation.identifier], previous != rect {
                throw Failure("Ambiguous native module frame: " + observation.identifier)
            }
            found[observation.identifier] = rect
        }
        var frames: [CGRect] = []
        for id in enabled {
            guard let identifier = expected[id], let rect = found[identifier] else {
                let sample = observations.prefix(16).map { node in
                    "\(node.identifier) [\(node.role)] \(node.frame.map { NSStringFromRect($0) } ?? "frame unavailable")"
                }
                throw MissingModuleFrame(errorDescription: "Visible native module frame missing under Reduce Transparency: \(expected[id] ?? id); observed \(found.keys.sorted()); bounded native AX sample \(sample)")
            }
            if id == BuiltinCatalog.screenshots {
                guard let warehouse, abs(rect.minX - warehouse.screenFrame.minX) < 0.75,
                      abs(rect.minY - warehouse.screenFrame.minY) < 0.75,
                      abs(rect.width - warehouse.screenFrame.width) < 0.75,
                      abs(rect.height - warehouse.screenFrame.height) < 0.75 else { throw Failure("Tray semantic frame differs from its actual native clip") }
            }
            frames.append(rect)
        }
        return frames.sorted { horizontal ? $0.minX < $1.minX : $0.maxY > $1.maxY }
    }
    private static func opaqueModuleFrames(_ url: URL, panel: NSWindow, enabled: Set<String>,
        warehouse: WarehouseViewport?, horizontal: Bool) throws -> (frames: [CGRect], detail: [String: Any]) {
        let data = try Data(contentsOf: url), frame = panel.frame, scale = panel.backingScaleFactor
        guard NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
              let bitmap = NSBitmapImageRep(data: data), bitmap.hasAlpha,
              bitmap.bitsPerSample > 0, bitmap.bitsPerSample <= 16,
              !bitmap.bitmapFormat.contains(.floatingPointSamples), bitmap.samplesPerPixel > 1,
              bitmap.pixelsWide == Int((frame.width * scale).rounded()),
              bitmap.pixelsHigh == Int((frame.height * scale).rounded()) else {
            throw Failure("Original reduced-transparency PNG cannot establish module geometry")
        }
        let width = bitmap.pixelsWide, height = bitmap.pixelsHigh
        guard width > 0, height > 0, width <= 16_777_216 / height else { throw Failure("Native module bitmap exceeds bounded inspection size") }
        let alphaIndex = bitmap.bitmapFormat.contains(.alphaFirst) ? 0 : bitmap.samplesPerPixel - 1
        let alphaThreshold = Int(ceil(0.85 * Double((1 << bitmap.bitsPerSample) - 1)))
        var pixel = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        var opaque = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height { for x in 0..<width {
            bitmap.getPixel(&pixel, atX: x, y: y)
            opaque[y * width + x] = pixel[alphaIndex] >= alphaThreshold ? 1 : 0
        } }
        var frames: [CGRect] = [], components: [[String: Any]] = []
        for start in opaque.indices where opaque[start] != 0 {
            var queue = [start], cursor = 0
            var minX = start % width, maxX = minX, minY = start / width, maxY = minY
            opaque[start] = 0
            func visit(_ index: Int) {
                if opaque[index] != 0 { opaque[index] = 0; queue.append(index) }
            }
            while cursor < queue.count {
                let index = queue[cursor], x = index % width, y = index / width
                cursor += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                if x > 0 { visit(index - 1) }; if x + 1 < width { visit(index + 1) }
                if y > 0 { visit(index - width) }; if y + 1 < height { visit(index + width) }
            }
            // getPixel uses a top-left origin; map its measured pixel bounds to
            // this actual window's AppKit frame without supplying expected slots.
            let rect = CGRect(x: frame.minX + CGFloat(minX) / scale,
                y: frame.maxY - CGFloat(maxY + 1) / scale,
                width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
            frames.append(rect)
            components.append(["pixelBounds": [minX, minY, maxX - minX + 1, maxY - minY + 1],
                               "opaquePixelCount": queue.count, "screenFrame": NSStringFromRect(rect)])
        }
        guard frames.count == enabled.count, !frames.isEmpty else {
            throw Failure("Opaque native component count differs from enabled modules: \(components)")
        }
        var trayIndex: Int?, controls: [CGRect] = []
        if enabled.contains(BuiltinCatalog.screenshots) {
            guard let warehouse,
                  let camera = UnifiedWorkbenchAcceptance.nativeControlFrame("tray-camera-entry", in: panel),
                  UnifiedWorkbenchAcceptance.nativeControlFrame("tray-file-drop", in: panel) == nil else {
                throw Failure("Opaque tray cannot be associated with its actual clip and entry controls")
            }
            controls = [camera]
            let matches = frames.indices.filter { index in
                let card = frames[index], clip = warehouse.screenFrame
                return abs(card.minX - clip.minX) < 0.75 && abs(card.minY - clip.minY) < 0.75 &&
                    abs(card.width - clip.width) < 0.75 && abs(card.height - clip.height) < 0.75 &&
                    controls.allSatisfy { card.insetBy(dx: -0.75, dy: -0.75).contains($0) }
            }
            guard matches.count == 1 else { throw Failure("Opaque tray component has no unique native clip/control match") }
            trayIndex = matches[0]
        }
        let remaining = frames.indices.filter { $0 != trayIndex }
        guard remaining.count == (enabled.contains(BuiltinCatalog.lyrics) ? 1 : 0) else {
            throw Failure("Opaque music component is ambiguous")
        }
        return (frames.sorted { horizontal ? $0.minX < $1.minX : $0.maxY > $1.maxY },
            ["file": url.lastPathComponent, "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
             "minimumAlpha": 0.85, "connectivity": 4, "components": components,
             "trayComponentIndex": trayIndex.map { $0 as Any } ?? NSNull(), "entryControlFrames": controls.map(NSStringFromRect),
             "geometrySource": "Measured original PNG alpha only; no expected layout dimensions used to construct frames"])
    }
    private static func reducedTransparencyPixels(_ url: URL, panel: CGRect, cards: [CGRect], horizontal: Bool,
        scale: CGFloat) throws -> (passed: Bool, detail: [String: Any]) {
        guard let bitmap = NSBitmapImageRep(data: try Data(contentsOf: url)), bitmap.hasAlpha,
              bitmap.pixelsWide == Int((panel.width * scale).rounded()),
              bitmap.pixelsHigh == Int((panel.height * scale).rounded()) else { throw Failure("Original panel PNG cannot prove its alpha/geometry") }
        func color(_ point: CGPoint) throws -> NSColor {
            let x = Int(((point.x - panel.minX) * scale).rounded(.down))
            let y = Int(((panel.maxY - point.y) * scale).rounded(.down))
            guard x >= 0, y >= 0, x < bitmap.pixelsWide, y < bitmap.pixelsHigh,
                  let value = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { throw Failure("Native PNG sample is outside the measured panel") }
            return value
        }
        let fractions: [CGFloat] = [0.25, 0.5, 0.75]
        var cardProofs: [[String: Any]] = [], opaque = true, content = true, outside: [CGFloat] = []
        for card in cards {
            var samples: [CGFloat] = []
            for x in fractions { for y in fractions {
                samples.append(try color(.init(x: card.minX + card.width * x, y: card.minY + card.height * y)).alphaComponent)
            } }
            for point in [CGPoint(x: card.midX, y: card.minY + 2), .init(x: card.midX, y: card.maxY - 2),
                          .init(x: card.minX + 2, y: card.midY), .init(x: card.maxX - 2, y: card.midY)] {
                samples.append(try color(point).alphaComponent)
            }
            var minimum: CGFloat = 1, maximum: CGFloat = 0
            for x in stride(from: card.minX + 10, to: card.maxX - 10, by: 3) {
                for y in stride(from: card.minY + 10, to: card.maxY - 10, by: 3) {
                    let c = try color(.init(x: x, y: y)), light = (c.redComponent + c.greenComponent + c.blueComponent) / 3
                    minimum = min(minimum, light); maximum = max(maximum, light)
                }
            }
            opaque = opaque && samples.allSatisfy { $0 >= 0.85 }
            content = content && maximum - minimum >= 0.10
            cardProofs.append(["frame": NSStringFromRect(card), "interiorAndMidEdgeAlpha": samples,
                               "contentLuminanceRange": maximum - minimum])
        }
        if cards.count == 2 {
            for fraction in fractions {
                let point = horizontal
                    ? CGPoint(x: (cards[0].maxX + cards[1].minX) / 2,
                        y: max(cards[0].minY, cards[1].minY) + min(cards[0].height, cards[1].height) * fraction)
                    : CGPoint(x: panel.minX + panel.width * fraction, y: (cards[0].minY + cards[1].maxY) / 2)
                outside.append(try color(point).alphaComponent)
            }
        }
        // A short horizontal tray must not leave an opaque full-height shell.
        for card in cards where horizontal && card.height < panel.height - 2 {
            let point = CGPoint(x: card.midX, y: card.minY > panel.minY + 1
                ? (panel.minY + card.minY) / 2 : (card.maxY + panel.maxY) / 2)
            if !cards.contains(where: { $0.contains(point) }) { outside.append(try color(point).alphaComponent) }
        }
        return (opaque && content && outside.allSatisfy { $0 <= 0.35 },
            ["file": url.lastPathComponent, "cards": cardProofs, "gapAndUnusedSpaceAlpha": outside,
             "minimumInteriorAlpha": 0.85, "maximumGapAlphaIncludingShadows": 0.35,
             "minimumContentLuminanceRange": 0.10, "scope": "Original WindowServer PNG; observed module bounds corroborated by opaque card interiors/edges, visible content and transparent inter-card gaps"])
    }
    private struct WarehouseViewport: Equatable {
        struct Item: Equatable { let identity: String; let frame: CGRect; let visible: CGRect }
        let viewport: CGRect
        let screenFrame: CGRect
        let scrollOffset: CGFloat
        let storedItemCount: Int
        let items: [Item]
        var onlyLatestEntriesVisible: Bool {
            let content = items.filter { $0.identity != "spacer" }
            guard abs(scrollOffset) <= 0.5, storedItemCount > 1, content.count == 1,
                  let camera = content.first, camera.identity == "camera" else { return false }
            return viewport.contains(camera.frame) &&
                abs(camera.frame.minX - viewport.minX - 6) <= 0.75 &&
                abs(camera.frame.minY - viewport.minY - 6) <= 0.75 &&
                abs(camera.frame.width - (viewport.width - 18) / 2) <= 0.75 &&
                abs(camera.frame.height - 40) <= 0.75
        }
        var receipt: [String: Any] {
            ["viewport": NSStringFromRect(viewport), "screenFrame": NSStringFromRect(screenFrame),
             "scrollOffset": scrollOffset, "storedItemCount": storedItemCount,
             "scope": "Actual NSCollectionView item identities and native clip intersections; no AX visibility substitute",
             "visibleItems": items.map { ["identity": $0.identity, "frame": NSStringFromRect($0.frame),
                                           "intersection": NSStringFromRect($0.visible)] }]
        }
    }
    private static func warehouseViewport(_ panel: NSWindow) throws -> WarehouseViewport {
        var pending = panel.contentView.map { [$0] } ?? [], scrolls: [NSScrollView] = []
        while let view = pending.popLast() {
            pending.append(contentsOf: view.subviews)
            if let scroll = view as? NSScrollView, scroll.documentView is NSCollectionView,
               !scroll.isHiddenOrHasHiddenAncestor, scroll.alphaValue > 0 { scrolls.append(scroll) }
        }
        guard panel.isVisible, scrolls.count == 1, let scroll = scrolls.first,
              let collection = scroll.documentView as? NSCollectionView else { throw Failure("One visible native warehouse is required") }
        let viewport = collection.convert(scroll.contentView.bounds, from: scroll.contentView).intersection(collection.visibleRect)
        let items = collection.indexPathsForVisibleItems().compactMap { index -> WarehouseViewport.Item? in
            guard let item = collection.item(at: index), !item.view.isHiddenOrHasHiddenAncestor,
                  item.view.alphaValue > 0, let identity = item.representedObject as? String else { return nil }
            let frame = collection.convert(item.view.bounds, from: item.view), visible = frame.intersection(viewport)
            guard !visible.isNull, visible.width > 0.5, visible.height > 0.5 else { return nil }
            return .init(identity: identity, frame: frame, visible: visible)
        }.sorted { $0.frame.minY == $1.frame.minY ? $0.frame.minX < $1.frame.minX : $0.frame.minY < $1.frame.minY }
        guard !viewport.isNull, viewport.width > 0, viewport.height > 0 else { throw Failure("Warehouse native clip is empty") }
        return .init(viewport: viewport, screenFrame: panel.convertToScreen(collection.convert(viewport, to: nil)),
            scrollOffset: scroll.contentView.bounds.minY, storedItemCount: collection.numberOfItems(inSection: 0), items: items)
    }
    private static func settledWarehouse(_ panel: NSWindow, latest: () -> Bool) async throws -> WarehouseViewport {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var previous: WarehouseViewport?
        while ContinuousClock.now < deadline {
            panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded()
            if let current = try? warehouseViewport(panel) {
                if latest(), abs(current.scrollOffset) <= 0.5, previous == current { return current }
                previous = current
            }
            try await Task.sleep(for: .milliseconds(60))
        }
        // Return the observed state so the named assertion and its original
        // pixels explain a real failure; never reset the user's scroll position.
        guard let previous else { throw Failure("Native warehouse did not appear") }
        return previous
    }
    private static func bounds(_ row: [String: Any]) -> CGRect? {
        guard let value = row[kCGWindowBounds as String] as? [String: Any] else { return nil }
        var rect = CGRect.zero
        return CGRectMakeWithDictionaryRepresentation(value as CFDictionary, &rect) ? rect : nil
    }
    private static func privacy(_ screen: NSScreen, backdrop: NSWindow, externalPID: Int32?) throws -> CGRect {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]],
              let index = rows.firstIndex(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == backdrop.windowNumber && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() }) else { throw Failure("Privacy backdrop not observed by WindowServer") }
        let display = CGDisplayBounds(number.uint32Value)
        guard backdrop.isOpaque, backdrop.level == .floating, let cover = bounds(rows[index]), cover.contains(display),
              ((rows[index][kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) >= 0.999 else { throw Failure("Opaque backdrop does not cover actual display") }
        for row in rows.prefix(index) {
            guard ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0.001, let rect = bounds(row), rect.intersects(display) else { continue }
            let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            if pid == getpid() || (externalPID != nil && pid == externalPID) { continue }
            if ExperienceV23DesktopPrivacy.allowsSystemMenuWindow(row) { continue }
            if try ExperienceV23DesktopPrivacy.allowsVerifiedZeroContributionScreenshot(row) { continue }
            throw ExperienceV23DesktopPrivacy.obstruction(row)
        }
        return display
    }
    private static func capture(_ name: String, window: NSWindow?, screen: NSScreen, backdrop: NSWindow,
                                externalPID: Int32?, output: URL, observing: NSWindow? = nil) throws -> [String: Any] {
        let rect = try privacy(screen, backdrop: backdrop, externalPID: externalPID), url = output.appendingPathComponent(name + ".png")
        if let observed = window ?? observing {
            let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
            guard observed.isVisible, observed.screen == screen,
                  let front = rows.firstIndex(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == observed.windowNumber && ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() }),
                  let back = rows.firstIndex(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == backdrop.windowNumber }), front < back else { throw Failure("Requested native window is not above the actual backdrop") }
        }
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-t", "png"] + (window.map { ["-o", "-l", String($0.windowNumber)] } ?? ["-R", "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))"]) + [url.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0, let data = try? Data(contentsOf: url), let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide > 4, bitmap.pixelsHigh > 4 else {
            try? FileManager.default.removeItem(at: url); throw Failure("WindowServer capture failed; no substitute produced")
        }
        do { _ = try privacy(screen, backdrop: backdrop, externalPID: externalPID) }
        catch { try? FileManager.default.removeItem(at: url); throw error }
        return ["file": url.lastPathComponent, "method": "WindowServer screencapture", "scope": window == nil ? "actual full display" : "actual window",
            "pixelsWide": bitmap.pixelsWide, "pixelsHigh": bitmap.pixelsHigh, "displayScale": screen.backingScaleFactor,
            "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), "renderFallback": false, "composited": false]
    }
    private struct StatusSurface: Equatable {
        let button: ObjectIdentifier
        let proxyNumber: Int
        let buttonFrame: CGRect
        let captureRect: CGRect
        let menuWindow: Int
        let menuPID: Int32
        let menuBounds: CGRect
        var receipt: [String: Any] {
            ["appKitProxyWindowNumber": proxyNumber, "buttonScreenFrame": NSStringFromRect(buttonFrame),
             "quartzCaptureRect": NSStringFromRect(captureRect), "menuWindowID": menuWindow,
             "menuOwnerPID": menuPID, "menuQuartzBounds": NSStringFromRect(menuBounds),
             "qualification": "Same visible NSStatusItem/button and stable native geometry; live authenticated menu-strip WindowServer coverage above the privacy backdrop"]
        }
    }
    private static func statusSurface(_ item: NSStatusItem, screen: NSScreen, backdrop: NSWindow) throws -> StatusSurface {
        guard item.isVisible, let button = item.button, let window = button.window,
              window.isVisible, window.alphaValue > 0.99, window.screen == screen,
              !button.isHiddenOrHasHiddenAncestor, button.alphaValue > 0.99, button.image?.isTemplate == true,
              let primary = NSScreen.screens.first,
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]],
              let back = rows.firstIndex(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == backdrop.windowNumber &&
                  ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() }) else { throw Failure("Visible installed status button/backdrop missing") }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard rect.width >= 18, rect.height >= 18, rect.width <= 2 * NSStatusBar.system.thickness,
              rect.height <= 2 * NSStatusBar.system.thickness, screen.frame.contains(rect),
              button.visibleRect.contains(button.bounds) else { throw Failure("Status button has no complete bounded native frame") }
        let quartz = CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height).integral
        guard let row = rows.prefix(back).first(where: { row in
            guard let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  [NSWindow.Level.mainMenu.rawValue, NSWindow.Level.statusBar.rawValue].contains(layer),
                  (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
                  ((row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) >= 0.999,
                  bounds(row)?.contains(quartz) == true else { return false }
            return ExperienceV23DesktopPrivacy.allowsSystemMenuWindow(row)
        }), let id = (row[kCGWindowNumber as String] as? NSNumber)?.intValue,
           let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, let menuBounds = bounds(row) else {
            throw Failure("Actual status-button rectangle is not covered by an authenticated visible menu strip")
        }
        // macOS may expose 2^32 as NSStatusBarWindow.windowNumber. It is an
        // AppKit proxy, not a CGWindowID; never truncate it or capture it with -l.
        return .init(button: ObjectIdentifier(button), proxyNumber: window.windowNumber, buttonFrame: rect,
            captureRect: quartz, menuWindow: id, menuPID: pid, menuBounds: menuBounds)
    }
    private static func captureStatusItem(_ item: NSStatusItem, screen: NSScreen, backdrop: NSWindow,
        externalPID: Int32?, output: URL) throws -> [String: Any] {
        _ = try privacy(screen, backdrop: backdrop, externalPID: externalPID)
        let before = try statusSurface(item, screen: screen, backdrop: backdrop), rect = before.captureRect
        let url = output.appendingPathComponent("visual-menu-icon.png")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-t", "png", "-R", "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))", url.path]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        var qualified = false
        do {
            _ = try privacy(screen, backdrop: backdrop, externalPID: externalPID)
            guard before == (try statusSurface(item, screen: screen, backdrop: backdrop)), process.terminationStatus == 0,
                  let data = try? Data(contentsOf: url), let bitmap = NSBitmapImageRep(data: data),
                  bitmap.pixelsWide == Int((rect.width * screen.backingScaleFactor).rounded()),
                  bitmap.pixelsHigh == Int((rect.height * screen.backingScaleFactor).rounded()) else { throw Failure("Native status-button capture identity or dimensions changed") }
            qualified = true
            var minimum: CGFloat = 1, maximum: CGFloat = 0
            for x in 0..<bitmap.pixelsWide { for y in 0..<bitmap.pixelsHigh {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { throw Failure("Status-button PNG pixel could not be read") }
                let light = (color.redComponent + color.greenComponent + color.blueComponent) / 3
                minimum = min(minimum, light); maximum = max(maximum, light)
            } }
            guard maximum - minimum >= 0.10 else { throw Failure("Native status-button rectangle contains no visible contrasting mark") }
            return ["file": url.lastPathComponent, "method": "WindowServer screencapture -R of measured status button",
                "pixelsWide": bitmap.pixelsWide, "pixelsHigh": bitmap.pixelsHigh, "displayScale": screen.backingScaleFactor,
                "nativeLuminanceRange": maximum - minimum, "nativeSurface": before.receipt,
                "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), "renderFallback": false, "composited": false]
        } catch {
            if !qualified { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }
    private static func menuPicture(_ item: NSStatusItem, screen: NSScreen, backdrop: NSWindow, externalPID: Int32?, output: URL) async throws -> [String: Any] {
        guard let menu = item.menu, let button = item.button else { throw Failure("Installed native status menu missing") }
        let anchor = try statusSurface(item, screen: screen, backdrop: backdrop).captureRect
        let probe = MenuProbe(menu), deadline = ProcessInfo.processInfo.systemUptime + 4
        let before = Set((CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []).compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue })
        NotificationCenter.default.addObserver(probe, selector: #selector(MenuProbe.began(_:)), name: NSMenu.didBeginTrackingNotification, object: menu)
        probe.onTick = { [weak probe] in
            guard let probe, !probe.finished else { return }
            if let began = probe.beganAt, ProcessInfo.processInfo.systemUptime - began >= 0.3 {
                probe.finished = true
                do {
                    let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] ?? []
                    let display = try privacy(screen, backdrop: backdrop, externalPID: externalPID)
                    let menus = rows.filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid() &&
                        !before.contains(($0[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0) &&
                        (($0[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0) >= NSWindow.Level.popUpMenu.rawValue &&
                        (($0[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0) > 0.001 &&
                        (bounds($0)?.height ?? 0) > 30 && bounds($0)?.intersects(display) == true }
                    guard !menus.isEmpty else { throw Failure("Tracking began but no actual menu window appeared") }
                    guard menus.contains(where: { row in
                        guard let frame = bounds(row) else { return false }
                        let horizontalGap = max(0, max(frame.minX - anchor.maxX, anchor.minX - frame.maxX))
                        return horizontalGap <= NSStatusBar.system.thickness && abs(frame.minY - anchor.maxY) <= 2 * NSStatusBar.system.thickness
                    }) else { throw Failure("The actual menu window is not anchored near the installed status button") }
                    probe.picture = try capture("visual-menu-open-desktop", window: nil, screen: screen, backdrop: backdrop, externalPID: externalPID, output: output)
                    probe.picture?["menuTrackingObserved"] = true
                    probe.picture?["menuWindowIDs"] = menus.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue }
                    probe.picture?["statusButtonQuartzAnchor"] = NSStringFromRect(anchor)
                    probe.picture?["menuQuartzFrames"] = menus.compactMap(bounds).map(NSStringFromRect)
                } catch { probe.error = error }
                probe.finished = true; menu.cancelTrackingWithoutAnimation()
            } else if ProcessInfo.processInfo.systemUptime >= deadline {
                probe.error = Failure("Installed menu did not begin native tracking"); probe.finished = true; menu.cancelTrackingWithoutAnimation()
            }
        }
        let timer = Timer(timeInterval: 0.08, target: probe, selector: #selector(MenuProbe.tick(_:)), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .default); RunLoop.main.add(timer, forMode: .eventTracking)
        defer { timer.invalidate(); probe.onTick = nil; NotificationCenter.default.removeObserver(probe); menu.cancelTrackingWithoutAnimation() }
        button.performClick(nil)
        while !probe.finished { try await Task.sleep(for: .milliseconds(80)) }
        if let error = probe.error { throw error }
        guard let picture = probe.picture else { throw Failure("Actual open-menu image missing") }; return picture
    }
}
#endif
