#if DEBUG
import AppKit
import Foundation
import SwiftUI
import Testing
import LyricCore
import LyricPlayback
@testable import LyricUI

/// Native production-view rendering with a synthetic paused song. This checks
/// actual artwork layout presence and pixels, not a separate visibility model;
/// it does not claim pointer, real-player or album-matching acceptance.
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
        let initial = try await capture(view, name: "lyrics-compact-" +
            (voiceOverEnabled ? "voiceover-controls-" : "quiet-") + label)
        if voiceOverEnabled {
            #expect(model.controlsVisible)
        } else {
            #expect(artworkMarkers(in: view).isEmpty)
        }

        model.setControlsVisible(true)
        let controls = try await capture(view, name: "lyrics-compact-controls-" + label)
        let cover = try #require(artworkMarkers(in: view).first)
        let coverFrame = view.convert(cover.bounds, from: cover)
        #expect(abs(coverFrame.width - 36) <= 0.5 && abs(coverFrame.height - 36) <= 0.5)
        #expect(view.bounds.contains(coverFrame))
        #expect(artworkMarkers(in: view).count == 1)
        if !voiceOverEnabled { #expect(initial != controls) }

        if !voiceOverEnabled {
            model.setControlsVisible(false)
            _ = try await capture(view, name: "lyrics-compact-returned-" + label)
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

    private func capture(_ view: NSView, name: String) async throws -> Data {
        try await Task.sleep(for: .milliseconds(120))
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
