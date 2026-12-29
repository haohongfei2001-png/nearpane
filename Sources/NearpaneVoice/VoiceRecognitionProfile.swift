import CryptoKit
import Darwin
import Foundation
import NearpaneCore
import Observation
import SaytileKit

protocol VoiceCredentialAccess {
    func save(_ secret: String, for model: ModelConfiguration) throws
    func remove(_ model: ModelConfiguration) throws
    func presence(_ model: ModelConfiguration) -> CloudCredentialPresence
}
extension NearpaneVoiceCredentials: VoiceCredentialAccess {}

/// Only a user-created grant in this profile generation can select the API pipeline.
@MainActor @Observable
final class VoiceRecognitionProfile {
    private struct Grant: Codable {
        let format: Int
        let profile: String
        var enabled: Bool
        let language: LanguagePreference
        let workspace: String
        let region: String
        let expert: UUID
        let fusion: UUID

        func configuration() throws -> RecognitionConfiguration {
            var result = RecognitionConfiguration()
            guard language != .auto,
                  let provider = ASRModelRegistry.provider(for: language),
                  var asr = result.models.first(where: { $0.provider == provider }),
                  var core = result.models.first(where: { $0.purpose == .textFusion }),
                  expert != fusion else { throw AudioFailure.message("语音授权信息无效，请清除后重新配置。") }
            asr.id = expert
            core.id = fusion
            asr.credentialGeneration = expert
            core.credentialGeneration = fusion
            asr.cloudConsent = true
            core.cloudConsent = true
            asr.enabled = true
            if provider == .qwenMessage {
                asr.workspaceID = workspace
                asr.region = region
            }
            result.languagePreference = language
            result.models = [asr, core]
            result.cloudEnabled = true
            // Only a deliberate retry may send an authorized, previously failed recording.
            result.automaticRecovery = false
            try result.validateForCloud()
            return result
        }
    }

    private let directory: URL
    private let profileID: String
    private let credentials: any VoiceCredentialAccess
    private let file: URL
    @ObservationIgnored private var metadata: Data?
    private var grant: Grant?
    private(set) var issue: String?
    var enabled: Bool { grant?.enabled == true && issue == nil }
    var needsCleanup: Bool { grant != nil || issue != nil }
    var language: LanguagePreference? { grant?.language }

    static func identifier(for directory: URL) -> String {
        // Foundation can give /private/tmp and /tmp different spellings before and
        // after the directory is created. Resolve the existing ancestor first.
        var path=directory, suffix=[String]()
        while !FileManager.default.fileExists(atPath:path.path), path.path != "/" {
            suffix.append(path.lastPathComponent)
            path=path.deletingLastPathComponent()
        }
        let existing=path.standardizedFileURL
        let stable=suffix.reversed().reduce(existing) { $0.appendingPathComponent($1) }
        return pathHash(stable.path)
    }
    private static func pathHash(_ path:String) -> String {
        SHA256.hash(data:Data(path.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    init(directory: URL, credentials: any VoiceCredentialAccess) {
        self.directory = directory
        self.profileID = Self.identifier(for: directory)
        self.credentials = credentials
        file = directory.appendingPathComponent("nearpane-voice-api.json")
        do {
            guard let bytes = try readMetadata() else { return }
            metadata = bytes
            let saved = try JSONDecoder().decode(Grant.self, from: bytes)
            // Old versions could bind the lexical spelling of this same destination.
            // The profile path has already passed ProfileLease's symlink check.
            let existingSpellings=[profileID,Self.pathHash(directory.path),Self.pathHash(directory.standardizedFileURL.path)]
            guard saved.format == 1, existingSpellings.contains(saved.profile) else { throw CocoaError(.fileReadCorruptFile) }
            _ = try saved.configuration()
            grant = saved
        } catch { issue = "此资料的 API 授权无法验证，已停用。可清除授权后重新配置。" }
    }

    // The profile may have been restored, removed or disabled since opening
    // settings. Do not let the in-memory grant outlive its on-disk consent.
    private func requireCurrentGrant() throws {
        if let metadata, (try? readMetadata()) == metadata { return }
        let message = "API 授权记录已变化或无法读取，已停用。请核对资料后重新配置。"
        issue = message
        throw AudioFailure.message(message)
    }

    func configurationForInput() throws -> RecognitionConfiguration {
        guard let grant, enabled else { return RecognitionConfiguration() }
        try requireCurrentGrant()
        let config = try grant.configuration()
        for model in config.activeModels {
            let presence = credentials.presence(model)
            guard presence.isSaved else {
                throw AudioFailure.message(model.provider.label + "：" + presence.label + "。请检查钥匙串，或在语音设置中切回本机。")
            }
        }
        // Keychain availability checks can block while another process
        // changes the profile. Validate again before returning a cloud route.
        try requireCurrentGrant()
        return config
    }

    /// A grant for new speech cannot make an older local recording depend on
    /// the Keychain. Consult credentials only for an authorized destination.
    func retryConfiguration(for id: UUID, in store: SaytileStore) async throws -> RecognitionConfiguration {
        guard let grant, enabled else { return RecognitionConfiguration() }
        var selected = try grant.configuration()
        let allowed = try await store.permitsAutomaticCloudRecovery(recordingID: id, configuration: selected)
        guard allowed, enabled, self.grant?.expert == grant.expert, self.grant?.fusion == grant.fusion else {
            selected.cloudEnabled = false
            return selected
        }
        return try configurationForInput()
    }

    func enable(language: LanguagePreference, workspace: String, region: String, expertKey: String,
                fusionKey: String, consent: Bool) throws -> RecognitionConfiguration {
        guard !needsCleanup, consent else { throw AudioFailure.message("请先核对两项服务的处理范围并明确授权。") }
        guard !expertKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !fusionKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CloudCredentialError.empty }
        var next = Grant(format: 1, profile: profileID, enabled: false, language: language, workspace: workspace,
                         region: region, expert: UUID(), fusion: UUID())
        let config = try next.configuration()
        // A crash after either key is created leaves a disabled, cleanable grant.
        try persist(next)
        grant = next
        do {
            for model in config.models {
                try credentials.save(model.purpose == .textFusion ? fusionKey : expertKey, for: model)
            }
            next.enabled = true
            try persist(next)
            grant = next
            return config
        } catch {
            let setupError = error
            try disable()
            throw setupError
        }
    }

    func disable() throws {
        if var old = grant {
            old.enabled = false
            grant = old
            // Even on a disk error, attempt to invalidate both Keychain accounts.
            var failure: Error?
            do { if try readMetadata() != nil { try persist(old) } } catch { failure = error }
            for model in try old.configuration().models {
                do { try credentials.remove(model) } catch { failure = error }
            }
            if let failure {
                issue = "API 已在本次运行停用。请重试清除授权，确认钥匙串与资料均已更新。"
                throw failure
            }
        }
        if let bytes = try readMetadata() {
            guard bytes == metadata else { throw CocoaError(.fileWriteFileExists) }
            if grant != nil {
                // This path is one file. Never recursively remove a directory.
                guard unlink(file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            } else {
                // An unreadable or foreign grant does not prove ownership of its contents.
                let recovery = directory.appendingPathComponent("nearpane-voice-api-\(UUID()).recovery")
                guard renameatx_np(AT_FDCWD, file.path, AT_FDCWD, recovery.path, UInt32(RENAME_EXCL)) == 0
                else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        metadata = nil
        grant = nil
        issue = nil
    }

    private func readMetadata() throws -> Data? {
        try ProfileLease.checkPath(file)
        let descriptor = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if descriptor < 0 {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_nlink == 1 else { throw CocoaError(.fileReadNoPermission) }
        return try input.readToEnd() ?? Data()
    }

    private func persist(_ value: Grant) throws {
        try ProfileLease.checkPath(directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let bytes = try JSONEncoder().encode(value)
        guard try readMetadata() == metadata else { throw CocoaError(.fileWriteFileExists) }
        try bytes.write(to: file, options: metadata == nil ? .withoutOverwriting : .atomic)
        metadata = bytes
    }
}
