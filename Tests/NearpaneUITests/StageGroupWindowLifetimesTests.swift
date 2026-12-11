import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct StageGroupWindowLifetimesTests {
    let key = DesktopWindowKey(pid: 120, birth: 3400, number: 70)
    let scope = StageGroupScope(display: UUID(), nativeSpace: UUID()), generation = UUID()
    let groupLife = UUID(), appearance = UUID(), work = SurfaceRect(width: 800, height: 600)
    var id: NativeSpaceWindow { .init(pid: key.pid, birth: key.birth, number: key.number) }

    func sample(_ sequence: UInt64, life: UUID? = nil, visible: Bool = true, generation: UUID? = nil,
                native: UInt64 = 4, hiddenSpace: UInt64? = nil) -> StageWindowSample {
        let state = StageWindowState(window: id, lifetime: life ?? groupLife, frame: .init(width: 300, height: 200),
            visibility: hiddenSpace != nil ? .stageSpace : visible ? .visible : .parked, hiddenSpaceID: hiddenSpace)
        return .init(scope: scope, generation: generation ?? self.generation, sequence: sequence, workArea: work,
                     windows: [id: state], focus: hiddenSpace == nil ? id : nil, nativeID: native)
    }

    @Test(arguments: [false, true])
    func restoredOriginalKeepsItsGroupWithoutRevalidatingOldInput(_ completedRestore: Bool) throws {
        let store = StageGroupStore(profile: nil)
        func live(_ token: UUID) -> StageGroupWindow {
            .init(display: scope.display, identity: id, lifetime: token, nativeSpace: scope.nativeSpace)
        }
        try store.observe([live(groupLife)])
        let original = try #require(store.groups(in: scope).first?.id)
        let input = [key: appearance]
        var bindings = StageGroupWindowLifetimes()
        #expect(store.projectedGroups(on: scope.display, among: [live(appearance)]).isEmpty)
        let before = sample(10, hiddenSpace: completedRestore ? 40 : nil), observed = sample(11)
        let writerAfter = StageWindowState(window: id, lifetime: groupLife,
            frame: .init(width: 300, height: 200), visibility: .visible)
        bindings.confirm(first: before, second: observed, previousAppearances: completedRestore ? [:] : input,
            appearances: input, enrolled: [id: groupLife],
            restoredOriginals: completedRestore ? [id: writerAfter] : [:])
        let stable = try #require(bindings.lifetime(of: key, appearance: input[key]))
        // A click immediately after restore stays on the owned group without
        // waiting for an idle sample or entering the forbidden cold-rebind path.
        #expect(!store.needsRebinding(live(stable)))
        #expect(store.projectedGroups(on: scope.display, among: [live(stable)]).map(\.id) == [original])
        #expect(input[key] == appearance && input[key] != groupLife)
        bindings.prune([:])
        #expect(bindings.lifetime(of: key, appearance: nil) == nil)
        #expect(bindings.lifetime(of: key, appearance: appearance) == appearance)
    }

    @Test func incompleteOrChangedWitnessNeverRebindsAReusedWindowNumber() {
        let input = [key: appearance]
        for next in [sample(1), sample(2, life: UUID()), sample(2, visible: false), sample(2, generation: UUID()), sample(2, native: 7)] {
            var bindings = StageGroupWindowLifetimes()
            bindings.confirm(first: sample(1), second: next, previousAppearances: input, appearances: input, enrolled: [id: groupLife])
            #expect(bindings.lifetime(of: key, appearance: appearance) == appearance)
        }
        var unconfirmed = StageGroupWindowLifetimes()
        unconfirmed.confirm(first: sample(1), second: sample(2), previousAppearances: [key: UUID()], appearances: input, enrolled: [id: groupLife])
        unconfirmed.confirm(first: sample(1), second: sample(2), previousAppearances: input, appearances: input, enrolled: [:])
        #expect(unconfirmed.lifetime(of: key, appearance: appearance) == appearance)
    }

    @Test(arguments: ["unknownWrite", "differentAfter", "differentLifetime", "differentHome", "differentGeneration", "stillHidden"])
    func anUnconfirmedRestoreCannotReconnectAnOldGroup(_ change: String) {
        let before = sample(10, hiddenSpace: 40)
        var observed = sample(11)
        var after = observed.windows
        switch change {
        case "unknownWrite": after = [:]
        case "differentAfter": after[id]?.frame.x += 1
        case "differentLifetime": after = sample(11, life: UUID()).windows
        case "differentHome": observed = sample(11, native: 7)
        case "differentGeneration": observed = sample(11, generation: UUID())
        default:
            observed = sample(11, hiddenSpace: 40)
            after = observed.windows
        }
        var bindings = StageGroupWindowLifetimes()
        bindings.confirm(first: before, second: observed, previousAppearances: [:],
            appearances: [key: appearance], enrolled: [id: groupLife], restoredOriginals: after)
        #expect(bindings.lifetime(of: key, appearance: appearance) == appearance)
    }
}
