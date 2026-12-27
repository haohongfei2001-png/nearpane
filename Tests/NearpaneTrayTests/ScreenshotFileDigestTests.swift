import CryptoKit
import Foundation
import Testing
@testable import NearpaneTray

struct ScreenshotFileDigestTests {
    @Test func multipleChunksMatchTheFullDataDigest() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        for size in [ScreenshotFileDigest.chunkBytes - 1, ScreenshotFileDigest.chunkBytes,
                     ScreenshotFileDigest.chunkBytes * 3 + 17] {
            var data = Data(repeating: 0x29, count: size)
            data[size - 1] = 0x84
            try data.write(to: url)
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            #expect(try ScreenshotFileDigest.sha256(handle, byteCount: Int64(size)) == expected)
        }
    }

    @Test func truncatedContentIsNotAValidPrefixDigest() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 0x68, count: ScreenshotFileDigest.chunkBytes + 1).write(to: url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        #expect(throws: CocoaError.self) {
            try ScreenshotFileDigest.sha256(handle, byteCount: Int64(ScreenshotFileDigest.chunkBytes + 2))
        }
    }
}
