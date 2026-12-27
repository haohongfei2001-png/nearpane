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
    static let headerHeight: CGFloat = 34
    static let transportHeight: CGFloat = 30
    static let progressGap: CGFloat = 5
    static let progressHeight: CGFloat = 14
    static let controlReadingGutter: CGFloat = 4
    // Keep the header, a full large-text line and the transport at their
    // original sizes. Only the outer insets yield on a two-key (124pt) rail.
    private static let minimumInnerHeight = headerHeight + transportHeight
        + progressGap + progressHeight + lineHeight(for: 22)
    private static let minimumInset: CGFloat = 6
    public static let minimumReadingHeight = minimumInnerHeight + 2 * minimumInset
    public static let maximumHeight: CGFloat = lyricsHeight

    static func verticalInset(for height: CGFloat) -> CGFloat {
        min(12, max(minimumInset, (height - minimumInnerHeight) / 2))
    }

    static func currentLineFontSize(width: CGFloat, largeText: Bool) -> CGFloat {
        if largeText { return 22 }
        return width <= 184 ? 18 : 20
    }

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
        let innerHeight = max(0, height - 2 * verticalInset(for: height))
        // Share the current line's centre across hover and rest. The 16pt
        // secondary line is part of the resting stack only.
        let preferred: CGFloat = hasSupplement ? -8 : 0
        let bottom = transportHeight + progressGap + progressHeight
        let room = max(0, innerHeight - headerHeight - bottom)
        let controlRows = min(2, requiredRows, max(1, Int(room / row)))
        let controlViewport = row * CGFloat(controlRows)
        let gutter = min(controlReadingGutter, max(0, (room - controlViewport) / 2))
        let topLimit = headerHeight + controlViewport / 2 - innerHeight / 2 + gutter
        let bottomLimit = innerHeight / 2 - bottom - controlViewport / 2 - gutter
        let center = max(topLimit, min(preferred, bottomLimit))
        if controlsVisible {
            return ReadingLayout(contextRadius: 0, viewportHeight: controlViewport, spacing: 0, centerOffset: center)
        }
        let longCue = requiredRows > 2
        let spacing: CGFloat = longCue ? 6 : requiredRows > 1 ? 5 : hasSupplement ? 9 : 11
        let available = innerHeight - (hasSupplement ? 16 : 0)
        let nearby = 40 + 2 * spacing
        let readingRows = max(1, min(4, requiredRows, Int((available - nearby) / row)))
        let viewport = row * CGFloat(readingRows)
        let roomForDistantCues = available >= viewport + nearby + 32 + 2 * spacing
        let distant = !longCue && roomForDistantCues
        let spaceUsed = viewport + nearby + (distant ? 32 + 2 * spacing : 0)
        let slack = max(0, (available - spaceUsed) / 2)
        // Preserve whole context rows if a long cue changes its viewport.
        let shift = readingRows == controlRows ? center - preferred : 0
        return ReadingLayout(contextRadius: distant ? 2 : 1, viewportHeight: viewport,
                             spacing: spacing, centerOffset: min(slack, max(-slack, shift)))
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
