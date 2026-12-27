#if DEBUG && canImport(NearpaneLyricsModule)
import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
import LyricCore
import LyricPlayback
import NearpaneCore

@testable import NearpaneUI
@testable import LyricUI

@MainActor @Suite(.serialized)
struct HostLyricsPresentationTests {
    private func playingSnapshot() -> PlaybackSnapshot {
        let recording = LyricDomain.RecordingIdentity(fingerprint: "presentation-fixture", platformIDs: [], isrc: nil,
            title: "自动呈现测试", artists: [], album: nil, durationMS: 100_000, versionTags: [])
        let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: UUID(), generation: 1, recording: recording)
        return PlaybackSnapshot(player: .appleMusic, selection: selection, anchor: nil, state: .playing)
    }

    @Test func nativePlayerProbeChecksSidebarHeightSeparatelyFromSessionLifetime() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let probe = try SidebarPlaybackProbe(directory: root)
        defer { probe.stop() }
        let playing = playingSnapshot()
        let pause = PlaybackSnapshot(player: playing.player, selection: playing.selection,
                                     anchor: nil, state: .paused)
        #expect(probe.matches(playing, hasTrack: true, offersCard: true))
        #expect(!probe.matches(pause, hasTrack: true, offersCard: true))
        #expect(probe.matches(pause, hasTrack: true, offersCard: false))
        #expect(probe.matches(playing, hasTrack: true, offersCard: true))
        #expect(probe.matches(.empty, hasTrack: false, offersCard: false))
    }

    @Test func layoutRefreshFollowsPlaybackEvenWithoutAMountedCard() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-lyric-presentation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        defer { lyrics.stop() }
        var beginnings = 0
        var releases = 0
        lyrics.heightDidChange = { [weak lyrics] in
            if (lyrics?.height ?? 0) > 0 { beginnings += 1 } else { releases += 1 }
        }
        try lyrics.start()
        #expect(beginnings == 0 && lyrics.height == 0 && !lyrics.hasRenderableTrack)

        let playing = playingSnapshot()
        #expect(lyrics.installVerificationSnapshot(playing))
        #expect(beginnings == 1 && lyrics.height > 0 && lyrics.hasRenderableTrack)
        #expect(!lyrics.module.model.isVisible)

        let surface = UUID()
        lyrics.setMounted(true, surface: surface)
        lyrics.setHostHidden(false)
        lyrics.setMounted(false, surface: surface)
        lyrics.setHostHidden(true)
        await Task.yield()
        #expect(beginnings == 1 && lyrics.height > 0)
        let paused = PlaybackSnapshot(player: playing.player, selection: playing.selection,
            anchor: playing.anchor, state: .paused)
        #expect(lyrics.installVerificationSnapshot(paused))
        lyrics.setMounted(true, surface: surface)
        lyrics.setHostHidden(false)
        await Task.yield()
        #expect(beginnings == 1 && releases == 1 && lyrics.height == 0 && lyrics.hasRenderableTrack)
        #expect(!lyrics.module.model.isVisible)

        #expect(lyrics.installVerificationSnapshot(.empty))
        #expect(beginnings == 1 && lyrics.height == 0 && !lyrics.hasRenderableTrack)
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(beginnings == 2 && lyrics.height > 0)
        lyrics.stop()
        #expect(lyrics.installVerificationSnapshot(playing))
        lyrics.setMounted(false, surface: surface)
        await Task.yield()
        #expect(beginnings == 2 && releases == 2 && lyrics.height == 0 && !lyrics.hasRenderableTrack)
    }

    @Test func interruptedSeekCannotResumeWithTheNextAutomaticCard() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        defer { lyrics.stop() }
        try lyrics.start()
        let playing = playingSnapshot()
        #expect(lyrics.installVerificationSnapshot(playing))
        let surface = UUID()
        lyrics.setHostHidden(false)
        lyrics.setMounted(true, surface: surface)
        let model = lyrics.module.model
        #expect(model.isVisible)
        #expect(lyrics.showVerificationControls())
        model.panelInteractionActive = true
        model.seekPreviewMS = 59_000
        let paused = PlaybackSnapshot(player: playing.player, selection: playing.selection,
                                      anchor: playing.anchor, state: .paused)
        // No view teardown between the two snapshots. Playback itself must
        // cancel the drag before a second render can see the old preview.
        #expect(lyrics.installVerificationSnapshot(paused))
        #expect(!model.isVisible && model.seekPreviewMS == nil)
        #expect(!model.panelInteractionActive && !model.controlsVisible)
        #expect(lyrics.installVerificationSnapshot(playing))
        #expect(model.isVisible && model.seekPreviewMS == nil)
        model.seekPreviewMS = 77_000
        lyrics.setHostHidden(true)
        lyrics.setHostHidden(false)
        #expect(model.isVisible && model.seekPreviewMS == nil)
        #expect(model.snapshot.selection == playing.selection && !model.ownsSession)
    }

    @Test func hostWiresTheFirstArrivalBeforeViewsAndRespectsLaterManualSelection() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-lyric-startup-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let modules = EmbeddedModules(support: directory.appendingPathComponent("Nearpane"), testSession: directory)
        let lyrics = try #require(modules.lyrics)
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: [BuiltinCatalog.memo, BuiltinCatalog.lyrics].contains($0.id),
                  pinned: $0.id == BuiltinCatalog.memo)
        }
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        defer { host.stop() }
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(modules.domainSelection.activeModuleID == nil && lyrics.height == 0)
        await host.start()
        func source(_ selection: DualSurfaceSelection, _ display: SurfaceDisplay? = nil) -> WorkbenchComposition {
            WorkbenchComposition(host: host, modules: modules, display: display, selection: selection)
        }
        let selection = modules.domainSelection
        #expect(selection.activeModuleID == nil && !selection.overflowExpanded && !selection.manuallySelected)
        #expect(source(selection).preferences.map(\.id) == [BuiltinCatalog.memo])
        #expect(source(selection).activeID == BuiltinCatalog.lyrics)
        #expect(!lyrics.module.model.isVisible)

        selection.toggle(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        #expect(source(selection).activeID == BuiltinCatalog.memo)
        #expect(lyrics.installVerificationSnapshot(.empty))
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(source(selection).activeID == BuiltinCatalog.memo)
        #expect(selection.manuallySelected && !selection.overflowExpanded)
        selection.toggle(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        #expect(source(selection).activeID == BuiltinCatalog.lyrics)
        #expect(selection.activeModuleID == nil)

        // The fullscreen rail has an independent selection. A deliberate
        // desktop minimization must not be undone by a playback refresh.
        selection.setMinimized(true)
        #expect(source(selection).activeID == nil)
        let rail = SurfaceDisplay()
        rail.isFullscreenPresentation = true
        rail.content = .toolsOnly
        rail.domainSelection.setMinimized(true)
        #expect(source(rail.domainSelection, rail).activeID == BuiltinCatalog.lyrics)
        rail.domainSelection.toggle(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        #expect(source(rail.domainSelection, rail).activeID == BuiltinCatalog.memo)
        rail.domainSelection.closeDomain()
        #expect(source(rail.domainSelection, rail).activeID == BuiltinCatalog.lyrics)
        // Fullscreen uses a column even when no one requested minimization.
        // An explicit minimize, by contrast, must survive playback changes.
        try #require(await host.setSurfaceMinimized(true))
        #expect(source(rail.domainSelection, rail).activeID == nil)
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(source(rail.domainSelection, rail).activeID == nil)
        rail.domainSelection.toggle(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        #expect(source(rail.domainSelection, rail).activeID == BuiltinCatalog.memo)
        rail.domainSelection.closeDomain()
        #expect(source(rail.domainSelection, rail).activeID == nil)
        try #require(await host.setSurfaceMinimized(false))
        #expect(source(rail.domainSelection, rail).activeID == BuiltinCatalog.lyrics)
        selection.setMinimized(false)
        #expect(modules.installLyricsVerificationState("paused"))
        #expect(source(selection).activeID == nil && source(rail.domainSelection, rail).activeID == nil)
        #expect(modules.installLyricsVerificationState("playing"))
        #expect(source(selection).activeID == BuiltinCatalog.lyrics)
        selection.selectManually(BuiltinCatalog.memo, favoriteIDs: [BuiltinCatalog.memo])
        #expect(await host.handle(.setEnabled(BuiltinCatalog.lyrics, false)) == .accepted)
        #expect(lyrics.installVerificationSnapshot(playingSnapshot()))
        #expect(lyrics.height == 0 && modules.domainSelection.activeModuleID == BuiltinCatalog.memo)
        host.stop()
        await modules.finishStopping()
    }

    @Test func musicCanOwnTheEntireSurfaceWithoutAHiddenSelectorOrAGap() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-ambient-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let modules = EmbeddedModules(support: directory.appendingPathComponent("Nearpane"), testSession: directory)
        var configuration = HostConfiguration()
        configuration.modules = BuiltinCatalog.productManifests.map {
            .init(id: $0.id, enabled: $0.id == BuiltinCatalog.lyrics)
        }
        let host = modules.makeHost(store: MemoryConfigurationStore(configuration))
        await host.start()
        defer { host.stop() }
        let bounds = SurfaceRect(width: 1920, height: 1080)
        let screen = ScreenGeometry(id: "music-only", frame: bounds, visibleFrame: bounds)
        for state in ["playing", "paused", "noLyrics", "exited"] {
            try #require(modules.installLyricsVerificationState(state))
            let source = WorkbenchComposition(host: host, modules: modules, display: nil, selection: modules.domainSelection)
            #expect(source.preferences.isEmpty)
            let placement = WorkbenchPlacement(screen: screen, settings: .init(), edge: .right, source: source,
                                               obstacles: [], wasCompact: false, floating: false)
            if state == "playing" || state == "noLyrics" {
                let layout = try #require(placement?.layout)
                #expect(layout.activeModuleID == BuiltinCatalog.lyrics && layout.buttonBoard == nil)
                #expect(layout.height == WorkbenchVisualPolicy.panelHeight)
                #expect(layout.content.frame(for: BuiltinCatalog.lyrics) == SurfaceRect(
                    width: WorkbenchVisualPolicy.panelWidth, height: WorkbenchVisualPolicy.panelHeight))
                #expect(layout.content.frame(for: BuiltinCatalog.lyrics)?.y == 0)
            } else {
                #expect(placement == nil)
            }
        }
        host.stop()
        await modules.finishStopping()
    }

    /// Mount the production Host card at the actual unified board size, not
    /// the old 192pt natural reading canvas. The synthetic player has no lease:
    /// checking native regions does not send any media command or use audio.
    @Test(arguments: [false, true])
    func defaultMusicBoardContainsEveryRevealedControlAndReadingCue(largeText: Bool) async throws {
        _ = NSApplication.shared
        for hasLyrics in [true, false] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let suite = "nearpane-lyrics-default-board-" + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer {
                defaults.removePersistentDomain(forName: suite)
                try? FileManager.default.removeItem(at: directory)
            }
            var settings = LyricSettings()
            settings.largeText = largeText
            settings.onlineLyrics = false
            settings.save(to: defaults)
            let lyrics = HostLyrics(directory: directory, verificationOnly: true, defaults: defaults)
            try lyrics.start()
            let playing = playingSnapshot()
            let selection = try #require(playing.selection)
            let anchor = LyricDomain.PlaybackAnchor(selection: selection, positionMS: 20_000,
                observedAt: PlaybackClock.now(), playbackRate: 1, state: .playing,
                quality: .verifiedSourceAnchor, expectedErrorMS: 0)
            let snapshot = PlaybackSnapshot(player: .appleMusic, selection: selection, anchor: anchor,
                state: .playing, capabilities: .init(canPlay: true, canPause: true, canNext: true,
                    canPrevious: true, canSeek: true))
            #expect(lyrics.installVerificationSnapshot(snapshot,
                document: hasLyrics ? readingDocument(selection.recording) : nil))
            let model = lyrics.module.model
            defer { model.songMenuIsOpen = false; lyrics.stop() }
            #expect(model.panelContent == (hasLyrics ? .lyrics : .compact))
            #expect(!model.ownsSession && model.playbackPositionMS != nil)
            model.songMenuIsOpen = true
            #expect(lyrics.showVerificationControls())
            lyrics.setHostHidden(false)

            let size = CGSize(width: 240, height: 144)
            let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: 20_000, y: 20_000), size: size),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            defer { panel.orderOut(nil); panel.close() }
            let view = NSHostingView(rootView: HostLyricsCard(lyrics: lyrics)
                .frame(width: size.width, height: size.height)
                .background(Color.white)
                .environment(\.colorScheme, .light)
                .transaction { $0.disablesAnimations = true })
            view.sizingOptions = []
            view.frame = CGRect(origin: .zero, size: size)
            panel.contentView = view
            var identifiers = Set(["lyric-artwork", "lyric-track-title", "lyric-track-summary",
                "lyric-transport-backward.end.fill", "lyric-transport-pause.fill", "lyric-transport-forward.end.fill",
                "lyric-transport-row", "lyric-progress-row", "lyric-progress-track",
                "lyric-progress-elapsed", "lyric-progress-duration"])
            if hasLyrics { identifiers.insert("lyric-current-viewport") }
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            var markers: [String: [LyricAuxiliaryLayoutMarkerView]] = [:]
            repeat {
                await Task.yield()
                view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
                markers = Dictionary(grouping: lyricLayoutMarkers(in: view), by: \.layoutID)
                if model.controlsVisible && identifiers.allSatisfy({ markers[$0]?.count == 1 }) { break }
                try await Task.sleep(for: .milliseconds(10))
            } while ContinuousClock.now < deadline
            #expect(view.bounds.size == size)
            #expect(model.controlsVisible)
            var frames: [String: CGRect] = [:]
            let board = view.bounds.insetBy(dx: -0.5, dy: -0.5)
            for identifier in identifiers {
                let values = try #require(markers[identifier], "Native control region missing: \(identifier)")
                try #require(values.count == 1, "Duplicate native control: \(identifier)")
                let marker = try #require(values.first)
                let frame = view.convert(marker.bounds, from: marker)
                frames[identifier] = frame
                #expect(frame.width > 0 && frame.height > 0 && board.contains(frame),
                        "Control \(identifier) is clipped by \(view.bounds): \(frame)")
                // A region can fit the window coordinates and still be cut
                // off by the Host's intermediate native scroll clip.
                var parent = marker.superview
                while let ancestor = parent, ancestor !== view {
                    if let clip = ancestor as? NSClipView {
                        let visible = view.convert(clip.bounds, from: clip).insetBy(dx: -0.5, dy: -0.5)
                        #expect(visible.contains(frame), "Control \(identifier) is outside visible scroll clip: \(visible)")
                    }
                    parent = ancestor.superview
                }
            }
            let summary = try #require(frames["lyric-track-summary"])
            let transport = try #require(frames["lyric-transport-row"])
            let progress = try #require(frames["lyric-progress-row"])
            #expect(!summary.intersects(transport) && !transport.intersects(progress))
            for symbol in ["backward.end.fill", "pause.fill", "forward.end.fill"] {
                let button = try #require(frames["lyric-transport-" + symbol])
                #expect(button.width >= 29.5 && button.height >= 29.5,
                        "The default board must not gain space by reducing a transport target.")
            }
            let track = try #require(frames["lyric-progress-track"])
            let elapsed = try #require(frames["lyric-progress-elapsed"])
            let duration = try #require(frames["lyric-progress-duration"])
            #expect(track.width >= 80 && track.height >= 12)
            #expect(!track.intersects(elapsed) && !track.intersects(duration))
            if hasLyrics {
                let cue = try #require(frames["lyric-current-viewport"])
                #expect(cue.height >= (largeText ? 29 : 25))
                #expect(!summary.intersects(cue) && !transport.intersects(cue) && !progress.intersects(cue))
            }
            #expect(!model.ownsSession && model.snapshot.selection == selection && !panel.isVisible)

            // The same native geometry can be reviewed as a small isolated PNG.
            if let path = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V24_SAMPLE_DIR"] {
                let destination = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                let name = "lyrics-host-default-hover-" + (hasLyrics ? "cue-" : "compact-") +
                    (largeText ? "large" : "normal") + ".png"
                try png.write(to: destination.appendingPathComponent(name))
            }
        }
    }

    private func lyricLayoutMarkers(in view: NSView) -> [LyricAuxiliaryLayoutMarkerView] {
        let own = (view as? LyricAuxiliaryLayoutMarkerView).map { [$0] } ?? []
        return own + view.subviews.flatMap { lyricLayoutMarkers(in: $0) }
    }

    @Test func aNativeLyricActionReportsContentUseWithoutTreatingModelRefreshAsInput() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-lyric-use-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        try lyrics.start()
        let playing = playingSnapshot()
        let recording = try #require(playing.selection?.recording)
        #expect(lyrics.installVerificationSnapshot(playing, document: readingDocument(recording)))
        let model = lyrics.module.model
        defer { model.returnToCurrent(); model.songMenuIsOpen = false; lyrics.stop() }
        // Synthetic reading state keeps the existing controls available. This
        // is neither a real menu opening nor an acquired player session.
        model.browse(by: 1)
        model.songMenuIsOpen = true
        model.setControlsVisible(true)
        lyrics.setHostHidden(false)
        var uses = 0
        let screen = try #require(NSScreen.main ?? NSScreen.screens.first,
            "The native lyric action requires a real display.")
        let panel = NSPanel(contentRect: NSRect(x: screen.visibleFrame.midX - 120,
            y: screen.visibleFrame.midY - 96, width: 240, height: 192),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let view = NSHostingView(rootView: HostLyricsCard(lyrics: lyrics, onContentUse: { uses += 1 })
            .frame(width: 240, height: 192).environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        view.sizingOptions = []
        view.frame = NSRect(x: 0, y: 0, width: 240, height: 192)
        panel.contentView = view
        panel.orderFront(nil)
        defer { panel.orderOut(nil); panel.close() }
        let presentedScreen = try #require(panel.screen,
            "The native lyric fixture must belong to a display.")
        try #require(panel.isVisible && presentedScreen.visibleFrame.contains(panel.frame),
            "The native lyric fixture must be visible inside its display.")
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var action: NSObject?
        repeat {
            view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
            action = findAction("lyric-return-to-current", labels: ["回到当前句", "Return to current line"], in: panel)
            if action != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now < deadline
        if action == nil {
            _ = findAction("lyric-return-to-current", labels: ["回到当前句", "Return to current line"],
                in: panel, reportAccessibility: true)
        }
        let button = try #require(action,
            "Return-to-current button must be exposed: browsed=\(String(describing: model.browsedCueIndex)), controls=\(model.controlsVisible), visible=\(model.isVisible), content=\(model.panelContent), track=\(lyrics.hasRenderableTrack).")
        try #require(model.browsedCueIndex == 1 && model.controlsVisible)
        #expect(uses == 0 && !model.ownsSession,
            "Mounting and programmatic control-state changes are not content actions.")
        // Exactly one native semantic action. Its own reading-state change is
        // the delivery witness; no actual playback command is claimed.
        let receipt = performPress(button)
        let actionDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while model.browsedCueIndex != nil, ContinuousClock.now < actionDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(model.browsedCueIndex == nil, "The real return-to-current action must execute.")
        #expect(uses == 1)
        #expect(!model.ownsSession && model.snapshot.selection == playing.selection && model.snapshot.state == playing.state)
        print("LYRIC_CONTENT_USE_AX receipt=\(receipt) uses=\(uses) ownsPlayerSession=\(model.ownsSession)")
    }

    @Test func composingInLyricSearchDoesNotResetTheMatchOrConsumeReturn() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        try lyrics.start()
        defer { lyrics.stop() }
        let playing = playingSnapshot()
        let recording = try #require(playing.selection?.recording)
        try #require(lyrics.installVerificationSnapshot(playing, document: readingDocument(recording)))
        let position = LyricReadingPosition()
        position.update(query: "原生")
        let root = WorkbenchLyricsReader(lyrics: lyrics, model: lyrics.module.model, position: position)
        let panel = NSPanel(contentRect: NSRect(x: 30000, y: 30000, width: 740, height: 520),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        defer { panel.orderOut(nil); panel.close() }
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root.frame(width: 740, height: 520)
            .environment(\.accessibilityEnabled, true))
        panel.contentView = host
        panel.orderFront(nil)
        func search(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == "搜索歌词" { return field }
            for child in view.subviews { if let field = search(child) { return field } }
            return nil
        }
        for _ in 0..<80 where position.song == nil || search(host) == nil {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        let field = try #require(search(host))
        try #require(panel.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        position.index = 1
        editor.setMarkedText("cao", selectedRange: .init(location: 3, length: 0),
                             replacementRange: .init(location: 2, length: 0))
        field.delegate?.controlTextDidChange?(.init(name: NSControl.textDidChangeNotification, object: field))
        await Task.yield()
        host.layoutSubtreeIfNeeded()
        #expect(field.delegate?.control?(field, textView: editor,
            doCommandBy: #selector(NSResponder.insertNewline(_:))) == false)
        #expect(position.query == "原生" && position.index == 1 && editor.hasMarkedText())
        editor.insertText("操作", replacementRange: editor.markedRange())
        for _ in 0..<80 where position.query != "原生操作" { try await Task.sleep(for: .milliseconds(10)) }
        try #require(position.query == "原生操作" && position.index == 0)
        host.layoutSubtreeIfNeeded()
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        for _ in 0..<80 where position.index == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(position.index == 1 && field.currentEditor() === editor)

        editor.setMarkedText("ge", selectedRange: .init(location: 2, length: 0),
                             replacementRange: .init(location: 4, length: 0))
        try #require(editor.hasMarkedText())
        position.update(query: "")
        editor.unmarkText()
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(position.query.isEmpty && position.index == 0)
        for _ in 0..<50 where !editor.string.isEmpty {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(position.query.isEmpty && editor.string.isEmpty)
        editor.insertText("歌", replacementRange: editor.selectedRange())
        #expect(position.query == "歌" && editor.string == "歌")
        editor.insertText("曲", replacementRange: editor.selectedRange())
        #expect(position.query == "歌曲" && editor.string == "歌曲")
    }

    @Test func wrappedLyricScrollHoldsTheCueAndExistingReturnResetsTheSameViewport() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        try lyrics.start()
        defer { lyrics.stop() }
        let selection = try #require(playingSnapshot().selection)
        let model = lyrics.module.model
        let document = timedReadingDocument(selection.recording, longFirstCue: true)
        func paused(at milliseconds: Int64) -> PlaybackSnapshot {
            let anchor = LyricDomain.PlaybackAnchor(selection: selection, positionMS: milliseconds,
                observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
                quality: .verifiedSourceAnchor, expectedErrorMS: 0)
            return .init(player: .appleMusic, selection: selection, anchor: anchor, state: .paused)
        }
        try #require(lyrics.installVerificationSnapshot(paused(at: 0), document: document))
        let panel = NSPanel(contentRect: NSRect(x: 30000, y: 30000, width: 240, height: 144),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let host = NSHostingView(rootView: LyricPanelView(model: model, inheritsHostAppearance: true)
            .frame(width: 240, height: 144).transaction { $0.disablesAnimations = true })
        panel.contentView = host
        panel.orderFront(nil)
        func glyph(_ view: NSView) -> LyricGlyphView? {
            if let view = view as? LyricGlyphView { return view }
            return view.subviews.lazy.compactMap(glyph).first
        }
        for _ in 0..<100 where glyph(host) == nil {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        let view = try #require(glyph(host))
        view.layout()
        #expect(view.verificationFontSize == (model.settings.largeText ? 22 : 20))
        let scroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
            wheelCount: 1, wheel1: -60, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        view.scrollWheel(with: scroll)
        #expect(view.verificationManuallyScrolled && view.verificationScrollOffset > 0)
        #expect(model.browsedCueIndex == 0)
        model.returnToCurrent()
        for _ in 0..<80 where view.verificationManuallyScrolled {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.browsedCueIndex == nil && model.currentCue?.id == "0")
        #expect(!view.verificationManuallyScrolled && view.verificationScrollOffset == 0)

        // The next native gesture is independent; the same long line remains
        // available while playback moves to a different authored cue.
        try await Task.sleep(for: .milliseconds(200))
        let nextScroll = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
            wheelCount: 1, wheel1: -60, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        model.setControlsVisible(false)
        view.scrollWheel(with: nextScroll)
        model.receive(paused(at: 5_000))
        #expect(model.playbackCue?.id == "5")
        #expect(model.currentCue?.id == "0" && model.browsedCueIndex == 0)
        try await Task.sleep(for: .seconds(3))
        let before = view.verificationScrollOffset
        let continued = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
            wheelCount: 1, wheel1: -60, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        view.scrollWheel(with: continued)
        #expect(view.verificationScrollOffset > before)
        // The first 5-second deadline has elapsed, but the most recent real
        // scroll still owns the reading position.
        try await Task.sleep(for: .milliseconds(2300))
        #expect(model.currentCue?.id == "0" && model.browsedCueIndex == 0)
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while model.browsedCueIndex != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(model.currentCue?.id == "5" && model.browsedCueIndex == nil)
    }

    @Test func readerExposesCommandFailureWhileThePausedCardIsWithdrawn() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        try lyrics.start()
        defer { lyrics.stop() }
        let selection = try #require(playingSnapshot().selection)
        let model = lyrics.module.model
        let paused = PlaybackSnapshot(player: .appleMusic, selection: selection, anchor: nil,
                                      state: .paused, capabilities: .init(canPlay: true))
        try #require(lyrics.installVerificationSnapshot(paused, document: readingDocument(selection.recording)))
        lyrics.setHostHidden(false)
        let panel = NSPanel(contentRect: NSRect(x: 30000, y: 30000, width: 740, height: 520),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let root = WorkbenchLyricsReader(lyrics: lyrics, model: model, position: LyricReadingPosition())
        let view = NSHostingView(rootView: root.frame(width: 740, height: 520)
            .environment(\.accessibilityEnabled, true))
        panel.contentView = view
        panel.orderFront(nil)
        for _ in 0..<100 where !model.isVisible {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(lyrics.height == 0 && model.isVisible && model.supportsPlaybackToggle)
        model.recordPlaybackFailure(PlaybackError.timeout, for: selection)
        let feedback = try #require(model.playbackFeedback)
        func findFeedback() -> NSObject? {
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            return findAction("lyrics-reader-playback-feedback", labels: [feedback.detail], in: panel,
                              role: .staticText)
        }
        for _ in 0..<100 where findFeedback() == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(findFeedback() != nil)
        model.expirePlaybackFeedback(feedback.id)
        for _ in 0..<100 where findFeedback() != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(findFeedback() == nil)
    }

    @Test func embeddedReaderSelectsAcrossCuesAndSearchPreservesSelection() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        try lyrics.start()
        defer { lyrics.stop() }
        let first = try #require(playingSnapshot().selection)
        func paused(_ selection: LyricDomain.Selection) -> PlaybackSnapshot {
            let anchor = LyricDomain.PlaybackAnchor(selection: selection, positionMS: 40_000,
                observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
                quality: .verifiedSourceAnchor, expectedErrorMS: 0)
            return .init(player: .appleMusic, selection: selection, anchor: anchor, state: .paused)
        }
        let firstDocument = timedReadingDocument(first.recording)
        try #require(lyrics.installVerificationSnapshot(paused(first), document: firstDocument))
        let position = LyricReadingPosition()
        let root = WorkbenchLyricsReader(lyrics: lyrics, model: lyrics.module.model, position: position)
        let panel = NSPanel(contentRect: NSRect(x: 30000, y: 30000, width: 740, height: 520),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let host = NSHostingView(rootView: root.frame(width: 740, height: 520))
        panel.contentView = host
        panel.orderFront(nil)
        func document(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView, text.accessibilityIdentifier() == "lyrics-full-text" { return text }
            return view.subviews.lazy.compactMap(document).first
        }
        for _ in 0..<120 where document(host) == nil {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        let text = try #require(document(host))
        let phrase = "测试行 39\n原创阅读测试行 40"
        let selection = (text.string as NSString).range(of: phrase)
        try #require(selection.location != NSNotFound)
        text.setSelectedRange(selection)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let query = "测试行 58"
        let target = (text.string as NSString).range(of: query)
        try #require(target.location != NSNotFound)
        position.following = false
        position.top = "39"
        position.update(query: query)
        func marked() -> Bool {
            text.textStorage?.attribute(.backgroundColor, at: target.location, effectiveRange: nil) != nil
        }
        for _ in 0..<100 where !marked() {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(marked())
        position.update(query: "")
        for _ in 0..<100 where marked() {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!marked())
        #expect(text.selectedRange() == selection)
        #expect(text.writeSelection(to: board, types: text.writablePasteboardTypes))
        #expect(board.string(forType: .string) == phrase)
        #expect(lyrics.module.model.playbackCue?.id == "40")
    }

    @Test func readerRevealsCurrentLineWhenNewDocumentReusesItsCueID() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let lyrics = HostLyrics(directory: directory, verificationOnly: true)
        try lyrics.start()
        defer { lyrics.stop() }
        let first = try #require(playingSnapshot().selection)
        let second = try #require(playingSnapshot().selection)
        func paused(_ selection: LyricDomain.Selection) -> PlaybackSnapshot {
            let anchor = LyricDomain.PlaybackAnchor(selection: selection, positionMS: 40_000,
                observedAt: PlaybackClock.now(), playbackRate: 0, state: .paused,
                quality: .verifiedSourceAnchor, expectedErrorMS: 0)
            return .init(player: .appleMusic, selection: selection, anchor: anchor, state: .paused)
        }
        let firstDocument = timedReadingDocument(first.recording)
        try #require(lyrics.installVerificationSnapshot(paused(first), document: firstDocument))
        let position = LyricReadingPosition()
        let root = WorkbenchLyricsReader(lyrics: lyrics, model: lyrics.module.model, position: position)
        let panel = NSPanel(contentRect: NSRect(x: 30000, y: 30000, width: 740, height: 520),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let host = NSHostingView(rootView: root.frame(width: 740, height: 520))
        panel.contentView = host
        panel.orderFront(nil)
        func readerScroll(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, (scroll.documentView?.bounds.height ?? 0) > 800 { return scroll }
            return view.subviews.lazy.compactMap(readerScroll).first
        }
        for _ in 0..<120 where (readerScroll(host)?.contentView.bounds.origin.y ?? 0) < 500 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        let scroll = try #require(readerScroll(host))
        try #require(scroll.contentView.bounds.origin.y > 500)
        #expect(lyrics.module.model.isWorkbenchReaderVisible)
        // A hand-read bookmark is valid only within this original document.
        position.following = false
        position.top = "0"
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        for _ in 0..<80 where scroll.contentView.bounds.origin.y > 100 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(scroll.contentView.bounds.origin.y < 100)
        let replacement = timedReadingDocument(second.recording)
        try #require(lyrics.installVerificationSnapshot(paused(second), document: replacement))
        for _ in 0..<120 where (readerScroll(host)?.contentView.bounds.origin.y ?? 0) < 500 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(position.following)
        #expect(position.song == String(describing: replacement.id))
        #expect(lyrics.module.model.playbackCue?.id == "40")
        #expect((readerScroll(host)?.contentView.bounds.origin.y ?? 0) > 500)
    }

    private func timedReadingDocument(_ recording: LyricDomain.RecordingIdentity, longFirstCue: Bool = false) -> LyricDomain.Document {
        let template = readingDocument(recording)
        var cues: [LyricDomain.Cue] = []
        for index in 0..<70 {
            let text: String
            if index == 0 && longFirstCue {
                text = String(repeating: "自创长句原生视口实验文字 ", count: 20)
            } else {
                text = "原创阅读测试行 \(index)"
            }
            let identifier = String(index)
            let start = Int64(index) * 1_000
            let cue = LyricDomain.Cue(id: identifier, text: text, sourceStartMS: start,
                sourceEndMS: nil, tokens: [], linkedCueID: nil, agentID: nil)
            cues.append(cue)
        }
        let lane = LyricDomain.Lane(id: "lead", kind: .lead, languageBCP47: nil, cues: cues)
        return LyricDomain.Document(id: UUID(), schemaVersion: 1, contentHash: UUID().uuidString, recording: recording,
            source: template.source, originalFormat: .lrc, timingLevel: .line,
            sourceTiming: template.sourceTiming, lanes: [lane], instrumental: false)
    }

    private func readingDocument(_ recording: LyricDomain.RecordingIdentity) -> LyricDomain.Document {
        let rights = LyricDomain.RightsEvidence(apiAccess: .localFile, apiEvidenceURL: nil,
            contentRights: .documentedPermission, contentEvidenceURL: nil,
            reviewedAt: Date(timeIntervalSince1970: 0), evidenceRevision: "authored-fixture",
            territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: nil)
        let cues = (0..<2).map { index in
            LyricDomain.Cue(id: String(index), text: "原生操作测试正文 \(index)",
                sourceStartMS: nil, sourceEndMS: nil, tokens: [], linkedCueID: nil, agentID: nil)
        }
        return .init(id: UUID(), schemaVersion: 1, contentHash: "content-use-fixture", recording: recording,
            source: .init(providerID: "local-test", providerRecordID: nil, sourceURL: nil,
                fetchedAt: Date(timeIntervalSince1970: 0), revisionOrETag: nil, contributorCredit: nil, rights: rights),
            originalFormat: .lrc, timingLevel: .none,
            sourceTiming: .init(sourceAdvanceMS: nil, interpretation: .absent, rawOffset: nil),
            lanes: [.init(id: "lead", kind: .lead, languageBCP47: nil, cues: cues)], instrumental: false)
    }

    private func findAction(_ identifier: String, labels: Set<String>, in panel: NSPanel,
                            role expectedRole: NSAccessibility.Role = .button, reportAccessibility: Bool = false) -> NSObject? {
        var pending: [AnyObject] = [panel]
        if let content = panel.contentView { pending.append(content) }
        var seen = Set<ObjectIdentifier>()
        var semanticMatches: [NSObject] = []
        var accessibilityRows: [String] = []
        while let object = pending.popLast(), seen.count < 800 {
            guard !(object is NSApplication), seen.insert(ObjectIdentifier(object)).inserted,
                  let node = object as? NSObject else { continue }
            if let window = node as? NSWindow, window !== panel { continue }
            if let owner = value(node, "accessibilityWindow"), owner !== panel { continue }
            let id = (node as? any NSAccessibilityProtocol)?.accessibilityIdentifier()
                ?? value(node, "accessibilityIdentifier") as? String
            let role = (node as? any NSAccessibilityProtocol)?.accessibilityRole()?.rawValue
                ?? value(node, "accessibilityRole") as? String
            let label = value(node, "accessibilityLabel") as? String ?? ""
            let title = value(node, "accessibilityTitle") as? String ?? ""
            if reportAccessibility, accessibilityRows.count < 60 {
                accessibilityRows.append("\(NSStringFromClass(type(of: node))) role=\(role ?? "<none>") id=\(id ?? "<none>") label=\(label.debugDescription) title=\(title.debugDescription)")
            }
            if role == expectedRole.rawValue {
                if id == identifier { return node }
                if labels.contains(label) || labels.contains(title) ||
                    (expectedRole == .staticText && labels.contains(value(node, "accessibilityValue") as? String ?? "")) {
                    semanticMatches.append(node)
                }
            }
            if let view = node as? NSView {
                pending.append(contentsOf: view.subviews)
                if view === panel.contentView || view.accessibilityRole() == .group {
                    // Like DomainWorkspaceAdoptionTests, materialize SwiftUI's
                    // lazy semantic children without input. Probe the fixed
                    // header in either native orientation and the centre;
                    // these points are never used as click coordinates.
                    let visible = view.visibleRect.intersection(view.bounds)
                    let points = [NSPoint(x: visible.maxX - 25, y: visible.minY + 29),
                                  NSPoint(x: visible.maxX - 25, y: visible.maxY - 29),
                                  NSPoint(x: visible.midX, y: visible.midY)]
                    for point in points where visible.contains(point) {
                        let screenPoint = panel.convertPoint(toScreen: view.convert(point, to: nil))
                        if let hit = view.accessibilityHitTest(screenPoint) { pending.append(hit as AnyObject) }
                    }
                }
            }
            if let parent = value(node, "accessibilityParent") { pending.append(parent) }
            for key in ["accessibilityChildrenInNavigationOrder", "accessibilityChildren", "accessibilityContents", "accessibilityVisibleChildren"] {
                pending.append(contentsOf: (value(node, key) as? [AnyObject] ?? []).prefix(100))
            }
        }
        if reportAccessibility {
            print("LYRIC_CONTENT_USE_AX_NODES visited=\(seen.count) matches=\(semanticMatches.count)\n" + accessibilityRows.joined(separator: "\n"))
        }
        // A SwiftUI proxy need not carry its source identifier. Its exact public
        // name and button role still identify this one real native action; the
        // reading-state change and content-use count below prove its delivery.
        return semanticMatches.count == 1 ? semanticMatches[0] : nil
    }

    private func value(_ node: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return node.responds(to: selector) ? node.perform(selector)?.takeUnretainedValue() : nil
    }

    private func performPress(_ node: NSObject) -> Bool {
        if let native = node as? any NSAccessibilityProtocol { return native.accessibilityPerformPress() }
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard node.responds(to: selector) else { return false }
        typealias Press = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(node.method(for: selector), to: Press.self)(node, selector)
    }
}
#endif
