import Foundation
import Testing
import WindowGeometryCore
@testable import NearpaneDesktopReader

struct OverviewWindowOrderTests {
    private func window(_ number: UInt32, frame: Rect, onscreen: Bool?) -> CGWindowMetadata {
        .init(process: .init(pid: 41, launchEpochMicroseconds: 1), windowID: number,
              title: nil, frame: frame, isOnscreen: onscreen, frontToBackIndex: 0)
    }

    @Test func overlappingWindowsUseOnscreenDepthEvenWhenInventoryIsReversed() {
        let note = window(86, frame: Rect(222, 186, 973, 715), onscreen: true)
        let code = window(156, frame: Rect(643, 57, 1005, 734), onscreen: true)
        // The all-window inventory lists code first; the real note overlaps it.
        let inventory = [code, note]
        let order = Reader.windowNumberOrder([86, 156])!
        let ranks = Reader.overviewRanks(windows: inventory, onscreen: order)
        #expect(ranks[156] == 1 && ranks[86] == 0)
        #expect(note.frame.intersection(code.frame) != nil)
    }

    @Test func visibleDepthNeverFallsBackToInventoryWhenOrderIsMissingOrInvalid() {
        let visible = window(86, frame: Rect(10, 10, 100, 100), onscreen: true)
        #expect(Reader.overviewRanks(windows: [visible], onscreen: nil)[86] == nil)
        #expect(Reader.overviewRanks(windows: [visible], onscreen: [156])[86] == nil)
        #expect(Reader.overviewRanks(windows: [visible], onscreen: [86, 86])[86] == nil)
        for raw: [NSNumber]? in [nil, [86, 86], [0], [-1], [NSNumber(value: true)],
                                 [NSNumber(value: 1.25)], [NSNumber(value: UInt64(UInt32.max) + 1)]] {
            #expect(Reader.windowNumberOrder(raw) == nil)
        }
    }

    @Test func nonvisibleInventoryKeepsRelativeOrderWithoutCollidingWithOnscreenRanks() {
        let hidden = window(80, frame: Rect(10, 10, 100, 100), onscreen: false)
        let code = window(156, frame: Rect(10, 10, 100, 100), onscreen: true)
        let unknown = window(81, frame: Rect(10, 10, 100, 100), onscreen: nil)
        let note = window(86, frame: Rect(10, 10, 100, 100), onscreen: true)
        let ranks = Reader.overviewRanks(windows: [hidden, code, unknown, note], onscreen: [999, 86, 156])
        #expect(ranks[86] == 1 && ranks[156] == 2)
        #expect(ranks[80] == 3 && ranks[81] == 5)
        #expect(Set(ranks.values).count == 4)
        #expect(Reader.overviewRanks(windows: [hidden, unknown], onscreen: nil) == [80: 0, 81: 1])
    }

    @Test func independentOnscreenOrderWinsWhenTheInventoryVisibilityFlagIsAbsent() {
        let unknown = window(86, frame: Rect(10, 10, 100, 100), onscreen: nil)
        let ranks = Reader.overviewRanks(windows: [unknown], onscreen: [156, 86])
        #expect(ranks[86] == 1)
        #expect(unknown.isOnscreen == nil)
    }
}
