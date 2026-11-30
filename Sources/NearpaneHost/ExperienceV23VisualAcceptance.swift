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
                            let frame = panel.frame, safe = native.visibleFrame, cards = materialFrames(panel, horizontal: side.isHorizontal)
                            let clearance: CGFloat
                            switch side {
                            case .left: clearance = frame.minX - safe.minX
                            case .right: clearance = safe.maxX - frame.maxX
                            case .top: clearance = safe.maxY - frame.maxY
                            case .bottom: clearance = frame.minY - safe.minY
                            }
                            let gap = cards.count == 2 ? (side.isHorizontal ? cards[1].minX - cards[0].maxX : cards[0].minY - cards[1].maxY) : nil
                            let aligned = cards.count < 2 || (side.isHorizontal ? abs(cards[0].minY - cards[1].minY) < 0.75 : abs(cards[0].maxX - cards[1].maxX) < 0.75)
                            let name = "visual-\(displayIndex)-\(configuration)-\(side.rawValue)-\(appearance == .aqua ? "light" : "dark")"
                            let detail: [String: Any] = ["panel": NSStringFromRect(frame), "safeFrame": NSStringFromRect(safe), "edgeInset": clearance,
                                "topInset": safe.maxY - frame.maxY, "moduleFrames": cards.map(NSStringFromRect), "moduleGap": gap as Any? ?? NSNull(),
                                "backingScale": panel.backingScaleFactor, "panelLevel": panel.level.rawValue]
                            try require(name, panel.isVisible && panel.level == .floating && safe.contains(frame) && cards.count == enabled.count && aligned &&
                                abs(clearance - WorkbenchVisualPolicy.outerEdgeInset) <= 0.75 &&
                                (side.isHorizontal || abs(safe.maxY - frame.maxY - WorkbenchVisualPolicy.menuBarGap) <= 0.75) &&
                                (gap == nil || abs(gap! - WorkbenchVisualPolicy.moduleGap) <= 0.75), detail)
                            for window in [panel as NSWindow?, nil] {
                                var shot = try capture(name + (window == nil ? "-desktop" : "-panel"), window: window, screen: native,
                                    backdrop: backdrops[displayIndex], externalPID: externalPID, output: output, observing: panel)
                                shot["geometry"] = detail; pictures.append(shot)
                            }
                        }
                    }
                }
            }
            guard statusItem.isVisible, let button = statusItem.button, let window = button.window, let screen = window.screen,
                  let index = NSScreen.screens.firstIndex(of: screen), button.image?.isTemplate == true else { throw Failure("Installed template menu-bar item is not visible") }
            menuScope = ["input": "NSStatusBarButton.performClick(nil), actual installed menu; not a physical pointer test",
                "appearanceObserved": button.effectiveAppearance.name.rawValue, "scaleObserved": window.backingScaleFactor,
                "unobservedRequestedMenuScales": [1.0, 2.0].filter { abs($0 - window.backingScaleFactor) > 0.01 },
                "appearanceScope": "Current real system menu-bar appearance only; no forced OS theme or resampled 1x/2x image"]
            pictures.append(try capture("visual-menu-normal-desktop", window: nil, screen: screen, backdrop: backdrops[index], externalPID: externalPID, output: output, observing: window))
            pictures.append(try capture("visual-menu-icon", window: window, screen: screen, backdrop: backdrops[index], externalPID: externalPID, output: output))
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
            if horizontal ? abs(rect.height - panel.frame.height) < 0.75 : abs(rect.width - panel.frame.width) < 0.75 { frames.append(rect) }
        }
        return frames.sorted { horizontal ? $0.minX < $1.minX : $0.maxY > $1.maxY }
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
    private static func menuPicture(_ item: NSStatusItem, screen: NSScreen, backdrop: NSWindow, externalPID: Int32?, output: URL) async throws -> [String: Any] {
        guard let menu = item.menu, let button = item.button else { throw Failure("Installed native status menu missing") }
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
                        (bounds($0)?.height ?? 0) > 30 && bounds($0)?.intersects(display) == true }
                    guard !menus.isEmpty else { throw Failure("Tracking began but no actual menu window appeared") }
                    probe.picture = try capture("visual-menu-open-desktop", window: nil, screen: screen, backdrop: backdrop, externalPID: externalPID, output: output)
                    probe.picture?["menuTrackingObserved"] = true
                    probe.picture?["menuWindowIDs"] = menus.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue }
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
