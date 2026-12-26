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

    static func ranges(in text: String, query: String, dayBreaks: [Int] = [], locale: Locale = .current,
                       isCancelled: () -> Bool = { false }) -> [NSRange]? {
        let term = normalizedQuery(query).replacingOccurrences(of: "\u{3000}", with: " ")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard !term.isEmpty else { return [] }
        // Keep ordinary searches on the stored document. For a pasted
        // multiline query also recognize the line breaks added by Copy,
        // without changing the editor's UTF-16 selection coordinates.
        let multiline = term.contains("\n")
        let original = text as NSString
        let virtual = multiline ? dayBreaks.filter {
            NotebookTextProjection.needsDaySeparator(at: $0, in: original)
        } : []
        var source = original
        var adjustments: [(index: Int, delta: Int)] = []
        if multiline, !virtual.isEmpty || text.utf8.contains(13) {
            var units: [UInt16] = []
            units.reserveCapacity(source.length + virtual.count)
            var afterCR = false
            var boundary = 0
            for (index, unit) in text.utf16.enumerated() {
                if index.isMultiple(of: 4096), isCancelled() { return nil }
                if boundary < virtual.count, virtual[boundary] == index {
                    // Multiple erased days can share the same offset.
                    while boundary < virtual.count, virtual[boundary] == index { boundary += 1 }
                    units.append(10)
                    adjustments.append((units.count, -1))
                }
                if afterCR && unit == 10 {
                    adjustments.append((units.count, 1))
                } else {
                    units.append(unit == 13 ? 10 : unit)
                }
                afterCR = unit == 13
            }
            source = String(decoding: units, as: UTF16.self) as NSString
        }
        // Foundation's width-insensitive match leaves ideographic spaces
        // distinct. A one-unit substitution preserves every native offset.
        if term.contains(" "), source.range(of: "\u{3000}").location != NSNotFound {
            source = source.replacingOccurrences(of: "\u{3000}", with: " ") as NSString
        }
        var shift = 0, next = 0
        func nativeOffset(_ index: Int) -> Int {
            while next < adjustments.count, adjustments[next].index <= index {
                shift += adjustments[next].delta
                next += 1
            }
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
        if !virtual.isEmpty {
            // A query may also cross an unseparated day boundary and include
            // a real Return elsewhere. Keep those original matches, once each.
            guard !isCancelled(), let raw = ranges(in: text, query: term, locale: locale,
                                                   isCancelled: isCancelled) else { return nil }
            if !raw.isEmpty {
                matches = Set(matches).union(raw).sorted {
                    $0.location == $1.location ? $0.length < $1.length : $0.location < $1.location
                }
            }
        }
        return isCancelled() ? nil : matches
    }
}
