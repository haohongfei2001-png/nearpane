import CryptoKit
import Foundation

/// Streaming verification for operations needing only an original's identity,
/// not its pixels. The caller still owns descriptor identity and length checks.
enum ScreenshotFileDigest {
    static let chunkBytes = 1024 * 1024

    static func sha256(_ handle: FileHandle, byteCount: Int64) throws -> String {
        guard byteCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
        var hasher = SHA256()
        var remaining = byteCount
        while remaining > 0 {
            try Task.checkCancellation()
            let count = try autoreleasepool {
                guard let chunk = try handle.read(upToCount: Int(min(remaining, Int64(chunkBytes)))),
                      !chunk.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                hasher.update(data: chunk)
                return chunk.count
            }
            remaining -= Int64(count)
        }
        try Task.checkCancellation()
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
