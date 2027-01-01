import Foundation
import Darwin
import Testing
@testable import NearpaneHost
@testable import NearpaneCore

#if canImport(SaytileKit)
import SQLite3
#if canImport(NearpaneVoice)
@testable import NearpaneVoice
@testable import SaytileKit
#endif
import NearpaneTray
@testable import NearpaneUI

@MainActor struct CandidateProfileFirstRunTests {
    @Test(arguments: ["settings", "library", "voice"])
    func failedEarlyOpenCanSaveWritingWithoutActivatingTheDamagedProfile(_ fault: String) async throws {
        let parent = try emptyHome()
        defer { try? FileManager.default.removeItem(at: parent) }
        var initial: (ProfileLease, URL)? = try await CandidateProfile.open(in: parent, publicRelease: true)
        let root = try #require(initial?.0.root)
        let generation = try #require(initial?.1)
        let directory = generation.appendingPathComponent("Nearpane")
        let book = SidebarNotebook(directory: directory)
        try #require(book.updateContinuousText("笔记"))
        _ = try #require(book.appendTaskBlock(body: "待办样本"))
        try #require(book.retrySave())
        let change = NotebookTextChange(range: NSRange(location: 2, length: 0), replacement: "续写")
        try #require(book.acceptContinuousEdit(change, text: "笔记续写") != nil)
        try #require(await book.finishSaving())
        let fm = FileManager.default
        let output = parent.appendingPathComponent("救援.txt")
        let journal = directory.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        let bytes = try Data(contentsOf: journal)
        #expect(throws: (any Error).self) { try StartupWritingCopy.save(profileRoot: root, to: output) }
        #expect(!fm.fileExists(atPath: output.path))
        let transaction = root.appendingPathComponent("transaction.json")
        try fm.createSymbolicLink(atPath: transaction.path, withDestinationPath: "missing")
        #expect(throws: (any Error).self) {
            try StartupWritingCopy.save(profileRoot: root, holding: initial?.0, to: output)
        }
        try fm.removeItem(at: transaction)
        let marker = generation.appendingPathComponent("profile.version")
        try Data("unknown".utf8).write(to: marker)
        #expect(throws: (any Error).self) {
            try StartupWritingCopy.save(profileRoot: root, holding: initial?.0, to: output)
        }
        try ProfileLease.marker.write(to: marker)
        try StartupWritingCopy.save(profileRoot: root, holding: initial?.0, to: output)
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(text.contains("笔记续写") && text.contains("[ ] 待办样本"))
        try fm.removeItem(at: output)
        initial = nil
        let file = fault == "settings" ? directory.appendingPathComponent("host-configuration.json") :
            generation.appendingPathComponent(fault == "library" ? "Riftlet/instance.lock" : "Nearpane/Voice/Saytile.sqlite")
        let backup = parent.appendingPathComponent("original")
        if fault != "voice" { try fm.moveItem(at: file, to: backup) }
        else { try fm.createDirectory(at: file, withIntermediateDirectories: true) }
        var attempts = 0
        let aborted = await LaunchRecovery.openProfile(in: parent, publicRelease: true) { url, _ in
            #expect(url.path == root.path)
            attempts += 1
            return attempts == 1
        }
        #expect(aborted == nil && attempts == 2)
        #expect(throws: (any Error).self) {
            try StartupWritingCopy.save(profileRoot: root, to: directory.appendingPathComponent("wrong.txt"))
        }
        try StartupWritingCopy.save(profileRoot: root, to: output)
        #expect(try String(contentsOf: output, encoding: .utf8) == text)
        try Data("保留".utf8).write(to: output)
        #expect(throws: (any Error).self) { try StartupWritingCopy.save(profileRoot: root, to: output) }
        #expect(try String(contentsOf: output, encoding: .utf8) == "保留")
        #expect(try Data(contentsOf: journal) == bytes)
        if fault != "voice" { try fm.moveItem(at: backup, to: file) }
        else { try fm.removeItem(at: file) }
        let retried = await LaunchRecovery.openProfile(in: parent, publicRelease: true) { _, _ in
            Issue.record("The restored generation should open"); return false
        }
        #expect(retried?.1.path == generation.path)
    }

    @Test(arguments: ["complete", "badNotes", "badTasks", "bothBad", "ambiguousJournal", "emptyHealthy"])
    func earlyWritingRescueKeepsOnlyEntireVerifiedCollections(_ fault: String) async throws {
        let parent = try emptyHome()
        defer { try? FileManager.default.removeItem(at: parent) }
        let profile = try await CandidateProfile.open(in: parent, publicRelease: true)
        let root = profile.0.root
        let directory = profile.1.appendingPathComponent("Nearpane")
        // Construct a real current checkpoint through the production notebook.
        // Do not hold a writer while testing the cold startup rescue path.
        do {
            let notebook = SidebarNotebook(directory: directory)
            if fault != "emptyHealthy" { try #require(notebook.updateContinuousText("保留的中文笔记")) }
            _ = try #require(notebook.appendTaskBlock(body: "保留的待办"))
            try #require(notebook.retrySave())
            try #require(await notebook.finishSaving())
        }
        let primary = directory.appendingPathComponent("sidebar-notebook.json")
        let journal = directory.appendingPathComponent("sidebar-notebook.journal-v2.jsonl")
        var fields = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: primary)) as? [String: Any])
        if fault == "badNotes" || fault == "bothBad" {
            fields["days"] = "不得当作健康笔记"
        }
        if ["badTasks", "bothBad", "ambiguousJournal", "emptyHealthy"].contains(fault) {
            fields["taskRecords"] = "不得当作健康待办"
        }
        if fault != "complete" {
            try JSONSerialization.data(withJSONObject: fields).write(to: primary, options: .atomic)
        }
        if fault == "ambiguousJournal" { try Data("{invalid}\n".utf8).write(to: journal) }
        let fm = FileManager.default
        let originalNames = try fm.contentsOfDirectory(atPath: directory.path).sorted()
        let originals = try originalNames.filter { $0.hasPrefix("sidebar-notebook.") }.map { name in
            (directory.appendingPathComponent(name), try Data(contentsOf: directory.appendingPathComponent(name)))
        }
        let output = parent.appendingPathComponent("局部救援.txt")
        switch fault {
        case "complete":
            let scope = try StartupWritingCopy.save(profileRoot: root, holding: profile.0, to: output)
            #expect(scope == .complete)
            #expect(try String(contentsOf: output, encoding: .utf8) ==
                NotebookRecoveryText.read(in: directory))
        case "badNotes", "badTasks":
            // The daily history path must not silently produce a partial
            // copy, even though the explicit rescue can take a healthy group.
            #expect(throws: (any Error).self) { try NotebookRecoveryText.read(in: directory) }
            let scope = try StartupWritingCopy.save(profileRoot: root, holding: profile.0, to: output)
            let text = try String(contentsOf: output, encoding: .utf8)
            #expect(text.hasPrefix("Nearpane 局部文字救援\n"))
            if fault == "badNotes" {
                #expect(scope == .tasksOnly)
                #expect(text.contains("[ ] 保留的待办") && !text.contains("保留的中文笔记"))
                #expect(text.contains("记事本未能完整核验"))
            } else {
                #expect(scope == .notesOnly)
                #expect(text.contains("保留的中文笔记") && !text.contains("保留的待办"))
                #expect(text.contains("待办未能完整核验"))
            }
            #expect(!text.contains("不得当作健康"))
            // Existing files must not become destinations of a repeat rescue.
            #expect(throws: (any Error).self) {
                try StartupWritingCopy.save(profileRoot: root, holding: profile.0, to: output)
            }
            #expect(try String(contentsOf: output, encoding: .utf8) == text)
        default:
            #expect(throws: (any Error).self) {
                try StartupWritingCopy.save(profileRoot: root, holding: profile.0, to: output)
            }
            #expect(!fm.fileExists(atPath: output.path))
        }
        for (path, bytes) in originals { #expect(try Data(contentsOf: path) == bytes) }
        #expect(try fm.contentsOfDirectory(atPath: directory.path).sorted() == originalNames)
    }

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

    #if canImport(NearpaneVoice)
    @Test func profileSwitchRetainsWriterUntilDraftAndPreferencesAreDurable() async throws {
        let root = try emptyHome()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let config = root.appendingPathComponent("host-configuration.json")
        let previous = root.appendingPathComponent("held-config.json")
        @MainActor final class SwitchStore: ConfigurationStore {
            let disk: FileConfigurationStore
            var afterSave: (() -> Void)?
            init(_ url: URL) { disk = FileConfigurationStore(url: url, activeProfile: true) }
            func load() async throws -> HostConfiguration { try await disk.load() }
            func save(_ value: HostConfiguration) async throws {
                try await disk.save(value)
                afterSave?()
            }
        }
        let store = SwitchStore(config)
        var initial = HostConfiguration()
        initial.modules = [.init(id: BuiltinCatalog.voice, enabled: true)]
        try await store.save(initial)
        let modules = EmbeddedModules(support: root, testSession: root)
        let voice = modules.voice
        let host = HostSession(store: store, includeSampleModules: false,
                               coreFactories: [BuiltinCatalog.voice: { voice }])
        await host.start()
        defer { host.stop() }
        await voice.waitForTransition()
        try #require(voice.active && !voice.isListening)
        let id = try await voice.withPanelRead { store in
            let row = try await store.createRecording()
            try await store.finishRecording(id: row.id)
            _ = try await store.saveEdit(recordingID: row.id, text: "original")
            return row.id
        }
        let edit = try #require(await voice.boardEdit(id))
        let directory = root.appendingPathComponent("Voice")
        let db = try StoreDatabase(url: directory.appendingPathComponent("Saytile.sqlite"))
        let deny = "CREATE TRIGGER refuse_draft BEFORE INSERT ON editing_drafts BEGIN SELECT RAISE(ABORT, 'fixture'); END"
        try db.execute(deny)
        voice.stageDraft(id, text: "draft one", base: edit.base)
        var withdrawals = 0
        func attempt() async -> HostAppDelegate.ProfileSwitchBlock? {
            await HostAppDelegate.stopForProfileSwitch(host: host, modules: modules) { withdrawals += 1 }
        }
        #expect(await attempt() == .voiceDraft)
        try #require(host.isRunning && voice.active && withdrawals == 0)
        #expect(voice.pendingDraftCopy == "draft one")
        try db.execute("DROP TRIGGER refuse_draft")
        try fm.moveItem(at: config, to: previous)
        let preference = "org.example.retain"
        #expect(await host.updateWorkspacePreferences { $0.excludedApps.insert(preference) } == false)
        #expect(await attempt() == .configuration)
        #expect(withdrawals == 0)
        try #require(host.isRunning && voice.active)
        #expect(host.workspacePreferencesDraft.excludedApps.contains(preference))
        #expect(!fm.fileExists(atPath: config.path))
        voice.stageDraft(id, text: "draft two", base: edit.base)
        try fm.moveItem(at: previous, to: config)
        // A new edit can arrive after the first draft drain, during the
        // settings retry. Losing this last change must also block replacement.
        try #require(await voice.finishDraftSaving())
        try db.execute(deny)
        store.afterSave = { voice.stageDraft(id, text: "last edit", base: edit.base) }
        #expect(await attempt() == .voiceDraft)
        store.afterSave = nil
        try #require(host.isRunning && voice.active && withdrawals == 0)
        #expect(await voice.finishDraftSaving() == false)
        #expect(voice.pendingDraftCopy == "last edit")
        try db.execute("DROP TRIGGER refuse_draft")
        try db.close()
        #expect(await attempt() == nil)
        #expect(withdrawals == 1 && !host.isRunning)
        await modules.finishStopping(restoreWindows: false)
        let reloaded = try await FileConfigurationStore(url: config, activeProfile: true).load()
        #expect(reloaded.workspaces.excludedApps.contains(preference))
        let reopened = try SaytileStore(directory: directory)
        #expect(try await reopened.loadDraft(recordingID: id) == "last edit")
        #expect(try await reopened.recording(id: id)?.text == "original")
        try await reopened.close()
    }
    #endif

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
