import Foundation
import Darwin
import Testing
@testable import NearpaneHost
@testable import NearpaneCore

#if canImport(SaytileKit)
import SQLite3
import NearpaneTray

@MainActor struct CandidateProfileFirstRunTests {
    @Test func losingOnlyStableSettingsDoesNotReinstallTheFirstRunPreset() async throws {
        let home = try emptyHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let profile = try await CandidateProfile.open(in: home, publicRelease: true)
        let generation = profile.1
        let file = generation.appendingPathComponent("Nearpane/host-configuration.json")
        var starts = 0
        func session() -> HostSession {
            HostSession(store: FileConfigurationStore(url: file, activeProfile: true),
                        includeSampleModules: false, coreFactories: [
                            BuiltinCatalog.lyrics: { starts += 1; return SampleModule(message: "music") },
                            BuiltinCatalog.memo: { starts += 1; return SampleModule(message: "memo") }
                        ], publicRelease: true)
        }
        let fresh = session()
        await fresh.start()
        #expect(!fresh.configurationProtected && starts == 2)
        #expect(await fresh.handle(.setEnabled(BuiltinCatalog.lyrics, false)) == .accepted)
        #expect(await fresh.stopAfterSavingConfiguration())
        let saved = try Data(contentsOf: file)
        try FileManager.default.removeItem(at: file)
        starts = 0
        // A cold open still has to reject an incomplete generation. Also cover
        // loss AFTER lease validation, before the host's asynchronous read.
        #expect(throws: (any Error).self) { try profile.0.activeGeneration(publicRelease: true) }
        for _ in 0..<2 {
            let existing = session()
            await existing.start()
            #expect(existing.configurationProtected && starts == 0)
            #expect(!existing.configuration.showsMenuBarIcon)
            #expect(!existing.panelPresentationSettings(on: "primary").fullscreenTools.enabled)
            #expect(existing.registry.preferences.allSatisfy { !$0.enabled })
            #expect(await existing.stopAfterSavingConfiguration())
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
        try saved.write(to: file, options: .atomic)
        #expect(try profile.0.activeGeneration(publicRelease: true).path == generation.path)
        starts = 0
        let restored = session()
        await restored.start()
        #expect(!restored.configurationProtected && starts == 1)
        #expect(restored.registry.states[BuiltinCatalog.lyrics] == .disabled)
        #expect(await restored.stopAfterSavingConfiguration())
        withExtendedLifetime(profile) {}
    }

    @Test(arguments: ["corrupt", "missing-assets"])
    func publicLaunchIsIndependentOfAnUnusableScreenshotStore(_ failure: String) async throws {
        let home = try emptyHome()
        defer { try? FileManager.default.removeItem(at: home) }
        var first: (ProfileLease, URL)? = try await CandidateProfile.open(in: home, publicRelease: true)
        let generation = try #require(first?.1)
        let library = generation.appendingPathComponent("Riftlet")
        let db = library.appendingPathComponent("queue.sqlite")
        let config = generation.appendingPathComponent("Nearpane/host-configuration.json")
        let original = try Data(contentsOf: config)
        first = nil
        if failure == "corrupt" {
            try Data("damaged index".utf8).write(to: db)
        } else {
            var handle: OpaquePointer?
            try #require(sqlite3_open(db.path, &handle) == SQLITE_OK)
            defer { sqlite3_close(handle) }
            try #require(sqlite3_exec(handle, """
                PRAGMA user_version=7;
                CREATE TABLE metadata(key TEXT PRIMARY KEY, value TEXT);
                INSERT INTO metadata VALUES ('mode','production');
                """, nil, nil, nil) == SQLITE_OK)
        }
        let damaged = try Data(contentsOf: db)
        let reopened = try await CandidateProfile.open(in: home, publicRelease: true)
        defer { withExtendedLifetime(reopened.0) {} }
        #expect(reopened.1.path == generation.path)
        #expect(try Data(contentsOf: config) == original)
        #expect(throws: (any Error).self) { try ProfileLease(root: reopened.0.root) }
        let tray = TrayModule(existingRoot: library, localOnly: true)
        try tray.start()
        for _ in 0..<2 {
            await tray.connect()
            #expect(!tray.connected && !tray.collectionEnabled && tray.issue != nil)
            #expect(try Data(contentsOf: db) == damaged)
        }
        tray.stop()
        await tray.finishStopping()
        #expect(try Data(contentsOf: config) == original)
    }

    private func emptyHome() throws -> URL {
        // Canonicalize only the trusted system temp base. Foundation can retain
        // /var's system alias; the real factory's SQLite NOFOLLOW reads must not
        // mistake that fixture alias for a redirected profile directory.
        let base = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(base) }
        let root = URL(fileURLWithPath: String(cString: base), isDirectory: true)
            .appendingPathComponent("nearpane-first-profile-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    @Test func missingLibraryAndSupportAreCreatedBeforeAtomicProfilePublication() async throws {
        let fm = FileManager.default, home = try emptyHome()
        defer { try? fm.removeItem(at: home) }
        let library = home.appendingPathComponent("Library")
        let support = library.appendingPathComponent("Application Support")
        #expect(!fm.fileExists(atPath: library.path))
        // Exercise the real profile factory. The test bundle selects its normal
        // development seed; the missing-parent path is shared with the signed
        // public preset and is rechecked by the real first-launch acceptance.
        var first: (ProfileLease, URL)? = try await CandidateProfile.open(in: support)
        let generation = first!.1
        let root = support.appendingPathComponent(CandidateProfile.containerName)
        let initialIndex = try Data(contentsOf: root.appendingPathComponent("profile-index.json"))
        #expect(fm.fileExists(atPath: generation.appendingPathComponent("profile.version").path))
        #expect(try first!.0.activeGeneration().path == generation.path)
        do {
            _ = try await CandidateProfile.open(in: support)
            Issue.record("A second active profile writer must still be rejected.")
        } catch {
            #expect((error as NSError).domain == "Nearpane.Profile")
        }
        first = nil
        let reopened = try await CandidateProfile.open(in: support)
        #expect(reopened.1.path == generation.path)
        #expect(try Data(contentsOf: root.appendingPathComponent("profile-index.json")) == initialIndex)
        #expect(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("generations").path) == [generation.lastPathComponent])
        #expect(try fm.contentsOfDirectory(atPath: support.path) == [CandidateProfile.containerName])
        withExtendedLifetime(reopened.0) {}
    }

    @Test func damagedConfigurationIsPreservedAcrossContentionAndReopen() async throws {
        let home = try emptyHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support")
        var first: (ProfileLease, URL)? = try await CandidateProfile.open(in: support)
        let generation = try #require(first?.1)
        let file = generation.appendingPathComponent("Nearpane/host-configuration.json")
        let bytes = Data("{truncated".utf8)
        try bytes.write(to: file, options: .atomic)
        do {
            _ = try await CandidateProfile.open(in: support)
            Issue.record("A second writer must be refused before loading settings")
        } catch {
            #expect((error as NSError).domain == "Nearpane.Profile")
        }
        #expect(try Data(contentsOf: file) == bytes)
        first = nil
        let reopened = try await CandidateProfile.open(in: support)
        defer { withExtendedLifetime(reopened.0) {} }
        #expect(reopened.1.path == generation.path)
        let host = HostSession(store: FileConfigurationStore(url: file, activeProfile: true))
        await host.start()
        #expect(host.configurationProtected)
        #expect(await host.stopAfterSavingConfiguration())
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test(arguments: ["regular-file", "directory-link", "dangling-link"])
    func invalidLibraryParentsAreRejectedWithoutCreatingATarget(_ kind: String) async throws {
        let fm = FileManager.default, home = try emptyHome()
        defer { try? fm.removeItem(at: home) }
        let library = home.appendingPathComponent("Library")
        let outside = home.appendingPathComponent("outside")
        let marker = Data("existing parent must not be replaced".utf8)
        if kind == "regular-file" {
            try marker.write(to: library)
        } else {
            if kind == "directory-link" { try fm.createDirectory(at: outside, withIntermediateDirectories: false) }
            try fm.createSymbolicLink(at: library, withDestinationURL: outside)
        }
        do {
            _ = try await CandidateProfile.open(in: library.appendingPathComponent("Application Support"))
            Issue.record("A file or symbolic link must not become the profile parent.")
        } catch {}
        #expect(!fm.fileExists(atPath: outside.appendingPathComponent("Application Support").path))
        if kind == "regular-file" { #expect(try Data(contentsOf: library) == marker) }
        if kind == "dangling-link" { #expect(!fm.fileExists(atPath: outside.path)) }
        #expect(try fm.contentsOfDirectory(atPath: home.path).allSatisfy { !$0.hasPrefix(".nearpane-alpha-") })
    }
}
#endif
