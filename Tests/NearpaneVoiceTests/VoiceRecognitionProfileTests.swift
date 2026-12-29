import Foundation
import Testing
@testable import NearpaneVoice
import SaytileKit

private final class MemoryVoiceKeys: VoiceCredentialAccess {
    var values = [UUID: String]()
    var failFor: CloudProvider?
    var unavailable = false
    var presenceChecks = 0
    var onCheck: (() -> Void)?

    func save(_ secret: String, for model: ModelConfiguration) throws {
        if model.provider == failFor { throw CocoaError(.fileWriteNoPermission) }
        values[model.id] = secret
    }
    func remove(_ model: ModelConfiguration) throws { values.removeValue(forKey: model.id) }
    func presence(_ model: ModelConfiguration) -> CloudCredentialPresence {
        presenceChecks += 1
        onCheck?()
        return unavailable ? .unavailable(-1) : (values[model.id] == nil ? .missing : .saved)
    }
}

@MainActor struct VoiceRecognitionProfileTests {
    private func root() -> URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(ProcessInfo.processInfo.environment["NEARPANE_TEST_DIRECTORY"] ?? ".build/test-data")
            .appendingPathComponent("voice-settings-" + UUID().uuidString)
    }

    @Test(arguments: ["directory", "broken", "replacement", "before-enable", "linked", "removed"])
    func clearingAuthorizationPreservesUnrelatedData(scenario: String) throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("nearpane-voice-api.json")
        let data = Data("independent file".utf8)
        let keys = MemoryVoiceKeys()
        if scenario == "directory" {
            try fm.createDirectory(at: file, withIntermediateDirectories: false)
            try data.write(to: file.appendingPathComponent("keep"))
        } else if scenario == "broken" || scenario == "linked" {
            try data.write(to: file)
            if scenario == "linked" { try fm.linkItem(at: file, to: dir.appendingPathComponent("other")) }
        }
        let profile = VoiceRecognitionProfile(directory: dir, credentials: keys)
        func enable() throws {
            _ = try profile.enable(language: .english, workspace: "", region: "",
                                   expertKey: "test-expert", fusionKey: "test-fusion", consent: true)
        }
        switch scenario {
        case "removed":
            try enable()
            try fm.removeItem(at: file)
            try profile.disable()
            #expect(!fm.fileExists(atPath: file.path) && !profile.needsCleanup)
        case "before-enable":
            try data.write(to: file)
            #expect(throws: (any Error).self) { try enable() }
        case "replacement":
            try enable()
            try data.write(to: file, options: .atomic)
            #expect(throws: (any Error).self) { try profile.disable() }
        case "broken":
            try profile.disable()
            #expect(!profile.needsCleanup)
            let retained = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            #expect(retained.count == 1)
            #expect(try retained.map { try Data(contentsOf: $0) } == [data])
        default:
            #expect(throws: (any Error).self) { try profile.disable() }
        }
        if scenario != "broken", scenario != "removed" {
            let preserved = scenario == "directory" ? file.appendingPathComponent("keep") : file
            #expect(try Data(contentsOf: preserved) == data)
        }
        #expect(!profile.enabled && keys.values.isEmpty)
    }

    @Test(arguments: ["deleted", "overwritten", "changedWhileChecking", "retry", "disabledElsewhere"])
    func staleGrantCannotAuthorizeAnotherTransmission(change: String) async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keys = MemoryVoiceKeys()
        let profile = VoiceRecognitionProfile(directory: dir, credentials: keys)
        let store = try SaytileStore(directory: dir)
        let record = try await store.createRecording()
        let config = try profile.enable(language: .english, workspace: "", region: "",
                                        expertKey: "test-1", fusionKey: "test-2", consent: true)
        try await store.authorizeCloudRecovery(recordingID: record.id, configuration: config)
        let file = dir.appendingPathComponent("nearpane-voice-api.json")
        let original = try Data(contentsOf: file)
        let replacement = Data("unrelated".utf8)
        switch change {
        case "deleted": try FileManager.default.removeItem(at: file)
        case "changedWhileChecking":
            keys.onCheck = { try? replacement.write(to: file, options: .atomic) }
        case "disabledElsewhere":
            var grant = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
            grant["enabled"] = false
            try JSONSerialization.data(withJSONObject: grant).write(to: file, options: .atomic)
        default: try replacement.write(to: file, options: .atomic)
        }
        if change == "retry" {
            await #expect(throws: (any Error).self) {
                try await profile.retryConfiguration(for: record.id, in: store)
            }
        } else {
            #expect(throws: (any Error).self) { try profile.configurationForInput() }
        }
        #expect(!profile.enabled && profile.needsCleanup && profile.issue != nil)
        #expect(try !profile.configurationForInput().cloudEnabled)
        if change != "changedWhileChecking" { #expect(keys.presenceChecks == 0) }
        if change == "changedWhileChecking" || change == "overwritten" || change == "retry" {
            #expect(try Data(contentsOf: file) == replacement)
        }
        try await store.close()
    }

    @Test func storageIdentitySurvivesCreationOfMissingAncestors() throws {
        let parent=root(), destination=parent.appendingPathComponent("generation/Voice")
        defer { try? FileManager.default.removeItem(at:parent) }
        let initial=VoiceRecognitionProfile.identifier(for:destination)
        try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
        #expect(initial == VoiceRecognitionProfile.identifier(for:destination))
    }

    @Test func newAndRestrictedHostsRemainLocalAndNeverInspectSavedKeys() throws {
        let dir = root()
        let keys = MemoryVoiceKeys()
        let profile = VoiceRecognitionProfile(directory: dir, credentials: keys)
        #expect(!profile.enabled && !profile.needsCleanup)
        #expect(try !profile.configurationForInput().cloudEnabled)
        #expect(keys.presenceChecks == 0 && keys.values.isEmpty)
        #expect(VoiceModule(directory: dir, requireExistingPermissions: true, allowAPISettings: true).recognitionProfile == nil)
        #expect(VoiceModule(directory: dir).recognitionProfile == nil)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test func invalidOrPartialConsentNeverPublishesAuthorizationAndPartialKeySavesAreRolledBack() throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keys = MemoryVoiceKeys()
        let profile = VoiceRecognitionProfile(directory: dir, credentials: keys)
        for (language, workspace, consent) in [(LanguagePreference.auto, "", true), (.chinese, "", true), (.english, "", false)] {
            #expect(throws: (any Error).self) {
                try profile.enable(language: language, workspace: workspace, region: "cn-beijing",
                                   expertKey: "test-expert", fusionKey: "test-fusion", consent: consent)
            }
        }
        keys.failFor = .openAIResponses
        #expect(throws: (any Error).self) {
            try profile.enable(language: .english, workspace: "", region: "",
                               expertKey: "test-expert", fusionKey: "test-fusion", consent: true)
        }
        #expect(keys.values.isEmpty && !profile.needsCleanup)
        #expect(!VoiceRecognitionProfile(directory: dir, credentials: keys).enabled)
    }

    @Test func explicitProfileGrantSurvivesRestartRefusesMissingKeysAndNeverFollowsACopiedDirectory() throws {
        let dir = root(), copy = root()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: copy)
        }
        let keys = MemoryVoiceKeys()
        let profile = VoiceRecognitionProfile(directory: dir, credentials: keys)
        let config = try profile.enable(language: .chinese, workspace: "test-workspace", region: "cn-beijing",
                                        expertKey: "synthetic-expert-key", fusionKey: "synthetic-fusion-key", consent: true)
        #expect(config.activeModels.map(\.provider) == [.openAIResponses, .qwenMessage])
        #expect(config.models.allSatisfy { $0.cloudConsent && $0.credentialGeneration != nil })
        #expect(!config.automaticRecovery)
        let file = dir.appendingPathComponent("nearpane-voice-api.json")
        let metadata = try String(contentsOf: file, encoding: .utf8)
        #expect(!metadata.contains("synthetic-expert-key") && !metadata.contains("synthetic-fusion-key"))
        let restored = VoiceRecognitionProfile(directory: dir, credentials: keys)
        #expect(try restored.configurationForInput() == config)
        keys.unavailable = true
        #expect(throws: (any Error).self) { try restored.configurationForInput() }
        keys.unavailable = false
        try FileManager.default.copyItem(at: dir, to: copy)
        let foreign = VoiceRecognitionProfile(directory: copy, credentials: keys)
        #expect(!foreign.enabled && foreign.issue != nil)
        #expect(try !foreign.configurationForInput().cloudEnabled)
        try foreign.disable()
        #expect(!keys.values.isEmpty)
        try restored.disable()
        #expect(keys.values.isEmpty && !VoiceRecognitionProfile(directory: dir, credentials: keys).needsCleanup)
    }

    @Test func reconfiguredCredentialsCannotAuthorizePreviousRecordingsThroughTheDomainContract() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keys = MemoryVoiceKeys()
        let profile = VoiceRecognitionProfile(directory: dir, credentials: keys)
        let store = try SaytileStore(directory: dir)
        let record = try await store.createRecording()
        let config = try profile.enable(language: .chineseEnglishMixed, workspace: "", region: "",
                                        expertKey: "test-1", fusionKey: "test-2", consent: true)
        keys.unavailable = true
        var local = config
        local.cloudEnabled = false
        #expect(try await profile.retryConfiguration(for: record.id, in: store) == local)
        #expect(keys.presenceChecks == 0)
        try await store.authorizeCloudRecovery(recordingID: record.id, configuration: config)
        await #expect(throws: (any Error).self) { try await profile.retryConfiguration(for: record.id, in: store) }
        #expect(keys.presenceChecks > 0)
        keys.unavailable = false
        #expect(try await profile.retryConfiguration(for: record.id, in: store) == config)
        try profile.disable()
        _ = try profile.enable(language: .chineseEnglishMixed, workspace: "", region: "",
                               expertKey: "test-3", fusionKey: "test-4", consent: true)
        keys.unavailable = true
        let previousChecks = keys.presenceChecks
        #expect(try await !profile.retryConfiguration(for: record.id, in: store).cloudEnabled)
        #expect(keys.presenceChecks == previousChecks)
        try await store.close()
    }

    @Test func settingsOnlyReconfigureTheExistingInputAndRevokeWithoutStartingOrPausingIt() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let keys = MemoryVoiceKeys()
        let profile = VoiceRecognitionProfile(directory: dir, credentials: keys)
        var devices = [ScriptedInput]()
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) }, recognitionProfile: profile) { _, update in
            let input = ScriptedInput(update)
            devices.append(input)
            return input
        }
        try module.start()
        await module.waitForTransition()
        #expect(devices.isEmpty)
        await module.toggle(requestPermission: false)
        await #expect(throws: (any Error).self) {
            try await module.enableAPI(language: .english, workspace: "", region: "", expertKey: "test-a",
                                       fusionKey: "test-b", consent: true)
        }
        #expect(!profile.enabled && keys.values.isEmpty)
        await module.toggle(requestPermission: false)
        try await module.enableAPI(language: .english, workspace: "", region: "", expertKey: "test-a",
                                   fusionKey: "test-b", consent: true)
        let input = try #require(devices.first)
        #expect(module.capture == .paused && input.configurations == [true])
        await module.toggle(requestPermission: false)
        try await module.disableAPI()
        #expect(module.capture == .listening && !profile.enabled && keys.values.isEmpty)
        #expect(devices.count == 1 && input.revocations == 1 && input.configurations == [true, false])
        #expect(input.permissionRequests == [false, false])
        module.stop()
        await module.waitForTransition()
    }
}
