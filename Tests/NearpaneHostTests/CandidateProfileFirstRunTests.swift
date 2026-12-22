import Foundation
import Darwin
import Testing
@testable import NearpaneHost
@testable import NearpaneCore

#if canImport(SaytileKit)
@MainActor struct CandidateProfileFirstRunTests {
    private func emptyHome() throws -> URL {
        // Canonicalize only the trusted system temp base. Foundation can retain
        // /var's system alias; the real factory's SQLite NOFOLLOW reads must not
        // mistake that fixture alias for a redirected profile directory.
        let base = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(base) }
        let root = URL(fileURLWithPath: String(cString: base), isDirectory: true)
            .appendingPathComponent("nearpane-first-profile-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    @Test func missingLibraryAndSupportAreCreatedBeforeAtomicProfilePublication() async throws {
        let fm = FileManager.default, home = try emptyHome()
        defer { try? fm.removeItem(at: home) }
        let library = home.appendingPathComponent("Library")
        let support = library.appendingPathComponent("Application Support")
        #expect(!fm.fileExists(atPath: library.path))
        // Exercise the real profile factory. The test bundle selects its normal
        // development seed; the missing-parent path is shared with the signed
        // public preset and is rechecked by the real first-launch acceptance.
        var first: (ProfileLease, URL)? = try await CandidateProfile.open(in: support)
        let generation = first!.1
        let root = support.appendingPathComponent(CandidateProfile.containerName)
        let initialIndex = try Data(contentsOf: root.appendingPathComponent("profile-index.json"))
        #expect(fm.fileExists(atPath: generation.appendingPathComponent("profile.version").path))
        #expect(try first!.0.activeGeneration().path == generation.path)
        do {
            _ = try await CandidateProfile.open(in: support)
            Issue.record("A second active profile writer must still be rejected.")
        } catch {
            #expect((error as NSError).domain == "Nearpane.Profile")
        }
        first = nil
        let reopened = try await CandidateProfile.open(in: support)
        #expect(reopened.1.path == generation.path)
        #expect(try Data(contentsOf: root.appendingPathComponent("profile-index.json")) == initialIndex)
        #expect(try fm.contentsOfDirectory(atPath: root.appendingPathComponent("generations").path) == [generation.lastPathComponent])
        #expect(try fm.contentsOfDirectory(atPath: support.path) == [CandidateProfile.containerName])
        withExtendedLifetime(reopened.0) {}
    }

    @Test func damagedConfigurationIsPreservedAcrossContentionAndReopen() async throws {
        let home = try emptyHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support")
        var first: (ProfileLease, URL)? = try await CandidateProfile.open(in: support)
        let generation = try #require(first?.1)
        let file = generation.appendingPathComponent("Nearpane/host-configuration.json")
        let bytes = Data("{truncated".utf8)
        try bytes.write(to: file, options: .atomic)
        do {
            _ = try await CandidateProfile.open(in: support)
            Issue.record("A second writer must be refused before loading settings")
        } catch {
            #expect((error as NSError).domain == "Nearpane.Profile")
        }
        #expect(try Data(contentsOf: file) == bytes)
        first = nil
        let reopened = try await CandidateProfile.open(in: support)
        defer { withExtendedLifetime(reopened.0) {} }
        #expect(reopened.1.path == generation.path)
        let host = HostSession(store: FileConfigurationStore(url: file, activeProfile: true))
        await host.start()
        #expect(host.configurationProtected)
        #expect(await host.stopAfterSavingConfiguration())
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test(arguments: ["regular-file", "directory-link", "dangling-link"])
    func invalidLibraryParentsAreRejectedWithoutCreatingATarget(_ kind: String) async throws {
        let fm = FileManager.default, home = try emptyHome()
        defer { try? fm.removeItem(at: home) }
        let library = home.appendingPathComponent("Library")
        let outside = home.appendingPathComponent("outside")
        let marker = Data("existing parent must not be replaced".utf8)
        if kind == "regular-file" {
            try marker.write(to: library)
        } else {
            if kind == "directory-link" { try fm.createDirectory(at: outside, withIntermediateDirectories: false) }
            try fm.createSymbolicLink(at: library, withDestinationURL: outside)
        }
        do {
            _ = try await CandidateProfile.open(in: library.appendingPathComponent("Application Support"))
            Issue.record("A file or symbolic link must not become the profile parent.")
        } catch {}
        #expect(!fm.fileExists(atPath: outside.appendingPathComponent("Application Support").path))
        if kind == "regular-file" { #expect(try Data(contentsOf: library) == marker) }
        if kind == "dangling-link" { #expect(!fm.fileExists(atPath: outside.path)) }
        #expect(try fm.contentsOfDirectory(atPath: home.path).allSatisfy { !$0.hasPrefix(".nearpane-alpha-") })
    }
}
#endif
