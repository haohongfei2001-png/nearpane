#if DEBUG
import AppKit
import Foundation
import SwiftUI
import Testing
import LyricCore
import LyricPlayback
@testable import LyricUI

/// Native production-view rendering with a synthetic paused song. This checks
/// actual artwork layout presence and pixels, not a separate visibility model.
/// The production song-menu delegate holds the control state consistently;
/// this does not claim a popup, physical hover, real player or album matching.
@MainActor @Suite(.serialized)
struct LyricArtworkVisibilityTests {
    @Test(arguments: [false, true])
    func compactArtworkExistsOnlyDuringControls(dark: Bool) async throws {
        _ = NSApplication.shared
        let voiceOverEnabled = NSWorkspace.shared.isVoiceOverEnabled
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-artwork-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let model = LyricAppModel(storageURL: directory, defaults: defaults)
        let recording = LyricDomain.RecordingIdentity(fingerprint: "compact-artwork-fixture", platformIDs: [],
            isrc: nil, title: "无歌词时也保持安静", artists: ["Native rendering fixture"], album: nil,
            durationMS: 180_000, versionTags: [])
        let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: UUID(), generation: 1, recording: recording)
        model.installVerificationSnapshot(.init(player: .appleMusic, selection: selection, anchor: nil, state: .paused))
        model.isVisible = true
        #expect(model.panelContent == .compact)

        let size = CGSize(width: 240, height: LyricPanelLayout.compactHeight)
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: 20_000, y: 20_000), size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let view = NSHostingView(rootView: LyricPanelView(model: model, inheritsHostAppearance: true)
            .frame(width: size.width, height: size.height)
            .background(dark ? Color.black : Color.white)
            .environment(\.colorScheme, dark ? .dark : .light)
            .transaction { $0.disablesAnimations = true })
        panel.contentView = view
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let label = dark ? "dark" : "light"
        // VoiceOver's environment value is read-only. Respect the actual system
        // state: accessibility keeps the controls available without a pointer.
        // Filenames distinguish that case from a verified quiet/hover cycle.
        try await waitForArtwork(in: view, model: model, visible: voiceOverEnabled)
        let initial = try capture(view, name: "lyrics-compact-" +
            (voiceOverEnabled ? "voiceover-controls-" : "quiet-") + label)
        if voiceOverEnabled {
            #expect(model.controlsVisible)
        } else {
            #expect(artworkMarkers(in: view).isEmpty)
        }

        // Setting only controlsVisible on an offscreen, unhovered view creates
        // an inconsistent interaction: the legitimate pending hover-exit task
        // can hide it while a PNG is encoding. Use the existing production
        // menu lifecycle, which retains the controls until its matching close.
        let menu = NSMenu()
        let menuLifecycle = LyricSongMenu.Coordinator(model: model)
        menuLifecycle.menuWillOpen(menu)
        defer { if model.songMenuIsOpen { menuLifecycle.menuDidClose(menu) } }
        try await waitForArtwork(in: view, model: model, visible: true)
        let controls = try capture(view, name: "lyrics-compact-controls-" + label)
        let cover = try #require(artworkMarkers(in: view).first)
        let coverFrame = view.convert(cover.bounds, from: cover)
        #expect(abs(coverFrame.width - 36) <= 0.5 && abs(coverFrame.height - 36) <= 0.5)
        #expect(view.bounds.contains(coverFrame))
        #expect(artworkMarkers(in: view).count == 1)
        if !voiceOverEnabled { #expect(initial != controls) }

        menuLifecycle.menuDidClose(menu)
        try await waitForArtwork(in: view, model: model, visible: voiceOverEnabled)
        if !voiceOverEnabled {
            _ = try capture(view, name: "lyrics-compact-returned-" + label)
            #expect(artworkMarkers(in: view).isEmpty)
        } else {
            #expect(model.controlsVisible)
        }
        #expect(model.snapshot.selection == selection)
        #expect(model.snapshot.state == .paused)
        #expect(!model.ownsSession)
        #expect(!panel.isVisible)
    }

    private func artworkMarkers(in view: NSView) -> [LyricAuxiliaryLayoutMarkerView] {
        let own = (view as? LyricAuxiliaryLayoutMarkerView).flatMap {
            $0.layoutID == "lyric-artwork" ? $0 : nil
        }.map { [$0] } ?? []
        return own + view.subviews.flatMap { artworkMarkers(in: $0) }
    }

    private func waitForArtwork(in view: NSView, model: LyricAppModel, visible: Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            await Task.yield()
            view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
            let markers = artworkMarkers(in: view)
            let expectedLayout: Bool
            if visible {
                expectedLayout = markers.count == 1 && markers.allSatisfy {
                    let frame = view.convert($0.bounds, from: $0)
                    return abs(frame.width - 36) <= 0.5 && abs(frame.height - 36) <= 0.5 && view.bounds.contains(frame)
                }
            } else { expectedLayout = markers.isEmpty }
            if model.controlsVisible == visible && expectedLayout { return }
            // A bounded observation loop, not a guessed delay before capture.
            // The state and the actual mounted region both have to settle.
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now < deadline
        throw RenderFailure.controlsDidNotSettle(expected: visible, actual: model.controlsVisible,
                                                artworkCount: artworkMarkers(in: view).count)
    }

    private enum RenderFailure: Error {
        case controlsDidNotSettle(expected: Bool, actual: Bool, artworkCount: Int)
    }

    private func capture(_ view: NSView, name: String) throws -> Data {
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        if let path = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V24_SAMPLE_DIR"] {
            let root = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try data.write(to: root.appendingPathComponent(name + ".png"))
        }
        return data
    }
}
#endif
