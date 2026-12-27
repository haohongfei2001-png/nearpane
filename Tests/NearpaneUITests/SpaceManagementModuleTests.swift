import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor struct SpaceManagementModuleTests {
    @Test func splitOnlyReleasesTheLastPanelButKeepsTransientWithdrawals() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let installation = OfficialModuleStore(root: root.appendingPathComponent("Modules"),
            catalog: nil, hostBuild: PublicReleasePreset.build)
        let modules = EmbeddedModules(support: root, testSession: root, installation: installation)
        let boundary = try #require(modules.boundary)
        var saved = HostConfiguration()
        saved.showsDotShortcut = false
        saved.modules = [.init(id: BuiltinCatalog.spaceManagement, enabled: true),
                         .init(id: BuiltinCatalog.tasks, enabled: false)]
        let host = modules.makeHost(store: MemoryConfigurationStore(saved))
        await host.start()
        defer { host.stop() }
        try #require(boundary.spaceManagementEnabled)
        let bounds = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "main", frame: bounds, visibleFrame: bounds)
        var presentation = PublicBoundaryPresentation()
        let frames = [screen.id: SurfaceRect(x: 1200, y: 330, width: 240, height: 240)]
        func reservations() throws -> [PublicBoundaryReservation] {
            try presentation.reservations(host: host, screens: [screen],
                                          spaceManagementEnabled: boundary.spaceManagementEnabled)
        }
        func width() throws -> Double {
            let reservation = try #require(reservations().first)
            let size = SpaceManagementLayout.Size.flexible(minimum: .init(width: 240, height: 160))
            let plan = try #require(SpaceManagementLayout(workArea: reservation.ordinary, first: size, second: size))
            return plan.first.width
        }
        #expect(try width() == 716)
        await modules.moduleSwitches.setEnabled(BuiltinCatalog.tasks, true, host: host, modules: modules)
        presentation.commit(frames, screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
        #expect(try width() == 592)
        presentation.commit([:], screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
        #expect(try width() == 592)
        try #require(await host.handle(.setInStatusMenu(BuiltinCatalog.tasks, true)) == .accepted)
        #expect(try width() == 716)
        presentation.commit(frames, screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
        #expect(try width() == 592)
        presentation.commit([:], screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
        #expect(try width() == 716)
        #expect(try presentation.reservations(host: host, screens: [screen], spaceManagementEnabled: false).isEmpty)
        await modules.moduleSwitches.setEnabled(BuiltinCatalog.tasks, false, host: host, modules: modules)
        for _ in 0..<2 {
            presentation.commit([:], screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
            #expect(try width() == 716)
        }
        let only = try #require(reservations().first)
        #expect(!only.overlapsReservedStrip(bounds))
        #expect(PublicBoundaryThicknessConstraint(reservation: only, minimumWindowThickness: 500) == nil)
        presentation.commit([:], screens: [screen], configuration: host.configuration, fullscreenDisplays: [screen.id])
        #expect(try reservations().isEmpty)
        presentation.commit([:], screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
        #expect(try width() == 716)
        try #require(await host.setShowsDotShortcut(true))
        presentation.commit(frames, screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
        #expect(try width() == 592)
        try #require(await host.setDotInStatusMenu(true))
        #expect(try width() == 592)
        presentation.commit([:], screens: [screen], configuration: host.configuration, fullscreenDisplays: [])
        #expect(try width() == 716)
    }

    @Test func automaticMusicDoesNotCreateAnIdleReservation() async throws {
        var saved = HostConfiguration()
        saved.modules = [.init(id: BuiltinCatalog.lyrics, enabled: true)]
        let host = HostSession(store: MemoryConfigurationStore(saved), includeSampleModules: false,
            coreFactories: [BuiltinCatalog.lyrics: { SampleModule(message: "") }], publicRelease: true)
        await host.start()
        defer { host.stop() }
        let bounds = SurfaceRect(width: 1440, height: 900)
        let screen = ScreenGeometry(id: "main", frame: bounds, visibleFrame: bounds)
        var presentation = PublicBoundaryPresentation()
        func reservations() throws -> [PublicBoundaryReservation] {
            try presentation.reservations(host: host, screens: [screen], spaceManagementEnabled: false)
        }
        #expect(try reservations().isEmpty)
        presentation.commit([screen.id: .init(x: 1200, y: 330, width: 240, height: 240)],
            screens: [screen], configuration: saved, fullscreenDisplays: [])
        #expect(try reservations().first?.ordinary.width == 1192)
        presentation.commit([:], screens: [screen], configuration: saved, fullscreenDisplays: [])
        #expect(try reservations().isEmpty)
    }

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
        #expect(await host.handle(.setInStatusMenu(id, true)) != .accepted)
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
