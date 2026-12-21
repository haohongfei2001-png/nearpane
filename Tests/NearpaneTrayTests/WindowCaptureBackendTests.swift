import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RiftletCapture

@MainActor private final class WindowLevelFixturePermission: InteractiveScreenshotPermissionChecking {
    func hasAccess() -> Bool { true }
    func requestAccess() -> Bool { Issue.record("Window-level fixture must not request capture permission"); return false }
}

@MainActor private final class WindowLevelFixtureCapture: InteractiveScreenshotCapturing {
    func capture(_ request: InteractiveScreenshotRequest, outputDirectory: URL) async throws -> InteractiveScreenshotFile {
        Issue.record("Window-level fixture must not capture any pixels")
        throw CancellationError()
    }
    func cancel() {}
}

@MainActor private final class WindowHitFixtureCapture: InteractiveScreenshotCapturing {
    var requests: [InteractiveScreenshotRequest] = []
    func capture(_ request: InteractiveScreenshotRequest, outputDirectory: URL) async throws -> InteractiveScreenshotFile {
        requests.append(request)
        throw CancellationError() // This fixture observes identity and never creates pixels.
    }
    func cancel() {}
}

/// Deterministic metadata/process regressions. Native selection and actual
/// window pixels are separately checked by the disposable desktop harness.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct WindowCaptureBackendTests {
    @Test func nativeHitSkipsOnlyOwnedWindowsAndStopsOnAnUnknownForeignWindow() {
        let point = CGPoint(x: -300, y: 500)
        var below: [Int] = []
        let selected = InteractiveScreenshotWindowHit.windowID(at: point, excluding: [90, 91]) { value, previous in
            #expect(value == point)
            below.append(previous)
            return previous == 0 ? 90 : previous == 90 ? 91 : 41
        }
        #expect(selected == 41 && below == [0, 90, 91])
        #expect(InteractiveScreenshotWindowHit.windowID(at: point, excluding: [90]) { _, _ in 90 } == nil)
        #expect(InteractiveScreenshotWindowHit.windowID(at: point, excluding: [90]) { _, _ in 0 } == nil)
        #expect(InteractiveScreenshotWindowHit.windowID(at: CGPoint(x: CGFloat.infinity, y: 1), excluding: []) { _, _ in
            Issue.record("Invalid coordinates must not reach WindowServer"); return 41
        } == nil)
    }

    @Test func windowSelectionUsesTheNativeHitWithoutFallingThroughToRectangleCandidates() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-window-hit-" + UUID().uuidString)
        let display = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
            quartzFrame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 1)
        let bounds = CGRect(x: 100, y: 100, width: 300, height: 200)
        var windows = [InteractiveScreenshotWindow(id: 41, ownerPID: 700, rect: bounds),
                       InteractiveScreenshotWindow(id: 42, ownerPID: 800, rect: bounds)]
        var nativeHit: UInt32? = 42
        let output = WindowHitFixtureCapture()
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: WindowLevelFixturePermission(), capturer: output, displays: { [display] },
            windows: { windows }, presentsPanels: false, windowHit: { _ in nativeHit })
        controller.start(mode: .window)
        defer { controller.cancel(); try? FileManager.default.removeItem(at: root) }
        let point = CGPoint(x: 200, y: 200)
        controller.pointerDown(at: point); controller.pointerUp(at: point)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while output.requests.isEmpty || controller.isCapturing, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(output.requests.count == 1 && output.requests.first?.target.window?.id == 42)
        let missingHits: [UInt32?] = [nil, 99]
        for hit in missingHits {
            nativeHit = hit
            controller.pointerDown(at: point); controller.pointerUp(at: point)
            #expect(!controller.isCapturing)
        }
        nativeHit = 41; controller.pointerDown(at: point)
        nativeHit = 42; controller.pointerUp(at: point)
        #expect(!controller.isCapturing)
        nativeHit = 41; controller.pointerDown(at: point)
        windows[0] = .init(id: 41, ownerPID: 999, rect: bounds)
        controller.pointerUp(at: point)
        #expect(!controller.isCapturing && output.requests.count == 1)
    }

    @Test func ownedWindowServerFixturesBindTheObservedNativeIDToTheRealCaptureRequest() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        let frame = CGRect(x: screen.visibleFrame.midX - 70, y: screen.visibleFrame.midY - 50, width: 140, height: 100)
        func makePanel(level: Int, color: NSColor) -> NSPanel {
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = NSWindow.Level(rawValue: level); panel.backgroundColor = color
            panel.isOpaque = color.alphaComponent == 1; panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.orderFrontRegardless(); panel.displayIfNeeded()
            return panel
        }
        let base = makePanel(level: 100, color: .blue)
        let front = makePanel(level: 101, color: .red)
        let selector = makePanel(level: 102, color: .white)
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let excluded: Set<Int> = [selector.windowNumber]
        let display = InteractiveScreenshotDisplay(id: 1, frame: screen.frame,
            quartzFrame: CGRect(x: screen.frame.minX, y: 0, width: screen.frame.width, height: screen.frame.height),
            scale: screen.backingScaleFactor)
        let windows = [front, base].map { InteractiveScreenshotWindow(id: UInt32($0.windowNumber), ownerPID: getpid(), rect: $0.frame) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-native-window-hit-" + UUID().uuidString)
        let output = WindowHitFixtureCapture()
        let controller = InteractiveScreenshotController(outputDirectory: root,
            permission: WindowLevelFixturePermission(), capturer: output, displays: { [display] },
            windows: { windows }, presentsPanels: false,
            windowHit: { InteractiveScreenshotWindowHit.windowID(at: $0, excluding: excluded) })
        controller.start(mode: .window)
        defer {
            controller.cancel()
            for panel in [selector, front, base] { panel.orderOut(nil); panel.close() }
            try? FileManager.default.removeItem(at: root)
        }
        for phase in ["opaque", "ignoresMouseEvents", "clear", "restored"] {
            front.ignoresMouseEvents = phase == "ignoresMouseEvents"
            front.isOpaque = phase != "clear"
            front.backgroundColor = phase == "clear" ? .clear : .red
            front.displayIfNeeded()
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            // WindowServer can still report the previous phase immediately
            // after displayIfNeeded. Settle the fixture before measuring a
            // single down/up. Never retry the actual capture or its assertions.
            var observed = 0
            var stable = 0
            repeat {
                let hit = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: selector.windowNumber)
                let opaque = phase == "opaque" || phase == "restored"
                if !controller.isCapturing, windows.contains(where: { Int($0.id) == hit }),
                   !opaque || hit == front.windowNumber {
                    stable = hit == observed ? stable + 1 : 1
                } else {
                    stable = 0
                }
                observed = hit
                if stable >= 5 { break }
                try await Task.sleep(for: .milliseconds(16))
            } while ContinuousClock.now < deadline
            try #require(stable >= 5, "Native fixture point did not settle: \(phase), \(observed)")
            // Do not assume that assigning a clear background makes every
            // NSPanel mouse-transparent on every macOS build. The actual
            // native mouse-down result defines this phase's expected target.
            print("native-window-hit phase=\(phase) systemWindow=\(observed) front=\(front.windowNumber) base=\(base.windowNumber)")
            let count = output.requests.count
            controller.pointerDown(at: point); controller.pointerUp(at: point)
            while output.requests.count == count, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(output.requests.count == count + 1)
            #expect(output.requests.last?.target.window?.id == UInt32(observed))
            #expect(output.requests.last?.target.window?.ownerPID == getpid())
        }
    }

    private func record(_ id: UInt32, pid: Int32 = 700, layer: Int = 0,
                        alpha: Double = 1, rect: CGRect) -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: id),
         kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowAlpha as String: NSNumber(value: alpha),
         kCGWindowBounds as String: rect.dictionaryRepresentation]
    }

    @Test func frontToBackIdentityIncludesModalPanelsAndExcludesEveryHostWindow() throws {
        let bounds = CGRect(x: 200, y: 100, width: 400, height: 300)
        let input = [
            record(90, pid: 99, layer: 0, rect: bounds), // Nearpane main window
            record(91, pid: 99, layer: NSWindow.Level.statusBar.rawValue, rect: bounds),
            record(11, layer: NSWindow.Level.modalPanel.rawValue, rect: bounds),
            record(12, layer: NSWindow.Level.popUpMenu.rawValue, rect: bounds),
            record(13, rect: bounds), // same application, different actual window
            record(14, pid: 800, rect: bounds)
        ]
        let windows = InteractiveScreenshotWindowDiscovery.windows(from: input,
            primaryScreenTop: 1080, excludingPID: 99)
        #expect(windows.map(\.id) == [11, 12, 13, 14])
        #expect(windows.first?.ownerPID == 700)
        #expect(windows.first?.rect == CGRect(x: 200, y: 680, width: 400, height: 300))
        // No sort by app, title, size or PID may change the topmost hit.
        #expect(windows.first(where: { $0.rect.contains(CGPoint(x: 250, y: 700)) })?.id == 11)
    }

    @Test func screenCoordinatesAndExcludedSurfacesDoNotSelectAnotherApplication() throws {
        let external = CGRect(x: -1280, y: -360, width: 800, height: 600)
        let input = [
            record(20, alpha: 0, rect: external),
            record(21, layer: -1, rect: external),
            record(22, layer: NSWindow.Level.screenSaver.rawValue, rect: external),
            record(0, rect: external),
            record(23, alpha: .nan, rect: external),
            record(24, rect: .zero),
            record(25, pid: 803, rect: external)
        ]
        let windows = InteractiveScreenshotWindowDiscovery.windows(from: input,
            primaryScreenTop: 900, excludingPID: 99)
        let selected = try #require(windows.first)
        #expect(windows.count == 1 && selected.id == 25 && selected.ownerPID == 803)
        #expect(selected.rect == CGRect(x: -1280, y: 660, width: 800, height: 600))
        #expect(InteractiveScreenshotGeometry.quartzRect(fromAppKit: selected.rect, primaryScreenTop: 900) == external)
    }

    @Test func fullDisplayDockHostCannotStealAnApplicationWindowHit() throws {
        // Native CI 0719: hovering the 390x248 fixture highlighted the complete
        // 1024x768 display and captured a Dock strip. The system host's bounds
        // are not the visible Dock pixels and cannot define an app-window hit.
        let display = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let fixture = CGRect(x: 45, y: 228, width: 390, height: 248)
        let system = [
            record(90, pid: 900, layer: Int(CGWindowLevelForKey(.dockWindow)), rect: display),
            record(91, pid: 901, layer: NSWindow.Level.mainMenu.rawValue, rect: display),
            record(92, pid: 902, layer: NSWindow.Level.statusBar.rawValue, rect: display)
        ]
        let point = CGPoint(x: 80, y: 332)
        let ordinary = InteractiveScreenshotWindowDiscovery.windows(from: system + [record(31, rect: fixture)],
            primaryScreenTop: 768, excludingPID: 99)
        #expect(ordinary.map(\.id) == [31])
        #expect(ordinary.first(where: { $0.rect.contains(point) })?.id == 31)
        // System-layer exclusions must not restore the old <=floating cutoff.
        let appPanels = [
            record(32, layer: NSWindow.Level.popUpMenu.rawValue, rect: fixture),
            record(33, layer: NSWindow.Level.modalPanel.rawValue, rect: fixture),
            record(34, layer: Int(CGWindowLevelForKey(.utilityWindow)), rect: fixture),
            record(31, rect: fixture)
        ]
        let panels = InteractiveScreenshotWindowDiscovery.windows(from: system + appPanels,
            primaryScreenTop: 768, excludingPID: 99)
        #expect(panels.map(\.id) == [32, 33, 34, 31])
        #expect(panels.first(where: { $0.rect.contains(point) })?.id == 32)
    }

    @Test func elevatedSystemBackingSurfacesCannotStealAWindowOnEitherDisplay() throws {
        let left = CGRect(x: -1280, y: -100, width: 1280, height: 800)
        let right = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let target = CGRect(x: 150, y: 150, width: 220, height: 167)
        let smallPanel = CGRect(x: 800, y: 400, width: 250, height: 350)
        let input = [
            record(81, pid: 900, layer: 21, rect: right),
            record(82, pid: 900, layer: 21, rect: left),
            record(83, pid: 900, layer: 21, rect: smallPanel),
            record(41, pid: 700, layer: NSWindow.Level.floating.rawValue, rect: target),
            record(42, pid: 700, layer: 21, rect: right),
            record(43, pid: 900, layer: 0, rect: left)
        ]
        var queried: [Int32] = []
        let windows = InteractiveScreenshotWindowDiscovery.windows(from: input,
            primaryScreenTop: 1080, excludingPID: 99, displayBounds: [left, right],
            isSystemHost: { pid in queried.append(pid); return pid == 900 })
        #expect(windows.map(\.id) == [83, 41, 42, 43])
        #expect(queried == [900, 700])
        #expect(windows.first(where: { $0.rect.contains(CGPoint(x: 200, y: 900)) })?.id == 41)
    }

    @Test func sizeBadgeSurvivesAGapBetweenOffsetDisplays() {
        let left = CGRect(x: -800, y: 400, width: 800, height: 600)
        let right = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let gap = CGRect(x: -500, y: 20, width: 600, height: 460)
        let frames = [left, right]
        #expect(!frames.contains { $0.contains(CGPoint(x: gap.midX, y: gap.midY)) })
        #expect(InteractiveScreenshotController.labelDisplay(for: gap, frames: frames) == 1)
        #expect(InteractiveScreenshotController.labelDisplay(for: gap, frames: [right, left]) == 0)
        #expect(InteractiveScreenshotController.labelDisplay(for: CGRect(x: -20, y: 500, width: 40, height: 60),
                                                             frames: frames) == 1)
        #expect(InteractiveScreenshotController.labelDisplay(for: CGRect(x: -200, y: 80, width: 60, height: 60),
                                                             frames: frames) == nil)
    }

    @Test func regionAndDisplayNeverEnumerateWindowsAndRightClickCancels() throws {
        _ = NSApplication.shared
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let rect = CGRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2048, y: 100, width: 320, height: 200)
        let display = InteractiveScreenshotDisplay(id: 1, frame: rect, quartzFrame: rect, scale: 1)
        var enumerations = 0
        let controller = InteractiveScreenshotController(outputDirectory: FileManager.default.temporaryDirectory,
            permission: WindowLevelFixturePermission(), capturer: WindowLevelFixtureCapture(),
            displays: { [display] }, windows: { enumerations += 1; return [] }, presentsPanels: true)
        controller.start(mode: .region)
        defer { controller.cancel() }
        controller.updateMode(.fullScreen)
        controller.updateMode(.region)
        let number = try #require(controller.selectionWindowIDs.first)
        let view = try #require(NSApp.windows.first { $0.windowNumber == number }?.contentView)
        controller.pointerDown(at: CGPoint(x: rect.minX + 10, y: rect.minY + 15))
        controller.pointerDragged(to: CGPoint(x: rect.maxX - 10, y: rect.maxY - 15))
        #expect(enumerations == 0)
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: number, context: nil, eventNumber: 1,
            clickCount: 1, pressure: 1))
        view.rightMouseDown(with: event)
        #expect(controller.selectionWindowIDs.isEmpty)
    }

    @Test(arguments: [1, 2])
    func incrementalOverlayMatchesAnIndependentFullRedraw(scale: Int) throws {
        _ = NSApplication.shared
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 400)
        let view = InteractiveScreenshotSelectionView(frame: bounds)
        view.mode = .region
        let w = 640 * scale, h = 400 * scale
        func surface() throws -> CGContext {
            try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        func paint(_ context: CGContext, _ areas: [CGRect]) {
            guard !areas.isEmpty else { return }
            NSGraphicsContext.saveGraphicsState()
            context.saveGState()
            defer { context.restoreGState(); NSGraphicsContext.restoreGraphicsState() }
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            context.clip(to: areas)
            context.clear(bounds)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            view.draw(areas.reduce(CGRect.null) { $0.union($1) })
            context.flush()
        }
        let incremental = try surface(), full = try surface()
        let live = try #require(incremental.data), reference = try #require(full.data)
        // A real view paints the initial dim layer before the first drag.
        paint(incremental, [bounds])
        let initialShade = live.load(fromByteOffset: 3, as: UInt8.self)
        #expect(initialShade > 0)
        let sequence: [(CGRect?, Bool)] = [
            (CGRect(x: 40, y: 90, width: 400, height: 220), true),
            (CGRect(x: 40, y: 90, width: 401, height: 220), true),
            (CGRect(x: 40.5, y: 90.5, width: 401, height: 220), true),
            (CGRect(x: 10, y: 5, width: 100, height: 60), true),
            (CGRect(x: 460, y: 315, width: 200, height: 100), true),
            (CGRect(x: -100, y: -40, width: 800, height: 600), false),
            (CGRect(x: -100, y: -40, width: 800, height: 600), true),
            (CGRect(x: -800, y: 0, width: 220, height: 180), false),
            (CGRect(x: -810, y: 2, width: 220, height: 180), false),
            (nil, false),
            (CGRect(x: -810, y: 2, width: 220, height: 180), false),
            (nil, false),
            (CGRect(x: 80, y: 110, width: 118, height: 50), true),
            (nil, false)
        ]
        for (index, state) in sequence.enumerated() {
            let areas = view.updateHighlight(state.0, showsSize: state.1)
            if index == 1 {
                let pixels = areas.reduce(CGFloat.zero) { $0 + $1.width * $1.height }
                #expect(pixels < bounds.width * bounds.height / 20)
            }
            if (8...11).contains(index) { #expect(areas.isEmpty) }
            if index == 0 || index >= 12 {
                #expect(!areas.isEmpty && !areas.contains(bounds))
            }
            paint(incremental, areas)
            paint(full, [bounds])
            if index != 5 && index != 6 {
                #expect(live.load(fromByteOffset: 3, as: UInt8.self) == initialShade,
                        "The untouched desktop changed brightness at step \(index)")
            }
            try #require(memcmp(live, reference, w * h * 4) == 0, "Mismatched overlay at step \(index) on \(scale)x")
        }
    }

    @Test func invalidPressClearsTheOldHighlightAndCannotCompleteAnEarlierGesture() async throws {
        _ = NSApplication.shared
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let rect = CGRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2048,
                          y: 10_000, width: 240, height: 160)
        let display = InteractiveScreenshotDisplay(id: 1, frame: rect, quartzFrame: rect, scale: 1)
        let point = CGPoint(x: rect.midX, y: rect.midY)
        let target = InteractiveScreenshotWindow(id: 21, ownerPID: 228, rect: rect.insetBy(dx: 40, dy: 40))
        var hit: UInt32? = 21
        let output = WindowHitFixtureCapture()
        let controller = InteractiveScreenshotController(outputDirectory: FileManager.default.temporaryDirectory,
            permission: WindowLevelFixturePermission(), capturer: output, displays: { [display] },
            windows: { [target] }, presentsPanels: true, pointerLocation: { point }, windowHit: { _ in hit })
        controller.start(mode: .window)
        defer { controller.cancel() }
        let number = try #require(controller.selectionWindowIDs.first)
        let view = try #require(NSApp.windows.first { $0.windowNumber == number }?.contentView)
        func shade() throws -> (outside: CGFloat, inside: CGFloat) {
            let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let outside = try #require(image.colorAt(x: 8, y: 8))
            let inside = try #require(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2))
            return (outside.alphaComponent, inside.alphaComponent)
        }
        controller.pointerDown(at: point)
        let selected = try shade()
        #expect(selected.inside < selected.outside)
        // The original mouse-up went elsewhere. The replacement press lands
        // on an ineligible surface and must retire the old press immediately.
        hit = nil
        controller.pointerDown(at: point)
        // Verify the highlight itself, not a flash on the unselected desktop.
        let cleared = try shade()
        #expect(cleared.inside > selected.inside)
        #expect(cleared.inside == cleared.outside)
        #expect(cleared.outside == selected.outside)
        hit = 21
        controller.pointerUp(at: point)
        #expect(!controller.isCapturing)
        await Task.yield()
        #expect(output.requests.isEmpty)
    }

    @Test func actualSelectionPanelRetainsItsLevelAndFullScreenInputPixels() async throws {
        _ = NSApplication.shared
        let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let rect = CGRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2048,
                          y: desktop.isNull ? 10_000 : desktop.maxY + 2048, width: 160, height: 100)
        let display = InteractiveScreenshotDisplay(id: 1, frame: rect, quartzFrame: rect, scale: 1)
        let controller = InteractiveScreenshotController(outputDirectory: FileManager.default.temporaryDirectory,
            permission: WindowLevelFixturePermission(), capturer: WindowLevelFixtureCapture(),
            displays: { [display] }, windows: { [] }, presentsPanels: true)
        controller.start(mode: .window)
        defer { controller.cancel() }
        let number = try #require(controller.selectionWindowIDs.first)
        let panel = try #require(NSApp.windows.first { $0.windowNumber == number } as? NSPanel)
        #expect(panel.isFloatingPanel && panel.level == InteractiveScreenshotController.selectionWindowLevel)
        #expect(panel.level.rawValue > NSWindow.Level.popUpMenu.rawValue)
        #expect(InteractiveScreenshotController.controlsWindowLevel.rawValue > panel.level.rawValue)
        try await Task.sleep(for: .milliseconds(50))
        let rows = try #require(CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number)) as? [[String: Any]])
        let observed = try #require(rows.first { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == number })
        #expect((observed[kCGWindowLayer as String] as? NSNumber)?.intValue == InteractiveScreenshotController.selectionWindowLevel.rawValue)
        // Render the actual production selection view after its pointer update.
        // This is an owned AppKit component regression; native event delivery
        // and host-free screen pixels remain the desktop harness's assertions.
        controller.updateMode(.fullScreen)
        controller.pointerMoved(CGPoint(x: rect.midX, y: rect.midY))
        let view = try #require(panel.contentView)
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 100,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32))
        let pixels = try #require(bitmap.bitmapData)
        pixels.initialize(repeating: 0, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var minimum: CGFloat = 1, maximum: CGFloat = 0, colorDifference: CGFloat = 0
        for y in 3..<(bitmap.pixelsHigh - 3) {
            for x in 3..<(bitmap.pixelsWide - 3) {
                let color = try #require(bitmap.colorAt(x: x, y: y))
                minimum = min(minimum, color.alphaComponent); maximum = max(maximum, color.alphaComponent)
                colorDifference = max(colorDifference, abs(color.redComponent - color.greenComponent), abs(color.greenComponent - color.blueComponent))
            }
        }
        #expect(minimum >= 1.0 / 255 && maximum <= 0.02) // A transparent hole or opaque replacement both fail.
        #expect(colorDifference <= 1.0 / 255)
        controller.cancel()
        #expect(!panel.isVisible && controller.selectionWindowIDs.isEmpty)
    }

    private struct NativeOutputFixture {
        let root: URL
        let executable: URL
        let captures: URL
        let png: Data
    }

    private func fixture() throws -> NativeOutputFixture {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("nearpane-window-backend-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let context = try #require(CGContext(data: nil, width: 24, height: 12,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 24, height: 12))
        let image = try #require(context.makeImage()), data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        let executable = root.appendingPathComponent("owned-capture-fixture")
        // Exercise a legitimate native-tool write that replaces its reservation
        // inode. No system permission or screenshot is used by this test.
        let script = """
        #!/bin/sh
        for output do :; done
        printf '%s' '\((data as Data).base64EncodedString())' | /usr/bin/base64 -D > "$output.temporary"
        /bin/mv -f "$output.temporary" "$output"
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return .init(root: root, executable: executable, captures: root.appendingPathComponent("captures"), png: data as Data)
    }

    private func request() -> InteractiveScreenshotRequest {
        let display = InteractiveScreenshotDisplay(id: 1,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
        let rect = CGRect(x: 100, y: 200, width: 320, height: 200)
        return .init(id: UUID(), sessionID: UUID(), mode: .window, options: .init(),
            target: .init(rect: rect,
                quartzRect: InteractiveScreenshotGeometry.quartzRect(fromAppKit: rect, primaryScreenTop: 900),
                displays: [display], window: .init(id: 42, ownerPID: 700, rect: rect)))
    }

    @Test func systemWindowOutputRemainsProvisionalUntilExactRequestIsAdmitted() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let backend = InteractiveScreenshotSystemCapture(executableURL: f.executable)
        let file = try await backend.capture(request(), outputDirectory: f.captures)
        let pending = try #require(file.pendingOutput)
        #expect(file.data == f.png)
        #expect(FileManager.default.fileExists(atPath: file.sourceURL.path))
        pending.discardUnlessAcknowledged()
        #expect(!FileManager.default.fileExists(atPath: file.sourceURL.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.captures.path).isEmpty)

        let admitted = try await backend.capture(request(), outputDirectory: f.captures)
        try #require(admitted.pendingOutput).acknowledge()
        admitted.pendingOutput?.discardUnlessAcknowledged()
        #expect(try Data(contentsOf: admitted.sourceURL) == f.png)
    }

    @Test func cancellingAfterNativeWriteCannotResurrectAnImageOnNextLaunch() async throws {
        let f = try fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let backend = InteractiveScreenshotSystemCapture(executableURL: f.executable,
            terminationDeliveryDelayNanoseconds: 500_000_000)
        let capture = Task { try await backend.capture(request(), outputDirectory: f.captures) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        func nativeWriteIsPresent() -> Bool {
            if let files = FileManager.default.enumerator(at: f.captures, includingPropertiesForKeys: nil) {
                for case let url as URL in files where url.pathExtension == "png" {
                    if (try? Data(contentsOf: url)) == f.png { return true }
                }
            }
            return false
        }
        var observed = false
        while ContinuousClock.now < deadline, !observed {
            observed = nativeWriteIsPresent()
            if !observed { try await Task.sleep(for: .milliseconds(10)) }
        }
        try #require(observed, "Fixture must finish writing before cancellation")
        backend.cancel()
        do {
            _ = try await capture.value
            Issue.record("Cancelled native output was delivered")
        } catch is CancellationError { }
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.captures.path).isEmpty)
    }
}
