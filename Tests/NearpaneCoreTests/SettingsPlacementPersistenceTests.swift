import Foundation
import Testing
@testable import NearpaneCore

@Suite(.serialized)
@MainActor
struct SettingsPlacementPersistenceTests {
    @Test func glassChangesRefreshOnlyTheirDisplayAfterDurableSuccess() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-glass-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("configuration.json")
        let store = FileConfigurationStore(url: url)
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        var allPanels = 0, glassDisplays: [String?] = []
        host.presentationChanged = { allPanels += 1 }
        host.glassPreviewChanged = { glassDisplays.append($0) }
        var settings = DisplaySettings()
        settings.glass.overallTransparency = 35
        await host.setDisplaySettings(settings, id: "primary")
        #expect(allPanels == 0 && glassDisplays == ["primary"])
        #expect(try await store.load().displays["primary"]?.glass.overallTransparency == 35)
        await host.setDisplaySettings(settings, id: "primary")
        #expect(allPanels == 0 && glassDisplays == ["primary"])

        let original = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        settings.glass.overallTransparency = 65
        await host.setDisplaySettings(settings, id: "primary")
        #expect(host.configurationSaveFailed)
        #expect(host.configuration.displays["primary"]?.glass.overallTransparency == 35)
        #expect(allPanels == 0 && glassDisplays == ["primary"])
        try FileManager.default.removeItem(at: url)
        try original.write(to: url)
        await host.setDisplaySettings(settings, id: "primary")
        #expect(!host.configurationSaveFailed && glassDisplays == ["primary", "primary"])
        #expect(try await store.load().displays["primary"]?.glass.overallTransparency == 65)
        settings.edge = .left
        await host.setDisplaySettings(settings, id: "primary")
        #expect(allPanels == 1 && glassDisplays == ["primary", "primary"])
    }

    @Test func placementIsPublishedOnlyAfterItCanBeSaved() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-placement-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("configuration.json")
        let store = FileConfigurationStore(url: url)
        try await store.save(.init())
        let original = try Data(contentsOf: url)
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        let before = host.configuration
        var refreshes = 0
        host.presentationChanged = { refreshes += 1 }

        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(await !host.setPlacement(edge: .left, displayID: "external-display"))
        #expect(host.configuration == before && host.configurationSaveFailed)
        #expect(refreshes == 0)

        try FileManager.default.removeItem(at: url)
        try original.write(to: url)
        #expect(await host.setPlacement(edge: .left, displayID: "external-display"))
        #expect(!host.configurationSaveFailed && refreshes == 0)
        #expect(host.configuration.edge == .left && host.configuration.preferredDisplayID == "external-display")
        #expect(try await store.load().edge == .left)
        #expect(try await store.load().preferredDisplayID == "external-display")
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
        #expect(await !host.setPlacement(edge: .left, displayID: "external-display"))
        #expect(host.configuration == before)
        #expect(try Data(contentsOf: url) == original)
    }
}
