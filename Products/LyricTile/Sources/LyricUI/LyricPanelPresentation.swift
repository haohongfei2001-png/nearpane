import AppKit
import CoreText
import LyricCore
import LyricPlayback

public enum LyricPanelContent: Equatable, Sendable {
    case lyrics, compact
}

public enum LyricPanelLayout {
    public static let lyricsHeight: CGFloat = 192
    public static let compactHeight: CGFloat = 104
    static let verticalInset: CGFloat = 12
    static let headerHeight: CGFloat = 34
    static let transportHeight: CGFloat = 30
    static let progressGap: CGFloat = 5
    static let progressHeight: CGFloat = 14
    static let controlReadingGutter: CGFloat = 4
    // The native controls and one complete large-font cue need 136 pt.
    // The Host's shared 144pt board has eight additional points for the
    // breathing-space gutter. A fractional or manually reduced height
    // must not revive an offscreen 160pt canvas and clip its final row.
    public static let minimumReadingHeight: CGFloat =
        2 * verticalInset + headerHeight + transportHeight + progressGap
        + progressHeight + lineHeight(for: 22)
    public static let maximumHeight: CGFloat = lyricsHeight

    static func lineHeight(for fontSize: CGFloat) -> CGFloat {
        fontSize >= 22 ? 29 : fontSize <= 18 ? 25 : 27
    }

    struct ReadingLayout {
        let contextRadius: Int
        let viewportHeight: CGFloat
        let spacing: CGFloat
        let centerOffset: CGFloat
    }

    /// Spend the fixed surface on the current cue before distant context.
    /// Measuring the same CoreText frame used by the native view also handles
    /// explicit line breaks, word wrapping and composed/RTL text consistently.
    @MainActor static func readingLayout(for text: String?, fontSize: CGFloat,
                                         availableWidth: CGFloat, hasSupplement: Bool,
                                         controlsVisible: Bool, height: CGFloat = lyricsHeight) -> ReadingLayout {
        let row = lineHeight(for: fontSize)
        let requiredRows: Int
        if let text, !text.isEmpty {
            let frame = LyricTextLayout.frame(text: text, fontSize: fontSize, width: availableWidth)
            requiredRows = max(1, CFArrayGetCount(CTFrameGetLines(frame)))
        } else { requiredRows = 1 }
        let innerHeight = max(0, height - 2 * verticalInset)
        if controlsVisible {
            // Reserve the actual top and bottom controls, not an offscreen
            // 192pt canvas. Only whole text rows may occupy the space between.
            let bottom = transportHeight + progressGap + progressHeight
            let room = max(0, innerHeight - headerHeight - bottom)
            let count = min(2, requiredRows, max(1, Int(room / row)))
            let viewport = row * CGFloat(count)
            // Retain the reading centre whenever it clears both control rows.
            // Give the one complete cue room to breathe. Retain the wider
            // board's reading center whenever both control rows clear it.
            let gutter = min(controlReadingGutter, max(0, (room - viewport) / 2))
            let topLimit = headerHeight + viewport / 2 - innerHeight / 2 + gutter
            let bottomLimit = innerHeight / 2 - bottom - viewport / 2 - gutter
            let preferred: CGFloat = hasSupplement ? -8 : 0
            return ReadingLayout(contextRadius: 0, viewportHeight: viewport, spacing: 0,
                                 centerOffset: max(topLimit, min(preferred, bottomLimit)))
        }
        let longCue = requiredRows > 2
        let spacing: CGFloat = longCue ? 6 : requiredRows > 1 ? 5 : hasSupplement ? 9 : 11
        let available = innerHeight - (hasSupplement ? 16 : 0)
        let nearby = 40 + 2 * spacing
        let readingRows = max(1, min(4, requiredRows, Int((available - nearby) / row)))
        let viewport = row * CGFloat(readingRows)
        let roomForDistantCues = available >= viewport + nearby + 32 + 2 * spacing
        return ReadingLayout(contextRadius: !longCue && roomForDistantCues ? 2 : 1,
                             viewportHeight: viewport, spacing: spacing, centerOffset: 0)
    }
}

@MainActor
extension LyricAppModel {
    public var isRetainingPausedSurface: Bool {
        snapshot.state == .paused && pausedPanelContent != nil
            && (panelInteractionActive || songMenuIsOpen || seekPreviewMS != nil)
    }

    public var panelContent: LyricPanelContent {
        if isRetainingPausedSurface, let pausedPanelContent { return pausedPanelContent }
        if frame.phase == .interlude { return .lyrics }
        if currentCue != nil,
           browsedCueIndex != nil || [.syncedLine, .syncedToken, .plainText].contains(frame.phase) {
            return .lyrics
        }
        return .compact
    }
}

/// The playback controller owns the lifetime of a valid media session. A pause,
/// pointer exit, hidden Host surface or temporarily missing clock is not an exit.
/// Process termination clears the selection at the playback boundary; only then
/// does the lyric slot disappear. The legacy arguments remain source-compatible.
public struct LyricPanelVisibilityPolicy {
    public init() {}

    public mutating func shouldPresent(_ snapshot: PlaybackSnapshot, wasVisible: Bool,
                                      isInteracting: Bool) -> Bool {
        snapshot.player != nil && snapshot.selection != nil
    }
}
