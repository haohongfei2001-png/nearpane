import Foundation
import os
import Testing
@testable import NearpaneCore

@MainActor
@Suite(.serialized)
struct ConfigurationTests {
    @Test func replacingTheSettingsDirectoryMustNotAdoptOrEditAnotherProfilesDocument() async throws {
        let file = temporaryURL(), fm = FileManager.default
        let original = file.deletingLastPathComponent()
        let moved = original.appendingPathExtension("moved")
        let other = temporaryURL()
        defer {
            for directory in [original, moved, other.deletingLastPathComponent()] { try? fm.removeItem(at: directory) }
        }
        let live = FileConfigurationStore(url: file, activeProfile: true)
        try await live.save(.init())
        var setting = try await live.load()
        setting.showsDotShortcut.toggle()
        try await FileConfigurationStore(url: other).save(setting)
        let bytes = try Data(contentsOf: other)
        try fm.moveItem(at: original, to: moved)
        try fm.createSymbolicLink(at: original, withDestinationURL: other.deletingLastPathComponent())
        await #expect(throws: (any Error).self) { try await FileConfigurationStore(url: file, activeProfile: true).load() }
        await #expect(throws: (any Error).self) { try await live.save(.init()) }
        #expect(try Data(contentsOf: other) == bytes)
    }

    @Test(arguments: ["future", "truncated", "current-field", "missing", "valid"])
    func liveSettingsCannotReplaceAProfileThatBecameUnreadableAfterStartup(_ replacement: String) async throws {
        let file = temporaryURL(), fm = FileManager.default
        defer { try? fm.removeItem(at: file.deletingLastPathComponent()) }
        let active = FileConfigurationStore(url: file, activeProfile: true)
        var initial = HostConfiguration()
        initial.modules = PublicReleasePreset.hostModuleOrder.map { .init(id: $0, enabled: false) }
        initial.showsMenuBarIcon = false
        try await active.save(initial)
        let original = try Data(contentsOf: file)
        let host = HostSession(store: active, includeSampleModules: false, publicRelease: true)
        await host.start()
        defer { host.stop() }
        try #require(host.isRunning && !host.configurationProtected)
        let changed: Data?
        if replacement == "missing" {
            try fm.removeItem(at: file)
            changed = nil
        } else {
            var current = initial
            if replacement == "future" { current.version += 1 }
            if replacement == "current-field" {
                var display = DisplaySettings()
                display.glass.innerTransparency = 101
                current.displays["primary"] = display
            }
            let bytes = try replacement == "truncated" ? Data("{".utf8) : JSONEncoder().encode(current)
            try bytes.write(to: file, options: .atomic)
            changed = bytes
        }
        await host.setAccent(.purple)
        if replacement == "valid" {
            #expect(host.configuration.accent == .purple)
            #expect(try await active.load().accent == .purple)
            #expect(await host.stopAfterSavingConfiguration())
            return
        }
        #expect(host.configuration.accent == initial.accent && host.configurationSaveFailed)
        if let changed {
            #expect(try Data(contentsOf: file) == changed)
        } else {
            #expect(!fm.fileExists(atPath: file.path))
        }
        // A rejected visual preference did not become a live state and cannot
        // prevent an unrelated normal exit.
        #expect(await host.stopAfterSavingConfiguration())
        if replacement == "missing" {
            await host.start()
            #expect(host.configurationProtected && host.registry.preferences.allSatisfy { !$0.enabled })
            #expect(!fm.fileExists(atPath: file.path))
            #expect(await host.stopAfterSavingConfiguration())
        }
        try original.write(to: file, options: .atomic)
        await host.start()
        try #require(host.isRunning && !host.configurationProtected)
        await host.setAccent(.purple)
        #expect(host.configuration.accent == .purple)
        #expect(try await active.load().showsMenuBarIcon == false)
        #expect(try await active.load().accent == .purple)
        #expect(await host.stopAfterSavingConfiguration())
    }

    @Test func aPipeInPlaceOfSettingsCannotHoldStartupOrAnotherProfilesWrites() async throws {
        let url = temporaryURL(), other = temporaryURL()
        let fm = FileManager.default
        defer {
            try? fm.removeItem(at: url.deletingLastPathComponent())
            try? fm.removeItem(at: other.deletingLastPathComponent())
        }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(mkfifo(url.path, 0o600) == 0)
        let fd = open(url.path, O_RDWR | O_NONBLOCK)
        try #require(fd >= 0)
        // Release a blocking old reader even if the regression returns.
        let closed = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(900)) {
            closed.withLock { $0 = true }
            Darwin.close(fd)
        }
        let host = HostSession(store: FileConfigurationStore(url: url, activeProfile: true), publicRelease: true)
        await host.start()
        defer { host.stop() }
        try await FileConfigurationStore(url: other).save(.init())
        #expect(!closed.withLock { $0 })
        #expect(host.configurationProtected && host.registry.preferences.allSatisfy { !$0.enabled })
        #expect(await host.stopAfterSavingConfiguration())
        var info = stat()
        #expect(lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFIFO)
    }

    @Test(arguments: ["symbolic", "dangling", "hard", "pipe"])
    func linkedOrSpecialSettingsAreNeverAdoptedOrSilentlyReplaced(_ kind: String) async throws {
        let file = temporaryURL(), fm = FileManager.default
        let directory = file.deletingLastPathComponent()
        defer { try? fm.removeItem(at: directory) }
        let original = directory.appendingPathComponent("other.json")
        var config = HostConfiguration()
        config.modules = [.init(id: BuiltinCatalog.memo, enabled: true)]
        try await FileConfigurationStore(url: original).save(config)
        let bytes = try Data(contentsOf: original)
        let store = FileConfigurationStore(url: file, activeProfile: true)
        try await store.save(config)
        _ = try await store.load()
        try fm.removeItem(at: file)
        switch kind {
        case "hard": try fm.linkItem(at: original, to: file)
        case "pipe": try #require(mkfifo(file.path, 0o600) == 0)
        default: try fm.createSymbolicLink(at: file, withDestinationURL:
            kind == "symbolic" ? original : directory.appendingPathComponent("missing"))
        }
        var initial = stat(), current = stat()
        try #require(lstat(file.path, &initial) == 0)
        if kind != "pipe" {
            let reader = FileConfigurationStore(url: file, activeProfile: true)
            await #expect(throws: (any Error).self) { try await reader.load() }
        }
        config.modules[0].enabled = false
        await #expect(throws: (any Error).self) { try await store.save(config) }
        #expect(lstat(file.path, &current) == 0 && current.st_ino == initial.st_ino)
        #expect(try Data(contentsOf: original) == bytes)
        try fm.removeItem(at: file)
        try bytes.write(to: file)
        try await store.save(config)
        #expect(try await store.load().modules == config.modules)
    }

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

    @Test func retiredValuesRecoverOnlyInTheActiveProfileAndPreserveOriginalBytes() async throws {
        let url = temporaryURL(), folder = url.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        var saved = HostConfiguration(), display = DisplaySettings()
        saved.modules = PublicReleasePreset.hostModuleOrder.map { ModulePreference(id: $0, enabled: false) }
        saved.showsMenuBarIcon = false
        saved.edge = .left
        display.fullscreenTools.enabled = false
        display.retiredGlassOverrides = .init()
        display.retiredGlassOverrides?.innerTransparency = 101
        display.retiredVisualOverrides = [.sideInset: .init(-1), .textSize: .init(14)]
        saved.displays["primary"] = display
        let original = try JSONEncoder().encode(saved)
        try original.write(to: url)
        let strict = FileConfigurationStore(url: url)
        await #expect(throws: ConfigurationError.invalid) { try await strict.load() }
        let active = FileConfigurationStore(url: url, activeProfile: true)
        let recovered = try await active.load()
        #expect(recovered.displays["primary"]?.retiredVisualOverrides == [.textSize: .init(14)])
        #expect(recovered.displays["primary"]?.retiredGlassOverrides == nil)
        #expect(try Data(contentsOf: url) == original)
        let host = HostSession(store: active, includeSampleModules: false, publicRelease: true)
        await host.start()
        #expect(!host.configurationProtected && !host.configuration.showsMenuBarIcon)
        #expect(host.configuration.edge == .left && !host.panelPresentationSettings(on: "primary").fullscreenTools.enabled)
        #expect(host.registry.preferences.allSatisfy { !$0.enabled })
        await host.setAccent(.purple)
        #expect(await host.stopAfterSavingConfiguration())
        let reopened = try await strict.load()
        #expect(reopened.accent == .purple && reopened.edge == .left && !reopened.showsMenuBarIcon)
        #expect(reopened.modules.allSatisfy { !$0.enabled })
        let copies = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("host-configuration-recovery-") }
        try #require(copies.count == 1)
        #expect(try Data(contentsOf: copies[0]) == original)
    }

    @Test(arguments: ["truncated", "future", "current-field"])
    func unreadableStablePreferencesDoNotReapplyInstallDefaults(_ failure: String) async throws {
        let url = temporaryURL(), folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var value = HostConfiguration()
        if failure == "future" { value.version += 1 }
        if failure == "current-field" {
            var display = DisplaySettings()
            display.glass.innerTransparency = 101
            display.retiredVisualOverrides[.sideInset] = .init(-1)
            value.displays["primary"] = display
        }
        let bytes = try failure == "truncated" ? Data("{".utf8) : JSONEncoder().encode(value)
        try bytes.write(to: url)
        var starts = 0
        let host = HostSession(store: FileConfigurationStore(url: url, activeProfile: true),
            includeSampleModules: false, coreFactories: [
                BuiltinCatalog.lyrics: { starts += 1; return SampleModule(message: "music") },
                BuiltinCatalog.memo: { starts += 1; return SampleModule(message: "memo") }
            ], publicRelease: true)
        await host.start()
        #expect(host.configurationProtected && starts == 0)
        #expect(!host.configuration.showsMenuBarIcon && !host.panelPresentationSettings(on: "any").fullscreenTools.enabled)
        #expect(host.registry.preferences.count == 4 && host.registry.preferences.allSatisfy { !$0.enabled })
        #expect(await host.handle(.setEnabled(BuiltinCatalog.memo, true)) == .rejected(.configurationWriteFailed))
        #expect(await host.handle(.setEnabled(BuiltinCatalog.memo, false)) == .accepted)
        #expect(await host.stopAfterSavingConfiguration())
        #expect(try Data(contentsOf: url) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [url.lastPathComponent])
        var restored = HostConfiguration()
        restored.modules = [.init(id: BuiltinCatalog.memo, enabled: true), .init(id: BuiltinCatalog.lyrics, enabled: false)]
        try await FileConfigurationStore(url: url).save(restored)
        await host.start()
        #expect(!host.configurationProtected && starts == 1 && host.configuration.showsMenuBarIcon)
        #expect(host.registry.states[BuiltinCatalog.memo] == .resident)
        #expect(host.registry.states[BuiltinCatalog.lyrics] == .disabled)
        host.stop()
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
        #expect(await host.handle(.setInStatusMenu(BuiltinCatalog.notes, true)) == .rejected(.configurationWriteFailed))
        #expect(await host.handle(.move(BuiltinCatalog.notes, -1)) == .rejected(.configurationWriteFailed))
        #expect(host.registry.preferences == original)
        #expect(await host.handle(.collapse) == .accepted)
        await host.setPlacement(edge: .left, displayID: nil)
        #expect(await host.finishConfigurationSaving())
        #expect(await host.stopAfterSavingConfiguration())
        #expect(!host.isRunning)
        #expect(try Data(contentsOf: url) == corrupt)
    }

    @Test func dotStopsBeforeWritingAndOnlyAFullSuccessfulSaveSettlesTheChoice() async throws {
        let store = DotWriteFixture()
        let host = HostSession(store: store, includeSampleModules: false, publicRelease: true)
        await host.start()
        defer { host.stop() }
        try #require(host.configuration.showsDotShortcut)
        store.reject = true
        #expect(await !host.setShowsDotShortcut(false))
        #expect(!host.configuration.showsDotShortcut && host.dotDisablePending)
        #expect(await !host.setShowsDotShortcut(true))
        #expect(!host.configuration.showsDotShortcut && host.dotDisablePending)
        store.reject = false
        #expect(await host.setShowsMenuBarIcon(!host.configuration.showsMenuBarIcon))
        #expect(!host.dotDisablePending && !store.value.showsDotShortcut)
        #expect(await host.setShowsDotShortcut(true))
        #expect(host.configuration.showsDotShortcut && store.value.showsDotShortcut)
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

@MainActor private final class DotWriteFixture: ConfigurationStore {
    var reject = false
    var value = HostConfiguration()
    init() { value.showsDotShortcut = true }
    func load() async throws -> HostConfiguration { value }
    func save(_ configuration: HostConfiguration) async throws {
        if reject { throw SampleFailure.injected }
        value = configuration
    }
}

@MainActor
private struct FailingSaveStore: ConfigurationStore {
    func load() async throws -> HostConfiguration { HostConfiguration() }
    func save(_ configuration: HostConfiguration) async throws { throw SampleFailure.injected }
}
