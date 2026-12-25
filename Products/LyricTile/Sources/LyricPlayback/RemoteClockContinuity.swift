import Foundation
import LyricCore

/// Wall time is only used to translate an external NSDate anchor. Never let a
/// wall-clock jump turn an unchanged source anchor into a jump to the track end.
struct RemoteClockContinuity: Sendable {
    private var previousWall: TimeInterval?
    private var previousMono: LyricDomain.MonotonicStamp?
    private var lastSourceTimestamp: Int64?
    private var rejectedTimestamp: Int64?
    private var freshTimestampAfter: TimeInterval?
    private var pausedTimestamp: Int64?
    private var pausedWall: TimeInterval?

    /// A different recording or native media instance does not inherit a
    /// previous item's pause epoch. Wall-clock discontinuity is independent.
    mutating func resetPlaybackState(newRecording: Bool = false) {
        pausedTimestamp = nil; pausedWall = nil
        if newRecording { lastSourceTimestamp = nil }
    }

    mutating func invalidate(wall: Date) {
        rejectedTimestamp = lastSourceTimestamp
        freshTimestampAfter = wall.timeIntervalSince1970 - 0.1
    }
    mutating func accepts(sourceTimestampMicros: Int64?, state: LyricDomain.PlaybackState,
                          now: LyricDomain.MonotonicStamp, wall: Date,
                          confirmedNonPlayingAnchor: Bool = true) -> Bool {
        if let previousWall, let previousMono {
            if previousMono.clockDomainID != now.clockDomainID || now.nanoseconds < previousMono.nanoseconds {
                invalidate(wall: wall)
            } else {
                let monoDelta = Double(now.nanoseconds - previousMono.nanoseconds) / 1_000_000_000
                let wallDelta = wall.timeIntervalSince1970 - previousWall
                if abs(wallDelta - monoDelta) > 0.5 { invalidate(wall: wall) }
            }
        }
        previousWall = wall.timeIntervalSince1970; previousMono = now
        defer { lastSourceTimestamp = sourceTimestampMicros }
        // A paused or buffering elapsed value is valid without extrapolation.
        // Preserve its timestamp through sparse samples: a subsequent playing
        // flag/rate can arrive before the actual resumed time anchor.
        if state == .paused || state == .buffering {
            if confirmedNonPlayingAnchor || pausedWall == nil {
                pausedTimestamp = (confirmedNonPlayingAnchor ? sourceTimestampMicros : nil)
                    ?? pausedTimestamp ?? lastSourceTimestamp ?? sourceTimestampMicros
                pausedWall = wall.timeIntervalSince1970
            }
        }
        guard state == .playing else { return true }
        if let pausedWall {
            guard let sourceTimestampMicros else { return false }
            let seconds = Double(sourceTimestampMicros) / 1_000_000
            let age = wall.timeIntervalSince1970 - seconds
            // A changed anchor is evidence of a real clock update. Accept a
            // fresh one even if the paused flag lagged that timestamp briefly.
            // Never project an unchanged old pause timestamp through the full
            // pause duration, or accept a rewind to the pre-pause anchor.
            let fresh: Bool
            if let pausedTimestamp {
                fresh = (sourceTimestampMicros > pausedTimestamp &&
                         (seconds >= pausedWall - 0.1 || age <= 2)) ||
                    (sourceTimestampMicros == pausedTimestamp && age <= 0.1)
            } else { fresh = seconds >= pausedWall - 0.1 }
            guard fresh, age >= -0.1 else { return false }
        }
        if let freshTimestampAfter {
            guard let sourceTimestampMicros, sourceTimestampMicros != rejectedTimestamp else { return false }
            let seconds = Double(sourceTimestampMicros) / 1_000_000
            guard seconds >= freshTimestampAfter, seconds <= wall.timeIntervalSince1970 + 0.1 else { return false }
            self.freshTimestampAfter = nil; rejectedTimestamp = nil
        }
        resetPlaybackState()
        return true
    }
}
