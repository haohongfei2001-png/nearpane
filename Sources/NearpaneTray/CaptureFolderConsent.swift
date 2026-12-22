import Foundation
import Darwin

enum CaptureFolderFailure: LocalizedError {
    case missing, accessDenied, changedIdentity, wrongSystemLocation, unreadableSystemLocation

    var errorDescription: String? {
        switch self {
        case .missing:
            "截图保存文件夹不存在。请按 ⌘⇧5，在「选项」中选择一个可用的保存位置，然后在 Nearpane 重新选择同一目录。已有截图保留。"
        case .accessDenied:
            "无法读取截图文件夹。请在系统设置「隐私与安全性 → 文件与文件夹」中检查 Nearpane 的访问权限，然后重新选择目录。已有截图保留。"
        case .changedIdentity:
            "原截图目录已移动或更换。请按 ⌘⇧5 核对「选项」中的保存位置，再重新选择该目录。已有截图保留。"
        case .wrongSystemLocation:
            "所选目录与 macOS 当前截图保存位置不同。请按 ⌘⇧5，在「选项」中查看保存位置，然后在 Nearpane 选择同一目录。"
        case .unreadableSystemLocation:
            "暂时无法读取 macOS 的截图保存位置。请按 ⌘⇧5，在「选项」中确认保存到文件夹，再重新选择该目录。"
        }
    }

    static func directoryIdentity(_ url: URL) throws -> stat {
        guard url.isFileURL, url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else {
            throw CaptureFolderFailure.changedIdentity
        }
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw errno == ENOENT || errno == ENOTDIR ? CaptureFolderFailure.missing : .accessDenied
        }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw CaptureFolderFailure.missing }
        return info
    }

    static func unavailableNotice(for url: URL) -> String {
        do { _ = try directoryIdentity(url); return accessDenied.localizedDescription }
        catch { return (error as? CaptureFolderFailure)?.localizedDescription ?? accessDenied.localizedDescription }
    }
}

/// Local consent for ONE user-selected folder, not a general Desktop grant. No bookmarks
/// from another installation. Resolve without UI or mounting; fail closed on replacement.
struct CaptureFolderConsent: Codable, Equatable {
    let bookmark: Data
    let path: String
    let device: Int32
    let inode: UInt64
    let birthSeconds: Int
    let birthNanos: Int

    static func location(in library: URL) -> URL { library.appendingPathComponent("nearpane-capture-source.json") }

    init(selected: URL) throws {
        let info = try CaptureFolderFailure.directoryIdentity(selected)
        path = selected.standardizedFileURL.path
        device = info.st_dev; inode = info.st_ino
        birthSeconds = info.st_birthtimespec.tv_sec; birthNanos = info.st_birthtimespec.tv_nsec
        // The Developer ID app is not App Sandbox entitled. A regular native bookmark is an
        // identity hint, never a way to obtain a new permission or substitute another path.
        bookmark = try selected.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func resolves(_ selected: URL) -> Bool {
        var info = stat()
        return selected.isFileURL && selected.standardizedFileURL.path == path && selected.resolvingSymlinksInPath().path == path
            && lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_dev == device && info.st_ino == inode
            && info.st_birthtimespec.tv_sec == birthSeconds && info.st_birthtimespec.tv_nsec == birthNanos
    }

    func directory() throws -> URL {
        _ = try CaptureFolderFailure.directoryIdentity(URL(fileURLWithPath: path, isDirectory: true))
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, resolves(url) else { throw CaptureFolderFailure.changedIdentity }
        return url
    }

    func save(in library: URL) throws {
        _ = try directory()
        try JSONEncoder().encode(self).write(to: Self.location(in: library), options: .atomic)
    }

    static func read(in library: URL) throws -> Self? {
        let url = location(in: library)
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        return try decode(FileHandle(fileDescriptor: fd, closeOnDealloc: true))
    }

    private static func decode(_ file: FileHandle) throws -> Self? {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_nlink == 1 else { throw CocoaError(.fileReadCorruptFile) }
        if info.st_size == 0 { return nil } // Revoked in place.
        guard info.st_size > 0, info.st_size < 131072,
              let data = try file.read(upToCount: Int(info.st_size)), data.count == info.st_size
        else { throw CocoaError(.fileReadCorruptFile) }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    static func forget(in library: URL) throws {
        let path = location(in: library).path
        if unlink(path) == 0 || errno == ENOENT { return }
        // The directory can deny removal while our private bookmark is writable.
        // Validate and revoke that exact grant on one descriptor. Never follow a
        // link, truncate an unknown file, or need to resolve the selected folder.
        guard errno == EACCES || errno == EPERM else { throw CocoaError(.fileWriteNoPermission) }
        let fd = open(path, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        if try decode(file) != nil { try file.truncate(atOffset: 0) }
        try file.synchronize()
    }
}
