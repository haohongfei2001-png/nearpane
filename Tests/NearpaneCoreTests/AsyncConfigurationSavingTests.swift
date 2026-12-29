import Foundation
import Testing
@testable import NearpaneCore

@MainActor
@Suite(.serialized)
struct AsyncConfigurationSavingTests {
    @Test func runtimeToggleIsNotProofOfDurabilityWhileTheWriterIsBusy() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = BuiltinCatalog.tasks
        let control = ConfigurationWriteControl()
        let store = FileConfigurationStore(url: directory.appendingPathComponent("configuration.json"),
                                           beforeWrite: { try control.beforeWrite() })
        var initial = HostConfiguration()
        initial.modules = [.init(id: id, enabled: true)]
        try await store.save(initial)
        let host = HostSession(store: store, publicRelease: true)
        await host.start()
        defer { host.stop() }
        for enabled in [false, true] {
            let next = control.writeCount + 1
            control.holdNext()
            let change = Task { await host.handle(.setEnabled(id, enabled)) }
            let entered = await control.waitForWrites(next)
            let runtime = host.registry.preferences.first { $0.id == id }?.enabled
            let acknowledged = host.hasSavedModuleState(id, enabled: enabled)
            let before = try? Data(contentsOf: store.url)
            control.release()
            try #require(entered)
            #expect(runtime == enabled)
            #expect(!acknowledged)
            let previous = try JSONDecoder().decode(HostConfiguration.self, from: #require(before))
            #expect(previous.modules.first { $0.id == id }?.enabled == !enabled)
            #expect(await change.value == .accepted)
            #expect(host.hasSavedModuleState(id, enabled: enabled))
            let reloaded = try await FileConfigurationStore(url: store.url).load()
            #expect(reloaded.modules.first { $0.id == id }?.enabled == enabled)
        }
    }

    @Test func rejectedSettingsDoNotForceWritesOnQuitButLiveModuleChangesDo() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let control = ConfigurationWriteControl()
        let store = FileConfigurationStore(url: directory.appendingPathComponent("configuration.json"),
                                           activeProfile: true, beforeWrite: { try control.beforeWrite() })
        var initial = HostConfiguration()
        initial.modules = [.init(id: BuiltinCatalog.memo, enabled: true)]
        initial.showsDotShortcut = true
        initial.showsMenuBarIcon = true
        initial.edge = .right
        try await store.save(initial)
        let host = HostSession(store: store, publicRelease: true)
        await host.start()
        defer { host.stop() }
        let durable = try Data(contentsOf: store.url)
        let original = host.configuration
        control.failNext()
        #expect(await host.setPlacement(edge: .left, displayID: nil) == false)
        #expect(host.configurationSaveFailed && host.configuration == original)
        // Only a privacy stop takes effect despite a rejected write. A later
        // failed edit must neither reopen Dot nor change anything else.
        try #require(original.showsDotShortcut)
        var stopped = original
        stopped.showsDotShortcut = false
        control.failNext()
        #expect(await host.setShowsDotShortcut(false) == false)
        #expect(host.dotDisablePending && host.configuration == stopped)
        #expect(try Data(contentsOf: store.url) == durable)
        control.failNext()
        #expect(await host.setShowsMenuBarIcon(false) == false)
        #expect(host.configurationSaveFailed && host.dotDisablePending && host.configuration == stopped)
        let count = control.writeCount
        control.failNext()
        for _ in 0..<2 { #expect(await host.finishConfigurationSaving(retryFailed: true)) }
        #expect(await host.stopAfterSavingConfiguration())
        #expect(control.writeCount == count)
        #expect(try Data(contentsOf: store.url) == durable)

        let next = HostSession(store: store, publicRelease: true)
        await next.start()
        defer { next.stop() }
        control.failNext()
        #expect(await next.handle(.setEnabled(BuiltinCatalog.memo, false)) == .rejected(.configurationWriteFailed))
        control.failNext()
        #expect(await next.stopAfterSavingConfiguration() == false)
        #expect(next.isRunning)
        #expect(await next.stopAfterSavingConfiguration())
        #expect(try await store.load().modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
    }

    @Test func slowAtomicWriteLeavesMainActorResponsiveAndPublishesOnlyAfterSuccess() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-async-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let control = ConfigurationWriteControl()
        let store = FileConfigurationStore(url: directory.appendingPathComponent("configuration.json"), beforeWrite: { try control.beforeWrite() })
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        var presentations = 0
        host.presentationChanged = { presentations += 1 }
        control.holdNext()
        let saving = Task { await host.updateDisplaySettings(id: "screen") { $0.edge = .left } }
        #expect(await control.waitForWrites(1))
        let pulse = Task { @MainActor in 1 }
        #expect(await pulse.value == 1)
        #expect(!control.wroteOnMainThread)
        #expect(host.configuration.displays["screen"] == nil && presentations == 0)
        control.release()
        #expect(await saving.value)
        #expect(host.configuration.displays["screen"]?.edge == .left && presentations == 1)
        #expect(try await store.load() == host.configuration)
    }

    @Test func queuedFieldEditsAndFailedWorkspaceDraftKeepEarlierDurableValues() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-order-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let control = ConfigurationWriteControl()
        let store = FileConfigurationStore(url: directory.appendingPathComponent("configuration.json"), beforeWrite: { try control.beforeWrite() })
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        var presentations = 0
        host.presentationChanged = { presentations += 1 }
        control.holdNext()
        let width = Task { await host.updateDisplaySettings(id: "screen") { $0.measures[.panelWidth] = Measure(260) } }
        #expect(await control.waitForWrites(1))
        let fullscreen = Task { await host.updateDisplaySettings(id: "screen") { $0.fullscreenTools.setEnabledByUser(false) } }
        let menu = Task { await host.setShowsMenuBarIcon(false) }
        await Task.yield()
        #expect(control.writeCount == 1)
        control.release()
        #expect(await width.value)
        #expect(await fullscreen.value)
        #expect(await menu.value)
        let saved = try await store.load()
        #expect(saved.displays["screen"]?.measures[.panelWidth] == Measure(260))
        #expect(saved.displays["screen"]?.fullscreenTools.enabled == false && !saved.showsMenuBarIcon)

        let beforeFailure = try Data(contentsOf: store.url)
        let refreshes = presentations
        control.failNext()
        let failed = await host.updateWorkspacePreferences { $0.excludedApps.insert("org.example.saved-choice") }
        #expect(!failed && host.configurationSaveFailed)
        #expect(host.configuration == saved && presentations == refreshes)
        #expect(try Data(contentsOf: store.url) == beforeFailure)
        #expect(host.unsavedWorkspacePreferences?.excludedApps.contains("org.example.saved-choice") == true)
        #expect(await host.updateWorkspacePreferences { $0.newWindow = .joinExisting })
        let retried = try await store.load()
        #expect(retried.workspaces.excludedApps.contains("org.example.saved-choice") && retried.workspaces.newWindow == .joinExisting)
        #expect(retried.displays == saved.displays && retried.showsMenuBarIcon == saved.showsMenuBarIcon)
        #expect(host.unsavedWorkspacePreferences == nil && !host.configurationSaveFailed)
        #expect(presentations == refreshes + 1)
    }

    @Test func failedModulePreferenceSurvivesClockSaveAndRetriesWithAnUnrelatedEdit() async throws {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("settings-module-retry-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let control = ConfigurationWriteControl()
        let store = FileConfigurationStore(url: directory.appendingPathComponent("configuration.json"), activeProfile: true,
            beforeWrite: { try control.beforeWrite() })
        var initial = HostConfiguration()
        initial.modules = [.init(id: BuiltinCatalog.memo, enabled: true)]
        try await store.save(initial)
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        control.failNext()
        #expect(await host.handle(.setEnabled(BuiltinCatalog.memo, false)) == .rejected(.configurationWriteFailed))
        #expect(host.registry.preferences.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
        #expect(host.configuration.modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == true)
        #expect(host.configurationSaveFailed)
        #expect(try await store.load().modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == true)

        // This commits only the clock sidecar, so the module warning stays true.
        await host.setClockTimeZone("Asia/Shanghai")
        #expect(host.configuration.clockTimeZoneID == "Asia/Shanghai" && host.configurationSaveFailed)
        #expect(host.configuration.modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == true)
        #expect(try await store.load().modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == true)

        await host.setAccent(.teal)
        let saved = try await store.load()
        #expect(saved.accent == .teal && saved.modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
        #expect(!host.configurationSaveFailed && host.configuration == saved)
        host.stop()
        let restarted = HostSession(store: FileConfigurationStore(url: store.url, activeProfile: true))
        await restarted.start()
        defer { restarted.stop() }
        #expect(restarted.registry.preferences.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
    }
    @Test func quitRetriesTheRetainedWorkspaceDraftEvenAfterAnUnrelatedSuccessfulWrite() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-quit-draft-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let control = ConfigurationWriteControl()
        let store = FileConfigurationStore(url: directory.appendingPathComponent("configuration.json"), beforeWrite: { try control.beforeWrite() })
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        control.failNext()
        #expect(await host.updateWorkspacePreferences { $0.excludedApps.insert("org.example.retained-draft") } == false)
        await host.setAccent(.teal)
        #expect(!host.configurationSaveFailed)
        #expect(host.unsavedWorkspacePreferences?.excludedApps.contains("org.example.retained-draft") == true)
        #expect(try await store.load().workspaces.excludedApps.contains("org.example.retained-draft") == false)
        #expect(await host.finishConfigurationSaving() == false)
        #expect(await host.stopAfterSavingConfiguration())
        #expect(!host.isRunning && host.unsavedWorkspacePreferences == nil)
        let restarted = HostSession(store: FileConfigurationStore(url: store.url))
        await restarted.start()
        defer { restarted.stop() }
        #expect(restarted.configuration.accent == .teal)
        #expect(restarted.configuration.workspaces.excludedApps.contains("org.example.retained-draft"))
    }

    @Test func aCancelledQuitStillFinishesItsWriteButCannotStopTheHostWhenThatWriteArrivesLate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-quit-cancel-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let control = ConfigurationWriteControl()
        let store = FileConfigurationStore(url: directory.appendingPathComponent("configuration.json"), beforeWrite: { try control.beforeWrite() })
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        control.failNext()
        #expect(await host.updateWorkspacePreferences { $0.excludedApps.insert("org.example.accepted") } == false)
        let beforeRetry = control.writeCount
        control.holdNext()
        var stillQuitting = true
        let quitting = Task { await host.stopAfterSavingConfiguration(shouldStop: { stillQuitting }) }
        #expect(await control.waitForWrites(beforeRetry + 1))
        stillQuitting = false
        control.release()
        #expect(await quitting.value == false)
        #expect(host.isRunning && host.unsavedWorkspacePreferences == nil)
        #expect(try await store.load().workspaces.excludedApps.contains("org.example.accepted"))
        #expect(await host.stopAfterSavingConfiguration())
        #expect(!host.isRunning)
    }

    @Test func quitKeepsAFailedHostRunningAndStopsOnlyAfterTheLatestQueuedChoicesReachDisk() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-quit-order-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let control = ConfigurationWriteControl()
        let store = FileConfigurationStore(url: directory.appendingPathComponent("configuration.json"), beforeWrite: { try control.beforeWrite() })
        var initial = HostConfiguration()
        initial.modules = [.init(id: BuiltinCatalog.memo, enabled: true)]
        try await store.save(initial)
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        control.failNext()
        #expect(await host.handle(.setEnabled(BuiltinCatalog.memo, false)) == .rejected(.configurationWriteFailed))
        control.failNext()
        #expect(await host.updateWorkspacePreferences { $0.excludedApps.insert("org.example.first-choice") } == false)
        let durable = try Data(contentsOf: store.url)
        control.failNext()
        #expect(await host.stopAfterSavingConfiguration() == false)
        #expect(host.isRunning && host.unsavedWorkspacePreferences != nil)
        #expect(try Data(contentsOf: store.url) == durable)

        let beforeRetry = control.writeCount
        control.holdNext()
        let quitting = Task { await host.stopAfterSavingConfiguration() }
        #expect(await control.waitForWrites(beforeRetry + 1))
        let latest = Task {
            await host.updateWorkspacePreferences {
                $0.excludedApps.insert("org.example.latest-choice")
                $0.newWindow = .joinExisting
            }
        }
        await Task.yield()
        control.release()
        #expect(await latest.value)
        #expect(await quitting.value)
        let saved = try await store.load()
        #expect(saved.modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
        #expect(saved.workspaces.excludedApps.isSuperset(of: ["org.example.first-choice", "org.example.latest-choice"]))
        #expect(saved.workspaces.newWindow == .joinExisting)
        #expect(!host.isRunning && !host.configurationSaveFailed && host.unsavedWorkspacePreferences == nil)
        let writesAtStop = control.writeCount
        host.stop()
        #expect(await host.finishConfigurationSaving())
        #expect(control.writeCount == writesAtStop)
        let restarted = HostSession(store: FileConfigurationStore(url: store.url))
        await restarted.start()
        defer { restarted.stop() }
        #expect(restarted.configuration.workspaces == saved.workspaces)
        #expect(restarted.registry.preferences.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
    }
}

/// The pause/error happens inside the production file actor before its real
/// encoder/atomic replacement. A bounded wait also exposes accidental MainActor
/// execution as a failed assertion instead of hanging the test process.
private final class ConfigurationWriteControl: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var hold = false
    private var fail = false
    private var count = 0
    private var onMain = false
    var writeCount: Int { lock.withLock { count } }
    var wroteOnMainThread: Bool { lock.withLock { onMain } }
    func holdNext() { lock.withLock { hold = true } }
    func failNext() { lock.withLock { fail = true } }
    func release() { gate.signal() }
    func beforeWrite() throws {
        let action = lock.withLock {
            count += 1
            onMain = onMain || Thread.isMainThread
            let result = (hold, fail)
            hold = false; fail = false
            return result
        }
        if action.0, gate.wait(timeout: .now() + 2) != .success { throw CocoaError(.fileWriteUnknown) }
        if action.1 { throw CocoaError(.fileWriteNoPermission) }
    }
    func waitForWrites(_ expected: Int) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while writeCount < expected, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return writeCount >= expected
    }
}
