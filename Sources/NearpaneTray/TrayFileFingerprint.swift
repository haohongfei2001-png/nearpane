import Darwin
import Foundation

/// A source snapshot, never a bookmark or permission grant. ctime also catches
/// a writer restoring the old mtime or replacing a file with equal-sized bytes.
struct TrayFileFingerprint: Equatable, Sendable {
    struct Identity: Hashable, Sendable, Codable {
        let device: dev_t
        let inode: ino_t
        let birthSeconds: Int
        let birthNanoseconds: Int
    }
    let identity: Identity
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    static func read(_ url: URL) throws -> Self {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return .init(identity: .init(device: info.st_dev, inode: info.st_ino,
            birthSeconds: info.st_birthtimespec.tv_sec, birthNanoseconds: info.st_birthtimespec.tv_nsec),
            size: info.st_size, modifiedSeconds: info.st_mtimespec.tv_sec,
            modifiedNanoseconds: info.st_mtimespec.tv_nsec, changedSeconds: info.st_ctimespec.tv_sec,
            changedNanoseconds: info.st_ctimespec.tv_nsec)
    }
}

struct TrayFileSourceChanged: Error {}
