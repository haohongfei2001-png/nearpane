import Foundation

/// Search the same UTF-16 document used by NSTextView. A match may span dated
/// storage blocks; blocks are not search results or independent documents.
enum NotebookTextSearch {
    struct Request: Equatable, Sendable {
        let query: String
        let revision: UInt64
    }

    static func normalizedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func ranges(in text: String, query: String, locale: Locale = .current,
                       isCancelled: () -> Bool = { false }) -> [NSRange]? {
        let term = normalizedQuery(query).replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard !term.isEmpty else { return [] }
        // Pasted CRLF and CR are one visible line break, like LF. Only
        // multiline queries need a projection. Keep the editor text intact.
        var source = text as NSString
        var collapsed: [Int] = []
        if term.contains("\n"), text.utf8.contains(13) {
            var units: [UInt16] = []
            units.reserveCapacity(source.length)
            var afterCR = false
            for unit in text.utf16 {
                if units.count.isMultiple(of: 4096), isCancelled() { return nil }
                if afterCR && unit == 10 {
                    collapsed.append(units.count)
                } else {
                    units.append(unit == 13 ? 10 : unit)
                }
                afterCR = unit == 13
            }
            source = String(decoding: units, as: UTF16.self) as NSString
        }
        // Matches arrive in order, so each removed UTF-16 unit is counted once.
        var shift = 0
        func nativeOffset(_ index: Int) -> Int {
            while shift < collapsed.count, collapsed[shift] <= index { shift += 1 }
            return index + shift
        }
        var start = 0, matches: [NSRange] = []
        while start < source.length {
            guard !isCancelled() else { return nil }
            let range = source.range(of: term,
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                range: NSRange(location: start, length: source.length - start), locale: locale)
            guard range.location != NSNotFound, range.length > 0 else { break }
            let location = nativeOffset(range.location)
            start = NSMaxRange(range)
            matches.append(NSRange(location: location, length: nativeOffset(start) - location))
        }
        return isCancelled() ? nil : matches
    }
}
