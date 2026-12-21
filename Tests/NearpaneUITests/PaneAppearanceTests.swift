import Foundation
import NearpaneCore
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor struct PaneAppearanceTests {
    @Test func oldProfilesFollowTheSystemAndLocalChangesSurviveRoundTrip() async throws {
        var config = HostConfiguration()
        config.showsDotShortcut = true
        config.displays["monitor"] = .init()
        config.displays["monitor"]?.glass.overallTransparency = 47
        let bytes = try JSONEncoder().encode(config)
        var json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        json.removeValue(forKey: "paneAppearance")
        let legacy = try JSONDecoder().decode(HostConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(legacy.paneAppearance.scheme == nil)
        let store = MemoryConfigurationStore(legacy)
        let host = HostSession(store: store, includeSampleModules: false)
        await host.start()
        defer { host.stop() }
        await host.updatePaneAppearance { $0.mode = .dark }
        await host.updatePaneAppearance { $0.opaque = true }
        await host.updatePaneAppearance { $0.highContrast = true }
        let disk = try JSONDecoder().decode(HostConfiguration.self, from: JSONEncoder().encode(store.value))
        #expect(disk.paneAppearance.scheme == .dark)
        #expect(disk.paneAppearance.opaque && disk.paneAppearance.highContrast)
        #expect(disk.showsDotShortcut && disk.displays["monitor"]?.glass.overallTransparency == 47)
        await host.updatePaneAppearance { $0.mode = .light }
        #expect(store.value.paneAppearance.scheme == .light)
        await host.updatePaneAppearance { $0 = .init() }
        #expect(store.value.paneAppearance == .init())
    }
}
