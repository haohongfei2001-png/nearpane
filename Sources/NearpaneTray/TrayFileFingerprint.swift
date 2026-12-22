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
}
