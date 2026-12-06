import Foundation
import Testing
import RiftletCore
@testable import NearpaneTray

@Suite(.serialized)
@MainActor
struct SettingsPreferencePersistenceTests {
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

        // Both boards use one compatibility document, but own separate values.
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        files.setFileDisplaySeconds(60)
        screenshots.setScreenshotDisplaySeconds(nil)
        let saved = try TrayDisplayPreferences.load(in: root)
        #expect(saved.screenshotSeconds == nil && saved.fileSeconds == 60)
        let capture = try ScreenshotEntryPreferences.load(from: captureURL)
        #expect(capture.defaultMode == .fullScreen && !capture.builtInScreenshotEnabled)

        let reopened = TrayModule(existingRoot: root, productAttachments: true)
        #expect(reopened.defaultCapture == .fullScreen && reopened.screenshotDisplaySeconds == nil)
        #expect(reopened.preferencesIssue == nil && screenshots.preferencesIssue == nil)
        #expect(!screenshots.active && !screenshots.connected && !screenshots.captureSessionActive)
        #expect(!files.active)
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

    @Test func failedPreferenceWritesPreserveTheEffectiveChoiceAndCanBeRetried() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try TrayDisplayPreferences(screenshotSeconds: 60, fileSeconds: 600).save(in: root)
        let screenshots = TrayModule(existingRoot: root, productAttachments: true)
        let files = FileTrayModule(existingRoot: root.appendingPathComponent("files"))
        let settingsURL = root.appendingPathComponent(TrayDisplayPreferences.filename)
        let original = try Data(contentsOf: settingsURL)
        let invalid = Data("unreadable preferences".utf8)
        try invalid.write(to: settingsURL)
        screenshots.setScreenshotDisplaySeconds(300)
        screenshots.setFileDisplaySeconds(300)
        files.setFileDisplaySeconds(300)
        #expect(screenshots.screenshotDisplaySeconds == 60 && files.fileDisplaySeconds == 600)
        #expect(screenshots.preferencesIssue != nil && files.preferencesIssue != nil)
        #expect(try Data(contentsOf: settingsURL) == invalid)
        try original.write(to: settingsURL)
        screenshots.setScreenshotDisplaySeconds(300)
        #expect(screenshots.preferencesIssue?.contains("文件显示时间") == true)
        screenshots.setFileDisplaySeconds(300)
        files.setFileDisplaySeconds(300)
        #expect(screenshots.preferencesIssue == nil && files.preferencesIssue == nil)
        #expect(screenshots.screenshotDisplaySeconds == 300 && files.fileDisplaySeconds == 300)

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
