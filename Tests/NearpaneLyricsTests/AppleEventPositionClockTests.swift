import Foundation
import Testing
@testable import LyricCore
@testable import LyricPlayback

struct AppleEventPositionClockTests {
    // This sample matrix specifies an independent media-position reference
    // and two calendar-clock changes; expected media time is unchanged.
    @Test func mediaTimingSurvivesCalendarClockAdjustment() {
        let sampleUptime: UInt64 = 915_000_000
        let observed = LyricDomain.MonotonicStamp(
            nanoseconds: (sampleUptime + 320_000) * 1_000, clockDomainID: PlaybackClock.domainID)
        let referenceMS: Int64 = 42_570
        func legacy(_ wallClockAgeMicros: Double) -> Int64? {
            guard (0...2_000_000).contains(wallClockAgeMicros) else { return nil }
            return Int64(42_250 + wallClockAgeMicros / 1_000)
        }
        for delta in [-1_000_000.0, -300_000.0, 2_500_000.0, 1_500_000.0] {
            #expect(legacy(delta + 320_000) != referenceMS)
            #expect(AppleEventPositionClock.positionAtReceipt(seconds: 42.25,
                sampledUptimeMicros: sampleUptime, received: observed,
                state: .playing, durationMS: 90_000) == referenceMS)
        }
        #expect(legacy(320_000) == referenceMS)
    }

    @Test func appleEventClockPreservesPausesClampsEndsAndRejectsUntrustedPlayingPositions() {
        let receipt: UInt64 = 47_000_000
        let observed = LyricDomain.MonotonicStamp(
            nanoseconds: receipt * 1_000, clockDomainID: PlaybackClock.domainID)
        func project(_ seconds: Double?, _ sampled: UInt64?,
                     _ state: LyricDomain.PlaybackState = .playing) -> Int64? {
            AppleEventPositionClock.positionAtReceipt(seconds: seconds, sampledUptimeMicros: sampled,
                received: observed, state: state, durationMS: 60_000)
        }
        #expect(project(59.9, receipt - 1_500_000) == 60_000)
        #expect(project(42.25, receipt - 2_000_000) == 44_250)
        #expect(project(42.25, receipt - 2_000_001) == nil)
        #expect(project(42.25, receipt + 1) == nil)
        #expect(project(42.25, nil) == nil)
        #expect(project(nil, receipt) == nil)
        #expect(project(-1, receipt) == nil)
        #expect(project(.infinity, receipt) == nil)
        #expect(project(42.25, receipt - 9_000_000, .paused) == 42_250)
    }
}
