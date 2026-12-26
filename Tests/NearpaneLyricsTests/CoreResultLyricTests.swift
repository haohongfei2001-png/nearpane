import Foundation
import Testing
@testable import LyricCore
@testable import LyricServices

struct CoreResultLyricTests {
    @Test func whitespaceBeforeTagsDoesNotDropLinesOrRetargetTheOffset() throws {
        let text = "  [offset:+125] \r\n\t[00:03.5]丙\n[00:01.25]  甲\n [00:02.345][00:05.00]乙"
        let parsed = try LRCReader.parse(text, format: .lrc)
        try parsed.validate()
        #expect(parsed.timing.sourceAdvanceMS == 125)
        #expect(parsed.lanes.first?.cues.compactMap(\.sourceStartMS) == [1250, 2345, 3500, 5000])
        #expect(parsed.lanes.first?.cues.map(\.text) == ["  甲", "乙", "丙", "乙"])
        #expect(throws: (any Error).self) {
            try LRCReader.parse("[00:01]甲\n   [00:60.02]乙", format: .lrc)
        }
    }

    @Test func adjacentOffsetTagsAreNotSilentlyIgnored() throws {
        do {
            _ = try LRCReader.parse("[00:01]甲\n  [offset:+40][offset:+90]  ", format: .lrc)
            Issue.record("Two offsets on one line must not silently reset the clock")
        } catch LyricDomain.SourceFailure.malformedDocument(.invalidOffset(let line)) {
            #expect(line == 2)
        }
    }

    @Test func metadataCannotFormAnEditionAcrossUnrelatedFields() {
        let matcher = LyricMatcher()
        func recording(_ title: String, _ artist: String, _ album: String) -> LyricDomain.RecordingIdentity {
            .init(fingerprint: "fixture", platformIDs: [], isrc: nil, title: title,
                  artists: [artist], album: album, durationMS: 153_000, versionTags: [])
        }
        let target = recording("Orchid Radio", "North", "Edit Room")
        let same = recording("Orchid Radio", "North", "Other")
        #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: same, against: target)))
        let edit = recording("Orchid Radio", "North", "Radio Edit")
        #expect(!matcher.mayAutomaticallyAccept(matcher.evidence(for: edit, against: target)))
        let guest = recording("Orchid (ft. Blue)", "North", "First")
        for field in ["North ft. Blue", "North FT. Blue", "North feat. Blue", "North featuring Blue"] {
            let candidate = recording("Orchid", field, "Next")
            #expect(LyricMatcher.primaryArtistQuery(field) == "North")
            #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: candidate, against: guest)))
            #expect(matcher.mayAutomaticallyAccept(matcher.evidence(for: guest, against: candidate)))
        }
        for wrong in ["North ft. Red", "South ft. Blue", "North/Blue"] {
            let bad = recording("Orchid", wrong, "Next")
            #expect(!matcher.mayAutomaticallyAccept(matcher.evidence(for: bad, against: guest)))
        }
    }
}
