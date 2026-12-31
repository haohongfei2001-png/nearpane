import CryptoKit
import Foundation
import Testing
@testable import NearpaneCore

struct BundledAutomationTests {
    @Test func missingMetadataNeverSearchesInstalledInterpreters() {
        #expect(throws: (any Error).self) { try BundledAutomation.executable(in: Bundle(for: NSObject.self)) }
    }

    @Test func incompleteOrUnverifiedBundleIsRefused() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = root.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "org.nearpane.test.runtime", "CFBundleName": "Runtime",
                                  "CFBundlePackageType": "APPL", "NearpaneAutomationSHA256": ["Helpers/NearpaneAutomation": "bad"]]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let bundle = try #require(Bundle(url: root))
        #expect(throws: (any Error).self) { try BundledAutomation.executable(in: bundle) }
    }

    @Test func changedOrLinkedResourceIsRefusedBeforeStartingTheHelper() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
        defer { try? fm.removeItem(at: root) }
        let contents = root.appendingPathComponent("Contents")
        let helper = "Helpers/NearpaneAutomation", script = "Resources/WorkRect/window-management.py"
        let resources = [helper, script, "Resources/Automation/stdlib.zip",
                         "Resources/Profile/profile-migration.py", "Resources/Profile/profile_domains.py"]
        var hashes = [String: String]()
        for item in resources {
            let url = contents.appendingPathComponent(item)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if item == helper {
                try fm.copyItem(at: #require(Bundle.main.executableURL), to: url)
            } else {
                try Data(item.utf8).write(to: url)
            }
            hashes[item] = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        }
        let info: [String: Any] = ["CFBundleIdentifier": "org.nearpane.test.integrity",
                                  "CFBundlePackageType": "APPL", "NearpaneAutomationSHA256": hashes]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let bundle = try #require(Bundle(url: root))
        #expect(try BundledAutomation.executable(in: bundle).lastPathComponent == "NearpaneAutomation")
        let original = contents.appendingPathComponent(script)
        let sibling = root.appendingPathComponent("identical.py")
        try fm.moveItem(at: original, to: sibling)
        try Data("changed".utf8).write(to: original)
        #expect(throws: BundledAutomation.Missing.self) { try BundledAutomation.executable(in: bundle) }
        try fm.removeItem(at: original)
        try fm.createSymbolicLink(at: original, withDestinationURL: sibling)
        #expect(throws: BundledAutomation.Missing.self) { try BundledAutomation.executable(in: bundle) }
    }
}
