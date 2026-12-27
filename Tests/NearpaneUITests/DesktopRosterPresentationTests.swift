import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI

/// A plain result holder cannot invalidate the SwiftUI tree while it is being rendered.
@MainActor private final class RendererAccessibilitySample {
    var reducesTransparency: Bool?
}

@MainActor private struct RendererEnvironmentReadback<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    let content: Content
    let sample: RendererAccessibilitySample

    init(content: Content, sample: RendererAccessibilitySample) {
        self.content = content; self.sample = sample
    }

    var body: some View {
        sample.reducesTransparency = reducesTransparency
        return content
    }
}

@MainActor struct DesktopRosterPresentationTests {
    @Test(arguments: [true, false])
    func onlyRemovedScrollPositionsReturnToTheFirstCard(horizontal: Bool) {
        func sample(_ length: CGFloat, _ origin: CGFloat, viewport: CGFloat = 144,
                    display: String = "A", height: CGFloat = 162) -> DesktopSurface.RosterScroll {
            let geometry = ScrollGeometry(contentOffset: horizontal ? CGPoint(x: origin, y: 0) : CGPoint(x: 0, y: origin),
                contentSize: horizontal ? CGSize(width: length, height: 240) : CGSize(width: 240, height: length),
                contentInsets: EdgeInsets(),
                containerSize: horizontal ? CGSize(width: viewport, height: 240) : CGSize(width: 240, height: viewport))
            return .init(geometry: geometry, display: display, card: CGSize(width: 240, height: height), horizontal: horizontal)
        }
        let eight = sample(1349, 640), three = sample(501, 357)
        #expect(three.lostOrigin(from: eight))
        for offset in [CGFloat(0), 120, 357] {
            #expect(!three.lostOrigin(from: sample(1349, offset)))
        }
        #expect(!eight.lostOrigin(from: three))
        #expect(!eight.lostOrigin(from: eight))
        #expect(!sample(501, 319, viewport: 182).lostOrigin(from: eight))
        #expect(!sample(501, 357, display: "B").lostOrigin(from: eight))
        #expect(!sample(442, 298, height: 142).lostOrigin(from: sample(484, 340, height: 156)))
        #expect(!sample(1259, 640, height: 414).lostOrigin(from: sample(3368, 640, height: 414)))
    }

    #if DEBUG
    @Test(arguments: [SurfaceEdge.top, .bottom, .left, .right])
    func nativeGroupCheckUsesTheBoardWidthOnEveryEdge(edge: SurfaceEdge) throws {
        let ratio = 1470.0 / 956
        for count in [1, 3, 8] {
            let layout = DualSurfaceLayout(width: edge.isHorizontal ? 1470 : 240,
                height: edge.isHorizontal ? 240 : 923, enabledModuleIDs: [BuiltinCatalog.desktop],
                buttonCount: 1, activeModuleID: BuiltinCatalog.desktop, edge: edge,
                spaceCount: count, displayAspectRatio: ratio)
            let expected = try #require(SidebarDesktopVerification.expectedGroupCard(in: layout, displayAspectRatio: ratio))
            #expect(expected.width == 240)
            #expect(abs(expected.height - (224 / ratio + 16)) < 0.001)
            #expect(abs(layout.content.spaceCardSize.width - expected.width) < 0.001)
            #expect(abs(layout.content.spaceCardSize.height - expected.height) < 0.001)
        }
    }
    #endif

    @Test func glassChangesTheBackdropWhileWindowPixelsAndCaptionInkStayOpaque() throws {
        let source = try #require(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Leave the right half transparent, as an app can do in its own window.
        source.setFillColor(red: 0.8, green: 0.18, blue: 0.35, alpha: 1)
        source.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let image = try #require(source.makeImage())
        for scheme in [ColorScheme.light, .dark] {
            func render(_ transparency: Double?) throws -> (NSBitmapImageRep, Bool) {
                var glass = PanelGlassSettings()
                glass.overallTransparency = transparency
                glass.innerTransparency = 0
                let view = DesktopWindowCard(label: "窗口 Window", icon: nil, image: image, pictureSize: CGSize(width: 120, height: 60))
                    .frame(width: 144).background {
                        if transparency != nil { SurfaceGlass(radius: 9, settings: glass) }
                    }
                    .environment(\.colorScheme, scheme)
                // ImageRenderer has its own accessibility environment. Observe it
                // beside SurfaceGlass; the system preference is neither injected
                // into the read-only key nor used as a proxy for this renderer.
                let sample = RendererAccessibilitySample()
                let renderer = ImageRenderer(content: RendererEnvironmentReadback(content: view, sample: sample))
                renderer.scale = 2
                let result = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                if let transparency, let dir = ProcessInfo.processInfo.environment["NEARPANE_ROSTER_SAMPLE_DIR"] {
                    let name = "card-\(scheme == .dark ? "dark" : "light")-\(Int(transparency)).png"
                    try #require(result.representation(using: .png, properties: [:]))
                        .write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
                }
                return (result, try #require(sample.reducesTransparency))
            }
            let (solid, reduceTransparency) = try render(0)
            let (clear, clearReducesTransparency) = try render(100)
            let (foreground, foregroundReducesTransparency) = try render(nil)
            try #require(reduceTransparency == clearReducesTransparency && reduceTransparency == foregroundReducesTransparency)
            #expect(solid.pixelsWide == clear.pixelsWide && solid.pixelsHigh == clear.pixelsHigh)
            func color(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> NSColor {
                try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            }
            for x in [85, 205] {
                let pixel = try color(clear, x, 58)
                let reference = try color(solid, x, 58)
                #expect(pixel.alphaComponent == 1 && pixel == reference)
                if x == 85 {
                    #expect(pixel.redComponent > pixel.greenComponent + 0.3)
                } else {
                    #expect(scheme == .light ? pixel.redComponent > 0.85 : pixel.redComponent < 0.3)
                }
            }
            // Only the intrinsic glyph interiors are fully covered. Antialiased edges naturally blend.
            // Decode an opaque reference in the same bitmap color space as the caption.
            let rgb = scheme == .light ? [36.0, 36, 36] : [244.0, 244, 244]
            let swatch = Color(.sRGB, red: rgb[0]/255, green: rgb[1]/255, blue: rgb[2]/255).frame(width: 2, height: 2)
            let referenceImage = try #require(ImageRenderer(content: swatch).cgImage)
            let expected = try color(NSBitmapImageRep(cgImage: referenceImage), 0, 0)
            var ink = 0, changedInk = 0, nonNeutralInk = 0
            for y in 124..<(clear.pixelsHigh - 4) {
                for x in 0..<180 {
                    let pixel = try color(foreground, x, y)
                    if pixel.alphaComponent == 1 {
                        ink += 1
                        let reference = try color(solid, x, y)
                        let transparent = try color(clear, x, y)
                        if pixel != reference || pixel != transparent { changedInk += 1 }
                        if pixel != expected { nonNeutralInk += 1 }
                    }
                }
            }
            #expect(ink > 25)
            #expect(changedInk == 0, "Fully covered caption pixels must not inherit glass opacity")
            #expect(nonNeutralInk == 0, "Caption ink uses the V2 neutral foreground in both appearances")
            let outside = try color(clear, 278, 58)
            let glassPixel = try color(solid, 278, 58)
            if reduceTransparency {
                #expect(glassPixel.alphaComponent == 1 && outside.alphaComponent == 1)
            } else {
                #expect(glassPixel.alphaComponent == 1 && outside.alphaComponent == 0)
            }
        }
    }

    @Test func selectedNativeRosterKeepsItsCardGeometryAndScrollsWithoutShrinking() async throws {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore(), includeSampleModules: false)
        await host.start()
        // This roster fixture supplies no notebook domain. Keep its original,
        // explicitly varied voice/tray/clock combinations independent of presets.
        await host.handle(.setEnabled(BuiltinCatalog.memo, false))
        let controller = EdgeWindowController(host: host)
        defer { controller.close(); host.stop() }
        let frame = SurfaceRect(width: 1800, height: 1440)
        let screen = ScreenGeometry(id: "fixture-display", frame: frame, visibleFrame: frame)
        var settings = DisplaySettings()
        settings.measures[.panelWidth] = Measure(220)
        settings.measures[.panelHeight] = Measure(frame.height)
        settings.glass.overallTransparency = 100
        await host.setDisplaySettings(settings, id: screen.id)
        let clock = BuiltinCatalog.clock
        let window = try #require(controller.window)
        let surface = try #require(window.contentView)
        for (voice, tray, pinClock, primary, count) in [(true,true,true,true,6), (true,true,false,true,6),
                (true,false,false,true,1), (false,false,true,true,1), (false,false,true,false,1), (false,false,false,true,1),
                (true,true,true,true,18)] {
            await host.handle(.setEnabled(BuiltinCatalog.voice, voice))
            await host.handle(.setEnabled(BuiltinCatalog.screenshots, tray))
            await host.handle(.setEnabled(clock, pinClock))
            let now = Date(), up = ProcessInfo.processInfo.systemUptime
            let windows = (1...count).map { n in
                let r = SurfaceRect(x: Double(4 * n), y: 20, width: 1640, height: n.isMultiple(of: 2) ? 560 : 720)
                return WindowObservation(id: "fixture-\(n)", displayID: screen.id, bounds: r, membership: .unknown,
                    confidence: .unknown, metadata: .init(number: UInt32(n), pid: 100000, launchMicroseconds: 100,
                    element: nil, globalFrame: r, frontToBack: n - 1, minimized: false, fullScreen: false, isOnscreen: true,
                    onActiveDesktop: true, hasCatalogGeometry: true))
            }
            let sample = DesktopSnapshot.observed(.init(session: UUID(), revision: 1, parentPID: 1, fixtureWindows: windows.compactMap { $0.metadata?.number },
                anchors: [], experimentalSpaces: false), from: now, to: now, build: "fixture", topology: "one",
                consistent: true, separateSpaces: true, displays: [.init(id: screen.id, frame: frame, rotationDegrees: 0,
                    backingScale: 1, usable: frame)], scopes: [], windows: windows, evidence: .init(population: .markedFixture,
                    accessibility: .denied, spaces: .unavailable, rows: [], windowLimitReached: false, beganUptime: up, endedUptime: up))
            host.bus.resetDesktopSession()
            try #require(host.bus.acceptDesktop(sample))
            let content: PanelContent = voice || tray || (pinClock && primary) ? .full : .spacesOnly
            controller.place(on: screen, primary: primary ? screen.id : "other-display", content: content)
            controller.domainSelection.selectManually(BuiltinCatalog.desktop)
            controller.place(on: screen, primary: primary ? screen.id : "other-display", content: content)
            // The live roster intentionally renders only for a presented panel. Exercise
            // that existing lifecycle with synthetic observations and no domain services.
            controller.presentIfNeeded()
            try #require(window.isVisible && !window.isKeyWindow)
            let hosting = try #require(surface.subviews.first { $0 is NSHostingView<EdgeSurfaceView> })
            let fullPanel = try #require(settings.panel(on: screen, fallbackEdge: .right))
            let preferences = DualSurfacePolicy.enabled(host.registry.preferences, content: content)
            let composition = DualSurfaceLayout(width: fullPanel.width, height: fullPanel.height,
                settings: settings, content: content, enabledModuleIDs: preferences.map(\.id),
                buttonCount: DualSurfacePolicy.buttons(preferences).count,
                activeModuleID: BuiltinCatalog.desktop, edge: .right, spaceCount: count,
                displayAspectRatio: frame.width / frame.height,
                viewport: .init(width: fullPanel.width, height: fullPanel.height))
            let layout = composition.content
            #expect(layout.windowArea.height == WorkbenchVisualPolicy.panelHeight)
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            repeat {
                surface.layoutSubtreeIfNeeded()
                surface.displayIfNeeded()
                if abs(hosting.bounds.height - composition.height) <= 2 { break }
                try await Task.sleep(for: .milliseconds(20))
            } while ContinuousClock.now < deadline
            try #require(abs(hosting.bounds.height - composition.height) <= 2)
            #expect(controller.domainSelection.activeModuleID == BuiltinCatalog.desktop)
            let pixels = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: pixels)
            if let dir = ProcessInfo.processInfo.environment["NEARPANE_ROSTER_SAMPLE_DIR"] {
                try #require(pixels.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath:dir).appendingPathComponent("roster-\(voice)-\(tray)-\(pinClock)-\(primary)-\(count).png"))
            }
            // V2 gives every Space the full display ratio plus 8pt internal glass.
            // Window images keep their own size and offset inside that stable canvas;
            // the old per-window card heights and 18pt captions no longer apply.
            let scale = CGFloat(pixels.pixelsWide) / hosting.bounds.width
            let inset = 8.0, cardWidth = WorkbenchVisualPolicy.panelWidth, rowGap = 8.0
            let displayScale = (cardWidth - 2 * inset) / frame.width
            let cardHeight = frame.height * displayScale + 2 * inset
            #expect(layout.spaceCardSize.width == cardWidth)
            #expect(abs(layout.spaceCardSize.height - cardHeight) < 0.0001)
            #expect(abs(hosting.bounds.height - min(fullPanel.height, layout.contentHeight)) <= 2)
            let viewportBottom = min(Double(hosting.bounds.height), layout.windowArea.y + layout.windowArea.height)
            let imageFrames: [CGRect] = windows.enumerated().map { index, window in
                let r = window.bounds
                return CGRect(x: inset + r.x * displayScale,
                    y: layout.windowArea.y + Double(index) * (cardHeight + rowGap) + inset + r.y * displayScale,
                    width: r.width * displayScale, height: r.height * displayScale)
            }
            let visibleImages = imageFrames.prefix { $0.maxY <= viewportBottom }
            let heights = imageFrames.map(\.height)
            let firstImage = try #require(imageFrames.first)
            func pictureBands(at fraction: Double, in pixels: NSBitmapImageRep,
                              top: Double, bottom: Double) throws -> [Range<Int>] {
                let scale = CGFloat(pixels.pixelsWide) / cardWidth
                let x = Int(Double(pixels.pixelsWide) * fraction)
                func tone(_ y: Int) throws -> [Int] {
                    let c = try #require(pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { Int(($0 * 255).rounded()) }
                }
                let bandTone = try tone(Int((firstImage.midY - layout.windowArea.y + top) * scale))
                try #require(bandTone[3] == 255)
                let lightBacking = bandTone[0] > 127
                var runs: [Range<Int>] = [], start: Int?
                let end = min(pixels.pixelsHigh, Int(bottom * scale))
                for y in Int(top * scale)..<end {
                    // Count the window's neutral outline as part of its bounds.
                    // Exact fill-color runs omit both 0.5pt borders and their
                    // antialiasing, whose coverage changes at fractional origins.
                    let pixel = try tone(y)
                    let matches = pixel[3] == 255 && (0..<3).allSatisfy { component in
                        lightBacking ? pixel[component] <= bandTone[component]
                            : pixel[component] >= bandTone[component]
                    }
                    if matches && start == nil { start = y }
                    if !matches, let first = start {
                        if heights.contains(where: { abs(CGFloat(y - first) / scale - $0) <= 2 }) { runs.append(first..<y) }
                        start = nil
                    }
                }
                return runs
            }
            let left = try pictureBands(at: 0.23, in: pixels, top: layout.windowArea.y, bottom: viewportBottom)
            let right = try pictureBands(at: 0.76, in: pixels, top: layout.windowArea.y, bottom: viewportBottom)
            try #require(left.count == visibleImages.count && right.count == visibleImages.count,
                "left \(left), right \(right), expected \(visibleImages.count) complete window images in stable \(cardWidth) × \(cardHeight) cards")
            for (index, band) in left.enumerated() {
                #expect(abs(CGFloat(band.count) / scale - heights[index]) <= 2)
                #expect(abs(CGFloat(band.lowerBound) / scale - imageFrames[index].minY) <= 2)
                #expect(abs(CGFloat(right[index].lowerBound - band.lowerBound) / scale) <= 1)
            }
            for (a, b) in zip(left, left.dropFirst()) {
                #expect(abs(CGFloat(b.lowerBound - a.lowerBound) / scale - (cardHeight + rowGap)) <= 2)
            }
            if count > 6 {
                let last = try #require(left.last)
                #expect(CGFloat(last.upperBound) / scale < layout.windowArea.y + layout.windowArea.height)
                #expect(left.count == 1 && left.count < count)
                #expect(layout.windowArea.height < cardHeight && firstImage.maxY < viewportBottom)
                func containsScroller(_ view: NSView) -> Bool {
                    view is NSScrollView || view.subviews.contains { containsScroller($0) }
                }
                // Supply the same selected-domain presentation prerequisites to
                // this isolated roster fixture, preserving its own scroll view.
                let display = SurfaceDisplay()
                display.id = screen.id
                display.interactionVisible = true
                let desktopView = NSHostingView(rootView: DesktopSurface(host: host, displayID: screen.id, enabled: true,
                    display: display, settings: settings, cardSize: .init(width: cardWidth, height: cardHeight))
                    .frame(width: cardWidth, height: 5 * (cardHeight + rowGap)))
                // The default four-image panel fits only the first window. Also
                // exercise the multi-card spacing independently in a tall viewport.
                let tall = CGRect(x: 0, y: 0, width: cardWidth, height: 5 * (cardHeight + rowGap))
                desktopView.frame = tall
                desktopView.layoutSubtreeIfNeeded()
                #expect(containsScroller(desktopView))
                let sample = try #require(desktopView.bitmapImageRepForCachingDisplay(in: tall))
                desktopView.cacheDisplay(in: tall, to: sample)
                for fraction in [0.23, 0.76] {
                    let bands = try pictureBands(at: fraction, in: sample, top: 0, bottom: tall.height)
                    try #require(bands.count == 5)
                    let ratio = CGFloat(sample.pixelsWide) / cardWidth
                    for (first, second) in zip(bands, bands.dropFirst()) {
                        #expect(abs(CGFloat(second.lowerBound - first.lowerBound) / ratio - (cardHeight + rowGap)) <= 2)
                    }
                }
            }
            controller.hide()
            #expect(!window.isVisible && !window.isKeyWindow)
        }
    }
}
