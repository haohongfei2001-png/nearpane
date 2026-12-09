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
        let term = normalizedQuery(query)
        guard !term.isEmpty else { return [] }
        let source = text as NSString
        var start = 0, matches: [NSRange] = []
        while start < source.length {
            guard !isCancelled() else { return nil }
            let range = source.range(of: term,
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                range: NSRange(location: start, length: source.length - start), locale: locale)
            guard range.location != NSNotFound, range.length > 0 else { break }
            matches.append(range)
            start = NSMaxRange(range)
        }
        return isCancelled() ? nil : matches
    }
}
