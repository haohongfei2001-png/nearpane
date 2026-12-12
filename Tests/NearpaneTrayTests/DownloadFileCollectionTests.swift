import AppKit
import Foundation
import os
import Testing
@testable import NearpaneTray

private func testDownloadCollection(_ directory: URL, store: TrayFileStore) -> DownloadFileCollection {
    DownloadFileCollection(directory: directory, savedFiles: store.root, quietInterval: 0.04, retryInterval: 0.05,
        importFiles: { files in
            var results: [TrayFileFingerprint.Identity: DownloadImportResult] = [:]
            for file in files {
                do {
                    _ = try await store.saveDownload(file.url, matching: file.fingerprint)
                    results[file.fingerprint.identity] = .saved
                } catch is TrayFileSourceChanged { results[file.fingerprint.identity] = .changed }
                catch { results[file.fingerprint.identity] = .failed("retry") }
            }
            return results
        }, stateChanged: { _ in })
}

@MainActor struct DownloadFileCollectionTests {
    private enum Timeout: Error { case waitingForFile }
    private func waitUntil(_ condition: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        throw Timeout.waitingForFile
    }

    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func pausedWriterCannotPublishAPartialCopyAndLaterEditsDoNotFollowIt() async throws {
        let root = try directory(), downloads = root.appendingPathComponent("Downloads")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: false)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let collection = testDownloadCollection(downloads, store: store)
        await collection.start()
        let file = downloads.appendingPathComponent("final.txt")
        try Data("AAA".utf8).write(to: file)
        let writer = try FileHandle(forWritingTo: file)
        try writer.seekToEnd()
        let version = DownloadFile(url: file, fingerprint: try TrayFileFingerprint.read(file))
        #expect(DownloadFileCollection.hasOpenWriter(version))
        await collection.resume()
        try await Task.sleep(for: .milliseconds(420))
        #expect(try await store.recent().isEmpty)
        try writer.write(contentsOf: Data("BBB".utf8))
        try writer.close()
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        #expect(!DownloadFileCollection.hasOpenWriter(version))
        try await waitUntil { try await store.recent().count == 1 }
        let saved = try #require(try await store.recent().first)
        #expect(try Data(contentsOf: saved.url) == Data("AAABBB".utf8))
        try Data("new edit".utf8).write(to: file)
        await collection.resume()
        try await Task.sleep(for: .milliseconds(250))
        #expect(try await store.recent().count == 1)
        #expect(try Data(contentsOf: saved.url) == Data("AAABBB".utf8))
        await collection.stop()
    }

    @Test func vanishedReadyPathReconcilesSameFolderRenameWithoutReplayingHistory() async throws {
        let root = try directory(), downloads = root.appendingPathComponent("Downloads")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: downloads, withIntermediateDirectories: false)
        try Data("old".utf8).write(to: downloads.appendingPathComponent("history.txt"))
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let original = downloads.appendingPathComponent("rename.txt")
        let final = downloads.appendingPathComponent("finished.txt")
        let movedAway = downloads.appendingPathComponent("gone.txt")
        let outside = root.appendingPathComponent("outside.txt")
        let vanished = OSAllocatedUnfairLock(initialState: Set<String>())
        let collection = DownloadFileCollection(directory: downloads, savedFiles: store.root, quietInterval: 0.04,
            importFiles: { files in
                var results: [TrayFileFingerprint.Identity: DownloadImportResult] = [:]
                for file in files {
                    let id = file.fingerprint.identity
                    do {
                        // FileManager may return a URL relative to its directory.
                        // Match the actual leaf in the one watched test folder.
                        if file.url.lastPathComponent == original.lastPathComponent {
                            try FileManager.default.moveItem(at: file.url, to: final)
                        }
                        if file.url.lastPathComponent == movedAway.lastPathComponent {
                            try FileManager.default.moveItem(at: file.url, to: outside)
                        }
                        _ = try await store.saveDownload(file.url, matching: file.fingerprint)
                        results[id] = .saved
                    } catch {
                        if DownloadFileCollection.isMissing(error) {
                            vanished.withLock { names in _ = names.insert(file.url.lastPathComponent) }
                            results[id] = .gone
                        } else {
                            Issue.record("Unexpected import failure at \(file.url.lastPathComponent): \(error)")
                            results[id] = .stopped
                        }
                    }
                }
                return results
            }, stateChanged: { _ in })
        await collection.start()
        try Data("complete".utf8).write(to: original)
        try Data("this one leaves".utf8).write(to: movedAway)
        try await waitUntil {
            guard vanished.withLock({ $0.count }) == 2 else { return false }
            return try await store.recent().count == 1
        }
        #expect(vanished.withLock { $0 } == ["rename.txt", "gone.txt"])
        #expect(try Data(contentsOf: outside) == Data("this one leaves".utf8))
        #expect(try Data(contentsOf: final) == Data("complete".utf8))
        await collection.resume()
        let files = try await store.recent()
        #expect(files.map { $0.url.lastPathComponent } == ["finished.txt"])
        let saved = try #require(files.first)
        #expect(try Data(contentsOf: saved.url) == Data("complete".utf8))
        await collection.stop()
    }

    @Test func sourceChangingDuringCopyNeverCommitsAnIncompleteSavedFile() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("changing.txt"), destination = root.appendingPathComponent("files")
        try Data("initial".utf8).write(to: source)
        let expected = try TrayFileFingerprint.read(source)
        let store = TrayFileStore(root: destination) { source, saved in
            try FileManager.default.copyItem(at: source, to: saved)
            try Data("completed download".utf8).write(to: source, options: .atomic)
        }
        await #expect(throws: TrayFileSourceChanged.self) { try await store.saveDownload(source, matching: expected) }
        #expect(try await store.recent().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        let current = try TrayFileFingerprint.read(source)
        let recovered = try await TrayFileStore(root: destination).saveDownload(source, matching: current)
        #expect(try Data(contentsOf: recovered.url) == Data("completed download".utf8))
        #expect(try Data(contentsOf: source) == Data("completed download".utf8))
    }

    @Test func writerReopenedAfterAdmissionDefersOnlyTheAutomaticSnapshot() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("pending.txt"), destination = root.appendingPathComponent("files")
        try Data("AAA".utf8).write(to: source)
        let original = try TrayFileFingerprint.read(source)
        let writer = try FileHandle(forWritingTo: source)
        defer { try? writer.close() }
        try writer.seekToEnd()
        let store = TrayFileStore(root: destination)
        await #expect(throws: TrayFileSourceChanged.self) { try await store.saveDownload(source, matching: original) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        let manual = try await store.save(source)
        try writer.write(contentsOf: Data("BBB".utf8))
        try writer.close()
        let completed = try await store.saveDownload(source, matching: TrayFileFingerprint.read(source))
        #expect(try Data(contentsOf: manual.url) == Data("AAA".utf8))
        #expect(try Data(contentsOf: completed.url) == Data("AAABBB".utf8))
    }

    @Test func staleSnapshotRejectsSameSizedReplacementBeforeCopying() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("result.txt")
        try Data("old".utf8).write(to: source)
        let expected = try TrayFileFingerprint.read(source)
        let mtime = try FileManager.default.attributesOfItem(atPath: source.path)[.modificationDate]
        try Data("new".utf8).write(to: source, options: .atomic)
        if let mtime { try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: source.path) }
        let copies = OSAllocatedUnfairLock(initialState: 0)
        let store = TrayFileStore(root: root.appendingPathComponent("files")) { source, target in
            copies.withLock { $0 += 1 }
            try FileManager.default.copyItem(at: source, to: target)
        }
        await #expect(throws: TrayFileSourceChanged.self) { try await store.saveDownload(source, matching: expected) }
        #expect(copies.withLock { $0 } == 0)
        #expect(try await store.recent().isEmpty)
    }

    @Test func nativeDirectoryEventsCollectNewCompletedFilesWithoutHistoryOrSubfolders() async throws {
        let root = try directory(), downloads = root.appendingPathComponent("Downloads")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: false)
        let old = downloads.appendingPathComponent("existing.txt")
        let temporary = downloads.appendingPathComponent("browser.crdownload")
        try Data("history".utf8).write(to: old)
        try Data("download".utf8).write(to: temporary)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let collection = testDownloadCollection(downloads, store: store)
        await collection.start()
        #expect(try await store.recent().isEmpty)
        try Data("hidden".utf8).write(to: downloads.appendingPathComponent(".browser-temp"))
        let nested = downloads.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        try Data("nested".utf8).write(to: nested.appendingPathComponent("not-a-direct-download.txt"))
        try FileManager.default.createSymbolicLink(at: downloads.appendingPathComponent("link.txt"), withDestinationURL: old)
        let newFile = downloads.appendingPathComponent("刚完成.txt")
        try Data("fresh".utf8).write(to: newFile)
        try await waitUntil { try await store.recent().count == 1 }
        let completed = downloads.appendingPathComponent("browser.txt")
        try FileManager.default.moveItem(at: temporary, to: completed)
        try await waitUntil { try await store.recent().count == 2 }
        await collection.resume()
        await collection.resume()
        let files = try await store.recent()
        #expect(Set(files.map { $0.url.lastPathComponent }) == ["刚完成.txt", "browser.txt"])
        #expect(try Data(contentsOf: old) == Data("history".utf8))
        await collection.stop()
        try Data("after stop".utf8).write(to: downloads.appendingPathComponent("stopped.txt"))
        await collection.resume()
        #expect(try await store.recent().count == 2)
    }

    @Test func changingDownloadIsRetriedAutomaticallyAndOnlyCompleteBytesArePublished() async throws {
        let root = try directory(), downloads = root.appendingPathComponent("Downloads")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: false)
        let copies = OSAllocatedUnfairLock(initialState: 0)
        let store = TrayFileStore(root: root.appendingPathComponent("saved")) { source, target in
            try FileManager.default.copyItem(at: source, to: target)
            let first = copies.withLock { count in count += 1; return count == 1 }
            if first {
                let writer = try FileHandle(forWritingTo: source)
                try writer.seekToEnd(); try writer.write(contentsOf: Data(" finished".utf8)); try writer.close()
            }
        }
        let collection = testDownloadCollection(downloads, store: store)
        await collection.start()
        let source = downloads.appendingPathComponent("final.txt")
        try Data("download".utf8).write(to: source)
        try await waitUntil { try await store.recent().count == 1 }
        let saved = try #require(try await store.recent().first)
        #expect(try Data(contentsOf: saved.url) == Data("download finished".utf8))
        #expect(copies.withLock { $0 } == 2)
        await collection.resume()
        #expect(try await store.recent().count == 1)
        await collection.stop()
    }

    @Test func replacementDownloadDirectoryStartsANewBaselineThenResumesIntake() async throws {
        let root = try directory(), downloads = root.appendingPathComponent("Downloads")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: false)
        let store = TrayFileStore(root: root.appendingPathComponent("saved"))
        let collection = testDownloadCollection(downloads, store: store)
        await collection.start()
        let replacement = root.appendingPathComponent("Replacement")
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: false)
        try Data("replacement history".utf8).write(to: replacement.appendingPathComponent("history.txt"))
        try FileManager.default.moveItem(at: downloads, to: root.appendingPathComponent("MovedDownloads"))
        try FileManager.default.moveItem(at: replacement, to: downloads)
        // Covers returning from sleep before the old descriptor's rename event
        // has been dispatched: physical folder identity must be checked first.
        await collection.resume()
        #expect(try await store.recent().isEmpty)
        try Data("new after replacement".utf8).write(to: downloads.appendingPathComponent("new.txt"))
        try await waitUntil { try await store.recent().count == 1 }
        #expect(try await store.recent().first?.url.lastPathComponent == "new.txt")
        await collection.stop()
    }

    @Test func optInPersistsAndDisabledModuleDoesNotCollectOrReplayOldFiles() async throws {
        let root = try directory(), downloads = root.appendingPathComponent("Downloads")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: false)
        let settingsRoot = root.appendingPathComponent("library")
        try FileManager.default.createDirectory(at: settingsRoot, withIntermediateDirectories: false)
        try TrayDisplayPreferences(screenshotSeconds: 30, fileSeconds: 600).save(in: settingsRoot)
        let store = TrayFileStore(root: settingsRoot.appendingPathComponent("files"))
        let module = FileTrayModule(store: store, downloadsDirectory: downloads, downloadQuietInterval: 0.04)
        #expect(!module.collectDownloads)
        module.setCollectDownloads(true)
        #expect(!module.downloadsAreObserved && module.collectDownloads)
        let settings = try TrayDisplayPreferences.load(in: settingsRoot)
        #expect(settings.collectDownloads && settings.screenshotSeconds == 30 && settings.fileSeconds == 600)
        try Data("existing".utf8).write(to: downloads.appendingPathComponent("existing.txt"))
        try module.start()
        try await waitUntil { module.downloadsAreObserved }
        try Data("automatic".utf8).write(to: downloads.appendingPathComponent("automatic.txt"))
        try await waitUntil { module.archivedFiles.count == 1 && !module.isBusy }
        #expect(module.importedFilesRevision == 1 && module.lastImportedFileIDs.count == 1)
        module.stop(); await module.finishStopping()
        #expect(!module.downloadsAreObserved)
        try Data("while disabled".utf8).write(to: downloads.appendingPathComponent("disabled.txt"))
        try module.start()
        try await waitUntil { module.downloadsAreObserved }
        #expect(module.archivedFiles.count == 1 && module.importedFilesRevision == 1)
        module.setCollectDownloads(false)
        await module.finishStopping()
        #expect(!module.downloadsAreObserved && !module.collectDownloads)
        #expect(try TrayDisplayPreferences.load(in: settingsRoot).collectDownloads == false)
        let reopened = FileTrayModule(store: store, downloadsDirectory: downloads)
        #expect(!reopened.collectDownloads && reopened.fileDisplaySeconds == 600)
        module.stop(); await module.finishStopping()
    }

    @Test func unavailableDownloadSourceNeverBlocksManualImports() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let module = FileTrayModule(store: store, downloadsDirectory: root.appendingPathComponent("MissingDownloads"))
        module.setCollectDownloads(true)
        try module.start()
        try await waitUntil { module.downloadsIssue != nil }
        let manual = root.appendingPathComponent("manual.txt")
        try Data("manually selected".utf8).write(to: manual)
        await module.importFiles([manual])
        #expect(module.archivedFiles.count == 1 && module.importedFilesRevision == 1)
        #expect(!module.downloadsAreObserved && module.downloadsIssue != nil)
        module.stop(); await module.finishStopping()
    }
}
