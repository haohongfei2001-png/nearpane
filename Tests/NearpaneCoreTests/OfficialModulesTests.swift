import CryptoKit
import Darwin
import Foundation
import os
import Testing
@testable import NearpaneCore

#if DEBUG
/// Runs against the assembled engineering App, using the real archive reader,
/// codesign and a fresh isolated profile. No network or signature test doubles.
@MainActor
struct DevelopmentModuleTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_LYRICS_139"] != nil &&
                       ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"] != nil))
    func interruptedRemovalOfPublishedMusicDoesNotTriggerAutomaticReinstallation() async throws {
        try await verifyInterruptedMusicRemoval(build: 139, bytes: 66058,
            sha256: "bd74b48025ee713f8df984dbc12b3320304c5e13aa378bb838ff909b5330d678")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_LYRICS_140"] != nil &&
                       ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"] != nil))
    func signed140MusicRemovalRemainsEffectiveAfterRestart() async throws {
        try await verifyInterruptedMusicRemoval(build: 140, bytes: 66060,
            sha256: "ad9c91544626999addd616f1969487b5f2c1144cb4228f26045914a379eaac0a")
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_LYRICS_145"] != nil &&
                       ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"] != nil))
    func signed145MusicRemovalRemainsEffectiveAfterRestart() async throws {
        try await verifyInterruptedMusicRemoval(build: 145, bytes: 66056,
            sha256: "61f0e0fb3d5b0f594671553bbe9341e42530e2e935107eb0a0869de017b131ff")
    }

    private func verifyInterruptedMusicRemoval(build: Int, bytes: Int, sha256: String) async throws {
        let env = ProcessInfo.processInfo.environment
        let zip = URL(fileURLWithPath: try #require(env["NEARPANE_SIGNED_LYRICS_\(build)"]))
        let appPath = try #require(env["NEARPANE_DEVELOPMENT_APP"])
        let app = try #require(Bundle(path: appPath))
        let data = try Data(contentsOf: zip)
        try #require(data.count == bytes)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try #require(digest == sha256)
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let item = fixture.music
        let directory = fixture.container(item)
        let personal = fixture.userData.appendingPathComponent("saved.lrc")
        let original = Data("[00:00.10]retained text\n[00:01.12]second line".utf8)
        try original.write(to: personal)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try OfficialModuleStore.unpack(zip, directory, item)
        try OfficialModuleStore.checkSignature(fixture.installed(item), item)
        // Durable removal intent and a missing receipt, but a real
        // signed payload is still present. The bundled replacement must
        // remain dormant through a failed cleanup and two cold opens.
        try Data("removed\n".utf8).write(to: fixture.tombstone(item), options: .atomic)
        func reopen() async throws -> OfficialModuleStore {
            let store = OfficialModuleStore(root: fixture.root, bundle: app)
            try #require(store.hasBundledArchive(item.id))
            await store.prepare()
            #expect(store.state(item.id) == .notInstalled)
            #expect(await !store.permitsStart(item.id))
            #expect(try Data(contentsOf: personal) == original)
            return store
        }
        let interrupted = try await reopen()
        try #require(interrupted.pendingCleanup.contains(item.id))
        try OfficialModuleStore.checkSignature(fixture.installed(item), item)
        let parent = directory.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent) }
        await #expect(throws: (any Error).self) { try await interrupted.remove(item.id) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent)
        let retry = try await reopen()
        #expect(retry.pendingCleanup.contains(item.id))
        // A non-writable parent can still allow deletion of some children.
        // Check the removal marker and container, not a half-deleted signature.
        #expect(FileManager.default.fileExists(atPath: directory.path))
        #expect(FileManager.default.fileExists(atPath: fixture.tombstone(item).path))
        try await retry.remove(item.id)
        let removed = try await reopen()
        #expect(!removed.pendingCleanup.contains(item.id))
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        try await removed.install(item.id)
        let final = OfficialModuleStore(root: fixture.root, bundle: app)
        await final.prepare()
        #expect(await final.permitsStart(item.id))
        #expect(!FileManager.default.fileExists(atPath: fixture.tombstone(item).path))
        try OfficialModuleStore.checkSignature(fixture.installed(item), item)
        #expect(try Data(contentsOf: personal) == original)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"] != nil))
    func isolatedDevelopmentModulesKeepTheirPublishedSeals() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["NEARPANE_DEVELOPMENT_APP"])
        let app = try #require(Bundle(path: path))
        // Use the same physical, isolated /private/var root as the rest
        // of this suite. The installer correctly rejects the /var alias.
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let root = fixture.root
        let personal = fixture.userData.appendingPathComponent("saved.lrc")
        let original = Data("个人歌词".utf8)
        try original.write(to: personal)
        let music = BuiltinCatalog.lyrics, capture = BuiltinCatalog.screenshots
        let first = OfficialModuleStore(root: root, bundle: app)
        #expect(first.catalog?.hostBuild == PublicReleasePreset.build)
        #expect(first.hasBundledArchive(music))
        try #require(first.hasBundledArchive(capture))
        await first.prepare(seedScreenshots: true)
        #expect(first.state(music) == .installed(version: "0.0.12"))
        #expect(await first.permitsStart(music))
        #expect(first.state(capture) == .installed(version: "0.0.12"))
        #expect(await first.permitsStart(capture))
        let second = OfficialModuleStore(root: root, bundle: app)
        await second.prepare()
        for id in [music, capture] {
            #expect(second.state(id) == .installed(version: "0.0.12"))
            try await second.remove(id)
        }
        let third = OfficialModuleStore(root: root, bundle: app)
        await third.prepare()
        for id in [music, capture] {
            #expect(third.state(id) == .notInstalled)
            try await third.install(id)
            #expect(await third.permitsStart(id))
        }
        #expect(try Data(contentsOf: personal) == original)
    }
}
#endif

/// Real temporary directories, receipts, hashes and archive listings. Signature and
/// network seams are injected: these tests do not certify Developer ID signatures.
@MainActor
struct OfficialModulesTests {
    @Test func installedSignatureValidationLeavesMainActorResponsiveAndRemovalWinsOverLateResults() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let pause = OSAllocatedUnfairLock(initialState: false)
        let mainThreadChecks = OSAllocatedUnfairLock(initialState: 0)
        let entered = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        let store = fixture.store(signature: { _, _ in
            if Thread.isMainThread { mainThreadChecks.withLock { $0 += 1 } }
            if pause.withLock({ $0 }) {
                entered.continuation.yield()
                guard release.wait(timeout: .now() + 3) == .success else { throw OfficialModuleError.signature }
            }
        })
        await store.prepare()
        pause.withLock { $0 = true }
        var events = entered.stream.makeAsyncIterator()
        let checking = Task { await store.permitsStart(BuiltinCatalog.lyrics) }
        _ = await events.next()
        #expect(mainThreadChecks.withLock { $0 } == 0)
        // This is a real main-actor operation while the verifier is held on its
        // worker, not a timing assertion that passes after a blocking call ends.
        try await store.remove(BuiltinCatalog.lyrics)
        #expect(store.state(BuiltinCatalog.lyrics) == .notInstalled)
        release.signal()
        #expect(await checking.value == false)
        #expect(store.state(BuiltinCatalog.lyrics) == .notInstalled)
        #expect(FileManager.default.fileExists(atPath: fixture.tombstone(fixture.music).path))
        #expect(!FileManager.default.fileExists(atPath: fixture.installed(fixture.music).path))
    }

    @Test(arguments: [false, true])
    func explicitRemovalWinsOverAnInFlightAutomaticBundledInstall(refreshExisting: Bool) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let id = BuiltinCatalog.lyrics
        if refreshExisting {
            let previous = fixture.store()
            await previous.prepare()
            var receipt = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture.receipt(fixture.music))) as? [String: Any])
            receipt["archiveSHA256"] = String(repeating: "0", count: 64)
            try JSONSerialization.data(withJSONObject: receipt).write(to: fixture.receipt(fixture.music), options: .atomic)
        }
        let entered = OSAllocatedUnfairLock(initialState: false)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let store = fixture.store(signature: { _, _ in
            entered.withLock { $0 = true }
            guard release.wait(timeout: .now() + 10) == .success else { throw OfficialModuleError.signature }
        })
        let personal = fixture.userData.appendingPathComponent("keep.lrc")
        let bytes = Data("personal lyric".utf8)
        try bytes.write(to: personal)
        let preparation = Task { await store.prepare() }
        for _ in 0..<200 where !entered.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
        try #require(entered.withLock { $0 })
        try #require(store.state(id) == .verifying)
        try await store.remove(id)
        #expect(store.state(id) == .notInstalled)
        release.signal()
        await preparation.value
        #expect(store.state(id) == .notInstalled)
        #expect(!(await store.permitsStart(id)))
        #expect(!store.pendingCleanup.contains(id))
        #expect(FileManager.default.fileExists(atPath: fixture.tombstone(fixture.music).path))
        #expect(!FileManager.default.fileExists(atPath: fixture.container(fixture.music).path))
        #expect(try fixture.stagingDirectories().isEmpty)
        #expect(try Data(contentsOf: personal) == bytes)
        let reopened = fixture.store()
        await reopened.prepare()
        #expect(reopened.state(id) == .notInstalled)
        #expect(!reopened.pendingCleanup.contains(id))
    }

    @Test func failedRemovalMarkerDoesNotLeaveAnInstalledModuleInAnUncommittedState() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let store = fixture.store()
        let id = BuiltinCatalog.lyrics
        await store.prepare()
        try #require(store.isInstalled(id))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: fixture.root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.root.path) }
        await #expect(throws: (any Error).self) { try await store.remove(id) }
        #expect(store.isInstalled(id) && !store.pendingCleanup.contains(id))
        #expect(!FileManager.default.fileExists(atPath: fixture.tombstone(fixture.music).path))
        #expect(FileManager.default.fileExists(atPath: fixture.container(fixture.music).path))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.root.path)
        let reopened = fixture.store()
        await reopened.prepare()
        #expect(reopened.isInstalled(id))
        try await reopened.remove(id)
        #expect(reopened.state(id) == .notInstalled)
    }

    @Test func freshProfileSeedsBothModulesWithoutNetworkAndRemovalSurvivesRestart() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let id = BuiltinCatalog.screenshots
        try fixture.archiveBytes.write(to: fixture.seed(fixture.riftlet))
        let store = fixture.store(fetch: { _ in
            Issue.record("Fresh profiles must use the signed local archive")
            throw OfficialModuleError.unavailable
        })
        await store.prepare(seedScreenshots: true)
        #expect(await store.permitsStart(id))
        #expect(await store.permitsStart(BuiltinCatalog.lyrics))
        try await store.remove(id)
        let reopened = fixture.store()
        await reopened.prepare(seedScreenshots: true)
        #expect(reopened.state(id) == .notInstalled)
        try await reopened.install(id)
        #expect(await reopened.permitsStart(id))
    }

    @Test func existingProfileWithoutScreenshotKeepsItUninstalledEvenWithBundledArchive() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { _ in
            probe.fetched()
            throw OfficialModuleError.unavailable
        })

        try fixture.archiveBytes.write(to: fixture.seed(fixture.riftlet))
        await store.prepare()

        #expect(probe.fetches == 0)
        #expect(store.state(BuiltinCatalog.lyrics) == .installed(version: PublicReleasePreset.version))
        #expect(store.state(BuiltinCatalog.screenshots) == .notInstalled)
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(!(await store.permitsStart(BuiltinCatalog.screenshots)))
        #expect(FileManager.default.fileExists(atPath: fixture.receipt(fixture.music).path))
        #expect(!FileManager.default.fileExists(atPath: fixture.installed(fixture.riftlet).path))
        #expect(try Data(contentsOf: fixture.seed(fixture.music)) == fixture.archiveBytes)
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test func newHostRefreshesPreviouslyInstalledBundledMusicOffline() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let previous = fixture.store()
        await previous.prepare()
        var receipt = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.receipt(fixture.music))) as? [String: Any])
        receipt["archiveSHA256"] = String(repeating: "0", count: 64)
        try JSONSerialization.data(withJSONObject: receipt).write(to: fixture.receipt(fixture.music), options: .atomic)
        let personal = fixture.userData.appendingPathComponent("keep.lrc")
        let bytes = Data("Personal lyrics".utf8)
        try bytes.write(to: personal)
        let probe = ModuleInstallProbe()
        let upgraded = fixture.store(fetch: { _ in
            probe.fetched()
            throw OfficialModuleError.unavailable
        })
        await upgraded.prepare()
        #expect((await upgraded.permitsStart(BuiltinCatalog.lyrics)))
        #expect(upgraded.state(BuiltinCatalog.screenshots) == .notInstalled)
        #expect(probe.fetches == 0)
        #expect(try Data(contentsOf: personal) == bytes)
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test(arguments: ModuleInstallFixture.publishedBuilds)
    func upgradeKeepsThePublishedRiftletResourcesUsableOffline(previousBuild: Int) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let original = fixture.store()
        await original.prepare()
        try await original.install(BuiltinCatalog.screenshots)
        try fixture.markRiftletAsPublished(previousBuild)
        let receipt = try Data(contentsOf: fixture.receipt(fixture.riftlet))
        let manifest = try Data(contentsOf: fixture.installed(fixture.riftlet).appendingPathComponent("Contents/Info.plist"))
        let payload = try Data(contentsOf: fixture.payload(fixture.riftlet))
        let personal = fixture.userData.appendingPathComponent("retained-screenshot.png")
        let personalBytes = Data([0x89, 0x50, 0x4e, 0x47, 4, 5, 6])
        try personalBytes.write(to: personal)
        let probe = ModuleInstallProbe()
        let upgraded = fixture.store(signature: { _, item in
            if item.id == BuiltinCatalog.screenshots {
                #expect(item.version == (ModuleInstallFixture.publishedVersion(previousBuild)))
                #expect(item.sha256 == ModuleInstallFixture.publishedSHA(previousBuild))
                #expect(item.bundleIdentifier == "com.holdsnow.nearpane.module.riftlet")
                #expect(item.bundleName == "Riftlet.nearmodule")
                #expect(item.teamID == "ZB9D4T66QB")
                #expect(!item.preinstalled)
                let release = "\(item.version)-\(previousBuild)"
                #expect(item.archiveName == "Nearpane-\(release)-riftlet.zip")
                #expect(item.url.path == "/haohongfei2001-png/nearpane/releases/download/nearpane-modules-\(release)/\(item.archiveName)")
                if let bytes = ModuleInstallFixture.recentArchiveSizes[previousBuild] {
                    #expect(item.byteCount == bytes)
                }
                #expect(item.minimumHostBuild == previousBuild && item.maximumHostBuild == previousBuild)
            }
        }, fetch: { _ in
            probe.fetched(); throw OfficialModuleError.unavailable
        })

        await upgraded.prepare()

        #expect(probe.fetches == 0)
        #expect(upgraded.state(BuiltinCatalog.screenshots) == .installed(version: ModuleInstallFixture.publishedVersion(previousBuild)))
        #expect((await upgraded.permitsStart(BuiltinCatalog.screenshots)))
        #expect((await upgraded.permitsStart(BuiltinCatalog.lyrics)))
        #expect(try Data(contentsOf: fixture.receipt(fixture.riftlet)) == receipt)
        #expect(try Data(contentsOf: fixture.installed(fixture.riftlet).appendingPathComponent("Contents/Info.plist")) == manifest)
        #expect(try Data(contentsOf: fixture.payload(fixture.riftlet)) == payload)
        #expect(try Data(contentsOf: personal) == personalBytes)
    }

    @Test(arguments: ["exact", "sameBuild", "olderBuild", "hash", "version", "manifest", "signature", "removed"])
    func published141CompatibilityOnlyActivatesOnALaterHost(_ scenario: String) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let original = fixture.store()
        try await original.install(BuiltinCatalog.screenshots)
        try fixture.markRiftletAsPublished(141,
            sha: scenario == "hash" ? String(repeating: "0", count: 64) : nil,
            version: scenario == "version" ? "0.0.20-modified" : nil)
        let manifest = fixture.installed(fixture.riftlet).appendingPathComponent("Contents/Info.plist")
        if scenario == "manifest" {
            var info = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: manifest),
                format: nil) as? [String: Any])
            info["NearpaneMaximumHostBuild"] = 142
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: manifest)
        }
        if scenario == "removed" {
            try Data("removed\n".utf8).write(to: fixture.tombstone(fixture.riftlet))
        }
        let receiptBefore = try Data(contentsOf: fixture.receipt(fixture.riftlet))
        let manifestBefore = try Data(contentsOf: manifest)
        let personal = fixture.userData.appendingPathComponent("old-capture.png")
        let bytes = Data([0x89, 0x50, 0x4e, 0x47, 0x41])
        try bytes.write(to: personal)
        let hostBuild = scenario == "sameBuild" ? 141 : scenario == "olderBuild" ? 140 : 142
        let probe = ModuleInstallProbe()
        let upgraded = OfficialModuleStore(root: fixture.root,
            catalog: .init(format: 1, hostBuild: hostBuild, modules: fixture.artifacts(for: hostBuild)),
            hostBuild: hostBuild, verifySignature: { _, item in
                guard item.id == BuiltinCatalog.screenshots else { return }
                #expect(item.version == "0.0.20")
                #expect(item.sha256 == ModuleInstallFixture.publishedSHA(141))
                #expect(item.byteCount == 284_775)
                #expect(item.archiveName == "Nearpane-0.0.20-141-riftlet.zip")
                #expect(item.minimumHostBuild == 141 && item.maximumHostBuild == 141)
                #expect(item.teamID == PublicReleasePreset.teamID && !item.preinstalled)
                if scenario == "signature" { throw OfficialModuleError.signature }
            }, fetch: { _ in
                probe.fetched(); throw OfficialModuleError.unavailable
            })
        try #require(upgraded.catalog != nil)
        await upgraded.prepare()
        #expect(upgraded.isInstalled(BuiltinCatalog.screenshots) == (scenario == "exact"))
        #expect(await upgraded.permitsStart(BuiltinCatalog.screenshots) == (scenario == "exact"))
        #expect(probe.fetches == 0)
        #expect(try Data(contentsOf: fixture.receipt(fixture.riftlet)) == receiptBefore)
        #expect(try Data(contentsOf: manifest) == manifestBefore)
        #expect(try Data(contentsOf: personal) == bytes)
        if scenario == "removed" { #expect(upgraded.pendingCleanup.contains(BuiltinCatalog.screenshots)) }
    }

    @Test(arguments: ModuleInstallFixture.publishedBuilds)
    func failedCurrentPackageDownloadRetainsTheCompatiblePreviousInstallation(previousBuild: Int) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let original = fixture.store()
        try await original.install(BuiltinCatalog.screenshots)
        try fixture.markRiftletAsPublished(previousBuild)
        let before = try Data(contentsOf: fixture.receipt(fixture.riftlet))
        let upgraded = fixture.store(fetch: { url in
            #expect(url == fixture.riftlet.url)
            throw OfficialModuleError.unavailable
        })
        await upgraded.prepare()

        await #expect(throws: OfficialModuleError.unavailable) { try await upgraded.install(BuiltinCatalog.screenshots) }

        #expect(upgraded.state(BuiltinCatalog.screenshots) == .installed(version: ModuleInstallFixture.publishedVersion(previousBuild)))
        #expect((await upgraded.permitsStart(BuiltinCatalog.screenshots)))
        #expect(try Data(contentsOf: fixture.receipt(fixture.riftlet)) == before)
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test(arguments: ModuleInstallFixture.publishedBuilds, ["receipt", "version", "signature", "bundleBuild", "minimumHostBuild", "maximumHostBuild", "moduleID"])
    func legacyCompatibilityNeverAcceptsUnknownOrInvalidResources(previousBuild: Int, failure: String) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let original = fixture.store()
        try await original.install(BuiltinCatalog.screenshots)
        try fixture.markRiftletAsPublished(previousBuild, sha: failure == "receipt" ? String(repeating: "0", count: 64) : nil,
                                          version: failure == "version" ? "0.0.1-unreviewed" : nil)
        if ["bundleBuild", "minimumHostBuild", "maximumHostBuild", "moduleID"].contains(failure) {
            let path = fixture.installed(fixture.riftlet).appendingPathComponent("Contents/Info.plist")
            var manifest = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil) as? [String: Any])
            if failure == "bundleBuild" { manifest["CFBundleVersion"] = String(PublicReleasePreset.build) }
            if failure == "minimumHostBuild" { manifest["NearpaneMinimumHostBuild"] = 100 }
            if failure == "maximumHostBuild" { manifest["NearpaneMaximumHostBuild"] = PublicReleasePreset.build }
            if failure == "moduleID" { manifest["NearpaneModuleID"] = BuiltinCatalog.lyrics }
            try PropertyListSerialization.data(fromPropertyList: manifest, format: .xml, options: 0).write(to: path, options: .atomic)
        }
        let probe = ModuleInstallProbe()
        let upgraded = fixture.store(signature: { _, item in
            if item.id == BuiltinCatalog.screenshots, failure == "signature" { throw OfficialModuleError.signature }
        }, fetch: { _ in
            probe.fetched(); throw OfficialModuleError.unavailable
        })

        await upgraded.prepare()

        #expect(!(await upgraded.permitsStart(BuiltinCatalog.screenshots)))
        #expect(!upgraded.isInstalled(BuiltinCatalog.screenshots))
        #expect(probe.fetches == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.payload(fixture.riftlet).path))
    }

    @Test(arguments: ModuleInstallFixture.recentArchiveSizes.keys.sorted(), ["otherPublishedReceipt", "bundleID", "missingAdapter"])
    func anOfflineUpgradeRechecksTheOriginalPackageBeforeEachStart(previousBuild: Int, change: String) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let original = fixture.store()
        try await original.install(BuiltinCatalog.screenshots)
        try fixture.markRiftletAsPublished(previousBuild)
        let upgraded = fixture.store(fetch: { _ in
            Issue.record("Offline validation attempted a download")
            throw OfficialModuleError.unavailable
        })
        await upgraded.prepare()
        #expect((await upgraded.permitsStart(BuiltinCatalog.screenshots)))

        let contents = fixture.installed(fixture.riftlet).appendingPathComponent("Contents")
        switch change {
        case "otherPublishedReceipt":
            // Even two separately reviewed values must belong to the same release.
            let path = fixture.receipt(fixture.riftlet)
            var receipt = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
            receipt["archiveSHA256"] = ModuleInstallFixture.publishedSHA(previousBuild == 130 ? 129 : 130)
            try JSONSerialization.data(withJSONObject: receipt).write(to: path, options: .atomic)
        case "bundleID":
            let path = contents.appendingPathComponent("Info.plist")
            var info = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: path), format: nil) as? [String: Any])
            info["CFBundleIdentifier"] = fixture.music.bundleIdentifier
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: path, options: .atomic)
        case "missingAdapter":
            try FileManager.default.removeItem(at: contents.appendingPathComponent("Resources/Riftlet_RiftletAdapters.bundle"))
        default: preconditionFailure("Unknown package mutation")
        }

        #expect(!(await upgraded.permitsStart(BuiltinCatalog.screenshots)))
        #expect(!upgraded.isInstalled(BuiltinCatalog.screenshots))
        #expect(FileManager.default.fileExists(atPath: fixture.payload(fixture.riftlet).path))
    }

    @Test(arguments: ModuleInstallFixture.publishedBuilds)
    func compatibleLegacyResourcesRespectDeletionAndExplicitReinstallUsesCurrentCatalog(previousBuild: Int) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let original = fixture.store()
        try await original.install(BuiltinCatalog.screenshots)
        try fixture.markRiftletAsPublished(previousBuild)
        // A deletion interrupted after recording intent leaves a complete,
        // otherwise-compatible old package. Compatibility must not revive it.
        try Data("removed\n".utf8).write(to: fixture.tombstone(fixture.riftlet), options: .atomic)
        let probe = ModuleInstallProbe()
        let upgraded = fixture.store(fetch: { url in
            #expect(url == fixture.riftlet.url)
            probe.fetched()
            return try fixture.download(for: url)
        })
        await upgraded.prepare()
        #expect(upgraded.state(BuiltinCatalog.screenshots) == .notInstalled)
        #expect(!(await upgraded.permitsStart(BuiltinCatalog.screenshots)) && probe.fetches == 0)

        try await upgraded.install(BuiltinCatalog.screenshots)
        #expect(probe.fetches == 1)
        #expect(upgraded.state(BuiltinCatalog.screenshots) == .installed(version: PublicReleasePreset.version))
        #expect((await upgraded.permitsStart(BuiltinCatalog.screenshots)))
        #expect(!FileManager.default.fileExists(atPath: fixture.tombstone(fixture.riftlet).path))
        let receipt = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: fixture.receipt(fixture.riftlet))) as? [String: Any])
        #expect(receipt["archiveSHA256"] as? String == fixture.riftlet.sha256)
        #expect(receipt["version"] as? String == PublicReleasePreset.version)
    }

    @Test(arguments: [BuiltinCatalog.lyrics, BuiltinCatalog.screenshots])
    func interruptedDeletionCannotResurrectLeftoverResourcesOnUpgrade(id: String) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let original = fixture.store()
        await original.prepare()
        try await original.install(BuiltinCatalog.screenshots)
        let item = id == BuiltinCatalog.lyrics ? fixture.music : fixture.riftlet
        // Simulate interruption after deletion intent was durably published,
        // before the installed container could be removed.
        try Data("removed\n".utf8).write(to: fixture.tombstone(item), options: .atomic)
        #expect(!(await original.permitsStart(id)))
        let probe = ModuleInstallProbe()
        let upgraded = fixture.store(fetch: { url in
            probe.fetched(); return try fixture.download(for: url)
        })

        await upgraded.prepare()

        #expect(upgraded.state(id) == .notInstalled)
        #expect(!(await upgraded.permitsStart(id)))
        #expect(probe.fetches == 0)
        #expect(FileManager.default.fileExists(atPath: fixture.installed(item).path))
        try await upgraded.install(id)
        #expect((await upgraded.permitsStart(id)))
        #expect(!FileManager.default.fileExists(atPath: fixture.tombstone(item).path))
        #expect(probe.fetches == (id == BuiltinCatalog.screenshots ? 1 : 0))
    }

    @Test func interruptedRemovalHasTheSameStateBeforeAndAfterRestartAndCanRetry() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let store = fixture.store()
        await store.prepare()
        let id = BuiltinCatalog.lyrics
        let parent = fixture.container(fixture.music).deletingLastPathComponent()
        #expect(store.isInstalled(id))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path) }
        await #expect(throws: (any Error).self) { try await store.remove(id) }
        #expect(!store.isInstalled(id) && store.pendingCleanup.contains(id))
        let reopened = fixture.store()
        await reopened.prepare()
        #expect(!reopened.isInstalled(id) && reopened.pendingCleanup.contains(id))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        try await reopened.remove(id)
        #expect(!reopened.isInstalled(id) && !reopened.pendingCleanup.contains(id))
        #expect(!FileManager.default.fileExists(atPath: fixture.container(fixture.music).path))
    }

    @Test func failedReinstallPreservesCleanupAfterPartialRemovalEvenIfMarkerParentTurnsReadOnly() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let id = BuiltinCatalog.screenshots
        let item = fixture.riftlet
        let original = fixture.store()
        try await original.install(id)
        let personal = fixture.userData.appendingPathComponent("saved.png")
        let bytes = Data([0x89, 0x50, 0x4e, 0x47])
        try bytes.write(to: personal)
        // Interrupted between deleting the receipt and removing the payload.
        try Data("removed\n".utf8).write(to: fixture.tombstone(item))
        try FileManager.default.removeItem(at: fixture.receipt(item))
        let store = fixture.store(fetch: { _ in throw OfficialModuleError.unavailable })
        await store.prepare()
        try #require(store.pendingCleanup.contains(id))
        await #expect(throws: OfficialModuleError.unavailable) { try await store.install(id) }
        #expect(store.state(id) == .notInstalled && store.pendingCleanup.contains(id))
        #expect(!(await store.permitsStart(id)))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: fixture.root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.root.path) }
        try await store.remove(id)
        #expect(!store.pendingCleanup.contains(id))
        #expect(FileManager.default.fileExists(atPath: fixture.tombstone(item).path))
        #expect(!FileManager.default.fileExists(atPath: fixture.container(item).path))
        #expect(try Data(contentsOf: personal) == bytes)
        let reopened = fixture.store()
        await reopened.prepare()
        #expect(reopened.state(id) == .notInstalled && !reopened.pendingCleanup.contains(id))
    }

    @Test func reinstallCannotRecursivelyDeleteAnUnexpectedDirectoryAtTheMarkerPath() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let marker = fixture.tombstone(fixture.music)
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: true)
        let unexpected = marker.appendingPathComponent("keep.txt")
        let bytes = Data("preserve me".utf8)
        try bytes.write(to: unexpected)
        let store = fixture.store()
        await #expect(throws: OfficialModuleError.unsafePath) { try await store.install(BuiltinCatalog.lyrics) }
        #expect(!store.isInstalled(BuiltinCatalog.lyrics))
        #expect(!FileManager.default.fileExists(atPath: fixture.container(fixture.music).path))
        #expect(try Data(contentsOf: unexpected) == bytes)
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test(arguments: [true, false])
    func removalPublishedDuringSignatureVerificationWinsOnStartupAndOnStart(startup: Bool) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let id = BuiltinCatalog.screenshots
        let original = fixture.store()
        try await original.install(id)
        let publish = OSAllocatedUnfairLock(initialState: startup)
        let store = fixture.store(signature: { _, item in
            if item.id == id, publish.withLock({ $0 }) {
                try Data("removed\n".utf8).write(to: fixture.tombstone(item))
            }
        })
        await store.prepare()
        if startup {
            #expect(store.state(id) == .notInstalled && store.pendingCleanup.contains(id))
        } else {
            try #require(store.isInstalled(id))
            publish.withLock { $0 = true }
        }
        #expect(!(await store.permitsStart(id)))
        #expect(store.state(id) == .notInstalled && store.pendingCleanup.contains(id))
        try await store.remove(id)
        #expect(!store.pendingCleanup.contains(id))
    }

    @Test(arguments: [false, true])
    func aNewRemovalDuringReinstallCannotBeClearedByTheOlderRequest(alreadyRemoved: Bool) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let id = BuiltinCatalog.lyrics
        let previous = fixture.store()
        await previous.prepare()
        if alreadyRemoved { try await previous.remove(id) }
        let store = fixture.store(signature: { bundle, item in
            if item.id == id, bundle.deletingLastPathComponent().lastPathComponent.hasPrefix(".install-") {
                try Data("new removal".utf8).write(to: fixture.tombstone(item), options: .atomic)
            }
        })
        await #expect(throws: OfficialModuleError.removedDuringInstall) { try await store.install(id) }
        #expect(store.state(id) == .notInstalled)
        #expect(store.pendingCleanup.contains(id) == !alreadyRemoved)
        #expect(try Data(contentsOf: fixture.tombstone(fixture.music)) == Data("new removal".utf8))
        #expect(try fixture.stagingDirectories().isEmpty)
        let reopened = fixture.store()
        await reopened.prepare()
        #expect(reopened.state(id) == .notInstalled)
        try await reopened.install(id)
        #expect(await reopened.permitsStart(id))
    }

    @Test func failedDownloadCannotReinstateAModuleRemovedWhileRecheckingTheOldCopy() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let id = BuiltinCatalog.screenshots
        try await fixture.store().install(id)
        let store = fixture.store(signature: { _, item in
            try Data("removed".utf8).write(to: fixture.tombstone(item), options: .atomic)
        }, fetch: { _ in throw OfficialModuleError.unavailable })
        await #expect(throws: OfficialModuleError.unavailable) { try await store.install(id) }
        #expect(store.state(id) == .notInstalled && store.pendingCleanup.contains(id))
        #expect(!(await store.permitsStart(id)))
        try await store.remove(id)
        #expect(!store.pendingCleanup.contains(id))
    }

    @Test func interruptedRemovalKeepsCleanupVisibleWhenInstalledDirectoryCannotBeSearched() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let id = BuiltinCatalog.screenshots
        let item = fixture.riftlet
        try await fixture.store().install(id)
        try Data("removed".utf8).write(to: fixture.tombstone(item))
        let parent = fixture.container(item).deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: parent.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path) }
        let store = fixture.store()
        await store.prepare()
        #expect(store.state(id) == .notInstalled && store.pendingCleanup.contains(id))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        try await store.remove(id)
        #expect(!store.pendingCleanup.contains(id))
        #expect(!FileManager.default.fileExists(atPath: fixture.container(item).path))
    }

    @Test func deletionSurvivesRestartAndKeepsPersonalFiles() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let personal = Data("[00:01.00]A personally imported lyric\n".utf8)
        let photo = Data([0x89, 0x50, 0x4e, 0x47, 1, 2, 3])
        let lyrics = fixture.userData.appendingPathComponent("personal.lrc")
        let screenshot = fixture.userData.appendingPathComponent("screenshot.png")
        try personal.write(to: lyrics)
        try photo.write(to: screenshot)
        let store = fixture.store()
        await store.prepare()

        try await store.remove(BuiltinCatalog.lyrics)
        let restarted = fixture.store(fetch: { _ in throw OfficialModuleError.unavailable })
        await restarted.prepare()

        #expect(store.state(BuiltinCatalog.lyrics) == .notInstalled)
        #expect(restarted.state(BuiltinCatalog.lyrics) == .notInstalled)
        #expect(!(await restarted.permitsStart(BuiltinCatalog.lyrics)))
        #expect(!FileManager.default.fileExists(atPath: fixture.container(fixture.music).path))
        #expect(FileManager.default.fileExists(atPath: fixture.tombstone(fixture.music).path))
        #expect(try Data(contentsOf: lyrics) == personal)
        #expect(try Data(contentsOf: screenshot) == photo)
        #expect(try Data(contentsOf: fixture.seed(fixture.music)) == fixture.archiveBytes)
    }

    @Test func explicitReinstallRestoresBundledMusicOfflineAndPersists() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { _ in
            probe.fetched()
            throw OfficialModuleError.unavailable
        })
        await store.prepare()
        try await store.remove(BuiltinCatalog.lyrics)
        let personal = fixture.userData.appendingPathComponent("personal.lrc")
        let lyrics = Data("[00:01.00]Keep this imported lyric\n".utf8)
        try lyrics.write(to: personal)

        #expect(store.hasBundledArchive(BuiltinCatalog.lyrics))
        #expect(!store.hasBundledArchive(BuiltinCatalog.screenshots))
        #expect(!store.hasBundledArchive("unknown-module"))

        try await store.install(BuiltinCatalog.lyrics)

        #expect(probe.fetches == 0)
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(!FileManager.default.fileExists(atPath: fixture.tombstone(fixture.music).path))
        #expect(try Data(contentsOf: personal) == lyrics)
        #expect(try Data(contentsOf: fixture.seed(fixture.music)) == fixture.archiveBytes)
        #expect(try fixture.downloadsRemaining().isEmpty)
        let restarted = fixture.store(fetch: { _ in throw OfficialModuleError.unavailable })
        await restarted.prepare()
        #expect((await restarted.permitsStart(BuiltinCatalog.lyrics)))
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test func firstLaunchWithMissingSeedRequestsACompleteAppWithoutDownloading() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        try FileManager.default.removeItem(at: fixture.seed(fixture.music))
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { _ in
            probe.fetched()
            throw OfficialModuleError.unavailable
        })

        await store.prepare()

        #expect(store.state(BuiltinCatalog.lyrics) == .failed(OfficialModuleError.bundledArchiveMissing.localizedDescription))
        #expect(store.requiresApplicationReplacement(BuiltinCatalog.lyrics))
        #expect(probe.fetches == 0)
        #expect(!(await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test func malformedBundledModuleRequestsACompleteAppWithoutDownloading() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { _ in
            probe.fetched()
            throw OfficialModuleError.unavailable
        }, extract: { archive, staging, item in
            try ModuleInstallFixture.extractValidBundle(archive, staging, item)
            let required = staging.appendingPathComponent(item.bundleName + "/Contents/Resources/MediaRemote")
            try FileManager.default.removeItem(at: required)
        })

        await store.prepare()

        #expect(store.state(BuiltinCatalog.lyrics) == .failed(OfficialModuleError.bundledArchiveFormat.localizedDescription))
        #expect(store.requiresApplicationReplacement(BuiltinCatalog.lyrics))
        #expect(probe.fetches == 0)
        #expect(!(await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test func presentationSnapshotNeverChoosesOrTrustsTheInstallationSource() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { url in
            probe.fetched()
            return try fixture.download(for: url)
        })
        let music = BuiltinCatalog.lyrics
        try #require(store.hasBundledArchive(music))
        try FileManager.default.removeItem(at: fixture.seed(fixture.music))
        // Reading the label never probes disk. The actual install checks again.
        #expect(store.hasBundledArchive(music))
        try await store.install(music)
        #expect(probe.fetches == 1)
        #expect(!store.hasBundledArchive(music))
        #expect((await store.permitsStart(music)))
    }

    @Test func missingBundledMusicFallsBackToItsPinnedDownload() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        try FileManager.default.removeItem(at: fixture.seed(fixture.music))
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { url in
            #expect(url == fixture.music.url)
            probe.fetched()
            return try fixture.download(for: url)
        })

        #expect(!store.hasBundledArchive(BuiltinCatalog.lyrics))
        try await store.install(BuiltinCatalog.lyrics)

        #expect(probe.fetches == 1)
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(try fixture.downloadsRemaining().isEmpty)
    }

    @Test(arguments: [false, true])
    func damagedBundledMusicKeepsDeletionIntentAndCanBeRetried(shorten: Bool) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { _ in
            probe.fetched()
            throw OfficialModuleError.unavailable
        })
        await store.prepare()
        try await store.remove(BuiltinCatalog.lyrics)
        let damaged = shorten ? Data(fixture.archiveBytes.dropLast()) : Data(repeating: 0, count: fixture.archiveBytes.count)
        try damaged.write(to: fixture.seed(fixture.music))

        await #expect(throws: OfficialModuleError.bundledArchiveIntegrity) { try await store.install(BuiltinCatalog.lyrics) }

        #expect(store.state(BuiltinCatalog.lyrics) == .failed(OfficialModuleError.bundledArchiveIntegrity.localizedDescription))
        #expect(store.requiresApplicationReplacement(BuiltinCatalog.lyrics))
        #expect(probe.fetches == 0)
        #expect(!store.isInstalled(BuiltinCatalog.lyrics))
        #expect(FileManager.default.fileExists(atPath: fixture.tombstone(fixture.music).path))
        #expect(try Data(contentsOf: fixture.seed(fixture.music)) == damaged)
        let restarted = fixture.store()
        await restarted.prepare()
        #expect(restarted.state(BuiltinCatalog.lyrics) == .notInstalled)
        #expect(try fixture.stagingDirectories().isEmpty)

        // A repaired/replaced app provides the original, authenticated seed.
        try fixture.archiveBytes.write(to: fixture.seed(fixture.music))
        try await store.install(BuiltinCatalog.lyrics)
        #expect(!store.requiresApplicationReplacement(BuiltinCatalog.lyrics))
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(!FileManager.default.fileExists(atPath: fixture.tombstone(fixture.music).path))
        #expect(probe.fetches == 0)
    }

    @Test func failedOptionalRedownloadKeepsDeletionIntentAndRetryRestoresModule() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let personal = fixture.userData.appendingPathComponent("screenshot.png")
        let bytes = Data([0x89, 0x50, 0x4e, 0x47])
        try bytes.write(to: personal)
        let store = fixture.store(fetch: { url in
            #expect(url == fixture.riftlet.url)
            probe.fetched()
            if probe.fetches == 2 { throw OfficialModuleError.unavailable }
            return try fixture.download(for: url)
        })
        await store.prepare()
        try await store.install(BuiltinCatalog.screenshots)
        try await store.remove(BuiltinCatalog.screenshots)

        await #expect(throws: OfficialModuleError.unavailable) { try await store.install(BuiltinCatalog.screenshots) }

        #expect(!store.isInstalled(BuiltinCatalog.screenshots))
        #expect(FileManager.default.fileExists(atPath: fixture.tombstone(fixture.riftlet).path))
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(try Data(contentsOf: personal) == bytes)
        let restarted = fixture.store()
        await restarted.prepare()
        #expect(restarted.state(BuiltinCatalog.screenshots) == .notInstalled)

        try await store.install(BuiltinCatalog.screenshots)
        #expect(probe.fetches == 3)
        #expect((await store.permitsStart(BuiltinCatalog.screenshots)))
        #expect(!FileManager.default.fileExists(atPath: fixture.tombstone(fixture.riftlet).path))
        #expect(try Data(contentsOf: personal) == bytes)
        #expect(try fixture.downloadsRemaining().isEmpty)
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test func optionalModuleUsesAnActualDownloadedArchiveAndRestoresItsReceipt() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { url in
            #expect(url == fixture.riftlet.url)
            probe.fetched()
            return try fixture.download(for: url)
        })
        await store.prepare()
        #expect(probe.fetches == 0)

        try await store.install(BuiltinCatalog.screenshots)

        #expect(probe.fetches == 1)
        #expect((await store.permitsStart(BuiltinCatalog.screenshots)))
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        let resources = try #require(store.resources(for: BuiltinCatalog.screenshots))
        #expect(FileManager.default.fileExists(atPath: resources.appendingPathComponent("Riftlet_RiftletAdapters.bundle").path))
        let restarted = fixture.store(fetch: { _ in throw OfficialModuleError.unavailable })
        await restarted.prepare()
        #expect((await restarted.permitsStart(BuiltinCatalog.screenshots)))
        #expect(try fixture.downloadsRemaining().isEmpty)
    }

    @Test(arguments: [false, true])
    func alteredHashOrLengthIsRejectedBeforeExtraction(shorten: Bool) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let damaged = shorten ? fixture.archiveBytes.dropLast() : Data(repeating: 0, count: fixture.archiveBytes.count)
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { _ in try fixture.download(bytes: Data(damaged)) }, extract: { _, _, _ in
            probe.extracted()
        })

        await #expect(throws: OfficialModuleError.integrity) { try await store.install(BuiltinCatalog.screenshots) }

        #expect(store.state(BuiltinCatalog.screenshots) == .failed(OfficialModuleError.integrity.localizedDescription))
        #expect(!store.requiresApplicationReplacement(BuiltinCatalog.screenshots))
        #expect(probe.extractions == 0)
        #expect(!store.isInstalled(BuiltinCatalog.screenshots))
        #expect(!FileManager.default.fileExists(atPath: fixture.container(fixture.riftlet).path))
        #expect(try fixture.downloadsRemaining().isEmpty)
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test func rejectedBundledSignatureRequiresCompleteApplicationButNetworkFailureCanRetry() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let store = fixture.store(signature: { _, _ in throw OfficialModuleError.signature },
                                  fetch: { _ in throw OfficialModuleError.unavailable })
        await store.prepare()
        #expect(store.state(BuiltinCatalog.lyrics) == .failed(OfficialModuleError.bundledArchiveSignature.localizedDescription))
        #expect(store.requiresApplicationReplacement(BuiltinCatalog.lyrics))
        await #expect(throws: OfficialModuleError.unavailable) {
            try await store.install(BuiltinCatalog.screenshots)
        }
        #expect(!store.requiresApplicationReplacement(BuiltinCatalog.screenshots))
        #expect(!store.isInstalled(BuiltinCatalog.lyrics))
        #expect(!store.isInstalled(BuiltinCatalog.screenshots))
    }

    @Test func failedSignaturePreservesThePreviousValidInstallation() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let store = fixture.store(signature: { bundle, _ in
            if probe.rejectStaging && bundle.deletingLastPathComponent().lastPathComponent.hasPrefix(".install-") {
                throw OfficialModuleError.signature
            }
        })
        await store.prepare()
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        let originalReceipt = try Data(contentsOf: fixture.receipt(fixture.music))
        let originalPayload = try Data(contentsOf: fixture.payload(fixture.music))
        probe.rejectNewSignatures()

        await #expect(throws: OfficialModuleError.bundledArchiveSignature) { try await store.install(BuiltinCatalog.lyrics) }

        #expect(store.state(BuiltinCatalog.lyrics) == .installed(version: PublicReleasePreset.version))
        #expect(!store.requiresApplicationReplacement(BuiltinCatalog.lyrics))
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(try Data(contentsOf: fixture.receipt(fixture.music)) == originalReceipt)
        #expect(try Data(contentsOf: fixture.payload(fixture.music)) == originalPayload)
        #expect(try fixture.stagingDirectories().isEmpty)
        #expect(try fixture.downloadsRemaining().isEmpty)
    }

    @Test func changedInstalledReceiptIsRecheckedBeforeEveryStart() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let store = fixture.store()
        await store.prepare()
        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        var receipt = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.receipt(fixture.music))) as? [String: Any])
        receipt["archiveSHA256"] = String(repeating: "0", count: 64)
        try JSONSerialization.data(withJSONObject: receipt).write(to: fixture.receipt(fixture.music), options: .atomic)

        #expect(!(await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(!store.isInstalled(BuiltinCatalog.lyrics))
        #expect(FileManager.default.fileExists(atPath: fixture.payload(fixture.music).path))
    }

    @Test(arguments: ["remove", "reinstall", "startup"], [false, true])
    func aReplacedModuleLocationDoesNotAuthorizeDeletionOrReplacement(_ action: String, folder: Bool) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let fm = FileManager.default
        let store = fixture.store()
        let item = fixture.music, other = fixture.riftlet
        try fixture.archiveBytes.write(to: fixture.seed(other))
        await store.prepare(seedScreenshots: true)
        try #require(store.isInstalled(item.id) && store.isInstalled(other.id))
        let location = fixture.container(item)
        try fm.moveItem(at: location, to: fixture.userData.appendingPathComponent("original"))
        if folder { try fm.createDirectory(at: location, withIntermediateDirectories: false) }
        let unexpected = folder ? location.appendingPathComponent("notes.txt") : location
        let bytes = Data("保留这份独立资料".utf8)
        try bytes.write(to: unexpected)
        let restarted = fixture.store()
        switch action {
        case "remove":
            await #expect(throws: OfficialModuleError.unsafePath) { try await store.remove(item.id) }
            await restarted.prepare()
            #expect(restarted.state(item.id) == .notInstalled && restarted.pendingCleanup.contains(item.id))
            await #expect(throws: OfficialModuleError.unsafePath) { try await restarted.remove(item.id) }
        case "reinstall":
            await #expect(throws: OfficialModuleError.unsafePath) { try await store.install(item.id) }
            await restarted.prepare()
        default:
            await restarted.prepare()
        }
        #expect(await !restarted.permitsStart(item.id))
        #expect(await restarted.permitsStart(other.id))
        #expect(try fixture.stagingDirectories().isEmpty)
        try #require((try? Data(contentsOf: unexpected)) == bytes)
        let saved = fixture.userData.appendingPathComponent("saved")
        try fm.moveItem(at: location, to: saved)
        if action == "remove" { try await restarted.remove(item.id) }
        try await restarted.install(item.id)
        #expect(await restarted.permitsStart(item.id))
        #expect(try Data(contentsOf: folder ? saved.appendingPathComponent("notes.txt") : saved) == bytes)
    }

    @Test(arguments: ["remove", "reinstall", "startup"], [false, true])
    func anInstalledBundleDoesNotAuthorizeDeletingUnrelatedSiblings(_ action: String, folder: Bool) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let item = fixture.music, store = fixture.store()
        await store.prepare()
        try #require(await store.permitsStart(item.id))
        let location = fixture.container(item)
        let parent = folder ? location.appendingPathComponent("personal") : location
        if folder { try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false) }
        let file = parent.appendingPathComponent("notes.txt")
        let bytes = Data("保留同级资料".utf8)
        try bytes.write(to: file)

        switch action {
        case "remove":
            await #expect(throws: OfficialModuleError.unsafePath) { try await store.remove(item.id) }
            #expect(store.pendingCleanup.contains(item.id))
            #expect(await !store.permitsStart(item.id))
        case "reinstall":
            await #expect(throws: OfficialModuleError.unsafePath) { try await store.install(item.id) }
            #expect(await store.permitsStart(item.id))
        default:
            // A mismatched receipt triggers a real bundled refresh at startup.
            var stale = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.receipt(item))) as? [String: Any])
            stale["archiveSHA256"] = String(repeating: "0", count: 64)
            try JSONSerialization.data(withJSONObject: stale).write(to: fixture.receipt(item), options: .atomic)
            let restarted = fixture.store()
            await restarted.prepare()
            #expect(restarted.state(item.id) == .failed(OfficialModuleError.unsafePath.localizedDescription))
        }
        #expect(try Data(contentsOf: file) == bytes)
        #expect(try Data(contentsOf: fixture.payload(item)) == fixture.archiveBytes)
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test(arguments: ["bundle-only", "receipt-only", "empty"])
    func partialInstallationCanStillBeRepairedAndRemoved(_ remains: String) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let store = fixture.store()
        let item = fixture.music
        await store.prepare()
        for repair in [true, false] {
            try #require(store.isInstalled(item.id))
            if remains != "bundle-only" { try FileManager.default.removeItem(at: fixture.installed(item)) }
            if remains != "receipt-only" { try FileManager.default.removeItem(at: fixture.receipt(item)) }
            if repair {
                try await store.install(item.id)
                #expect(await store.permitsStart(item.id))
            } else {
                try await store.remove(item.id)
                #expect(!FileManager.default.fileExists(atPath: fixture.container(item).path))
                #expect(!store.pendingCleanup.contains(item.id))
            }
        }
    }

    @Test func successfulReinstallReplacesTheContainerAndCleansOldStaging() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let store = fixture.store()
        await store.prepare()
        let stale = fixture.container(fixture.music).appendingPathComponent(".DS_Store")
        try Data("belongs to previous container".utf8).write(to: stale)

        try await store.install(BuiltinCatalog.lyrics)

        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(try Data(contentsOf: fixture.payload(fixture.music)) == fixture.archiveBytes)
        #expect(try fixture.stagingDirectories().isEmpty)
        #expect(try fixture.downloadsRemaining().isEmpty)
    }

    @Test(arguments: ["root", "Installed", "module"])
    func symlinkedInstallationDirectoriesNeverTouchTheirTargets(component: String) async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let sentinel = fixture.userData.appendingPathComponent("do-not-touch.txt")
        let saved = Data("existing user data".utf8)
        try saved.write(to: sentinel)
        let link: URL
        switch component {
        case "root": link = fixture.root
        case "Installed": link = fixture.root.appendingPathComponent("Installed")
        default: link = fixture.container(fixture.music)
        }
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.userData)
        let store = fixture.store()

        await #expect(throws: OfficialModuleError.self) { try await store.install(BuiltinCatalog.lyrics) }
        await #expect(throws: OfficialModuleError.self) { try await store.remove(BuiltinCatalog.lyrics) }

        #expect(try Data(contentsOf: sentinel) == saved)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.userData.path) == ["do-not-touch.txt"])
        #expect(!(await store.permitsStart(BuiltinCatalog.lyrics)))
    }

    @Test func downloadedArchiveSymlinkIsRefusedWithoutDeletingItsTarget() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let probe = ModuleInstallProbe()
        let store = fixture.store(fetch: { _ in
            let link = fixture.downloads.appendingPathComponent(UUID().uuidString + ".zip")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.seed(fixture.music))
            return link
        }, extract: { _, _, _ in probe.extracted() })

        await #expect(throws: OfficialModuleError.self) { try await store.install(BuiltinCatalog.screenshots) }

        #expect(probe.extractions == 0)
        #expect(try Data(contentsOf: fixture.seed(fixture.music)) == fixture.archiveBytes)
        #expect(try fixture.downloadsRemaining().isEmpty)
        #expect(!store.isInstalled(BuiltinCatalog.screenshots))
    }

    @Test func resourceSymlinkOutsideThePackageIsRefused() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let store = fixture.store(extract: { archive, staging, item in
            try ModuleInstallFixture.extractValidBundle(archive, staging, item)
            let link = staging.appendingPathComponent(item.bundleName + "/Contents/Resources/escape")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.userData)
        })

        await #expect(throws: OfficialModuleError.self) { try await store.install(BuiltinCatalog.lyrics) }

        #expect(!store.isInstalled(BuiltinCatalog.lyrics))
        #expect(try fixture.stagingDirectories().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.installed(fixture.music).path))
    }

    @Test func extractedBundleItselfCannotBeAnExternalSymlink() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        try ModuleInstallFixture.extractValidBundle(fixture.seed(fixture.music), fixture.userData, fixture.music)
        let external = fixture.userData.appendingPathComponent(fixture.music.bundleName)
        let store = fixture.store(extract: { _, staging, item in
            try FileManager.default.createSymbolicLink(at: staging.appendingPathComponent(item.bundleName), withDestinationURL: external)
        })

        await #expect(throws: OfficialModuleError.self) { try await store.install(BuiltinCatalog.lyrics) }

        #expect(!store.isInstalled(BuiltinCatalog.lyrics))
        #expect(!FileManager.default.fileExists(atPath: fixture.container(fixture.music).path))
        #expect(FileManager.default.fileExists(atPath: external.path))
        #expect(try fixture.stagingDirectories().isEmpty)
    }

    @Test func legitimateFrameworkSymlinksStayInsideTheInstalledPackage() async throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let store = fixture.store(extract: { archive, staging, item in
            try ModuleInstallFixture.extractValidBundle(archive, staging, item)
            let framework = staging.appendingPathComponent(item.bundleName + "/Contents/Resources/MediaRemote/MediaRemoteAdapter.framework")
            let binary = framework.appendingPathComponent("MediaRemoteAdapter")
            let version = framework.appendingPathComponent("Versions/A")
            try FileManager.default.createDirectory(at: version, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: binary, to: version.appendingPathComponent("MediaRemoteAdapter"))
            try FileManager.default.createSymbolicLink(atPath: framework.appendingPathComponent("Versions/Current").path, withDestinationPath: "A")
            try FileManager.default.createSymbolicLink(atPath: binary.path, withDestinationPath: "Versions/Current/MediaRemoteAdapter")
        })

        try await store.install(BuiltinCatalog.lyrics)

        #expect((await store.permitsStart(BuiltinCatalog.lyrics)))
        let resources = try #require(store.resources(for: BuiltinCatalog.lyrics))
        let binary = resources.appendingPathComponent("MediaRemote/MediaRemoteAdapter.framework/MediaRemoteAdapter")
        #expect(try binary.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
        #expect(binary.resolvingSymlinksInPath().path.hasPrefix(fixture.installed(fixture.music).resolvingSymlinksInPath().path + "/"))
    }

    @Test(arguments: ["LyricTile.nearmodule/../../escape.txt", "../escape.txt", "/absolute.txt", "Other.nearmodule/file", "LyricTile.nearmodule/..\\escape.txt"])
    func realZipListingRejectsPathsOutsideTheExpectedBundle(entry: String) throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let archive = fixture.downloads.appendingPathComponent("malformed.zip")
        try ModuleInstallFixture.zip(entry: entry, payload: Data("untrusted".utf8)).write(to: archive)
        let destination = fixture.base.appendingPathComponent("Unpacked")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        #expect(throws: OfficialModuleError.self) { try OfficialModuleStore.unpack(archive, destination, fixture.music) }

        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: fixture.base.appendingPathComponent("escape.txt").path))
    }

    @Test func realZipExtractorAcceptsARegularFileInTheExpectedBundle() throws {
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let archive = fixture.downloads.appendingPathComponent("valid.zip")
        let entry = fixture.music.bundleName + "/Contents/Resources/source.txt"
        let payload = Data("ordinary package resource".utf8)
        try ModuleInstallFixture.zip(entry: entry, payload: payload).write(to: archive)
        let destination = fixture.base.appendingPathComponent("Unpacked")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        try OfficialModuleStore.unpack(archive, destination, fixture.music)

        #expect(try Data(contentsOf: destination.appendingPathComponent(entry)) == payload)
    }

    @Test(arguments: [404, 410])
    func missingPublishedPackageIsNotReportedAsTheUsersNetwork(status: Int) throws {
        let response = try #require(HTTPURLResponse(url: URL(string: "https://github.com/package.zip")!,
                                                   statusCode: status, httpVersion: nil, headerFields: nil))
        #expect(throws: OfficialModuleError.notPublished) { try OfficialModuleStore.validateDownloadResponse(response) }
    }

    @Test func serverFailureAndSuccessfulSecureResponseStayDistinct() throws {
        let url = URL(string: "https://release-assets.githubusercontent.com/package.zip")!
        let failed = try #require(HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil))
        #expect(throws: OfficialModuleError.serverUnavailable) { try OfficialModuleStore.validateDownloadResponse(failed) }
        let valid = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        try OfficialModuleStore.validateDownloadResponse(valid)
        let insecure = try #require(HTTPURLResponse(url: URL(string: "http://example.test/package.zip")!,
                                                   statusCode: 200, httpVersion: nil, headerFields: nil))
        #expect(throws: OfficialModuleError.unavailable) { try OfficialModuleStore.validateDownloadResponse(insecure) }
    }
}

/// Use original signed release assets. Only an installation
/// receipt is synthesized. No module is loaded and the ZIP is never changed.
@MainActor
struct SignedRiftletUpgradeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_132"] != nil))
    func signed132CanStartOfflineAndAChangedResourceCannot() async throws {
        try await verifyOfflineUpgrade(from: 132)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_133"] != nil))
    func signed133CanStartOfflineAndAChangedResourceCannot() async throws {
        try await verifyOfflineUpgrade(from: 133)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_134"] != nil))
    func signed134CanStartOfflineAndAChangedResourceCannot() async throws {
        try await verifyOfflineUpgrade(from: 134)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_136"] != nil))
    func signed136CanStartOfflineAndAChangedResourceCannot() async throws {
        try await verifyOfflineUpgrade(from: 136)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_139"] != nil))
    func signed139CanStartOfflineAndAChangedResourceCannot() async throws {
        try await verifyOfflineUpgrade(from: 139)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_139"] != nil))
    func signed139PartialRemovalSurvivesASecondFailureAndOfflineRestart() async throws {
        try await verifyOfflineUpgrade(from: 139, interruptRemoval: true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_140"] != nil))
    func signed140CanStartOfflineAndAChangedResourceCannot() async throws {
        try await verifyOfflineUpgrade(from: 140)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_140"] != nil))
    func signed140PartialRemovalSurvivesASecondFailureAndOfflineRestart() async throws {
        try await verifyOfflineUpgrade(from: 140, interruptRemoval: true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_141"] != nil))
    func signed141CanStartOfflineOnASynthetic142CatalogueAndAChangedResourceCannot() async throws {
        // The catalogue is a test fixture for the following build. The
        // historical bundle's real Developer ID seal is never rewritten.
        try await verifyOfflineUpgrade(from: 141, hostBuild: max(142, PublicReleasePreset.build))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_143"] != nil))
    func signed143CanStartOfflineAndAChangedResourceCannot() async throws {
        try await verifyOfflineUpgrade(from: 143)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_143"] != nil))
    func signed143PartialRemovalSurvivesASecondFailureAndOfflineRestart() async throws {
        try await verifyOfflineUpgrade(from: 143, interruptRemoval: true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_145"] != nil))
    func signed145CanStartOfflineAndAChangedResourceCannot() async throws {
        try await verifyOfflineUpgrade(from: 145)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_145"] != nil))
    func signed145PartialRemovalSurvivesASecondFailureAndOfflineRestart() async throws {
        try await verifyOfflineUpgrade(from: 145, interruptRemoval: true)
    }

    private func verifyOfflineUpgrade(from previousBuild: Int, interruptRemoval: Bool = false,
                                      hostBuild: Int = PublicReleasePreset.build) async throws {
        let version = ModuleInstallFixture.publishedVersion(previousBuild)
        let path = try #require(ProcessInfo.processInfo.environment["NEARPANE_SIGNED_RIFTLET_\(previousBuild)"])
        let zip = URL(fileURLWithPath: path)
        let data = try Data(contentsOf: zip)
        let expectedSize: Int64? = ModuleInstallFixture.recentArchiveSizes[previousBuild]
        try #require(Int64(data.count) == expectedSize)
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        try #require(sha == ModuleInstallFixture.publishedSHA(previousBuild))
        let fixture = try ModuleInstallFixture()
        defer { fixture.remove() }
        let item = fixture.riftlet
        let directory = fixture.container(item)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try OfficialModuleStore.unpack(zip, directory, item)
        let receipt: [String: Any] = ["format": 1, "id": item.id, "archiveSHA256": sha,
                                      "version": version, "installedAt": Date().timeIntervalSinceReferenceDate]
        try JSONSerialization.data(withJSONObject: receipt).write(to: fixture.receipt(item))
        let originalReceipt = try Data(contentsOf: fixture.receipt(item))
        let manifest = fixture.installed(item).appendingPathComponent("Contents/Info.plist")
        let originalManifest = try Data(contentsOf: manifest)
        let personal = fixture.userData.appendingPathComponent("my-file")
        try Data([42]).write(to: personal)
        func reopen() async -> OfficialModuleStore {
            let store = OfficialModuleStore(root: fixture.root, catalog: .init(format: 1, hostBuild: hostBuild,
                modules: fixture.artifacts(for: hostBuild)), hostBuild: hostBuild, fetch: { _ in
                    Issue.record("An offline upgrade attempted a download")
                    throw OfficialModuleError.unavailable
                })
            await store.prepare()
            return store
        }
        let store = await reopen()
        try #require(store.state(item.id) == .installed(version: version))
        try #require(await store.permitsStart(item.id))
        #expect(try Data(contentsOf: fixture.receipt(item)) == originalReceipt)
        #expect(try Data(contentsOf: manifest) == originalManifest)
        #expect(store.resources(for: item.id) == fixture.installed(item).appendingPathComponent("Contents/Resources", isDirectory: true))
        let resource = fixture.installed(item).appendingPathComponent("Contents/Resources/Upstream/riftlet/source.json")
        let original = try Data(contentsOf: resource)
        try (original + Data([0x20])).write(to: resource, options: .atomic)
        #expect(await !store.permitsStart(item.id))
        #expect(store.state(item.id) == .failed(OfficialModuleError.signature.localizedDescription))
        try original.write(to: resource, options: .atomic)
        let restored = await reopen()
        try #require(await restored.permitsStart(item.id))
        #expect(try Data(contentsOf: fixture.receipt(item)) == originalReceipt)
        #expect(try Data(contentsOf: manifest) == originalManifest)
        if interruptRemoval {
            // Restart with a real signed payload still on disk, after removal
            // intent is durable but only the receipt has been deleted.
            try Data("removed\n".utf8).write(to: fixture.tombstone(item), options: .atomic)
            try FileManager.default.removeItem(at: fixture.receipt(item))
            let interrupted = await reopen()
            try #require(interrupted.pendingCleanup.contains(item.id))
            #expect(interrupted.state(item.id) == .notInstalled)
            #expect(await !interrupted.permitsStart(item.id))
            #expect(try Data(contentsOf: manifest) == originalManifest)
            // Deny cleanup only in this temporary installation directory.
            let parent = directory.deletingLastPathComponent()
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path) }
            await #expect(throws: (any Error).self) { try await interrupted.remove(item.id) }
            #expect(interrupted.pendingCleanup.contains(item.id))
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
            let retry = await reopen()
            #expect(retry.pendingCleanup.contains(item.id))
            #expect(await !retry.permitsStart(item.id))
            #expect(try Data(contentsOf: personal) == Data([42]))
            try await retry.remove(item.id)
        } else {
            try await restored.remove(item.id)
        }
        let removed = await reopen()
        #expect(!removed.pendingCleanup.contains(item.id))
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(removed.state(item.id) == .notInstalled)
        #expect(await !removed.permitsStart(item.id))
        #expect(try Data(contentsOf: personal) == Data([42]))
    }
}

private struct ModuleInstallFixture: Sendable {
    static let recentArchiveSizes: [Int: Int64] = [123: 284_777, 127: 284_774, 129: 284_769, 130: 284_765, 131: 284_765, 132: 284_766, 133: 284_775, 134: 284_770, 136: 284_772, 139: 284_773, 140: 284_769, 141: 284_775, 143: 284_773, 145: 284_771]
    static let publishedBuilds = [101, 103, 105, 107, 113, 115, 116, 118, 120] + recentArchiveSizes.keys.sorted()
    static let published101SHA = "03d46495c9c2e58c6b4443b7cf120e095f671c2dc724aaad1fa307cdd5af3c81"
    static let published103SHA = "9c975413786db66ebba675ee88539d817adf2e185e388995aa19d7701c76d464"
    static let published105SHA = "d589fc39f477cc23892131265f8b6132c6bebdfadbaabe292d0f4564fc97db44"
    static func publishedSHA(_ build: Int) -> String {
        switch build {
        case 101: published101SHA
        case 103: published103SHA
        case 105: published105SHA
        case 107: "2f4da6c07785fa8da0b0d15ae32eb18fb26fd291f88d4ca89ebe63f6c4c2ef11"
        case 113: "3924d1ede69820000a7eecdc2816c9fb1e176dcc2d78d04bb73a55954e8dc6a5"
        case 115: "daa309f24649975132dfb73f047e83bca047549010cb8085c459b1d30b6cc0e4"
        case 116: "0d4072802a1a62f574b1a3cd194f1dc0caf286fb13cf0c8cb810ebf8b6f85f44"
        case 118: "aca00022c0b18541c9bd2e84691261bab70c081f08f6db61d91de782d0ec11b1"
        case 120: "cddf5a25afa79e88db4a72a7267119aba05b450c3f5f51690b16f31b422ef67a"
        case 123: "c5bf0f9d377becb5fcfe3c67a123950d3c36655c34c935d61b4c52c83c4330a9"
        case 127: "edb947f19ca44ce592efc7e48da8a6b02f5e7acfd80c80e9fd51d3c6d3fdedc9"
        case 129: "6aba7ad8819d4a586bae8634888a84b120a8951cda8e78d138f0f8d482a6e55b"
        case 130: "6050049b5cd0cd438c289587f99a7ba4a499c699adb6db6443cc83180f6d4a41"
        case 131: "3683e9de32a8929d7914c26965accc8583e93348e981f513aaad183766af3735"
        case 132: "8fa6e43931b4d9adc4cb2c35a9cf89b6b08577d2c8158a91907bb03095ffb93f"
        case 133: "81f47636a61967915bb50ea6e9e4f213fe40b615018539356a5d761dc924abdf"
        case 139: "0771db1bb224cad211c15e51718a7a651a39d46a22b5885585e4db18409c62d1"
        case 140: "d646bab0c6ff980e404920460b4038eff90bbdd648e154a2d08f937e54864be8"
        case 141: "e63eba51f948a73df7af9ea57317dbb2e1f8af90d022885fca8dda519322dd4f"
        case 143: "865bb7753075a7b8239b837b28acd9db2521b6f36904c3040d897aa5347572db"
        case 145: "f7d0622d0b341983d0930287529d43fb3dc2fcfe21b77c0dfc4e816f0859ed07"
        case 136: "335945430b768a7eaa5ec367c40d944e55407db9589ec850ad62baae5630ae5b"
        case 134: "98124a697da4c1c2e450fe5e11f7407acb9d4cfb33afc0022b4f93c1b6fcf142"
        default: preconditionFailure("Unknown release archive")
        }
    }
    static func publishedVersion(_ build: Int) -> String {
        switch build {
        case 101: "0.0.0"
        case 103, 105: "0.0.1"
        case 107: "0.0.2"
        case 113, 115, 116, 118: "0.0.3"
        case 120: "0.0.4"
        case 123: "0.0.5"
        case 127: "0.0.7"
        case 129: "0.0.9"
        case 130: "0.0.10"
        case 131: "0.0.11"
        case 132: "0.0.12"
        case 133: "0.0.13"
        case 139: "0.0.18"
        case 140: "0.0.19"
        case 141: "0.0.20"
        case 143: "0.0.21"
        case 145: "0.0.22"
        case 136: "0.0.15"
        case 134: "0.0.14"
        default: preconditionFailure("Unknown release version")
        }
    }
    let base: URL
    let root: URL
    let bundled: URL
    let downloads: URL
    let userData: URL
    let archiveBytes: Data
    let music: OfficialModuleArtifact
    let riftlet: OfficialModuleArtifact

    init() throws {
        // Foundation preserves macOS's /var alias. Canonicalize only this
        // trusted system temp directory, before creating controlled test paths.
        guard let directory = realpath(FileManager.default.temporaryDirectory.path, nil) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { free(directory) }
        base = URL(fileURLWithPath: String(cString: directory), isDirectory: true)
            .appendingPathComponent("NearpaneOfficialModulesTests-" + UUID().uuidString)
        root = base.appendingPathComponent("Nearpane/Modules")
        bundled = base.appendingPathComponent("BundledModules")
        downloads = base.appendingPathComponent("Downloads")
        userData = base.appendingPathComponent("Nearpane/UserData")
        let bytes = Data("Authenticated fixture archive bytes; extraction is injected.\n".utf8)
        archiveBytes = bytes
        let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        func artifact(music: Bool) -> OfficialModuleArtifact {
            let name = music ? "LyricTile" : "Riftlet"
            let slug = music ? "lyrics" : "riftlet"
            let archive = "Nearpane-\(PublicReleasePreset.version)-\(PublicReleasePreset.build)-\(slug).zip"
            let releaseTag = "nearpane-modules-\(PublicReleasePreset.version)-\(PublicReleasePreset.build)"
            return .init(id: music ? BuiltinCatalog.lyrics : BuiltinCatalog.screenshots,
                         bundleIdentifier: "com.holdsnow.nearpane.module." + slug,
                         version: PublicReleasePreset.version, bundleName: name + ".nearmodule", archiveName: archive,
                         sha256: sha, byteCount: Int64(bytes.count),
                         url: URL(string: "https://github.com/haohongfei2001-png/nearpane/releases/download/" + releaseTag + "/" + archive)!,
                         teamID: PublicReleasePreset.teamID, minimumHostBuild: PublicReleasePreset.build,
                         maximumHostBuild: PublicReleasePreset.build, preinstalled: true)
        }
        music = artifact(music: true)
        riftlet = artifact(music: false)
        for directory in [bundled, downloads, userData] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try archiveBytes.write(to: bundled.appendingPathComponent(music.archiveName))
    }

    // Construct a synthetic future Host's sealed catalogue without changing
    // PublicReleasePreset or any published release. Old signed bounds remain
    // the exact values from the installed receipt and manifest.
    func artifacts(for hostBuild: Int) -> [OfficialModuleArtifact] {
        [music, riftlet].map { item in
            let slug = item.id == BuiltinCatalog.lyrics ? "lyrics" : "riftlet"
            let version = PublicReleasePreset.version
            let archive = "Nearpane-\(version)-\(hostBuild)-\(slug).zip"
            let tag = "nearpane-modules-\(version)-\(hostBuild)"
            return OfficialModuleArtifact(id: item.id, bundleIdentifier: item.bundleIdentifier,
                version: version, bundleName: item.bundleName, archiveName: archive,
                sha256: item.sha256, byteCount: item.byteCount,
                url: URL(string: "https://github.com/haohongfei2001-png/nearpane/releases/download/" + tag + "/" + archive)!,
                teamID: item.teamID, minimumHostBuild: hostBuild, maximumHostBuild: hostBuild,
                preinstalled: item.preinstalled)
        }
    }

    @MainActor func store(
        signature: @escaping @Sendable (URL, OfficialModuleArtifact) throws -> Void = { _, _ in },
        fetch: (@Sendable (URL) async throws -> URL)? = nil,
        extract: @escaping @Sendable (URL, URL, OfficialModuleArtifact) throws -> Void = ModuleInstallFixture.extractValidBundle
    ) -> OfficialModuleStore {
        OfficialModuleStore(root: root, catalog: .init(format: 1, hostBuild: PublicReleasePreset.build, modules: [music, riftlet]),
                            hostBuild: PublicReleasePreset.build, bundledDirectory: bundled, verifySignature: signature,
                            fetch: fetch ?? { [self] url in try self.download(for: url) }, extract: extract)
    }

    func remove() { try? FileManager.default.removeItem(at: base) }
    func seed(_ item: OfficialModuleArtifact) -> URL { bundled.appendingPathComponent(item.archiveName) }
    func container(_ item: OfficialModuleArtifact) -> URL { root.appendingPathComponent("Installed/" + item.id) }
    func installed(_ item: OfficialModuleArtifact) -> URL { container(item).appendingPathComponent(item.bundleName) }
    func receipt(_ item: OfficialModuleArtifact) -> URL { container(item).appendingPathComponent("install-receipt.json") }
    func payload(_ item: OfficialModuleArtifact) -> URL { installed(item).appendingPathComponent("Contents/Resources/payload.bin") }
    func tombstone(_ item: OfficialModuleArtifact) -> URL { root.appendingPathComponent(item.id + ".removed") }
    func downloadsRemaining() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: downloads.path) }
    func stagingDirectories() throws -> [String] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".install-") }
    }
    func download(for url: URL) throws -> URL { try download(bytes: archiveBytes) }
    func download(bytes: Data) throws -> URL {
        let file = downloads.appendingPathComponent(UUID().uuidString + ".zip")
        try bytes.write(to: file, options: .withoutOverwriting)
        return file
    }

    /// Signature verification remains injected; this models each published
    /// identity for upgrade routing, not a real signed release artifact.
    func markRiftletAsPublished(_ build: Int, sha: String? = nil, version: String? = nil) throws {
        try #require(Self.publishedBuilds.contains(build))
        let sha = sha ?? Self.publishedSHA(build)
        let version = version ?? Self.publishedVersion(build)
        var saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: receipt(riftlet))) as? [String: Any])
        saved["archiveSHA256"] = sha; saved["version"] = version
        try JSONSerialization.data(withJSONObject: saved).write(to: receipt(riftlet), options: .atomic)
        let info = installed(riftlet).appendingPathComponent("Contents/Info.plist")
        var manifest = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any])
        manifest["CFBundleShortVersionString"] = version
        manifest["CFBundleVersion"] = String(build)
        manifest["NearpaneMinimumHostBuild"] = build
        manifest["NearpaneMaximumHostBuild"] = build
        try PropertyListSerialization.data(fromPropertyList: manifest, format: .xml, options: 0).write(to: info, options: .atomic)
    }

    static func extractValidBundle(_ archive: URL, _ staging: URL, _ item: OfficialModuleArtifact) throws {
        let contents = staging.appendingPathComponent(item.bundleName + "/Contents")
        let resources = contents.appendingPathComponent("Resources")
        let required = resources.appendingPathComponent(item.id == BuiltinCatalog.lyrics
            ? "MediaRemote/MediaRemoteAdapter.framework/MediaRemoteAdapter" : "Riftlet_RiftletAdapters.bundle/marker")
        try FileManager.default.createDirectory(at: required.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("test resource".utf8).write(to: required)
        try Data(contentsOf: archive).write(to: resources.appendingPathComponent("payload.bin"))
        let info: [String: Any] = ["CFBundleIdentifier": item.bundleIdentifier, "CFBundleShortVersionString": item.version,
            "CFBundleVersion": String(item.minimumHostBuild), "NearpaneModuleID": item.id,
            "NearpaneMinimumHostBuild": item.minimumHostBuild, "NearpaneMaximumHostBuild": item.maximumHostBuild]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
    }

    /// A real, single-entry uncompressed ZIP; no Python or third-party archiver dependency.
    static func zip(entry: String, payload: Data) -> Data {
        let name = Data(entry.utf8)
        var crc: UInt32 = 0xffff_ffff
        for byte in payload {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb8_8320 : 0) }
        }
        crc ^= 0xffff_ffff
        func words(_ fields: [(UInt32, Int)]) -> Data {
            Data(fields.flatMap { value, size in (0..<size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
        }
        let size = UInt32(payload.count), length = UInt32(name.count)
        var local = words([(0x0403_4b50, 4), (20, 2), (0, 2), (0, 2), (0, 2), (0, 2), (crc, 4), (size, 4), (size, 4), (length, 2), (0, 2)])
        local.append(name); local.append(payload)
        var central = words([(0x0201_4b50, 4), (20, 2), (20, 2), (0, 2), (0, 2), (0, 2), (0, 2), (crc, 4), (size, 4), (size, 4), (length, 2), (0, 2), (0, 2), (0, 2), (0, 2), (0, 4), (0, 4)])
        central.append(name)
        let end = words([(0x0605_4b50, 4), (0, 2), (0, 2), (1, 2), (1, 2), (UInt32(central.count), 4), (UInt32(local.count), 4), (0, 2)])
        local.append(central); local.append(end)
        return local
    }
}

private final class ModuleInstallProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var fetchCount = 0
    private var extractionCount = 0
    private var reject = false
    var fetches: Int { lock.withLock { fetchCount } }
    var extractions: Int { lock.withLock { extractionCount } }
    var rejectStaging: Bool { lock.withLock { reject } }
    func fetched() { lock.withLock { fetchCount += 1 } }
    func extracted() { lock.withLock { extractionCount += 1 } }
    func rejectNewSignatures() { lock.withLock { reject = true } }
}
