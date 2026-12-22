import Foundation
import Darwin
import RiftletCore

/// Legacy file settings round-trip for rollback. No collector or file store is
/// initialized from these fields by the screenshot module.
struct TrayDisplayPreferences: Codable, Equatable {
    var version = 1
    var screenshotSeconds: TimeInterval? = 120
    var fileSeconds: TimeInterval? = nil
    var collectDownloads = false
    static let filename = "tray-display-settings.json"

    init(screenshotSeconds: TimeInterval? = 120, fileSeconds: TimeInterval? = nil, collectDownloads: Bool = false) {
        self.screenshotSeconds = screenshotSeconds; self.fileSeconds = fileSeconds
        self.collectDownloads = collectDownloads
    }
    private enum CodingKeys: String, CodingKey { case version, screenshotSeconds, fileSeconds, collectDownloads }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        guard values.contains(.screenshotSeconds) else { throw CocoaError(.coderReadCorrupt) }
        screenshotSeconds = try values.decodeIfPresent(Double.self, forKey: .screenshotSeconds)
        fileSeconds = values.contains(.fileSeconds) ? try values.decodeIfPresent(Double.self, forKey: .fileSeconds) : 600
        collectDownloads = try values.decodeIfPresent(Bool.self, forKey: .collectDownloads) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(version, forKey: .version)
        if let screenshotSeconds { try values.encode(screenshotSeconds, forKey: .screenshotSeconds) }
        else { try values.encodeNil(forKey: .screenshotSeconds) }
        if let fileSeconds { try values.encode(fileSeconds, forKey: .fileSeconds) }
        else { try values.encodeNil(forKey: .fileSeconds) }
        try values.encode(collectDownloads, forKey: .collectDownloads)
    }
    func validate() throws {
        guard version == 1,
              [screenshotSeconds, fileSeconds].allSatisfy({ $0.map { $0.isFinite && (10...86_400).contains($0) } ?? true }) else {
            throw CocoaError(.coderReadCorrupt)
        }
    }
    enum DisplayReadError: Error {
        case damaged(Data)
        case unsupported
    }

    // The retired file board still needs its original values on rollback.
    // Read only the active field, and change only that field in a v1 document.
    private static func displayDocument(in root: URL) throws -> [String: Any]? {
        let url = root.appendingPathComponent(filename)
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size <= 65_536, info.st_nlink == 1 else { throw CocoaError(.fileReadNoPermission) }
        let bytes = try handle.read(upToCount: 65_537) ?? Data()
        guard bytes.count == info.st_size else { throw CocoaError(.fileReadUnknown) }
        struct Header: Decodable { let version: Int }
        guard let object = try? JSONSerialization.jsonObject(with: bytes, options: [.fragmentsAllowed]) else {
            throw DisplayReadError.damaged(bytes)
        }
        guard let document = object as? [String: Any],
              (try? JSONDecoder().decode(Header.self, from: bytes))?.version == 1 else {
            throw DisplayReadError.unsupported
        }
        return document
    }

    static func forScreenshots(in root: URL) throws -> Self {
        guard let document = try displayDocument(in: root) else { return try load(in: root) }
        // Decode strictly (JSON booleans must not be mistaken for numbers).
        let fields = document.filter { $0.key == "version" || $0.key == "screenshotSeconds" }
        let result = try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: fields))
        try result.validate()
        return result
    }

    static func saveScreenshotDuration(_ seconds: TimeInterval?, in root: URL, repair: Data?) throws -> Self {
        let next = Self(screenshotSeconds: seconds)
        try next.validate()
        let url = root.appendingPathComponent(filename)
        do {
            if var document = try displayDocument(in: root) {
                document["screenshotSeconds"] = seconds.map { $0 as Any } ?? NSNull()
                let data = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .prettyPrinted])
                guard data.count <= 65_536 else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                return next
            }
        } catch DisplayReadError.damaged(let bytes) {
            // A stale warning cannot authorize replacing a different broken document.
            guard bytes == repair else { throw DisplayReadError.damaged(bytes) }
            let preserved = root.appendingPathComponent("tray-display-recovery-" + UUID().uuidString)
            try bytes.write(to: preserved, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: preserved.path)
        }
        try next.save(in: root)
        return next
    }

    static func load(in root: URL) throws -> Self {
        let canonical = root.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: canonical.path) {
            let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: canonical))
            try value.validate(); return value
        }
        // Earlier integrations could retain upstream lifecycle preferences under
        // different settings filenames. Read only the explicit duration key;
        // do not rewrite the source, reinterpret null as on, or import user media.
        let candidates = (try? FileManager.default.contentsOfDirectory(at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])) ?? []
        for url in candidates.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent.lowercased()
            guard url.pathExtension == "json", name.contains("settings") || name.contains("preferences") || name.contains("lifecycle"),
                  let attributes = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                  (attributes.fileSize ?? Int.max) <= 65_536,
                  let data = try? Data(contentsOf: url),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let settings = object["lifecycle"] as? [String: Any] ?? object
            guard let raw = settings["archiveAfterSeconds"] else { continue }
            if raw is NSNull { return .init(screenshotSeconds: nil) }
            if let seconds = raw as? Double, seconds.isFinite, (60...600).contains(seconds) {
                return .init(screenshotSeconds: seconds)
            }
        }
        return .init()
    }
    func save(in root: URL) throws {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let url = root.appendingPathComponent(Self.filename)
        try encoder.encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    func isCurrent(_ row: AssetRecord, at now: Date) -> Bool {
        guard row.visibility == .visible else { return false }
        return isWithinScreenshotDisplayPeriod(row.image, at: now)
    }
    func isWithinScreenshotDisplayPeriod(_ image: ImportedAsset, at now: Date) -> Bool {
        screenshotSeconds.map { now < image.importedAt.addingTimeInterval($0) } ?? true
    }
}
