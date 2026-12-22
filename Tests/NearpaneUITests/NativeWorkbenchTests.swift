import AppKit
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

/// Off-screen fixtures. No system capture, activation, real notebook or music session.
@MainActor @Suite(.serialized)
struct NativeWorkbenchTests {
    private func mounted<V: View>(_ content: V, size: CGSize, dark: Bool = false) async throws -> (NSPanel, NSHostingView<AnyView>) {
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
            .transaction { $0.disablesAnimations = true }
            .environment(\.accessibilityEnabled, true)))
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
            title: "回声", artists: ["Nearpane"], album: nil, durationMS: 100_000, versionTags: [])
        let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: UUID(), generation: 1, recording: recording)
        let rights = LyricDomain.RightsEvidence(apiAccess: .localFile, apiEvidenceURL: nil,
            contentRights: .documentedPermission, contentEvidenceURL: nil,
            reviewedAt: Date(timeIntervalSince1970: 0), evidenceRevision: "authored-fixture",
            territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: nil)
        let lines = ["海风穿过空荡的站台", "船帆一点一点变白", "坐在码头尽头等你", "等潮水慢慢落下来",
                     "我们把回声装进口袋", "带去很远的山脉", "直到风吹过那扇窗", "才想起沿途的海"]
        let cues = lines.enumerated().map { index, text in
            LyricDomain.Cue(id: String(index), text: text, sourceStartMS: nil, sourceEndMS: nil, tokens: [], linkedCueID: nil, agentID: nil)
        }
        let lyrics = try #require(modules.lyrics)
        let document = LyricDomain.Document(id: UUID(), schemaVersion: 1, contentHash: "native-reader", recording: recording,
            source: .init(providerID: "local-test", providerRecordID: nil, sourceURL: nil,
                fetchedAt: Date(timeIntervalSince1970: 0), revisionOrETag: nil, contributorCredit: nil, rights: rights),
            originalFormat: .lrc, timingLevel: .none,
            sourceTiming: .init(sourceAdvanceMS: nil, interpretation: .absent, rawOffset: nil),
            lanes: [.init(id: "lead", kind: .lead, languageBCP47: nil, cues: cues)], instrumental: false)
        try #require(lyrics.installVerificationSnapshot(.init(player: .appleMusic, selection: selection, anchor: nil,
                                                              state: .playing), document: document))
    }
    #endif

    #if canImport(NearpaneTray)
    private func makeArchive(_ root: URL) async throws {
        let dir = root.appendingPathComponent("Riftlet")
        let media = dir.appendingPathComponent("media")
        let library = try ExistingLibrary.open(dir, createIfMissing: true)
        defer { library.lock.close() }
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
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
            let bytes = try #require(bitmap.representation(using: .png, properties: [:]))
            try bytes.write(to: media.appendingPathComponent(name))
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            _ = try await library.store.importAsset(.init(id: id, sourceKey: "native-\(index)", fileName: name,
                sha256: digest, byteCount: Int64(bytes.count), pixelWidth: 480, pixelHeight: 280, mediaType: "image/png",
                capturedAt: Date().addingTimeInterval(index < 3 ? -86400 : Double(-index * 450)), origin: .synthetic))
        }
    }
    #endif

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
        let settings = SettingsView(host: host, inventory: SettingsScreenInventory(),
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
        editor.setSelectedRange(NSRange(location: 3, length: 2))
        nav.select(.settings)
        try await capture("settings")
        nav.page = .dimensions
        try await capture("look")
        nav.exitSettings(availablePages: settings.availablePages)
        try await capture("returned")
        #expect(document(view) === editor)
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
        nav.page = .lyricReader
        try await capture("lyrics")
        #if canImport(NearpaneLyricsModule) && DEBUG
        nav.lyricReading.update(query: "风")
        try await capture("find")
        #endif
        let prefs = [BuiltinCatalog.screenshots, BuiltinCatalog.memo, BuiltinCatalog.tasks].map {
            ModulePreference(id: $0, enabled: true)
        }
        let selection = DualSurfaceSelection()
        selection.presentAutomatically(BuiltinCatalog.tasks, favoriteIDs: Set(ids))
        let boards = VStack(spacing: 8) {
            DomainButtonBoard(host: host, selection: selection, preferences: prefs,
                edge: .right, thickness: 240, settings: .init(), modules: modules,
                captureSessionActive: false).frame(width: 240, height: 66)
            TaskBoardCard(notebook: notebook)
                .frame(width: 240, height: 235).surfaceCard(width: 240, settings: .init(), moduleID: BuiltinCatalog.tasks)
        }.padding(14).background(Color(nsColor: .windowBackgroundColor))
        let (boardPanel, board) = try await mounted(boards, size: CGSize(width: 268, height: 341))
        defer { boardPanel.close() }
        _ = try bitmap(board, name: "work-buttons")
        nav.page = .tasksArchive
        let (smallPanel, small) = try await mounted(settings, size: CGSize(width: 740, height: 520), dark: true)
        defer { smallPanel.close() }
        _ = try bitmap(small, name: "work-compact")
        host.stop()
        await modules.finishStopping(restoreWindows: false)
    }
}
