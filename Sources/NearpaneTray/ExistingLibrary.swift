import Foundation
import CSQLite
import Darwin
import RiftletCore

enum LibraryError: LocalizedError {
    case absent, busy, incompatible, missingIndex
    var errorDescription: String? {
        switch self {
        case .absent: return "截图资料库暂时不可用。"
        case .busy: return "截图资料库正在使用，请稍后重试。"
        case .incompatible: return "此资料库格式不兼容；没有执行迁移。"
        case .missingIndex: return "截图索引缺失，原有资料已保留；没有创建新资料库。"
        }
    }
}

public enum RiftletLibraryFormat {
    public static let supported = [4, 5, 6, 7]
}

/// Opening QueueStore directly can CREATE or migrate. Require the existing app lock and exact
/// production format first. The pinned upstream lock is also held by the standalone app.
struct ExistingLibrary {
    let lock: ApplicationInstanceOwnership
    let store: QueueStore
    static func open(_ root: URL, createIfMissing: Bool = false) throws -> Self {
        if createIfMissing {
            guard root.standardizedFileURL.path == root.resolvingSymlinksInPath().path else { throw LibraryError.incompatible }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let db = root.appendingPathComponent("queue.sqlite")
            var status = stat()
            if lstat(db.path, &status) != 0 {
                guard errno == ENOENT else { throw LibraryError.incompatible }
                let lock: ApplicationInstanceOwnership
                do { lock = try ApplicationInstanceOwnership(root: root) }
                catch { throw LibraryError.busy }
                do {
                    // Another process may have initialized the DB before our
                    // ownership acquisition. Validate it before opening.
                    if lstat(db.path, &status) == 0 {
                        guard status.st_mode & S_IFMT == S_IFREG else { throw LibraryError.incompatible }
                        _ = try inspect(root)
                    } else {
                        guard errno == ENOENT else { throw LibraryError.incompatible }
                        guard !hasUnindexedMaterial(at: root) else { throw LibraryError.missingIndex }
                    }
                    return try .init(lock: lock, store: QueueStore(databaseURL: db, mode: .production))
                } catch {
                    lock.close()
                    throw error
                }
            }
        }
        guard root.standardizedFileURL.path == root.resolvingSymlinksInPath().path,
              (try? root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { throw LibraryError.absent }
        for name in ["queue.sqlite", "instance.lock"] {
            let url = root.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { throw LibraryError.absent }
        }
        guard let lock = try? ApplicationInstanceOwnership(root: root) else { throw LibraryError.busy }
        do {
            _ = try inspect(root)
            return try .init(lock: lock, store: QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .production))
        } catch {
            lock.close()
            throw error
        }
    }

    /// Showing a disabled module card must not open a writer, migrate an
    /// existing library, or create an empty library for a first-time user.
    enum SavedImages { case empty, present, unavailable }

    static func savedImages(at root: URL) -> SavedImages {
        guard root.standardizedFileURL.path == root.resolvingSymlinksInPath().path else { return .unavailable }
        var info = stat()
        guard lstat(root.appendingPathComponent("queue.sqlite").path, &info) == 0 else {
            let missing = errno == ENOENT
            return missing && !hasUnindexedMaterial(at: root) ? .empty : .unavailable
        }
        guard info.st_mode & S_IFMT == S_IFREG else { return .unavailable }
        do { return try inspect(root) ? .present : .empty }
        catch { return .unavailable }
    }

    /// A missing DB is not proof of an empty library. If a previous
    /// capture, original or SQLite recovery sidecar survives, keep the
    /// library visible as unavailable and refuse to initialize a new DB.
    /// A fresh profile may contain empty folders and an instance lock.
    private static func hasUnindexedMaterial(at root: URL) -> Bool {
        var info = stat()
        for name in ["queue.sqlite-wal", "queue.sqlite-shm", "queue.sqlite-journal"] {
            let url = root.appendingPathComponent(name)
            if lstat(url.path, &info) == 0 { return true }
            if errno != ENOENT { return true }
        }
        for name in ["media", "captures"] {
            let url = root.appendingPathComponent(name)
            guard lstat(url.path, &info) == 0 else {
                if errno != ENOENT { return true }
                continue
            }
            guard info.st_mode & S_IFMT == S_IFDIR,
                  let entries = try? FileManager.default.contentsOfDirectory(atPath: url.path) else {
                return true
            }
            if !entries.isEmpty { return true }
        }
        return false
    }

    static func containsSavedImages(at root: URL) -> Bool { savedImages(at: root) == .present }

    private static func inspect(_ root: URL) throws -> Bool {
        // Foundation preserves macOS's /var and /tmp system aliases even after
        // resolvingSymlinksInPath. SQLite NOFOLLOW rejects those ancestors. Resolve
        // only the already-checked directory with POSIX realpath; keep the database
        // leaf unresolved so NOFOLLOW still rejects a replaced/symbolic queue file.
        guard let directory = realpath(root.path, nil) else { throw LibraryError.absent }
        defer { free(directory) }
        let checkedPath = String(cString: directory) + "/queue.sqlite"
        for suffix in ["", "-wal", "-shm", "-journal"] {
            var file = stat()
            if lstat(checkedPath + suffix, &file) != 0 {
                guard !suffix.isEmpty, errno == ENOENT else { throw LibraryError.incompatible }
            } else if file.st_mode & S_IFMT != S_IFREG || file.st_nlink != 1 {
                throw LibraryError.incompatible
            }
        }
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(checkedPath, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOFOLLOW, nil)
        defer { sqlite3_close(handle) }
        func scalar(_ query: String) -> String? {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(handle, query, -1, &statement, nil) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else { return nil }
            return String(cString: value)
        }
        guard rc == SQLITE_OK, let raw = scalar("PRAGMA user_version"), let version = Int(raw),
              RiftletLibraryFormat.supported.contains(version),
              scalar("SELECT value FROM metadata WHERE key='mode'") == StoreMode.production.rawValue else {
            throw LibraryError.incompatible
        }
        // A readable user_version and metadata row can survive a missing
        // assets table. Refuse the writer before it can initialize or migrate.
        guard let result = scalar("SELECT EXISTS(SELECT 1 FROM assets)") else { throw LibraryError.incompatible }
        return result == "1"
    }
}
