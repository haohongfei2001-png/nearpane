import Foundation
import CryptoKit
import Darwin
import SQLite3
import NearpaneUI

/// An explicit allow-list keeps login state, diagnostics, feedback, binaries and
/// unrelated Application Support folders out of a user's portable copy.
struct PersonalArchive: Sendable {
    enum Group: String, CaseIterable, Sendable {
        case notes = "记事本与待办", pictures = "截图与索引", previous = "旧版保存的文件"
        case music = "歌词与缓存", settings = "主程序设置", speech = "语音副本"
    }
    struct Item: Sendable, Equatable {
        let group: Group
        let path: String
        let size: Int64
        private let device: dev_t
        private let inode: UInt64
        private let seconds: Int, nanos: Int
        private let changeSeconds: Int, changeNanos: Int

        init(group: Group, path: String, info: stat) {
            self.group = group
            self.path = path
            size = info.st_size
            device = info.st_dev
            inode = info.st_ino
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
            // A sync client can preserve mtime even after changing bytes in place.
            changeSeconds = info.st_ctimespec.tv_sec
            changeNanos = info.st_ctimespec.tv_nsec
        }
    }
    struct Report: Sendable {
        let items: [Item]
        let free: Int64?
        var captureNotice: String? = nil
        var size: Int64 { items.reduce(0) { $0 + $1.size } }
        func count(_ group: Group) -> Int { items.filter { $0.group == group }.count }
        func bytes(_ group: Group) -> Int64 { items.filter { $0.group == group }.reduce(0) { $0 + $1.size } }
    }
    enum Failure: String, LocalizedError {
        case invalid = "备份内容不完整、格式不支持或校验失败。请重新选择原始备份文件夹。"
        case writingChanged = "取回的记录与副本清单不符。请从原备份重新取回。"
        case changed = "复制期间资料发生变化。请暂停编辑或截图，再试一次。"
        case lowSpace = "目标磁盘空间不足。请清理空间或选择其他磁盘。"
        case unsafe = "存在无法安全读取的链接或非普通文件。请检查资料位置。"
        case recursive = "请选择当前资料和备份目录以外的位置。"
        case database = "截图索引忙碌或无法读取。请稍后再试。"
        case missingAssets = "截图索引缺少资料表，未生成副本。请保留原目录，先另存截图原图，或选择另一份完整备份。"
        case previousFolder = "旧版文件板的 files 目录被文件占用。请先在访达中保留并移开该文件，再重试。"
        case empty = "还没有可备份的资料。"
        case pendingOnly = "未找到可备份的已入库资料。请检查 Riftlet/captures 文件夹，确认并另存需要的截图原件。"
        case incomplete = "未能安全清理临时副本。请检查目标位置中的「Nearpane Incomplete」文件夹，确认内容后再处理。"
        case voiceUnavailable = "未找到可读取的语音记录。其他资料仍可单独备份。"
        var errorDescription: String? { rawValue }
    }
    private struct Manifest: Codable {
        let version: Int
        let created: Date
        let recovered: Date?
        let writingHealth: String?
        let omittedCaptures: Int?
        let media: MediaCheck?
        let files: [String: String]
        // Optional for compatibility with pre-021 backups. Never present a
        // deliberately limited copy as a complete profile backup.
        let writingOnly: Bool?
    }
    struct MediaCheck: Codable, Sendable {
        var missing = [UUID]()
        var changed = [UUID]()
        var unknown = 0
        var notice: String? {
            var details = [String]()
            if !missing.isEmpty { details.append("缺失 " + String(missing.count) + " 张") }
            if !changed.isEmpty { details.append("不匹配 " + String(changed.count) + " 张") }
            if unknown != 0 { details.append("有记录无法确认") }
            guard !details.isEmpty else { return nil }
            return "截图索引中" + details.joined(separator: "、") + "。可读文件已保留，请核对原设备的 Riftlet/media 和副本清单。"
        }
    }
    struct Notices: Sendable {
        var health: RecoveredWriting.Health?
        var omittedCaptures: Int?
        var media: MediaCheck?
        var mediaNotice: String? { media?.notice }

        var writingNotice: String? {
            switch health {
            case .unreadable: "笔记或待办原件已保留，但无法读取，暂不能加入。请保留整个副本，包括恢复文件。"
            case .newer: "笔记或待办原件已保留，格式不受支持。请使用支持该格式的版本打开。"
            case .partial: "部分增量记录无法核对。原件已保留，暂不能直接加入笔记和待办。"
            case .empty: "副本中没有可加入的笔记或待办。"
            case .ready, nil: nil
            }
        }

        var captureNotice: String? {
            guard let count = omittedCaptures, count != 0 else { return nil }
            let detail = count > 0 ? "有 " + String(count) + " 张截图原件未包含在备份中。" : "未能核对未收录截图。"
            return detail + "请在原设备的 Riftlet/captures 文件夹中确认并另存需要的图片。"
        }

        var warnings: [String] { [writingNotice, captureNotice, mediaNotice].compactMap { $0 } }
    }

    // A limited transfer reads only the inputs needed by retainedContents.
    // No directory enumeration or copying of old revisions into the target.
    private static let writingInputs = ["sidebar-notebook.json", "sidebar-notebook.v1-backup.json",
                                        "sidebar-notebook.journal-v1.jsonl", "sidebar-notebook.journal-v2.jsonl"]
    private static func writingHashes(in files: [String: String]) -> [String: String] {
        writingInputs.reduce(into: [:]) { result, name in
            let path = "Nearpane/" + name
            result[path] = files[path]
        }
    }

    // Root is the active profile's Nearpane directory, never guessed from HOME.
    let root: URL
    private let capacity: @Sendable (URL) throws -> Int64?
    init(root: URL, capacity: @escaping @Sendable (URL) throws -> Int64? = PersonalArchive.available) {
        self.root = root
        self.capacity = capacity
    }
    private var support: URL { root.deletingLastPathComponent() }
    private var fm: FileManager { .default }
    private static let database = "Riftlet/queue.sqlite"
    private static let reserve: Int64 = 64 * 1024 * 1024
    private static let index = "Nearpane-Backup.json"

    static func available(_ url: URL) -> Int64? {
        // URL caches volumeAvailableCapacity for the lifetime of a transfer.
        // Ask the filesystem again, including after the last staged write.
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
              let bytes = attributes[.systemFreeSize] as? NSNumber else { return nil }
        return bytes.int64Value
    }

    static func checkSpace(required: Int64, available: Int64?) throws {
        if let available, available < reserve || required > available - reserve { throw Failure.lowSpace }
    }

    private static func metadata(_ url: URL) throws -> stat? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        // A regular name in the allow-list can still alias excluded data.
        // Apply the same ownership rule to files, manifests and SQLite sidecars.
        guard info.st_mode & S_IFMT == S_IFDIR ||
              (info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1) else { throw Failure.unsafe }
        return info
    }

    /// Never follow symlinks (including a replaced ancestor such as Riftlet).
    func folder(_ group: Group) throws -> URL? {
        let parts: [String]
        switch group {
        case .notes, .settings: parts = ["Nearpane"]
        case .previous: parts = ["Riftlet", "files"]
        case .pictures: parts = ["Riftlet", "media"]
        case .music: parts = ["Nearpane", "Lyrics"]
        case .speech: return nil // Only portable copies, never a live voice database.
        }
        var url = support
        for part in parts {
            url.appendPathComponent(part, isDirectory: true)
            guard let s = try Self.metadata(url) else { return nil }
            if group == .previous && part == "files" && s.st_mode & S_IFMT == S_IFREG {
                throw Failure.previousFolder
            }
            guard s.st_mode & S_IFMT == S_IFDIR else { throw Failure.unsafe }
        }
        return url
    }

    // Capture failures and cancelled selections can leave PNGs here. Never
    // copy them or their names. Compare only with media of equal length,
    // since a successful import may have renamed the same original.
    func capturesFolder() throws -> URL? {
        var url = support
        for name in ["Riftlet", "captures"] {
            url.appendPathComponent(name, isDirectory: true)
            guard let info = try Self.metadata(url) else { return nil }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw Failure.unsafe }
        }
        return url
    }

    private func omittedCaptures(in items: [Item], copied: [String: String] = [:]) throws -> Int {
        do {
            guard let folder = try capturesFolder() else { return 0 }
            let names = try fm.contentsOfDirectory(atPath: folder.path).filter { $0.lowercased().hasSuffix(".png") }
            guard !names.isEmpty else { return 0 }
            let media = Dictionary(grouping: items.filter { $0.path.hasPrefix("Riftlet/media/") }, by: \.size)
            var hashes = [Int64: Set<String>]()
            var count = 0
            for name in names {
                try Task.checkCancellation()
                let url = folder.appendingPathComponent(name)
                guard let info = try Self.metadata(url), info.st_mode & S_IFMT == S_IFREG else { throw Failure.unsafe }
                let entry = Item(group: .pictures, path: "Riftlet/captures/" + name, info: info)
                if let candidates = media[entry.size] {
                    if hashes[entry.size] == nil {
                        hashes[entry.size] = try Set(candidates.map { item -> String in
                            if let hash = copied[item.path] { return hash }
                            return try Self.digest(support.appendingPathComponent(item.path), entry: item).hash
                        })
                    }
                    let value = try Self.digest(url, entry: entry)
                    if value.item == entry && hashes[entry.size]?.contains(value.hash) == true { continue }
                }
                count += 1
            }
            return count
        } catch is CancellationError { throw CancellationError() }
        catch { return -1 }
    }

    func report(writingOnly: Bool = false, inspectCaptures: Bool = true) throws -> Report {
        var items: [Item] = []
        func collect(_ path: String, _ group: Group, tree: Bool = false) throws {
            try Task.checkCancellation()
            let url = support.appendingPathComponent(path)
            guard let s = try Self.metadata(url) else { throw Failure.changed }
            if s.st_mode & S_IFMT == S_IFDIR {
                guard tree else { throw Failure.unsafe }
                for name in try fm.contentsOfDirectory(atPath: url.path) where name != ".DS_Store" {
                    try collect(path + "/" + name, group, tree: true)
                }
            } else {
                items.append(Item(group: group, path: path, info: s))
            }
        }
        if let folder = try folder(.notes) {
            let names = try writingOnly ? Self.writingInputs : fm.contentsOfDirectory(atPath: folder.path)
            for name in names {
                if writingOnly, try Self.metadata(folder.appendingPathComponent(name)) == nil { continue }
                if name.hasPrefix("sidebar-notebook.") && (name.hasSuffix(".json") || name.hasSuffix(".jsonl")) {
                    try collect("Nearpane/" + name, .notes)
                } else if !writingOnly, name == "host-configuration.json" || name == "clock-time-zone.v1.json" {
                    // A separate clock file (including an explicit null) overrides legacy inline values.
                    try collect("Nearpane/" + name, .settings)
                }
            }
        }
        if writingOnly {
            return Report(items: items.sorted { $0.path < $1.path }, free: Self.available(root))
        }
        // Whitelist individual preferences. Adjacent files include window geometry,
        // directory grants and device-specific capture state, none of which travel.
        for (parent, names) in [
            ("Nearpane/PublicBoundary", ["preferences.json", "split-ratios.json"]),
            ("Riftlet", ["tray-display-settings.json", "capture-entry-settings.json"])
        ] {
            guard let info = try Self.metadata(support.appendingPathComponent(parent)) else { continue }
            guard info.st_mode & S_IFMT == S_IFDIR else { throw Failure.unsafe }
            for name in names {
                let path = parent + "/" + name
                if try Self.metadata(support.appendingPathComponent(path)) != nil { try collect(path, .settings) }
            }
        }
        if try folder(.music) != nil { try collect("Nearpane/Lyrics", .music, tree: true) }
        if try folder(.previous) != nil { try collect("Riftlet/files", .previous, tree: true) }
        if try folder(.pictures) != nil { try collect("Riftlet/media", .pictures, tree: true) }
        if try Self.metadata(support.appendingPathComponent(Self.database)) != nil {
            try collect(Self.database, .pictures)
        }
        var report = Report(items: items.sorted { $0.path < $1.path }, free: Self.available(root))
        if inspectCaptures {
            report.captureNotice = Notices(omittedCaptures: try omittedCaptures(in: items)).captureNotice
        }
        return report
    }

    private static func digest(_ url: URL, entry: Item) throws -> (hash: String, item: Item) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw Failure.changed }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1 else { throw Failure.unsafe }
        var hash = SHA256()
        // FileHandle can retain each bridged NSData until the entire transfer
        // returns. Drain per block, including both source and staged verification.
        while true {
            try Task.checkCancellation()
            guard let data = try autoreleasepool(invoking: { try handle.read(upToCount: 1024 * 1024) }),
                  !data.isEmpty else { break }
            hash.update(data: data)
        }
        return (Data(hash.finalize()).base64EncodedString(), Item(group: entry.group, path: entry.path, info: s))
    }

    // NSURL may normalize /private/var back to /var. SQLite NOFOLLOW
    // requires the physical path all the way through the parent directory.
    private static func physical(_ url: URL) throws -> String {
        guard let dir = realpath(url.deletingLastPathComponent().path, nil) else { throw Failure.database }
        defer { free(dir) }
        return String(cString: dir) + "/" + url.lastPathComponent
    }

    // Page copying and manifest comparison cannot detect damage that already
    // existed in the source. Check only the isolated copy, including on recovery
    // of older backups. Never scan the live queue while the user is capturing.
    private static func verifyDatabase(_ copy: URL, sizes: [String: Int64], hashes: [String: String]) throws -> MediaCheck? {
        try Task.checkCancellation()
        var db: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        guard sqlite3_open_v2(try physical(copy), &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK
        else { throw Failure.database }
        sqlite3_progress_handler(db, 10_000, { _ in Task.isCancelled ? 1 : 0 }, nil)
        // A truncated file and a metadata-only database both pass SQLite's
        // page checks. Every supported queue needs the real assets table;
        // zero rows is valid and column layouts can differ across releases.
        var schema: OpaquePointer?
        defer { sqlite3_finalize(schema) }
        let table = "SELECT 1 FROM sqlite_master WHERE type='table' AND name='assets' COLLATE NOCASE"
        guard sqlite3_prepare_v2(db, table, -1, &schema, nil) == SQLITE_OK else { throw Failure.database }
        let first = sqlite3_step(schema)
        if first == SQLITE_DONE { throw Failure.missingAssets }
        guard first == SQLITE_ROW, sqlite3_step(schema) == SQLITE_DONE else {
            try Task.checkCancellation()
            throw Failure.database
        }
        guard sqlite3_prepare_v2(db, "PRAGMA integrity_check(1)", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let result = sqlite3_column_text(statement, 0),
              String(cString: result) == "ok", sqlite3_step(statement) == SQLITE_DONE else {
            try Task.checkCancellation()
            throw Failure.database
        }

        // Inspect the same standalone snapshot as the integrity check. Index data
        // never supplies paths to open. Reuse the digests of the actual staged files.
        struct Image: Decodable {
            let id: UUID
            let fileName: String
            let sourceKey: String
            let byteCount: Int64
            let sha256: String
        }
        var count: OpaquePointer?, rows: OpaquePointer?
        defer { sqlite3_finalize(count); sqlite3_finalize(rows) }
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM assets LIMIT 1", -1, &count, nil) == SQLITE_OK else { throw Failure.database }
        if sqlite3_step(count) == SQLITE_DONE { return nil }
        let retired = sqlite3_table_column_metadata(db, nil, "retired_media", "asset_id", nil, nil, nil, nil, nil) == SQLITE_OK
        let sql = "SELECT id,file_name,source_key,image_json FROM assets" +
            (retired ? " WHERE NOT EXISTS (SELECT 1 FROM retired_media r WHERE r.asset_id=assets.id)" : "")
        guard sqlite3_prepare_v2(db, sql, -1, &rows, nil) == SQLITE_OK else { return MediaCheck(unknown: 1) }
        var audit = MediaCheck()
        let decoder = JSONDecoder()
        while true {
            try Task.checkCancellation()
            let status = sqlite3_step(rows)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else { throw Failure.database }
            func column(_ i: Int32) -> String? {
                guard let pointer = sqlite3_column_text(rows, i) else { return nil }
                return String(bytes: UnsafeBufferPointer(start: pointer, count: Int(sqlite3_column_bytes(rows, i))), encoding: .utf8)
            }
            guard let bytes = column(3), let image = try? decoder.decode(Image.self, from: Data(bytes.utf8)),
                  column(0).flatMap(UUID.init(uuidString:)) == image.id, column(1) == image.fileName,
                  column(2) == image.sourceKey, !image.fileName.contains("/"), image.byteCount > 0,
                  image.sha256.utf8.count == 64, image.sha256.allSatisfy(\.isHexDigit)
            else { audit.unknown += 1; continue }
            let key = "Riftlet/media/" + image.fileName
            guard let size = sizes[key], let digest = hashes[key] else { audit.missing.append(image.id); continue }
            if size != image.byteCount || Data(base64Encoded: digest)?.map({ String(format: "%02x", $0) }).joined() != image.sha256.lowercased() {
                audit.changed.append(image.id)
            }
        }
        return audit.notice == nil ? nil : audit
    }

    // Copy committed WAL content through SQLite rather than picking up a torn trio
    // of database, -wal and -shm files. Never open an imported database to recover.
    private static func snapshotDatabase(_ source: URL, to target: URL) throws {
        for suffix in ["-wal", "-shm", "-journal"] {
            let file = URL(fileURLWithPath: source.path + suffix)
            if let info = try metadata(file), info.st_mode & S_IFMT != S_IFREG { throw Failure.unsafe }
        }
        var from: OpaquePointer?, to: OpaquePointer?
        defer { sqlite3_close(from); sqlite3_close(to) }
        guard sqlite3_open_v2(try physical(source), &from, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              sqlite3_open_v2(try physical(target), &to, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              // The destination belongs only to this transfer. Avoid leaving a
              // shared-memory file as SQLite switches the copied WAL header.
              sqlite3_exec(to, "PRAGMA locking_mode=EXCLUSIVE", nil, nil, nil) == SQLITE_OK,
              let task = sqlite3_backup_init(to, "main", from, "main") else { throw Failure.database }
        let status = sqlite3_backup_step(task, -1)
        let finish = sqlite3_backup_finish(task)
        if status == SQLITE_FULL || finish == SQLITE_FULL { throw Failure.lowSpace }
        guard status == SQLITE_DONE, finish == SQLITE_OK else { throw Failure.database }
        // SQLite backup inherits the source header's WAL mode. A standalone
        // read-only copy must work without creating a new WAL or SHM file.
        var mode: OpaquePointer?
        defer { sqlite3_finalize(mode) }
        guard sqlite3_prepare_v2(to, "PRAGMA journal_mode=DELETE", -1, &mode, nil) == SQLITE_OK,
              sqlite3_step(mode) == SQLITE_ROW, let result = sqlite3_column_text(mode, 0),
              String(cString: result) == "delete" else { throw Failure.database }
    }

    // Portable speech has a strictly separate namespace. Never infer paths
    // from a manifest or treat a SQLite database, draft or loose media as input.
    private static func speechFiles(in base: URL) throws -> [Item] {
        let fm = FileManager.default
        let folder = base.appendingPathComponent("VoiceExport")
        guard try metadata(folder).map({ $0.st_mode & S_IFMT == S_IFDIR }) == true else { throw Failure.invalid }
        var items: [Item] = []
        for id in try fm.contentsOfDirectory(atPath: folder.path) where id != ".DS_Store" {
            try Task.checkCancellation()
            let dir = folder.appendingPathComponent(id)
            guard let number = Int64(id), number >= 0, String(number) == id,
                  try metadata(dir).map({ $0.st_mode & S_IFMT == S_IFDIR }) == true else { throw Failure.invalid }
            let names = try fm.contentsOfDirectory(atPath: dir.path)
            guard names.contains("语音转写.txt") else { throw Failure.invalid }
            for name in names where name != ".DS_Store" {
                try Task.checkCancellation()
                guard name == "语音转写.txt" || name.range(of: #"\A[0-9]{4,19}-[0-9]{3,19}\.wav\z"#, options: .regularExpression) != nil,
                      let info = try metadata(dir.appendingPathComponent(name)),
                      info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size > 0 else { throw Failure.invalid }
                items.append(Item(group: .speech, path: "VoiceExport/" + id + "/" + name, info: info))
            }
        }
        guard !items.isEmpty else { throw Failure.invalid }
        return items.sorted { $0.path < $1.path }
    }

    func requireVoiceDatabase() throws {
        let voice = root.appendingPathComponent("Voice")
        guard try Self.metadata(root).map({ $0.st_mode & S_IFMT == S_IFDIR }) == true,
              try Self.metadata(voice).map({ $0.st_mode & S_IFMT == S_IFDIR }) == true,
              let db = try Self.metadata(voice.appendingPathComponent("Saytile.sqlite")),
              db.st_mode & S_IFMT == S_IFREG, db.st_nlink == 1, db.st_size > 0 else { throw Failure.voiceUnavailable }
    }

    /// One private directory for both speech and the archive. If the process
    /// dies it stays visibly incomplete. Never sweep an old name on restart.
    private final class Staging {
        let id = UUID().uuidString
        let url: URL
        private let descriptor: Int32

        init(in target: URL) throws {
            let location = target.appendingPathComponent("Nearpane Incomplete " + id, isDirectory: true)
            try FileManager.default.createDirectory(at: location, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            let fd = open(location.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw Failure.incomplete }
            descriptor = fd
            url = location
        }

        deinit { close(descriptor) }

        // Hold the original directory open so a replacement cannot reuse its inode.
        func verify() throws {
            var held = stat(), current = stat()
            guard fstat(descriptor, &held) == 0, lstat(url.path, &current) == 0,
                  current.st_mode & S_IFMT == S_IFDIR, held.st_dev == current.st_dev,
                  held.st_ino == current.st_ino else { throw Failure.incomplete }
        }

        func discard() throws {
            try verify()
            do { try FileManager.default.removeItem(at: url) }
            catch { throw Failure.incomplete }
        }
    }

    struct Transfer: Sendable {
        let folder: URL
        let notices: Notices
        fileprivate let writingHashes: [String: String]
    }

    func backup(to destination: URL, voiceBytes: Int64,
                stageVoice: @Sendable (URL) async throws -> Void) async throws -> URL {
        try await backupResult(to: destination, voiceBytes: voiceBytes, stageVoice: stageVoice).folder
    }

    func backupResult(to destination: URL, voiceBytes: Int64,
                      stageVoice: @Sendable (URL) async throws -> Void) async throws -> Transfer {
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        try validateTarget(target, excluding: [])
        let before = try report(inspectCaptures: false)
        guard voiceBytes > 0, voiceBytes <= Int64.max - before.size else { throw Failure.invalid }
        try Self.checkSpace(required: before.size + voiceBytes, available: capacity(target))
        let staging = try Staging(in: target)
        let files: [Item]
        do {
            let supplemental = staging.url.appendingPathComponent("VoiceExport")
            try fm.createDirectory(at: supplemental, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try await stageVoice(supplemental)
            try Task.checkCancellation()
            try staging.verify()
            files = try Self.speechFiles(in: staging.url)
            guard files.reduce(Int64(0), { $0 + $1.size }) == voiceBytes,
                  try report(inspectCaptures: false).items == before.items else { throw Failure.changed }
        } catch {
            try staging.discard()
            throw error
        }
        return try transfer(from: self, destination: target, expected: nil, speech: (staging, files))
    }

    private struct RecoverySource: Sendable {
        let created: Date
        let recovered: Date?
        let notices: Notices
        let version: Int
        let files: [String: String]
        let index: Item
        let writingOnly: Bool
    }

    func backup(to destination: URL, writingOnly: Bool = false) throws -> URL {
        try backupResult(to: destination, writingOnly: writingOnly).folder
    }

    func backupResult(to destination: URL, writingOnly: Bool = false) throws -> Transfer {
        try transfer(from: self, destination: destination, expected: nil, writingOnly: writingOnly)
    }

    /// Recover into a new private directory, not live stores. Enumerate the allowed
    /// locations ourselves; never use paths supplied by an external manifest.
    private static func readIndex(_ source: URL, writingOnly: Bool = false) throws -> RecoverySource {
        guard let dir = try Self.metadata(source), dir.st_mode & S_IFMT == S_IFDIR else { throw Failure.invalid }
        let url = source.appendingPathComponent(Self.index)
        guard let index = try Self.metadata(url), index.st_mode & S_IFMT == S_IFREG,
              index.st_size > 0, index.st_size <= 64 * 1024 * 1024 else { throw Failure.invalid }
        let stamp = Item(group: .settings, path: Self.index, info: index)
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.invalid }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, Item(group: .settings, path: Self.index, info: info) == stamp,
              let data = try file.read(upToCount: Int(index.st_size) + 1), data.count == index.st_size,
              fstat(fd, &info) == 0, Item(group: .settings, path: Self.index, info: info) == stamp,
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              [1, 2].contains(manifest.version), !manifest.files.isEmpty,
              manifest.created.timeIntervalSinceReferenceDate.isFinite,
              manifest.recovered?.timeIntervalSinceReferenceDate.isFinite != false else { throw Failure.invalid }
        // An explicit partial recovery has its own complete set of expected
        // files. Never infer it from what's left in a damaged directory.
        let limited = writingOnly || manifest.writingOnly == true
        let files = limited ? Self.writingHashes(in: manifest.files) : manifest.files
        if manifest.writingOnly == true && (manifest.version != 1 ||
            !manifest.files.keys.allSatisfy({ $0.hasPrefix("Nearpane/sidebar-notebook.") })) { throw Failure.invalid }
        if limited && files["Nearpane/sidebar-notebook.json"] == nil { throw Failure.invalid }
        let notices = Notices(health: manifest.writingHealth.flatMap(RecoveredWriting.Health.init(rawValue:)),
                              omittedCaptures: limited ? nil : manifest.omittedCaptures, media: limited ? nil : manifest.media)
        return RecoverySource(created: manifest.created, recovered: manifest.recovered, notices: notices,
                              version: limited ? 1 : manifest.version,
                              files: files, index: stamp, writingOnly: limited)
    }

    struct Preview: Sendable {
        let source, target: URL
        let created: Date
        let recovered: Date?
        let notices: Notices
        let report: Report
        let writingOnly: Bool
        fileprivate let index: Item
        fileprivate let device: dev_t
        fileprivate let inode: UInt64

        var counts: String {
            Group.allCases.compactMap { group in
                let count = report.count(group)
                return count > 0 ? group.rawValue + " " + String(count) : nil
            }.joined(separator: "、")
        }
    }

    private func list(speech: Bool, writingOnly: Bool = false) throws -> [Item] {
        try report(writingOnly: writingOnly, inspectCaptures: false).items + (speech ? Self.speechFiles(in: support) : [])
    }

    /// Inspect only the index and metadata before confirmation. Re-read the
    /// selected index on confirmation; hashes are verified by the transfer.
    func preview(_ source: URL, to destination: URL, writingOnly: Bool = false) throws -> Preview {
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        try validateTarget(target, excluding: [source])
        guard let directory = try Self.metadata(target), directory.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let index = try Self.readIndex(source, writingOnly: writingOnly)
        let original = Self(root: source.appendingPathComponent("Nearpane"))
        let items = try original.list(speech: index.version == 2, writingOnly: index.writingOnly)
        guard Set(index.files.keys) == Set(items.map(\.path)), try original.matchesIndex(index) else { throw Failure.invalid }
        let sidecars = try index.writingOnly ? [] : original.journalStamps(liveDatabase: false)
        guard sidecars.isEmpty || (index.files[Self.database] != nil && sidecars.allSatisfy({ $0.path == Self.database + "-shm" }))
        else { throw Failure.invalid }
        let report = Report(items: items, free: try capacity(target))
        // Limited copies are re-encoded. The input may contain large private
        // stores that never reach the destination. Reserve the safety margin
        // now and check the actual projected size before writing any bytes.
        try Self.checkSpace(required: index.writingOnly ? 0 : report.size, available: report.free)
        return Preview(source: source, target: target, created: index.created, recovered: index.recovered,
                       notices: index.notices, report: report,
                       writingOnly: index.writingOnly, index: index.index,
                       device: directory.st_dev, inode: directory.st_ino)
    }

    // A recovered folder is user-owned and may have changed since the
    // transfer. Only a complete, still verified writing set may enter the editor.
    func verifiedWriting<T>(in transfer: Transfer, read: (URL) throws -> T) throws -> T {
        let copy = transfer.folder
        let index = try Self.readIndex(copy)
        // A second valid copy can replace this directory while the review is
        // open. Verify the writing set originally recovered, not just the new
        // folder's internal consistency. Unrelated media never enter this check.
        guard Self.writingHashes(in: index.files) == transfer.writingHashes else {
            throw Failure.writingChanged
        }
        let recovered = Self(root: copy.appendingPathComponent("Nearpane"))
        let files = try recovered.report(writingOnly: true).items
        let expected = transfer.writingHashes
        guard expected["Nearpane/sidebar-notebook.json"] != nil, Set(files.map(\.path)) == Set(expected.keys)
        else { throw Failure.invalid }
        for entry in files {
            let input = copy.appendingPathComponent(entry.path)
            let opened = try Self.digest(input, entry: entry)
            guard opened.item == entry, opened.hash == expected[entry.path] else { throw Failure.writingChanged }
        }
        let value = try read(recovered.root)
        guard try recovered.report(writingOnly: true).items == files,
              try recovered.matchesIndex(index) else { throw Failure.changed }
        return value
    }

    func recover(_ preview: Preview) throws -> URL {
        try recoverResult(preview).folder
    }

    func recoverResult(_ preview: Preview) throws -> Transfer {
        guard let dir = try Self.metadata(preview.target), dir.st_mode & S_IFMT == S_IFDIR,
              dir.st_dev == preview.device, dir.st_ino == preview.inode else { throw Failure.changed }
        let expected = try Self.readIndex(preview.source, writingOnly: preview.writingOnly)
        guard expected.index == preview.index else { throw Failure.changed }
        return try transfer(from: Self(root: preview.source.appendingPathComponent("Nearpane")),
                            destination: preview.target, expected: expected)
    }

    func recover(_ source: URL, to destination: URL) throws -> URL {
        try transfer(from: Self(root: source.appendingPathComponent("Nearpane")),
                     destination: destination, expected: Self.readIndex(source)).folder
    }

    // A live WAL can hold committed changes without touching the main file.
    // SQLite maintains SHM for readers and may leave an idle rollback journal.
    // A portable snapshot, in contrast, must be completely self-contained.
    private func journalStamps(liveDatabase: Bool) throws -> [Item] {
        var items: [Item] = []
        for suffix in ["-wal", "-journal", "-shm"] {
            let path = Self.database + suffix
            guard let info = try Self.metadata(support.appendingPathComponent(path)) else { continue }
            guard info.st_mode & S_IFMT == S_IFREG else { throw Failure.unsafe }
            if liveDatabase && (suffix == "-shm" || info.st_size == 0) { continue }
            items.append(Item(group: .pictures, path: path, info: info))
        }
        return items
    }

    private func matchesIndex(_ expected: RecoverySource?) throws -> Bool {
        guard let expected else { return true }
        guard let info = try Self.metadata(support.appendingPathComponent(Self.index)),
              info.st_mode & S_IFMT == S_IFREG else { return false }
        return Item(group: .settings, path: Self.index, info: info) == expected.index
    }

    private func transfer(from original: Self, destination: URL, expected: RecoverySource?,
                          speech: (Staging, [Item])? = nil, writingOnly: Bool = false) throws -> Transfer {
        var pending = speech?.0
        do {
            return try copyVerified(from: original, destination: destination, expected: expected,
                                    staging: &pending, speech: speech?.1, writingOnly: writingOnly)
        } catch {
            try pending?.discard()
            switch error {
            case CocoaError.fileWriteOutOfSpace, POSIXError.ENOSPC: throw Failure.lowSpace
            default: throw error
            }
        }
    }

    private func validateTarget(_ target: URL, excluding extra: [URL]) throws {
        let enclosed = [root, support.appendingPathComponent("Riftlet")] + extra
        for dir in enclosed {
            let path = dir.resolvingSymlinksInPath().standardizedFileURL.path
            guard target.path != path && !target.path.hasPrefix(path + "/") else { throw Failure.recursive }
        }
    }

    private func copyVerified(from original: Self, destination: URL, expected: RecoverySource?,
                              staging pending: inout Staging?, speech: [Item]?, writingOnly requestedWritingOnly: Bool) throws -> Transfer {
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        try validateTarget(target, excluding: expected == nil ? [] : [original.support])
        let restoresSpeech = expected?.version == 2
        let withSpeech = restoresSpeech || speech != nil
        let writingOnly = expected?.writingOnly ?? requestedWritingOnly
        guard !writingOnly || !withSpeech else { throw Failure.invalid }
        let before = Report(items: try original.list(speech: restoresSpeech, writingOnly: writingOnly), free: nil)
        // A partial backup is an explicit, usable notebook recovery source, not
        // a collection of stray journal or recovery files without its primary.
        if writingOnly && !before.items.contains(where: { $0.path == "Nearpane/sidebar-notebook.json" }) {
            throw Failure.empty
        }
        let hasDatabase = before.items.contains { $0.path == Self.database }
        let live = expected == nil && hasDatabase
        let journal = try writingOnly ? [] : original.journalStamps(liveDatabase: live)
        // Early exports can include SQLite’s inert SHM cache. Never copy it or
        // open the source database. A WAL or rollback journal may contain data.
        if !live && journal.contains(where: { !hasDatabase || $0.path != Self.database + "-shm" }) {
            throw expected == nil ? Failure.database : Failure.invalid
        }
        guard !before.items.isEmpty || speech != nil else {
            if expected == nil, !writingOnly, try original.omittedCaptures(in: []) != 0 { throw Failure.pendingOnly }
            throw Failure.empty
        }
        if let expected, Set(expected.files.keys) != Set(before.items.map(\.path)) { throw Failure.invalid }
        var remaining = writingOnly ? 0 : before.size
        try Self.checkSpace(required: remaining, available: capacity(target))
        let staging = try pending ?? Staging(in: target)
        pending = staging
        try staging.verify()
        let stage = staging.url
        var digests: [String: String] = [:]
        var verified: [Item] = []
        var copiedSinceCheck: Int64 = 0
        for (offset, entry) in before.items.enumerated() {
            try Task.checkCancellation()
            if (offset > 0 && offset.isMultiple(of: 128)) || copiedSinceCheck >= Self.reserve {
                try Self.checkSpace(required: remaining, available: capacity(target))
                try staging.verify()
                copiedSinceCheck = 0
            }
            let input = original.support.appendingPathComponent(entry.path)
            let output = stage.appendingPathComponent(entry.path)
            if writingOnly {
                let source = try Self.digest(input, entry: entry)
                guard source.item == entry else { throw Failure.changed }
                if let expected, source.hash != expected.files[entry.path] { throw Failure.invalid }
                continue
            }
            try fm.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            var sourceHash: String?
            if entry.path == Self.database && expected == nil {
                try Self.snapshotDatabase(input, to: output)
            } else {
                let source = try Self.digest(input, entry: entry)
                guard source.item == entry else { throw Failure.changed }
                if let expected, source.hash != expected.files[entry.path] { throw Failure.invalid }
                sourceHash = source.hash
                try fm.copyItem(at: input, to: output)
            }
            let copy = try Self.digest(output, entry: entry)
            if let sourceHash, copy.hash != sourceHash { throw Failure.changed }
            digests[entry.path] = copy.hash
            verified.append(copy.item)
            remaining -= entry.size
            copiedSinceCheck += entry.size
        }
        if let entries = speech {
            // Speech was exported into the same directory. No second copy or move.
            guard try Self.speechFiles(in: stage) == entries else { throw Failure.changed }
            for entry in entries {
                try Task.checkCancellation()
                let copy = try Self.digest(stage.appendingPathComponent(entry.path), entry: entry)
                guard copy.item == entry else { throw Failure.changed }
                digests[entry.path] = copy.hash
                verified.append(copy.item)
            }
        }
        let notebook = stage.appendingPathComponent("Nearpane")
        let primary = "Nearpane/sidebar-notebook.json"
        if writingOnly {
            // Verify all selected inputs first. The only bytes ever written
            // to the destination are a freshly projected, replayed snapshot.
            try Task.checkCancellation()
            let snapshot = try RecoveredWriting(directory: original.root).writingSnapshot()
            try Self.checkSpace(required: Int64(snapshot.count), available: capacity(target))
            try fm.createDirectory(at: notebook, withIntermediateDirectories: false)
            let output = stage.appendingPathComponent(primary)
            try snapshot.write(to: output, options: .withoutOverwriting)
            guard let info = try Self.metadata(output) else { throw Failure.changed }
            let entry = Item(group: .notes, path: primary, info: info)
            let copy = try Self.digest(output, entry: entry)
            guard copy.item == entry, copy.hash == Data(SHA256.hash(data: snapshot)).base64EncodedString()
            else { throw Failure.changed }
            digests[primary] = copy.hash
            verified.append(copy.item)
        }
        var health: RecoveredWriting.Health?
        if verified.contains(where: { $0.group == .notes }) {
            health = digests[primary] == nil ? .unreadable : RecoveredWriting.health(in: notebook)
        }
        if writingOnly && health != .ready { throw Failure.empty }
        var media: MediaCheck?
        if digests[Self.database] != nil {
            let sizes = Dictionary(uniqueKeysWithValues: verified.map { ($0.path, $0.size) })
            media = try Self.verifyDatabase(stage.appendingPathComponent(Self.database), sizes: sizes, hashes: digests)
        }
        var omitted: Int?
        if !writingOnly {
            if let expected { omitted = expected.notices.omittedCaptures }
            else { omitted = try original.omittedCaptures(in: before.items, copied: digests) }
        }
        let now = Date()
        let manifest = Manifest(version: withSpeech ? 2 : 1, created: expected?.created ?? now,
                                recovered: expected == nil ? nil : now, writingHealth: health?.rawValue,
                                omittedCaptures: omitted == 0 ? nil : omitted, media: media, files: digests,
                                writingOnly: writingOnly ? true : nil)
        let data = try JSONEncoder().encode(manifest)
        guard data.count <= 64 * 1024 * 1024 else { throw Failure.invalid }
        let index = stage.appendingPathComponent(Self.index)
        try data.write(to: index, options: .withoutOverwriting)
        try Self.checkSpace(required: 0, available: capacity(target))
        // Validate the destination as well. Earlier files may have changed while
        // copying later ones. Recheck descriptor stamps without rehashing all media.
        try staging.verify()
        let staged = PersonalArchive(root: stage.appendingPathComponent("Nearpane"))
        guard try original.list(speech: restoresSpeech, writingOnly: writingOnly) == before.items,
              try (writingOnly || original.journalStamps(liveDatabase: live) == journal),
              try original.matchesIndex(expected),
              try staged.list(speech: withSpeech) == verified,
              try staged.journalStamps(liveDatabase: false).isEmpty,
              let info = try Self.metadata(index), info.st_mode & S_IFMT == S_IFREG,
              info.st_size == data.count, try Data(contentsOf: index) == data else { throw Failure.changed }
        try Task.checkCancellation()
        let date = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let recoveryName = writingOnly ? "Nearpane Writing " : "Nearpane Recovered "
        let backupName = writingOnly ? "Nearpane Writing Backup " : "Nearpane Backup "
        let name = (expected == nil ? backupName : recoveryName) + date + "-" + staging.id.prefix(8)
        let final = target.appendingPathComponent(name, isDirectory: true)
        try staging.verify()
        try fm.moveItem(at: stage, to: final)
        return Transfer(folder: final, notices: Notices(health: health, omittedCaptures: omitted, media: media),
                        writingHashes: Self.writingHashes(in: digests))
    }

    /// Each profile can opt in independently. Only files carrying our exact
    /// UTC date pattern and content digest are ever removed. A user-modified
    /// file, a symlink or an unrelated item is never a retention candidate.
    var history: URL { root.appendingPathComponent("Notebook History", isDirectory: true) }
    private var marker: URL { history.appendingPathComponent(".enabled-v1") }
    var hasHistoryFolder: Bool {
        guard (try? folder(.notes)) != nil, let dir = try? Self.metadata(history) else { return false }
        return dir.st_mode & S_IFMT == S_IFDIR && dir.st_uid == getuid() && dir.st_mode & 0o077 == 0
    }
    var historyEnabled: Bool {
        hasHistoryFolder && (try? historyOptIn()) == true
    }
    private func snapshots() throws -> [URL] {
        guard let dir = try Self.metadata(history), dir.st_mode & S_IFMT == S_IFDIR else { return [] }
        return try fm.contentsOfDirectory(at: history, includingPropertiesForKeys: nil).filter {
            $0.lastPathComponent.range(of: #"^(?:\.partial-)?Nearpane-\d{4}-\d\d-\d\d-[a-f0-9]{64}\.txt$"#,
                                        options: .regularExpression) != nil
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    private static func hashText(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
    private func matchesSnapshot(_ file: URL, inspected: ((URL, Int) -> Void)? = nil) throws -> Bool {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_nlink == 1,
              info.st_size > 0, info.st_size <= 16 * 1024 * 1024,
              let bytes = try handle.read(upToCount: Int(info.st_size) + 1) else { return false }
        inspected?(file, bytes.count)
        guard bytes.count == info.st_size,
              file.lastPathComponent.hasSuffix(Self.hashText(bytes) + ".txt"),
              let current = try Self.metadata(file) else { return false }
        // A sync client may restore mtime after an in-place edit. Use the same
        // change stamp as backup validation before reusing or expiring a copy.
        let name = file.lastPathComponent
        return current.st_nlink == 1
            && Item(group: .notes, path: name, info: current) == Item(group: .notes, path: name, info: info)
    }
    private func deleteSnapshot(_ file: URL, automatic: Bool, inspected: ((URL, Int) -> Void)? = nil) throws {
        guard try matchesSnapshot(file, inspected: inspected) else { return }
        // Hashing can outlive an opt-out. An explicit clear is still allowed while paused.
        guard !automatic || historyEnabled else { return }
        if unlink(file.path) != 0 { throw CocoaError(.fileWriteNoPermission) }
    }

    // A permission change pauses snapshots, but must not hide the opt-out.
    // Only inspect or remove our empty marker. Never enumerate an exposed folder.
    func historyOptIn(removeMarker: Bool = false) throws -> Bool {
        guard try folder(.notes) != nil, let dir = try Self.metadata(history) else { return false }
        let fd = open(history.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(fd) }
        var current = stat(), flag = stat()
        guard fstat(fd, &current) == 0, current.st_uid == getuid(),
              current.st_dev == dir.st_dev, current.st_ino == dir.st_ino else { throw Failure.unsafe }
        let name = marker.lastPathComponent
        if fstatat(fd, name, &flag, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return false }
            throw CocoaError(.fileReadNoPermission)
        }
        guard flag.st_mode & S_IFMT == S_IFREG, flag.st_uid == getuid(),
              flag.st_size == 0, flag.st_nlink == 1 else { throw Failure.unsafe }
        if removeMarker && unlinkat(fd, name, 0) != 0 { throw CocoaError(.fileWriteNoPermission) }
        return true
    }
    func setHistory(_ enabled: Bool) throws {
        guard try folder(.notes) != nil else { throw Failure.unsafe }
        guard enabled else {
            _ = try historyOptIn(removeMarker: true)
            return
        }
        if try Self.metadata(history) == nil {
            try fm.createDirectory(at: history, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        }
        guard hasHistoryFolder else { throw Failure.unsafe }
        if try !historyOptIn() { try Data().write(to: marker, options: .withoutOverwriting) }
    }

    func clearHistory() throws {
        guard hasHistoryFolder else { throw Failure.unsafe }
        for file in try snapshots() { try deleteSnapshot(file, automatic: false) }
    }

    // The optional observation reports only bytes actually read by the
    // existing validator, for isolated I/O regression tests. The scheduler
    // neither records nor publishes these readings.
    func checkpoint(now: Date = Date(), inspected: ((URL, Int) -> Void)? = nil,
                    read: (URL) throws -> String) throws {
        guard historyEnabled else { return }
        let day = String(now.ISO8601Format().prefix(10))
        let oldest = String(now.addingTimeInterval(-6 * 86400).ISO8601Format().prefix(10))
        var today = [URL](), recent = [URL]()
        for file in try snapshots() {
            try Task.checkCancellation()
            if file.lastPathComponent.hasPrefix(".partial-") || file.lastPathComponent < "Nearpane-" + oldest {
                // Expiration always validates the exact file before removing it.
                try deleteSnapshot(file, automatic: true, inspected: inspected)
                guard historyEnabled else { return }
            } else if file.lastPathComponent.hasPrefix("Nearpane-" + day + "-") {
                today.append(file)
            } else {
                recent.append(file)
            }
        }
        // An already verified daily copy needs no older text. Each pass still
        // checks its real bytes (no cached trust), and copied-in expired files
        // were handled above. Older files enter a full validation only when a
        // new copy may need deduplication or pruning.
        let verifiedToday = try today.filter { file in
            try Task.checkCancellation()
            return try matchesSnapshot(file, inspected: inspected)
        }
        // A kill after rename can leave four complete days. Repair the bound
        // before either same-day or equal-content deduplication returns.
        if recent.count + verifiedToday.count > 3 {
            let valid = try recent.filter { try matchesSnapshot($0, inspected: inspected) } + verifiedToday
            for old in valid.dropLast(3) {
                try Task.checkCancellation()
                try deleteSnapshot(old, automatic: true, inspected: inspected)
            }
            recent = Array(valid.suffix(3))
        }
        if !verifiedToday.isEmpty { return }
        guard try Self.metadata(root.appendingPathComponent("sidebar-notebook.json")) != nil else { return }
        for name in ["sidebar-notebook.json", "sidebar-notebook.v1-backup.json",
                     "sidebar-notebook.journal-v1.jsonl", "sidebar-notebook.journal-v2.jsonl"] {
            if let info = try Self.metadata(root.appendingPathComponent(name)),
               info.st_mode & S_IFMT != S_IFREG || info.st_size > 64 * 1024 * 1024 { throw Failure.invalid }
        }
        guard historyEnabled else { return }
        let data = Data(try read(root).utf8)
        guard !data.isEmpty else { return }
        guard data.count <= 16 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        let hash = Self.hashText(data)
        var retained = [URL]()
        for file in recent {
            try Task.checkCancellation()
            if try matchesSnapshot(file, inspected: inspected) { retained.append(file) }
        }
        guard retained.last?.lastPathComponent.hasSuffix(hash + ".txt") != true else { return }
        try Self.checkSpace(required: Int64(data.count), available: Self.available(history))
        let url = history.appendingPathComponent("Nearpane-" + day + "-" + hash + ".txt")
        guard try Self.metadata(url) == nil else { throw CocoaError(.fileWriteFileExists) }
        guard historyEnabled else { return }
        try Task.checkCancellation()
        // Only a strict generated name AND matching bytes prove ownership
        // after an interruption. Legacy unnamed, edited and linked files stay put.
        let temp = history.appendingPathComponent(".partial-" + url.lastPathComponent)
        try data.write(to: temp, options: .withoutOverwriting)
        var published = false
        defer { if !published { try? deleteSnapshot(temp, automatic: false) } }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        guard historyEnabled else { return }
        try Task.checkCancellation()
        try fm.moveItem(at: temp, to: url)
        published = true
        for old in retained.dropLast(2) {
            try Task.checkCancellation()
            try deleteSnapshot(old, automatic: true, inspected: inspected)
        }
    }
}
