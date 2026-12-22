import Foundation
import Testing
@testable import NearpaneDesktopReader

struct SpaceInventoryOnscreenNumbersTests {
    @Test func completeFreshListIsRequiredBeforeNegativeVisibilityEvidence() {
        var calls = 0
        var values: [UInt32] = [41, 17, UInt32.max]
        func sample() -> [UInt32]? {
            Reader.onscreenNumberOrder { output, capacity in
                calls += 1
                #expect(capacity == 16_384)
                for (index, value) in values.enumerated() { output[index] = value }
                return Int32(values.count)
            }
        }
        #expect(sample() == [41, 17, UInt32.max])
        values = [17]
        #expect(sample() == [17])
        values = []
        #expect(sample() == [])
        #expect(calls == 3)
    }

    @Test func partialAndMalformedListsNeverBecomeEmptyOrPartialEvidence() {
        for reported in [-1, 16_385] as [Int32] {
            #expect(Reader.onscreenNumberOrder { output, _ in output[0] = 41; return reported } == nil)
        }
        let malformed: [[UInt32]] = [[0], [41, 0], [41, 17, 41]]
        for values in malformed {
            #expect(Reader.onscreenNumberOrder { output, _ in
                for (index, value) in values.enumerated() { output[index] = value }
                return Int32(values.count)
            } == nil)
        }
        // A complete 16k list is valid at the same bound as AppKit's independent
        // list; an oversized count above is never silently truncated to it.
        #expect(Reader.onscreenNumberOrder { output, capacity in
            for index in 0..<Int(capacity) { output[index] = UInt32(index + 1) }
            return capacity
        }?.count == 16_384)
    }
}
