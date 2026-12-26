import Foundation
import Testing
#if DEBUG
import AppKit
import SwiftUI
#endif
@testable import LyricCore
@testable import LyricPlayback
@testable import LyricUI

struct LyricGapContinuityTests {
    private let recording = LyricDomain.RecordingIdentity(fingerprint: "lyric-gap-fixture",
        platformIDs: [], isrc: nil, title: "Gap continuity fixture", artists: [], album: nil,
        durationMS: 180_000, versionTags: [])

    private func cue(_ id: String, start: Int64, end: Int64?) -> LyricDomain.Cue {
        .init(id: id, text: id, sourceStartMS: start, sourceEndMS: end,
              tokens: [.init(id: id + "-word", text: id,
                             rangeInCue: .init(location: 0, length: id.utf16.count),
                             sourceStartMS: start, sourceEndMS: end)],
              linkedCueID: nil, agentID: nil)
    }

    private func document(lanes: [LyricDomain.Lane]? = nil, instrumental: Bool = false) -> LyricDomain.Document {
        let rights = LyricDomain.RightsEvidence(apiAccess: .localFile, apiEvidenceURL: nil,
            contentRights: .documentedPermission, contentEvidenceURL: nil,
            reviewedAt: Date(timeIntervalSince1970: 0), evidenceRevision: "test-fixture",
            territories: [], expiry: nil, cacheMaxAgeSeconds: nil, attributionText: nil)
        return .init(id: UUID(), schemaVersion: 1, contentHash: UUID().uuidString, recording: recording,
            source: .init(providerID: "local-test", providerRecordID: nil, sourceURL: nil,
                          fetchedAt: Date(timeIntervalSince1970: 0), revisionOrETag: nil,
                          contributorCredit: nil, rights: rights),
            originalFormat: .ttmlAppleAMLL, timingLevel: .token,
            sourceTiming: .init(sourceAdvanceMS: nil, interpretation: .absent, rawOffset: nil),
            lanes: lanes ?? [.init(id: "lead", kind: .lead, languageBCP47: nil,
                                   cues: [cue("first", start: 10_000, end: 12_000),
                                          cue("next", start: 45_000, end: 47_000)])],
            instrumental: instrumental)
    }

    private func anchor(at position: Int64, state: LyricDomain.PlaybackState = .playing) -> LyricDomain.PlaybackAnchor {
        .init(selection: .init(playerBundleID: PlayerID.appleMusic.bundleID,
                               sessionID: UUID(), generation: 1, recording: recording),
              positionMS: position, observedAt: PlaybackClock.now(), playbackRate: state == .playing ? 1 : 0,
              state: state, quality: .verifiedSourceAnchor, expectedErrorMS: 0)
    }

    @Test(arguments: [Int64(12_000), 12_001, 14_000, 24_000, 44_999])
    func gapsRetainThePreviousLyricWithoutInventingAnInterlude(position: Int64) throws {
        let source = document()
        let playback = anchor(at: position)
        let frame = try LyricTimeline().frame(anchor: playback, at: playback.observedAt,
                                               document: source, adjustment: nil)
        #expect(frame.phase == .syncedLine)
        #expect(frame.presentedCues.map(\.cueID) == ["first"])
        #expect(frame.presentedCues.first?.displayHoldUntilMS == 45_000)
        #expect(frame.presentedCues.first?.activeTokenIDs.isEmpty == true)
        #expect(source.lanes[0].cues[0].sourceEndMS == 12_000)
        #expect(source.lanes[0].cues[0].tokens[0].sourceEndMS == 12_000)
    }

    @Test func nextLineStartsOnItsAuthoredBoundaryAndSeekingBackRecomputesTheHold() throws {
        let source = document()
        let timeline = LyricTimeline()
        for position in [Int64(11_000), 30_000, 45_000, 30_000, 45_000] {
            let playback = anchor(at: position)
            let frame = try timeline.frame(anchor: playback, at: playback.observedAt,
                                             document: source, adjustment: nil)
            let expectedCue = position >= 45_000 ? "next" : "first"
            #expect(frame.presentedCues.map(\.cueID) == [expectedCue])
            if position == 30_000 {
                #expect(frame.phase == .syncedLine)
                #expect(frame.presentedCues.first?.activeTokenIDs.isEmpty == true)
            } else {
                #expect(frame.phase == .syncedToken)
                #expect(frame.presentedCues.first?.activeTokenIDs == [expectedCue + "-word"])
            }
        }
    }

    @Test(arguments: ["", " \n\t"])
    func blankTimedMarkersKeepThePreviousReadableLineAndItsRealEnd(blank: String) throws {
        let source = document(lanes: [.init(id: "lead", kind: .lead, languageBCP47: nil, cues: [
            cue("first", start: 0, end: nil),
            .init(id: "blank", text: blank, sourceStartMS: 3_000, sourceEndMS: nil,
                  tokens: [], linkedCueID: nil, agentID: nil),
            cue("next", start: 10_000, end: 12_000)
        ])])
        let playback = anchor(at: 5_000)
        let frame = try LyricTimeline().frame(anchor: playback, at: playback.observedAt,
                                               document: source, adjustment: nil)
        #expect(frame.phase == .syncedLine)
        #expect(frame.presentedCues.map(\.cueID) == ["first"])
        #expect(frame.presentedCues.first?.displayHoldUntilMS == 10_000)
        #expect(frame.presentedCues.first?.activeTokenIDs.isEmpty == true)
        #expect(source.lanes[0].cues[1].text == blank)
        #expect(source.lanes[0].cues[1].sourceStartMS == 3_000)
    }

    @Test func introAndTailKeepReadableLyricsWithoutFalseSinging() throws {
        let source = document()
        for position in [Int64(0), 9_999, 47_000, 120_000] {
            let playback = anchor(at: position, state: .paused)
            let frame = try LyricTimeline().frame(anchor: playback, at: playback.observedAt,
                                                   document: source, adjustment: nil)
            #expect(frame.phase == .syncedLine)
            #expect(frame.playbackState == .paused)
            #expect(frame.presentedCues.map(\.cueID) == [position < 10_000 ? "first" : "next"])
            #expect(frame.presentedCues.first?.activeTokenIDs.isEmpty == true)
            #expect(frame.presentedCues.first?.displayHoldUntilMS == (position < 10_000 ? 10_000 : nil))
        }
    }

    @Test func otherActiveLeadTakesPrecedenceAndTheLatestFinishedLeadIsRetained() throws {
        let source = document(lanes: [
            .init(id: "one", kind: .lead, languageBCP47: nil,
                  cues: [cue("first", start: 10_000, end: 12_000), cue("next", start: 45_000, end: 47_000)]),
            .init(id: "two", kind: .lead, languageBCP47: nil,
                  cues: [cue("duet", start: 20_000, end: 25_000)])
        ])
        for position in [Int64(15_000), 21_000, 30_000] {
            let playback = anchor(at: position)
            let frame = try LyricTimeline().frame(anchor: playback, at: playback.observedAt,
                                                   document: source, adjustment: nil)
            #expect(frame.presentedCues.map(\.cueID) == [position < 20_000 ? "first" : "duet"])
            #expect(frame.phase == (position == 21_000 ? .syncedToken : .syncedLine))
        }
    }

    @Test func explicitInstrumentalMissingLyricsAndTrackIdentityKeepTheirMeaning() throws {
        let playback = anchor(at: 30_000)
        let timeline = LyricTimeline()
        let instrumental = try timeline.frame(anchor: playback, at: playback.observedAt,
            document: document(lanes: [], instrumental: true), adjustment: nil)
        #expect(instrumental.phase == .instrumental)
        #expect(instrumental.presentedCues.isEmpty)
        let missing = try timeline.frame(anchor: playback, at: playback.observedAt, document: nil, adjustment: nil)
        #expect(missing.phase == .resolving)
        #expect(missing.presentedCues.isEmpty)
        let otherRecording = LyricDomain.RecordingIdentity(fingerprint: "another-song", platformIDs: [],
            isrc: nil, title: "Another song", artists: [], album: nil, durationMS: 180_000, versionTags: [])
        let changed = LyricDomain.PlaybackAnchor(selection: .init(playerBundleID: PlayerID.appleMusic.bundleID,
                sessionID: UUID(), generation: 2, recording: otherRecording), positionMS: 30_000,
            observedAt: playback.observedAt, playbackRate: 1, state: .playing,
            quality: .verifiedSourceAnchor, expectedErrorMS: 0)
        #expect(throws: LyricTimelineError.differentRecording) {
            try timeline.frame(anchor: changed, at: changed.observedAt, document: document(), adjustment: nil)
        }
    }

    #if DEBUG
    @Test @MainActor func controlsRespectShortCueBoundariesAndAnchorExpiry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-lyric-boundary-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        let source = document(lanes: [.init(id: "lead", kind: .lead, languageBCP47: nil, cues: [
            cue("a", start: 0, end: 1_000),
            cue("b", start: 1_000, end: 1_080),
            cue("c", start: 1_080, end: 40_000)
        ])])
        let playback = anchor(at: 0)
        model.installVerificationSnapshot(.init(player: .appleMusic, selection: playback.selection,
            anchor: playback, state: .playing), document: source)
        func delay(_ milliseconds: UInt64) -> Double {
            let start = playback.observedAt
            return model.nextRefreshDelay(at: .init(nanoseconds: start.nanoseconds + milliseconds * 1_000_000,
                clockDomainID: start.clockDomainID))
        }
        // The progress readout is a maximum interval, never a substitute
        // for a nearer cue boundary or the end of a valid playback clock.
        #expect(abs(delay(900) - 0.1) < 0.001)
        model.setControlsVisible(true)
        #expect(abs(delay(0) - 0.25) < 0.001)
        #expect(abs(delay(900) - 0.1) < 0.001)
        #expect(abs(delay(1_000) - 0.08) < 0.001)
        #expect(abs(delay(14_900) - 0.101) < 0.001)
        model.setControlsVisible(false)
        #expect(delay(0) > 0.25)
    }

    @Test @MainActor func fullLyricsInitiallyRevealsDistantPausedLine() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "nearpane-full-lyrics-scroll-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        let playback = anchor(at: 50_500, state: .paused)
        let source = document(lanes: [.init(id: "lead", kind: .lead, languageBCP47: nil,
            cues: (0..<80).map { index in
                cue("line-\(index)", start: Int64(index) * 1000, end: Int64(index + 1) * 1000)
            })])
        model.installVerificationSnapshot(.init(player: .appleMusic, selection: playback.selection,
            anchor: playback, state: .paused), document: source)
        try #require(model.currentCue?.id == "line-50")
        // Open the reader while inspecting a distant line on the sidebar.
        // Neither construction nor the initial scroll may reset that cursor.
        model.setControlsVisible(true)
        model.browse(by: 25)
        try #require(model.currentCue?.id == "line-75")
        try #require(model.playbackCue?.id == "line-50")
        let size = NSSize(width: 560, height: 500)
        let screen = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let origin = screen.isNull ? CGPoint(x: 10_000, y: 10_000) :
            CGPoint(x: screen.maxX + 2048, y: screen.maxY + 2048)
        let panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let hosting = NSHostingView(rootView: LyricAuxiliaryView(model: model, page: .fullLyrics, embedded: true)
            .frame(width: size.width, height: size.height)
            .transaction { $0.disablesAnimations = true })
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.orderFront(nil)
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        func isVisible(_ id: String) -> Bool {
            descendants(hosting).contains { view in
                guard let view = view as? LyricSelectableLine.TextView, let line = view.lineRect(id),
                      !view.isHiddenOrHasHiddenAncestor, let scroll = view.enclosingScrollView else { return false }
                let frame = scroll.contentView.convert(line, from: view)
                let intersection = frame.intersection(scroll.contentView.bounds)
                return intersection.width > 1 && intersection.height > 1
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !isVisible("line-50"), ContinuousClock.now < deadline {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(isVisible("line-50"))
        #expect(!isVisible("line-0"))
        #expect(!isVisible("line-75"))
        #expect(model.snapshot.state == .paused && model.currentCue?.id == "line-75")
        model.browse(by: -75)
        #expect(model.currentCue?.id == "line-0")
        #expect(model.playbackCue?.id == "line-50")
        model.returnToCurrent()
        #expect(model.currentCue?.id == "line-50")
        #expect(model.playbackPositionMS == 50_500)
    }

    @Test @MainActor func gapKeepsTheActualPanelAndItsNeighbouringLinesInPlace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "nearpane-lyric-gap-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        let playback = anchor(at: 30_000, state: .paused)
        let source = document(lanes: [.init(id: "lead", kind: .lead, languageBCP47: nil, cues: [
            cue("first", start: 10_000, end: 12_000),
            .init(id: "blank", text: " \n", sourceStartMS: 13_000, sourceEndMS: nil,
                  tokens: [], linkedCueID: nil, agentID: nil),
            cue("next", start: 45_000, end: 47_000)
        ])])
        model.installVerificationSnapshot(.init(player: .appleMusic, selection: playback.selection,
            anchor: playback, state: .paused), document: source)
        #expect(model.currentCue?.text == "first")
        #expect(model.nextText == "next")
        #expect(model.leadCues.map(\.id) == ["first", "next"])
        #expect(model.document?.lanes[0].cues.count == 3)
        #expect(model.panelContent == .lyrics)
        #expect(model.frame.phase == .syncedLine)
        #expect(!model.canAnimateTokens)
        model.receive(.empty)
        #expect(model.currentCue == nil)
        #expect(model.snapshot.selection == nil)
    }
    #endif
}
