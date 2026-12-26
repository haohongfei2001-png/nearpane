import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI
import NearpaneCore

@MainActor struct SurfaceGlassTests {
    @Test func keySelectionIsACircleInsideTheLargerHitTarget() async throws {
        let pixels = try await nativeWindowPixels(
            SidebarKeyFace(selected: true, strong: false).environment(\.colorScheme, .light),
            size: CGSize(width: 56, height: 56), name: "selected-key-face")
        func alpha(_ x: Int, _ y: Int) throws -> CGFloat {
            try #require(pixels.colorAt(x: x * pixels.pixelsWide / 56,
                                         y: y * pixels.pixelsHigh / 56)).alphaComponent
        }
        // Cardinal samples bracket the 22 pt radius. The diagonal is
        // outside that circle but inside the previous continuous rectangle.
        #expect(try alpha(28, 8) > 0.5)
        #expect(try alpha(28, 4) < 0.15)
        #expect(try alpha(11, 11) < 0.15)
        #expect(try alpha(14, 14) > 0.5)
    }

    @Test func sidebarForegroundUsesOpaqueNeutralColorsInBothAppearances() throws {
        let cases: [(NSAppearance.Name, NSColor, [Int])] = [
            (.aqua, SidebarTextColor.primary, [36, 36, 36]),
            (.aqua, SidebarTextColor.secondary, [98, 98, 98]),
            (.darkAqua, SidebarTextColor.primary, [244, 244, 244]),
            (.darkAqua, SidebarTextColor.secondary, [189, 189, 189])
        ]
        for (appearance, color, expected) in cases {
            let theme = try #require(NSAppearance(named: appearance))
            var components: [Int] = []
            theme.performAsCurrentDrawingAppearance {
                if let rgb = color.usingColorSpace(.sRGB) {
                    components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
                        .map { Int(($0 * 255).rounded()) }
                }
            }
            #expect(components == expected + [255])
        }
    }

    @Test func independentPanelsShareAnAxisWithoutTheRetiredOuterRim() {
        for width in [100.0, 180, 240, 480] {
            var settings = DisplaySettings()
            settings.glass.rimWidth = Measure(12)
            let layout = LayoutComposer.compose(width: width, height: 1200, pinnedCount: 0, expanded: false,
                                                settings: settings, spaceCount: 1)
            for section in [layout.voice, layout.screenshots, layout.desktop] {
                let frame = SurfaceCardGeometry.frame(in: section, width: width, settings: settings)
                #expect(frame == CGRect(x: section.x, y: section.y, width: section.width, height: section.height))
            }
            #expect(layout.voice.height == 144 && layout.screenshots.height == 52)
            #expect(layout.screenshots.y - layout.voice.y - layout.voice.height == 8)
            #expect(layout.desktop.y - layout.screenshots.y - layout.screenshots.height == 12)
        }
        let tiny = SurfaceCardGeometry.frame(in: .init(width: 2, height: 2), width: 2)
        #expect(tiny.width == 2 && tiny.height == 2)
    }

    @Test func allContentSharesOneContinuousCorner() {
        var settings = DisplaySettings()
        settings.measures[.cornerRadius] = Measure(44)
        for (id, expected) in [(BuiltinCatalog.voice, 24.0), (BuiltinCatalog.screenshots, 24),
                               (BuiltinCatalog.lyrics, 24), (BuiltinCatalog.memo, 24), (BuiltinCatalog.tasks, 24), (BuiltinCatalog.clock, 24), (DualSurfacePolicy.dot, 24), ("future", 24)] {
            #expect(SurfaceCardGeometry.radius(settings: settings, width: 240, moduleID: id) == expected)
        }
        #expect(SurfaceCardGeometry.shellRadius(settings: settings, size: CGSize(width: 240, height: 960)) == 0)
    }

    @Test func sharedTransparencyIncludesEveryRoleAndOpaqueAccessibility() {
        for dark in [false, true] {
            let tool = SurfaceGlassAppearance(settings: .init(), role: .tool, dark: dark, opaque: false)
            let space = SurfaceGlassAppearance(settings: .init(), role: .space, dark: dark, opaque: false)
            #expect(tool.opacity == (dark ? 0.59 : 0.84))
            #expect(space.washes == tool.washes && space.materialOpacity == tool.materialOpacity)
            var settings = PanelGlassSettings()
            settings.overallTransparency = 62
            let lightTool = SurfaceGlassAppearance(settings: settings, role: .tool, dark: dark, opaque: false)
            let lightSpace = SurfaceGlassAppearance(settings: settings, role: .space, dark: dark, opaque: false)
            #expect(abs(lightTool.opacity / tool.opacity - 0.5) < 0.00001)
            #expect(abs(lightSpace.opacity / space.opacity - 0.5) < 0.00001)
            let control = SurfaceGlassAppearance(settings: .init(), role: .controls, dark: dark, opaque: false)
            let reading = SurfaceGlassAppearance(settings: .init(), role: .reading, dark: dark, opaque: false)
            #expect(control.washes == tool.washes && reading.washes == control.washes)
            #expect(reading.materialOpacity == control.materialOpacity)
            for role in [SurfaceGlassRole.tool, .space, .controls, .reading] {
                let opaque = SurfaceGlassAppearance(settings: settings, role: role, dark: dark, opaque: true)
                #expect(opaque.opacity == 1 && opaque.materialOpacity == 0)
            }
        }
    }

    @Test func hiddenPanelHasNoSharedBlurOrClippingWhileMigratedGeometryIsRetained() async throws {
        _ = NSApplication.shared
        let host = HostSession(store: MemoryConfigurationStore())
        await host.start()
        let panel = EdgeWindowController(host: host)
        defer { panel.close(); host.stop() }
        let frame = SurfaceRect(width: 1600, height: 960)
        let screen = ScreenGeometry(id: "geometry-fixture", frame: frame, visibleFrame: frame)
        var settings = DisplaySettings()
        let surface = try #require(panel.window?.contentView)
        let material = try #require(surface.subviews.first as? PanelGlassMaterial)
        let layer = try #require(surface.layer)
        for (width, corner, expectedWidth) in [(180.0, nil as Measure?, 220.0), (240, nil, 240), (240, Measure(8, .percent), 240)] {
            settings.measures[.panelWidth] = Measure(width)
            settings.measures[.cornerRadius] = corner
            await host.setDisplaySettings(settings, id: screen.id)
            panel.place(on: screen, primary: screen.id, content: .full)
            #expect(Double(try #require(panel.window?.frame.width)) == expectedWidth)
            let committed = try #require(host.configuration.displays[screen.id])
            #expect(committed.visualStyleRevision == WorkbenchVisualPolicy.revision && committed.measures[.panelWidth] == Measure(width))
            #expect(committed.measures[.cornerRadius] == nil && committed.retiredVisualOverrides[.cornerRadius] == corner)
            #expect(layer.cornerRadius == 0 && material.isHidden)
            #expect(panel.window?.isVisible == false && panel.window?.alphaValue == 1)
        }
    }

    @Test func opaquePanelsRenderRoundedCornersAndLeaveTheirGapClear() throws {
        // The resolved Reduce Transparency policy removes NSVisualEffectView. Render
        // that same production drawing view without changing the CI system preference.
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(content:
                VStack(spacing: 8) {
                    SurfaceGlassRendering(radius: 20, dark: scheme == .dark, reduceTransparency: true)
                        .frame(width: 240, height: 144)
                    SurfaceGlassRendering(radius: 16, dark: scheme == .dark, reduceTransparency: true)
                        .frame(width: 240, height: 52)
                }.frame(width: 240, height: 204)
                .environment(\.colorScheme, scheme))
            renderer.scale = 2
            let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            func sample(_ x: Int, _ y: Int) throws -> NSColor {
                try #require(rep.colorAt(x: x * 2, y: y * 2)?.usingColorSpace(NSColorSpace.sRGB))
            }
            let corner = try sample(0, 0), voice = try sample(120, 72), tray = try sample(120, 178)
            #expect(corner.alphaComponent < 0.08)
            #expect(voice.alphaComponent > 0.99 && tray.alphaComponent > 0.99)
            // A soft edge shadow may enter the 8pt gap; a continuous material may not.
            #expect(try sample(120, 148).alphaComponent < 0.12)
            #expect(abs(voice.redComponent - voice.greenComponent) < 0.005)
            #expect(abs(voice.greenComponent - voice.blueComponent) < 0.005)
        }
    }

    @Test func backgroundWashHasOnlyNeutralComponentsAtBothMaterialDensities() throws {
        // Native screenshots separately validate blur. These pixels check the real
        // fill and alpha, without an unsupported NSViewRepresentable snapshot.
        for scheme in [ColorScheme.light, .dark] {
            for role in [SurfaceGlassRole.tool, .space, .controls, .reading] {
                let appearance = SurfaceGlassAppearance(settings: .init(), role: role, dark: scheme == .dark, opaque: false)
                let renderer = ImageRenderer(content: Rectangle().fill(appearance.tint.opacity(appearance.opacity))
                    .frame(width: 80, height: 80).environment(\.colorScheme, scheme))
                let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                let sample = try #require(rep.colorAt(x: 40, y: 40)?.usingColorSpace(.sRGB))
                #expect(abs(sample.alphaComponent - appearance.opacity) < 0.01)
                #expect(abs(sample.redComponent - sample.greenComponent) < 0.005)
                #expect(abs(sample.greenComponent - sample.blueComponent) < 0.005)
            }
        }
    }

    @Test func spacePixelsStayOpaqueWhenSharedBackgroundBecomesTransparent() async throws {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 120, height: 60, bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(try #require(CGColor(colorSpace: colorSpace, components: [1, 0, 0, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
        let pixels = try #require(context.makeImage())
        var settings = PanelGlassSettings()
        settings.overallTransparency = 100
        let rep = try await nativeWindowPixels(
            SpacePreviewCard(size: CGSize(width: 160, height: 100), settings: settings) {
                SpaceWindowPixels(image: pixels).frame(width: 120, height: 60)
            }, size: CGSize(width: 160, height: 100), name: "space-transparency100-native")
        // Compare the encoded native bitmap channels. Converting an NSColor
        // through the runner's HDR-aware profile changes even an encoded red
        // [255, 0, 0] sample to sRGB [1, 0.1491, 0]; it is not pixel attenuation.
        // Both images go through the identical AppKit pipeline below.
        let sample = try centerChannels(rep)
        let referenceRep = try await nativeWindowPixels(SpaceWindowPixels(image: pixels),
            size: CGSize(width: 120, height: 60), name: "space-window-pixels-reference-native")
        let expected = try centerChannels(referenceRep)
        #expect(expected == [255, 0, 0, 255], "Native reference RGBA: \(expected)")
        #expect(sample == expected, "Transparent backing must preserve every window pixel channel")
    }

    private func centerChannels(_ bitmap: NSBitmapImageRep) throws -> [Int] {
        try #require(bitmap.bitsPerSample == 8 && bitmap.samplesPerPixel == 4 && bitmap.hasAlpha)
        var channels = [Int](repeating: 0, count: 4)
        bitmap.getPixel(&channels, atX: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)
        return bitmap.bitmapFormat.contains(.alphaFirst)
            ? [channels[1], channels[2], channels[3], channels[0]] : channels
    }

    /// Validate captured CGImage content with the same AppKit hosting pipeline as
    /// the product; a pure SwiftUI ImageRenderer snapshot did not include these pixels.
    private func nativeWindowPixels<V: View>(_ content: V, size: CGSize, name: String) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Exact encoded-channel assertions require an explicit window color
        // space, independent of the connected display's HDR/P3 profile.
        panel.colorSpace = .sRGB
        defer { panel.close() }
        let hosting = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        panel.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        #expect(!panel.isVisible && !panel.isKeyWindow)
        if let folder = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] {
            let root = URL(fileURLWithPath: folder, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try #require(bitmap.representation(using: .png, properties: [:]))
                .write(to: root.appendingPathComponent(name + ".png"))
        }
        return bitmap
    }
}
