import AppKit
@preconcurrency import ScreenCaptureKit
import SwiftUI
import Testing
import NearpaneCore
#if canImport(NearpaneLyricsModule) && DEBUG
import LyricPlayback
import LyricCore
#endif
#if canImport(NearpaneTray)
@testable import NearpaneTray
import RiftletCore
import CryptoKit
#endif
@testable import NearpaneUI

/// Off-screen by default. A local opt-in renders only two owned test windows.
/// Never activate the app or use a real notebook or music session.
@MainActor @Suite(.serialized)
struct NativeWorkbenchTests {
    private func mounted<V: View>(_ content: V, size: CGSize, dark: Bool = false, animate: Bool = false) async throws -> (NSPanel, NSHostingView<AnyView>) {
        _ = NSApplication.shared
        let screens = NSScreen.screens.map(\.frame)
        let desktop = screens.reduce(CGRect.null) { $0.union($1) }
        let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000)
            : CGPoint(x: desktop.maxX + 2_048, y: desktop.maxY + 2_048)
        let panel = NSPanel(contentRect: CGRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        let view = NSHostingView(rootView: AnyView(content
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, dark ? .dark : .light)
            .transaction { if !animate { $0.disablesAnimations = true } }
            .environment(\.accessibilityEnabled, false)))
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        panel.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        #expect(!panel.isVisible && !panel.isKeyWindow && !panel.isMainWindow)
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


    @Test func dateHeadingsAreLocalAndKeepOldYears() {
        let marker = NotebookTextEditor.DateMarker(offset: 6, title: "2026-12-22")
        #expect(marker.displayTitle(year: 2026) == "12 月 22 日  周二")
        #expect(marker.displayTitle(year: 2027) == "2026 年 12 月 22 日  周二")
        #expect(NotebookTextEditor.DateMarker(offset: 0, title: "2026-02-30").displayTitle(year: 2026) == "2026-02-30")
        #expect(marker.title == "2026-12-22" && marker.offset == 6)
    }

    @Test func aVisitIsOneStepEvenAfterSwitchingCategoriesAndReopening() {
        let nav = SettingsNavigation()
        let id = UUID()
        nav.showNotebookRecord(id)
        nav.select(.settings)
        nav.page = .permissions
        nav.showDisplays(on: "fixture")
        nav.select(.settings)
        #expect(nav.workspacePage == .memoArchive && nav.returnLabel == "记事本")
        nav.exitSettings(availablePages: [.memoArchive, .tasksArchive, .general])
        #expect(nav.selectedNotebookRecordID == id && nav.page == .memoArchive)
        nav.select(.modules)
        nav.select(.settings)
        nav.page = .general
        nav.exitSettings(availablePages: [.modules, .general])
        #expect(nav.page == .modules && !nav.canGoBack)
        nav.page = .screenshotArchive
        nav.select(.settings)
        nav.exitSettings(availablePages: [.memoArchive, .general])
        #expect(nav.page == .memoArchive)
        nav.select(.settings)
        nav.showNotebookLibrary("tasks")
        nav.select(.settings)
        nav.exitSettings(availablePages: [.tasksArchive])
        #expect(nav.page == .tasksArchive && nav.notebookFilter == "unfinished")
    }

    @Test func glyphsDecodeAtBothScalesAndStates() throws {
        for kind in WorkbenchGlyph.Kind.allCases {
            for size: CGFloat in [16, 21, 24] {
                for selected in [true, false] {
                    let image = try #require(WorkbenchGlyph.template(kind, size: size, selected: selected))
                    #expect(image.isTemplate && image.isValid && image.size.width > 0)
                }
            }
        }
    }

    #if canImport(NearpaneLyricsModule) && DEBUG
    @Test func lyricsIndexCountsOccurrencesAndRestoresManualPosition() {
        let hits = LyricHit.matches([("1", "风吹过风铃"), ("2", "微风")], query: "风")
        #expect(hits.map(\.id) == ["1", "1", "2"] && hits[1].range.location == 3)
        let reader = LyricReadingPosition()
        reader.switchSong("a")
        reader.top = "6"
        reader.following = false
        reader.update(query: "风")
        reader.top = "1"
        reader.update(query: "")
        #expect(reader.top == "6" && !reader.following)
        reader.update(query: "风")
        reader.switchSong("b")
        #expect(reader.query == "风" && reader.index == 0 && reader.top == nil)
    }
    private func loadTrack(_ modules: EmbeddedModules) throws {
        let recording = LyricDomain.RecordingIdentity(fingerprint: "native-reader", platformIDs: [], isrc: nil,
            title: "岸边的信", artists: ["远岸乐队"], album: nil, durationMS: 100_000, versionTags: [])
        let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: UUID(), generation: 1, recording: recording)
        let rights = LyricDomain.RightsEvidence(apiAccess: .localFile, apiEvidenceURL: nil,
            contentRights: .documentedPermission, contentEvidenceURL: nil,
            reviewedAt: Date(timeIntervalSince1970: 0), evidenceRevision: "authored-fixture",
            territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: nil)
        let lines = ["海风穿过空荡的站台", "船帆一点一点变白", "坐在码头尽头等你", "等潮水慢慢落下来",
                     "我们把回声装进口袋", "带去很远的山脉", "直到风吹过那扇窗", "才想起沿途的海"]
        let cues = lines.enumerated().map { index, text in
            LyricDomain.Cue(id: String(index), text: text, sourceStartMS: Int64(index * 12_000), sourceEndMS: Int64((index + 1) * 12_000), tokens: [], linkedCueID: nil, agentID: nil)
        }
        let lyrics = try #require(modules.lyrics)
        let document = LyricDomain.Document(id: UUID(), schemaVersion: 1, contentHash: "native-reader", recording: recording,
            source: .init(providerID: "local-test", providerRecordID: nil, sourceURL: nil,
                fetchedAt: Date(timeIntervalSince1970: 0), revisionOrETag: nil, contributorCredit: nil, rights: rights),
            originalFormat: .lrc, timingLevel: .line,
            sourceTiming: .init(sourceAdvanceMS: nil, interpretation: .absent, rawOffset: nil),
            lanes: [.init(id: "lead", kind: .lead, languageBCP47: nil, cues: cues)], instrumental: false)
        let artwork = try ProcessInfo.processInfo.environment["NEARPANE_REFERENCE_MEDIA"].map {
            try Data(contentsOf: URL(fileURLWithPath: $0).appendingPathComponent("7.png"))
        }
        let anchor = LyricDomain.PlaybackAnchor(selection: selection, positionMS: 39_000, observedAt: PlaybackClock.now(),
            playbackRate: 1, state: .playing, quality: .verifiedSourceAnchor, expectedErrorMS: 50)
        let snapshot = PlaybackSnapshot(player: .appleMusic, selection: selection, anchor: anchor,
            state: .playing, artwork: artwork)
        try #require(lyrics.installVerificationSnapshot(snapshot, document: document))
    }
    #endif

    #if canImport(NearpaneTray)
    private func makeArchive(_ root: URL) async throws {
        let dir = root.appendingPathComponent("Riftlet")
        let media = dir.appendingPathComponent("media")
        let library = try ExistingLibrary.open(dir, createIfMissing: true)
        defer { library.lock.close() }
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let samples = ProcessInfo.processInfo.environment["NEARPANE_REFERENCE_MEDIA"].map { URL(fileURLWithPath: $0) }
        for index in 1...7 {
            let id = UUID()
            let name = id.uuidString.lowercased() + ".png"
            let canvas = try #require(CGContext(data: nil, width: 480, height: 280, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let hue = CGFloat((index * 17) % 100) / 100
            canvas.setFillColor(NSColor(calibratedHue: hue, saturation: 0.15, brightness: 0.98, alpha: 1).cgColor)
            canvas.fill(CGRect(x: 0, y: 0, width: 480, height: 280))
            for k in 1...4 {
                canvas.setFillColor(NSColor(calibratedHue: hue, saturation: 0.11 * CGFloat(k),
                                             brightness: 1 - 0.09 * CGFloat(k), alpha: 1).cgColor)
                canvas.fillEllipse(in: CGRect(x: -130 + ((index + k) % 4) * 80, y: 95 - k * 60, width: 480, height: 270))
            }
            let bitmap = NSBitmapImageRep(cgImage: try #require(canvas.makeImage()))
            let bytes: Data
            if let samples {
                bytes = try Data(contentsOf: samples.appendingPathComponent("\(index - 1).png"))
            } else { bytes = try #require(bitmap.representation(using: .png, properties: [:])) }
            try bytes.write(to: media.appendingPathComponent(name))
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            _ = try await library.store.importAsset(.init(id: id, sourceKey: "native-\(index)", fileName: name,
                sha256: digest, byteCount: Int64(bytes.count), pixelWidth: samples == nil ? 480 : 640, pixelHeight: samples == nil ? 280 : 400, mediaType: "image/png",
                capturedAt: Date().addingTimeInterval(index == 7 ? -86400 : Double(-index * 450)), origin: .synthetic))
        }
    }
    #endif

    private func composite(_ window: NSPanel, to file: URL, change: (() -> Void)? = nil) async throws {
        let screen = try #require(NSScreen.screens.first)
        let rect = NSRect(origin: CGPoint(x: screen.visibleFrame.maxX - window.frame.width - 16,
                                          y: screen.visibleFrame.minY + 16), size: window.frame.size)
        let backing = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        backing.isReleasedWhenClosed = false
        defer { window.orderOut(nil); backing.close() }
        let wall = LinearGradient(stops: [
            .init(color: Color(red: 0.46, green: 0.61, blue: 0.81), location: 0.29),
            .init(color: Color(red: 0.97, green: 0.89, blue: 0.9), location: 0.30),
            .init(color: Color(red: 0.97, green: 0.89, blue: 0.9), location: 0.74),
            .init(color: Color(red: 0.32, green: 0.35, blue: 0.58), location: 0.75)
        ], startPoint: UnitPoint(x: 0.36, y: 0), endPoint: UnitPoint(x: 0.55, y: 1))
        let name = file.deletingPathExtension().lastPathComponent
        if name.hasSuffix("-paper") || name.hasSuffix("-editor") {
            backing.backgroundColor = name.hasSuffix("-paper") ? .white : NSColor(white: 0.12, alpha: 1)
        } else {
            backing.contentView = NSHostingView(rootView: wall)
        }
        for panel in [backing, window] {
            panel.setFrame(rect, display: true)
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.orderFrontRegardless()
        }
        try await Task.sleep(for: .milliseconds(260))
        let content = try await SCShareableContent.currentProcess
        let display = try #require(content.displays.first { $0.displayID == CGMainDisplayID() })
        let owned = content.windows.filter { [backing.windowNumber, window.windowNumber].contains(Int($0.windowID)) }
        try #require(owned.count == 2)
        let filter = SCContentFilter(display: display, including: owned)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.width = Int(rect.width * 2)
        config.height = Int(rect.height * 2)
        config.sourceRect = owned[0].frame.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        var frames: [(URL, CGImage)] = []
        let start = ProcessInfo.processInfo.systemUptime
        for index in 0..<(change == nil ? 1 : 11) {
            if index == 1 { change?() }
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let ms = Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
            let target = index == 0 ? file : file.deletingLastPathComponent()
                .appendingPathComponent("switch-\(index)-\(ms).png")
            frames.append((target, image))
            if index == 9 { try await Task.sleep(for: .milliseconds(130)) }
        }
        for (target, image) in frames {
            let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try data.write(to: target, options: .withoutOverwriting)
        }
    }

    @Test func retainedWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("workbench-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        #if canImport(NearpaneTray)
        try await makeArchive(root)
        #endif
        let modules = EmbeddedModules(support: root.appendingPathComponent("Nearpane"), testSession: root, candidate: true)
        var configuration = HostConfiguration()
        let ids = [BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.tasks, BuiltinCatalog.lyrics]
        configuration.modules = ids.map { ModulePreference(id: $0, enabled: true) }
        let host = HostSession(store: MemoryConfigurationStore(configuration),
            provider: UnavailableDesktopProvider(), includeSampleModules: false,
            coreFactories: modules.factories, publicRelease: true)
        await host.start()
        #if canImport(NearpaneTray)
        await modules.tray.connect()
        #endif
        #if canImport(NearpaneLyricsModule) && DEBUG
        try loadTrack(modules)
        #endif
        let notebook = modules.notebook
        _ = notebook.updateContinuousText("周末去海边\n\n把清晨的第一班渡轮留给自己。沿着海岸慢慢走，等雾散开。\n\n带上相机，还有那本没读完的书。")
        for title in ["整理旅行照片", "确认渡轮的出发时间", "把借来的书还到图书馆"] {
            _ = notebook.appendTaskBlock(body: title)
        }
        let nav = SettingsNavigation()
        let inventory = SettingsScreenInventory()
        inventory.update([.init(id: "example", frame: .init(width: 1512, height: 982),
                                visibleFrame: .init(width: 1512, height: 950))])
        let settings = SettingsView(host: host, inventory: inventory,
            previewExposure: SettingsPreviewExposure(), navigation: nav, domains: modules,
            applicationServices: AnyView(BundledDomainVersions()), dataStorage: AnyView(EmptyView()),
            placementChanged: {})
        let (panel, view) = try await mounted(settings.environment(\.controlActiveState, .active), size: CGSize(width: 940, height: 660))
        defer { panel.close() }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(220))
            view.layoutSubtreeIfNeeded()
            _ = try bitmap(view, name: "work-" + name)
            #expect(!panel.isVisible && !panel.isKeyWindow)
        }
        #expect(nav.page == .memoArchive)
        try await capture("note")
        func document(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.string.contains("周末去海边") { return text }
            return view.subviews.lazy.compactMap { document($0) }.first
        }
        let editor = try #require(document(view))
        try #require(panel.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 3, length: 2))
        nav.select(.settings)
        try await capture("settings")
        #expect(!editor.acceptsFirstResponder)
        _ = panel.makeFirstResponder(editor)
        #expect(panel.firstResponder !== editor)
        nav.page = .dimensions
        try await capture("look")
        modules.permissions.start(presentAutomaticGuidance: false) { [] }
        defer { modules.permissions.stop() }
        for (page, key) in [(SettingsPage.displays, "sidebar"), (.lyrics, "musicprefs"), (.permissions, "privacy")] {
            nav.page = page
            if page == .permissions {
                for _ in 0..<30 where modules.permissions.requirements.isEmpty {
                    try await Task.sleep(for: .milliseconds(50))
                }
            }
            try await capture(key)
        }
        func stablePermissionRows() -> [ProductPermissionRequirement] {
            modules.permissions.requirements.filter { $0.id == .accessibility || $0.id == .screenCapture }
        }
        let permissionRows = stablePermissionRows()
        #expect(permissionRows.contains { $0.id == .accessibility })
        nav.showGettingStarted()
        try await capture("start")
        #expect(nav.page == .permissions && nav.showsGettingStarted)
        #expect(stablePermissionRows() == permissionRows)
        nav.dismissGettingStarted()
        try await Task.sleep(for: .milliseconds(120))
        view.layoutSubtreeIfNeeded()
        #expect(nav.page == .permissions && !nav.showsGettingStarted)
        #expect(stablePermissionRows() == permissionRows)
        nav.exitSettings(availablePages: settings.availablePages)
        try await capture("returned")
        #expect(document(view) === editor)
        #expect(editor.acceptsFirstResponder && panel.firstResponder === editor)
        #expect(editor.selectedRange() == NSRange(location: 3, length: 2))
        nav.page = .tasksArchive
        try await capture("tasks")
        #expect(nav.page == .tasksArchive)
        nav.select(.modules)
        try await capture("modules")
        nav.page = .screenshotArchive
        try await capture("shots")
        #if canImport(NearpaneTray)
        let archive = nav.screenshotArchive
        let recent = try #require(modules.tray.visibleIDs.first)
        archive.selectedID = recent
        try await capture("detail")
        archive.selectedID = nil
        archive.selecting = true
        archive.selection.ids = [recent]
        try await capture("selection")
        nav.select(.settings)
        nav.page = .tray
        try await capture("camera")
        nav.exitSettings(availablePages: settings.availablePages)
        #expect(nav.page == .screenshotArchive && archive.selection.ids == [recent])
        archive.selection.ids = []
        archive.selecting = false
        #endif
        #if canImport(NearpaneTray)
        nav.screenshotArchive.listMode = true
        try await capture("list")
        #endif
        #if canImport(NearpaneLyricsModule) && DEBUG
        try loadTrack(modules)
        #endif
        nav.page = .lyricReader
        try await capture("lyrics")
        #if canImport(NearpaneLyricsModule) && DEBUG
        nav.lyricReading.update(query: "风")
        try await capture("find")
        #endif
        let prefs = [BuiltinCatalog.memo, BuiltinCatalog.screenshots, BuiltinCatalog.tasks].map {
            ModulePreference(id: $0, enabled: true)
        }
        func sample(_ name: String, _ id: String, _ content: AnyView,
                    fourth: Bool = false, column: Bool = false) async throws {
            // The live vertical pair must use the same full-key height for both panels.
            let height = column ? WorkbenchButtonGrid.railHeight(fourth ? 4 : 3) : DisplaySettings().preferredNotebookHeight
            let selected = DualSurfaceSelection()
            if id != BuiltinCatalog.lyrics { selected.selectManually(id, favoriteIDs: Set(ids)) }
            let board: AnyView
            #if canImport(NearpaneTray)
            if name == "taking" {
                let grid = WorkbenchButtonGrid(count: 3, horizontal: false, thickness: 240, captureIndex: 1)
                board = AnyView(TrayCaptureModeBoard(module: modules.tray, grid: grid)
                    .controls(selected: .region)
                    .frame(width: 240, height: grid.height)
                    .background { SurfaceGlass(radius: 24, settings: DisplaySettings().glass, role: .controls) })
            } else {
                board = AnyView(regularBoard())
            }
            #else
            board = AnyView(regularBoard())
            #endif
            func regularBoard() -> some View {
                DomainButtonBoard(host: host, selection: selected, preferences: prefs, edge: .right,
                    thickness: column ? WorkbenchViewport.columnWidth : 240, settings: .init(), modules: modules,
                    captureSessionActive: false, showsDotShortcut: fourth, keyAlignment: column ? .center : .top)
                    .frame(width: column ? WorkbenchViewport.columnWidth : 240,
                           height: column ? height : DualSurfacePolicy.buttonBoardExtent(itemCount: fourth ? 4 : 3, horizontal: false, showsOverflow: false, thickness: 240))
            }
            let panel = content.frame(width: 240, height: height).surfaceCard(width: 240, settings: .init(), moduleID: id)
            let directory = ProcessInfo.processInfo.environment["NEARPANE_LIVE_WORKBENCH_DIR"]
            let layout = Group {
                if column { HStack(spacing: 8) { panel; board } }
                else { VStack(spacing: 8) { board; panel } }
            }.padding(14).background(directory == nil ? Color(nsColor: .windowBackgroundColor) : Color.clear)
            let (window, surface) = try await mounted(layout, size: CGSize(
                width: column ? 276 + WorkbenchViewport.columnWidth : 268, height: column ? height + 28 : 104 + height))
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(200))
            if let directory {
                let file = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
                try await composite(window, to: file)
                // A placeholder is neutral. Every generated image has a coloured
                // centre, even when the crop changes with the display scale.
                if (name == "tray" || name == "taking"),
                   ProcessInfo.processInfo.environment["NEARPANE_REFERENCE_MEDIA"] == nil {
                    let frame = try #require(NSBitmapImageRep(data: Data(contentsOf: file)))
                    for x in [76, 192] {
                        for y in [127, 196] {
                            let sample = try #require(frame.colorAt(x: x * 2, y: y * 2)?.usingColorSpace(.sRGB))
                            #expect(sample.saturationComponent > 0.08, "Missing image at \(x), \(y) on \(name)")
                        }
                    }
                }
            } else {
                _ = try bitmap(surface, name: "work-" + name)
            }
        }
        try await sample("buttons", BuiltinCatalog.tasks, AnyView(TaskBoardCard(notebook: notebook)))
        try await sample("four", BuiltinCatalog.tasks, AnyView(TaskBoardCard(notebook: notebook)), fourth: true)
        try await sample("pad", BuiltinCatalog.memo, AnyView(QuickNotesCard(notebook: notebook)))
        try await sample("vertical", BuiltinCatalog.memo, AnyView(QuickNotesCard(notebook: notebook)), column: true)
        try await sample("verticalFour", BuiltinCatalog.tasks, AnyView(TaskBoardCard(notebook: notebook)), fourth: true, column: true)
        #if canImport(NearpaneTray)
        try await sample("taking", BuiltinCatalog.screenshots,
            AnyView(TraySurface(modules.tray, left: false, settings: .init(), imagesOnly: true)))
        try await sample("tray", BuiltinCatalog.screenshots,
            AnyView(TraySurface(modules.tray, left: false, settings: .init(), imagesOnly: true)))
        #endif
        #if canImport(NearpaneLyricsModule) && DEBUG
        try loadTrack(modules)
        let music = try #require(modules.lyrics)
        try await sample("musicboard", BuiltinCatalog.lyrics,
            AnyView(HostLyricsCard(lyrics: music)))
        if ProcessInfo.processInfo.environment["NEARPANE_LIVE_WORKBENCH_DIR"] != nil {
            try #require(music.showVerificationControls())
            try await sample("music-controls", BuiltinCatalog.lyrics,
                AnyView(HostLyricsCard(lyrics: music)))
        }
        #endif
        nav.page = .modules
        let (darkPanel, darkView) = try await mounted(settings, size: CGSize(width: 940, height: 660), dark: true)
        defer { darkPanel.close() }
        _ = try bitmap(darkView, name: "work-darkmodules")
        nav.page = .tasksArchive
        let (smallPanel, small) = try await mounted(settings, size: CGSize(width: 740, height: 520), dark: true)
        defer { smallPanel.close() }
        _ = try bitmap(small, name: "work-compact")

        if let directory = ProcessInfo.processInfo.environment["NEARPANE_LIVE_WORKBENCH_DIR"] {
            // All content is disposable. The failed anchor never starts Chromium.
            try await sample("dot-error", DualSurfacePolicy.dot, AnyView(FailedDotAnchor()), fourth: true)
            _ = notebook.updateContinuousText("")
            try await sample("blank", BuiltinCatalog.memo, AnyView(QuickNotesCard(notebook: notebook)), fourth: true)
            for suffix in ["-paper", "-editor"] {
                try await sample("blank" + suffix, BuiltinCatalog.memo, AnyView(QuickNotesCard(notebook: notebook)), fourth: true)
                #if canImport(NearpaneTray)
                try await sample("tray" + suffix, BuiltinCatalog.screenshots,
                    AnyView(TraySurface(modules.tray, left: false, settings: .init(), imagesOnly: true)), fourth: true)
                #endif
            }
            #if canImport(NearpaneTray)
            // Mount the whole controls view. Calling controls(selected:) directly
            // reads the default environment before SwiftUI installs its overrides.
            let scope = root.appendingPathComponent("mode-preview")
            try await makeArchive(scope)
            var source: TrayOwner?
            let camera = TrayModule { notify, report in
                let owner = try await TrayOwner.existing(root: scope.appendingPathComponent("Riftlet"),
                    testSession: scope, localOnly: true, notify: notify, report: report)
                source = owner
                return owner
            }
            try camera.start()
            defer { if camera.active { camera.stop() } }
            await camera.connect()
            let capture = try #require(source)
            capture.captureSessionChanged(.region, true)
            try #require(camera.captureSelection == .region)
            for dark in [false, true] {
                var appearance = PaneAppearance()
                appearance.highContrast = true
                appearance.opaque = true
                appearance.mode = dark ? .dark : .light
                let grid = WorkbenchButtonGrid(count: 4, horizontal: false, thickness: 240, captureIndex: 1)
                let modes = TrayCaptureModeBoard(module: camera, grid: grid)
                    .frame(width: grid.width, height: grid.height)
                    .background { SurfaceGlass(role: .controls) }
                    .paneAppearance(appearance)
                    .padding(14)
                let (test, _) = try await mounted(modes, size: CGSize(width: 268, height: 96), dark: dark)
                defer { test.close() }
                let file = URL(fileURLWithPath: directory).appendingPathComponent(dark ? "strong-dark.png" : "strong-light.png")
                try await composite(test, to: file)
            }
            capture.captureSessionChanged(nil, false)
            camera.stop()
            await camera.finishStopping()
            #endif
            _ = notebook.updateContinuousText("整理笔记\n\n核对图表和参考文献。")
            #if canImport(NearpaneTray)
            let image = try #require(modules.tray.visibleIDs.first)
            let session = try #require(modules.tray.archiveSession)
            modules.tray.reportDragPreparationIssue("无法读取原图，请重试。", assetID: image, session: session)
            try #require(modules.tray.boardFeedback != nil)
            try await sample("tray-error", BuiltinCatalog.screenshots,
                AnyView(TraySurface(modules.tray, left: false, settings: .init(), imagesOnly: true)))
            modules.tray.reportDragPreparationIssue(nil, assetID: image, session: session)
            #endif
            let selection = modules.domainSelection
            selection.selectManually(BuiltinCatalog.memo, favoriteIDs: Set(ids))
            let surface = EdgeSurfaceView(host: host, modules: modules)
                .frame(width: 240, height: 220).padding(14)
            let (test, _) = try await mounted(surface, size: CGSize(width: 268, height: 248), animate: true)
            defer { test.close() }
            let folder = URL(fileURLWithPath: directory)
            try await composite(test, to: folder.appendingPathComponent("switch.png")) {
                selection.selectManually(BuiltinCatalog.tasks, favoriteIDs: Set(ids))
            }
            #expect(selection.activeModuleID == BuiltinCatalog.tasks)

            // Exercise the actual SwiftUI buttons, including a reversal before
            // the first transition ends. Only the test panel receives events.
            test.orderFrontRegardless()
            defer { test.orderOut(nil) }
            try await Task.sleep(for: .milliseconds(90))
            let initial = test.frame
            func anchors(in view: NSView) -> [CGPoint] {
                if view is BoardKeyTarget.Marker, !view.visibleRect.isEmpty {
                    return [view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)]
                }
                return view.subviews.flatMap { anchors(in: $0) }
            }
            func tap(_ point: CGPoint) throws {
                test.ignoresMouseEvents = false
                defer { test.ignoresMouseEvents = true }
                let time = ProcessInfo.processInfo.systemUptime
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let down = type == .leftMouseDown
                    let event = try #require(NSEvent.mouseEvent(with: type, location: point,
                        modifierFlags: [], timestamp: time + (down ? 0 : 0.02), windowNumber: test.windowNumber,
                        context: nil, eventNumber: down ? 1 : 2, clickCount: 1, pressure: down ? 1 : 0))
                    test.sendEvent(event)
                }
            }
            let liveContent = try #require(test.contentView)
            let centers = anchors(in: liveContent).sorted { $0.x < $1.x }
            try #require(centers.count == 3)
            for (index, id) in [(0, BuiltinCatalog.memo), (2, BuiltinCatalog.tasks),
                                (0, BuiltinCatalog.memo), (2, BuiltinCatalog.tasks)] {
                try tap(centers[index])
                try await Task.sleep(for: .milliseconds(70))
                #expect(selection.activeModuleID == id)
                #expect(test.frame == initial)
                #expect(anchors(in: liveContent).sorted { $0.x < $1.x } == centers)
            }
            try await Task.sleep(for: .milliseconds(220))
            #expect(selection.activeModuleID == BuiltinCatalog.tasks)
        }
        host.stop()
        await modules.finishStopping(restoreWindows: false)
    }

    private struct FailedDotAnchor: NSViewRepresentable {
        func makeNSView(context: Context) -> DotBoardAnchorView {
            let view = DotBoardAnchorView(frame: .zero)
            view.failed()
            return view
        }
        func updateNSView(_ view: DotBoardAnchorView, context: Context) {}
    }
}
