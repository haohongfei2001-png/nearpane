import Foundation
import Testing
@testable import NearpaneCore
@testable import NearpaneUI

@MainActor struct StageApplicationExclusionTests {
    @Test func applicationExclusionNeedsTheActualProcessBirthAndAnExplicitRule() {
        let key = NativeSpaceWindow(pid: 42, birth: 100, number: 8)
        var preferences = WorkspacePreferences()
        preferences.excludedApps = ["org.example.excluded"]
        #expect(StageWindowEngineHost.applicationRuleExcludes(key, preferences: preferences,
            application: (100, "org.example.excluded")))
        #expect(!StageWindowEngineHost.applicationRuleExcludes(key, preferences: preferences,
            application: (101, "org.example.excluded")))
        #expect(!StageWindowEngineHost.applicationRuleExcludes(key, preferences: preferences,
            application: (100, "org.example.allowed")))
        #expect(!StageWindowEngineHost.applicationRuleExcludes(key, preferences: preferences, application: nil))
        preferences.windows[.init(pid: key.pid, launch: key.birth, number: key.number, element: UUID())] = .exclude
        #expect(StageWindowEngineHost.applicationRuleExcludes(key, preferences: preferences, application: nil))
        #expect(!StageWindowEngineHost.applicationRuleExcludes(.init(pid: key.pid, birth: 101, number: key.number),
            preferences: preferences, application: nil))
    }

    @Test(arguments: ["none", "retainedOwner", "unreadable"])
    func directoryExclusionCannotDiscardAnUnreturnedOwnerOrItsBindings(journal: String) throws {
        let profile = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        let store = StageGroupStore(profile: profile), scope = StageGroupScope(display: UUID(), nativeSpace: UUID())
        let original = (1...2).map { number in
            StageGroupWindow(display: scope.display, identity: .init(pid: Int32(number) + 20, birth: 100, number: UInt32(number)),
                lifetime: UUID(), layout: .init(x: Double(number) * 0.1, width: 0.4, height: 0.7), nativeSpace: scope.nativeSpace)
        }
        try store.observe(original)
        try store.join(original[1], to: original[0])
        let before = store.directory, members = try #require(store.groups(in: scope).first?.members)
        let file = profile.appendingPathComponent("stage-visibility-v1.json")
        var bytes: Data?
        if journal == "unreadable" { bytes = Data("unreadable-stage-ledger".utf8) }
        else if journal == "retainedOwner" {
            let environment = StageEngineEnvironment(osBuild: "fixture", engineRevision: String(repeating: "a", count: 40),
                hostCDHash: String(repeating: "b", count: 40), hardware: "fixture", topology: "display",
                windowClass: "ordinary-standard", sipEnabled: true)
            var ledger = StageGroupCoordinator.Ledger()
            ledger.owner = StageEngineOwner(spacesCandidate: environment, generation: UUID(), evidence: UUID())
            bytes = try JSONEncoder().encode(ledger)
        }
        if let bytes { try bytes.write(to: file) }
        let host = StageWindowEngineHost(profile: profile, store: store)
        try host.reconcileApplicationExclusions([original[1].identity], in: store)
        if let bytes {
            #expect(host.blocksWindowDispatch)
            #expect(store.directory == before && store.isBound(members[1], to: original[1].lifetime))
            #expect(try Data(contentsOf: file) == bytes)
        } else {
            let remaining = try #require(store.groups(in: scope).first)
            #expect(remaining.members == [members[0]] && remaining.needsAutomaticLayout == false)
            #expect(store.isBound(members[0], to: original[0].lifetime) && !store.isBound(members[1], to: original[1].lifetime))
        }
    }

    @Test func spacesCardsHideExcludedAndWaitingMixedGroupsUntilReturnedMembershipIsUpdated() throws {
        let fixture = StageHostGroupProjectionTests(), windows = [fixture.window(8), fixture.window(9), fixture.window(10)]
        let display = try #require(UUID(uuidString: fixture.display)), store = StageGroupStore(profile: nil)
        let originals = windows.map { window in
            StageGroupWindow(display: display, identity: .init(pid: 614, birth: 3400, number: window.metadata!.number),
                lifetime: UUID(), layout: .init(width: 0.5, height: 1), nativeSpace: fixture.space)
        }
        try store.observe(originals)
        try store.join(originals[1], to: originals[0])
        let permits: (NativeSpaceWindow) -> Bool = { $0 != originals[1].identity }
        #expect(DesktopSurface.presentedWindows(windows, groups: store.groups(on: display), permits: { _ in true }) == windows)
        #expect(DesktopSurface.presentedWindows(windows, groups: store.groups(on: display), permits: permits) == [windows[2]])
        try store.exclude([originals[1].identity], unowned: { _ in true })
        #expect(DesktopSurface.presentedWindows(windows, groups: store.groups(on: display), permits: permits) == [windows[0], windows[2]])
    }
}
