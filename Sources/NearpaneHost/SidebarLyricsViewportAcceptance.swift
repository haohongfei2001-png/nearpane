#if DEBUG && canImport(NearpaneLyricsModule)
import AppKit
import CryptoKit
import NearpaneUI

/// Spatial verification only. The injected lyric session deliberately owns no
/// player: never enable, press or seek its disabled playback controls.
@MainActor
enum SidebarLyricsViewportAcceptance {
    private struct Failure: LocalizedError {
        let text: String
        var errorDescription: String? { text }
        init(_ text: String) { self.text = text }
    }

    static func verify(in panel: NSWindow, modules: EmbeddedModules,
                       output: URL, name: String, viewportHeight: CGFloat = 192) async throws -> [String: Any] {
        guard modules.lyricsVerificationHeight == 192, !modules.lyricsVerificationOwnsSession,
              [160, 192].contains(viewportHeight), let content = panel.contentView else {
            throw Failure("Lyric viewport requires the scoped 192pt content and an explicit full or constrained viewport.")
        }
        // The playing model is always 192 pt. HostLyricsCard fits its view
        // down to LyricPanelLayout.minimumReadingHeight (160 pt). Neither
        // supported sidebar size should crop the transport or need scrolling.
        let minimumPanel = viewportHeight == 160
        let beforePanel = panel.frame
        content.layoutSubtreeIfNeeded()
        let scrolls = nativeViews(content).compactMap { $0 as? NSScrollView }
        let matches = scrolls.filter { scroll in
            guard scroll.window === panel, !scroll.isHiddenOrHasHiddenAncestor,
                  let document = scroll.documentView else { return false }
            guard abs(scroll.contentView.bounds.height - viewportHeight) <= 1,
                  abs(document.bounds.height - viewportHeight) <= 1 else { return false }
            // Other workspaces can have the same height. The minimum lyric
            // workspace is 224 pt wide. Also verify the actual AX controls
            // inside this exact viewport after real wheel events below.
            return !minimumPanel || (abs(scroll.contentView.bounds.width - 224) <= 1 &&
                abs(document.bounds.width - 224) <= 1 && scroll.accessibilityIdentifier() == "nearpane-lyrics-card")
        }
        guard matches.count == 1, let scroll = matches.first, let document = scroll.documentView else {
            try save(["passed": false, "expectedViewportHeight": viewportHeight, "matchingScrollers": matches.count,
                      "observedScrollers": scrolls.map {
                          ["clipBounds": NSStringFromRect($0.contentView.bounds),
                           "documentBounds": $0.documentView.map { NSStringFromRect($0.bounds) } ?? "missing",
                           "hidden": $0.isHiddenOrHasHiddenAncestor] as [String: Any]
                      }], to: output.appendingPathComponent(name + ".json"))
            throw Failure("Expected one fitted lyric viewport and document at \(viewportHeight)pt.")
        }
        let clip = scroll.contentView
        let originalOrigin = clip.bounds.origin
        let contentSize = document.bounds.size
        var boundsTimeline: [[String: Any]] = []
        func recordBounds(_ phase: String) {
            func rect(_ value: NSRect) -> [String: Double] {
                ["x": Double(value.minX), "y": Double(value.minY),
                 "width": Double(value.width), "height": Double(value.height)]
            }
            boundsTimeline.append(["phase": phase, "clip": rect(clip.bounds),
                                   "document": rect(document.bounds), "panel": rect(panel.frame)])
        }
        recordBounds("before-controls")
        // A fixture with no player has no heartbeat. Preparing the eight real
        // windows can outlast the production playing anchor. Supply just one
        // new sample of the same fixture before measuring either layout.
        let positionOnEntry = modules.lyricsVerificationPositionMS
        let identity = modules.lyricsVerificationModelIdentity
        guard let session = modules.lyricsVerificationSessionID,
              let recording = modules.lyricsVerificationRecordingFingerprint,
              modules.refreshLyricsVerificationPosition(),
              modules.lyricsVerificationModelIdentity == identity,
              modules.lyricsVerificationSessionID == session,
              modules.lyricsVerificationRecordingFingerprint == recording,
              modules.lyricsVerificationPositionMS != nil, !modules.lyricsVerificationOwnsSession else {
            throw Failure("The existing lyric fixture could not supply a position for the same recording.")
        }
        guard modules.showLyricsVerificationControls() else { throw Failure("The scoped lyric controls could not be shown.") }
        defer { _ = modules.clearLyricsVerificationControls() }
        try await Task.sleep(for: .milliseconds(250))
        content.layoutSubtreeIfNeeded()
        recordBounds("controls-presented")
        let before = accessibility(in: panel, around: clip)
        var dispatches: [[String: Any]] = []
        if minimumPanel { try await wheel(toBottom: true, scroll: scroll, panel: panel, records: &dispatches) }
        content.layoutSubtreeIfNeeded(); panel.displayIfNeeded()
        recordBounds(minimumPanel ? "after-native-wheel-bottom" : "full-viewport-readback")
        let viewport = panel.convertToScreen(clip.convert(clip.bounds, to: nil))
        let after = accessibility(in: panel, around: clip)
        let identifiedProgress = after.filter { $0.role == "AXSlider" && $0.identifier == "lyric-track-position" }
        // macOS 26 may expose AX wrappers without SwiftUI's metadata or an
        // NSView ancestry. This read-only spatial check requires the unique
        // slider inside the already-verified lyric viewport; it dispatches no
        // control action and retains every native-scroll and geometry check.
        let progressCandidates = identifiedProgress.isEmpty
            ? after.filter { $0.role == "AXSlider" && viewport.insetBy(dx: -1, dy: -1).contains($0.frame) }
            : identifiedProgress
        let positionAtReadback = modules.lyricsVerificationPositionMS
        let observation: [String: Any] = [
            "positionOnEntryMS": positionOnEntry as Any? ?? NSNull(),
            "positionAtReadbackMS": positionAtReadback as Any? ?? NSNull(),
            "controlsVisibleAtReadback": modules.lyricsVerificationControlsVisible,
            "playbackState": modules.lyricsVerificationPlaybackState,
            "refreshedFixtureAnchor": true
        ]
        let originalControls = before.filter { $0.identifier == "lyric-playback-toggle" || $0.role == "AXSlider" }.map(\.json)
        guard positionAtReadback != nil, modules.lyricsVerificationControlsVisible,
              modules.lyricsVerificationModelIdentity == identity,
              modules.lyricsVerificationSessionID == session,
              modules.lyricsVerificationRecordingFingerprint == recording,
              let playback = after.first(where: { $0.identifier == "lyric-playback-toggle" && $0.role == "AXButton" }),
              progressCandidates.count == 1, let progress = progressCandidates.first,
              viewport.insetBy(dx: -1, dy: -1).contains(playback.frame),
              viewport.insetBy(dx: -1, dy: -1).contains(progress.frame),
              playback.frame.width >= 29 && playback.frame.height >= 29,
              progress.frame.width > 20 && progress.frame.height > 1,
              clip.bounds.origin == originalOrigin, abs(clip.bounds.height - viewportHeight) <= 1,
              abs(clip.bounds.minY - document.bounds.minY) <= 1,
              abs(clip.bounds.maxY - document.bounds.maxY) <= 1,
              !minimumPanel || dispatches.count == 2,
              document.bounds.size == contentSize, panel.frame == beforePanel,
              !modules.lyricsVerificationOwnsSession else {
            let observed = after.filter { $0.identifier == "lyric-playback-toggle" || $0.role == "AXSlider" }.map(\.json)
            // The enclosing runner captures after defer clears the controls.
            let failed = output.appendingPathComponent(name + "-failure.png")
            let captured = (try? capturePanel(panel, at: failed)) != nil
            try save(["passed": false, "viewport": NSStringFromRect(viewport), "controls": observed,
                      "controlsBefore": originalControls, "playbackObservation": observation,
                      "beforeCleanupCapture": captured ? failed.lastPathComponent : "unavailable",
                      "clipBounds": NSStringFromRect(clip.bounds), "documentBounds": NSStringFromRect(document.bounds),
                      "beforeOrigin": NSStringFromPoint(originalOrigin), "nativeWheelDispatches": dispatches,
                      "expectedViewportHeight": viewportHeight, "boundsTimeline": boundsTimeline,
                      "panelFrameUnchanged": panel.frame == beforePanel, "matureContentSizeUnchanged": document.bounds.size == contentSize,
                      "realPlayerSessionOwned": modules.lyricsVerificationOwnsSession],
                     to: output.appendingPathComponent(name + ".json"))
            throw Failure("Playback and progress were not fully visible at the lyric board's required native size.")
        }
        let bottomOrigin = clip.bounds.origin
        let screenshot = output.appendingPathComponent(name + "-sidebar.png")
        try capturePanel(panel, at: screenshot)
        let bytes = try Data(contentsOf: screenshot)
        guard let bitmap = NSBitmapImageRep(data: bytes), bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else {
            throw Failure("Lyric viewport screenshot is not a native bitmap.")
        }
        _ = modules.clearLyricsVerificationControls()
        if minimumPanel { try await wheel(toBottom: false, scroll: scroll, panel: panel, records: &dispatches) }
        else { try await Task.sleep(for: .milliseconds(250)) }
        content.layoutSubtreeIfNeeded()
        recordBounds(minimumPanel ? "after-native-wheel-top" : "controls-cleared")
        guard abs(clip.bounds.minY - document.bounds.minY) <= 1, clip.bounds.origin == originalOrigin,
              abs(clip.bounds.height - viewportHeight) <= 1, !minimumPanel || dispatches.count == 4,
              panel.frame == beforePanel, document.bounds.size == contentSize else {
            try save(["passed": false, "expectedViewportHeight": viewportHeight,
                      "controlsBefore": originalControls, "controlsAtBottom": [playback.json, progress.json],
                      "playbackObservation": observation, "beforeCleanupCapture": screenshot.lastPathComponent,
                      "boundsTimeline": boundsTimeline, "nativeWheelDispatches": dispatches],
                     to: output.appendingPathComponent(name + ".json"))
            throw Failure("The lyric board did not return to its original reading viewport after native wheel input.")
        }
        let result: [String: Any] = ["passed": true,
            "viewportHeight": clip.bounds.height, "contentHeight": document.bounds.height,
            "viewportScreenFrame": NSStringFromRect(viewport),
            "beforeOrigin": NSStringFromPoint(originalOrigin), "bottomOrigin": NSStringFromPoint(bottomOrigin),
            "restoredOrigin": NSStringFromPoint(clip.bounds.origin),
            "controlsBefore": originalControls, "playbackObservation": observation,
            "controlsAtBottom": [playback.json, progress.json],
            "nativeWheelDispatches": dispatches, "directScrollOffsetWrite": false,
            "nativeWheelRequired": minimumPanel, "expectedViewportHeight": viewportHeight,
            "expectedContentHeight": viewportHeight, "naturalModelHeight": modules.lyricsVerificationHeight,
            "boundsTimeline": boundsTimeline,
            "panelFrameUnchanged": true, "matureContentSizeUnchanged": true,
            "playbackCommandInvoked": false, "realPlayerSessionOwned": false,
            "screenshot": ["file": screenshot.lastPathComponent, "pixelsWide": bitmap.pixelsWide,
                           "pixelsHigh": bitmap.pixelsHigh,
                           "sha256": SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()],
            "scope": "DEBUG controls presentation; actual native clip, disabled fixture AX frames and hit-tested AppKit wheel input; no playback qualification"]
        try save(result, to: output.appendingPathComponent(name + ".json"))
        return result
    }

    private static func capturePanel(_ panel: NSWindow, at screenshot: URL) throws {
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(panel.windowNumber), screenshot.path]
        capture.standardOutput = FileHandle.nullDevice; capture.standardError = FileHandle.nullDevice
        try capture.run(); capture.waitUntilExit()
        guard capture.terminationStatus == 0 else { throw Failure("Lyric viewport native screenshot failed.") }
    }

    private static func wheel(toBottom: Bool, scroll: NSScrollView, panel: NSWindow,
                              records: inout [[String: Any]]) async throws {
        guard let content = panel.contentView else { throw Failure("Missing lyric panel content.") }
        let clip = scroll.contentView
        var hit: NSView?
        var point = NSPoint.zero
        for fraction in [0.5, 0.2, 0.8] {
            let bounds = clip.bounds
            point = clip.convert(NSPoint(x: bounds.midX, y: bounds.minY + bounds.height * fraction), to: nil)
            let candidate = content.hitTest(content.convert(point, from: nil))
            var ancestor = candidate
            while let view = ancestor, !(view is NSScrollView) { ancestor = view.superview }
            if ancestor === scroll { hit = candidate; break }
        }
        guard let hit, hit.window === panel else { throw Failure("Native hit testing did not reach the lyric scroll responder.") }
        let screen = panel.convertPoint(toScreen: point)
        for _ in 0..<2 {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                wheelCount: 1, wheel1: toBottom ? -96 : 96, wheel2: 0, wheel3: 0) else {
                throw Failure("Native lyric wheel event unavailable.")
            }
            event.location = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.y)
            guard let wheel = NSEvent(cgEvent: event), wheel.type == .scrollWheel else {
                throw Failure("Native lyric wheel conversion failed.")
            }
            records.append(["direction": toBottom ? "bottom" : "top", "deltaY": wheel.scrollingDeltaY,
                            "responder": String(reflecting: Swift.type(of: hit)), "windowNumber": panel.windowNumber])
            hit.scrollWheel(with: wheel)
            try await Task.sleep(for: .milliseconds(180))
            content.layoutSubtreeIfNeeded()
        }
    }

    private struct AXEntry {
        let identifier, label, role: String
        let frame: NSRect
        let enabled: Bool?
        var json: [String: Any] {
            ["identifier": identifier, "label": label, "role": role,
             "frame": NSStringFromRect(frame), "enabled": enabled.map { $0 as Any } ?? NSNull()]
        }
    }

    /// A disabled fixture button is still a real spatial control. The ordinary
    /// action helper rightly rejects disabled targets, so this read-only walk
    /// records their actual public AX frames without dispatching an action.
    private static func accessibility(in panel: NSWindow, around clip: NSClipView) -> [AXEntry] {
        guard let content = panel.contentView else { return [] }
        var queue: [AnyObject] = [content]
        for root in nativeViews(content) where root === content || root.accessibilityRole() == .group {
            for y in stride(from: clip.bounds.minY + 6, to: clip.bounds.maxY, by: 12) {
                for x in stride(from: clip.bounds.minX + 6, to: clip.bounds.maxX, by: 12) {
                    let point = panel.convertPoint(toScreen: clip.convert(NSPoint(x: x, y: y), to: nil))
                    if let hit = root.accessibilityHitTest(point) { queue.append(hit as AnyObject) }
                }
            }
        }
        var visited = Set<ObjectIdentifier>(), entries: [AXEntry] = []
        while let object = queue.popLast(), visited.count < 2_000 {
            guard !(object is NSApplication), visited.insert(ObjectIdentifier(object)).inserted else { continue }
            if let window = object as? NSWindow, window !== panel { continue }
            if let view = object as? NSView {
                guard view.window === panel else { continue }
                queue.append(contentsOf: view.subviews)
            }
            if let object = object as? NSObject {
                func value(_ name: String) -> Any? {
                    let selector = NSSelectorFromString(name)
                    return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
                }
                let role = value("accessibilityRole") as? String ?? ""
                let identifier = value("accessibilityIdentifier") as? String ?? ""
                let label = value("accessibilityLabel") as? String ?? ""
                let selector = NSSelectorFromString("accessibilityFrame")
                if object.responds(to: selector), role == "AXSlider" || identifier == "lyric-playback-toggle" {
                    typealias Frame = @convention(c) (AnyObject, Selector) -> NSRect
                    let method = unsafeBitCast(object.method(for: selector), to: Frame.self)
                    let enabledSelector = NSSelectorFromString("isAccessibilityEnabled")
                    let enabled: Bool?
                    if let node = object as? any NSAccessibilityProtocol {
                        enabled = node.isAccessibilityEnabled()
                    } else if object.responds(to: enabledSelector) {
                        typealias Boolean = @convention(c) (AnyObject, Selector) -> Bool
                        let read = unsafeBitCast(object.method(for: enabledSelector), to: Boolean.self)
                        enabled = read(object, enabledSelector)
                    } else { enabled = nil }
                    entries.append(.init(identifier: identifier, label: label, role: role,
                                         frame: method(object, selector), enabled: enabled))
                }
                for relation in ["accessibilityChildren", "accessibilityContents", "accessibilityVisibleChildren", "accessibilityChildrenInNavigationOrder"] {
                    if let children = value(relation) as? [Any] { queue.append(contentsOf: children.map { $0 as AnyObject }) }
                }
                if let parent = value("accessibilityParent") { queue.append(parent as AnyObject) }
            }
        }
        return entries
    }

    private static func nativeViews(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(nativeViews)
    }

    private static func save(_ result: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .prettyPrinted]).write(to: url, options: .atomic)
    }
}
#endif
