import Foundation
import Testing
import LyricCore
@testable import LyricServices

struct LyricMalformedInputTests {
    @Test func longLiteralAnglesRemainLiteralWithoutRepeatedSuffixScans() throws {
        let unclosed = String(repeating: "<1", count: 65_536)
        let closed = String(repeating: "<1", count: 65_536) + ">"
        for text in [unclosed, closed] {
            let parsed = try LRCReader.parse("[00:01.00]" + text, format: .enhancedLRC)
            try parsed.validate()
            let cue = try #require(parsed.lanes.first?.cues.first)
            #expect(cue.text == text)
            #expect(cue.tokens.isEmpty)
        }
    }

    @Test func timedMarkersAfterLiteralAnglesStillPreserveUnicodeAndTiming() throws {
        let parsed = try LRCReader.parse("[00:01.00]<literal>甲<00:01.20>🧪<00:02.00>尾<00:02.50>", format: .enhancedLRC)
        try parsed.validate()
        let cue = try #require(parsed.lanes.first?.cues.first)
        #expect(cue.text == "<literal>甲🧪尾")
        #expect(cue.tokens.map(\.text) == ["🧪","尾"])
        #expect(cue.tokens.map(\.sourceStartMS) == [1_200,2_000])
        #expect(cue.sourceEndMS == 2_500)
    }

    @Test func malformedNumericTagIsStillAnError() {
        #expect(throws: (any Error).self) {
            try LRCReader.parse("[00:01.00]<1<2:3>文本", format: .enhancedLRC)
        }
    }
}
