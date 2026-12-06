import Foundation
import Testing
@testable import NearpaneCore

@Suite(.serialized)
@MainActor
struct SettingsPlacementPersistenceTests {
    @Test func placementIsPublishedOnlyAfterItCanBeSaved() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-placement-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("configuration.json")
        let store = FileConfigurationStore(url: url)
        try store.save(.init())
        let original = try Data(contentsOf: url)
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        let before = host.configuration
        var refreshes = 0
        host.presentationChanged = { refreshes += 1 }

        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(!host.setPlacement(edge: .left, displayID: "external-display"))
        #expect(host.configuration == before && host.configurationSaveFailed)
        #expect(refreshes == 0)

        try FileManager.default.removeItem(at: url)
        try original.write(to: url)
        #expect(host.setPlacement(edge: .left, displayID: "external-display"))
        #expect(!host.configurationSaveFailed && refreshes == 0)
        #expect(host.configuration.edge == .left && host.configuration.preferredDisplayID == "external-display")
        #expect(try store.load().edge == .left)
        #expect(try store.load().preferredDisplayID == "external-display")
    }

    @Test func aProtectedConfigurationDoesNotAcceptAnUnsavedPlacement() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-placement-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("configuration.json")
        let original = Data("unreadable configuration".utf8)
        try original.write(to: url)
        let host = HostSession(store: FileConfigurationStore(url: url))
        await host.start()
        defer { host.stop() }
        let before = host.configuration
        #expect(host.configurationProtected)
        #expect(!host.setPlacement(edge: .left, displayID: "external-display"))
        #expect(host.configuration == before)
        #expect(try Data(contentsOf: url) == original)
    }
}
