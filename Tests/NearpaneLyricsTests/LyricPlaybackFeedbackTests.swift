#if DEBUG
import AppKit
import Foundation
import SwiftUI
import Testing
import LyricCore
import LyricPlayback
import LyricServices
@testable import LyricUI

@MainActor @Suite(.serialized)
struct LyricPlaybackFeedbackTests {
    @Test(arguments: [false, true])
    func toggleRequiresTheCapabilityForTheCurrentState(playing: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-transport-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        let song = selection()
        for supported in [false, true] {
            let capabilities = TransportCapabilities(canPlay: supported != playing, canPause: supported == playing)
            model.installVerificationSnapshot(.init(player: .appleMusic, selection: song, anchor: nil,
                state: playing ? .playing : .paused, capabilities: capabilities))
            #expect(model.supportsPlaybackToggle == supported)
            // A verification snapshot never owns the transport session.
            #expect(!model.canTogglePlayback)
        }
        model.installVerificationSnapshot(.empty)
        #expect(!model.supportsPlaybackToggle)
    }

    @Test(arguments: [PlaybackError.authorizationDenied, .timeout, .unsupported,
                      .notConfirmed("尚未确认恢复暂停，请在播放器中确认播放状态。")])
    func commandFailuresStayBoundToTheirSongAndLatestResult(_ error: PlaybackError) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-command-feedback-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        var settings = LyricSettings(); settings.onlineLyrics = false; settings.save(to: defaults)
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        let song = selection()
        model.installVerificationSnapshot(snapshot(song))
        defer { model.receive(.empty) }

        model.recordPlaybackFailure(error, for: song)
        let first = try #require(model.playbackFeedback)
        #expect(first.detail == error.localizedDescription && !first.summary.isEmpty)
        // Background lyrics/status work must not erase a result of the user's command.
        model.actionMessage = "A later lyric lookup message"
        #expect(model.playbackFeedback?.id == first.id)
        model.recordPlaybackFailure(PlaybackError.timeout, for: song)
        let latest = try #require(model.playbackFeedback)
        model.expirePlaybackFeedback(first.id)
        #expect(model.playbackFeedback?.id == latest.id)
        model.expirePlaybackFeedback(latest.id)
        #expect(model.playbackFeedback == nil && model.actionMessage == nil)

        model.recordPlaybackFailure(error, for: song)
        model.receive(snapshot(song, state: .playing))
        #expect(model.playbackFeedback == nil) // A fresh state supersedes the old operation.
        model.recordPlaybackFailure(error, for: song)
        model.receive(.empty)
        #expect(model.playbackFeedback == nil)
        model.recordPlaybackFailure(error, for: song)
        #expect(model.playbackFeedback == nil) // A late old-song result cannot return.
    }

    /// A real production view with synthetic transport results. No player, TCC
    /// grant, physical pointer or successful real command is claimed by this test.
    @Test(arguments: [false, true])
    func feedbackOccupiesTheExistingLineWithoutHoverOrAHeightChange(hasLyrics: Bool) async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-feedback-layout-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let repository = LyricRepository(storageURL: root, onlineEnabled: false)
        let model = LyricAppModel(repository: repository, defaults: defaults)
        let song = selection()
        let document = hasLyrics ? try await repository.importLyrics(
            Data("[00:00.00]A complete current lyric line\n[00:10.00]The next line".utf8), format: .lrc, for: song) : nil
        model.installVerificationSnapshot(snapshot(song), document: document)
        model.isVisible = true
        defer { model.receive(.empty) }
        let height = hasLyrics ? LyricPanelLayout.lyricsHeight : LyricPanelLayout.compactHeight
        let size = CGSize(width: 240, height: height)
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: 20_000, y: 20_000), size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let view = NSHostingView(rootView: LyricPanelView(model: model, inheritsHostAppearance: true)
            .frame(width: size.width, height: size.height).transaction { $0.disablesAnimations = true })
        panel.contentView = view
        model.recordPlaybackFailure(PlaybackError.notConfirmed("尚未确认恢复暂停，请在播放器中确认播放状态。"), for: song)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            await Task.yield(); view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
            if !markers(view).isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now < deadline
        let marker = try #require(markers(view).first)
        let frame = view.convert(marker.bounds, from: marker)
        #expect(frame.width > 0 && frame.height > 0 && view.bounds.contains(frame))
        #expect(panel.frame.height == height)
        if !NSWorkspace.shared.isVoiceOverEnabled { #expect(!model.controlsVisible) }
        let feedback = try #require(model.playbackFeedback)
        model.expirePlaybackFeedback(feedback.id)
        for _ in 0..<20 { await Task.yield(); view.layoutSubtreeIfNeeded() }
        #expect(markers(view).isEmpty && panel.frame.height == height)
    }

    private func markers(_ view: NSView) -> [LyricAuxiliaryLayoutMarkerView] {
        let own = (view as? LyricAuxiliaryLayoutMarkerView).flatMap {
            $0.layoutID == "lyric-playback-feedback" ? [$0] : nil
        } ?? []
        return own + view.subviews.flatMap { markers($0) }
    }

    private func selection() -> LyricDomain.Selection {
        let recording = LyricDomain.RecordingIdentity(fingerprint: "playback-feedback-fixture", platformIDs: [],
            isrc: nil, title: "Feedback fixture", artists: ["Fixture artist"], album: nil,
            durationMS: 180_000, versionTags: [])
        return .init(playerBundleID: PlayerID.appleMusic.bundleID, sessionID: UUID(), generation: 1, recording: recording)
    }

    private func snapshot(_ song: LyricDomain.Selection, state: LyricDomain.PlaybackState = .paused) -> PlaybackSnapshot {
        let anchor = LyricDomain.PlaybackAnchor(selection: song, positionMS: 1_000, observedAt: PlaybackClock.now(),
            playbackRate: state == .playing ? 1 : 0, state: state, quality: .coarseSourceAnchor, expectedErrorMS: nil)
        return .init(player: .appleMusic, selection: song, anchor: anchor, state: state)
    }
}
#endif
