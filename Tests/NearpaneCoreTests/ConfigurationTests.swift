import Foundation
import Testing
@testable import NearpaneCore

@MainActor
@Suite(.serialized)
struct ConfigurationTests {
    @Test func globalAccentSurvivesRestartWithoutAWorkRectRefresh() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileConfigurationStore(url: url)
        try await store.save(.init())
        var older = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        older.removeValue(forKey: "accent")
        try JSONSerialization.data(withJSONObject: older).write(to: url)
        let host = HostSession(store: store)
        await host.start()
        var refreshes = 0
        host.presentationChanged = { refreshes += 1 }
        #expect(host.configuration.accent == .system)
        let original = host.configuration
        await host.setAccent(.teal)
        #expect(refreshes == 0)
        host.stop()
        var expected = original
        expected.accent = .teal
        #expect(try await store.load() == expected)
    }

    @Test func hidingMenuIconSurvivesRestartAndLeavesSidebarAndWorkRectUntouched() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileConfigurationStore(url: url)
        try await store.save(.init())
        var legacy = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        legacy.removeValue(forKey: "showsMenuBarIcon")
        try JSONSerialization.data(withJSONObject: legacy).write(to: url)
        let host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        var refreshes = 0
        host.presentationChanged = { refreshes += 1 }
        #expect(host.configuration.showsMenuBarIcon)
        #expect(await host.setShowsMenuBarIcon(false))
        let persisted = try await store.load()
        #expect(!persisted.showsMenuBarIcon && !persisted.surfaceHidden && refreshes == 0)
        #expect(await host.setShowsMenuBarIcon(true))
        #expect(try await store.load().showsMenuBarIcon && refreshes == 0)
    }

    @Test func failedWindowRuleSaveRetainsDraftForExplicitRetry() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileConfigurationStore(url: url), host = HostSession(store: store)
        await host.start()
        defer { host.stop() }
        // A regular file's parent cannot be used as a directory. Exercise a real failed atomic save.
        let parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: parent, options: .withoutOverwriting)
        var rules = host.configuration.workspaces
        rules.excludedApps.insert("test.excluded")
        #expect(await !host.setWorkspacePreferences(rules))
        #expect(host.unsavedWorkspacePreferences == rules && host.configuration.workspaces != rules)
        try FileManager.default.removeItem(at: parent)
        #expect(await host.setWorkspacePreferences(host.workspacePreferencesDraft))
        let persisted = try await store.load().workspaces
        #expect(host.unsavedWorkspacePreferences == nil && persisted == rules)
    }
    @Test func legacyHiddenSidebarMigratesToVisibleMinimizedRail() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileConfigurationStore(url: url)
        var legacy = HostConfiguration()
        legacy.surfaceHidden = true
        try await store.save(legacy)
        var object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object.removeValue(forKey: "surfaceMinimized")
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        let migrated = try await store.load()
        #expect(migrated.surfaceMinimized)
        #expect(!migrated.surfaceHidden)
        try await store.save(migrated)
        #expect(try await store.load() == migrated)
    }

    @Test func preVisibilityConfigurationStillLoadsAndOversizedInputIsProtected() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileConfigurationStore(url: url)
        try await store.save(.init())
        var object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object["surfaceHidden"] = nil
        object["candidateTrayConnected"] = nil
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        #expect(try await !store.load().surfaceHidden)
        #expect(try await store.load().candidateTrayConnected)
        let oversized = Data(repeating: 32, count: 200_000)
        try oversized.write(to: url)
        let host = HostSession(store: store)
        await host.start()
        await host.setSurfaceHidden(true)
        #expect(host.configurationProtected)
        #expect(try Data(contentsOf: url) == oversized)
        host.stop()
    }
    @Test func restartKeepsExplicitTrayDisconnectAndSpaceDismissal() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileConfigurationStore(url: url)
        let host = HostSession(store: store)
        await host.start()
        var secondary = DisplaySettings()
        secondary.policy = .pinned
        secondary.spacesDismissed = true
        await host.setDisplaySettings(secondary, id: "secondary")
        await host.setCandidateTrayConnected(false)
        host.stop()

        let config = try await store.load()
        var panels = MultiDisplayPresentationCoordinator()
        let rect = SurfaceRect(width: 900, height: 700)
        let screens = ["resident", "secondary"].map { ScreenGeometry(id: $0, frame: rect, visibleFrame: rect) }
        let plans = panels.resolve(screens: screens, preferred: "resident", settings: config.displays,
                                   demand: ["secondary": .init(windows: 4, complete: true)], hidden: false,
                                   voice: true, tray: true, spacesEnabled: true, uptime: 1)
        #expect(!config.candidateTrayConnected)
        #expect(plans.first(where: { $0.id == "secondary" })?.content == .hidden)
    }

    private func temporaryURL() -> URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(ProcessInfo.processInfo.environment["NEARPANE_TEST_DIRECTORY"] ?? ".build/test-data").appendingPathComponent("\(UUID())/configuration.json")
    }

    @Test func testMissingConfigurationUsesSafeDefaultsWithoutWriting() async throws {
        let url = temporaryURL()
        let result = try await FileConfigurationStore(url: url).load()
        #expect(result == HostConfiguration())
        #expect(!(FileManager.default.fileExists(atPath: url.path)))
    }

    @Test func testFileRoundTripRestoresPlacementEnabledOrderAndPinning() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileConfigurationStore(url: url)
        var configuration = HostConfiguration()
        configuration.edge = .left
        configuration.preferredDisplayID = "persistent-display-uuid"
        configuration.fixture = .threeDisplays
        configuration.modules = [.init(id: BuiltinCatalog.clock, enabled: true, pinned: false),
                                 .init(id: BuiltinCatalog.notes, enabled: false)]
        try await store.save(configuration)
        #expect(try await store.load() == configuration)
        configuration.edge = .right
        try await store.save(configuration)
        #expect(try await store.load() == configuration)
        let text = try String(contentsOf: url, encoding: .utf8)
        for forbidden in ["runtimeID", "sessionID", "transcript", "windowID", "token", "granted"] {
            #expect(!(text.contains(forbidden)))
        }
    }

    @Test func testFutureSchemaAndDuplicateIDsAreRejectedWithoutReplacingFile() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = FileConfigurationStore(url: url)
        try await store.save(HostConfiguration())
        let before = try Data(contentsOf: url)
        var future = HostConfiguration(); future.version = 999
        await #expect(throws: (any Error).self) { try await store.save(future) }
        var duplicates = HostConfiguration()
        duplicates.modules = [.init(id: "a", enabled: true), .init(id: "a", enabled: false)]
        await #expect(throws: (any Error).self) { try await store.save(duplicates) }
        #expect(try Data(contentsOf: url) == before)
        try JSONEncoder().encode(future).write(to: url)
        await #expect(throws: (any Error).self) { try await store.load() }
    }

    @Test func testCorruptConfigurationIsPreservedThroughHostChanges() async throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let corrupt = Data("{broken-file-retain-me".utf8)
        try corrupt.write(to: url)
        let host = HostSession(store: FileConfigurationStore(url: url))
        await host.start()
        #expect(host.configurationProtected)
        let original = host.registry.preferences
        #expect(await host.handle(.setEnabled(BuiltinCatalog.notes, true)) == .rejected(.configurationWriteFailed))
        #expect(await host.handle(.setPinned(BuiltinCatalog.notes, true)) == .rejected(.configurationWriteFailed))
        #expect(await host.handle(.move(BuiltinCatalog.notes, -1)) == .rejected(.configurationWriteFailed))
        #expect(host.registry.preferences == original)
        #expect(await host.handle(.collapse) == .accepted)
        await host.setPlacement(edge: .left, displayID: nil)
        #expect(await host.finishConfigurationSaving())
        #expect(await host.stopAfterSavingConfiguration())
        #expect(!host.isRunning)
        #expect(try Data(contentsOf: url) == corrupt)
    }

    @Test func testSaveFailureDoesNotTerminateHostOrChangeEffectiveConfiguration() async {
        let host = HostSession(store: FailingSaveStore())
        await host.start()
        let before = host.configuration
        #expect(await !host.setPlacement(edge: .left, displayID: "missing-display"))
        #expect(await !host.setSurfaceMinimized(true))
        #expect(host.configurationSaveFailed)
        #expect(host.isRunning)
        #expect(host.configuration == before)
        host.stop()
    }
}

@MainActor
private struct FailingSaveStore: ConfigurationStore {
    func load() async throws -> HostConfiguration { HostConfiguration() }
    func save(_ configuration: HostConfiguration) async throws { throw SampleFailure.injected }
}
