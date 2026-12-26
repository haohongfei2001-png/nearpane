import Foundation

public struct LyricMatcher: LyricMatching {
    public init() {}

    public func evidence(for candidate: LyricDomain.RecordingIdentity,
                         against recording: LyricDomain.RecordingIdentity) -> LyricDomain.MatchEvidence {
        let leftTitle = candidate.title.map(Self.identityText).flatMap { $0.isEmpty ? nil : $0 }
        let rightTitle = recording.title.map(Self.identityText).flatMap { $0.isEmpty ? nil : $0 }
        let candidateArtistNames = Self.artistNames(candidate.artists)
        let targetArtistNames = Self.artistNames(recording.artists)
        let candidateArtists = Set(candidateArtistNames)
        let targetArtists = Set(targetArtistNames)
        let artistKnown = !candidateArtists.isEmpty && !targetArtists.isEmpty
        let aliasMBID = candidateArtistNames.first.flatMap { candidate in
            targetArtistNames.first.flatMap { target in Self.verifiedArtistAlias(candidate, target) }
        }
        let soundtrackEdition = Self.verifiedSoundtrackEdition(candidate, recording)
        let artistMatch = artistKnown
            ? (candidateArtistNames.first == targetArtistNames.first || aliasMBID != nil || soundtrackEdition) : nil
        let primaryConflict = artistKnown && candidateArtists.isDisjoint(with: targetArtists)
            && aliasMBID == nil && !soundtrackEdition
        // A missing guest credit can be incomplete catalogue metadata.
        // Two explicitly different guest lists are evidence of different
        // performances, even when title, lead artist and duration agree.
        // Preserve the authored artist order; a reordered lead is not
        // silently treated as the same recording.
        let candidateGuests = Self.guestCredits(candidateArtistNames, title: candidate.title)
        let targetGuests = Self.guestCredits(targetArtistNames, title: recording.title)
        let collaborationConflict = artistMatch == true && !candidateGuests.isEmpty && !targetGuests.isEmpty
            && !candidateGuests.isSubset(of: targetGuests) && !targetGuests.isSubset(of: candidateGuests)
        let titleSimilarity = leftTitle.flatMap { left in rightTitle.map { right in
            if soundtrackEdition { return 1.0 }
            if left != right, let lhs = localizedEdition(candidate.title),
               let rhs = localizedEdition(recording.title), lhs == rhs { return 1.0 }
            // Some players keep a guest in the title while a catalogue
            // moves it into artist credits. Never collapse two different guests.
            if let credit = Self.feature(recording.title), Self.identityText(credit.base) == left,
               Self.featureBase(candidate.title) == nil {
                let guests = Set(candidateArtistNames.dropFirst().map(Self.guestKey))
                if credit.guests.isSubset(of: guests) || (guests.isEmpty && Self.sameAlbumAndTime(candidate, recording)) {
                    return 1.0
                }
            }
            // The same representation difference also occurs in the other
            // direction: the catalogue can put the guest in its title while
            // the player reports the guest in an artist field.
            if let credit = Self.feature(candidate.title), Self.identityText(credit.base) == right,
               Self.featureBase(recording.title) == nil {
                let guests = Set(targetArtistNames.dropFirst().map(Self.guestKey))
                if credit.guests.isSubset(of: guests) || (guests.isEmpty && Self.sameAlbumAndTime(candidate, recording)) {
                    return 1.0
                }
            }
            return similarity(left, right)
        } }
        let albumMatch: Bool? = {
            guard let left = candidate.album, let right = recording.album,
                  !left.isEmpty, !right.isEmpty else { return nil }
            let lhs = Self.identityText(left), rhs = Self.identityText(right)
            guard !lhs.isEmpty, !rhs.isEmpty else { return nil }
            return lhs == rhs
        }()
        let exactID = candidate.platformIDs.contains { left in
            recording.platformIDs.contains { right in
                left.namespace == right.namespace && left.value == right.value && !left.value.isEmpty
                    && (left.storefront == nil || right.storefront == nil || left.storefront == right.storefront)
            }
        }
        let candidateVersions = versionMarkers(candidate)
        let recordingVersions = versionMarkers(recording)
        let versionConflict = candidateVersions != recordingVersions
        let delta: Int64? = {
            guard let left = candidate.durationMS, let right = recording.durationMS,
                  left >= 0, right >= 0 else { return nil }
            return left >= right ? left - right : right - left
        }()
        var reasons: [String] = []
        if exactID { reasons.append("exact_namespaced_id") }
        if soundtrackEdition { reasons.append("exact_film_promotion_same_full_edition") }
        if let aliasMBID { reasons.append("verified_artist_alias:" + aliasMBID) }
        if candidate.isrc?.uppercased() == recording.isrc?.uppercased(),
           let isrc = candidate.isrc, !isrc.isEmpty { reasons.append("same_isrc") }
        if versionConflict { reasons.append("version_markers_differ") }
        if primaryConflict { reasons.append("main_artist_conflict") }
        if collaborationConflict { reasons.append("collaboration_credit_conflict") }
        if delta == nil { reasons.append("duration_unknown") }
        return .init(exactProviderIdentity: exactID, titleSimilarity: titleSimilarity,
                     mainArtistMatch: artistMatch, albumMatch: albumMatch,
                     mainArtistConflict: primaryConflict, versionConflict: versionConflict,
                     durationDeltaMS: delta, reasons: reasons)
    }

    public func mayAutomaticallyAccept(_ evidence: LyricDomain.MatchEvidence) -> Bool {
        guard !evidence.versionConflict, !evidence.mainArtistConflict,
              !evidence.reasons.contains("collaboration_credit_conflict") else { return false }
        // IDs support identity, but do not override an incompatible recording duration or title.
        if let delta = evidence.durationDeltaMS, delta > 5_000 { return false }
        // A verified artist alias identifies an artist, not a recording.
        // Cross-name matches need exact title, compatible edition, and
        // album + strict duration or an independent recording ID/ISRC.
        // Do not silently accept a contradictory album or timing.
        if evidence.reasons.contains(where: { $0.hasPrefix("verified_artist_alias:") }) {
            guard evidence.titleSimilarity == 1, evidence.mainArtistMatch == true,
                  evidence.albumMatch != false,
                  evidence.durationDeltaMS.map({ $0 <= 2_000 }) ?? true else { return false }
            if evidence.exactProviderIdentity || evidence.reasons.contains("same_isrc") { return true }
            return evidence.albumMatch == true && evidence.durationDeltaMS != nil
        }
        if evidence.exactProviderIdentity {
            return evidence.titleSimilarity.map { $0 == 1 } ?? true
        }
        guard evidence.titleSimilarity == 1, evidence.mainArtistMatch == true,
              let delta = evidence.durationDeltaMS else { return false }
        if delta <= 2_000 { return true }
        return delta <= 5_000 && evidence.albumMatch == true && evidence.reasons.contains("same_isrc")
    }

    /// Metadata can vary in script between the playback platform and the lyric
    /// catalogue. Keep this comparison separate from the stored display text.
    public static func containsHan(_ value: String) -> Bool {
        value.unicodeScalars.contains {
            (0x3400...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value)
                || (0x20000...0x323AF).contains($0.value)
        }
    }

    /// Packaging text is weaker than an actual album match. Use it only
    /// after normal acceptance, never to establish artist or edition identity.
    public func albumTieBreaker(_ choices: [LyricDomain.Candidate]) -> LyricDomain.Candidate? {
        guard choices.count > 1, let first = choices.first,
              let album = first.request.selection.recording.album,
              choices.allSatisfy({ $0.request == first.request && $0.evidence.albumMatch != true
                  && mayAutomaticallyAccept($0.evidence) }) else { return nil }
        let original = Self.identityText(album)
        let base: String
        if let suffix = album.range(of: #"\s+[-–—]\s*(?:EP|Single)\s*$"#, options: [.regularExpression, .caseInsensitive]) {
            base = Self.identityText(String(album[..<suffix.lowerBound]))
        } else if let suffix = album.range(of: #"\s*[(（](19|20)[0-9]{2}\s*新歌\s*[+＋]\s*精[選选][)）]\s*$"#,
                                           options: .regularExpression) {
            base = Self.identityText(String(album[..<suffix.lowerBound]))
        } else if let artist = Self.artistNames(first.request.selection.recording.artists).first,
                  Self.containsHan(artist), original == artist + "单曲合辑" {
            base = artist + "单曲集"
        } else if original.hasSuffix("同名专辑"),
                  let artist = Self.artistNames(first.request.selection.recording.artists).first,
                  Self.containsHan(artist), original.hasPrefix(artist) {
            base = String(original.dropFirst(artist.count).dropLast(4)).trimmingCharacters(in: .whitespaces)
        } else { return nil }
        guard base.count >= 2, base != original else { return nil }
        let matches = choices.filter {
            guard let name = $0.recording.album, $0.evidence.titleSimilarity == 1,
                  $0.evidence.mainArtistMatch == true, let delta = $0.evidence.durationDeltaMS,
                  delta <= 1_000 else { return false }
            return Self.identityText(name) == base
        }
        return matches.count == 1 ? matches.first : nil
    }

    /// Search shorter only when there is an explicit full studio edition of a
    /// named film promotion. Candidate identity continues to use the full title.
    public static func soundtrackSearchBase(_ title: String?) -> String? {
        soundtrackTitle(title)?.base
    }

    private static func soundtrackTitle(_ title: String?) -> (base: String, film: String)? {
        guard let title, containsHan(title) else { return nil }
        let value = title.precomposedStringWithCanonicalMapping
            .folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasSuffix("]"), value.contains("《") else { return nil }
        let pattern = #"^([^(){}\[\]《》]+?)\s*\((?:電影|电影)《([^《》]+)》(推廣曲|推广曲)\)\s*\[(?:正式版|完整版)\]$"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let base = Range(match.range(at: 1), in: value), let film = Range(match.range(at: 2), in: value)
        else { return nil }
        let baseText = value[base].trimmingCharacters(in: .whitespaces)
        let filmKey = identityText(String(value[film]))
        guard !identityText(baseText).isEmpty, !filmKey.isEmpty else { return nil }
        return (baseText, filmKey)
    }

    private static func filmArtist(_ value: [String]) -> String? {
        guard value.count == 1, let raw = value.first else { return nil }
        let text = raw.folding(options: .widthInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(\p{Han}{2,16})(?:\s+\([\p{Latin}][\p{Latin} .'-]{1,39}\))?$"#
        guard let rule = try? NSRegularExpression(pattern: pattern),
              let match = rule.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let name = Range(match.range(at: 1), in: text) else { return nil }
        return identityText(String(text[name]))
    }

    private static func verifiedSoundtrackEdition(_ a: LyricDomain.RecordingIdentity,
                                                  _ b: LyricDomain.RecordingIdentity) -> Bool {
        guard let lhs = soundtrackTitle(a.title), let rhs = soundtrackTitle(b.title),
              identityText(lhs.base) == identityText(rhs.base), lhs.film == rhs.film,
              let artist = filmArtist(a.artists), filmArtist(b.artists) == artist,
              let albumA = a.album, let albumB = b.album,
              let durationA = a.durationMS, let durationB = b.durationMS,
              durationA > 0, durationB > 0, abs(durationA - durationB) <= 750
        else { return false }
        func singleAlbum(_ text: String) -> String {
            identityText(text.replacingOccurrences(of: #"\s+[-–—]\s+Single\s*$"#, with: "",
                options: [.regularExpression, .caseInsensitive]))
        }
        let album = singleAlbum(albumA)
        return !album.isEmpty && album == singleAlbum(albumB)
    }

    private static func sameAlbumAndTime(_ a: LyricDomain.RecordingIdentity, _ b: LyricDomain.RecordingIdentity) -> Bool {
        guard let x = a.album, let y = b.album, !identityText(x).isEmpty,
              identityText(x) == identityText(y), let t = a.durationMS, let u = b.durationMS,
              t > 0, u > 0 else { return false }
        return abs(t - u) <= 1_000
    }

    /// Strip only a trailing, explicitly marked featured-artist credit.
    /// Other parentheticals (live, remix, language, etc.) remain part of the title.
    private static func feature(_ title: String?) -> (base: String, guests: Set<String>)? {
        let pairs: [Character: Character] = [")": "(", "）": "（"]
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              let close = title.last, let open = pairs[close],
              let start = title.lastIndex(of: open) else { return nil }
        let suffix = title[title.index(after: start)...].dropLast()
        guard let prefix = ["feat. ", "ft. ", "featuring "].first(where: { suffix.lowercased().hasPrefix($0) }) else { return nil }
        let base = title[..<start].trimmingCharacters(in: .whitespaces)
        // Preserve explicit delimiters before normalizing the individual
        // names; otherwise "Guest A & Guest B" looks like a different artist.
        let guests = Set(artistNames([String(suffix.dropFirst(prefix.count))]).map(guestKey))
        guard !base.isEmpty, !guests.isEmpty else { return nil }
        return (base, guests)
    }

    private static func guestKey(_ name: String) -> String {
        // Use exactly the same verified identity table as the main artist;
        // never infer a translated or transliterated collaborator name.
        if let verified = verifiedGroup(for: name) { return "verified-artist:" + verified.mbid }
        return "literal:" + name
    }

    private static func guestCredits(_ artistNames: [String], title: String?) -> Set<String> {
        var guests = Set(artistNames.dropFirst().map(guestKey))
        if let credit = feature(title) { guests.formUnion(credit.guests) }
        return guests
    }

    public static func featureBase(_ title: String?) -> String? { feature(title)?.base }

    private static func identityText(_ value: String) -> String {
        let normalized = RecordingText.normalize(value)
        guard containsHan(normalized) else { return normalized }
        let simplified = normalized.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"),
                                                       reverse: false) ?? normalized
        return RecordingText.normalize(simplified)
    }

    // Small, explicitly verified offline metadata table. MusicBrainz core
    // artist names/aliases are CC0: https://musicbrainz.org/doc/MusicBrainz_Database
    // Reviewed 2026-12-17. Preserve source artist text; use only for identity
    // comparison and one targeted catalogue retry. Never transliterate or
    // accept a partial name, legal name, search hint, or ambiguous group.
    private static let verifiedArtistGroups: [(mbid: String, names: [String])] = [
        // https://musicbrainz.org/artist/5957e45e-43a9-4d65-a558-8b19212a5b8b/aliases
        // Canonical name and designated English / Chinese artist names.
        (mbid: "5957e45e-43a9-4d65-a558-8b19212a5b8b",
         names: ["旅行团", "The Life Journey", "旅行团乐队", "旅行團樂隊"]),
        // https://musicbrainz.org/artist/9603c124-915d-4d64-809a-0814bdfab741
        // Canonical name and Guo, Ding sort name; bilingual identity corroborated
        // by https://www.iq.com/actor-info/%E9%83%AD%E9%A1%B6-guo-ding-214742405?lang=zh_cn
        (mbid: "9603c124-915d-4d64-809a-0814bdfab741",
         names: ["郭顶", "Guo, Ding", "Guo Ding"]),
        // MusicBrainz artist aliases. Apple HK also joins the exact
        // "JOLIN" and "蔡依林" credits in one artist field.
        (mbid: "3033ce2b-2fb2-408e-8c5a-aea48592d7bc", names: ["蔡依林", "Jolin Tsai", "JOLIN蔡依林"]),
        (mbid: "a223958d-5c56-4b2c-a30a-87e357bc121b", names: ["周杰倫", "Jay Chou"]),
        (mbid: "aeacef89-e4f3-415e-ac9b-0864f438e6a3", names: ["張惠妹", "A-Mei", "aMEI"]),
        // https://musicbrainz.org/artist/4ca94925-d3f1-4126-92da-c069c9f309b4
        // Apple Music track 6813529292 credits 容祖兒 in HK catalogue metadata
        // and Joey Yung in its US listing for the same track and single.
        (mbid: "4ca94925-d3f1-4126-92da-c069c9f309b4", names: ["容祖兒", "Joey Yung"])
    ]

    private static func verifiedGroup(for normalizedName: String) -> (mbid: String, names: [String])? {
        let groups = verifiedArtistGroups.filter { group in
            group.names.contains { identityText($0) == normalizedName }
        }
        return groups.count == 1 ? groups.first : nil
    }

    private static func verifiedArtistAlias(_ left: String, _ right: String) -> String? {
        guard left != right,
              let lhs = verifiedGroup(for: left), let rhs = verifiedGroup(for: right),
              lhs.mbid == rhs.mbid else { return nil }
        return lhs.mbid
    }

    /// Only one explicitly verified cross-script name. Keep the playback
    /// selection and recording fingerprint unchanged.
    public static func verifiedArtistQuery(_ value: String) -> String? {
        let primary = primaryArtistQuery(value) ?? value
        let key = identityText(primary)
        guard let group = verifiedGroup(for: key) else { return nil }
        return group.names.first { name in
            guard identityText(name) != key, (containsHan(name) != containsHan(primary) || name == "蔡依林"),
                  let other = verifiedGroup(for: identityText(name)) else { return false }
            return other.mbid == group.mbid
        }
    }

    /// A narrower search variant for explicit collaboration credits. Don't
    /// split common band names containing an ampersand or a comma for lookup.
    public static func primaryArtistQuery(_ value: String) -> String? {
        let separated = (["、", "，", "／", " / "] + featureSeparators).reduce(value) { text, separator in
            text.replacingOccurrences(of: separator, with: "\u{1f}", options: .caseInsensitive)
        }
        let credits = separated.components(separatedBy: "\u{1f}")
        guard credits.count > 1, let first = credits.first?.trimmingCharacters(in: .whitespacesAndNewlines),
              !first.isEmpty else { return nil }
        return first
    }

    // Keep credited performers consistent when the same guest moves
    // between a parenthesized title credit and a provider's artist field.
    private static let featureSeparators = [" feat. ", " ft. ", " featuring "]

    private static func artistNames(_ values: [String]) -> [String] {
        values.flatMap { value in
            // Only explicit list separators, never a slash inside an artist
            // name. Preserve the order of the primary and collaborating artists.
            let separated = (["、", "，", "／", " / ", " & "] + featureSeparators)
                .reduce(value) { text, separator in
                    text.replacingOccurrences(of: separator, with: "\u{1f}", options: .caseInsensitive)
                }
            return separated.components(separatedBy: "\u{1f}").map(identityText).filter { !$0.isEmpty }
        }
    }

    private static let groups: [(String, [String])] = [
            ("live", [" live ", "现场", "現場", "演唱会", "演唱會", "ライブ"]),
            ("cover", [" cover ", "翻唱"]), ("remix", [" remix ", "混音"]), ("acoustic", [" acoustic ", " unplugged ", "不插电", "不插電"]),
            ("instrumental", [" instrumental ", " karaoke ", "伴奏", "纯音乐", "純音樂"]),
            ("clean", [" clean "]), ("radio_edit", [" radio edit "]), ("explicit", [" explicit "]),
            ("sped_up", [" sped up ", " speed up ", " nightcore ", "加速"]),
            ("slowed", [" slowed ", " slow version ", "减速", "慢速"]),
            ("rerecorded", [" re recorded ", " rerecorded ", " taylor s version ", "重录", "重錄"]),
            ("remaster", [" remaster ", " remastered ", "重制", "重製"])
    ]

    private static let aliases: [String: String] = {
        var aliases = [String: String]()
        for (version, terms) in groups {
            for term in terms { aliases[RecordingText.normalize(term)] = version }
        }
        return aliases
    }()

    private func canonicalTag(_ normalized: String) -> String? {
        if let marker = Self.aliases[normalized] { return marker }
        for suffix in ["版", " version"] where normalized.hasSuffix(suffix) {
            return Self.aliases[String(normalized.dropLast(suffix.count))]
        }
        return nil
    }

    private func localizedEdition(_ title: String?) -> (String, String)? {
        // Only an isolated final edition label can be translated. Preserve
        // ordinary words, repeated titles, dates, venues and unknown labels.
        guard let value = title?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let pairs: [Character: Character] = [")": "(", "）": "（", "]": "[", "】": "【"]
        guard let end = value.last, let start = pairs[end], let index = value.lastIndex(of: start) else { return nil }
        let marker = RecordingText.normalize(String(value[index...].dropFirst().dropLast()))
        // Membership of the broader conflict groups does not imply equal
        // lyrics (e.g. a radio edit and a clean version can be different).
        let tag: String
        switch marker {
        case "现场", "现场版", "現場", "現場版", "live", "live version", "ライブ": tag = "live"
        case "伴奏", "伴奏版", "instrumental", "instrumental version": tag = "instrumental"
        case "重制", "重制版", "重製", "重製版", "remaster", "remastered": tag = "remaster"
        default: return nil
        }
        let base = Self.identityText(String(value[..<index]))
        return base.isEmpty ? nil : (base, tag)
    }

    private func versionMarkers(_ recording: LyricDomain.RecordingIdentity) -> Set<String> {
        // A title ending in "Radio" and an album beginning with "Edit"
        // must not fabricate a radio edit. Keep field boundaries intact.
        let fields = [recording.title, recording.album].compactMap { $0 } + recording.versionTags
        let padded = fields.map { " " + RecordingText.normalize($0) + " " }
        var result = Set(Self.groups.compactMap { marker, terms in
            padded.contains { field in terms.contains(where: field.contains) } ? marker : nil
        })
        // An explicit version field is evidence, even if the vocabulary above does not know it.
        for tag in recording.versionTags {
            let normalized = RecordingText.normalize(tag)
            guard !normalized.isEmpty else { continue }
            // Playback may supply both the original localized marker and a
            // matching title. Compare the same canonical marker on both sides.
            result.insert(canonicalTag(normalized) ?? normalized)
        }
        return result
    }

    private func similarity(_ left: String, _ right: String) -> Double {
        if left == right { return 1 }
        let a = left.split(separator: " ")
        let b = right.split(separator: " ")
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        // Ranking may be fuzzy, but only an ordered title with identical
        // multiplicities can score 1, including when rechecking a disk cache.
        let matching = zip(a, b).filter { $0.0 == $0.1 }.count
        return Double(matching) / Double(max(a.count, b.count))
    }
}
