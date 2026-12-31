import Darwin
import Foundation

/// An on-demand count of allocated file blocks. These numbers are not a
/// promise of reclaimable space (APFS clones can share blocks). Never open
/// payloads, enumerate the user's home or cross a link into another profile.
struct ProfileFootprint: Sendable {
    enum Group: String, CaseIterable, Sendable {
        case notebook = "笔记、待办与恢复文件"
        case history = "本机文字历史"
        case images = "截图原图"
        case tray = "截图索引与辅助文件"
        case legacy = "旧版文件"
        case audio = "语音原音"
        case speech = "语音资料库与草稿"
        case music = "歌词与缓存"
        case modules = "内置模块资源"
        case staging = "安装与保存临时文件"
        case other = "设置与其他本机资料"

        static func category(_ path: [String]) -> Self {
            if path[0] == "Riftlet" {
                if path[1] == "media" { return .images }
                if path[1] == "files" { return .legacy }
                return .tray
            }
            switch path[1] {
            case "Voice": return path.count > 2 && path[2] == "Audio" ? .audio : .speech
            case "Lyrics": return .music
            case "Notebook History": return .history
            case "Modules": return path.count > 2 && path[2].hasPrefix(".install-") ? .staging : .modules
            default:
                if path[1].hasPrefix("sidebar-notebook.") { return .notebook }
                if path[1].hasPrefix(".notebook-") { return .staging }
                return .other
            }
        }
    }

    struct Usage: Sendable {
        var bytes: Int64 = 0
        var count = 0
    }
    private(set) var groups: [Group: Usage] = [:]
    private(set) var incomplete = false
    var total: Int64 { groups.values.reduce(0) { $0 + $1.bytes } }

    static func read(root: URL) throws -> Self {
        try Task.checkCancellation()
        let base = root.deletingLastPathComponent()
        let flags = O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC | O_RDONLY
        let parent = open(base.path, flags)
        guard parent >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { Darwin.close(parent) }
        var volume = stat()
        guard fstat(parent, &volume) == 0 else { throw CocoaError(.fileReadNoPermission) }
        var result = Self()
        var linked: Set<UInt64> = []
        func visit(_ folder: Int32, _ name: String, _ prefix: [String]) throws {
            try Task.checkCancellation()
            guard prefix.count < 48 else { result.incomplete = true; return }
            let fd = openat(folder, name, flags)
            guard fd >= 0 else {
                if !prefix.isEmpty || errno != ENOENT { result.incomplete = true }
                return
            }
            var directory = stat()
            guard fstat(fd, &directory) == 0, directory.st_dev == volume.st_dev,
                  let stream = fdopendir(fd) else {
                Darwin.close(fd)
                result.incomplete = true
                return
            }
            defer { closedir(stream) }
            let path = prefix + [name]
            while true {
                try Task.checkCancellation()
                errno = 0
                guard let entry = readdir(stream) else {
                    if errno != 0 { result.incomplete = true }
                    break
                }
                let length = Int(entry.pointee.d_namlen)
                let child = withUnsafeBytes(of: &entry.pointee.d_name) {
                    String(bytes: $0.prefix(length), encoding: .utf8)
                }
                guard let child else { result.incomplete = true; continue }
                if child == "." || child == ".." { continue }
                var info = stat()
                guard fstatat(fd, child, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_dev == volume.st_dev else {
                    result.incomplete = true
                    continue
                }
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    try visit(fd, child, path)
                case S_IFREG:
                    if info.st_nlink > 1 && !linked.insert(info.st_ino).inserted { continue }
                    let group = Group.category(path + [child])
                    result.groups[group, default: Usage()].bytes += info.st_blocks * 512
                    result.groups[group, default: Usage()].count += 1
                default: result.incomplete = true
                }
            }
        }
        for domain in ["Nearpane", "Riftlet"] { try visit(parent, domain, []) }
        return result
    }
}
