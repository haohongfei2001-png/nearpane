import Foundation
import NaturalLanguage

/// The user's reading preference, independent of the source's stored text.
public enum LyricChineseScript: String, Codable, CaseIterable, Sendable {
    case simplified
    case original
}

public enum LyricScriptPresentation {
    /// A display projection only. Source documents, hashes, saved bindings and
    /// timing adjustments never pass through this transformation.
    public static func lanes(_ lanes: [LyricDomain.Lane], script: LyricChineseScript) -> [LyricDomain.Lane] {
        guard script == .simplified else { return lanes }
        return lanes.map { lane in
            guard isChinese(lane) else { return lane }
            return .init(id: lane.id, kind: lane.kind, languageBCP47: lane.languageBCP47,
                         cues: lane.cues.map(simplify))
        }
    }

    private static func isChinese(_ lane: LyricDomain.Lane) -> Bool {
        // Pronunciation annotations are not a second authored lyric line.
        guard lane.kind != .romanization, lane.kind != .ruby else { return false }
        let tag = lane.languageBCP47.flatMap {
            $0.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").first.map(String.init)
        }
        if let tag, !["und", "mul", "zxx"].contains(tag) {
            return ["zh", "cmn", "yue", "wuu", "nan", "hak", "gan", "hsn", "lzh"].contains(tag)
        }
        // LRC/plain lyrics rarely declare a language. Identify Chinese from
        // the words, not the player's region, title, artist name or app locale.
        var sample = ""
        for cue in lane.cues.prefix(120) {
            sample += String(cue.text.prefix(max(0, 8192 - sample.count))) + "\n"
            if sample.count >= 8192 { break }
        }
        guard LyricMatcher.containsHan(sample) else { return false }
        // Unlabelled Japanese and Korean words must not be rewritten as
        // Chinese even if their text contains borrowed Han characters.
        guard !sample.unicodeScalars.contains(where: { scalar in
            (0x3040...0x30FF).contains(scalar.value) || (0x31F0...0x31FF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value) || (0x1100...0x11FF).contains(scalar.value)
                || (0xFF66...0xFF9F).contains(scalar.value)
        }) else { return false }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        if recognizer.dominantLanguage == .simplifiedChinese || recognizer.dominantLanguage == .traditionalChinese {
            return true
        }
        // Bilingual lyrics may be dominated by English; strong Chinese
        // evidence within a mixed text may still justify a script projection.
        let probabilities = recognizer.languageHypotheses(withMaximum: 5)
        if (probabilities[.simplifiedChinese] ?? 0) + (probabilities[.traditionalChinese] ?? 0) >= 0.5 {
            return true
        }
        // English verses may outweigh a Chinese chorus. Keep whole lines for
        // context, and never infer the script from an isolated name or credit.
        let lines = sample.split(whereSeparator: { $0.isNewline })
        let hanLines = lines.filter { LyricMatcher.containsHan(String($0)) }
        guard hanLines.count < lines.count else { return false }
        let excerpt = hanLines.joined(separator: "\n")
        guard excerpt.lazy.filter({ LyricMatcher.containsHan(String($0)) }).prefix(8).count == 8 else {
            return false
        }
        recognizer.reset()
        recognizer.processString(excerpt)
        let languages = recognizer.languageHypotheses(withMaximum: 5)
        return (languages[.simplifiedChinese] ?? 0) + (languages[.traditionalChinese] ?? 0) >= 0.9
    }

    private static func simplify(_ cue: LyricDomain.Cue) -> LyricDomain.Cue {
        guard LyricMatcher.containsHan(cue.text),
              let converted = cue.text.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"),
                                                           reverse: false),
              converted != cue.text else { return cue }
        let tokens = remapTokens(cue.tokens, original: cue.text, converted: converted)
        return .init(id: cue.id, text: converted, sourceStartMS: cue.sourceStartMS,
                     sourceEndMS: cue.sourceEndMS, tokens: tokens, linkedCueID: cue.linkedCueID,
                     agentID: cue.agentID)
    }

    private static func boundaries(_ text: String) -> [Int] {
        var offset = 0
        var values = [0]
        for grapheme in text {
            offset += String(grapheme).utf16.count
            values.append(offset)
        }
        return values
    }

    private static func remapTokens(_ tokens: [LyricDomain.Token], original: String,
                                    converted: String) -> [LyricDomain.Token] {
        guard !tokens.isEmpty else { return [] }
        let source = boundaries(original), target = boundaries(converted)
        // If a source grapheme cannot be mapped to exactly one displayed
        // grapheme, show the simplified line without potentially wrong
        // per-word highlighting. Line timing is still preserved.
        guard source.count == target.count else { return [] }
        let offsets = Dictionary(uniqueKeysWithValues: zip(source, target))
        var result: [LyricDomain.Token] = []
        for token in tokens {
            let span = token.rangeInCue
            let end = span.location.addingReportingOverflow(span.length)
            guard span.location >= 0, span.length > 0, !end.overflow,
                  let start = offsets[span.location], let finish = offsets[end.partialValue], finish > start,
                  let range = Range(NSRange(location: start, length: finish - start), in: converted) else { return [] }
            result.append(.init(id: token.id, text: String(converted[range]),
                                rangeInCue: .init(location: start, length: finish - start),
                                sourceStartMS: token.sourceStartMS, sourceEndMS: token.sourceEndMS))
        }
        return result
    }
}
