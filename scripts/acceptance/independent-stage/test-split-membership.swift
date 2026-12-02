import Foundation
@main enum NativeSplitMembershipTests {
    static func main() {
        // Actual type 4 and type 3 readback after the system menu in run 46880278556.
        let native: [UInt64: Int] = [1: 0, 12: 0, 13: 4]
        let types: [UInt64: Int] = [1: 0, 12: 0, 13: 4, 17: 3]
        let occupants: [UInt64: [UInt32]] = [12: [54,55,70,45,47,48], 13: [79,52,78,73,72,75,76], 17: [52]]
        func resolve(_ ids: [UInt64], original: [UInt64] = [1,12], source: Bool = true,
                     managed: [UInt64: Int]? = nil, raw: [UInt64: Int]? = nil,
                     reverse: [UInt64: [UInt32]]? = nil) -> UInt64? {
            NativeSplitMembership.resolve(window: 52, home: 12, original: original, forward: ids, source: source,
                                          managedKind: { (managed ?? native)[$0] }, rawKind: { (raw ?? types)[$0] ?? -1 },
                                          members: { (reverse ?? occupants)[$0] })
        }
        precondition(resolve([17, 13]) == 13 && resolve([13, 17]) == 13 && resolve([13]) == 13)
        precondition(resolve([17, 13], source: false) == nil && resolve([17, 13], original: [1,12,17]) == nil)
        precondition(resolve([13, 13]) == nil && resolve([17, 13, 99]) == nil && resolve([17]) == nil)
        precondition(resolve([17, 13], raw: [13: 4,17: 2]) == nil && resolve([17,13], managed: [13: 4,17: 3]) == nil)
        precondition(resolve([17, 13], reverse: [12: [],13: [52],17: [52,54]]) == nil)
        precondition(resolve([17, 13], reverse: [12: [52],13: [52],17: [52]]) == nil)
        precondition(resolve([17, 13], reverse: [13: [52],17: [52]]) == nil)
    }
}
