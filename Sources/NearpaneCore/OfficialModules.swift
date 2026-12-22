import CryptoKit
import Foundation
import Observation
import Darwin

public struct OfficialModuleArtifact: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let bundleIdentifier: String
    public let version: String
    public let bundleName: String
    public let archiveName: String
    public let sha256: String
    public let byteCount: Int64
    public let url: URL
    public let teamID: String
    public let minimumHostBuild: Int
    public let maximumHostBuild: Int
    public let preinstalled: Bool
}

public struct OfficialModuleCatalog: Codable, Sendable {
    public let format: Int
    public let hostBuild: Int
    public let modules: [OfficialModuleArtifact]

    /// Known public-track catalogs. Their artifacts still require the signed
    /// Host's exact hashes and module signatures; a version alone grants no trust.
    static func predecessorVersion(for build: Int) -> String? {
        switch build {
        // The current signed public catalog follows the release constants;
        // historical pins must not reject a newly integrated public build.
        case PublicReleasePreset.currentBuild: PublicReleasePreset.currentVersion
        case 101: "0.0.0"
        case 102...105: "0.0.1"
        case 107: "0.0.2"
        case 109...118: "0.0.3"
        case 120: "0.0.4"
        case 123: "0.0.5"
        case 127: "0.0.7"
        case 129: "0.0.9"
        case 130: "0.0.10"
        case 139: "0.0.18"
        default: nil
        }
    }

    public func validated(for build: Int) throws -> Self {
        let expected = PublicReleasePreset.moduleIDs(for: build)
        let version: String
        if build == PublicReleasePreset.r4Build { version = PublicReleasePreset.r4Version }
        else if let previous = Self.predecessorVersion(for: build) { version = previous }
        else { throw OfficialModuleError.catalog }
        guard format == 1, hostBuild == build, modules.count == expected.count,
              Set(modules.map(\.id)) == expected else { throw OfficialModuleError.catalog }
        for item in modules {
            let music = item.id == BuiltinCatalog.lyrics
            let desktop = item.id == BuiltinCatalog.desktop
            let slug = desktop ? "spaces" : (music ? "lyrics" : "riftlet")
            guard item.teamID == PublicReleasePreset.teamID,
                  item.bundleIdentifier == "com.holdsnow.nearpane.module." + slug,
                  item.bundleName == (desktop ? "Spaces.nearmodule" : (music ? "LyricTile.nearmodule" : "Riftlet.nearmodule")),
                  item.version == version,
                  item.minimumHostBuild <= build, item.maximumHostBuild >= build,
                  item.preinstalled == music,
                  item.byteCount > 0, item.byteCount <= 128 * 1024 * 1024,
                  item.sha256.count == 64, item.sha256.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
                  !item.archiveName.isEmpty, !item.archiveName.contains("/"), !item.archiveName.contains("\\"),
                  item.archiveName.hasSuffix(".zip"),
                  item.url.scheme == "https", item.url.host == "github.com", item.url.port == nil,
                  item.url.user == nil, item.url.password == nil, item.url.query == nil, item.url.fragment == nil,
                  item.url.path == "/haohongfei2001-png/nearpane/releases/download/nearpane-modules-" + item.version + "-" + String(build) + "/" + item.archiveName
            else { throw OfficialModuleError.catalog }
        }
        return self
    }
}

public enum OfficialModuleError: LocalizedError, Equatable {
    case catalog, integrity, signature, archive, notInstalled, busy, unsafePath, unavailable, notPublished, serverUnavailable
    case bundledArchiveMissing, bundledArchiveIntegrity, bundledArchiveSignature, bundledArchiveFormat
    case removedDuringInstall
    /// A retry of the same sealed archive cannot repair these failures.
    public var requiresCompleteApplication: Bool {
        switch self {
        case .bundledArchiveMissing, .bundledArchiveIntegrity, .bundledArchiveSignature, .bundledArchiveFormat: true
        default: false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .catalog: "模块目录与当前 Nearpane 不匹配，请重新安装完整应用。"
        case .integrity: "下载未通过完整性校验。请重试，已有资料不会受影响。"
        case .signature: "模块的官方签名未通过验证，已停止安装。请重新下载。"
        case .archive: "模块包格式不完整，请重新下载。"
        case .notInstalled: "请先安装这个模块。"
        case .busy: "模块操作正在完成，请稍候。"
        case .removedDuringInstall: "安装期间模块已被卸载，已保留卸载状态。"
        case .unsafePath: "模块目录无法安全访问，请检查资料目录。"
        case .unavailable: "暂时无法下载模块，请检查网络后重试。"
        case .notPublished: "当前版本的模块安装包暂不可用，请稍后重试或更新 Nearpane。"
        case .serverUnavailable: "模块下载服务暂时不可用，请稍后重试。"
        case .bundledArchiveMissing: "Nearpane 随附的模块安装包缺失或不完整。请从 Nearpane 官网重新获取并安装完整应用，已有资料不会被删除。"
        case .bundledArchiveIntegrity: "Nearpane 随附的模块包未通过完整性校验。请从 Nearpane 官网重新获取并安装完整应用，已有资料不会被删除。"
        case .bundledArchiveSignature: "Nearpane 随附模块的官方签名未通过验证，已停止安装。请从 Nearpane 官网重新获取并安装完整应用，已有资料不会被删除。"
        case .bundledArchiveFormat: "Nearpane 随附的模块包格式不完整。请从 Nearpane 官网重新获取并安装完整应用，已有资料不会被删除。"
        }
    }
}

/// Installation is separate from enabled, runtime health and current sidebar visibility.
public enum OfficialModuleInstallation: Equatable, Sendable {
    case notInstalled, downloading, verifying, installed(version: String), failed(String)
    public var isInstalled: Bool { if case .installed = self { true } else { false } }
    public var isBusy: Bool { self == .downloading || self == .verifying }
}

private struct OfficialModuleReceipt: Codable {
    let format: Int
    let id: String
    let archiveSHA256: String
    let version: String
    let installedAt: Date
}

/// A small, first-party package installer. Its trust root is the catalog sealed
/// into the signed Host, not a remotely editable marketplace or user preference.
@Observable @MainActor
public final class OfficialModuleStore {
    public private(set) var states: [String: OfficialModuleInstallation] = [:]
    public private(set) var catalogIssue: String?
    public private(set) var pendingCleanup = Set<String>()
    private var replacementFailures = Set<String>()
    public let root: URL
    public let catalog: OfficialModuleCatalog?
    @ObservationIgnored private let r4Authority: StageR4ReleaseAuthority?
    @ObservationIgnored private let bundledDirectory: URL?
    @ObservationIgnored private let predecessor: (build: Int, catalogSHA256: String)?
    @ObservationIgnored private let verifySignature: @Sendable (URL, OfficialModuleArtifact) throws -> Void
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> URL
    @ObservationIgnored private let extract: @Sendable (URL, URL, OfficialModuleArtifact) throws -> Void
    @ObservationIgnored private var busy = Set<String>()
    @ObservationIgnored private var mutations: [String: UInt64] = [:]

    #if DEBUG
    // An unpublished build has no public downloads. Only its isolated test
    // package carries these two reviewed archives. Never relabel their signed
    // manifests, change the Host catalog or admit an ad-hoc module signature.
    @ObservationIgnored private var developmentArchives: [String: OfficialModuleArtifact] = [:]

    private static func developmentArchive(_ item: OfficialModuleArtifact) -> OfficialModuleArtifact {
        let music = item.id == BuiltinCatalog.lyrics
        let name = "Nearpane-0.0.12-132-" + (music ? "lyrics" : "riftlet") + ".zip"
        let base = "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-modules-0.0.12-132/"
        return OfficialModuleArtifact(id: item.id, bundleIdentifier: item.bundleIdentifier, version: "0.0.12",
            bundleName: item.bundleName, archiveName: name,
            sha256: music ? "d22a88865806bdb35af149452d3555b83244037ffcc94847bf3e170675d1fc1e"
                          : "8fa6e43931b4d9adc4cb2c35a9cf89b6b08577d2c8158a91907bb03095ffb93f",
            byteCount: music ? 66_058 : 284_766, url: URL(string: base + name)!, teamID: item.teamID,
            minimumHostBuild: 132, maximumHostBuild: 132, preinstalled: music)
    }
    #endif

    public convenience init(root: URL, bundle: Bundle = .main) {
        let file = bundle.url(forResource: "OfficialModules", withExtension: "json")
        let catalog = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(OfficialModuleCatalog.self, from: $0) }
        let build = Int(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
        let previous = bundle.object(forInfoDictionaryKey: "NearpaneR4Predecessor") as? [String: Any]
        let pin: (Int, String)?
        if let version = previous?["version"] as? String, let previousBuild = previous?["build"] as? Int,
           OfficialModuleCatalog.predecessorVersion(for: previousBuild) == version, previousBuild < build,
           let digest = previous?["catalogSHA256"] as? String { pin = (previousBuild, digest) } else { pin = nil }
        #if DEBUG
        // Only the specific engineering copy enrolled by the native test
        // harness may use the two pinned, unmodified 132 archives.
        if build == PublicReleasePreset.build,
           bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == PublicReleasePreset.version,
           let enrolled = ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"], !enrolled.isEmpty,
           URL(fileURLWithPath: enrolled).standardizedFileURL.path == bundle.bundleURL.standardizedFileURL.path,
           let directory = bundle.resourceURL?.appendingPathComponent("DevelopmentModules"),
           FileManager.default.fileExists(atPath: directory.path) {
            self.init(root: root, catalog: catalog, hostBuild: build, bundledDirectory: directory)
            if let validated = self.catalog {
                for entry in validated.modules {
                    developmentArchives[entry.id] = Self.developmentArchive(entry)
                }
            }
            return
        }
        #endif
        self.init(root: root, catalog: catalog, hostBuild: build,
                  bundledDirectory: bundle.resourceURL?.appendingPathComponent("BundledModules"),
                  r4Authority: bundle.infoDictionary.flatMap(StageR4ReleaseAuthority.init(metadata:)), predecessor: pin)
    }

    public init(root: URL, catalog: OfficialModuleCatalog?, hostBuild: Int,
                bundledDirectory: URL? = nil, r4Authority: StageR4ReleaseAuthority? = nil,
                predecessor: (build: Int, catalogSHA256: String)? = nil,
                verifySignature: @escaping @Sendable (URL, OfficialModuleArtifact) throws -> Void = OfficialModuleStore.checkSignature,
                fetch: @escaping @Sendable (URL) async throws -> URL = OfficialModuleStore.download,
                extract: @escaping @Sendable (URL, URL, OfficialModuleArtifact) throws -> Void = OfficialModuleStore.unpack) {
        // Preserve a caller's physical path. Foundation can abbreviate
        // /private/var to the symbolic /var alias when standardizing a URL.
        self.root = root
        self.r4Authority = r4Authority
        self.predecessor = predecessor
        self.bundledDirectory = bundledDirectory
        self.verifySignature = verifySignature; self.fetch = fetch; self.extract = extract
        self.catalog = try? catalog?.validated(for: hostBuild)
        if self.catalog == nil { catalogIssue = OfficialModuleError.catalog.localizedDescription }
        for id in PublicReleasePreset.moduleIDs(for: hostBuild) { states[id] = .notInstalled }
    }

    public func artifact(_ id: String) -> OfficialModuleArtifact? {
        #if DEBUG
        if let reviewed = developmentArchives[id] { return reviewed }
        #endif
        return catalog?.modules.first { $0.id == id }
    }
    public func state(_ id: String) -> OfficialModuleInstallation { states[id] ?? .notInstalled }

    public func requiresApplicationReplacement(_ id: String) -> Bool {
        guard case .failed = state(id) else { return false }
        return replacementFailures.contains(id)
    }

    private func recordFailure(_ error: any Error, for id: String) {
        if (error as? OfficialModuleError)?.requiresCompleteApplication == true {
            replacementFailures.insert(id)
        } else {
            replacementFailures.remove(id)
        }
        states[id] = .failed(error.localizedDescription)
    }
    /// This chooses the installation source, not its trust status. A bundled
    /// archive must still pass the same hash, manifest and signature checks.
    public func hasBundledArchive(_ id: String) -> Bool {
        artifact(id).flatMap(bundledArchive) != nil
    }
    public func resources(for id: String) -> URL? {
        artifact(id).map { installedURL($0).appendingPathComponent("Contents/Resources", isDirectory: true) }
    }
    /// The worker is supplied by the installed, signed Spaces module. Its
    /// fingerprint must also agree with the enclosing Host before launch.
    public func spacesWorker(in host: Bundle = .main) -> URL? {
        guard host.object(forInfoDictionaryKey: "NearpaneStageEngineABI") as? Int == 1,
              let expected = host.object(forInfoDictionaryKey: "NearpaneSpacesEngineSHA256") as? String,
              let item = artifact(BuiltinCatalog.desktop), isInstalled(item.id), !busy.contains(item.id) else { return nil }
        do {
            try Self.checkPath(tombstone(item))
            guard !FileManager.default.fileExists(atPath: tombstone(item).path) else { return nil }
            _ = try installedValidation(item)()
            if let r4Authority, try !hasQualification(r4Authority) { return nil }
        } catch { return nil }
        let worker = installedURL(item).appendingPathComponent("Contents/Helpers/NearpaneSpacesEngine")
        guard let bytes = try? Data(contentsOf: worker, options: .mappedIfSafe),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == expected else { return nil }
        return worker
    }
    public func isInstalled(_ id: String) -> Bool { states[id]?.isInstalled == true }

    /// No network on first launch. A deleted preinstalled module is not resurrected.
    public func prepare() async {
        guard let catalog else { return }
        for entry in catalog.modules {
            guard let item = artifact(entry.id) else { continue }
            // Startup probes must not take over an explicit operation.
            guard !busy.contains(item.id) else { continue }
            let mutation = mutations[item.id, default: 0]
            do {
                try Self.safeDirectory(root)
                if try honorRemoval(item) { continue }
                if FileManager.default.fileExists(atPath: installedURL(item).path) {
                    do {
                        let installed = try await validateAvailable(item)
                        guard mutations[item.id, default: 0] == mutation else { continue }
                        if try honorRemoval(item) { continue }
                        states[item.id] = .installed(version: installed.version)
                    } catch OfficialModuleError.integrity where catalog.hostBuild == PublicReleasePreset.r4Build && mutations[item.id, default: 0] == mutation &&
                        item.id == BuiltinCatalog.screenshots && !FileManager.default.fileExists(atPath: tombstone(item).path) {
                        guard let bundledDirectory else { throw OfficialModuleError.unavailable }
                        let migration = bundledDirectory.deletingLastPathComponent().appendingPathComponent("UpgradeModules")
                        try await validateInstalledRiftletForUpgrade(item, migration: migration)
                        try await installBundledArchive(migration.appendingPathComponent(item.archiveName), item: item)
                    } catch OfficialModuleError.integrity where item.preinstalled && mutations[item.id, default: 0] == mutation &&
                        !FileManager.default.fileExists(atPath: tombstone(item).path) {
                        // A new Host seals a different module archive. Refresh the
                        // installed music payload atomically from the trusted App;
                        // personal data and explicit removal intent stay untouched.
                        guard let bundledDirectory else { throw OfficialModuleError.bundledArchiveMissing }
                        try await installBundledArchive(bundledDirectory.appendingPathComponent(item.archiveName), item: item, preparingAt: mutation)
                    }
                } else if item.preinstalled, let bundledDirectory {
                    try await installBundledArchive(bundledDirectory.appendingPathComponent(item.archiveName), item: item, preparingAt: mutation)
                } else {
                    states[item.id] = .notInstalled
                }
            } catch {
                if mutations[item.id, default: 0] == mutation { recordFailure(error, for: item.id) }
            }
        }
    }

    public func install(_ id: String) async throws {
        guard let item = artifact(id) else { throw OfficialModuleError.catalog }
        guard busy.insert(id).inserted else { throw OfficialModuleError.busy }
        mutations[id, default: 0] &+= 1
        defer { busy.remove(id) }
        let bundled = bundledArchive(item)
        states[id] = bundled == nil ? .downloading : .verifying
        do {
            try Task.checkCancellation()
            // Only a removal already visible at the user's explicit request
            // can be reversed by this install. Another owner may commit a
            // newer removal while we download or verify the package.
            let removal = try Self.removalIdentity(tombstone(item))
            if item.id == BuiltinCatalog.desktop, let r4Authority { try await fetchQualification(r4Authority, item: item) }
            if let bundled {
                // Deletion removes the installed capability, never the archive
                // sealed inside the app. Explicit reinstall works offline and
                // does not depend on publishing the preinstalled music ZIP.
                try await installBundledArchive(bundled, item: item, reversing: removal)
            } else {
                let downloaded = try await fetch(item.url)
                defer { try? FileManager.default.removeItem(at: downloaded) }
                try Task.checkCancellation()
                try await installArchive(downloaded, item: item, reversing: removal)
            }
        } catch {
            // A failed retry must not hide the cleanup action for a partly
            // removed installation, or re-enable it via its surviving receipt.
            let removed = try? honorRemoval(item)
            if removed == true, pendingCleanup.contains(id) || error as? OfficialModuleError == .removedDuringInstall {
                throw error
            }
            let fallback = removed == false ? (try? await validateAvailable(item)) : nil
            // Revalidation suspended us. Never publish the previously installed
            // version over a removal committed during that check.
            let finalRemoval = removed == false ? (try? honorRemoval(item)) : removed
            if removed == false, finalRemoval == true { throw error }
            if finalRemoval == false, let fallback { states[id] = .installed(version: fallback.version) }
            else { recordFailure(error, for: id) }
            throw error
        }
    }

    private func qualificationURL(_ authority: StageR4ReleaseAuthority) -> URL {
        root.deletingLastPathComponent().appendingPathComponent("StageEngineEvidence", isDirectory: true)
            .appendingPathComponent(authority.evidence.uuidString + ".json")
    }
    private func credentialBytes(_ path: URL) throws -> Data {
        guard path.isFileURL else { throw OfficialModuleError.integrity }
        let fd = open(path.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw OfficialModuleError.integrity }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG,
              (1...StageR4ReleaseAuthority.maximumBytes).contains(Int(st.st_size)),
              let bytes = try file.read(upToCount: Int(st.st_size) + 1), bytes.count == st.st_size
        else { throw OfficialModuleError.integrity }
        return bytes
    }
    private func hasQualification(_ authority: StageR4ReleaseAuthority) throws -> Bool {
        let path = qualificationURL(authority)
        try Self.checkPath(path)
        guard FileManager.default.fileExists(atPath: path.path) else { return false }
        guard let bytes = try? credentialBytes(path) else { return false }
        return authority.verify(bytes) != nil
    }
    private func fetchQualification(_ authority: StageR4ReleaseAuthority, item: OfficialModuleArtifact) async throws {
        if try hasQualification(authority) { return }
        let url = item.url.deletingLastPathComponent().appendingPathComponent(StageR4ReleaseAuthority.assetName)
        let temporary = try await fetch(url)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let bytes = try credentialBytes(temporary)
        guard authority.verify(bytes) != nil else { throw OfficialModuleError.integrity }
        try Task.checkCancellation()
        let destination = qualificationURL(authority)
        try Self.safeDirectory(destination.deletingLastPathComponent())
        try Self.checkPath(destination)
        try bytes.write(to: destination, options: .atomic)
        guard try hasQualification(authority) else { throw OfficialModuleError.integrity }
    }

    /// Called only after the registry has stopped the domain and drained its work.
    public func remove(_ id: String) async throws {
        guard let item = artifact(id) else { throw OfficialModuleError.catalog }
        guard busy.insert(id).inserted else { throw OfficialModuleError.busy }
        defer { busy.remove(id) }
        mutations[id, default: 0] &+= 1
        let root = root
        let installed = installedContainer(item)
        let removed = tombstone(item)
        let prior = state(id)
        do {
            try await Task.detached {
                try Self.safeDirectory(root)
                try Self.checkPath(installed)
                // Publish deletion intent first, so a crash cannot silently reinstall music.
                // Retrying cleanup needs no new write in the marker's parent.
                if try Self.removalIdentity(removed) == nil {
                    try Data("removed\n".utf8).write(to: removed, options: .atomic)
                }
            }.value
        } catch {
            // A failed marker write has not committed removal. If we cancelled
            // an in-flight startup install, its verifying state is no longer
            // owned by any operation. Recover the actual persisted state.
            if prior == .verifying {
                if !FileManager.default.fileExists(atPath: removed.path),
                   let installed = try? await validateInstalled(item) {
                    states[id] = .installed(version: installed.version)
                } else {
                    recordFailure(error, for: id)
                }
            }
            throw error
        }
        // The durable removal marker is the logical commit point. Cleanup
        // can fail separately and must never resurrect the removed module.
        states[id] = .notInstalled
        pendingCleanup.insert(id)
        try await Task.detached {
            try Self.checkPath(installed)
            if FileManager.default.fileExists(atPath: installed.path) { try FileManager.default.removeItem(at: installed) }
        }.value
        pendingCleanup.remove(id)
    }

    /// Recheck the sealed content before each start, not just the cached UI state.
    public func permitsStart(_ id: String) async -> Bool {
        guard isInstalled(id), let item = artifact(id), !busy.contains(id) else { return false }
        let mutation = mutations[id, default: 0]
        do {
            if try honorRemoval(item) { return false }
            try await validateAvailable(item)
            guard !Task.isCancelled, mutations[id, default: 0] == mutation, isInstalled(id), !busy.contains(id) else { return false }
            return try !honorRemoval(item)
        }
        catch {
            if mutations[id, default: 0] == mutation { recordFailure(error, for: id) }
            return false
        }
    }

    private func installedURL(_ item: OfficialModuleArtifact) -> URL {
        installedContainer(item).appendingPathComponent(item.bundleName, isDirectory: true)
    }
    private func installedContainer(_ item: OfficialModuleArtifact) -> URL {
        root.appendingPathComponent("Installed", isDirectory: true).appendingPathComponent(item.id, isDirectory: true)
    }
    private func tombstone(_ item: OfficialModuleArtifact) -> URL { root.appendingPathComponent(item.id + ".removed") }

    private struct RemovalIdentity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let birthSeconds: Int
        let birthNanoseconds: Int
    }

    nonisolated private static func removalIdentity(_ url: URL) throws -> RemovalIdentity? {
        try checkPath(url)
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw OfficialModuleError.unsafePath
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw OfficialModuleError.unsafePath }
        return RemovalIdentity(device: info.st_dev, inode: info.st_ino,
                               birthSeconds: Int(info.st_birthtimespec.tv_sec),
                               birthNanoseconds: Int(info.st_birthtimespec.tv_nsec))
    }

    /// A removal remains committed until an explicit reinstall clears its
    /// marker. Surface the same cleanup action before and after a restart.
    private func honorRemoval(_ item: OfficialModuleArtifact) throws -> Bool {
        guard try Self.removalIdentity(tombstone(item)) != nil else { return false }
        states[item.id] = .notInstalled
        // fileExists also returns false when the parent cannot be searched.
        // Only a confirmed absence should hide the cleanup action.
        var info = stat()
        if lstat(installedContainer(item).path, &info) != 0, errno == ENOENT { pendingCleanup.remove(item.id) }
        else { pendingCleanup.insert(item.id) }
        return true
    }

    private func bundledArchive(_ item: OfficialModuleArtifact) -> URL? {
        #if DEBUG
        // A missing or damaged local fixture must fail verification locally.
        if developmentArchives[item.id] != nil { return bundledDirectory?.appendingPathComponent(item.archiveName) }
        #endif
        guard item.preinstalled, let bundledDirectory else { return nil }
        let archive = bundledDirectory.appendingPathComponent(item.archiveName)
        return FileManager.default.fileExists(atPath: archive.path) ? archive : nil
    }

    private func validateInstalledRiftletForUpgrade(_ item: OfficialModuleArtifact, migration: URL) async throws {
        // Published compatible resources, including 101, have already passed
        // validateAvailable and stay in place. Only a different authenticated
        // predecessor needs replacement. Its catalog is sealed into this Host;
        // a profile receipt cannot grant itself an upgrade source identity.
        let source = migration.appendingPathComponent("PredecessorOfficialModules.json")
        guard let predecessor, OfficialModuleCatalog.predecessorVersion(for: predecessor.build) != nil,
              predecessor.build < (catalog?.hostBuild ?? 0) else { throw OfficialModuleError.integrity }
        try Self.checkPath(source)
        let bytes = try Data(contentsOf: source)
        guard bytes.count <= 65536, SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == predecessor.catalogSHA256
        else { throw OfficialModuleError.integrity }
        let catalog = try JSONDecoder().decode(OfficialModuleCatalog.self, from: bytes)
        guard let previous = try catalog.validated(for: predecessor.build).modules.first(where: { $0.id == item.id })
        else { throw OfficialModuleError.integrity }
        try await validateInstalled(previous)
    }

    @discardableResult
    private func validateAvailable(_ item: OfficialModuleArtifact) async throws -> OfficialModuleArtifact {
        let installed = try await validateInstalled(item)
        if item.id == BuiltinCatalog.desktop, let r4Authority, try !hasQualification(r4Authority) {
            throw OfficialModuleError.integrity
        }
        return installed
    }

    @discardableResult
    private func validateInstalled(_ item: OfficialModuleArtifact) async throws -> OfficialModuleArtifact {
        let validate = installedValidation(item)
        return try await Task.detached(operation: validate).value
    }

    /// Build one immutable validation operation. Normal module operations await
    /// it off the UI executor; the synchronous worker resolver and isolated
    /// native fixtures use the same verifier at their existing launch boundary.
    private func installedValidation(_ item: OfficialModuleArtifact) -> @Sendable () throws -> OfficialModuleArtifact {
        let installed = installedURL(item)
        let receiptURL = installedContainer(item).appendingPathComponent("install-receipt.json")
        let catalogBuild = catalog?.hostBuild
        let signature = verifySignature
        // The receipt, full package traversal and system signature verifier all
        // perform synchronous I/O. Keep that complete check off the UI executor;
        // every actual start still validates the installed signed bytes.
        return {
            guard let hostBuild = catalogBuild else { throw OfficialModuleError.catalog }
            try Self.checkPath(installed)
            try Self.checkPath(receiptURL)
            let receipt = try JSONDecoder().decode(OfficialModuleReceipt.self, from: Data(contentsOf: receiptURL))
            guard receipt.format == 1, receipt.id == item.id else { throw OfficialModuleError.integrity }
            let accepted: OfficialModuleArtifact
            if receipt.archiveSHA256 == item.sha256, receipt.version == item.version {
                accepted = item
            } else if let previous = Self.previousRiftlet(for: item, receipt: receipt, hostBuild: hostBuild) {
                accepted = previous
            } else { throw OfficialModuleError.integrity }
            try Self.checkManifest(installed, accepted, reviewedBuild: accepted == item ? nil : accepted.minimumHostBuild)
            try signature(installed, accepted)
            return accepted
        }
    }

    /// Compiled code lives in the Host. Only individually reviewed, resource-only
    /// Riftlet archives can be carried forward. Preserve their signed manifest
    /// bounds and receipt. An explicit install always uses the current catalog.
    nonisolated private static func previousRiftlet(
        for item: OfficialModuleArtifact, receipt: OfficialModuleReceipt, hostBuild: Int
    ) -> OfficialModuleArtifact? {
        guard item.id == BuiltinCatalog.screenshots, !item.preinstalled else { return nil }
        let reviewed: [(build: Int, version: String, bytes: Int64, sha256: String)] = [
            // Original resource contracts reviewed through the 122 Host.
            (101, "0.0.0", 284_533, "03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81"),
            (103, "0.0.1", 284_542, "9c975413786db66ebba675ee88539d817adf2e185e388995aa19d7701c76d464"),
            (105, "0.0.1", 284_541, "d589fc39f477cc23892131265f8b6132c6bebdfadbaabe292d0f4564fc97db44"),
            (107, "0.0.2", 284_530, "2f4da6c07785fa8da0b0d15ae32eb18fb26fd291f88d4ca89ebe63f6c4c2ef11"),
            (113, "0.0.3", 284_535, "3924d1ede69820000a7eecdc2816c9fb1e176dcc2d78d04bb73a55954e8dc6a5"),
            (115, "0.0.3", 284_539, "daa309f24649975132dfb73f047e83bca047549010cb8085c459b1d30b6cc0e4"),
            (116, "0.0.3", 284_536, "0d4072802a1a62f574b1a3cd194f1dc0caf286fb13cf0c8cb810ebf8b6f85f44"),
            (118, "0.0.3", 284_543, "aca00022c0b18541c9bd2e84691261bab70c081f08f6db61d91de782d0ec11b1"),
            (120, "0.0.4", 284_538, "cddf5a25afa79e88db4a72a7267119aba05b450c3f5f51690b16f31b422ef67a"),
            // The four later signed releases have identical adapter resources.
            // Upstream/riftlet/source.json is separate from the runtime payload.
            (123, "0.0.5", 284_777, "c5bf0f9d377becb5fcfe3c67a123950d3c36655c34c935d61b4c52c83c4330a9"),
            (127, "0.0.7", 284_774, "edb947f19ca44ce592efc7e48da8a6b02f5e7acfd80c80e9fd51d3c6d3fdedc9"),
            (129, "0.0.9", 284_769, "6aba7ad8819d4a586bae8634888a84b120a8951cda8e78d138f0f8d482a6e55b"),
            (130, "0.0.10", 284_765, "6050049b5cd0cd438c289587f99a7ba4a499c699adb6db6443cc83180f6d4a41"),
            // Signed 131 engineering package, Release 477553242. Existing
            // receipts only. No distribution URL or manifest is republished.
            (131, "0.0.11", 284_765, "3683e9de32a8929d7914c26965accc8583e93348e981f513aaad183766af3735"),
            // Released 132, module asset 866728367. The resource adapter
            // inputs are unchanged in 133; keep the original signed manifest.
            (132, "0.0.12", 284_766, "8fa6e43931b4d9adc4cb2c35a9cf89b6b08577d2c8158a91907bb03095ffb93f"),
            // Released 133, asset 872700039. The 135 tray changes are in
            // the Host. The eight bundled adapter resources are unchanged.
            (133, "0.0.13", 284_775, "81f47636a61967915bb50ea6e9e4f213fe40b615018539356a5d761dc924abdf"),
            // Released 134, asset 886567814. Its eight adapter resource hashes
            // match the 135 pinned inputs; retain the original signed bounds.
            (134, "0.0.14", 284_770, "98124a697da4c1c2e450fe5e11f7407acb9d4cfb33afc0022b4f93c1b6fcf142"),
            (136, "0.0.15", 284_772, "335945430b768a7eaa5ec367c40d944e55407db9589ec850ad62baae5630ae5b"),
            // 0.0.18/published-modules-pin.json. Only the Host's file board
            // was retired. Existing signed screenshot resources stay usable.
            (139, "0.0.18", 284_773, "0771db1bb224cad211c15e51718a7a651a39d46a22b5885585e4db18409c62d1"),
        ]
        guard let pin = reviewed.first(where: {
            $0.build < hostBuild && $0.sha256 == receipt.archiveSHA256 && $0.version == receipt.version
        }) else { return nil }
        let release = "\(pin.version)-\(pin.build)"
        let archive = "Nearpane-\(release)-riftlet.zip"
        let base = "https://github.com/haohongfei2001-png/nearpane/releases/download/nearpane-modules-"
        guard let url = URL(string: base + release + "/" + archive) else { return nil }
        return OfficialModuleArtifact(id: item.id, bundleIdentifier: item.bundleIdentifier, version: pin.version,
            bundleName: item.bundleName, archiveName: archive, sha256: pin.sha256, byteCount: pin.bytes,
            url: url, teamID: PublicReleasePreset.teamID, minimumHostBuild: pin.build, maximumHostBuild: pin.build,
            preinstalled: false)
    }

    /// A retry cannot repair the same archive sealed into the app. Preserve the
    /// failed check, but point bundled-package recovery at a complete app copy.
    /// Cancellation, destination access errors and the network path are unchanged.
    private func installBundledArchive(_ archive: URL, item: OfficialModuleArtifact, preparingAt mutation: UInt64? = nil,
                                       reversing removal: RemovalIdentity? = nil) async throws {
        guard FileManager.default.fileExists(atPath: archive.path) else { throw OfficialModuleError.bundledArchiveMissing }
        do { try await installArchive(archive, item: item, preparingAt: mutation, reversing: removal) }
        catch OfficialModuleError.integrity { throw OfficialModuleError.bundledArchiveIntegrity }
        catch OfficialModuleError.signature { throw OfficialModuleError.bundledArchiveSignature }
        catch OfficialModuleError.archive { throw OfficialModuleError.bundledArchiveFormat }
    }

    /// Used by the standalone qualification tool to stage the exact archive before a
    /// measurement exists. A separate, exclusively created profile owns all output.
    package func stageSpacesQualificationArchive(_ archive: URL) async throws -> URL {
        guard let authority = r4Authority, let item = artifact(BuiltinCatalog.desktop),
              root.lastPathComponent == "Modules" else { throw OfficialModuleError.catalog }
        let profile = root.deletingLastPathComponent()
        try Self.checkPath(profile)
        var workspace = stat()
        guard lstat(profile.deletingLastPathComponent().path, &workspace) == 0,
              workspace.st_mode & S_IFMT == S_IFDIR, workspace.st_uid == getuid(),
              workspace.st_mode & 0o077 == 0 else { throw OfficialModuleError.unsafePath }
        guard mkdir(profile.path, 0o700) == 0 else { throw OfficialModuleError.unsafePath }
        var complete = false
        defer {
            states.removeValue(forKey: item.id)
            if !complete { try? FileManager.default.removeItem(at: profile) }
        }
        try await installArchive(archive, item: item)
        let worker = try validatedFixtureWorker(item, authority: authority)
        complete = true
        return worker
    }

    package func enrolledFixtureWorker(_ admission: StageR4FixtureAdmission) throws -> URL {
        guard let authority = r4Authority, let item = artifact(BuiltinCatalog.desktop),
              admission.matchesLiveProfile(), admission.issuerKeyDER == authority.publicKeyDER,
              root.deletingLastPathComponent().path == admission.request.profile,
              admission.request.evidenceID == authority.evidence,
              admission.request.workerSHA256 == authority.workerSHA256,
              admission.request.sourceRevision == authority.revision, try !hasQualification(authority) else { throw OfficialModuleError.integrity }
        return try validatedFixtureWorker(item, authority: authority)
    }

    /// Only a fresh, signed product-cohort Host may use the staged module before general admission.
    package func enrolledCohortWorker(_ admission: StageR4CohortAdmission) throws -> URL {
        let r = admission.request
        guard let authority = r4Authority, let item = artifact(BuiltinCatalog.desktop),
              admission.matchesLiveProfile(root.deletingLastPathComponent()), admission.issuerKeyDER == authority.publicKeyDER,
              r.evidenceID == authority.evidence, r.sourceRevision == authority.revision, r.workerSHA256 == authority.workerSHA256
        else { throw OfficialModuleError.integrity }
        return try validatedFixtureWorker(item, authority: authority)
    }

    /// Import the catalogued file-tray archive into this grant's isolated profile.
    /// The same archive, manifest and Developer ID checks serve a normal module installation.
    package func stageCohortTray(_ admission: StageR4CohortAdmission) async throws {
        let r = admission.request
        _ = try enrolledCohortWorker(admission)
        guard r.phase == .product, let item = artifact(BuiltinCatalog.screenshots),
              !FileManager.default.fileExists(atPath: installedURL(item).path) else { throw OfficialModuleError.integrity }
        let archive = r.root.appendingPathComponent(item.archiveName)
        try Self.checkPath(archive)
        try await installArchive(archive, item: item)
        guard admission.matchesLiveProfile(root.deletingLastPathComponent()), await permitsStart(item.id) else {
            throw OfficialModuleError.integrity
        }
    }

    private func validatedFixtureWorker(_ item: OfficialModuleArtifact, authority: StageR4ReleaseAuthority) throws -> URL {
        _ = try installedValidation(item)()
        let worker = installedURL(item).appendingPathComponent("Contents/Helpers/NearpaneSpacesEngine")
        let bytes = try Data(contentsOf: worker, options: .mappedIfSafe)
        guard SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == authority.workerSHA256 else {
            throw OfficialModuleError.integrity
        }
        return worker
    }

    private func installArchive(_ archive: URL, item: OfficialModuleArtifact, preparingAt mutation: UInt64? = nil,
                                       reversing removal: RemovalIdentity? = nil) async throws {
        // An explicit install/remove supersedes a startup installation, not
        // just its UI result. Validate the generation before staging and at
        // the last suspension point before committing the installed directory.
        if let mutation, mutations[item.id, default: 0] != mutation || busy.contains(item.id) { return }
        states[item.id] = .verifying
        let installer = extract, signature = verifySignature
        let staging = root.appendingPathComponent(".install-" + UUID().uuidString, isDirectory: true)
        try Self.safeDirectory(root)
        try Self.safeDirectory(root.appendingPathComponent("Installed", isDirectory: true))
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        try await Task.detached {
            let values = try archive.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  Int64(values.fileSize ?? -1) == item.byteCount else { throw OfficialModuleError.integrity }
            let bytes = try Data(contentsOf: archive, options: .mappedIfSafe)
            guard SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == item.sha256 else { throw OfficialModuleError.integrity }
            try installer(archive, staging, item)
            let unpacked = staging.appendingPathComponent(item.bundleName)
            try Self.checkManifest(unpacked, item)
            try signature(unpacked, item)
        }.value
        try Task.checkCancellation()
        if let mutation, mutations[item.id, default: 0] != mutation || busy.contains(item.id) { return }
        let marker = try Self.removalIdentity(tombstone(item))
        if let marker, marker != removal {
            if mutation != nil, try honorRemoval(item) { return }
            throw OfficialModuleError.removedDuringInstall
        }
        let receipt = OfficialModuleReceipt(format: 1, id: item.id, archiveSHA256: item.sha256, version: item.version, installedAt: Date())
        // The receipt is a sibling of the signed bundle. No sealed contents change.
        try JSONEncoder().encode(receipt).write(to: staging.appendingPathComponent("install-receipt.json"), options: .atomic)
        let destination = installedContainer(item)
        try Self.checkPath(destination)
        let existed = FileManager.default.fileExists(atPath: destination.path)
        if existed {
            // One atomic directory exchange keeps the old install intact on interruption.
            guard renameatx_np(AT_FDCWD, staging.path, AT_FDCWD, destination.path, UInt32(RENAME_SWAP)) == 0
            else { throw CocoaError(.fileWriteUnknown) }
        } else { try FileManager.default.moveItem(at: staging, to: destination) }
        // Publish installation only after committing both the new contents
        // and the explicit reversal of a prior removal. Never delete a tree
        // at a path that should contain just a marker file.
        if marker != nil && unlink(tombstone(item).path) != 0 { throw CocoaError(.fileWriteUnknown) }
        pendingCleanup.remove(item.id)
        states[item.id] = .installed(version: item.version)
    }

    nonisolated private static func safeDirectory(_ url: URL) throws {
        try checkPath(url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try checkPath(url)
    }
    nonisolated private static func checkPath(_ url: URL) throws {
        guard url.isFileURL,
              url.standardizedFileURL.path == url.resolvingSymlinksInPath().standardizedFileURL.path else { throw OfficialModuleError.unsafePath }
        // Foundation can leave a nonexistent final component unresolved. Check
        // each existing ancestor so Installed -> personal data is refused even
        // when that module has never been downloaded.
        var cursor = url
        while true {
            var info = stat()
            if lstat(cursor.path, &info) == 0 {
                guard info.st_mode & S_IFMT != S_IFLNK else { throw OfficialModuleError.unsafePath }
            } else if errno != ENOENT && errno != ENOTDIR {
                throw OfficialModuleError.unsafePath
            }
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }
    }

    nonisolated private static func checkManifest(_ bundle: URL, _ item: OfficialModuleArtifact, reviewedBuild: Int? = nil) throws {
        guard bundle.standardizedFileURL.path == bundle.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw OfficialModuleError.unsafePath
        }
        guard let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")), format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == item.bundleIdentifier,
              info["CFBundleShortVersionString"] as? String == item.version,
              info["NearpaneModuleID"] as? String == item.id,
              info["NearpaneMinimumHostBuild"] as? Int == item.minimumHostBuild,
              info["NearpaneMaximumHostBuild"] as? Int == item.maximumHostBuild else { throw OfficialModuleError.archive }
        // The reviewed archives each targeted one original build. Current
        // catalogs can describe a range independently of the bundle version.
        if let reviewedBuild, info["CFBundleVersion"] as? String != String(reviewedBuild) {
            throw OfficialModuleError.archive
        }
        let resourceRoot = bundle.appendingPathComponent("Contents/Resources")
        guard FileManager.default.fileExists(atPath: resourceRoot.path) else { throw OfficialModuleError.archive }
        // Framework symlinks are allowed only when their resolved target stays in this package.
        guard let files = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { throw OfficialModuleError.archive }
        let prefix = bundle.resolvingSymlinksInPath().path + "/"
        for case let path as URL in files {
            guard path.resolvingSymlinksInPath().path.hasPrefix(prefix) else { throw OfficialModuleError.unsafePath }
        }
        if item.id == BuiltinCatalog.desktop {
            let worker = bundle.appendingPathComponent("Contents/Helpers/NearpaneSpacesEngine")
            // POSIX paths retain the physical /private/var prefix. Foundation can
            // abbreviate it to /var even for an otherwise link-free worker.
            guard let actual = realpath(worker.path, nil) else { throw OfficialModuleError.integrity }
            defer { free(actual) }
            guard info["NearpaneStageEngineABI"] as? Int == 1,
                  info["NearpaneMinimumHostBuild"] as? Int == item.minimumHostBuild,
                  info["NearpaneMaximumHostBuild"] as? Int == item.maximumHostBuild,
                  worker.path == String(cString: actual),
                  FileManager.default.isExecutableFile(atPath: worker.path),
                  let digest = info["NearpaneSpacesEngineSHA256"] as? String,
                  SHA256.hash(data: try Data(contentsOf: worker)).map({ String(format: "%02x", $0) }).joined() == digest
            else { throw OfficialModuleError.integrity }
            return
        }
        let required = item.id == BuiltinCatalog.lyrics
            ? "MediaRemote/MediaRemoteAdapter.framework/MediaRemoteAdapter"
            : "Riftlet_RiftletAdapters.bundle"
        guard FileManager.default.fileExists(atPath: resourceRoot.appendingPathComponent(required).path) else { throw OfficialModuleError.archive }
    }

    nonisolated public static func checkSignature(_ bundle: URL, _ item: OfficialModuleArtifact) throws {
        let requirement = "anchor apple generic and identifier \"" + item.bundleIdentifier + "\" and certificate leaf[subject.OU] = \"" + PublicReleasePreset.teamID + "\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        child.arguments = ["--verify", "--deep", "--strict", "-R", "=" + requirement, bundle.path]
        child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        try child.run(); child.waitUntilExit()
        guard child.terminationStatus == 0 else { throw OfficialModuleError.signature }
    }

    nonisolated public static func download(_ url: URL) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let file: URL, response: URLResponse
        do {
            if url.lastPathComponent == StageR4ReleaseAuthority.assetName {
                let (stream, response) = try await session.bytes(from: url)
                try validateDownloadResponse(response)
                let limit = StageR4ReleaseAuthority.maximumBytes
                guard response.expectedContentLength <= limit else { throw OfficialModuleError.integrity }
                var bytes = Data()
                for try await byte in stream {
                    guard bytes.count < limit else { throw OfficialModuleError.integrity }
                    bytes.append(byte)
                }
                guard !bytes.isEmpty else { throw OfficialModuleError.integrity }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
                try bytes.write(to: copy, options: .withoutOverwriting)
                return copy
            }
            (file, response) = try await session.download(from: url)
        }
        catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw OfficialModuleError.unavailable
        }
        try validateDownloadResponse(response)
        // Preserve the URLSession temporary file until installation finishes.
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-module-" + UUID().uuidString + ".zip")
        try FileManager.default.moveItem(at: file, to: copy)
        return copy
    }

    nonisolated static func validateDownloadResponse(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, response.url?.scheme == "https" else {
            throw OfficialModuleError.unavailable
        }
        switch response.statusCode {
        case 200: return
        case 404, 410: throw OfficialModuleError.notPublished
        default: throw OfficialModuleError.serverUnavailable
        }
    }

    nonisolated public static func unpack(_ archive: URL, _ destination: URL, _ item: OfficialModuleArtifact) throws {
        let listing = Process(), pipe = Pipe()
        listing.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        listing.arguments = ["-Z1", archive.path]; listing.standardOutput = pipe; listing.standardError = FileHandle.nullDevice
        try listing.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile(); listing.waitUntilExit()
        guard listing.terminationStatus == 0, bytes.count < 4 * 1024 * 1024,
              let names = String(data: bytes, encoding: .utf8), !names.isEmpty,
              names.split(separator: "\n").allSatisfy({ entry in
                  let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
                  return parts.first == Substring(item.bundleName) && !parts.contains("..") && !entry.contains("\\")
              }) else { throw OfficialModuleError.archive }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        child.arguments = ["-x", "-k", archive.path, destination.path]
        child.standardOutput = FileHandle.nullDevice; child.standardError = FileHandle.nullDevice
        try child.run(); child.waitUntilExit()
        guard child.terminationStatus == 0 else { throw OfficialModuleError.archive }
    }
}
