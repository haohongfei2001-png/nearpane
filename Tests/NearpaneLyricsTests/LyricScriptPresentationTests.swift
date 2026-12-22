import Foundation
import Testing
@testable import LyricCore

struct LyricScriptPresentationTests {
    private func cue(_ text: String, id: String = "1", tokens: [LyricDomain.Token] = []) -> LyricDomain.Cue {
        .init(id: id, text: text, sourceStartMS: 1200, sourceEndMS: 5000,
              tokens: tokens, linkedCueID: "parent", agentID: "singer")
    }
    private func lane(_ text: String, language: String? = nil,
                      kind: LyricDomain.LaneKind = .lead) -> LyricDomain.Lane {
        .init(id: "lane", kind: kind, languageBCP47: language, cues: [cue(text)])
    }

    @Test func explicitlyChineseLeadBackgroundAndTranslationUseSimplifiedDisplay() {
        let original = [lane("繁體字與簡體字", language: "zh-Hant"),
                        lane("後來的夢想", language: "yue-Hant", kind: .background),
                        lane("聽見遠方的聲音", language: "zh-TW", kind: .translation)]
        let projected = LyricScriptPresentation.lanes(original, script: .simplified)
        #expect(projected.map { $0.cues[0].text } == ["繁体字与简体字", "后来的梦想", "听见远方的声音"])
        #expect(projected.map(\.languageBCP47) == original.map(\.languageBCP47))
        #expect(original[0].cues[0].text == "繁體字與簡體字")
        #expect(LyricScriptPresentation.lanes(original, script: .original) == original)
    }

    @Test func unlabelledChineseLyricsAreDetectedFromTheirText() {
        let traditional = "我在遙遠的地方等待著你，聽見這座城市的聲音。我們把舊日的夢想留在風裡，再尋找屬於自己的光。"
        let original = lane(traditional)
        let result = LyricScriptPresentation.lanes([original], script: .simplified)
        #expect(result[0].cues[0].text == "我在遥远的地方等待着你，听见这座城市的声音。我们把旧日的梦想留在风里，再寻找属于自己的光。")
        #expect(original.cues[0].text == traditional)
    }

    @Test func englishVersesDoNotHideAnUnlabelledChineseChorus() {
        let verse = "I keep looking for a light across the water as the evening falls."
        let chorus = "我在遙遠的地方等待著你，聽見這座城市的聲音。"
        let cues = (0..<18).map { cue(verse, id: String($0)) } + [cue(chorus, id: "chorus")]
        let source = LyricDomain.Lane(id: "mixed", kind: .lead, languageBCP47: nil, cues: cues)
        let display = LyricScriptPresentation.lanes([source], script: .simplified)[0]
        #expect(display.cues.last?.text == "我在遥远的地方等待着你，听见这座城市的声音。")
        #expect(Array(display.cues.dropLast()) == Array(cues.dropLast()))
        #expect(LyricScriptPresentation.lanes([source], script: .original) == [source])
        let japanese = lane(verse + "\n" + chorus + "\n夢を見る。音楽を聴く。")
        #expect(LyricScriptPresentation.lanes([japanese], script: .simplified) == [japanese])
    }

    @Test func englishJapaneseKoreanAndPronunciationLanesKeepTheirOwnWriting() {
        let original = [lane("A test line in the original English language."),
                        lane("夢を見る。音楽を聴きながら、街を歩く。"),
                        lane("기억 속의 音樂을 듣는다."),
                        lane("夢想", language: "ja"),
                        lane("繁體注音", language: "zh", kind: .ruby)]
        #expect(LyricScriptPresentation.lanes(original, script: .simplified) == original)
    }

    @Test func tokenRangesAndTimingAreMappedToDisplayedTextWithoutChangingSourceIdentity() throws {
        let text = "聽見🌙夢想"
        let tokens: [LyricDomain.Token] = [
            .init(id: "a", text: "聽見", rangeInCue: .init(location: 0, length: 2), sourceStartMS: 1200, sourceEndMS: 2000),
            .init(id: "b", text: "夢想", rangeInCue: .init(location: 4, length: 2), sourceStartMS: 2200, sourceEndMS: 4500)
        ]
        let source = LyricDomain.Lane(id: "lead", kind: .lead, languageBCP47: "zh-Hant", cues: [cue(text, tokens: tokens)])
        let display = try #require(LyricScriptPresentation.lanes([source], script: .simplified).first?.cues.first)
        #expect(display.text == "听见🌙梦想")
        #expect(display.id == source.cues[0].id)
        #expect(display.sourceStartMS == 1200 && display.sourceEndMS == 5000)
        #expect(display.linkedCueID == "parent" && display.agentID == "singer")
        #expect(display.tokens.map(\.text) == ["听见", "梦想"])
        #expect(display.tokens.map(\.id) == tokens.map(\.id))
        #expect(display.tokens.map(\.sourceStartMS) == tokens.map(\.sourceStartMS))
        #expect(display.tokens.map(\.sourceEndMS) == tokens.map(\.sourceEndMS))
        for token in display.tokens {
            let range = try #require(Range(NSRange(location: token.rangeInCue.location, length: token.rangeInCue.length),
                                           in: display.text))
            #expect(String(display.text[range]) == token.text)
        }
        #expect(source.cues[0].text == text && source.cues[0].tokens == tokens)
    }

    @Test func malformedTokenSpanCannotCorruptSimplifiedLineReading() {
        let source = LyricDomain.Lane(id: "lead", kind: .lead, languageBCP47: "zh", cues: [
            cue("繁體字", tokens: [.init(id: "bad", text: "繁體", rangeInCue: .init(location: Int.max, length: 2),
                                       sourceStartMS: 1200, sourceEndMS: 2000)])
        ])
        let display = LyricScriptPresentation.lanes([source], script: .simplified)[0].cues[0]
        #expect(display.text == "繁体字")
        #expect(display.tokens.isEmpty)
        #expect(display.sourceStartMS == source.cues[0].sourceStartMS)
    }
}
