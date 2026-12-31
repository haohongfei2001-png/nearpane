import Foundation
import Darwin

public enum OverviewShortcutChoice: String, Codable, CaseIterable, Sendable {
    case nearpane, controlUp, off
}

public struct ModulePreference: Codable, Equatable, Sendable {
    public var id: String
    public var enabled: Bool
    // Retain the legacy flag for downgrade compatibility. Only an explicit
    // placement may move an entry off the button board.
    public var pinned: Bool
    public var inStatusMenu: Bool

    public init(id: String, enabled: Bool, pinned: Bool = true, inStatusMenu: Bool = false) {
        self.id = id
        self.enabled = enabled
        self.pinned = pinned
        self.inStatusMenu = inStatusMenu
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        pinned = try c.decode(Bool.self, forKey: .pinned)
        inStatusMenu = try c.decodeIfPresent(Bool.self, forKey: .inStatusMenu) ?? false
    }
}

/// Preserve each independent module's saved identity, state and position.
/// Older combined releases may have already consumed a task preference; absence
/// never grants permission to enable the newly separate task or file board.
enum QuickNotesModuleMigration {
    static func merge(_ saved: [ModulePreference]) -> [ModulePreference] { saved }
}

/// Local overrides only. The system's accessibility settings always win.
public struct PaneAppearance: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable { case system, light, dark }
    public var mode: Mode = .system
    /// nil preserves the original per-display choices until a person adjusts
    /// transparency. An explicit default applies to every display as well.
    public var glass: PanelGlassSettings?
    public var opaque = false
    public var highContrast = false
    public init() {}
}

public struct HostConfiguration: Codable, Equatable, Sendable {
    public static let schemaVersion = 1
    public var version = schemaVersion
    public var edge: SurfaceEdge = .right
    public var preferredDisplayID: String?
    /// Transient withdrawal is distinct from the user's persistent 44 pt rail state.
    public var surfaceHidden: Bool = false
    /// The sidebar remains visible as its edge rail when minimized.
    public var surfaceMinimized: Bool = false
    public var showsDotShortcut = false
    public var dotInStatusMenu = false
    public var showsMenuBarIcon = true
    public var overviewShortcut: OverviewShortcutChoice = .nearpane
    public var candidateTrayConnected = true
    public var showsWindowThumbnails = true
    public var experimentalSpaceObservation = false
    public var workspaces = WorkspacePreferences()
    public var displays: [String: DisplaySettings] = [:]
    public var modules: [ModulePreference] = []
    public var clockTimeZoneID: String?
    public var accent: ProductAccent = .system
    public var paneAppearance = PaneAppearance()
    public var fixture: DesktopFixture = .internalScopes3Plus1

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        edge = try c.decode(SurfaceEdge.self, forKey: .edge)
        preferredDisplayID = try c.decodeIfPresent(String.self, forKey: .preferredDisplayID)
        candidateTrayConnected = try c.decodeIfPresent(Bool.self, forKey: .candidateTrayConnected) ?? true
        let legacyHidden = try c.decodeIfPresent(Bool.self, forKey: .surfaceHidden) ?? false
        // Before the rail state existed, the status-menu "minimize" action wrote
        // surfaceHidden. Migrate that persisted user intent to the visible rail.
        surfaceMinimized = try c.decodeIfPresent(Bool.self, forKey: .surfaceMinimized) ?? legacyHidden
        surfaceHidden = c.contains(.surfaceMinimized) ? legacyHidden : false
        showsDotShortcut = try c.decodeIfPresent(Bool.self, forKey: .showsDotShortcut) ?? false
        dotInStatusMenu = try c.decodeIfPresent(Bool.self, forKey: .dotInStatusMenu) ?? false
        showsMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showsMenuBarIcon) ?? true
        overviewShortcut = try c.decodeIfPresent(OverviewShortcutChoice.self, forKey: .overviewShortcut) ?? .nearpane
        showsWindowThumbnails = try c.decodeIfPresent(Bool.self, forKey: .showsWindowThumbnails) ?? true
        experimentalSpaceObservation = try c.decodeIfPresent(Bool.self, forKey: .experimentalSpaceObservation) ?? false
        workspaces = try c.decodeIfPresent(WorkspacePreferences.self,forKey:.workspaces) ?? .init()
        displays = try c.decodeIfPresent([String: DisplaySettings].self, forKey: .displays) ?? [:]
        modules = try c.decode([ModulePreference].self, forKey: .modules)
        let clockZone = try c.decodeIfPresent(String.self, forKey: .clockTimeZoneID)
        clockTimeZoneID = clockZone.flatMap { TimeZone.knownTimeZoneIdentifiers.contains($0) ? $0 : nil }
        fixture = try c.decode(DesktopFixture.self, forKey: .fixture)
        accent = try c.decodeIfPresent(ProductAccent.self, forKey: .accent) ?? .system
        paneAppearance = try c.decodeIfPresent(PaneAppearance.self, forKey: .paneAppearance) ?? .init()
    }

    public func validated() throws -> Self {
        guard version == Self.schemaVersion else { throw ConfigurationError.unsupportedVersion }
        func validMeasures(_ values: [DisplayMetric: Measure]) -> Bool {
            values.allSatisfy { metric, measure in
                metric == .panelWidth || metric == .panelHeight ? measure.validPanelExtent : measure.valid
            }
        }
        guard paneAppearance.glass?.valid != false, workspaces.excludedApps.allSatisfy({ !$0.isEmpty && $0.count <= 255 }), displays.count <= 64, displays.allSatisfy({ key, value in
            !key.isEmpty && key.count <= 120 && (0...WorkbenchVisualPolicy.revision).contains(value.visualStyleRevision)
                && value.glass.valid && value.retiredGlassOverrides?.valid != false
                && value.toolAnchor?.anchor.geometry.isValid != false && value.floatingPosition?.x.isFinite != false
                && value.floatingPosition?.y.isFinite != false && validMeasures(value.measures)
                && validMeasures(value.retiredVisualOverrides)
                && value.notebookHeight.map(DisplaySettings.notebookHeightRange.contains) != false
        }), modules.count <= 100,
              Set(modules.map(\.id)).count == modules.count,
              modules.allSatisfy({ !$0.id.isEmpty && $0.id.count <= 120 }),
              (preferredDisplayID?.count ?? 0) <= 120 else { throw ConfigurationError.invalid }
        return self
    }
}

public enum ProductAccent: String, CaseIterable, Codable, Sendable {
    case system, purple, blue, teal, green, orange, pink, graphite
}

public enum ConfigurationError: Error { case unsupportedVersion, invalid }

@MainActor
public protocol ConfigurationStore {
    func load() async throws -> HostConfiguration
    func save(_ configuration: HostConfiguration) async throws
    func saveClock(_ configuration: HostConfiguration) async throws
    var clockNeedsAttention: Bool { get }
    /// Only stores with an independent clock sidecar may report this state.
    var activeConfigurationMissing: Bool { get }
}
extension ConfigurationStore {
    public var clockNeedsAttention: Bool { false }
    public var activeConfigurationMissing: Bool { false }
    public func saveClock(_ configuration: HostConfiguration) async throws { try await save(configuration) }
}

@MainActor
public final class FileConfigurationStore: ConfigurationStore {
    public let url: URL
    private let clockFile: URL?
    public private(set) var clockNeedsAttention = false
    public private(set) var activeConfigurationMissing = false
    private var inlineClock: String?
    // Once a live host has observed its main settings file, a later missing
    // path is not a first install. Preserve that distinction across retries.
    private var hasObservedMain = false
    private let beforeWrite: (@Sendable () throws -> Void)?
    public init(url: URL, activeProfile: Bool = false) {
        self.url = url
        clockFile = activeProfile ? url.deletingLastPathComponent().appendingPathComponent("clock-time-zone.v1.json") : nil
        beforeWrite = nil
    }
    // Fault/latency injection uses the same actor and real atomic writer.
    init(url: URL, activeProfile: Bool = false, beforeWrite: @escaping @Sendable () throws -> Void) {
        self.url = url
        clockFile = activeProfile ? url.deletingLastPathComponent().appendingPathComponent("clock-time-zone.v1.json") : nil
        self.beforeWrite = beforeWrite
    }

    public func load() async throws -> HostConfiguration {
        activeConfigurationMissing = false
        let loaded = try await ConfigurationFileIO.shared.load(url: url, clockFile: clockFile)
        activeConfigurationMissing = loaded.activeConfigurationMissing ||
            (clockFile != nil && hasObservedMain && !loaded.hasMainDocument)
        hasObservedMain = hasObservedMain || loaded.hasMainDocument
        inlineClock = loaded.inlineClock
        clockNeedsAttention = loaded.clockNeedsAttention
        return loaded.configuration
    }

    public func saveClock(_ configuration: HostConfiguration) async throws {
        guard let clockFile else { try await save(configuration); return }
        try await ConfigurationFileIO.shared.saveClock(configuration.clockTimeZoneID, to: clockFile,
                                                       needsAttention: clockNeedsAttention)
        clockNeedsAttention = false
    }

    public func save(_ configuration: HostConfiguration) async throws {
        try await ConfigurationFileIO.shared.save(configuration, to: url,
            activeProfile: clockFile != nil, requiresExisting: hasObservedMain || activeConfigurationMissing,
            clockNeedsAttention: clockNeedsAttention, inlineClock: inlineClock, beforeWrite: beforeWrite)
        hasObservedMain = true
    }
}

/// Every configuration store uses this one executor, including startup migration
/// and clock recovery. Encoding and filesystem calls never run on MainActor, and
/// writes to the same path cannot overlap through a second store instance.
private actor ConfigurationFileIO {
    static let shared = ConfigurationFileIO()
    struct Loaded: Sendable {
        var configuration: HostConfiguration
        var inlineClock: String?
        var clockNeedsAttention: Bool
        var activeConfigurationMissing = false
        var hasMainDocument = false
    }

    private let limit = 128 * 1024

    // Only ENOENT is a new document. Following an alias here can import
    // another profile, and opening a FIFO can block this shared writer.
    private func document(at url: URL) throws -> stat? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == getuid(), info.st_size <= limit else { throw ConfigurationError.invalid }
        return info
    }

    private func existingProfileEvidence(at url: URL) -> Bool {
        let root = url.deletingLastPathComponent()
        let files = [root.appendingPathComponent("clock-time-zone.v1.json"),
                     root.appendingPathComponent("sidebar-notebook.json"),
                     root.deletingLastPathComponent().appendingPathComponent("profile.version")]
        return files.contains { file in
            var info = stat()
            return lstat(file.path, &info) == 0 || errno != ENOENT
        }
    }

    private func sameDocument(_ lhs: stat, _ rhs: stat) -> Bool {
        lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino && lhs.st_size == rhs.st_size &&
            lhs.st_mode == rhs.st_mode && lhs.st_nlink == rhs.st_nlink && lhs.st_uid == rhs.st_uid &&
            lhs.st_mtimespec.tv_sec == rhs.st_mtimespec.tv_sec && lhs.st_mtimespec.tv_nsec == rhs.st_mtimespec.tv_nsec &&
            lhs.st_ctimespec.tv_sec == rhs.st_ctimespec.tv_sec && lhs.st_ctimespec.tv_nsec == rhs.st_ctimespec.tv_nsec
    }

    // The bounded read is shared by startup and live rechecks. A document
    // replaced or edited in place during either operation is not a trusted
    // input merely because the replacement happened to have the same length.
    private func readDocument(at url: URL, expected: stat) throws -> (Data, FileHandle) {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            var info = stat()
            guard fstat(fd, &info) == 0, sameDocument(expected, info) else { throw ConfigurationError.invalid }
            let data = try handle.read(upToCount: limit + 1) ?? Data()
            guard data.count == expected.st_size, fstat(fd, &info) == 0, sameDocument(expected, info),
                  let current = try document(at: url), sameDocument(expected, current) else { throw ConfigurationError.invalid }
            return (data, handle)
        } catch {
            try? handle.close()
            throw error
        }
    }

    private func decodeConfiguration(_ data: Data, at url: URL, handle: FileHandle, allowRetired: Bool) throws -> HostConfiguration {
        let decoder = JSONDecoder()
        do { return try decoder.decode(HostConfiguration.self, from: data).validated() }
        catch {
            // Only live profiles recover retired appearance fields. A future
            // format or broken current field still refuses both read and write.
            guard allowRetired else { throw error }
            decoder.userInfo[DisplaySettings.recoverRetiredValues] = true
            let configuration = try decoder.decode(HostConfiguration.self, from: data).validated()
            try preserveOriginal(data, handle: handle, at: url)
            return configuration
        }
    }

    func load(url: URL, clockFile: URL?) throws -> Loaded {
        if clockFile != nil { try ProfileLease.checkPath(url.deletingLastPathComponent()) }
        guard let original = try document(at: url) else {
            var result = applyingClock(clockFile, to: .init())
            // Stable seeds the main file before publishing a generation. A
            // missing document after validation is not an empty install preset.
            if clockFile != nil { result.activeConfigurationMissing = existingProfileEvidence(at: url) }
            return result
        }
        let (data, handle) = try readDocument(at: url, expected: original)
        defer { try? handle.close() }
        let configuration = try decodeConfiguration(data, at: url, handle: handle, allowRetired: clockFile != nil)
        var result = applyingClock(clockFile, to: configuration)
        result.hasMainDocument = true
        return result
    }

    private func applyingClock(_ clockFile: URL?, to loaded: HostConfiguration) -> Loaded {
        var configuration = loaded
        let inlineClock = configuration.clockTimeZoneID
        var clockNeedsAttention = false
        if let clockFile {
            do { configuration.clockTimeZoneID = try readClock(at: clockFile, configuration: configuration) }
            catch {
                clockNeedsAttention = true
                configuration.clockTimeZoneID = nil
            }
        }
        return Loaded(configuration: configuration, inlineClock: inlineClock, clockNeedsAttention: clockNeedsAttention)
    }

    private func preserveOriginal(_ bytes: Data, handle: FileHandle, at url: URL) throws {
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == bytes.count else { throw ConfigurationError.invalid }
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("host-configuration-recovery-\(info.st_dev)-\(info.st_ino)")
        do {
            try bytes.write(to: backup, options: .withoutOverwriting)
        } catch CocoaError.fileWriteFileExists {
            let fd = open(backup.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
            let saved = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? saved.close() }
            var existing = stat()
            guard fstat(fd, &existing) == 0, existing.st_mode & S_IFMT == S_IFREG,
                  existing.st_size == bytes.count,
                  try saved.read(upToCount: bytes.count + 1) == bytes else { throw ConfigurationError.invalid }
        }
    }

    private func readClock(at file: URL, configuration: HostConfiguration) throws -> String? {
        // Staged import validation uses the default store and sees exactly its canonical document.
        try ProfileLease.checkPath(file)
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            guard errno == ENOENT else { throw CocoaError(.fileReadNoPermission) }
            if configuration.clockTimeZoneID != nil { try saveClock(configuration.clockTimeZoneID, to: file, needsAttention: false) }
            return configuration.clockTimeZoneID
        }
        let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? reader.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, info.st_size <= 256 else { throw ConfigurationError.invalid }
        let bytes = try reader.read(upToCount: 257) ?? Data()
        guard bytes.count <= 256 else { throw ConfigurationError.invalid }
        let zone = try JSONDecoder().decode(String?.self, from: bytes)
        guard zone.map(TimeZone.knownTimeZoneIdentifiers.contains) ?? true else { throw ConfigurationError.invalid }
        return zone
    }

    func saveClock(_ zone: String?, to clockFile: URL, needsAttention: Bool) throws {
        guard zone.map(TimeZone.knownTimeZoneIdentifiers.contains) ?? true else { throw ConfigurationError.invalid }
        try ProfileLease.checkPath(clockFile)
        if needsAttention {
            var info = stat()
            if lstat(clockFile.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid() else { throw ConfigurationError.invalid }
                // Preserve the bad record until explicit reset. A hard link retains even a large
                // bad file without copying its contents. The atomic replacement unlinks only our name.
                let backup = clockFile.deletingLastPathComponent().appendingPathComponent("clock-recovery-\(info.st_dev)-\(info.st_ino)")
                if info.st_nlink == 1 {
                    guard link(clockFile.path, backup.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
                } else {
                    var saved = stat()
                    guard info.st_nlink == 2, lstat(backup.path, &saved) == 0,
                          saved.st_dev == info.st_dev, saved.st_ino == info.st_ino else { throw ConfigurationError.invalid }
                }
            } else if errno != ENOENT { throw CocoaError(.fileReadNoPermission) }
        }
        // A single atomic replacement is the entire clock change. JSON null records a clear even
        // if an older Host still has an inline value. No authority or other settings live here.
        try JSONEncoder().encode(zone).write(to: clockFile, options: .atomic)
    }

    func save(_ configuration: HostConfiguration, to url: URL,
              activeProfile: Bool, requiresExisting: Bool, clockNeedsAttention: Bool,
              inlineClock: String?, beforeWrite: (@Sendable () throws -> Void)?) throws {
        try beforeWrite?()
        var value = try configuration.validated()
        if clockNeedsAttention { value.clockTimeZoneID = inlineClock }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        guard data.count <= limit else { throw ConfigurationError.invalid }
        let parent = url.deletingLastPathComponent()
        if activeProfile { try ProfileLease.ensureProfileParent(parent) }
        else { try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true) }
        let current = try document(at: url)
        if activeProfile {
            if let current {
                // A restore, disk repair or another version may have replaced
                // the file since startup. Never overwrite an unreadable or
                // future-format main document with an old in-memory snapshot.
                let (bytes, handle) = try readDocument(at: url, expected: current)
                defer { try? handle.close() }
                _ = try decodeConfiguration(bytes, at: url, handle: handle, allowRetired: true)
                guard let latest = try document(at: url), sameDocument(current, latest) else { throw ConfigurationError.invalid }
            } else {
                guard !requiresExisting, !existingProfileEvidence(at: url) else { throw ConfigurationError.invalid }
            }
        }
        try data.write(to: url, options: .atomic)
    }
}

@MainActor
public final class MemoryConfigurationStore: ConfigurationStore {
    public private(set) var value: HostConfiguration
    public init(_ value: HostConfiguration = HostConfiguration()) { self.value = value }
    public func load() async throws -> HostConfiguration { try value.validated() }
    public func save(_ configuration: HostConfiguration) async throws { value = try configuration.validated() }
}
