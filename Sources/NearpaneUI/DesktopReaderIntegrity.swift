import CryptoKit
import Darwin
import Foundation

/// The bundled helper is immutable during ordinary observation. Cache its
/// successful digest only while the opened file has the same physical identity
/// and timestamps. Replacements and in-place writes are verified again before
/// the existing helper process path is used; permissions and cadence are unchanged.
actor DesktopReaderIntegrity {
    private struct Fingerprint: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let mode: mode_t
        let modifiedSeconds: time_t
        let modifiedNanoseconds: Int
        let changedSeconds: time_t
        let changedNanoseconds: Int

        init(_ info: stat) throws {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0 else { throw ReaderFailure.unavailable }
            device = info.st_dev; inode = info.st_ino; size = info.st_size; mode = info.st_mode
            modifiedSeconds = info.st_mtimespec.tv_sec; modifiedNanoseconds = info.st_mtimespec.tv_nsec
            changedSeconds = info.st_ctimespec.tv_sec; changedNanoseconds = info.st_ctimespec.tv_nsec
        }
    }
    private let executable: URL
    private let expectedSHA256: String
    private let digest: @Sendable (Data) -> String
    private var verified: Fingerprint?

    init(executable: URL, expectedSHA256: String,
         digest: @escaping @Sendable (Data) -> String = {
             SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined()
         }) {
        self.executable = executable; self.expectedSHA256 = expectedSHA256; self.digest = digest
    }

    func verify() throws {
        do {
            // readerURL canonicalizes system aliases once. A new symlink in the
            // sealed bundle is not another identity for a previously trusted file.
            guard executable.isFileURL, executable.path == executable.resolvingSymlinksInPath().path else {
                throw ReaderFailure.unavailable
            }
            let fd = open(executable.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw ReaderFailure.unavailable }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            guard fstat(fd, &info) == 0 else { throw ReaderFailure.unavailable }
            let before = try Fingerprint(info)
            if verified == before { return }
            verified = nil
            guard let bytes = try handle.readToEnd(), bytes.count == before.size,
                  digest(bytes) == expectedSHA256 else { throw ReaderFailure.unavailable }
            var after = stat(), visible = stat()
            guard fstat(fd, &after) == 0, lstat(executable.path, &visible) == 0,
                  try Fingerprint(after) == before, try Fingerprint(visible) == before,
                  executable.path == executable.resolvingSymlinksInPath().path else {
                throw ReaderFailure.unavailable
            }
            verified = before
        } catch {
            verified = nil
            throw error
        }
    }
}
