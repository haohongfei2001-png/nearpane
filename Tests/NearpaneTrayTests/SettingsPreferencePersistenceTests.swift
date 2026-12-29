import Foundation
import Testing
import RiftletCore
@testable import NearpaneTray

@Suite(.serialized)
@MainActor
struct SettingsPreferencePersistenceTests {
    @Test(arguments: ["{}", #"{"defaultMode":"region","builtInScreenshotEnabled":false}"#])
    func missingVersionRequiresExplicitRepairAndPreservesOriginal(_ raw: String) throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("capture-entry-settings.json")
        let original = Data(raw.utf8)
        try original.write(to: url)
        let module = TrayModule(existingRoot: root, productAttachments: true)
        #expect(module.canRepairCapturePreferences && module.captureSettingsUnavailable)
        #expect(!module.captureEntry && !module.collectionEnabled)
        #expect(try Data(contentsOf: url) == original)
        module.setBuiltInCaptureEnabled(true)
        #expect(!module.captureSettingsUnavailable && !module.collectionEnabled)
        let backup = try #require(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("capture-entry-recovery-") })
        #expect(try Data(contentsOf: backup) == original)
        let reopened = TrayModule(existingRoot: root, productAttachments: true)
        #expect(!reopened.captureSettingsUnavailable && reopened.preferencesIssue == nil)
        #expect(try ScreenshotEntryPreferences.load(from: url).builtInScreenshotEnabled)
    }

    @Test func brokenCapturePreferenceDoesNotBlockArchiveOrStartCapture() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try ExistingLibrary.open(root, createIfMissing: true)
        try await library.store.saveCheckpoint(Data("keep".utf8), for: "retained")
        library.lock.close()
        let url = root.appendingPathComponent("capture-entry-settings.json")
        let original = Data("{truncated".utf8)
        try original.write(to: url)
        let module = TrayModule(existingRoot: root, localOnly: true)
        await module.openArchive()
        let session = try #require(module.archiveSession)
        #expect(try await module.archivePage(offset: 0, session: session).entries.isEmpty)
        #expect(!module.captureEntry && !module.active && module.canRepairCapturePreferences)
        module.closeArchive()
        await module.finishStopping()
        try module.start()
        await module.connect()
        try #require(module.connected && !module.captureEntry)
        module.startBoardCapture()
        module.captureFromFullscreen()
        module.setDefaultCapture(.fullScreen)
        #expect(!module.captureSessionActive && !module.captureEntry)
        #expect(try Data(contentsOf: url) == original)
        module.setBuiltInCaptureEnabled(true)
        #expect(module.captureEntry && !module.captureSessionActive && module.preferencesIssue == nil)
        let backup = try #require(FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("capture-entry-recovery-") })
        #expect(try Data(contentsOf: backup) == original)
        module.stop()
        await module.finishStopping()
        let saved = try ExistingLibrary.open(root)
        #expect(try await saved.store.checkpoint(for: "retained") == Data("keep".utf8))
        saved.lock.close()
        let newer = Data(#"{"version":2,"defaultMode":"window","builtInScreenshotEnabled":false}"#.utf8)
        try newer.write(to: url)
        let future = TrayModule(existingRoot: root, localOnly: true)
        #expect(!future.canRepairCapturePreferences && future.captureSettingsUnavailable)
        future.setBuiltInCaptureEnabled(true)
        #expect(try Data(contentsOf: url) == newer)
    }

    @Test func legacyOffNeedsExplicitEnableEvenAfterModeChangeAndReconnect() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try ExistingLibrary.open(root, createIfMissing: true)
        library.lock.close()
        let url = root.appendingPathComponent("capture-entry-settings.json")
        try ScreenshotEntryPreferences(defaultMode: .region, builtInScreenshotEnabled: false).save(to: url)
        let module = TrayModule(existingRoot: root, localOnly: true)
        try module.start()
        await module.connect()
        module.setDefaultCapture(.fullScreen)
        #expect(module.connected && module.builtInCaptureDisabled && !module.captureEntry)
        module.disconnect()
        await module.finishStopping()
        await module.connect()
        #expect(!module.captureEntry && module.defaultCapture == .fullScreen)
        module.setBuiltInCaptureEnabled(true)
        #expect(module.captureEntry && !module.collectionEnabled && !module.captureSessionActive)
        module.stop()
        await module.finishStopping()
        let reopened = TrayModule(existingRoot: root, localOnly: true)
        try reopened.start()
        await reopened.connect()
        #expect(reopened.captureEntry && reopened.defaultCapture == .fullScreen)
        reopened.setBuiltInCaptureEnabled(false)
        #expect(reopened.connected && !reopened.captureEntry && !reopened.captureSessionActive)
        #expect(!reopened.collectionEnabled)
        let saved = try ScreenshotEntryPreferences.load(from: url)
        #expect(!saved.builtInScreenshotEnabled && saved.defaultMode == .fullScreen)
        reopened.stop()
        await reopened.finishStopping()
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-settings-" + UUID().uuidString)
    }

    @Test func stoppedScreenshotPreferencesLoadAndSaveWithoutOpeningTheLibrary() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let captureURL = root.appendingPathComponent("capture-entry-settings.json")
        try ScreenshotEntryPreferences(defaultMode: .region, builtInScreenshotEnabled: false).save(to: captureURL)
        try TrayDisplayPreferences(screenshotSeconds: 60, fileSeconds: 600).save(in: root)

        let screenshots = TrayModule(existingRoot: root, productAttachments: true)
        #expect(screenshots.defaultCapture == .region && screenshots.screenshotDisplaySeconds == 60)
        #expect(!screenshots.active && !screenshots.connected && !screenshots.connecting)
        screenshots.setDefaultCapture(.fullScreen)
        screenshots.setScreenshotDisplaySeconds(300)

        // Simulate a pre-0.0.19 client writing the shared document. A screenshot
        // edit must keep these values without creating the retired store.
        try TrayDisplayPreferences(screenshotSeconds: 300, fileSeconds: 60, collectDownloads: true).save(in: root)
        screenshots.setScreenshotDisplaySeconds(nil)
        let saved = try TrayDisplayPreferences.load(in: root)
        #expect(saved.screenshotSeconds == nil && saved.fileSeconds == 60 && saved.collectDownloads)
        let capture = try ScreenshotEntryPreferences.load(from: captureURL)
        #expect(capture.defaultMode == .fullScreen && !capture.builtInScreenshotEnabled)

        let reopened = TrayModule(existingRoot: root, productAttachments: true)
        #expect(reopened.defaultCapture == .fullScreen && reopened.screenshotDisplaySeconds == nil)
        #expect(reopened.preferencesIssue == nil && screenshots.preferencesIssue == nil)
        #expect(!screenshots.active && !screenshots.connected && !screenshots.captureSessionActive)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("files").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("queue.sqlite").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("instance.lock").path))
    }

    @Test func aNewStoppedModuleCanSaveItsFirstPreferencesWithoutStartingCapture() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let screenshots = TrayModule(existingRoot: root, productAttachments: true)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        screenshots.setDefaultCapture(.region)
        screenshots.setScreenshotDisplaySeconds(30)
        #expect(screenshots.preferencesIssue == nil)
        #expect(try ScreenshotEntryPreferences.load(from: root.appendingPathComponent("capture-entry-settings.json")).defaultMode == .region)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == 30)
        #expect(!screenshots.active && !screenshots.connected && !screenshots.collectionEnabled)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("queue.sqlite").path))
    }

    @Test func aHostDataFolderReachedThroughAnAliasCanSavePreferences() throws {
        let parent = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: parent) }
        let root = parent.appendingPathComponent("data")
        let alias = parent.appendingPathComponent("linked-data")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root)
        let screenshots = TrayModule(existingRoot: alias, productAttachments: true)
        screenshots.setDefaultCapture(.region)
        screenshots.setScreenshotDisplaySeconds(30)
        #expect(screenshots.preferencesIssue == nil)
        #expect(try ScreenshotEntryPreferences.load(from: root.appendingPathComponent("capture-entry-settings.json")).defaultMode == .region)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == 30)
        #expect(!screenshots.active && !screenshots.connected)
    }

    @Test func stoppingKeepsThePreferenceDestinationAndDoesNotReconnectOnEdit() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var opens = 0
        let screenshots = TrayModule(productAttachments: true, preferencesRoot: root) { change, report in
            opens += 1
            return TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .granted }, notify: change, report: report)
        }
        try screenshots.start()
        await screenshots.connect()
        #expect(screenshots.connected && opens == 1)
        screenshots.setDefaultCapture(.region)
        screenshots.stop()
        await screenshots.finishStopping()
        screenshots.setDefaultCapture(.fullScreen)
        screenshots.setScreenshotDisplaySeconds(600)
        #expect(opens == 1 && !screenshots.active && !screenshots.connected && !screenshots.connecting)
        #expect(screenshots.preferencesIssue == nil)
        #expect(try ScreenshotEntryPreferences.load(from: root.appendingPathComponent("capture-entry-settings.json")).defaultMode == .fullScreen)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == 600)
    }

    @Test func hoverPreviewRequiresAnExplicitChoiceAndPreservesSharedPreferences() throws {
        let root = temporaryRoot(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(TrayDisplayPreferences.filename)
        let legacy = root.appendingPathComponent("lifecycle-settings.json")
        try Data(#"{"archiveAfterSeconds":300}"#.utf8).write(to: legacy)
        let initial = TrayModule(existingRoot: root, productAttachments: true)
        #expect(!initial.screenshotHoverPreview)
        initial.setScreenshotHoverPreview(true)
        #expect(try TrayDisplayPreferences.load(in: root).screenshotSeconds == 300)

        for field in ["", #","screenshotHoverPreview":"true""#, #","screenshotHoverPreview":1"#] {
            let raw = #"{"version":1,"screenshotSeconds":null,"fileSeconds":"retired","extra":42\#(field)}"#
            try Data(raw.utf8).write(to: url)
            let tray = TrayModule(existingRoot: root, productAttachments: true)
            #expect(!tray.screenshotHoverPreview && tray.screenshotDisplaySeconds == nil)
            tray.setScreenshotHoverPreview(true)
            #expect(tray.screenshotHoverPreview && tray.screenshotDisplaySeconds == nil)
            tray.setScreenshotDisplaySeconds(60)
            let reopened = TrayModule(existingRoot: root, productAttachments: true)
            #expect(reopened.screenshotHoverPreview && reopened.screenshotDisplaySeconds == 60)
            reopened.setScreenshotHoverPreview(false)
            #expect(try !TrayDisplayPreferences.forScreenshots(in: root).screenshotHoverPreview)
            let values = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            #expect(values["fileSeconds"] as? String == "retired" && values["extra"] as? Int == 42)
        }
        #expect(!initial.active && !initial.connected && !initial.collectionEnabled)
        #expect(try fm.contentsOfDirectory(atPath: root.path).count == 2)
    }

    @Test func retiredValuesCannotBlockDurationOrStartFileCollection() throws {
        let root = temporaryRoot(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(TrayDisplayPreferences.filename)
        for old in ["0", #""invalid""#] {
            let json = #"{"version":1,"screenshotSeconds":60,"fileSeconds":\#(old),"collectDownloads":true,"extra":"keep"}"#
            let bytes = Data(json.utf8)
            try bytes.write(to: url)
            let module = TrayModule(existingRoot: root, productAttachments: true)
            #expect(module.screenshotDisplaySeconds == 60 && module.preferencesIssue == nil)
            #expect(try Data(contentsOf: url) == bytes)
            for choice: TimeInterval? in [30, 300, nil] {
                module.setScreenshotDisplaySeconds(choice)
                let next = TrayModule(existingRoot: root, productAttachments: true)
                #expect(next.screenshotDisplaySeconds == choice && next.preferencesIssue == nil)
                let values = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
                #expect(values["extra"] as? String == "keep" && values["collectDownloads"] as? Bool == true)
                #expect((values["fileSeconds"] as? Int == 0 && old == "0") ||
                        (values["fileSeconds"] as? String == "invalid" && old != "0"))
            }
        }
        #expect(try fm.contentsOfDirectory(atPath: root.path) == [TrayDisplayPreferences.filename])
    }

    @Test func repairingTruncatedPreferencesPreservesBytesAndRefusesFutureFormats() throws {
        let root = temporaryRoot(), fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(TrayDisplayPreferences.filename)
        try Data("{broken".utf8).write(to: url)
        let tray = TrayModule(existingRoot: root, productAttachments: true)
        #expect(tray.preferencesIssue?.contains("重新选择") == true)
        tray.setScreenshotHoverPreview(true)
        #expect(!tray.screenshotHoverPreview)
        #expect(try Data(contentsOf: url) == Data("{broken".utf8))
        let changed = Data(#"{"version":1,"screenshotSeconds":"#.utf8)
        try changed.write(to: url)
        tray.setScreenshotDisplaySeconds(30)
        #expect(try Data(contentsOf: url) == changed)
        #expect(tray.preferencesIssue != nil)
        tray.setScreenshotDisplaySeconds(300)
        #expect(tray.screenshotDisplaySeconds == 300 && tray.preferencesIssue == nil)
        let saved = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("tray-display-recovery-") }
        try #require(saved.count == 1)
        #expect(try Data(contentsOf: saved[0]) == changed)
        #expect(TrayModule(existingRoot: root, productAttachments: true).screenshotDisplaySeconds == 300)
        let future = Data(#"{"version":2,"screenshotSeconds":600}"#.utf8)
        try future.write(to: url)
        tray.setScreenshotHoverPreview(true)
        #expect(!tray.screenshotHoverPreview)
        #expect(try Data(contentsOf: url) == future)
        for choice: TimeInterval? in [nil, 30] {
            tray.setScreenshotDisplaySeconds(choice)
            #expect(tray.preferencesIssue?.contains("不支持") == true)
            #expect(try Data(contentsOf: url) == future)
        }
        #expect(!tray.active && !tray.collectionEnabled)
    }

    @Test func failedCaptureDisableSurvivesReconnectAndModeChange() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try ExistingLibrary.open(root, createIfMissing: true)
        library.lock.close()
        let url = root.appendingPathComponent("capture-entry-settings.json")
        try ScreenshotEntryPreferences(defaultMode: .window, builtInScreenshotEnabled: true).save(to: url)
        let module = TrayModule(existingRoot: root, localOnly: true)
        try module.start()
        await module.connect()
        try #require(module.captureEntry)
        let original = try Data(contentsOf: url)
        try Data("unreadable".utf8).write(to: url)
        module.setBuiltInCaptureEnabled(false)
        #expect(!module.captureEntry && module.captureDisablePending && module.builtInCaptureDisabled)
        #expect(module.preferencesIssue?.contains("重启") == true)
        try original.write(to: url)
        module.disconnect()
        await module.finishStopping()
        await module.connect()
        #expect(!module.captureEntry && !module.collectionEnabled)
        module.setDefaultCapture(.region)
        #expect(!module.captureEntry && !module.captureDisablePending && module.defaultCapture == .region)
        let saved = try ScreenshotEntryPreferences.load(from: url)
        #expect(!saved.builtInScreenshotEnabled)
        module.stop()
        await module.finishStopping()
    }

    @Test func failedPrivacyChangeSurvivesUnrelatedPreferencesUntilRetried() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let tray = TrayModule(existingRoot: root, productAttachments: true)
        tray.setScreenshotHoverPreview(true)
        let url = root.appendingPathComponent(TrayDisplayPreferences.filename)
        let original = try Data(contentsOf: url)
        try Data("unreadable".utf8).write(to: url)
        tray.setScreenshotHoverPreview(false)
        #expect(tray.hoverDisablePending && !tray.screenshotHoverPreview && !tray.permitsHoverPreview)
        #expect(tray.preferencesIssue?.contains("重启") == true)
        try original.write(to: url)
        tray.setScreenshotDisplaySeconds(300)
        #expect(tray.screenshotDisplaySeconds == 300 && !tray.screenshotHoverPreview)
        tray.setScreenshotHoverPreview(false)
        #expect(!tray.hoverDisablePending && tray.preferencesIssue == nil)
        #expect(!TrayModule(existingRoot: root, productAttachments: true).screenshotHoverPreview)
    }

    @Test func failedPreferenceWritesPreserveTheEffectiveChoiceAndCanBeRetried() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try TrayDisplayPreferences(screenshotSeconds: 60, fileSeconds: 600).save(in: root)
        let screenshots = TrayModule(existingRoot: root, productAttachments: true)
        let settingsURL = root.appendingPathComponent(TrayDisplayPreferences.filename)
        let original = try Data(contentsOf: settingsURL)
        let invalid = Data("unreadable preferences".utf8)
        try invalid.write(to: settingsURL)
        screenshots.setScreenshotDisplaySeconds(300)
        #expect(screenshots.screenshotDisplaySeconds == 60)
        #expect(screenshots.preferencesIssue != nil)
        #expect(try Data(contentsOf: settingsURL) == invalid)
        try original.write(to: settingsURL)
        screenshots.setScreenshotDisplaySeconds(300)
        #expect(screenshots.preferencesIssue == nil)
        #expect(screenshots.screenshotDisplaySeconds == 300)
        #expect(try TrayDisplayPreferences.load(in: root).fileSeconds == 600)

        let captureURL = root.appendingPathComponent("capture-entry-settings.json")
        try FileManager.default.createDirectory(at: captureURL, withIntermediateDirectories: false)
        screenshots.setDefaultCapture(.region)
        #expect(screenshots.defaultCapture == .window && screenshots.preferencesIssue != nil)
        try FileManager.default.removeItem(at: captureURL)
        screenshots.setDefaultCapture(.region)
        #expect(screenshots.defaultCapture == .region && screenshots.preferencesIssue == nil)
        #expect(screenshots.issue == nil)
    }
}
