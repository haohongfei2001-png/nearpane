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

    @Test func nativeDecodedCoverSurvivesSparseOrInvalidSameTrackButNotNewSourceOrSession() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-artwork-continuity-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let model = LyricAppModel(storageURL: directory, defaults: defaults)
        let recording = LyricDomain.RecordingIdentity(fingerprint: "authored-artwork-continuity", platformIDs: [],
            isrc: nil, title: "Synthetic album artwork", artists: ["Native rendering fixture"], album: "Fixture album",
            durationMS: 180_000, versionTags: [])
        let selection = LyricDomain.Selection(playerBundleID: PlayerID.appleMusic.bundleID,
            sessionID: UUID(), generation: 1, recording: recording)
        let oldURL = try #require(URL(string: "https://fixture.invalid/old.png"))
        let newURL = try #require(URL(string: "https://fixture.invalid/new.png"))
        let red = try syntheticCover(.systemRed)
        let blue = try syntheticCover(.systemBlue)
        func update(_ data: Data?, source: URL?, selection: LyricDomain.Selection) async {
            let snapshot = PlaybackSnapshot(player: .appleMusic, selection: selection, anchor: nil, state: .paused,
                artwork: data, artworkSourceURL: source)
            await model.receiveVerificationArtworkSnapshot(snapshot)
        }

        await update(red, source: oldURL, selection: selection)
        let firstImage = try #require(model.artwork)
        #expect(firstImage.size.width > 0 && firstImage.size.height > 0)
        if let path = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V24_SAMPLE_DIR"], let data = firstImage.tiffRepresentation {
            let root = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent("decoded.png"))
        }
        model.isVisible = true
        let menu = NSMenu()
        let menuLifecycle = LyricSongMenu.Coordinator(model: model)
        menuLifecycle.menuWillOpen(menu)
        defer { menuLifecycle.menuDidClose(menu) }
        let size = CGSize(width: 240, height: LyricPanelLayout.compactHeight)
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: 20_000, y: 20_000), size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let view = NSHostingView(rootView: LyricPanelView(model: model, inheritsHostAppearance: true)
            .frame(width: size.width, height: size.height)
            .background(Color.white)
            .environment(\.colorScheme, .light)
            .transaction { $0.disablesAnimations = true })
        panel.contentView = view
        try await waitForArtwork(in: view, model: model, visible: true)
        let initialPixels = try await coverPixels(in: view, expecting: .red, name: "initial")

        await update(nil, source: nil, selection: selection)
        #expect(model.artwork === firstImage)
        try await waitForArtwork(in: view, model: model, visible: true)
        let sparsePixels = try await coverPixels(in: view, expecting: .red, name: "sparse")
        #expect(sparsePixels == initialPixels)
        await update(Data([0x42, 0x00]), source: oldURL, selection: selection)
        #expect(model.artwork === firstImage)
        try await waitForArtwork(in: view, model: model, visible: true)
        let invalidPixels = try await coverPixels(in: view, expecting: .red, name: "invalid")
        #expect(invalidPixels == initialPixels)

        await update(blue, source: oldURL, selection: selection)
        let replacementImage = try #require(model.artwork)
        #expect(replacementImage !== firstImage)
        try await waitForArtwork(in: view, model: model, visible: true)
        let replacementPixels = try await coverPixels(in: view, expecting: .blue, name: "replacement")
        #expect(replacementPixels != initialPixels)

        // The player explicitly reports a different artwork source, but its
        // bytes are not available yet. The old source cannot masquerade as it.
        await update(nil, source: newURL, selection: selection)
        #expect(model.artwork == nil)
        try await waitForArtwork(in: view, model: model, visible: true)
        let pendingPixels = try await coverPixels(in: view, expecting: .placeholder, name: "pending")
        #expect(pendingPixels != replacementPixels)
        await update(red, source: newURL, selection: selection)
        #expect(model.artwork != nil)
        try await waitForArtwork(in: view, model: model, visible: true)
        let restoredPixels = try await coverPixels(in: view, expecting: .red, name: "restored")
        #expect(restoredPixels == initialPixels)

        // A replacement media instance may reuse recording identity. Its
        // unverified/absent cover cannot be borrowed from the old session.
        let next = LyricDomain.Selection(playerBundleID: selection.playerBundleID,
            sessionID: UUID(), generation: 2, recording: recording)
        await update(nil, source: nil, selection: next)
        #expect(model.artwork == nil)
        #expect(model.snapshot.selection == next)
        #expect(!model.ownsSession)
        try await waitForArtwork(in: view, model: model, visible: true)
        let newSessionPixels = try await coverPixels(in: view, expecting: .placeholder, name: "newSession")
        #expect(newSessionPixels == pendingPixels)
    }

    private enum CoverTone: String { case red, blue, placeholder }

    // A decoded replacement and the previous frame share the same layout marker.
    // Observe the pixels SwiftUI has actually committed, including the placeholder.
    private func coverPixels(in view: NSView, expecting tone: CoverTone, name: String) async throws -> Data {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        var observed = [String]()
        repeat {
            view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
            let marker = try #require(artworkMarkers(in: view).first)
            let rect = view.convert(marker.bounds, from: marker)
            // The hosting view's backing store is in window coordinates. Direct
            // subrect caching can give a transparent tile for an offset marker.
            // Render the whole host before cropping the cover in backing pixels.
            let full = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: full)
            let pixels = try #require(full.cgImage)
            let sx = CGFloat(pixels.width) / view.bounds.width
            let sy = CGFloat(pixels.height) / view.bounds.height
            let top = view.isFlipped ? rect.minY - view.bounds.minY : view.bounds.maxY - rect.maxY
            let region = CGRect(x: (rect.minX - view.bounds.minX) * sx, y: top * sy,
                                width: rect.width * sx, height: rect.height * sy).integral
            let cover = try #require(pixels.cropping(to: region))
            let bitmap = NSBitmapImageRep(cgImage: cover)
            var matches = true
            observed.removeAll()
            for x in [bitmap.pixelsWide / 4, 3 * bitmap.pixelsWide / 4] {
                for y in [bitmap.pixelsHigh / 4, 3 * bitmap.pixelsHigh / 4] {
                    let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    let delta = color.redComponent - color.blueComponent
                    let sample: CoverTone = delta > 0.35 ? .red : delta < -0.35 ? .blue : .placeholder
                    observed.append("\(sample.rawValue) alpha \(color.alphaComponent)")
                    if sample != tone || color.alphaComponent < 0.02 { matches = false }
                }
            }
            let expired = ContinuousClock.now >= deadline
            if matches || expired {
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                if let path = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V24_SAMPLE_DIR"] {
                    let root = URL(fileURLWithPath: path, isDirectory: true)
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                    try data.write(to: root.appendingPathComponent("cover-" + name + ".png"))
                    if expired {
                        try full.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent("full.png"))
                        try "\(view.bounds) \(view.isFlipped) \(rect) \(region)".write(to: root.appendingPathComponent("rect.txt"), atomically: true, encoding: .utf8)
                        if let layer = view.layer, let context = NSGraphicsContext(bitmapImageRep: full)?.cgContext {
                            layer.render(in: context)
                            try full.representation(using: .png, properties: [:])?.write(to: root.appendingPathComponent("layer.png"))
                        }
                    }
                }
                try #require(matches, "Expected \(tone.rawValue) for \(name), saw \(observed)")
                return data
            }
            try await Task.sleep(for: .milliseconds(10))
        } while true
    }

    private func syntheticCover(_ colour: NSColor) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil,
            pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 16, bitsPerPixel: 32))
        for y in 0..<4 { for x in 0..<4 { bitmap.setColor(colour, atX: x, y: y) } }
        return try #require(bitmap.representation(using: .png, properties: [:]))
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
