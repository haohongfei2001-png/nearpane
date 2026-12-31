import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct ModuleManagementOrderTests {
    @Test func eachSwitchFollowsTheSavedPreferenceEvenIfLegacyResourcesAreMissing() {
        let ids = [BuiltinCatalog.memo, BuiltinCatalog.lyrics, BuiltinCatalog.screenshots,
                   BuiltinCatalog.tasks, BuiltinCatalog.voice, BuiltinCatalog.spaceManagement]
        let manifests = BuiltinCatalog.manifests.filter { ids.contains($0.id) }
        for flags in 0..<(1 << ids.count) {
            let preferences = ids.enumerated().map { index, id in
                ModulePreference(id: id, enabled: flags & (1 << index) != 0)
            }
            for missing: Set<String> in [[], [BuiltinCatalog.screenshots], [BuiltinCatalog.lyrics], PublicReleasePreset.moduleIDs] {
                let page = ModuleManagementInventory(manifests: manifests, preferences: preferences, missing: missing)
                let inactive = page.disabled.map(\.id)
                let active = page.enabled.map(\.id)
                #expect(inactive == preferences.filter { !$0.enabled }.map(\.id))
                #expect(page.buttons == preferences.filter {
                    $0.enabled && !missing.contains($0.id) && $0.id != BuiltinCatalog.lyrics && $0.id != BuiltinCatalog.spaceManagement
                }.map(\.id))
                #expect(active.prefix(page.buttons.count).elementsEqual(page.buttons))
                #expect((active + inactive).sorted() == ids.sorted())
            }
        }
    }

    @Test func dotUsesOneHostPreferenceAcrossModuleGroupsAndPlacementChanges() async throws {
        let store = MemoryConfigurationStore(HostConfiguration())
        let host = HostSession(store: store, publicRelease: true)
        await host.start()
        defer { host.stop() }
        let switches = ModuleSwitchCoordinator()
        let dot = DualSurfacePolicy.dot
        let page = ModuleManagementView(host: host, modules: nil, switches: switches,
            open: { _ in }, canOpen: { _ in false })
        #expect(page.disabled.filter { $0.id == dot }.count == 1)
        await switches.setEnabled(dot, true, host: host, modules: nil)
        #expect(page.enabled.filter { $0.id == dot }.count == 1 && !page.disabled.contains { $0.id == dot })
        await switches.setDotPlacement(true, host: host)
        #expect(host.hasMenuTools && store.value.dotInStatusMenu)
        await switches.setEnabled(dot, false, host: host, modules: nil)
        #expect(!host.hasMenuTools && !store.value.showsDotShortcut && store.value.dotInStatusMenu)
        await switches.setEnabled(dot, true, host: host, modules: nil)
        #expect(host.hasMenuTools)
        await switches.setDotPlacement(false, host: host)
        #expect(!store.value.dotInStatusMenu && store.value.showsDotShortcut)
        #expect(!store.value.modules.contains { $0.id == dot })
        #expect(!host.registry.manifests.contains { $0.id == dot })
        #expect(WorkbenchGlyph.Kind.module(dot) == .dot)
    }

    @Test func recoveryKeyKeepsActualButtonNumbersUntilDisabled() async throws {
        let camera = BuiltinCatalog.screenshots, memo = BuiltinCatalog.memo, tasks = BuiltinCatalog.tasks
        var config = HostConfiguration()
        config.modules = [camera, memo, tasks].map { .init(id: $0, enabled: true) }
        let store = MemoryConfigurationStore(config)
        let host = HostSession(store: store, publicRelease: true, moduleMayStart: { $0 != camera })
        await host.start()
        defer { host.stop() }
        let switches = ModuleSwitchCoordinator()
        let page = ModuleManagementInventory(manifests: host.registry.manifests,
            preferences: host.registry.preferences, missing: [camera])
        #expect(page.buttons == [memo, tasks])
        #expect(page.enabled.contains { $0.id == camera })
        try #require(host.registry.states[camera] == .degraded)
        let rows = page.enabled.filter { page.buttons.contains($0.id) }.map { manifest in
            ModuleManagementRow(host: host, modules: nil, switches: switches, manifest: manifest,
                enabled: true, movable: true, open: { _ in }, canOpen: { _ in false }, openHistory: nil)
        }
        #expect(rows.compactMap(\.buttonNumber) == [2, 3])
        #expect(await host.moveModule(tasks, before: memo))
        #expect(rows.compactMap(\.buttonNumber) == [3, 2])
        await switches.setEnabled(camera, false, host: host, modules: nil)
        #expect(host.hasSavedModuleState(camera, enabled: false))
        #expect(rows.compactMap(\.buttonNumber) == [2, 1])
        #expect(DualSurfacePolicy.buttons(host.registry.preferences).map(\.id) == [tasks, memo])
    }

    @Test func cardGridUsesWholeRowsAtEveryCountAndAllowsLongNotices() {
        for count in 0...6 {
            for width: CGFloat in [320, 507, 508, 534, 665, 912] {
                let frames = ModuleCardLayout.frames(count: count, width: width) { index, _ in
                    index == 1 ? 180 : 104
                }
                #expect(frames.count == count)
                for (i, frame) in frames.enumerated() {
                    #expect(frame.minX >= 0 && frame.maxX <= width)
                    #expect(frame.height >= (i == 1 ? 180 : 104))
                    #expect(frames.prefix(i).allSatisfy { !$0.intersects(frame) })
                    if width < 508 { #expect(frame.width == width) }
                }
                if count > 0 { #expect(frames.last?.maxX == width) }
                if count % 2 == 1 { #expect(frames.last?.width == width) }
                if count >= 2 && width >= 508 {
                    #expect(frames[0].maxY == frames[1].maxY)
                    #expect(frames[0].maxX + ModuleCardLayout.gap == frames[1].minX)
                }
            }
        }
    }

    @Test func droppingOntoANeighbourOrLastCardMovesToThatSlot() {
        let ids = ["A", "B", "C", "D"]
        for source in ids.indices {
            for target in ids.indices {
                let result = ModuleOrderMove.destination(for: ids[source], onto: ids[target], in: ids)
                if source == target { #expect(result == nil); continue }
                let expected = source < target ? target + 1 : target
                #expect(result == .init(before: expected < ids.count ? ids[expected] : nil))
            }
        }
        #expect(ModuleOrderMove.destination(for: "removed", onto: "C", in: ids) == nil)
        #expect(ModuleOrderMove.destination(for: "A", onto: "disabled", in: ids) == nil)
    }

    @Test func equivalentMovesPersistTheirRelativeOrderIncludingTheLastPosition() async throws {
        let store = MemoryConfigurationStore()
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        let ids = Array(host.registry.preferences.prefix(3).map(\.id))
        try #require(ids.count == 3)
        func order(_ host: HostSession) -> [String] { host.registry.preferences.map(\.id).filter { ids.contains($0) } }
        #expect(ModuleOrderMove.up.destination(for: ids[0], in: order(host)) == nil)
        #expect(ModuleOrderMove.down.destination(for: ids[2], in: order(host)) == nil)
        for expected in [[ids[1], ids[0], ids[2]], [ids[1], ids[2], ids[0]]] {
            let destination = try #require(ModuleOrderMove.down.destination(for: ids[0], in: order(host)))
            #expect(await host.moveModule(ids[0], before: destination.before))
            #expect(order(host) == expected)
        }
        let destination = try #require(ModuleOrderMove.up.destination(for: ids[0], in: order(host)))
        #expect(await host.moveModule(ids[0], before: destination.before))
        #expect(order(host) == [ids[1], ids[0], ids[2]])
        let reopened = HostSession(store: store)
        await reopened.start()
        defer { reopened.stop() }
        #expect(order(reopened) == order(host))
    }
}
