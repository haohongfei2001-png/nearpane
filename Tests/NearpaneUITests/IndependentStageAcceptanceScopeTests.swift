import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

struct IndependentStageAcceptanceScopeTests {
    private let first = StageGroupScope(display: UUID(), nativeSpace: UUID())
    private let second = StageGroupScope(display: UUID(), nativeSpace: UUID())

    private func row(_ scope: StageGroupScope, home: UInt64, type: Int = 0) -> [String: Any] {
        let current: [String: Any] = ["id64": home, "type": type, "uuid": scope.nativeSpace.uuidString]
        return ["Display Identifier": scope.display.uuidString, "Current Space": current,
                "Spaces": [current, ["id64": home + 100, "type": 3, "uuid": UUID().uuidString]]]
    }

    @MainActor @Test func originalFixtureHomeSelectsItsDisplayRegardlessOfInventoryOrder() {
        let a = row(first, home: 4), b = row(second, home: 8705)
        for inventory in [[a, b], [b, a]] {
            #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: inventory) == first)
            #expect(IndependentStageAcceptance.fixtureScope(home: 8705, inventory: inventory) == second)
        }
    }

    @MainActor @Test func ambiguousNonordinaryOrChangedHomeCannotAuthorizeTheFixture() {
        let a = row(first, home: 4), b = row(second, home: 8705)
        #expect(IndependentStageAcceptance.fixtureScope(home: 0, inventory: [a, b]) == nil)
        #expect(IndependentStageAcceptance.fixtureScope(home: 9, inventory: [a, b]) == nil)
        #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: [a, a, b]) == nil)
        #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: [a, row(second, home: 4)]) == nil)
        #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: [row(first, home: 4, type: 4), b]) == nil)
        var changed = a
        changed["Current Space"] = ["id64": UInt64(4), "type": 0, "uuid": UUID().uuidString]
        #expect(IndependentStageAcceptance.fixtureScope(home: 4, inventory: [changed, b]) == nil)
    }
}
