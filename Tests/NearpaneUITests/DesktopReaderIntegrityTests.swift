import CryptoKit
import Darwin
import Foundation
import os
import Testing
@testable import NearpaneUI

struct DesktopReaderIntegrityTests {
    private func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    @Test func unchangedHelperHashesOnceAndReplacementIsVerifiedAgain() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let helper = root.appendingPathComponent("reader"), bytes = Data(repeating: 7, count: 1024 * 1024)
        try bytes.write(to: helper)
        let hashes = OSAllocatedUnfairLock(initialState: 0)
        let integrity = DesktopReaderIntegrity(executable: helper, expectedSHA256: digest(bytes)) { data in
            hashes.withLock { $0 += 1 }
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<100 { group.addTask { try await integrity.verify() } }
            try await group.waitForAll()
        }
        #expect(hashes.withLock { $0 } == 1)
        // Same bytes, same path and preserved mtime; a new inode still requires
        // a digest instead of inheriting the old file's verification.
        let modified = try FileManager.default.attributesOfItem(atPath: helper.path)[.modificationDate]
        let replacement = root.appendingPathComponent("replacement")
        try bytes.write(to: replacement)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: replacement.path) }
        try FileManager.default.removeItem(at: helper)
        try FileManager.default.moveItem(at: replacement, to: helper)
        try await integrity.verify()
        #expect(hashes.withLock { $0 } == 2)
        try await integrity.verify()
        #expect(hashes.withLock { $0 } == 2)
        try Data(repeating: 8, count: bytes.count).write(to: helper)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: helper.path) }
        await #expect(throws: (any Error).self) { try await integrity.verify() }
        #expect(hashes.withLock { $0 } == 3)
    }

    @Test func symlinkReplacementAndParentRedirectNeverReuseVerification() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Helpers"), helper = folder.appendingPathComponent("reader")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bytes = Data("verified executable".utf8)
        try bytes.write(to: helper)
        let integrity = DesktopReaderIntegrity(executable: helper, expectedSHA256: digest(bytes))
        try await integrity.verify()
        let original = root.appendingPathComponent("original")
        try FileManager.default.moveItem(at: helper, to: original)
        try FileManager.default.createSymbolicLink(at: helper, withDestinationURL: original)
        await #expect(throws: (any Error).self) { try await integrity.verify() }
        try FileManager.default.removeItem(at: helper)
        try FileManager.default.moveItem(at: original, to: helper)
        try await integrity.verify()
        let moved = root.appendingPathComponent("MovedHelpers")
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: moved)
        await #expect(throws: (any Error).self) { try await integrity.verify() }
    }

    @Test func replacementWhileHashingCannotBecomeTheCachedExecutable() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let helper = root.appendingPathComponent("reader"), bytes = Data("signed original".utf8)
        try bytes.write(to: helper)
        let integrity = DesktopReaderIntegrity(executable: helper, expectedSHA256: digest(bytes)) { data in
            try? Data("changed while read".utf8).write(to: helper, options: .atomic)
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        await #expect(throws: (any Error).self) { try await integrity.verify() }
        await #expect(throws: (any Error).self) { try await integrity.verify() }
    }
}
