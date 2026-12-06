#if canImport(NearpaneVoice)
import AppKit
import SwiftUI
import Testing
import NearpaneCore
@testable import NearpaneUI
@testable import NearpaneVoice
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

    @Test(arguments: [SurfaceEdge.left, .right, .top, .bottom])
    func ordinaryMinimizationKeepsTheActualWindowAndNotebook(edge: SurfaceEdge) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("visible-rail-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        var config = HostConfiguration()
        config.edge = edge
        config.modules = BuiltinCatalog.manifests.map { .init(id: $0.id, enabled: $0.id == BuiltinCatalog.memo) }
        var prefs = DisplaySettings()
        prefs.fullscreenTools.enabled = false
        config.displays["rail"] = prefs
        let host = modules.makeHost(store: MemoryConfigurationStore(config))
        await host.start()
        let notebook = modules.notebook
        #expect(notebook.updateContinuousText("最小化期间保留的正文"))
        let controller = EdgeWindowController(host: host, modules: modules)
        let panels = DisplayPanels(host: host, primary: controller, domains: modules, present: { _ in })
        defer { panels.stop(); controller.close(); host.stop() }
        let desktop = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
        let area = SurfaceRect(x: desktop.isNull ? 10_000 : desktop.maxX + 2_048,
            y: desktop.isNull ? 10_000 : desktop.maxY + 2_048, width: 1440, height: 900)
        let screen = ScreenGeometry(id: "rail", frame: area, visibleFrame: area)
        host.presentationChanged = { controller.place(on: screen, primary: screen.id, content: .toolsOnly) }
        controller.place(on: screen, primary: screen.id, content: .toolsOnly)
        let panel = try #require(controller.window as? NSPanel)
        let mountedContent = try #require(panel.contentView).subviews
        panel.orderFront(nil)
        let originalSize = panel.frame.size
        panels.toggleSidebarMinimization()
        panel.contentView?.layoutSubtreeIfNeeded()
        #expect(panel.isVisible && controller.window === panel)
        #expect(panel.frame.width == 44 && panel.frame.height == 44)
        switch edge {
        case .left: #expect(abs(Double(panel.frame.minX) - (area.x + 6)) < 0.000001)
        case .right: #expect(abs(Double(panel.frame.maxX) - (area.x + area.width - 6)) < 0.000001)
        case .top: #expect(abs(Double(panel.frame.maxY) - (area.y + area.height - 6)) < 0.000001)
        case .bottom: #expect(abs(Double(panel.frame.minY) - (area.y + 6)) < 0.000001)
        }
        #expect(!host.configuration.surfaceHidden && host.sidebarMinimized)
        #expect(host.configuration.displays[screen.id]?.fullscreenTools.enabled == false)
        #expect(mountedContent.allSatisfy { $0.superview === panel.contentView })
        #expect(modules.notebook === notebook && notebook.continuousText == "最小化期间保留的正文")
        let content = try #require(panel.contentView)
        let rail = try #require(nativeViews(in: content).compactMap { $0 as? NSHostingView<FoldedSurfaceButton> }.first)
        #expect(!rail.isHidden && rail.window === panel && rail.bounds.size == CGSize(width: 44, height: 44))
        // Inspect the original production root with this suite's existing local
        // assistive-technology environment. The real controller keeps the OS
        // environment; restoring it below uses its own native mouse route.
        let (semanticPanel, _) = try await mounted(rail.rootView, size: rail.bounds.size, publishAccessibility: true)
        defer { semanticPanel.close() }
        let identifier = "nearpane-open-panel-" + BuiltinCatalog.memo
        let nodes = try await accessibility(in: semanticPanel, requiring: [identifier])
        let restore = try #require(nodes.first { $0.accessibilityIdentifier() == identifier })
        #expect(restore.accessibilityFrame().size == CGSize(width: 32, height: 32))
        semanticPanel.close()
        let point = rail.convert(CGPoint(x: rail.bounds.midX, y: rail.bounds.midY), to: nil)
        try #require(content.hitTest(content.convert(point, from: nil)) != nil)
        let eventNumber = 731
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: eventNumber, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        }
        // Use the application's real event route, including its currentEvent.
        // Calling NSWindow.sendEvent directly leaves the down outside that
        // route while AppKit/SwiftUI tracking reads the application event queue.
        // Both events remain local to this original panel; tracking can consume
        // the queued up, otherwise the application dispatches that same up below.
        let down = try mouse(.leftMouseDown)
        let up = try mouse(.leftMouseUp)
        NSApp.postEvent(up, atStart: true)
        NSApp.postEvent(down, atStart: true)
        let queuedDown = try #require(NSApp.nextEvent(matching: .leftMouseDown,
            until: .distantPast, inMode: .default, dequeue: true))
        try #require(queuedDown.windowNumber == panel.windowNumber && queuedDown.eventNumber == eventNumber)
        NSApp.sendEvent(queuedDown)
        if let pending = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: false),
           pending.windowNumber == panel.windowNumber, pending.eventNumber == eventNumber,
           let delivered = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
            NSApp.sendEvent(delivered)
        }
        await Task.yield()
        #expect(!host.sidebarMinimized && panel.isVisible && controller.window === panel)
        #expect(panel.frame.size == originalSize)
        #expect(mountedContent.allSatisfy { $0.superview === panel.contentView })
        #expect(modules.notebook === notebook && notebook.continuousText == "最小化期间保留的正文")
        panels.toggleSidebarMinimization()
        #expect(host.sidebarMinimized && panel.frame.width == 44 && panel.isVisible)
    }

    @Test func nativeTaskCompletionDoesNotStartPersistentEditingSession() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("task-toggle-usage-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let modules = EmbeddedModules(support: root, testSession: root)
        let notebook = modules.notebook
        let task = try #require(notebook.appendTaskBlock(body: "处理待办"))
        let identifier = "task-board-toggle-" + task.uuidString
        let (panel, _) = try await mounted(TaskBoardCard(notebook: notebook),
            size: CGSize(width: 240, height: 88), publishAccessibility: true)
        defer { panel.close() }
        let nodes = try await accessibility(in: panel, requiring: [identifier])
        let toggle = try #require(nodes.first { $0.accessibilityIdentifier() == identifier })
        notebook.markBoardInUse()
        #expect(toggle.accessibilityPerformPress())
        #expect(notebook.record(task)?.isCompleted == true)
        #expect(!notebook.isUsingTasksBoard && notebook.isUsingBoard)
        #expect(!modules.sidebarUsage.activeTools.contains(BuiltinCatalog.tasks))
        #expect(SidebarNotebook(directory: root).record(task)?.isCompleted == true)
    }

    @Test(arguments: ["tiled", "overlapping", "fillsContent", "unplacedMember"])
    func liveGroupMemberAXHitsPrecedeTheGroupBackground(layout: String) async throws {
        let displayID = UUID().uuidString, space = UUID()
        let screen = SurfaceRect(width: 1024, height: 768)
        let display = DisplayObservation(id: displayID, frame: screen, rotationDegrees: 0, backingScale: 1, usable: screen)
        let frames: [SurfaceRect]
        switch layout {
        case "overlapping":
            frames = [.init(x: 0, y: 31, width: 778, height: 678), .init(x: 194.5, y: 200.5, width: 389, height: 339)]
        case "fillsContent", "unplacedMember":
            frames = [.init(x: 0, y: 31, width: 384, height: 576), .init(x: 384, y: 31, width: 384, height: 576)] +
                (layout == "unplacedMember" ? [.init(x: 100, y: 100, width: 320, height: 180)] : [])
        default:
            // The actual e292 full-run failure: these two fitted member centers
            // were inside their pixels, but AX returned stage-group-select.
            frames = [.init(x: 0, y: 31, width: 389, height: 678), .init(x: 389, y: 31, width: 389, height: 678)]
        }
        func observedWindows(unplaced: Bool) -> [WindowObservation] {
            frames.enumerated().map { index, frame in
                WindowObservation(id: "member-\(index)", displayID: displayID, bounds: frame,
                    membership: .known(recordIDs: ["4"]), confidence: .unknown,
                    metadata: .init(number: UInt32(52 + index), pid: 610 + Int32(index), launchMicroseconds: 100,
                        element: nil, globalFrame: frame, frontToBack: frames.count - index - 1, minimized: false, fullScreen: false,
                        isOnscreen: true, onActiveDesktop: true, overviewSpaceID: "4", hasCatalogGeometry: !(unplaced && index == 2),
                        overviewOrdinaryRole: true))
            }
        }
        let enrolledWindows = observedWindows(unplaced: false)
        let feed = CurrentDesktopWindows(read: { request in
            let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
            return .observed(request, from: now, to: now, build: "fixture", topology: "fixture", consistent: true,
                separateSpaces: true, displays: [display],
                scopes: [.init(id: "scope", displayID: displayID, records: [.init(id: "4", isCurrent: true, ordinaryUUID: space)])],
                windows: enrolledWindows, evidence: .init(population: .workWindows, accessibility: .partial, spaces: .observed,
                    rows: [], windowLimitReached: false, beganUptime: uptime, endedUptime: uptime,
                    stageManagerEnabled: false, catalogComplete: true))
        }, sessionAvailable: { true }, fingerprint: { 0 })
        feed.observe(true)
        defer { feed.observe(false) }
        let snapshot = try #require(await feed.readNow())
        let source = NativeSidebarDestination(session: snapshot.sessionID, topology: snapshot.topologyFingerprint,
                                             display: displayID, space: "4", uuid: space)
        let choices = StageGroupMemberChoice.rows(enrolledWindows, source: source, lifetime: feed.lifetime(of:), name: { _ in "窗口" })
        try #require(choices.count == frames.count)
        try feed.join(choices[0].member, choices[1].member, in: snapshot)
        if layout == "unplacedMember" { try feed.join(choices[2].member, choices[0].member, in: snapshot) }
        let scope = StageGroupScope(display: try #require(UUID(uuidString: displayID)), nativeSpace: space)
        let group = try #require(feed.groups.groups(in: scope).first { $0.members.count == choices.count })
        let groupID = "stage-group-select:" + group.id.uuidString
        let memberIDs = choices.prefix(2).map { "native-space-window:\(displayID):4:\($0.member.key.pid):\($0.member.key.number)" }
        let windows = layout == "unplacedMember" ? observedWindows(unplaced: true) : enrolledWindows
        #expect(StageGroupMemberChoice.rows(windows, source: source, lifetime: feed.lifetime(of:), name: { _ in "窗口" }).count == choices.count)
        #expect(windows.filter { SpacePreviewGeometry.frame(of: $0, on: display) == nil }.count == (layout == "unplacedMember" ? 1 : 0))
        var selected = [UInt32](), groupSelections = 0, placements = 0
        let card = NativeWindowGroupCard(destination: source, display: display, feed: feed, badges: [:], gallery: nil,
            permitted: false, workArea: screen, select: { member, _ in selected.append(member.key.number) },
            selectGroup: { groupSelections += 1 }, id: group.id, name: nil, windows: windows, snapshot: snapshot,
            place: { _ in placements += 1 }, remove: { _ in }, rename: {}, dissolve: {}, previewSize: CGSize(width: 240, height: 184))
        let (panel, hosting) = try await mounted(card, size: CGSize(width: 240, height: 184), publishAccessibility: true)
        defer { panel.close() }
        let nodes = try await accessibility(in: panel, requiring: Set(memberIDs + [groupID]))
        let menuControls = nativeViews(in: hosting).compactMap { $0 as? NSControl }.filter { control in
            let role = control.accessibilityRole()
            return control is NSPopUpButton || role == .popUpButton || role == .menuButton
        }
        let nativeMenus = menuControls.map { control in
            let role = control.accessibilityRole()
            return "\(type(of: control)) id=\(control.accessibilityIdentifier() ?? "none") role=\(role?.rawValue ?? "none") frame=\(control.accessibilityFrame()) hidden=\(control.isHiddenOrHasHiddenAncestor) originalWindow=\(control.window === panel)"
        }
        func node(_ identifier: String) throws -> V2AccessibilityNode {
            try #require(nodes.first { $0.accessibilityIdentifier() == identifier },
                "Missing \(identifier); discovered IDs: \(nodes.compactMap { $0.accessibilityIdentifier() }.sorted()); native menus: \(nativeMenus)")
        }
        func hit(_ point: CGPoint) throws -> V2AccessibilityNode {
            var cursor = hosting.accessibilityHitTest(point) as AnyObject?
            for _ in 0..<12 {
                let object = try #require(cursor)
                let node = V2AccessibilityNode(object: object)
                if node.accessibilityIdentifier() != nil { return node }
                cursor = V2AccessibilityNode.objectValue(object, "accessibilityParent") as AnyObject?
            }
            throw CocoaError(.coderInvalidValue)
        }
        for (index, identifier) in memberIDs.enumerated() {
            let frame = try node(identifier).accessibilityFrame()
            if layout == "tiled" {
                #expect(abs(frame.width - 389 * 168.0 / 678) <= 1 && abs(frame.height - 168) <= 1)
            }
            let target = try hit(CGPoint(x: frame.midX, y: frame.midY))
            let expected = layout == "overlapping" ? memberIDs[1] : identifier
            #expect(target.accessibilityIdentifier() == expected)
            #expect(target.accessibilityPerformPress())
            #expect(selected.last == (layout == "overlapping" ? choices[1] : choices[index]).member.key.number)
            #expect(groupSelections == 0)
        }
        // The same group's outer glass remains selectable even when its
        // members fill the whole inner canvas; no zero-size AX fallback exists.
        let background = try hit(CGPoint(x: panel.frame.minX + 4, y: panel.frame.midY))
        #expect(background.accessibilityIdentifier() == groupID)
        #expect(background.accessibilityPerformPress())
        #expect(groupSelections == 1 && selected.count == 2)
        let groupFrame = try node(groupID).accessibilityFrame()
        #expect(abs(groupFrame.width - 240) <= 1 && abs(groupFrame.height - 184) <= 1)
        if layout == "unplacedMember" {
            // SwiftUI need not forward its identifier through a native Menu's
            // AX wrapper. The pointer router preserves the real NSControl, so
            // require that exact visible control to receive the physical point.
            let menu = try #require(menuControls.first { control in
                let frame = control.accessibilityFrame()
                return control.window === panel && !control.isHiddenOrHasHiddenAncestor &&
                    frame.width > 0 && frame.height > 0 && panel.frame.contains(frame)
            }, "Native menus: \(nativeMenus)")
            let menuFrame = menu.accessibilityFrame()
            let menuCenter = CGPoint(x: menuFrame.midX, y: menuFrame.midY)
            let windowPoint = panel.convertPoint(fromScreen: menuCenter)
            let localPoint = hosting.superview?.convert(windowPoint, from: nil) ?? windowPoint
            var receiver = hosting.hitTest(localPoint)
            var originalMenuHit = false
            while let view = receiver {
                if view === menu { originalMenuHit = true; break }
                if view === hosting { break }
                receiver = view.superview
            }
            #expect(originalMenuHit)
            // Use the actual native areas and Menu rendered by the production
            // card, without a menu tracking loop or a synthetic global event.
            let pointer = SidebarPanelPointer()
            let areas = nativeViews(in: hosting).compactMap { $0 as? SidebarCardPointer.CardArea }
            try #require(areas.count == 2)
            for area in areas { pointer.register(area) }
            func route(_ type: NSEvent.EventType, _ screenPoint: CGPoint) throws -> Bool {
                let event = try #require(NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: screenPoint),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
                return pointer.receive(event, in: panel)
            }
            #expect(try !route(.leftMouseDown, menuCenter))
            #expect(try !route(.leftMouseUp, menuCenter))
            #expect(selected.count == 2 && groupSelections == 1)
            let memberFrame = try node(memberIDs[1]).accessibilityFrame()
            let memberCenter = CGPoint(x: memberFrame.midX, y: memberFrame.midY)
            #expect(try route(.leftMouseDown, memberCenter) && route(.leftMouseUp, memberCenter))
            #expect(selected.last == choices[1].member.key.number && selected.count == 3)
            #expect(try route(.leftMouseDown, memberCenter) && route(.leftMouseDragged, menuCenter) && route(.leftMouseUp, menuCenter))
            #expect(selected.count == 3 && placements == 0 && groupSelections == 1)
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
        let cases: [(String, CGSize)] = [
            ("full", CGSize(width: 240, height: 144)),
            ("compressed", CGSize(width: 240, height: 80)),
            ("horizontal", CGSize(width: 192, height: 192)),
            ("horizontal-thin", CGSize(width: 192, height: 160))
        ]
        for dark in [false, true] {
            for (name, size) in cases {
                let view = VoiceSurface(module, pasteboard: board, settings: .init())
                    .frame(width: size.width, height: size.height)
                    .background { SurfaceGlass(radius: 20) }
                    .padding(12)
                let (panel, hosting) = try await mounted(view, size: CGSize(width: size.width + 24, height: size.height + 24),
                    dark: dark, publishAccessibility: true)
                defer { panel.close() }
                // Preserve the rendered result even if a following geometry or
                // accessibility assertion fails. Copy feedback has not run yet.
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
                do {
                    let transcript = try #require(nativeViews(in: hosting).compactMap { $0 as? TranscriptLine.TextView }.first)
                    let container = try #require(transcript.textContainer)
                    let manager = try #require(transcript.layoutManager)
                    manager.ensureLayout(for: container)
                    // The compressed 80pt panel may scroll later lines, but the
                    // first Chinese line must retain its complete native metrics
                    // above the fixed footer, including descenders/leading.
                    let line = manager.lineFragmentUsedRect(forGlyphAt: 0, effectiveRange: nil)
                        .offsetBy(dx: transcript.textContainerOrigin.x, dy: transcript.textContainerOrigin.y)
                    #expect(line.height > 14)
                    #expect(transcript.visibleRect.insetBy(dx: -0.5, dy: -0.5).contains(line))
                    let screenLine = panel.convertToScreen(transcript.convert(line, to: nil))
                    #expect(screenLine.minY >= right.maxY + 1)
                    #expect(panel.frame.insetBy(dx: -1, dy: -1).contains(screenLine))
                }
                #expect(copy.accessibilityPerformPress())
                for _ in 0..<10 where board.string(forType: .string) != text {
                    try await Task.sleep(for: .milliseconds(10))
                }
                #expect(board.string(forType: .string) == text)
                #expect(!nodes.contains { $0.accessibilityIdentifier() == "voice-expand" })
                if dark && name == "horizontal-thin" {
                    let windows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
                    let transcript = try #require(nativeViews(in: hosting).compactMap { $0 as? TranscriptLine.TextView }.first)
                    #expect(transcript.accessibilityPerformPress())
                    let editingNodes = try await accessibility(in: panel, requiring: ["voice-edit-save", "voice-edit-cancel"])
                    #expect(module.isEditingOnBoard && module.sidebarMinimumHeight == 144)
                    let save = try #require(editingNodes.first { $0.accessibilityIdentifier() == "voice-edit-save" })
                    let editor = try #require(nativeViews(in: hosting).compactMap { $0 as? NSTextView }.first { $0.isEditable })
                    #expect(editor.visibleRect.height > 20 && panel.frame.contains(save.accessibilityFrame()))
                    let edited = text + "\n在原位修订。"
                    editor.insertText(edited, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                    #expect(save.accessibilityPerformPress())
                    for _ in 0..<40 where module.isEditingOnBoard || module.transcript != edited {
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    #expect(!module.isEditingOnBoard && module.transcript == edited)
                    let revised = try #require(nativeViews(in: hosting).compactMap { $0 as? TranscriptLine.TextView }.first)
                    #expect(revised.accessibilityPerformPress())
                    let cancellingNodes = try await accessibility(in: panel, requiring: ["voice-edit-cancel"])
                    let cancel = try #require(cancellingNodes.first { $0.accessibilityIdentifier() == "voice-edit-cancel" })
                    let cancellingEditor = try #require(nativeViews(in: hosting).compactMap { $0 as? NSTextView }.first { $0.isEditable })
                    cancellingEditor.insertText("取消这次修改", replacementRange: NSRange(location: 0, length: cancellingEditor.string.utf16.count))
                    #expect(cancel.accessibilityPerformPress())
                    for _ in 0..<40 where module.isEditingOnBoard { try await Task.sleep(for: .milliseconds(50)) }
                    #expect(!module.isEditingOnBoard && module.transcript == edited)
                    #expect(Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)) == windows)
                    #expect(module.capture == .speaking)
                }
                #expect(device?.pauseCount == 0)
            }
        }
        module.stop()
        await module.waitForTransition()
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
                        .clipped()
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
                contentSamples.append(try color(rep, at: CGPoint(x: 120, y: 71), logicalSize: size))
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
                        #expect(layout.frame(for: BuiltinCatalog.lyrics)?.height == 192)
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
                    .overlayScrollbars()
                }.scrollIndicators(.visible)
                let (panel, hosting) = try await mounted(scene, size: viewport, publishAccessibility: true)
                defer { panel.close() }
                _ = try bitmap(hosting, name: name + "-" + String(count) + "-spaces")
                let nodes = try await accessibility(in: panel, requiring: ["v2-space-0"])
                let first = try #require(nodes.first { $0.accessibilityIdentifier() == "v2-space-0" })
                let frame = first.accessibilityFrame()
                #expect(abs(frame.width - cardSize.width) <= 1 && abs(frame.height - cardSize.height) <= 1)
                let scroll = try #require(nativeViews(in: hosting).compactMap { $0 as? NSScrollView }.first)
                #expect(scroll.scrollerStyle == .overlay && scroll.autohidesScrollers)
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

    func accessibilityFrame() -> CGRect {
        if let native = object as? any NSAccessibilityProtocol { return native.accessibilityFrame() }
        guard let object = object as? NSObject else { return .null }
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return .null }
        typealias FrameMethod = @convention(c) (AnyObject, Selector) -> CGRect
        let method = unsafeBitCast(object.method(for: selector), to: FrameMethod.self)
        return method(object, selector)
    }

    func accessibilityPerformPress() -> Bool {
        let native = object as? any NSAccessibilityProtocol
        let role = native?.accessibilityRole()?.rawValue
            ?? Self.objectValue(object, "accessibilityRole") as? String
            ?? Self.legacyValue(object, "AXRole") as? String
        let enabled = native?.isAccessibilityEnabled()
            ?? Self.booleanValue(object, "isAccessibilityEnabled")
            ?? Self.legacyValue(object, "AXEnabled") as? Bool
        guard role == NSAccessibility.Role.button.rawValue, enabled == true else { return false }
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
    init(_ changed: @escaping (CaptureState, Float, String?) -> Void) { self.changed = changed }
    func start(requestPermission: Bool) async throws { changed(.listening, 0, nil) }
    func pause() async { pauseCount += 1; changed(.paused, 0, nil) }
    func retry(_ id: UUID) async throws {}
    func playArchive(_ members: [UUID], id: UUID, ended: @escaping () -> Void) async throws {}
    func stopArchivePlayback() {}
    func revokeCloud() {}
    func configure(_ value: RecognitionConfiguration) async {}
    func shutdown() async {}
}
#endif
