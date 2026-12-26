import AppKit
import CoreText
import LyricCore
import SwiftUI

/// One shared, bounded cache keeps viewport measurement and glyph shaping in
/// agreement without re-typesetting on each playback or hover update.
@MainActor
enum LyricTextLayout {
    static let contentHeight: CGFloat = 65_536
    // The existing 5pt overflow allowance is shared symmetrically so
    // the reading axis stays exactly at the panel centre.
    static let horizontalGutter: CGFloat = 2.5
    static func textWidth(_ width: CGFloat) -> CGFloat { max(1, width - 2 * horizontalGutter) }
    static func rowX(_ origin: CGPoint) -> CGFloat { origin.x + horizontalGutter }
    private struct Key: Equatable {
        let text: String
        let fontSize: CGFloat
        let width: CGFloat
    }
    private static var cached: (key: Key, frame: CTFrame)?

    static func frame(text: String, fontSize: CGFloat, width: CGFloat) -> CTFrame {
        let key = Key(text: text, fontSize: fontSize, width: width)
        if let cached, cached.key == key { return cached.frame }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.baseWritingDirection = .natural
        let lineHeight = LyricPanelLayout.lineHeight(for: fontSize)
        style.minimumLineHeight = lineHeight; style.maximumLineHeight = lineHeight
        style.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
            .paragraphStyle: style,
            NSAttributedString.Key(rawValue: kCTForegroundColorFromContextAttributeName as String): true
        ])
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: textWidth(width), height: contentHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        cached = (key, frame)
        return frame
    }
}

/// One panel owns one gesture, even when SwiftUI replaces the glyph view at
/// a cue boundary. Inertia may continue a long line but never select a new one.
@MainActor
final class LyricWheelSession {
    enum Action: Equatable { case none, scroll(CGFloat), browse(Int) }
    private enum Owner { case idle, text, cue }
    private var owner: Owner = .idle
    private var originID: String?
    private var lastWheelTime: TimeInterval?

    func action(cueID: String, offset: CGFloat, limit: CGFloat, delta: CGFloat,
                phase: NSEvent.Phase, momentum: NSEvent.Phase,
                time: TimeInterval) -> Action {
        let mouseWheel = phase.isEmpty && momentum.isEmpty
        let freshWheel = mouseWheel && lastWheelTime.map { time - $0 >= 0.18 || time < $0 } != false
        lastWheelTime = mouseWheel ? time : nil
        if phase.contains(.began) || phase.contains(.mayBegin) || freshWheel {
            owner = .idle
            originID = cueID
        }
        if phase.contains(.cancelled) || momentum.contains(.cancelled) {
            originID = nil
            return .none
        }
        guard originID == cueID, owner != .cue, delta.isFinite, delta != 0 else { return .none }
        let target = min(limit, max(0, offset - delta))
        if target != offset {
            owner = .text
            return .scroll(target)
        }
        guard owner == .idle, momentum.isEmpty, !phase.contains(.ended),
              abs(delta) > 0.5 else { return .none }
        owner = .cue
        return .browse(delta < 0 ? 1 : -1)
    }
}

/// Native shaping is cached by text, typography and width. Only the clip mask changes per frame.
public struct LyricGlyphText: NSViewRepresentable {
    public let cue: LyricDomain.Cue
    public let anchor: LyricDomain.PlaybackAnchor?
    public let sourceAdvanceMS: Int64
    public let userAdvanceMS: Int64
    public let tokenHighlight: Bool
    public let animate: Bool
    public let fontSize: CGFloat
    public let dark: Bool
    public let browse: @MainActor (Int) -> Void
    private var session: LyricWheelSession?
    private var readingRevision: UInt64 = 0
    private var readingDocumentID: UUID?
    private var onManualScroll: (@MainActor (String) -> Void)?
    var alignsWithPanel = false

    func panelAlignment(_ enabled: Bool) -> Self {
        var copy = self
        copy.alignsWithPanel = enabled
        return copy
    }

    func sharingWheel(_ session: LyricWheelSession) -> Self {
        var copy = self
        copy.session = session
        return copy
    }

    func readingInteraction(documentID: UUID?, revision: UInt64, onScroll: @escaping @MainActor (String) -> Void) -> Self {
        var copy = self
        copy.readingDocumentID = documentID
        copy.readingRevision = revision
        copy.onManualScroll = onScroll
        return copy
    }

    public init(cue: LyricDomain.Cue, anchor: LyricDomain.PlaybackAnchor?, sourceAdvanceMS: Int64,
                userAdvanceMS: Int64, tokenHighlight: Bool, animate: Bool, fontSize: CGFloat,
                dark: Bool, browse: @escaping @MainActor (Int) -> Void) {
        self.cue = cue; self.anchor = anchor; self.sourceAdvanceMS = sourceAdvanceMS
        self.userAdvanceMS = userAdvanceMS; self.tokenHighlight = tokenHighlight
        self.animate = animate; self.fontSize = fontSize; self.dark = dark; self.browse = browse
    }
    public func makeNSView(context: Context) -> LyricGlyphView { LyricGlyphView(frame: .zero) }
    public func updateNSView(_ view: LyricGlyphView, context: Context) {
        if let session { view.wheelSession = session }
        let sum = sourceAdvanceMS.addingReportingOverflow(userAdvanceMS)
        view.configure(cue: cue, anchor: sum.overflow ? nil : anchor, advance: sum.overflow ? 0 : sum.partialValue,
                       tokenHighlight: tokenHighlight && !sum.overflow, animate: animate && !sum.overflow, fontSize: fontSize,
                       dark: dark, alignsWithPanel: alignsWithPanel, readingDocumentID: readingDocumentID, readingRevision: readingRevision,
                       onManualScroll: onManualScroll, browse: browse)
    }
    public static func dismantleNSView(_ view: LyricGlyphView, coordinator: ()) { view.stopClock() }
}

@MainActor
public final class LyricGlyphView: NSView {
    private struct GlyphBox {
        let range: NSRange
        let rect: CGRect
        let rightToLeft: Bool
        let row: Int
    }
    private struct Row {
        let line: CTLine
        let x: CGFloat
        let baseline: CGFloat
    }
    private var cue: LyricDomain.Cue?
    private var anchor: LyricDomain.PlaybackAnchor?
    private var advance: Int64 = 0
    private var usesTokens = false
    private var animate = false
    private var fontSize: CGFloat = 20
    private var dark = false
    private var alignsWithPanel = false
    private var cachedWidth: CGFloat = -1
    private var cachedHeight: CGFloat = -1
    private var rows: [Row] = []
    private var boxes: [GlyphBox] = []
    private var tokenBoxes: [String: [GlyphBox]] = [:]
    private var maskLayoutValid = true
    private var totalHeight: CGFloat = 0
    private var verticalOffset: CGFloat = 0
    private var manuallyScrolled = false
    private var readingRevision: UInt64 = 0
    private var readingDocumentID: UUID?
    private var onManualScroll: (@MainActor (String) -> Void)?
    private var drewUpcomingCue = false
    private var timer: Timer?
    private var browse: (@MainActor (Int) -> Void)?
    fileprivate var wheelSession = LyricWheelSession()
    private var thumbOpacity: CGFloat = 0
    private var thumbFade: Task<Void, Never>?
    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { false }

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    public required init?(coder: NSCoder) { return nil }

    public func configure(cue: LyricDomain.Cue, anchor: LyricDomain.PlaybackAnchor?, advance: Int64,
                          tokenHighlight: Bool, animate: Bool, fontSize: CGFloat, dark: Bool, alignsWithPanel: Bool = false,
                          readingDocumentID: UUID? = nil, readingRevision: UInt64 = 0, onManualScroll: (@MainActor (String) -> Void)? = nil,
                          browse: @escaping @MainActor (Int) -> Void) {
        let changed = self.cue != cue || self.fontSize != fontSize || self.alignsWithPanel != alignsWithPanel ||
            self.readingDocumentID != readingDocumentID
        self.alignsWithPanel = alignsWithPanel
        let clockChanged = self.usesTokens != tokenHighlight || self.animate != animate ||
            (tokenHighlight && (self.anchor != anchor || self.advance != advance))
        let returned = self.readingRevision != readingRevision
        let redraw = changed || returned || clockChanged || self.dark != dark
        self.cue = cue; self.anchor = anchor; self.advance = advance
        self.usesTokens = tokenHighlight; self.animate = animate; self.fontSize = fontSize
        self.dark = dark; self.browse = browse
        self.readingDocumentID = readingDocumentID; self.readingRevision = readingRevision; self.onManualScroll = onManualScroll
        if changed || returned {
            verticalOffset = 0; manuallyScrolled = false
            thumbFade?.cancel(); thumbOpacity = 0
        }
        if changed {
            cachedWidth = -1
            setAccessibilityLabel(cue.text)
        }
        let upcoming = cue.sourceStartMS.flatMap { start in lookup().map { $0 < start } } ?? false
        if redraw || upcoming != drewUpcomingCue { needsDisplay = true }
        if changed || clockChanged { scheduleClock() }
    }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { thumbFade?.cancel(); thumbOpacity = 0 }
        scheduleClock()
    }
    public override func layout() {
        super.layout()
        let widthChanged = abs(cachedWidth - bounds.width) > 0.5
        if widthChanged { rebuildLayout() }
        if widthChanged || abs(cachedHeight - bounds.height) > 0.5 {
            cachedHeight = bounds.height
            verticalOffset = min(verticalOffset, max(0, totalHeight - viewportHeight))
            needsDisplay = true
        }
        toolTip = totalHeight > viewportHeight + 0.5 ? cue?.text : nil
    }
    public func stopClock() { timer?.invalidate(); timer = nil }

    private var lineHeight: CGFloat { LyricPanelLayout.lineHeight(for: fontSize) }
    /// Short lines sit in the middle of the lyric band. Longer cues expose whole
    /// rows at rest, while the existing native scroll gesture can reveal the rest.
    private var viewportHeight: CGFloat {
        min(totalHeight, max(lineHeight, floor(bounds.height / lineHeight) * lineHeight), bounds.height)
    }

    private func rebuildLayout() {
        cachedWidth = bounds.width
        rows = []; boxes = []; tokenBoxes = [:]; totalHeight = 0; maskLayoutValid = true
        guard let cue, bounds.width > 1, !cue.text.isEmpty else { return }
        let contentHeight = LyricTextLayout.contentHeight
        let frame = LyricTextLayout.frame(text: cue.text, fontSize: fontSize, width: bounds.width)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        if !origins.isEmpty { CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins) }
        for (rowIndex, line) in lines.enumerated() {
            let origin = origins[rowIndex]
            let baseline = contentHeight - origin.y
            // Glyphs and the per-token highlight mask must share one origin.
            let x = alignsWithPanel ? LyricTextLayout.horizontalGutter : LyricTextLayout.rowX(origin)
            rows.append(Row(line: line, x: x, baseline: baseline))
            let runs = CTLineGetGlyphRuns(line) as! [CTRun]
            for run in runs {
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }
                var positions = Array(repeating: CGPoint.zero, count: count)
                var advances = Array(repeating: CGSize.zero, count: count)
                var indices = Array(repeating: CFIndex(0), count: count)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
                CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
                let runRange = CTRunGetStringRange(run)
                let runEnd = runRange.location + runRange.length
                let boundaries = Array(Set(indices.filter { $0 >= 0 } + [runEnd])).sorted()
                let rtl = CTRunGetStatus(run).contains(.rightToLeft)
                var ascent: CGFloat = 0, descent: CGFloat = 0
                _ = CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &ascent, &descent, nil)
                // Merge a cluster's glyphs, including combining marks, before masking.
                var clusters: [Int: CGRect] = [:]
                for index in 0..<count where indices[index] >= 0 {
                    let width = max(1, abs(advances[index].width))
                    let rect = CGRect(x: x + positions[index].x, y: baseline - ascent,
                                      width: width, height: ascent + descent)
                    clusters[indices[index]] = clusters[indices[index]].map { $0.union(rect) } ?? rect
                }
                for (index, rect) in clusters {
                    let end = boundaries.first(where: { $0 > index }) ?? runEnd
                    guard end > index else { continue }
                    boxes.append(GlyphBox(range: NSRange(location: index, length: end - index), rect: rect,
                                          rightToLeft: rtl, row: rowIndex))
                }
            }
        }
        totalHeight = CGFloat(rows.count) * lineHeight
        toolTip = totalHeight > viewportHeight + 0.5 ? cue.text : nil
        let text = cue.text as NSString
        for token in cue.tokens {
            let range = NSRange(location: token.rangeInCue.location, length: token.rangeInCue.length)
            guard range.location >= 0, range.length > 0, range.location <= text.length,
                  range.length <= text.length - range.location,
                  text.rangeOfComposedCharacterSequences(for: range) == range else { maskLayoutValid = false; continue }
            // Preserve native ligature/RTL shaping; never rebuild a word as disconnected Characters.
            tokenBoxes[token.id] = boxes.filter { NSIntersectionRange($0.range, range).length > 0 }
                .sorted { $0.range.location == $1.range.location ? $0.row < $1.row : $0.range.location < $1.range.location }
            // A timing boundary cutting through an indivisible shaped ligature has no reliable
            // caret geometry here. Keep the native line readable rather than highlight wrong glyphs.
            if tokenBoxes[token.id]?.contains(where: { NSIntersectionRange($0.range, range).length < $0.range.length }) == true {
                maskLayoutValid = false
            }
        }
    }

    private func lookup() -> Int64? {
        guard let anchor, let position = anchor.positionMS,
              anchor.quality != .unavailable, anchor.quality != .stale else { return nil }
        let now = PlaybackClock.now()
        guard now.clockDomainID == anchor.observedAt.clockDomainID,
              now.nanoseconds >= anchor.observedAt.nanoseconds else { return nil }
        let elapsed = Double(now.nanoseconds - anchor.observedAt.nanoseconds) / 1_000_000
        guard anchor.state != .unknown, anchor.playbackRate.isFinite,
              anchor.state != .playing || elapsed <= 15_000 else { return nil }
        let value = Double(position) + (anchor.state == .playing ? elapsed * max(0, anchor.playbackRate) : 0) + Double(advance)
        guard value.isFinite, value > Double(Int64.min), value < Double(Int64.max) else { return nil }
        return Int64(value)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if cachedWidth != bounds.width { rebuildLayout() }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let time = lookup()
        let highlightTokens = usesTokens && maskLayoutValid
        if highlightTokens, !manuallyScrolled, let time, let cue,
           let active = cue.tokens.last(where: { $0.sourceStartMS <= time }),
           let row = tokenBoxes[active.id]?.first?.row {
            verticalOffset = min(max(0, totalHeight - viewportHeight), CGFloat(max(0, row - (viewportHeight >= 2 * lineHeight ? 1 : 0))) * lineHeight)
        }
        verticalOffset = min(verticalOffset, max(0, totalHeight - viewportHeight))
        let inset = max(0, (bounds.height - viewportHeight) / 2)
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: inset, width: bounds.width, height: viewportHeight))
        context.translateBy(x: 0, y: inset - verticalOffset)
        let upcoming = cue?.sourceStartMS.flatMap { start in time.map { $0 < start } } ?? false
        drewUpcomingCue = upcoming
        drawRows(context, color: highlightTokens || upcoming ? LyricPalette.secondary(dark: dark) : LyricPalette.primary(dark: dark))
        if highlightTokens, let time, let cue {
            var mask: [CGRect] = []
            for token in cue.tokens where time >= token.sourceStartMS {
                guard let fragments = tokenBoxes[token.id] else { continue }
                let progress: Double
                if let end = token.sourceEndMS, end > token.sourceStartMS {
                    progress = min(1, max(0, Double(time - token.sourceStartMS) / Double(end - token.sourceStartMS)))
                } else {
                    // Known onset, unknown end: discrete activation, never fabricated word duration.
                    progress = 1
                }
                var remaining = fragments.reduce(CGFloat(0)) { $0 + $1.rect.width } * CGFloat(progress)
                for fragment in fragments {
                    let width = min(fragment.rect.width, max(0, remaining))
                    if width > 0 {
                        var rect = fragment.rect
                        if fragment.rightToLeft { rect.origin.x += rect.width - width }
                        rect.size.width = width
                        mask.append(rect)
                    }
                    remaining -= fragment.rect.width
                }
            }
            if !mask.isEmpty {
                context.saveGState(); context.clip(to: mask)
                drawRows(context, color: LyricPalette.primary(dark: dark))
                context.restoreGState()
            }
        }
        context.restoreGState()
        // Native overflow affordance, outside the shaped text area. It reports
        // real scroll geometry rather than adding fabricated lyric characters.
        if thumbOpacity > 0, totalHeight > viewportHeight + 0.5, viewportHeight > 0 {
            let thumb = min(viewportHeight, max(8, viewportHeight * viewportHeight / totalHeight))
            let fraction = verticalOffset / (totalHeight - viewportHeight)
            let rect = CGRect(x: bounds.maxX - 2.5,
                              y: inset + (viewportHeight - thumb) * fraction,
                              width: 2, height: thumb)
            context.setFillColor(NSColor.white.withAlphaComponent(thumbOpacity * (dark ? 0.55 : 0.95)).cgColor)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 1, cornerHeight: 1, transform: nil))
            context.fillPath()
        }
    }
    private func drawRows(_ context: CGContext, color: NSColor) {
        context.setFillColor(color.cgColor)
        for row in rows where row.baseline >= verticalOffset - lineHeight && row.baseline < verticalOffset + viewportHeight + lineHeight {
            context.saveGState()
            context.translateBy(x: row.x, y: row.baseline)
            context.scaleBy(x: 1, y: -1)
            context.textMatrix = .identity; context.textPosition = .zero
            CTLineDraw(row.line, context)
            context.restoreGState()
        }
    }
    private func scheduleClock() {
        stopClock()
        guard animate, usesTokens, maskLayoutValid, window != nil, !isHiddenOrHasHiddenAncestor,
              let cue, let time = lookup() else { return }
        let active = cue.tokens.contains { token in
            guard let end = token.sourceEndMS else { return false }
            return time >= token.sourceStartMS && time < end
        }
        let interval: TimeInterval
        if active { interval = 1 / (ProcessInfo.processInfo.isLowPowerModeEnabled ? 30.0 : 60.0) }
        else if let start = cue.tokens.map(\.sourceStartMS).filter({ $0 > time }).min() {
            interval = min(2, max(0.008, (Double(start) - Double(time)) / 1000))
        } else { return }
        let timer = Timer(timeInterval: interval, target: self, selector: #selector(clockTick), userInfo: nil, repeats: false)
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    @objc private func clockTick() { needsDisplay = true; scheduleClock() }
    private func flashThumb() {
        thumbFade?.cancel()
        thumbOpacity = 1
        thumbFade = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(430))
                let steps = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 8
                for index in 1...steps {
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.thumbOpacity = 1 - CGFloat(index) / CGFloat(steps)
                    self.needsDisplay = true
                    if index < steps { try await Task.sleep(for: .milliseconds(16)) }
                }
            } catch { return }
        }
    }

    #if DEBUG
    var verificationFontSize: CGFloat { fontSize }
    var verificationScrollOffset: CGFloat { verticalOffset }
    var verificationManuallyScrolled: Bool { manuallyScrolled }
    #endif
    public override func scrollWheel(with event: NSEvent) {
        guard let cue else { return }
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : lineHeight)
        let wheelIdentity = (readingDocumentID?.uuidString ?? "") + ":" + cue.id
        let action = wheelSession.action(cueID: wheelIdentity, offset: verticalOffset,
            limit: max(0, totalHeight - viewportHeight), delta: delta,
            phase: event.phase, momentum: event.momentumPhase, time: event.timestamp)
        switch action {
        case .none: break
        case let .scroll(offset):
            verticalOffset = offset
            manuallyScrolled = true
            onManualScroll?(cue.id)
            flashThumb()
            needsDisplay = true
        case let .browse(direction):
            browse?(direction)
        }
    }
}
