#if canImport(NearpaneVoice)
import AppKit
import AVFoundation
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI
@testable import NearpaneVoice
@testable import NearpaneTray
@testable import SaytileKit

/// Native component rendering in isolated NSHostingViews. AX fixtures are
/// WindowServer-visible but offscreen, nonactivating and never key; image-only
/// fixtures stay hidden. Content and voice events are deliberately synthetic;
/// these tests do not grant capture, Accessibility or hidden-Space qualification.
@MainActor @Suite(.serialized)
struct SidebarVisualV2RenderTests {
    private func mounted<V: View>(_ content: V, size: CGSize, dark: Bool = false,
                                  publishAccessibility: Bool = false) async throws -> (NSPanel, NSHostingView<AnyView>) {
        _ = NSApplication.shared
        let screens = NSScreen.screens.map(\.frame)
        let desktop = screens.reduce(CGRect.null) { $0.union($1) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000)
            : CGPoint(x: desktop.maxX + 2_048, y: desktop.maxY + 2_048)
        let panel = V2RenderPanel(contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        let view = NSHostingView(rootView: AnyView(content
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, dark ? .dark : .light)
            .transaction { $0.disablesAnimations = true }
            .environment(\.accessibilityEnabled, true)))
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        panel.contentView = view
        view.layoutSubtreeIfNeeded()
        if publishAccessibility { panel.orderFront(nil) }
        try await Task.sleep(for: .milliseconds(120))
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        #expect(panel.isVisible == publishAccessibility && !panel.isKeyWindow && !panel.isMainWindow)
        #expect(screens.allSatisfy { !$0.intersects(panel.frame) })
        return (panel, view)
    }

    private func bitmap(_ view: NSView, name: String) throws -> NSBitmapImageRep {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        #expect(bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0)
        if let directory = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] {
            let root = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let bytes = try #require(bitmap.representation(using: .png, properties: [:]))
            try bytes.write(to: root.appendingPathComponent(name + ".png"))
        }
        return bitmap
    }

    private func accessibility(in panel: NSPanel, includeHitTests: Bool) -> [V2AccessibilityNode] {
        var queue: [AnyObject] = [panel]
        if let content = panel.contentView {
            queue.append(content)
            if includeHitTests {
                // Same public discovery path as UnifiedWorkbenchAcceptance:
                // SwiftUI scroll contents can be omitted from a children array.
                // These are read-only semantic hit tests, not coordinate clicks.
                for view in nativeViews(in: content) where view === content || view.accessibilityRole() == .group {
                    let bounds = view.visibleRect.intersection(view.bounds)
                    for y in stride(from: bounds.minY + 12, to: bounds.maxY, by: 24) {
                        for x in stride(from: bounds.minX + 12, to: bounds.maxX, by: 24) {
                            let point = panel.convertPoint(toScreen: view.convert(CGPoint(x: x, y: y), to: nil))
                            if let hit = view.accessibilityHitTest(point) { queue.append(hit as AnyObject) }
                        }
                    }
                }
            }
        }
        var visited = Set<ObjectIdentifier>()
        var result = [V2AccessibilityNode]()
        while let object = queue.popLast(), visited.count < 2_400 {
            guard !(object is NSApplication), visited.insert(ObjectIdentifier(object)).inserted else { continue }
            if let owner = object as? NSWindow, owner !== panel { continue }
            if let view = object as? NSView, view.window !== panel { continue }
            if let owner = V2AccessibilityNode.objectValue(object, "accessibilityWindow"),
               (owner as AnyObject) !== panel { continue }
            let node = V2AccessibilityNode(object: object)
            result.append(node)
            if let view = object as? NSView { queue.append(contentsOf: view.subviews) }
            for (selector, attribute) in [
                ("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                ("accessibilityVisibleChildren", "AXVisibleChildren"),
                ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")
            ] {
                let children = V2AccessibilityNode.objectValue(object, selector) as? [Any]
                    ?? V2AccessibilityNode.legacyValue(object, attribute) as? [Any] ?? []
                queue.append(contentsOf: children.prefix(512).map { $0 as AnyObject })
            }
        }
        return result
    }

    private func accessibility(in panel: NSPanel, requiring identifiers: Set<String>) async throws -> [V2AccessibilityNode] {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var nodes = accessibility(in: panel, includeHitTests: false)
        while !identifiers.isSubset(of: Set(nodes.compactMap { $0.accessibilityIdentifier() })), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(80))
            panel.contentView?.layoutSubtreeIfNeeded()
            nodes = accessibility(in: panel, includeHitTests: true)
        }
        return nodes
    }

    private func nativeViews(in root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap { nativeViews(in: $0) }
    }

    private func color(_ pixels: NSBitmapImageRep, at point: CGPoint, logicalSize: CGSize) throws -> NSColor {
        let x = min(pixels.pixelsWide - 1, max(0, Int(point.x * CGFloat(pixels.pixelsWide) / logicalSize.width)))
        let y = min(pixels.pixelsHigh - 1, max(0, Int(point.y * CGFloat(pixels.pixelsHigh) / logicalSize.height)))
        // Compare encoded bitmap channels to the encoded neutral token. Converting
        // NSBitmapImageRep.colorAt's calibrated color a second time changes #242424
        // into a different numeric sRGB value on the macOS runner's display profile.
        try #require(pixels.samplesPerPixel >= 3 && (1...16).contains(pixels.bitsPerSample))
        var channels = [Int](repeating: 0, count: pixels.samplesPerPixel)
        pixels.getPixel(&channels, atX: x, y: y)
        let alphaFirst = pixels.hasAlpha && pixels.bitmapFormat.contains(.alphaFirst)
        let start = alphaFirst ? 1 : 0
        let maximum = Double((1 << pixels.bitsPerSample) - 1)
        let alpha = pixels.hasAlpha ? Double(channels[alphaFirst ? 0 : channels.count - 1]) / maximum : 1
        return NSColor(srgbRed: Double(channels[start]) / maximum,
            green: Double(channels[start + 1]) / maximum, blue: Double(channels[start + 2]) / maximum, alpha: alpha)
    }

    @Test(arguments: [false, true])
    func translationUsesTheSelectionDisplayAndForcedAppearance(dark: Bool) async throws {
        var config = HostConfiguration()
        config.paneAppearance.mode = dark ? .dark : .light
        config.paneAppearance.opaque = true
        config.paneAppearance.highContrast = true
        let host = HostSession(store: MemoryConfigurationStore(config), provider: UnavailableDesktopProvider())
        await host.start()
        defer { host.stop() }
        var glass = PanelGlassSettings()
        glass.overallTransparency = 62
        host.previewGlass(glass, on: "selection")
        let result = TranslationResultContent(text: "湖岸 · lakeshore", request: UUID(), host: host,
                                              displayID: "selection")
        #expect(result.glass == glass)
        #expect(TranslationResultContent(text: "", request: UUID(), host: host,
                                         displayID: "another").glass != glass)
        let size = CGSize(width: 280, height: 70)
        let (panel, view) = try await mounted(result, size: size, dark: !dark)
        defer { panel.close() }
        let image = try bitmap(view, name: dark ? "translation-dark" : "translation-light")
        let fill = try color(image, at: CGPoint(x: 18, y: 35), logicalSize: size)
        #expect(fill.alphaComponent > 0.98)
        #expect(dark ? fill.redComponent < 0.25 : fill.redComponent > 0.9)
    }

    @Test func steppedRailsRenderTheNativeButtonsBesideOneAlignedBoard() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        let host = HostSession(store: MemoryConfigurationStore(), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, coreFactories: modules.factories, publicRelease: true)
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks]
        host.registry.restore(ids.map { ModulePreference(id: $0, enabled: true) })
        let display = SurfaceDisplay()
        display.presentationEdge = .right
        display.domainSelection.selectManually(BuiltinCatalog.memo)
        for available in [172.0, 220, 460] {
            let viewport = WorkbenchViewport(width: 240, height: available, column: .right)
            display.viewport = viewport
            let source = WorkbenchComposition(host: host, modules: modules, display: display,
                                              selection: display.domainSelection)
            let layout = source.measure(in: viewport, settings: .init(), edge: .right).0
            let board = try #require(layout.buttonBoard)
            let paper = try #require(layout.workspaceViewport)
            #expect(board.height == paper.height && board.y == paper.y)
            #expect(board.height == (available < 182 ? 124 : available < 240 ? 182 : 240))
            let size = CGSize(width: layout.width, height: layout.height)
            let (panel, view) = try await mounted(EdgeSurfaceView(host: host, modules: modules, display: display),
                                                   size: size, publishAccessibility: true)
            defer { panel.close() }
            _ = try bitmap(view, name: "aligned-pair-\(Int(board.height))")
            #expect(!modules.voice.isListening && !host.isRunning)
        }
    }

    @Test(arguments: [false, true])
    func sidebarReadingPairKeepsTheSameScaleAndFrame(dark: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        let host = HostSession(store: MemoryConfigurationStore(), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, coreFactories: modules.factories, publicRelease: true)
        let ids = [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice, BuiltinCatalog.screenshots]
        host.registry.restore(ids.map { ModulePreference(id: $0, enabled: true) })
        let text = "下午三点，沿河步行。\n\n桥下的水很浅，几只白鹭站在石头上。回来的路上，顺手画下旧书店的窗。"
        let task = "整理河边的照片"
        #expect(modules.notebook.updateContinuousText(text))
        for body in ["标出下次散步的路线", "把速写本放进背包", task] {
            _ = try #require(modules.notebook.appendTaskBlock(body: body))
        }
        let display = SurfaceDisplay()
        display.presentationEdge = .right
        let viewport = WorkbenchViewport(width: 240, height: 460, column: .right)
        display.viewport = viewport
        var first: CGSize?
        for id in [BuiltinCatalog.memo, BuiltinCatalog.tasks] {
            display.domainSelection.selectManually(id)
            let source = WorkbenchComposition(host: host, modules: modules, display: display,
                                              selection: display.domainSelection)
            let layout = source.measure(in: viewport, settings: .init(), edge: .right).0
            #expect(layout.activeModuleID == id)
            let size = CGSize(width: layout.width, height: layout.height)
            if let first { #expect(first == size) } else { first = size }
            let (panel, view) = try await mounted(EdgeSurfaceView(host: host, modules: modules, display: display),
                                                  size: size, dark: dark, publishAccessibility: true)
            defer { panel.close() }
            let memo = id == BuiltinCatalog.memo
            let editor = try #require(nativeViews(in: view).compactMap { $0 as? NSTextView }.first {
                $0.string.contains(memo ? "沿河步行" : task)
            })
            #expect(editor.font?.pointSize == 14)
            _ = try bitmap(view, name: "reading-" + (memo ? "memo-" : "tasks-") + (dark ? "dark" : "light"))
        }
        #expect(!modules.voice.isListening && !host.isRunning)
        #expect(await modules.notebook.finishSaving())
    }

    @Test(arguments: [false, true], [CGSize(width: 275, height: 111), CGSize(width: 210, height: 55), CGSize(width: 162, height: 52)])
    func modulePreviewsUseBundledExamplesAndFitTheirBounds(dark: Bool, size: CGSize) async throws {
        for sample in SamplePhoto.allCases { #expect(sample.bitmap != nil) }
        let w = Int(size.width), h = Int(size.height)
        for id in [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice, BuiltinCatalog.screenshots,
                   BuiltinCatalog.lyrics, BuiltinCatalog.spaceManagement, BuiltinCatalog.clock] {
            let art = ModuleCardArtwork(id: id, inline: w == 162).padding(4).background(dark ? Color.black : Color.white)
            let (panel, view) = try await mounted(art, size: size, dark: dark)
            defer { panel.close() }
            let image = try bitmap(view, name: "module-art-" + id + "-\(w)" + (dark ? "-dark" : "-light"))
            var ink = 0
            var edge = 0
            var interior = 0
            for y in 0..<h {
                for x in 0..<w {
                    let pixel = try color(image, at: CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5), logicalSize: size)
                    let rgb = [pixel.redComponent, pixel.greenComponent, pixel.blueComponent]
                    guard rgb.contains(where: { dark ? $0 > 0.18 : $0 < 0.82 }) else { continue }
                    ink += 1
                    if y == 0 || y == h-1 || x == 0 || x == w-1 { edge += 1 }
                    if x > w/4 && x < 3*w/4 && y > h/4 && y < 3*h/4 { interior += 1 }
                }
            }
            #expect(ink > 20 && interior > 10, "Missing illustration for \(id)")
            // Thumbnail shadows soften toward the card edge.
            #expect(edge < w / 10, "Clipped example for \(id)")
        }
    }

    @Test(arguments: [false, true], ["all", "mixed", "none", "initial", "study", "short"])
    func moduleManagementLayout(compact: Bool, profile: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root)
        let host = HostSession(store: MemoryConfigurationStore(), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, coreFactories: modules.factories, publicRelease: true)
        let initial = profile == "initial"
        let study = profile == "study" || profile == "short"
        let ids = study ? [BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.tasks, BuiltinCatalog.lyrics]
            : initial ? [BuiltinCatalog.memo, BuiltinCatalog.tasks, BuiltinCatalog.voice, BuiltinCatalog.screenshots,
                         BuiltinCatalog.lyrics, BuiltinCatalog.spaceManagement]
            : [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.tasks, BuiltinCatalog.memo, BuiltinCatalog.lyrics]
        let active = initial ? PublicReleasePreset.initiallyEnabled
            : Set(ids.prefix(study ? 4 : (profile == "all" ? 5 : (profile == "mixed" ? 3 : 0))))
        // Render the actual view without starting a recorder, player or tray.
        host.registry.restore(ids.map { ModulePreference(id: $0, enabled: active.contains($0)) })
        let nav = SettingsNavigation()
        if initial { nav.select(.modules) } else { nav.showModules() }
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: nav, domains: modules, placementChanged: {})
        let size = profile == "short" ? CGSize(width: 740, height: 520)
            : initial ? CGSize(width: 790, height: 604)
            : (compact && !study ? CGSize(width: 740, height: 520) : CGSize(width: 920, height: 660))
        let (panel, view) = try await mounted(settings, size: size, dark: !compact, publishAccessibility: true)
        defer { panel.close() }
        let present = host.registry.manifests.map(\.id)
        let entries = Set(present.filter { active.contains($0) && DualSurfacePolicy.hasButton($0) })
        if initial { #expect(entries.count == 4 && !entries.contains(BuiltinCatalog.lyrics)) }
        var identifiers = Set(present.filter { active.contains($0) }.map { "module-enabled-" + $0 })
            .union(entries.map { "module-entry-" + $0 })
        if study { identifiers.insert("main-nav-modules") }
        let nodes = try await accessibility(in: panel, requiring: identifiers)
        var frames: [CGRect] = []
        for id in present where active.contains(id) {
            let toggle = try #require(nodes.first { $0.accessibilityIdentifier() == "module-enabled-" + id })
            let rect = toggle.accessibilityFrame()
            #expect(panel.frame.contains(rect) && !rect.isEmpty)
            #expect(frames.allSatisfy { !$0.intersects(rect) })
            frames.append(rect)
            let open = nodes.first { $0.accessibilityIdentifier() == "module-open-" + id }
            if let open { #expect(!rect.intersects(open.accessibilityFrame())) }
            let entry = nodes.first { $0.accessibilityIdentifier() == "module-entry-" + id }
            if entries.contains(id) {
                let location = try #require(entry).accessibilityFrame()
                #expect(!location.isEmpty && panel.frame.contains(location))
                // Every location control lives in the same on-page strip
                // beneath the gallery. It must never cover any card control.
                #expect(location.width >= 44 && location.height >= 44)
                if study || initial {
                    // Keep the strip fully visible with enough air underneath
                    // and avoid a lone next-section heading in the first view.
                    let bottom = location.minY - panel.frame.minY - 4
                    #expect((10...29).contains(bottom), "Bottom clearance: \(bottom)")
                }
                #expect(rect.minY - location.maxY >= 32)
                if let open { #expect(!location.intersects(open.accessibilityFrame())) }
                #expect(frames.allSatisfy { !$0.intersects(location) })
                frames.append(location)
            } else {
                #expect(entry == nil)
            }
        }
        #expect(!modules.voice.isListening && !host.isRunning)
        let name = initial ? (compact ? "initial-light" : "initial-dark")
            : (compact ? "compact-" : "regular-") + profile
        let rendered = try bitmap(view, name: "modules-" + name)
        if profile == "study" {
            // Sample the actual 920 × 660 four-card study, not a color token.
            // Keep accent, photos, text, toggles and accessibility outlines out
            // of these regions. The source bitmap may be premultiplied.
            func neutral(_ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
                let pixel = try color(rendered, at: CGPoint(x: x, y: y), logicalSize: size)
                let rgb = [pixel.redComponent, pixel.greenComponent, pixel.blueComponent]
                let spread = (rgb.max() ?? 0) - (rgb.min() ?? 0)
                #expect(spread < 0.055, "Tint leaked into the neutral surface at \(x), \(y)")
                return rgb.reduce(0, +) / 3
            }
            // Negative space beside the entry strip and the upper inset on
            // the second row. The music cover must not darken the whole card.
            _ = try neutral(340, 600)
            let tasks = try neutral(405, 345)
            let music = try neutral(751, 345)
            #expect(abs(tasks - music) < 0.075)
            // Outside the selected 21 pt mark, inside its fixed 32 pt cell.
            let selected = try #require(nodes.first { $0.accessibilityIdentifier() == "main-nav-modules" })
            let frame = selected.accessibilityFrame()
            let x = frame.minX - panel.frame.minX + 26
            let y = panel.frame.maxY - frame.midY
            _ = try neutral(x - 13, y)
            _ = try neutral(x + 13, y)
        }
        // The reference intentionally fills the first viewport. Verify the
        // inactive group after scrolling the actual document all the way down.
        let inactive = present.filter { !active.contains($0) }
        if !inactive.isEmpty {
            let scroll = try #require(nativeViews(in: view).compactMap { $0 as? NSScrollView }
                .first { $0.bounds.width > size.width / 2 && !$0.isHiddenOrHasHiddenAncestor })
            let document = try #require(scroll.documentView)
            let bottom = max(0, document.bounds.height - scroll.documentVisibleRect.height)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(100))
            let needed = Set(inactive.map { "module-enabled-" + $0 })
            let after = try await accessibility(in: panel, requiring: needed)
            var switches: [CGRect] = []
            for id in inactive {
                let control = try #require(after.first { $0.accessibilityIdentifier() == "module-enabled-" + id })
                let frame = control.accessibilityFrame()
                #expect(panel.frame.contains(frame) && !frame.isEmpty)
                #expect(switches.allSatisfy { !$0.intersects(frame) })
                #expect(!after.contains { $0.accessibilityIdentifier() == "module-open-" + id })
                switches.append(frame)
            }
        }
    }

    @Test(arguments: [261.0, 460.0])
    func missingResourcesAllowDisablingAndReadingHistoryInPlace(width: Double) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = BuiltinCatalog.screenshots
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
                                               catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"),
                                      testSession: root, installation: installation)
        var config = HostConfiguration()
        config.modules = [id, BuiltinCatalog.memo].map { .init(id: $0, enabled: true) }
        let host = HostSession(store: MemoryConfigurationStore(config), provider: UnavailableDesktopProvider(),
                               publicRelease: true, moduleMayStart: { $0 != id })
        await host.start()
        defer { host.stop() }
        let manifest = try #require(host.registry.manifests.first { $0.id == id })
        var historyOpened = false
        let row = ModuleManagementRow(host: host, modules: modules, switches: ModuleSwitchCoordinator(),
            manifest: manifest, enabled: true, movable: false, open: { _ in }, canOpen: { _ in false },
            openHistory: { historyOpened = true }).environment(\.workbenchCompact, width < 300)
        let (panel, view) = try await mounted(row, size: .init(width: width, height: 150), dark: width > 300,
                                              publishAccessibility: true)
        defer { panel.close() }
        let disable = "module-enabled-" + id, history = "module-history-" + id
        let keys = [disable, history, "module-recover-app-" + id]
        let nodes = try await accessibility(in: panel, requiring: Set(keys))
        var frames: [CGRect] = []
        for key in keys {
            let action = try #require(nodes.first { $0.accessibilityIdentifier() == key })
            let rect = action.accessibilityFrame()
            #expect(!rect.isEmpty && panel.frame.contains(rect))
            #expect(frames.allSatisfy { !$0.intersects(rect) })
            frames.append(rect)
        }
        _ = try bitmap(view, name: width < 300 ? "module-recover-compact" : "module-recover-regular")
        let button = try #require(nodes.first { $0.accessibilityIdentifier() == disable })
        try #require(button.accessibilityPerformPress(roles: ["AXCheckBox", "AXSwitch"]))
        let limit = ContinuousClock.now.advanced(by: .seconds(2))
        while !host.hasSavedModuleState(id, enabled: false), ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(10))
        }
        let after = try await accessibility(in: panel, requiring: [history])
        #expect(!after.contains { $0.accessibilityIdentifier() == "module-download-" + id })
        #expect(host.hasSavedModuleState(id, enabled: false) && !historyOpened)
        #expect(!installation.isInstalled(id) && !installation.state(id).isBusy)
        try #require(after.first { $0.accessibilityIdentifier() == history }?.accessibilityPerformPress() == true)
        #expect(historyOpened)
    }

    @Test(arguments: [false, true], [261.0, 460.0])
    func moduleVoicePreparationUsesTheDescriptionColumnAndIndependentNativeAction(dark: Bool, width: Double) async throws {
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.memo, BuiltinCatalog.screenshots]
        var config = HostConfiguration()
        config.modules = ids.map { ModulePreference(id: $0, enabled: true) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Opening module settings must never activate the microphone")
            return V2RenderVoiceInput(changed)
        })
        let host = HostSession(store: MemoryConfigurationStore(config), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, coreFactories: [BuiltinCatalog.voice: { voice }], publicRelease: true)
        let manifest = try #require(host.registry.manifests.first { $0.id == BuiltinCatalog.voice })
        var opened: [String] = []
        var prepares = 0
        let row = ModuleManagementRow(host: host, modules: nil, switches: ModuleSwitchCoordinator(),
            manifest: manifest, enabled: true, movable: true, open: { opened.append($0) },
            canOpen: { _ in true }, openHistory: nil, prepareVoice: { prepares += 1 })
        let (panel, view) = try await mounted(row, size: .init(width: width, height: 150), dark: dark,
                                              publishAccessibility: true)
        defer { panel.close() }
        let openID = "module-open-" + BuiltinCatalog.voice
        let switchID = "module-enabled-" + BuiltinCatalog.voice
        let nodes = try await accessibility(in: panel, requiring: [openID, "voice-prepare-local", switchID])
        let toggle = try #require(nodes.first { $0.accessibilityIdentifier() == switchID })
        let archive = try #require(nodes.first { $0.accessibilityIdentifier() == openID })
        let prepare = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-prepare-local" })
        let detail = archive.accessibilityFrame(), shortcut = prepare.accessibilityFrame()
        #expect(panel.frame.contains(detail) && panel.frame.contains(shortcut))
        #expect(abs(shortcut.minX - detail.minX - 45) < 4)
        #expect(!detail.intersects(shortcut))
        #expect(shortcut.height < 24, "The setup action must fit on one line")
        let control = toggle.accessibilityFrame()
        #expect(abs(control.midY - detail.midY) < 2)
        #expect(!control.intersects(shortcut) && !control.intersects(detail))
        try #require(prepare.accessibilityPerformPress())
        #expect(prepares == 1 && opened.isEmpty)
        try #require(archive.accessibilityPerformPress())
        #expect(prepares == 1 && opened == [BuiltinCatalog.voice])
        _ = try bitmap(view, name: "voice-module-setup-" + (width < 300 ? "compact-" : "") + (dark ? "dark" : "light"))
    }

    @Test(arguments: [false, true])
    func voiceArchiveCalendarAndTools(dark: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Reading the voice archive must not activate input")
            return V2RenderVoiceInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        defer { module.stop() }
        let compact = !dark
        let name = dark ? "dark" : "light"
        var settingsOpened = false
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let content = VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("语音").font(.system(size: 23, weight: .semibold)).fixedSize()
                Spacer(minLength: 12)
                SettingsView.VoiceArchiveTools(module: module) { settingsOpened = true }
            }
            .frame(height: compact ? 64 : 80)
            VoiceArchiveView(module: module, pasteboard: board, inlineSearch: false, openSettings: {})
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 28)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.workbenchCompact, compact)
        let (panel, host) = try await mounted(content, size: .init(width: compact ? 472 : 590, height: 510),
                                             dark: dark, publishAccessibility: true)
        defer { panel.close() }
        let tools = try await accessibility(in: panel, requiring: ["voice-archive-search", "archive-voice-settings",
                                                                   "voice-archive-empty"])
        let field = try #require(tools.first { $0.accessibilityIdentifier() == "voice-archive-search" })
        let gear = try #require(tools.first { $0.accessibilityIdentifier() == "archive-voice-settings" })
        #expect(field.accessibilityFrame().maxX + 100 < gear.accessibilityFrame().minX)
        #expect(panel.frame.contains(gear.accessibilityFrame()))
        _ = try bitmap(host, name: "voice-archive-empty-" + name)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        for (day, hour, minute, text) in [
            (24, 9, 25, "去图书馆取预约的两本书。"),
            (24, 19, 10, "下周和老师讨论计算结果。"),
            (25, 10, 35, "确认一下周五的会议时间。"),
            (25, 16, 12, "讨论结束后，整理图表和参考文献，把要补充的材料标在文档里。"),
            (26, 8, 2, "给相机充电，带上备用电池。"),
            (26, 8, 7, "傍晚去海边拍照。")
        ] {
            let date = try #require(calendar.date(from: .init(year: 2026, month: 12, day: day, hour: hour, minute: minute)))
            let row = try await store.createRecording(createdAt: date)
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            if hour == 16 { try await store.setPinned(recordingID: row.id, pinned: true) }
        }
        await module.refresh()
        let page = try await module.archivePage(.latest, query: "")
        try #require(page.rows.count == 6)
        let dayIDs = Set([0, 2, 4].map { "voice-archive-day-" + String(page.rows[$0].id) })
        let pinID = "voice-archive-pin-" + String(page.rows[2].id)
        let rowID = "voice-archive-row-" + String(page.rows[2].id)
        let nodes = try await accessibility(in: panel, requiring: dayIDs.union([pinID, rowID]))
        let days = Set(nodes.compactMap { $0.accessibilityIdentifier() }.filter { $0.hasPrefix("voice-archive-day-") })
        #expect(days == dayIDs, "found \(days), expected \(dayIDs)")
        let star = try #require(nodes.first { $0.accessibilityIdentifier() == pinID })
        let open = try #require(nodes.first { $0.accessibilityIdentifier() == rowID })
        #expect(!open.accessibilityFrame().intersects(star.accessibilityFrame()))
        _ = try bitmap(host, name: "voice-archive-days-" + name)
        try #require(star.accessibilityPerformPress())
        for _ in 0..<60 {
            if try await module.archivePage(.latest, query: "", pinnedOnly: true).rows.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let stars = try await module.archivePage(.latest, query: "", pinnedOnly: true)
        #expect(stars.rows.isEmpty && module.archiveLocation.query.isEmpty)
        #expect(!settingsOpened && !module.isListening)
        let current = try await accessibility(in: panel, requiring: ["archive-voice-settings"])
        try #require(current.first { $0.accessibilityIdentifier() == "archive-voice-settings" }?.accessibilityPerformPress() == true)
        #expect(settingsOpened)
    }

    @Test func voiceArchiveSearchSettlesDuringSustainedRecognitionNotifications() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        for (number, text) in ["首次查询", "后续查询"].enumerated() {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(number * 120 + 120)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
        }
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Archive lookup must never start the microphone")
            return V2RenderVoiceInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        defer { module.stop() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = try #require(try await module.archivePage(.latest, query: "首次查询").rows.first)
        let second = try #require(try await module.archivePage(.latest, query: "后续查询").rows.first)
        let firstID = "voice-archive-row-" + String(first.id)
        let secondID = "voice-archive-row-" + String(second.id)
        let (panel, _) = try await mounted(VoiceArchiveView(module: module, pasteboard: board, openSettings: {}),
            size: .init(width: 510, height: 400), publishAccessibility: true)
        defer { panel.close() }

        // Emit the real notification path repeatedly at less than the search's
        // 160ms typing debounce. No spoken input, synthetic text only.
        let initialRevision = module.archiveRevision
        let publisher = Task { @MainActor in
            while !Task.isCancelled {
                NotificationCenter.default.post(name: .init("SaytileRecognitionUpdated"), object: nil)
                do { try await Task.sleep(for: .milliseconds(40)) } catch { break }
            }
        }
        defer { publisher.cancel() }
        for _ in 0..<30 where module.archiveRevision < initialRevision + 2 {
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(module.archiveRevision >= initialRevision + 2)

        module.archiveLocation.query = "首次查询"
        var firstNodes = [V2AccessibilityNode]()
        for _ in 0..<35 {
            try await Task.sleep(for: .milliseconds(40))
            firstNodes = accessibility(in: panel, includeHitTests: true)
            let ids = Set(firstNodes.compactMap { $0.accessibilityIdentifier() })
            if ids.contains(firstID) && !ids.contains(secondID) { break }
        }
        let firstResults = Set(firstNodes.compactMap { $0.accessibilityIdentifier() })
        #expect(firstResults.contains(firstID) && !firstResults.contains(secondID))
        module.archiveLocation.query = "后续查询"
        var secondNodes = [V2AccessibilityNode]()
        for _ in 0..<35 {
            try await Task.sleep(for: .milliseconds(40))
            secondNodes = accessibility(in: panel, includeHitTests: true)
            let ids = Set(secondNodes.compactMap { $0.accessibilityIdentifier() })
            if ids.contains(secondID) && !ids.contains(firstID) { break }
        }
        let secondResults = Set(secondNodes.compactMap { $0.accessibilityIdentifier() })
        #expect(secondResults.contains(secondID) && !secondResults.contains(firstID))
        #expect(module.archiveRevision > initialRevision + 2 && !module.isListening)
    }

    @Test(arguments: [510, 850])
    func voiceArchiveRestoresTheReadingPositionAfterInlineFocusAndSearch(width: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        for number in 1...48 {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(number * 120)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            let extra = width > 720 && number.isMultiple(of: 4) ? String(repeating: "变宽时保留阅读位置。", count: 5) : ""
            _ = try await store.applyRecognition(ticket: ticket, text: "语音样本 \(number)" + extra, isFinal: true)
            try await store.finishRecording(id: row.id)
        }
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Archive reading must never activate the microphone")
            return V2RenderVoiceInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        defer { module.stop() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let latest = try await module.archivePage(.latest, query: "")
        let oldest = try #require(latest.rows.last)
        let earlier = TimelineWindow.ending(at: oldest.id - 1)
        let rows = try await module.archivePage(earlier, query: "")
        try #require(rows.rows.count == 24)
        module.archiveLocation.move(to: earlier)
        let browser = VoiceArchiveView(module: module, pasteboard: board, openSettings: {})
        let (panel, host) = try await mounted(browser, size: CGSize(width: CGFloat(width), height: 400), publishAccessibility: true)
        defer { panel.close() }
        func list() async throws -> NSScrollView {
            // While the query is loading the previous page is still a valid,
            // tall NSScrollView. Wait for the requested rows, never for a
            // particular scroll offset. Both search terms match the latest
            // 24 entries, while clearing them returns to the earlier 24.
            let page = module.archiveLocation.searchText.isEmpty ? rows : latest
            let first = try #require(page.rows.first)
            let last = try #require(page.rows.last)
            let firstKey = "voice-archive-row-" + String(first.id)
            let lastKey = "voice-archive-row-" + String(last.id)
            func attachedPage() -> NSScrollView? {
                let fields = nativeViews(in: host).compactMap { $0 as? VoiceArchiveTextView }
                guard let field = fields.first(where: { $0.accessibilityIdentifier() == firstKey }),
                      field.window === panel, let scroll = field.enclosingScrollView,
                      (scroll.documentView?.frame.height ?? 0) > 650,
                      fields.contains(where: { $0.accessibilityIdentifier() == lastKey &&
                          $0.window === panel && $0.enclosingScrollView === scroll }) else { return nil }
                return scroll
            }
            for _ in 0..<60 {
                if let scroll = attachedPage() {
                    try await Task.sleep(for: .milliseconds(120))
                    if attachedPage() === scroll { return scroll }
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw CocoaError(.fileReadUnknown)
        }
        let scroll = try await list()
        // Drive the real clip directly. These panels are deliberately outside
        // the desktop and do not participate in WindowServer wheel routing.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 320))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await Task.sleep(for: .milliseconds(150))
        let start = scroll.documentVisibleRect.minY
        try #require(start > 250)
        let savedID = try #require(module.archiveLocation.anchor)
        let visible = try #require(nativeViews(in: host).compactMap { $0 as? VoiceArchiveTextView }.first {
            $0.visibleRect.height > 20 && $0.visibleRect.height >= $0.bounds.height - 1
        })
        try #require(panel.makeFirstResponder(visible))
        try await Task.sleep(for: .milliseconds(80))
        #expect(module.archiveLocation.anchor == savedID)
        #expect(abs(scroll.documentVisibleRect.minY - start) <= 1)
        try #require(panel.makeFirstResponder(nil))
        try await Task.sleep(for: .milliseconds(80))
        #expect(abs(scroll.documentVisibleRect.minY - start) <= 1)
        #expect(module.archiveLocation.anchor == savedID)
        let bookmark = module.archiveLocation.window
        module.archiveLocation.query = "样本"
        try await Task.sleep(for: .milliseconds(240))
        let afterQuery = try await list().documentVisibleRect.minY
        #expect(afterQuery < 1)
        module.archiveLocation.query = ""
        #expect(module.archiveLocation.window == bookmark)
        try await Task.sleep(for: .milliseconds(80))
        let restored = try await list().documentVisibleRect.minY
        #expect(abs(restored - start) < 50)
        module.archiveLocation.query = "样本 1"
        try await Task.sleep(for: .milliseconds(250))
        module.archiveLocation.query = "语音样本"
        try await Task.sleep(for: .milliseconds(240))
        let refined = try await list()
        #expect(refined.documentVisibleRect.minY < 1)
        refined.contentView.scroll(to: NSPoint(x: 0, y: 550))
        refined.reflectScrolledClipView(refined.contentView)
        try await Task.sleep(for: .milliseconds(150))
        #expect(refined.documentVisibleRect.minY > 500)
        module.archiveLocation.query = ""
        try await Task.sleep(for: .milliseconds(80))
        let afterRefining = try await list().documentVisibleRect.minY
        #expect(abs(afterRefining - start) < 50)
        #expect(abs(afterRefining - start) <= 1, "refined \(afterRefining), expected \(start), bookmark \(module.archiveLocation)")
        // A later gesture wins even when the first visible paragraph stays
        // the same. Repeat the transition at a different sub-row offset.
        let reloaded = try await list()
        reloaded.contentView.scroll(to: NSPoint(x: 0, y: 334))
        reloaded.reflectScrolledClipView(reloaded.contentView)
        try await Task.sleep(for: .milliseconds(150))
        let next = reloaded.documentVisibleRect.minY
        try #require(next > start + 10)
        module.archiveLocation.query = "样本"
        try await Task.sleep(for: .milliseconds(240))
        let reset = try await list().documentVisibleRect.minY
        #expect(reset < 1)
        module.archiveLocation.query = ""
        try await Task.sleep(for: .milliseconds(80))
        let again = try await list().documentVisibleRect.minY
        #expect(abs(again - next) <= 1, "restored \(again), expected \(next), bookmark \(module.archiveLocation)")

        // Do not yield between the last clip change and starting a search.
        let current = try await list()
        current.contentView.scroll(to: NSPoint(x: 0, y: 347))
        current.reflectScrolledClipView(current.contentView)
        let lastGesture = current.documentVisibleRect.minY
        module.archiveLocation.query = "样本"
        try await Task.sleep(for: .milliseconds(240))
        let justOpened = try await list().documentVisibleRect.minY
        #expect(justOpened < 1)
        module.archiveLocation.query = ""
        try await Task.sleep(for: .milliseconds(80))
        let returned = try await list().documentVisibleRect.minY
        #expect(abs(returned - lastGesture) <= 1, "immediate search returned \(returned), expected \(lastGesture)")
    }

    @Test(arguments: [510, 850])
    func voiceArchiveEditsLongSearchHitsInlineAcrossWidths(width: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        for number in 1...92 {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(number)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            // Keep the 89th hit below the fold even at 850 pt. A short
            // sample can fit there without scrolling at all.
            let line = "保留这一段完整的原始文字，接下来是第 \(number) 个片段"
            _ = try await store.applyRecognition(ticket: ticket, text: line, isFinal: true)
            try await store.finishRecording(id: row.id)
        }
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Archive navigation must not capture audio")
            return V2RenderVoiceInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        defer { module.stop() }
        let page = try await module.archivePage(.latest, query: "")
        let paragraph = try #require(page.rows.first)
        try #require(paragraph.paragraph.memberCount == 92)
        let next = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 300))
        let nextTicket = try await store.beginRecognition(recordingID: next.id)
        _ = try await store.applyRecognition(ticket: nextTicket, text: "另一段文字", isFinal: true)
        try await store.finishRecording(id: next.id)
        let term = "第 89 个片段"
        module.archiveLocation.query = term
        let browser = VoiceArchiveView(module: module, openSettings: {})
        let (panel, host) = try await mounted(browser, size: CGSize(width: width, height: 400), publishAccessibility: true)
        defer { panel.close() }
        let key = "voice-archive-row-" + String(paragraph.id)
        let nodes = try await accessibility(in: panel, requiring: [key])
        #expect(!nodes.contains { $0.accessibilityIdentifier() == "voice-archive-back" })
        let field = try #require(nativeViews(in: host).compactMap { $0 as? VoiceArchiveTextView }
            .first { $0.accessibilityIdentifier() == key })
        #expect(field.string == paragraph.document.text && field.string.hasSuffix("第 92 个片段"))
        #expect(field.isEditable && field.isSelectable && field.allowsUndo)
        let range = (field.string as NSString).range(of: term)
        try #require(range.location != NSNotFound)
        let scroll = try #require(field.enclosingScrollView)
        // The first hit is deep in a long paragraph. Let the list reveal it
        // during initial layout, without a test-driven scroll or change of focus.
        for _ in 0..<50 where scroll.documentVisibleRect.minY <= 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
        let reached = scroll.documentVisibleRect.minY
        #expect(reached > 0)
        #expect(panel.firstResponder !== field && module.focusedArchiveEditor == nil)
        #expect(module.archiveLocation.anchor == paragraph.id)
        host.layoutSubtreeIfNeeded()
        #expect(scroll.documentVisibleRect.minY == reached)
        let manager = try #require(field.layoutManager)
        let container = try #require(field.textContainer)
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let targetRect = manager.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: field.textContainerOrigin.x, dy: field.textContainerOrigin.y)
        #expect(!targetRect.isEmpty && field.visibleRect.contains(targetRect))
        field.revealArchiveMatch(range)
        #expect(scroll.documentVisibleRect.minY == reached)
        try #require(panel.makeFirstResponder(field))
        let word = field.selectionRange(forProposedRange: .init(location: range.location + 2, length: 0),
                                        granularity: .selectByWord)
        #expect((field.string as NSString).substring(with: word) == "89")
        field.setSelectedRange(word)
        field.scrollRangeToVisible(word)
        let before = scroll.documentVisibleRect.minY
        field.setMarkedText("jin", selectedRange: .init(location: 3, length: 0), replacementRange: word)
        try #require(field.hasMarkedText())
        NotificationCenter.default.post(name: .init("SaytileRecognitionUpdated"), object: nil)
        try await Task.sleep(for: .milliseconds(180))
        #expect(field.hasMarkedText() && module.archiveWrites.isEmpty)
        field.insertText("九十", replacementRange: field.markedRange())
        field.breakUndoCoalescing()
        #expect(await module.finishDraftSaving())
        let selection = field.selectedRange()
        try await Task.sleep(for: .milliseconds(220))
        #expect(field.window === panel && panel.firstResponder === field)
        #expect(field.selectedRange() == selection && !field.string.contains(term))
        #expect(abs(scroll.documentVisibleRect.minY - before) < 32)
        try #require(field.undoManager?.canUndo == true)
        field.undoManager?.undo()
        #expect(field.string == paragraph.document.text)
        let target = (field.string as NSString).range(of: "89")
        try #require(target.location != NSNotFound)
        field.insertText("八十九", replacementRange: target)
        #expect(await module.finishDraftSaving())
        let expected = field.string
        _ = try bitmap(host, name: "voice-archive-edit-" + String(width))
        module.archiveLocation.query = ""
        try await Task.sleep(for: .milliseconds(300))
        let visible = nativeViews(in: host).compactMap { $0 as? VoiceArchiveTextView }
        let following = try #require(visible.first { $0.string == "另一段文字" })
        #expect(visible.contains { $0.string == expected })
        try #require(panel.makeFirstResponder(following))
        let end = NSRange(location: following.string.utf16.count, length: 0)
        following.setMarkedText("上的校订", selectedRange: .init(location: 4, length: 0), replacementRange: end)
        try #require(following.hasMarkedText() && module.focusedArchiveEditor === following)
        if width == 510 { #expect(await module.finishDraftSaving()) }
        module.stop()
        #expect(!following.hasMarkedText())
        await module.waitForTransition()
        let reopened = VoiceModule(directory: root)
        let finished = try await reopened.archivePage(.latest, query: "另一段文字")
        #expect(finished.rows.first?.document.text == "另一段文字上的校订")
        let result = try await reopened.archivePage(.latest, query: "八十九")
        #expect(result.rows.first?.document.text == expected)
        #expect(result.rows.first?.document.entries.count == 92)
    }

    @Test(arguments: [510, 850])
    func voiceArchiveKeepsLiveUpdatesAndUndoBoundToRecordings(width: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root.appendingPathComponent("Store"))
        func record(_ text: String, at seconds: Int) async throws {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(seconds)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
        }
        let originals = ["明天", "去天津", "开会。"]
        for (i, text) in originals.enumerated() { try await record(text, at: 100 + i) }
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Archive interaction must not start capture")
            return V2RenderVoiceInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        defer { module.stop() }
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let key = "voice-archive-row-" + String(row.id)
        let star = "voice-archive-pin-" + String(row.id)
        module.archiveLocation.query = "去天津"
        let (panel, host) = try await mounted(VoiceArchiveView(module: module, openSettings: {}),
            size: CGSize(width: width, height: 480), publishAccessibility: true)
        defer { panel.close() }
        func editor() -> VoiceArchiveTextView? {
            nativeViews(in: host).compactMap { $0 as? VoiceArchiveTextView }
                .first { $0.accessibilityIdentifier() == key }
        }
        let nodes = try await accessibility(in: panel, requiring: [key, star])
        let field = try #require(editor())
        try #require(panel.makeFirstResponder(field))
        field.setSelectedRange(NSRange(location: 2, length: 0))
        let pin = try #require(nodes.first { $0.accessibilityIdentifier() == star })
        try #require(pin.accessibilityPerformPress())
        func hasUpdatedStar() -> Bool {
            accessibility(in: panel, includeHitTests: true).contains {
                $0.accessibilityIdentifier() == star && $0.accessibilityLabel() == "取消收藏"
            }
        }
        for _ in 0..<60 {
            if hasUpdatedStar() { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(hasUpdatedStar())
        try await record("今天也去天津", at: 600)
        NotificationCenter.default.post(name: .init("SaytileRecognitionUpdated"), object: nil)
        let other = try #require(try await module.archivePage(.latest, query: "今天也").rows.first)
        let arrived = "voice-archive-row-" + String(other.id)
        let updated = try await accessibility(in: panel, requiring: [key, arrived])
        #expect(updated.contains { $0.accessibilityIdentifier() == arrived })
        try #require(panel.firstResponder === field && editor() === field)
        #expect(field.selectedRange() == NSRange(location: 2, length: 0))
        if width == 850 {
            let next = try #require(updated.first { $0.accessibilityIdentifier() == "voice-archive-search-next" })
            try #require(next.accessibilityPerformPress())
            for _ in 0..<60 where panel.firstResponder === field { try await Task.sleep(for: .milliseconds(20)) }
            #expect(panel.firstResponder !== field)
            try #require(panel.makeFirstResponder(field))
            field.setSelectedRange(NSRange(location: 2, length: 0))
        }
        field.deleteBackward(nil)
        field.breakUndoCoalescing()
        #expect(await module.finishDraftSaving())
        #expect(field.string == "明去天津开会。")
        try #require(field.undoManager?.canUndo == true)
        field.undoManager?.undo()
        #expect(await module.finishDraftSaving())
        func savedParts() async throws -> [String] {
            let page = try await module.archivePage(.latest, query: "")
            return try #require(page.rows.first { $0.id == row.id }).document.entries.map(\.displayText)
        }
        #expect(try await savedParts() == originals)
        field.selectAll(nil)
        field.deleteBackward(nil)
        field.breakUndoCoalescing()
        #expect(await module.finishDraftSaving())
        try #require(field.string.isEmpty)
        module.archiveLocation.query = ""
        try await Task.sleep(for: .milliseconds(350))
        _ = try await accessibility(in: panel, requiring: [key])
        let current = try #require(editor())
        try #require(panel.makeFirstResponder(current))
        try #require(current.undoManager?.canUndo == true)
        current.undoManager?.undo()
        #expect(await module.finishDraftSaving())
        #expect(try await savedParts() == originals)
        let plan = try await VoiceParagraphExport.prepare(id: row.id, includeAudio: false, store: store)
        let folder = try await plan.write(to: root, store: store)
        let text = try String(contentsOf: folder.appendingPathComponent("语音转写.txt"), encoding: .utf8)
        #expect(!text.contains("（无转写）"))
        for part in originals { #expect(text.contains(part)) }
        #expect(!panel.isKeyWindow)
    }

    @Test func voiceArchiveKeepsConflictsOnScreenAndShowsHistoryOnlyOnRequest() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let recording = try await store.createRecording()
        try await store.finishRecording(id: recording.id)
        for number in 1...6 { _ = try await store.saveEdit(recordingID: recording.id, text: "仅在历史中\(number)") }
        _ = try await store.saveEdit(recordingID: recording.id, text: "当前正文")
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Looking up revisions must not open the microphone")
            return V2RenderVoiceInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        defer { module.stop() }
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let suffix = String(row.id)
        let key = "voice-archive-row-" + suffix
        let history = "voice-archive-show-match-" + suffix
        let keep = "voice-archive-keep-local-" + suffix
        module.archiveLocation.query = "当前正文"
        let (panel, host) = try await mounted(VoiceArchiveView(module: module, openSettings: {}),
            size: CGSize(width: 510, height: 460), publishAccessibility: true)
        defer { panel.close() }
        let initial = try await accessibility(in: panel, requiring: [key])
        try #require(initial.contains { $0.accessibilityIdentifier() == key })
        module.archiveLocation.query = "仅在历史中"
        try await Task.sleep(for: .milliseconds(400))
        #expect(!accessibility(in: panel, includeHitTests: true).contains { $0.accessibilityIdentifier() == key })
        module.archiveLocation.includeHistory = true
        let hits = try await accessibility(in: panel, requiring: [key, history])
        try #require(hits.contains { $0.accessibilityIdentifier() == history })
        #expect(!hits.contains { $0.accessibilityIdentifier()?.hasPrefix("voice-archive-fragment-") == true })
        let original = try #require(nativeViews(in: host).compactMap { $0 as? VoiceArchiveTextView }
            .first { $0.accessibilityIdentifier() == key })
        try #require(panel.makeFirstResponder(original))
        _ = try await store.saveEdit(recordingID: recording.id, text: "来自其他窗口")
        original.insertText("本次修改", replacementRange: NSRange(location: 0, length: original.string.utf16.count))
        let buffer = try #require(module.archiveWrites[row.id])
        #expect(await !module.finishDraftSaving())
        await buffer.compareVersions(module: module)
        try #require(panel.makeFirstResponder(nil))
        module.archiveLocation.query = "完全不匹配"
        module.archiveLocation.pinnedOnly = true
        try await Task.sleep(for: .milliseconds(360))
        let retained = try await accessibility(in: panel, requiring: [key, keep])
        let choice = try #require(retained.first { $0.accessibilityIdentifier() == keep })
        let field = try #require(nativeViews(in: host).compactMap { $0 as? VoiceArchiveTextView }
            .first { $0.accessibilityIdentifier() == key })
        #expect(field.string == "本次修改")
        try #require(choice.accessibilityPerformPress())
        for _ in 0..<60 where !module.archiveWrites.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
        #expect(module.archiveWrites.isEmpty)
        #expect(try await store.recording(id: recording.id)?.text == "本次修改")
    }

    @Test func voiceArchiveInlineActionsHonorClipboardOwnershipAcrossWidths() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Archive navigation must never activate the microphone")
            return V2RenderVoiceInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        defer { module.stop() }
        let sample = "今天去看海。"
        let row = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: row.id)
        _ = try await store.applyRecognition(ticket: ticket, text: sample, isFinal: true)
        try await store.finishRecording(id: row.id)
        await module.refresh()
        let paragraph = try #require(module.boardParagraphs.first)
        module.archiveLocation.query = "看海"
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let stale = VoiceArchiveCopy(board)
        board.clearContents()
        #expect(board.setString("第二次复制", forType: .string))
        _ = stale.finish(sample)
        _ = VoiceArchiveCopy(board).finish("")
        #expect(board.string(forType: .string) == "第二次复制")
        for width in [510, 850] {
            let browser = VoiceArchiveView(module: module, pasteboard: board, openSettings: {
                Issue.record("Opening the archive should not jump to Settings")
            })
            let (window, _) = try await mounted(browser, size: CGSize(width: width, height: 460), publishAccessibility: true)
            defer { window.close() }
            let fieldID = "voice-archive-row-" + String(paragraph.id)
            let copyID = "voice-library-copy-" + String(paragraph.id)
            let menuID = "voice-library-more-" + String(paragraph.id)
            let tools = try await accessibility(in: window, requiring: [fieldID, copyID, menuID])
            let menu = try #require(tools.first { $0.accessibilityIdentifier() == menuID })
            #expect(menu.accessibilityFrame().width > 12)
            #expect(tools.contains { $0.accessibilityIdentifier() == fieldID })
            #expect(module.archiveLocation.query == "看海")
            let button = try #require(tools.first { $0.accessibilityIdentifier() == copyID })
            let count = board.changeCount
            try #require(button.accessibilityPerformPress())
            for _ in 0..<100 where board.changeCount == count { try await Task.sleep(for: .milliseconds(10)) }
            #expect(board.changeCount != count && board.string(forType: .string) == sample)
            if width == 850 {
                let list = try await accessibility(in: window, requiring: ["voice-archive-clear-search"])
                let clear = try #require(list.first { $0.accessibilityIdentifier() == "voice-archive-clear-search" })
                let content = try #require(window.contentView)
                let field = try #require(nativeViews(in: content).compactMap { $0 as? NSTextField }
                    .first { $0.accessibilityIdentifier() == "voice-archive-search" })
                try #require(field.isEnabled && field.isEditable && !field.visibleRect.isEmpty)
                try #require(window.makeFirstResponder(field))
                let editor = try #require(field.currentEditor() as? NSTextView)
                try #require(editor.string == "看海")
                editor.setMarkedText("lang", selectedRange: .init(location: 4, length: 0),
                                     replacementRange: .init(location: 2, length: 0))
                try #require(editor.hasMarkedText() && module.archiveLocation.query == "看海")
                try #require(clear.accessibilityPerformPress())
                for _ in 0..<50 where module.archiveLocation != VoiceArchiveLocation() || !editor.string.isEmpty {
                    try await Task.sleep(for: .milliseconds(10))
                }
                #expect(module.archiveLocation == VoiceArchiveLocation())
                #expect(field.currentEditor() === editor && !editor.hasMarkedText() && editor.string.isEmpty)
                editor.setMarkedText("jin", selectedRange: .init(location: 3, length: 0), replacementRange: .init(location: 0, length: 0))
                try #require(editor.hasMarkedText())
                field.delegate?.controlTextDidChange?(.init(name: NSControl.textDidChangeNotification, object: field))
                #expect(module.archiveLocation.query == "")
                editor.insertText("今天", replacementRange: editor.markedRange())
                for _ in 0..<50 where module.archiveLocation.query != "今天" {
                    try await Task.sleep(for: .milliseconds(10))
                }
                try #require(module.archiveLocation.query == "今天")
                let key = "voice-archive-row-" + String(paragraph.id)
                let rows = try await accessibility(in: window, requiring: [key])
                #expect(rows.contains { $0.accessibilityIdentifier() == key })
            }
            #expect(!window.isKeyWindow)
        }
        module.stop()
        await module.waitForTransition()
    }

    @Test(arguments: [false, true])
    func voiceLongTranscriptKeepsWholeLinesAtTheLatestPosition(singleScale: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Reading a long transcript must not activate audio input")
            return V2RenderVoiceInput(changed)
        })
        try module.start()
        defer { module.stop() }
        await module.waitForTransition()
        let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 1))
        let ticket = try await store.beginRecognition(recordingID: row.id)
        let sample = """
        早上先到车站取票，行李就放在寄存柜里，轻装去逛老街。上回路过的时候，那家卖手工明信片的小店还没有开门。
        这次可以多留一点时间，看看能不能挑到一张画着灯塔的。午饭后再去坐船，船票已经买好了。
        回来以后把这一趟的照片按日期整理一下，最好能把每张照片是在哪里拍的也一起写下来。我想选几张洗出来，和明信片一起寄回家。
        明天出发前，记得带上旧相机。到海边的时候，天应该还没黑。我们可以沿着码头慢慢走，等到太阳落山，再坐最后一班船回去。
        """
        _ = try await store.applyRecognition(ticket: ticket, text: sample, isFinal: true)
        try await store.finishRecording(id: row.id)
        await module.refresh()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func lineFrames(_ text: NSTextView) throws -> [CGRect] {
            let container = try #require(text.textContainer)
            let layout = try #require(text.layoutManager)
            layout.ensureLayout(for: container)
            var lines = [CGRect]()
            layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) {
                _, used, _, _, _ in
                lines.append(used.offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y))
            }
            return lines
        }
        func snapshot(_ height: CGFloat, width: CGFloat = 240) -> some View {
            VoiceWorkspaceScroll {
                VoiceSurface(module, pasteboard: board).frame(width: width, height: height)
                    .surfaceCard(width: width, settings: .init(), moduleID: BuiltinCatalog.voice)
            }.frame(width: width, height: height)
                .environment(\.colorScheme, .light)
                // Exercise the 1× layout even on a Mac with only a Retina panel.
                .transformEnvironment(\.displayScale) { if singleScale { $0 = 1 } }
                .transaction { $0.disablesAnimations = true }
                .environment(\.accessibilityEnabled, true)
        }
        let (panel, hosting) = try await mounted(snapshot(161), size: CGSize(width: 240, height: 161),
                                                  publishAccessibility: true)
        defer { panel.close() }
        let prefix = singleScale ? "voice-1x" : "voice"
        var initialText: TranscriptLine.TextView?
        for height: CGFloat in [161, 144, 68, 80, 112, 124, 182, 240, 280, 163] {
            let width: CGFloat = height == 182 ? 192 : 240
            hosting.rootView = AnyView(snapshot(height, width: width))
            panel.setContentSize(CGSize(width: width, height: height))
            hosting.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            hosting.layoutSubtreeIfNeeded()
            let text = try #require(nativeViews(in: hosting).compactMap { $0 as? TranscriptLine.TextView }.first)
            if let initialText { #expect(initialText === text) } else { initialText = text }
            let clip = text.visibleRect
            let lines = try lineFrames(text)
            // TextKit advances by 18.72 pt. A fractional intersection that
            // cannot reach the centre of a single pixel is not a visible row.
            let halfPixel = 0.5 / (singleScale ? 1 : panel.backingScaleFactor)
            let visible = lines.filter { $0.intersection(clip).height > halfPixel }
            let last = try #require(lines.last)
            let pixels = try bitmap(hosting, name: "\(prefix)-long-\(Int(height))")
            let frame = clip.insetBy(dx: -0.5, dy: -halfPixel)
            let first = try #require(visible.first)
            #expect(frame.contains(first), "First line \(first) in \(clip) at \(height) pt")
            #expect(frame.contains(last), "Last line \(last) in \(clip) at \(height) pt")
            try #require(lines.count >= 2)
            let pitch = lines[1].minY - lines[0].minY
            let space = height - VoiceControlMetrics.transcriptTop - VoiceControlMetrics.bottom
                - VoiceControlMetrics.captureSize.height - DisplaySettings.voiceFooterGap - 1
            let capacity = Int(floor((space - last.height) / pitch)) + 1
            #expect(visible.count == capacity, "Expected \(capacity) full lines at \(height) pt")
            // Check actual ink, too. A geometrically present line can still be
            // clipped by drawTranscript; at one row that leaves a blank board.
            for row in [first, last] {
                let rect = text.convert(row, to: hosting).insetBy(dx: 1, dy: 1)
                let y = hosting.isFlipped ? rect.minY : hosting.bounds.height - rect.maxY
                let scale = CGFloat(pixels.pixelsWide) / hosting.bounds.width
                let hasInk = (Int(y * scale)..<Int((y + rect.height) * scale)).contains { py in
                    (Int(rect.minX * scale)..<Int(rect.maxX * scale)).contains { px in
                        guard let color = pixels.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB) else { return false }
                        return color.alphaComponent > 0.8 && color.brightnessComponent < 0.5
                    }
                }
                #expect(hasInk, "No rendered text in \(row) at \(height) pt")
            }
            #expect(text.string == sample && module.capture == .paused)
        }

        let next = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 181))
        let recognition = try await store.beginRecognition(recordingID: next.id)
        _ = try await store.applyRecognition(ticket: recognition, text: "还要多带一卷胶片。", isFinal: true)
        try await store.finishRecording(id: next.id)
        await module.refresh()
        try await Task.sleep(for: .milliseconds(150))
        hosting.layoutSubtreeIfNeeded()
        _ = try bitmap(hosting, name: "\(prefix)-short-after-long")
        let rows = nativeViews(in: hosting).compactMap { $0 as? TranscriptLine.TextView }
        let latest = try #require(rows.first { $0.string == "还要多带一卷胶片。" })
        #expect(latest.visibleRect.insetBy(dx: -0.5, dy: -0.5).contains(latest.bounds))
        let text = try #require(initialText)
        // Four lines from the previous paragraph and one new line fit at 163 pt.
        let previousLines = try lineFrames(text)
        let previousLine = try #require(previousLines.dropLast(3).last)
        #expect(text.visibleRect.insetBy(dx: -0.5, dy: -0.5).contains(previousLine))

        // Reading and selecting an earlier passage opts out of following the tail.
        let selection = NSRange(location: 0, length: 2)
        text.setSelectedRange(selection, affinity: .downstream, stillSelecting: false)
        text.scrollRangeToVisible(selection)
        try await Task.sleep(for: .milliseconds(100))
        try #require(text.visibleRect.minY <= 1 && !text.followsTail)
        hosting.rootView = AnyView(snapshot(124))
        panel.setContentSize(CGSize(width: 240, height: 124))
        try await Task.sleep(for: .milliseconds(100))
        hosting.layoutSubtreeIfNeeded()
        #expect(text.visibleRect.minY <= 1)
        #expect(text.selectedRange() == selection)
        #expect(text.window === panel && !text.followsTail)
    }

    @Test func voiceWorkspaceIdentityBelongsToTheOuterNativeScrollAndBothFooterControls() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Reading a voice workspace must not open audio input")
            return V2RenderVoiceInput(changed)
        })
        try voice.start()
        await voice.waitForTransition()
        defer { voice.stop() }
        let row = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: row.id)
        _ = try await store.applyRecognition(ticket: ticket, text: "隔离测试文字", isFinal: true)
        try await store.finishRecording(id: row.id)
        await voice.refresh()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let identifier = "nearpane-domain-workspace-" + BuiltinCatalog.voice
        // Match the nested workbench scrollers: the rail belongs to the outer
        // 220pt panel while only the 144pt voice viewport owns this identity.
        let wrapped = ScrollView(.vertical) {
            VStack(spacing: 8) {
                Color.clear.frame(width: 240, height: 68)
                VoiceWorkspaceScroll {
                    VoiceSurface(voice, pasteboard: board, settings: .init())
                        .frame(width: 240, height: 144)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(identifier)
                .frame(width: 240, height: 144)
            }
        }.scrollIndicators(.never)
        let (window, surface) = try await mounted(wrapped, size: CGSize(width: 240, height: 220),
                                                  publishAccessibility: true)
        defer { window.close() }
        let native = nativeViews(in: surface).compactMap { $0 as? NSScrollView }
        let matching = native.filter { $0.accessibilityIdentifier() == identifier
            && $0.window === window && !$0.isHiddenOrHasHiddenAncestor }
        #expect(matching.count == 1)
        let workspace = try #require(matching.first)
        #expect(workspace.accessibilityRole() == .scrollArea)
        #expect(workspace.accessibilityLabel() == "语音板")
        #expect(abs(workspace.bounds.width - 240) <= 1)
        #expect(abs(workspace.bounds.height - 144) <= 1)
        let nodes = try await accessibility(in: window, requiring: ["voice-copy", "voice-capture-toggle"])
        let copy = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-copy" })
        let capture = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-capture-toggle" })
        let frame = window.convertToScreen(workspace.convert(workspace.visibleRect, to: nil))
        #expect(frame.insetBy(dx: -1, dy: -1).contains(copy.accessibilityFrame()))
        #expect(frame.insetBy(dx: -1, dy: -1).contains(capture.accessibilityFrame()))
        #expect(voice.capture == .paused)
    }

    @Test func emptyVoiceSurfaceKeepsTheSameFooterWithoutStartingInput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root.appendingPathComponent("Voice"))
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Opening an empty board must never activate the microphone")
            return V2RenderVoiceInput(changed)
        })
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.memo, BuiltinCatalog.screenshots]
        var config = HostConfiguration()
        config.modules = ids.map { ModulePreference(id: $0, enabled: true) }
        let host = HostSession(store: MemoryConfigurationStore(config), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, coreFactories: [BuiltinCatalog.voice: { voice }], publicRelease: true)
        await host.start()
        defer { host.stop() }
        await voice.waitForTransition()
        let selection = DualSurfaceSelection()
        selection.selectManually(BuiltinCatalog.voice)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for dark in [false, true] {
            for height: CGFloat in [CGFloat(WorkbenchVisualPolicy.panelHeight), 124] {
                let panel = VStack(spacing: 8) {
                    DomainButtonBoard(host: host, selection: selection, preferences: config.modules, edge: .right,
                        thickness: 240, settings: .init(), modules: nil, captureSessionActive: false,
                        showsDotShortcut: true).frame(width: 240, height: 68)
                    VoiceSurface(voice, pasteboard: board, settings: .init())
                        .frame(width: 240, height: height)
                        .surfaceCard(width: 240, settings: .init(), moduleID: BuiltinCatalog.voice)
                }.padding(14)
                let (window, surface) = try await mounted(panel, size: CGSize(width: 268, height: 104 + height),
                    dark: dark, publishAccessibility: true)
                defer { window.close() }
                let nodes = try await accessibility(in: window, requiring: ["voice-capture-toggle", "voice-copy"])
                let controls = nodes.filter { $0.accessibilityIdentifier() == "voice-capture-toggle" }
                #expect(controls.count == 1)
                let capture = try #require(controls.first)
                let copy = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-copy" })
                let left = copy.accessibilityFrame(), right = capture.accessibilityFrame()
                #expect(copy.accessibilityEnabled == false)
                // No permission, model or capture caption is rendered on the board.
                // Keep the native action label available even when the input is absent.
                let captions = nodes.filter {
                    (V2AccessibilityNode.objectValue($0.object, "accessibilityRole") as? String) == "AXStaticText"
                }.compactMap { V2AccessibilityNode.objectValue($0.object, "accessibilityValue") as? String }
                #expect(captions.allSatisfy { $0.isEmpty })
                let input = VoiceInputRoute.current()
                let grant = AVCaptureDevice.authorizationStatus(for: .audio)
                #expect(capture.accessibilityEnabled == (input.action == nil && grant != .restricted))
                if input.action != nil { #expect(capture.accessibilityLabel() == input.label) }
                else if grant == .restricted { #expect(capture.accessibilityLabel() == "系统已限制麦克风访问") }
                else if grant == .denied { #expect(capture.accessibilityLabel() == "打开麦克风权限设置") }
                #expect(abs(left.width - 30) <= 0.5 && abs(left.height - 26) <= 0.5)
                #expect(abs(right.width - 54) <= 0.5 && abs(right.height - 26) <= 0.5)
                #expect(abs(left.midY - right.midY) <= 0.5 && left.maxX < right.minX)
                #expect(window.frame.contains(left) && window.frame.contains(right))
                #expect(voice.capture == .paused)
                if height == WorkbenchVisualPolicy.panelHeight {
                    _ = try bitmap(surface, name: dark ? "Voice-Idle-Dark" : "Voice-Idle-Light")
                }
            }
        }
    }

    @Test func captureModesRetainAnInterruptedVoiceStopWithoutALiveMark() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        var input: V2RenderVoiceInput?
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in
            let device = V2RenderVoiceInput(changed)
            input = device
            return device
        })
        try voice.start()
        await voice.waitForTransition()
        defer { voice.stop() }
        for count in 2...5 {
            let grid = WorkbenchButtonGrid(count: count, horizontal: true,
                thickness: Double(count) * WorkbenchButtonGrid.railPitch + 8, captureIndex: 0)
            let keyCount = grid.frames.count
            #expect(keyCount == max(3, count))
            if count == 2 { #expect(grid.height == 124 && grid.frames.allSatisfy { $0.height == 36 }) }
            await voice.toggle(requestPermission: false)
            let device = try #require(input)
            let live = CaptureVoiceControl(voice: voice, slot: 1, keyCount: keyCount)
            #expect(live.stopTitle == "暂停收音" && voice.isListening && live.status == "正在收音")
            device.changed(.interrupted("设备断开"), 0, nil)
            let paused = CaptureVoiceControl(voice: voice, slot: 1, keyCount: keyCount)
            #expect(paused.stopTitle == "停止自动恢复收音" && !voice.isListening && paused.status == "收音中断")
            #expect(paused.reservedSlot == (keyCount >= 4 ? 1 : nil))
            #expect(paused.reservedSlot == live.reservedSlot)
            let overflow = CaptureVoiceControl(voice: voice, slot: nil, keyCount: keyCount)
            #expect(overflow.reservedSlot == nil && overflow.stopTitle == paused.stopTitle)
            await voice.pauseFromButtonBoard()
            device.changed(.listening, 0, nil)
            #expect(voice.capture == .paused && !voice.isListening)
            let stopped = CaptureVoiceControl(voice: voice, slot: 1, keyCount: keyCount)
            #expect(stopped.stopTitle == nil && stopped.reservedSlot == nil && stopped.status.isEmpty)
            #expect(device.pauseCount == count - 1)
        }
    }

    @Test(arguments: [false, true])
    func compactCaptureRailKeepsAllThreeKeysWhenPausingVoice(interrupted: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        var input: V2RenderVoiceInput?
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in
            let device = V2RenderVoiceInput(changed)
            input = device
            return device
        })
        try voice.start()
        defer { voice.stop() }
        await voice.waitForTransition()
        await voice.toggle(requestPermission: false)
        let device = try #require(input)
        if interrupted { device.changed(.interrupted("设备断开"), 0, nil) }

        let grid = WorkbenchButtonGrid(count: 2, horizontal: true, thickness: 124, captureIndex: 0)
        let tray = TrayModule { _, _ in throw CancellationError() }
        let rail = TrayCaptureModeBoard(module: tray, grid: grid).controls(selected: .window)
            .modifier(CaptureVoiceControl(voice: voice, slot: 1, keyCount: grid.frames.count))
            .accessibilityIdentifier("capture-rail")
        let (panel, _) = try await mounted(rail, size: CGSize(width: 68, height: 124), publishAccessibility: true)
        defer { panel.close() }
        let keys: Set<String> = ["tray-capture-cancel", "tray-capture-mode-region", "tray-capture-mode-fullScreen"]
        let nodes = try await accessibility(in: panel, requiring: keys.union(["capture-rail"]))
        #expect(keys.isSubset(of: Set(nodes.compactMap { $0.accessibilityIdentifier() })))
        let group = try #require(nodes.first { $0.accessibilityIdentifier() == "capture-rail" })
        let value = V2AccessibilityNode.objectValue(group.object, "accessibilityValue") as? String
        #expect(value == (interrupted ? "收音中断" : "正在收音"))
        try await performVoiceAction(interrupted ? "停止自动恢复收音" : "暂停收音", in: panel, on: "capture-rail")
        let end = ContinuousClock.now.advanced(by: .seconds(1))
        while (voice.canPauseFromButtonBoard || voice.busy) && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(10))
        }
        device.changed(.listening, 0, nil)
        #expect(device.pauseCount == 1 && voice.capture == .paused && !voice.canPauseFromButtonBoard)
    }

    @Test func failedAndBriefArchivePlaybackNoticesStayVisibleAfterStopping() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let device = V2RenderVoiceInput { _, _, _ in Issue.record("Listening must remain off") }
        let voice = VoiceModule(openStore: { store }, makeInput: { _, _ in device })
        try voice.start()
        await voice.waitForTransition()
        defer { voice.stop() }
        let row = try await store.createRecording()
        try await store.registerAudioChunk(recordingID: row.id, relativePath: row.id.uuidString + "/0001.caf", frames: 1600)
        try await store.finishRecording(id: row.id)
        let paragraph = try #require(try await voice.archivePage(.latest, query: "").rows.first?.paragraph)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let browser = VoiceArchiveView(module: voice, pasteboard: board, openSettings: {})
        let (window, _) = try await mounted(browser, size: CGSize(width: 510, height: 460), publishAccessibility: true)
        defer { window.close() }
        let noticeID = "voice-archive-playback-notice-" + String(paragraph.id)
        let playID = "voice-library-play-" + String(paragraph.id)
        for (index, message) in ["原音文件已丢失", "原音无法解码", "有 1 段原音已删除或不可用，已跳过"].enumerated() {
            device.playbackFailure = index == 0 ? message : nil
            device.decoderFailure = index == 1 ? message : nil
            device.partialResult = index == 2 ? message : nil
            let actions = try await accessibility(in: window, requiring: [playID])
            let button = try #require(actions.first { $0.accessibilityIdentifier() == playID })
            try #require(button.accessibilityPerformPress())
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            if index == 1 {
                while device.reportDecodeFailure == nil && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let report = try #require(device.reportDecodeFailure)
                device.reportDecodeFailure = nil
                report()
            }
            while voice.playbackNotice(for: paragraph.id) != message && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(voice.archivePlaybackParagraph == nil && voice.playbackNotice(for: paragraph.id) == message)
            try await Task.sleep(for: .milliseconds(100))
            let nodes = try await accessibility(in: window, requiring: [noticeID])
            let result = try #require(nodes.first { $0.accessibilityIdentifier() == noticeID })
            let value = V2AccessibilityNode.objectValue(result.object, "accessibilityValue") as? String
            #expect(result.accessibilityLabel() == message || value == message)
            #expect(result.accessibilityFrame().intersects(window.frame))
        }
        voice.stopArchivePlayback()
        #expect(voice.playbackNotice(for: paragraph.id) == nil)
    }

    @Test func interruptedVoiceCanBeStoppedInPlaceWithoutRequestingInputAgain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        var input: V2RenderVoiceInput?
        var starts = 0
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in
            let device = V2RenderVoiceInput { state, level, error in
                if state == .listening { starts += 1 }
                changed(state, level, error)
            }
            input = device
            return device
        })
        try voice.start()
        await voice.waitForTransition()
        defer { voice.stop() }
        await voice.toggle(requestPermission: false)
        let device = try #require(input)
        device.changed(.interrupted("设备断开"), 0, nil)
        #expect(voice.canPauseFromButtonBoard && !voice.isListening)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let view = VoiceSurface(voice, pasteboard: board).frame(width: 240, height: 144).padding(12)
        let (window, surface) = try await mounted(view, size: CGSize(width: 264, height: 168),
                                                 dark: false, publishAccessibility: true)
        defer { window.close() }
        let nodes = try await accessibility(in: window, requiring: ["voice-capture-toggle"])
        let control = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-capture-toggle" })
        #expect(control.accessibilityLabel() == "停止自动恢复收音")
        #expect(!nodes.contains {
            (V2AccessibilityNode.objectValue($0.object, "accessibilityRole") as? String) == "AXStaticText" &&
            (V2AccessibilityNode.objectValue($0.object, "accessibilityValue") as? String) == "收音中断"
        })
        #expect(control.accessibilityEnabled == true)
        _ = try bitmap(surface, name: "Voice-Interrupted")
        #expect(control.accessibilityPerformPress())
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
        while (voice.canPauseFromButtonBoard || voice.busy) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(device.pauseCount == 1 && starts == 1)
        #expect(voice.capture == .paused && !voice.canPauseFromButtonBoard)
    }

    @Test func saytileTwoBoardsUseTheNativeSelectorAndCopyOnlyTheCurrentParagraph() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-boards-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root.appendingPathComponent("Voice"))
        let sample = "下次去海边，想住在码头附近。清早推开窗，就能听见汽笛声。要记得带上那台旧相机，再多带一卷胶片"
        var input: V2RenderVoiceInput?
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in
            let device = V2RenderVoiceInput(changed)
            input = device
            return device
        })
        let ids = [BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.tasks, BuiltinCatalog.voice]
        var config = HostConfiguration()
        config.modules = ids.map { ModulePreference(id: $0, enabled: true) }
        config.showsDotShortcut = false
        let host = HostSession(store: MemoryConfigurationStore(config), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, coreFactories: [BuiltinCatalog.voice: { voice }], publicRelease: true)
        await host.start()
        defer { host.stop() }
        await voice.waitForTransition()
        for (index, text) in ["周五下班前去取照片。", sample].enumerated() {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(index * 90)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
        }
        await voice.refresh()
        #expect(input == nil && voice.capture == .paused)
        let selection = DualSurfaceSelection()
        selection.selectManually(BuiltinCatalog.voice)
        let composition = WorkbenchComposition(host: host, modules: nil, display: nil, selection: selection)
        let (layout, _) = composition.measure(in: .init(width: 240, height: 800), settings: .init(), edge: .right)
        let frame = try #require(layout.content.frame(for: BuiltinCatalog.voice))
        #expect(frame.height == WorkbenchVisualPolicy.panelHeight)
        let control = try #require(layout.buttonBoard)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        await voice.toggle(requestPermission: false)
        input?.changed(.speaking, 0.82, nil)
        for dark in [false, true] {
            let selector = DomainButtonBoard(host: host, selection: selection,
                preferences: config.modules, edge: .right, thickness: 240, settings: .init(),
                modules: nil, captureSessionActive: false)
            let panel = VStack(spacing: 8) {
                selector.frame(width: 240, height: control.height)
                VoiceSurface(voice, pasteboard: board, settings: .init())
                    .frame(width: frame.width, height: frame.height)
                    .surfaceCard(width: frame.width, settings: .init(), moduleID: BuiltinCatalog.voice)
            }.padding(12)
            let (window, surface) = try await mounted(panel,
                size: CGSize(width: 264, height: control.height + 32 + frame.height),
                dark: dark, publishAccessibility: true)
            defer { window.close() }
            _ = try bitmap(surface, name: dark ? "Saytile-Dark" : "Saytile-Light")
            let tail = try #require(nativeViews(in: surface).compactMap { $0 as? TranscriptLine.TextView }
                .first { $0.string == sample })
            let manager = try #require(tail.layoutManager)
            let container = try #require(tail.textContainer)
            manager.ensureLayout(for: container)
            let line = manager.lineFragmentUsedRect(forGlyphAt: manager.numberOfGlyphs - 1, effectiveRange: nil)
                .offsetBy(dx: tail.textContainerOrigin.x, dy: tail.textContainerOrigin.y)
            #expect(tail.visibleRect.insetBy(dx: -1, dy: -1).contains(line), "tail \(tail.visibleRect) line \(line)")
            let nodes = try await accessibility(in: window, requiring: ["voice-copy", "nearpane-domain-" + BuiltinCatalog.voice])
            let copy = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-copy" })
            #expect(copy.accessibilityPerformPress())
            let pasteDeadline = ContinuousClock.now.advanced(by: .milliseconds(500))
            while board.string(forType: .string) != sample && ContinuousClock.now < pasteDeadline {
                try await Task.sleep(for: .milliseconds(15))
            }
            #expect(board.string(forType: .string) == sample)
            #expect(voice.isListening)
        }
        selection.selectManually(BuiltinCatalog.memo)
        #expect(voice.isListening)
        await voice.pauseFromButtonBoard()
        await voice.pauseFromButtonBoard()
        #expect(voice.capture == .paused && input?.pauseCount == 1)
    }

    @Test func voiceArchiveCanRetryAnAudioOnlyFragmentWithoutOpeningTheMicrophone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        var input: V2RenderVoiceInput?
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in
            let device = V2RenderVoiceInput(changed)
            input = device
            return device
        })
        try voice.start()
        await voice.waitForTransition()
        defer { voice.stop() }
        let row = try await store.createRecording()
        // Use the production journal's durable PCM16 WAV, not a raw buffer
        // labelled as CAF. The archive retry streams this canonical layout.
        let journal = try PCMJournal(directory: store.audioDirectory, recordingID: row.id)
        try journal.openChunk()
        try journal.append(Data(repeating: 0, count: 3200))
        try journal.closeChunk()
        #expect(journal.frames == 1600)
        try await store.registerAudioChunk(recordingID: row.id, relativePath: journal.relativePath, frames: journal.frames)
        let ticket = try await store.beginRecognition(recordingID: row.id)
        try await store.finishRecording(id: row.id)
        try await store.failRecognition(ticket: ticket, message: "RecogRejected")
        await voice.refresh()
        #expect(voice.boardParagraphs.isEmpty)
        #expect(await voice.copiedParagraph(nil) == nil)
        let page = try await voice.archivePage(.latest, query: "")
        let paragraph = try #require(page.rows.first)
        #expect(paragraph.document.text.isEmpty && paragraph.paragraph.hasAudio)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let browser = VoiceArchiveView(module: voice, pasteboard: board, openSettings: {})
        let (window, _) = try await mounted(browser, size: CGSize(width: 510, height: 460), publishAccessibility: true)
        defer { window.close() }
        let key = "voice-archive-retry"
        let nodes = try await accessibility(in: window, requiring: [key])
        let retry = try #require(nodes.first { $0.accessibilityIdentifier() == key },
                                 "Available controls: \(nodes.compactMap { $0.accessibilityIdentifier() })")
        #expect(input == nil)
        let audioURL = store.audioDirectory.appendingPathComponent(journal.relativePath)
        let original = try Data(contentsOf: audioURL)
        var invalid = original
        invalid[0] = 0
        try invalid.write(to: audioURL)
        try #require(retry.accessibilityPerformPress())
        let noticeID = "voice-archive-retry-notice-" + row.id.uuidString
        let feedback = try await accessibility(in: window, requiring: [noticeID])
        #expect(feedback.contains { $0.accessibilityIdentifier() == noticeID })
        #expect(voice.archiveRetryFailure?.recordingID == row.id)
        #expect(input == nil && voice.capture == .paused)
        #expect(try Data(contentsOf: audioURL) == invalid)
        try original.write(to: audioURL)
        let ready = ContinuousClock.now.advanced(by: .seconds(2))
        while !voice.canRetryArchive && ContinuousClock.now < ready {
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(voice.canRetryArchive)
        let recovered = try await accessibility(in: window, requiring: [key])
        let retryAgain = try #require(recovered.first { $0.accessibilityIdentifier() == key })
        try #require(retryAgain.accessibilityPerformPress())
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while input?.retried == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(input?.retried == row.id && voice.capture == .paused)
        #expect(voice.archiveRetryFailure == nil)
    }

    @Test func voiceSilentHistoryAndFullscreenLeaveTheReadingSurfaceUnchanged() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-history-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let voice = VoiceModule(openStore: { store }, makeInput: { _, changed in V2RenderVoiceInput(changed) })
        let ids = [BuiltinCatalog.voice, BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.tasks]
        var config = HostConfiguration()
        config.modules = ids.map { ModulePreference(id: $0, enabled: true) }
        config.showsDotShortcut = false
        let host = HostSession(store: MemoryConfigurationStore(config), provider: UnavailableDesktopProvider(),
            includeSampleModules: false, coreFactories: [BuiltinCatalog.voice: { voice }], publicRelease: true)
        await host.start()
        defer { host.stop() }
        await voice.waitForTransition()
        let sample = "周五下班前去取照片。下次去海边，记得带上那台旧相机。"
        let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 1))
        let ticket = try await store.beginRecognition(recordingID: row.id)
        _ = try await store.applyRecognition(ticket: ticket, text: sample, isFinal: true)
        try await store.finishRecording(id: row.id)
        await voice.refresh()
        let selection = DualSurfaceSelection()
        selection.selectManually(BuiltinCatalog.voice)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for dark in [false, true] {
            let height = WorkbenchButtonGrid.railLength(available: 480)
            let panel = HStack(alignment: .top, spacing: 8) {
                VoiceSurface(voice, pasteboard: board, settings: .init())
                    .frame(width: 240, height: height)
                    .surfaceCard(width: 240, settings: .init(), moduleID: BuiltinCatalog.voice)
                DomainButtonBoard(host: host, selection: selection, preferences: config.modules,
                    edge: .right, thickness: 68, settings: .init(), modules: nil, captureSessionActive: false,
                    transposedLength: 240)
                    .frame(width: 68, height: height)
            }.padding(12)
            let (window, surface) = try await mounted(panel, size: CGSize(width: 340, height: height + 24),
                                                       dark: dark, publishAccessibility: true)
            defer { window.close() }
            let name = dark ? "Voice-History-Dark" : "Voice-History-Light"
            let before = try bitmap(surface, name: name + "-before")
            for t in [180, 186] {
                let time = Double(t + (dark ? 360 : 0))
                let failed = try await store.createRecording(createdAt: Date(timeIntervalSince1970: time))
                let directory = store.audioDirectory.appendingPathComponent(failed.id.uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let path = failed.id.uuidString + "/0001.caf"
                try Data(repeating: 0, count: 3200).write(to: store.audioDirectory.appendingPathComponent(path))
                try await store.registerAudioChunk(recordingID: failed.id, relativePath: path, frames: 1600)
                let attempt = try await store.beginRecognition(recordingID: failed.id)
                try await store.finishRecording(id: failed.id)
                try await store.failRecognition(ticket: attempt, message: "RecogRejected")
            }
            await voice.toggle(requestPermission: false)
            await voice.interruptForHost(.fullscreen)?.value
            await voice.refresh()
            #expect(voice.issue != nil && !voice.isListening)
            #expect(voice.rows.filter(\.canRetryTranscription).count == (dark ? 4 : 2))
            try await Task.sleep(for: .milliseconds(250))
            surface.layoutSubtreeIfNeeded()
            let after = try bitmap(surface, name: name)
            #expect(before.representation(using: .png, properties: [:]) == after.representation(using: .png, properties: [:]))
            let nodes = try await accessibility(in: window, requiring: ["voice-copy", "voice-capture-toggle"])
            let copy = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-copy" })
            board.clearContents()
            #expect(copy.accessibilityPerformPress())
            let pasteDeadline = ContinuousClock.now.advanced(by: .milliseconds(500))
            while board.string(forType: .string) != sample && ContinuousClock.now < pasteDeadline {
                try await Task.sleep(for: .milliseconds(15))
            }
            #expect(board.string(forType: .string) == sample)
            // Do not overwrite a subsequent external copy while this native
            // click's whole-paragraph query is still asynchronous.
            let currentNodes = try await accessibility(in: window, requiring: ["voice-copy"])
            let currentCopy = try #require(currentNodes.first { $0.accessibilityIdentifier() == "voice-copy" })
            #expect(currentCopy.accessibilityPerformPress())
            board.clearContents()
            try #require(board.setString("其他应用的新内容", forType: .string))
            try await Task.sleep(for: .milliseconds(150))
            #expect(board.string(forType: .string) == "其他应用的新内容")
        }
    }

    @Test func voiceTargetsStayAlignedAndUnclippedWhenStowedOrExpanded() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-v2-voice-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try SaytileStore(directory: directory)
        var device: V2RenderVoiceInput?
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            let input = V2RenderVoiceInput(changed)
            device = input
            return input
        })
        try module.start()
        defer { module.stop() }
        await module.waitForTransition()
        let recording = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: recording.id)
        let text = "把这个想法先记下来。\n让工具退到一旁，正在做的事留在眼前。"
        _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: false)
        await module.refresh()
        await module.toggle(requestPermission: false)
        device?.changed(.speaking, 0.65, nil)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var expectedCopy = text
        let cases: [(String, CGSize)] = [
            ("reading", CGSize(width: 240, height: 180)),
            ("full", CGSize(width: 240, height: 144)),
            ("minimum", CGSize(width: 240, height: 124)),
            ("vertical", CGSize(width: 240, height: 240)),
            ("five-keys", CGSize(width: 298, height: 144)),
            ("wide-short", CGSize(width: 356, height: 124))
        ]
        for dark in [false, true] {
            for (name, size) in cases {
                let view = VoiceSurface(module, pasteboard: board, settings: .init())
                    .frame(width: size.width, height: size.height)
                    .surfaceCard(width: size.width, settings: .init(), moduleID: BuiltinCatalog.voice)
                    .padding(12)
                let (panel, hosting) = try await mounted(view, size: CGSize(width: size.width + 24, height: size.height + 24),
                    dark: dark, publishAccessibility: true)
                defer { panel.close() }
                // Preserve the rendered result even if a following geometry or
                // accessibility assertion fails.
                _ = try bitmap(hosting, name: "voice-" + name + (dark ? "-dark" : "-light"))
                let nodes = try await accessibility(in: panel, requiring: ["voice-copy", "voice-capture-toggle"])
                let copy = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-copy" })
                let capture = try #require(nodes.first { $0.accessibilityIdentifier() == "voice-capture-toggle" })
                let left = copy.accessibilityFrame(), right = capture.accessibilityFrame()
                #expect(abs(left.width - 30) <= 0.5 && abs(left.height - 26) <= 0.5)
                #expect(abs(right.width - 54) <= 0.5 && abs(right.height - 26) <= 0.5)
                #expect(abs(left.midY - right.midY) <= 0.5 && left.maxX < right.minX)
                #expect(panel.frame.insetBy(dx: -1, dy: -1).contains(left))
                #expect(panel.frame.insetBy(dx: -1, dy: -1).contains(right))
                let panelContent = panel.frame.insetBy(dx: 12, dy: 12)
                #expect(abs(left.minX - panelContent.minX - VoiceControlMetrics.leading) <= 1)
                #expect(abs(panelContent.maxX - right.maxX - VoiceControlMetrics.trailing) <= 1)
                #expect(abs(right.minY - panelContent.minY - VoiceControlMetrics.bottom) <= 1)
                do {
                    let transcript = try #require(nativeViews(in: hosting).compactMap { $0 as? TranscriptLine.TextView }.first)
                    let container = try #require(transcript.textContainer)
                    let manager = try #require(transcript.layoutManager)
                    manager.ensureLayout(for: container)
                    // Follow the last complete line in a short viewport. When
                    // the document fits, both ends must be visible without scrolling.
                    let fits = manager.usedRect(for: container).height <= transcript.visibleRect.height
                    let last = manager.numberOfGlyphs - 1
                    for glyph in fits ? [0, last] : [last] {
                        let line = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
                            .offsetBy(dx: transcript.textContainerOrigin.x, dy: transcript.textContainerOrigin.y)
                        #expect(line.height > 14)
                        #expect(transcript.visibleRect.insetBy(dx: -0.5, dy: -0.5).contains(line))
                        let screenLine = panel.convertToScreen(transcript.convert(line, to: nil))
                        #expect(screenLine.minY >= right.maxY + 1)
                        #expect(panel.frame.insetBy(dx: -1, dy: -1).contains(screenLine))
                    }
                }
                // Each mount must complete its own copy. A stale pasteboard value
                // cannot prove the new button works or that the saved edit survived.
                board.clearContents()
                #expect(copy.accessibilityPerformPress())
                for _ in 0..<10 where board.string(forType: .string) != expectedCopy {
                    try await Task.sleep(for: .milliseconds(10))
                }
                #expect(board.string(forType: .string) == expectedCopy, "Copy at \(name), dark=\(dark)")
                #expect(!nodes.contains { $0.accessibilityIdentifier() == "voice-expand" })
                if dark && name == "minimum" {
                    let windows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
                    let transcript = try #require(nativeViews(in: hosting).compactMap { $0 as? TranscriptLine.TextView }.first)
                    #expect(transcript.accessibilityPerformPress())
                    let editor = try await voiceEditor(in: hosting)
                    #expect(module.isEditingOnBoard && module.sidebarMinimumHeight == 124)
                    #expect(editor.visibleRect.height > 20)
                    let editingNodes = try await accessibility(in: panel, requiring: ["voice-copy", "voice-capture-toggle"])
                    #expect(!editingNodes.contains { $0.accessibilityIdentifier()?.hasPrefix("voice-edit-") == true })
                    #expect(editingNodes.first { $0.accessibilityIdentifier() == "voice-copy" }?.accessibilityFrame() == left)
                    let edited = text + "\n在原位修订。"
                    editor.insertText(edited, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                    try await performVoiceAction("保存修改", in: panel)
                    // The model may finish before SwiftUI replaces the editor.
                    // Within the same two seconds require the saved text on screen.
                    let revised = try await savedVoiceText(edited, module: module, in: hosting)
                    #expect(!module.isEditingOnBoard && module.transcript == edited)
                    #expect(revised.accessibilityPerformPress())
                    let cancellingEditor = try await voiceEditor(in: hosting)
                    cancellingEditor.insertText("取消这次修改", replacementRange: NSRange(location: 0, length: cancellingEditor.string.utf16.count))
                    try await performVoiceAction("取消修改", in: panel)
                    _ = try await savedVoiceText(edited, module: module, in: hosting)
                    #expect(!module.isEditingOnBoard && module.transcript == edited)
                    expectedCopy = edited
                    #expect(Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)) == windows)
                    #expect(module.capture == .speaking)
                }
                #expect(device?.pauseCount == 0)
            }
        }
        module.stop()
        await module.waitForTransition()
    }

    private func savedVoiceText(_ text: String, module: VoiceModule, in hosting: NSView) async throws -> TranscriptLine.TextView {
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        var matched: TranscriptLine.TextView?
        repeat {
            hosting.layoutSubtreeIfNeeded()
            if !module.isEditingOnBoard && module.transcript == text {
                matched = nativeViews(in: hosting).compactMap { $0 as? TranscriptLine.TextView }.first {
                    $0.window === hosting.window && !$0.isHiddenOrHasHiddenAncestor &&
                        !$0.visibleRect.isEmpty && $0.string == text
                }
                if matched != nil { break }
            }
            try await Task.sleep(for: .milliseconds(20))
        } while ContinuousClock.now < end
        return try #require(matched, "Saved text must return in a visible transcript after saving or cancelling.")
    }

    private func voiceEditor(in hosting: NSView) async throws -> NSTextView {
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        repeat {
            try await Task.sleep(for: .milliseconds(20))
            hosting.layoutSubtreeIfNeeded()
            if let editor = nativeViews(in: hosting).compactMap({ $0 as? NSTextView }).first(where: { $0.isEditable }) {
                return editor
            }
        } while ContinuousClock.now < end
        throw CocoaError(.coderValueNotFound)
    }

    private func performVoiceAction(_ title: String, in panel: NSPanel, on identifier: String = "voice-copy") async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(2))
        repeat {
            try await Task.sleep(for: .milliseconds(30))
            panel.contentView?.layoutSubtreeIfNeeded()
            for node in accessibility(in: panel, includeHitTests: true) where node.accessibilityIdentifier() == identifier {
                let actions = V2AccessibilityNode.objectValue(node.object, "accessibilityCustomActions") as? [NSAccessibilityCustomAction]
                guard let action = actions?.first(where: { $0.name == title }) else { continue }
                if let handler = action.handler { try #require(handler()); return }
                if let target = action.target, let selector = action.selector {
                    try #require(NSApp.sendAction(selector, to: target, from: action))
                    return
                }
            }
        } while ContinuousClock.now < end
        Issue.record("Missing voice action \(title)")
    }

    private func windowPixels() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 320, height: 360, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.18, green: 0.45, blue: 0.72, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 360))
        context.setFillColor(CGColor(gray: 0.93, alpha: 1))
        context.fill(CGRect(x: 0, y: 330, width: 320, height: 30))
        return try #require(context.makeImage())
    }

    private func picture(display: SurfaceRect) throws -> (StageGroupDeparture, [UUID: CGImage]) {
        let identity = NativeSpaceWindow(pid: 999, birth: 1, number: 999)
        let memberID = UUID(), lifetime = UUID()
        let window = SurfaceRect(x: display.x, y: display.y, width: display.width / 2, height: display.height)
        let member = StageGroupDeparture.Member(id: memberID,
            before: StageWindowState(window: identity, lifetime: lifetime, frame: window, visibility: .visible),
            appearance: lifetime, layout: SurfaceRect(width: 0.5, height: 1), rank: 0)
        let departure = StageGroupDeparture(id: UUID(), group: UUID(), generation: UUID(), session: UUID(),
            scope: .init(display: UUID(), nativeSpace: UUID()), nativeID: 1, topology: "native-render-fixture",
            area: display, members: [member])
        return (departure, [memberID: try windowPixels()])
    }

    @Test func spaceBackingIsNeutralAndWindowPixelsRemainOpaque() async throws {
        let size = CGSize(width: 240, height: 142)
        let display = SurfaceRect(width: 1920, height: 1080)
        let (departure, images) = try picture(display: display)
        for dark in [false, true] {
            var contentSamples = [NSColor]()
            for opaque in [false, true] {
                let content: AnyView
                if opaque {
                    // macOS accessibility preferences are read-only environment
                    // values. Exercise the production material renderer with an
                    // explicit policy input; never change the runner's settings.
                    // This is a rendering-policy fixture, not a system-setting test.
                    content = AnyView(StageGroupHistoryPicture(departure: departure, images: images, displayFrame: display)
                        .frame(width: size.width - 16, height: size.height - 16)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(8)
                        .background {
                            SurfaceGlassRendering(radius: 12, settings: .init(), role: .space,
                                dark: dark, increasedContrast: false, reduceTransparency: true)
                        })
                } else {
                    content = AnyView(SpacePreviewCard(size: size, selected: true) {
                        StageGroupHistoryPicture(departure: departure, images: images, displayFrame: display)
                    })
                }
                let (panel, hosting) = try await mounted(content.background(Color(white: 0.5)), size: size, dark: dark)
                defer { panel.close() }
                let rep = try bitmap(hosting, name: "space-backing-" + (dark ? "dark" : "light") + (opaque ? "-opaque-policy" : "-glass"))
                let empty = try color(rep, at: CGPoint(x: 178, y: 71), logicalSize: size)
                #expect(abs(empty.redComponent - empty.greenComponent) < 0.025)
                #expect(abs(empty.redComponent - empty.blueComponent) < 0.025)
                if opaque {
                    let expected = dark ? 36.0 / 255 : 1.0
                    #expect(abs(Double(empty.redComponent) - expected) < 0.035)
                }
                contentSamples.append(try color(rep, at: CGPoint(x: 64, y: 71), logicalSize: size))
            }
            // Changing glass is forbidden from dimming or recoloring actual window pixels.
            #expect(abs(contentSamples[0].redComponent - contentSamples[1].redComponent) < 0.025)
            #expect(abs(contentSamples[0].greenComponent - contentSamples[1].greenComponent) < 0.025)
            #expect(abs(contentSamples[0].blueComponent - contentSamples[1].blueComponent) < 0.025)
        }
    }

    @Test func nativeSpaceCardsUseStableGeometryAcrossPressureAndOrientation() async throws {
        let tools = [BuiltinCatalog.voice, BuiltinCatalog.screenshots, BuiltinCatalog.lyrics, BuiltinCatalog.desktop]
        let scenarios: [(String, Double, Double, SurfaceEdge, Double, PanelContent)] = [
            ("vertical", 240, 958, .right, 16.0 / 9, .full),
            ("horizontal", 1888, 192, .bottom, 16.0 / 9, .full),
            ("portrait-spaces", 1048, 192, .bottom, 9.0 / 16, .spacesOnly)
        ]
        for (name, width, height, edge, ratio, content) in scenarios {
            var firstSize: SurfaceRect?
            for count in [3, 5, 8] {
                let layout = LayoutComposer.compose(width: width, height: height, pinnedCount: 0, expanded: false,
                    content: content, trayRows: 2, lyricsHeight: 192, toolOrder: tools, edge: edge,
                    spaceCount: count, displayAspectRatio: ratio)
                if let firstSize { #expect(layout.spaceCardSize == firstSize) }
                else { firstSize = layout.spaceCardSize }
                #expect(layout.isHorizontal == edge.isHorizontal)
                let cardSize = CGSize(width: layout.spaceCardSize.width, height: layout.spaceCardSize.height)
                #expect(abs((cardSize.width - 16) / (cardSize.height - 16) - ratio) < 0.0001)
                if name == "vertical" {
                    #expect(cardSize == CGSize(width: 240, height: 142))
                    if count >= 5 {
                        #expect(layout.collapsedTools.isEmpty)
                        #expect(layout.voice.height >= 80 && layout.screenshots.height >= 76)
                        #expect(layout.frame(for: BuiltinCatalog.lyrics)?.height == 160)
                    }
                }
                let display = SurfaceRect(width: 1080 * ratio, height: 1080)
                let (departure, images) = try picture(display: display)
                let viewport = CGSize(width: layout.windowArea.width, height: layout.windowArea.height)
                let scene = ScrollView(edge.isHorizontal ? .horizontal : .vertical) {
                    let stack = edge.isHorizontal ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
                    stack {
                        ForEach(0..<count, id: \.self) { index in
                            SpacePreviewCard(size: cardSize, selected: index == 0) {
                                StageGroupHistoryPicture(departure: departure, images: images, displayFrame: display)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Fixture Space \(index + 1)")
                            .accessibilityIdentifier("v2-space-\(index)")
                        }
                    }
                }.scrollIndicators(.never)
                let (panel, hosting) = try await mounted(scene, size: viewport, publishAccessibility: true)
                defer { panel.close() }
                _ = try bitmap(hosting, name: name + "-" + String(count) + "-spaces")
                let nodes = try await accessibility(in: panel, requiring: ["v2-space-0"])
                let first = try #require(nodes.first { $0.accessibilityIdentifier() == "v2-space-0" })
                let frame = first.accessibilityFrame()
                #expect(abs(frame.width - cardSize.width) <= 1 && abs(frame.height - cardSize.height) <= 1)
                let scroll = try #require(nativeViews(in: hosting).compactMap { $0 as? NSScrollView }.first)
                #expect(scroll.verticalScroller?.isHidden != false)
                #expect(scroll.horizontalScroller?.isHidden != false)
                let clip = scroll.contentView
                let visibleFrame = panel.convertToScreen(clip.convert(clip.bounds, to: nil))
                // A legacy scrollbar can preserve the card's AX size while
                // clipping its cross-axis edges. Compare with the actual native
                // viewport, leaving along-axis clipping available for scrolling.
                for card in nodes where card.accessibilityIdentifier()?.hasPrefix("v2-space-") == true {
                    let bounds = card.accessibilityFrame()
                    if edge.isHorizontal {
                        #expect(bounds.minY >= visibleFrame.minY - 1 && bounds.maxY <= visibleFrame.maxY + 1)
                    } else {
                        #expect(bounds.minX >= visibleFrame.minX - 1 && bounds.maxX <= visibleFrame.maxX + 1)
                    }
                }
            }
        }
    }
}

/// SwiftUI can expose public Objective-C accessibility selectors without formal
/// protocol conformance. Match the packaged Host's verified inspection/BOOL
/// bridge; use a correctly typed CGRect return for the public frame selector.
@MainActor private struct V2AccessibilityNode {
    let object: AnyObject

    func accessibilityIdentifier() -> String? {
        (object as? any NSAccessibilityProtocol)?.accessibilityIdentifier()
            ?? Self.objectValue(object, "accessibilityIdentifier") as? String
            ?? Self.legacyValue(object, "AXIdentifier") as? String
    }

    func accessibilityLabel() -> String? {
        (object as? any NSAccessibilityProtocol)?.accessibilityLabel()
            ?? Self.objectValue(object, "accessibilityLabel") as? String
            ?? Self.legacyValue(object, "AXDescription") as? String
    }

    func accessibilityFrame() -> CGRect {
        if let native = object as? any NSAccessibilityProtocol { return native.accessibilityFrame() }
        guard let object = object as? NSObject else { return .null }
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return .null }
        typealias FrameMethod = @convention(c) (AnyObject, Selector) -> CGRect
        let method = unsafeBitCast(object.method(for: selector), to: FrameMethod.self)
        return method(object, selector)
    }

    var accessibilityEnabled: Bool? {
        (object as? any NSAccessibilityProtocol)?.isAccessibilityEnabled()
            ?? Self.booleanValue(object, "isAccessibilityEnabled")
            ?? Self.legacyValue(object, "AXEnabled") as? Bool
    }

    func accessibilityPerformPress(roles: Set<String> = [NSAccessibility.Role.button.rawValue]) -> Bool {
        let native = object as? any NSAccessibilityProtocol
        let role = native?.accessibilityRole()?.rawValue
            ?? Self.objectValue(object, "accessibilityRole") as? String
            ?? Self.legacyValue(object, "AXRole") as? String
        guard let role, roles.contains(role), accessibilityEnabled == true else { return false }
        return native?.accessibilityPerformPress()
            ?? Self.booleanValue(object, "accessibilityPerformPress") ?? false
    }

    static func objectValue(_ value: AnyObject, _ name: String) -> Any? {
        guard let object = value as? NSObject else { return nil }
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    static func legacyValue(_ value: AnyObject, _ attribute: String) -> Any? {
        guard let object = value as? NSObject else { return nil }
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: attribute)?.takeUnretainedValue()
    }

    private static func booleanValue(_ value: AnyObject, _ name: String) -> Bool? {
        guard let object = value as? NSObject else { return nil }
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        typealias BooleanMethod = @convention(c) (AnyObject, Selector) -> Bool
        let method = unsafeBitCast(object.method(for: selector), to: BooleanMethod.self)
        return method(object, selector)
    }
}

@MainActor private final class V2RenderPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor private final class V2RenderVoiceInput: VoiceInput {
    let changed: (CaptureState, Float, String?) -> Void
    private(set) var pauseCount = 0
    private(set) var retried: UUID?
    init(_ changed: @escaping (CaptureState, Float, String?) -> Void) { self.changed = changed }
    func start(requestPermission: Bool) async throws { changed(.listening, 0, nil) }
    func pause() async { pauseCount += 1; changed(.paused, 0, nil) }
    func retry(_ id: UUID) async throws { retried = id }
    var playbackFailure: String?
    var decoderFailure: String?
    var reportDecodeFailure: (() -> Void)?
    var partialResult: String?
    func playArchive(_ members: [UUID], id: UUID, notice: @escaping (String?) -> Void,
                     ended: @escaping () -> Void) async throws {
        if let playbackFailure {
            throw NSError(domain: "test.playback", code: 1, userInfo: [NSLocalizedDescriptionKey: playbackFailure])
        }
        if let decoderFailure {
            reportDecodeFailure = { notice(decoderFailure); ended() }
        }
        if let partialResult { notice(partialResult); ended(); notice(nil) }
    }
    func stopArchivePlayback() {}
    func revokeCloud() {}
    func configure(_ value: RecognitionConfiguration) async {}
    func shutdown() async {}
}

extension SidebarVisualV2RenderTests {
    @Test(arguments: [false, true])
    func spaceManagementCardTogglesWithoutCreatingAButtonOrDetailPage(dark: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"), catalog: nil,
            hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        var config = HostConfiguration()
        config.modules = [.init(id: BuiltinCatalog.memo, enabled: true)]
        // No presenter is attached, so the switch cannot act on desktop windows.
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        defer { host.stop() }
        let navigation = SettingsNavigation()
        navigation.showModules()
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
            previewExposure: SettingsPreviewExposure(), navigation: navigation, domains: modules, placementChanged: {})
        let (panel, view) = try await mounted(settings, size: .init(width: dark ? 920 : 740, height: 800),
                                              dark: dark, publishAccessibility: true)
        defer { panel.close() }
        let id = BuiltinCatalog.spaceManagement
        let toggleID = "module-enabled-" + id
        for enabled in [true, false] {
            let nodes = try await accessibility(in: panel, requiring: [toggleID])
            let toggle = try #require(nodes.first { $0.accessibilityIdentifier() == toggleID })
            let rect = toggle.accessibilityFrame()
            #expect(panel.frame.contains(rect) && !rect.isEmpty)
            #expect(!nodes.contains { $0.accessibilityIdentifier() == "module-open-" + id })
            #expect(!nodes.contains { $0.accessibilityIdentifier() == "module-order-" + id })
            _ = try bitmap(view, name: "space-management-" + (dark ? "dark-" : "light-") + (enabled ? "off" : "on"))
            try #require(toggle.accessibilityPerformPress(roles: ["AXButton", "AXCheckBox", "AXSwitch"]))
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while !host.hasSavedModuleState(id, enabled: enabled), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(host.hasSavedModuleState(id, enabled: enabled))
            #expect(modules.boundary?.spaceManagementEnabled == enabled)
            #expect(DualSurfacePolicy.buttons(host.registry.preferences).map(\.id) == [BuiltinCatalog.memo])
            try await Task.sleep(for: .milliseconds(80))
            view.layoutSubtreeIfNeeded()
        }
    }
}
#endif
