import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct SpaceManagementModuleTests {
    // Exercise the production registry without attaching a presenter, AX
    // observer or live desktop. No test may move another application's windows.
    @Test(arguments: [false, true])
    func moduleOwnsOnlyTheSplitChoice(basicAvoidance: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        let boundary = try #require(modules.boundary)
        boundary.setEnabled(basicAvoidance)
        let original = root.appendingPathComponent("PublicBoundary/preferences.json")
        let bytes = try Data(contentsOf: original)
        let id = BuiltinCatalog.spaceManagement
        var saved = HostConfiguration()
        saved.modules = [.init(id: BuiltinCatalog.tasks, enabled: false)]
        let store = MemoryConfigurationStore(saved)
        let host = modules.makeHost(store: store)
        await host.start()
        defer { host.stop() }
        let manifest = try #require(host.registry.manifests.first { $0.id == id })
        #expect(manifest.capabilities == ModuleCapabilities(sidebar: false, settings: false))
        #expect(!PublicReleasePreset.moduleIDs.contains(id))
        #expect(store.value.modules == saved.modules)
        #expect(host.registry.states[id] == .disabled && !boundary.spaceManagementEnabled)
        #expect(host.registry.states[BuiltinCatalog.desktop] == nil)
        #expect(modules.workRect == nil && modules.windowPreviews.currentDesktop == nil)

        let switches = modules.moduleSwitches
        await switches.setEnabled(id, true, host: host, modules: modules)
        #expect(host.hasSavedModuleState(id, enabled: true))
        #expect(boundary.effectiveAvoidanceEnabled && boundary.spaceManagementEnabled)
        #expect(boundary.enabled == basicAvoidance)
        #expect(DualSurfacePolicy.enabled(host.registry.preferences).isEmpty)
        #expect(!DualSurfacePolicy.hasButton(id) && host.registry.pinnedModules.isEmpty)
        #expect(await host.setFavorite(id, true) == false)
        let requirements = modules.permissionRequirements(host: host)
        #expect(requirements.map(\.id) == [.accessibility])
        #expect(requirements.first?.modules == [id])

        host.registry.suspend(id)
        #expect(!boundary.spaceManagementEnabled && boundary.effectiveAvoidanceEnabled == basicAvoidance)
        host.registry.resume(id)
        #expect(boundary.spaceManagementEnabled)
        host.stop()
        #expect(!boundary.spaceManagementEnabled)
        await host.start()
        #expect(boundary.spaceManagementEnabled)
        await switches.setEnabled(id, false, host: host, modules: modules)
        #expect(host.hasSavedModuleState(id, enabled: false))
        #expect(!boundary.spaceManagementEnabled && boundary.effectiveAvoidanceEnabled == basicAvoidance)
        #expect(!modules.permissionRequirements(host: host).contains { $0.modules.contains(id) })
        host.stop()
        await host.start()
        #expect(!boundary.spaceManagementEnabled && boundary.enabled == basicAvoidance)
        #expect(try Data(contentsOf: original) == bytes)
    }
}
