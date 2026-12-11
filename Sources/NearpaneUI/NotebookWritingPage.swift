import Foundation

/// A viewport over the chronological document, never a stored page. A new
/// day's insertion point is the existing UTF-16 end until a real edit arrives.
struct NotebookWritingPage: Equatable {
    let start: Int
    let lineBreaks: [Int]
    let isBlank: Bool
    let refreshAt: Date?
    let blankDay: String?
}

extension SidebarNotebook {
    func writingPage(at now: Date = Date(), timeZone: TimeZone = .current) -> NotebookWritingPage {
        let projection = continuousProjection
        let end = projection.sections.last.map { NSMaxRange($0.bodyRange) } ?? 0
        guard end > 0, let latest = contents.days.last?.dateKey else {
            // Legacy text without a known date remains visible in source order.
            return .init(start: 0, lineBreaks: [], isBlank: end == 0, refreshAt: nil, blankDay: nil)
        }
        let session = writingSessionForEdit(at: now, timeZone: timeZone)
        let startsFresh = latest != session.localDayKey
        var boundaries = projection.dayBreaks
        // Install a prospective visual line break so even the first marked
        // glyph starts on today's paper. No placeholder enters NSTextStorage.
        if startsFresh, boundaries.last != end { boundaries.append(end) }
        let start = boundaries.last ?? 0
        let today = Self.localDayKey(for: now, timeZone: timeZone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let midnight = calendar.dateInterval(of: .day, for: now)?.end
        let idle = contents.writingSession.flatMap { session in
            // A backward clock correction also ends the recorded session.
            session.lastEditedAt <= now ? session.lastEditedAt.addingTimeInterval(WritingSession.idleInterval) : nil
        }
        let refresh: Date?
        if startsFresh {
            refresh = nil
        } else if today != latest {
            // Writing across midnight stays on the original day until idle.
            refresh = idle
        } else {
            refresh = midnight.map { max($0, idle ?? $0) }
        }
        return .init(start: start, lineBreaks: boundaries, isBlank: start == end, refreshAt: refresh,
                     blankDay: start == end ? today : nil)
    }
}
