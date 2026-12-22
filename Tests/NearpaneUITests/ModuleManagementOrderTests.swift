import Foundation
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor struct ModuleManagementOrderTests {
    @Test func stableShowsRealInstallChoicesBeforeToolsThatAreOff() {
        #expect(ModuleManagementSection.order(publicRelease: true) == [.enabled, .available, .disabled])
        #expect(ModuleManagementSection.order(publicRelease: false) == [.enabled, .disabled, .available])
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
