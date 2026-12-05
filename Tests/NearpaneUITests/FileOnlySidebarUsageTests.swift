#if canImport(NearpaneTray)
import Foundation
import Testing
import NearpaneCore
@testable import NearpaneTray
@testable import NearpaneUI

/// Real file import and reopened storage through the unified modules. This
/// exercises the drop handler's import path, without synthesizing a Finder drag.
@MainActor struct FileOnlySidebarUsageTests {
    @Test func fileOnlyTrayGetsContentPriorityAndReopeningReadsTheOriginalFile() async throws {
        let session = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let support = session.appendingPathComponent("Nearpane", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: session) }
        let source = session.appendingPathComponent("sample.txt")
        let bytes = Data(UUID().uuidString.utf8)
        try bytes.write(to: source)
        let modules = EmbeddedModules(support: support, testSession: session)
        try modules.tray.start()
        defer { modules.tray.stop() }
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.screenshots) == 5)
        await modules.tray.importFiles([source])
        let saved = try #require(modules.tray.files.first, "Import state: \(modules.tray.issue ?? "no issue")")
        #expect(modules.tray.rows.isEmpty && !modules.tray.sidebarInUse)
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.screenshots) == 2)
        #expect(modules.tray.slots.contains(.file(saved.id)))
        #expect(try Data(contentsOf: saved.url) == bytes)
        modules.tray.stop()
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.screenshots) == 5)
        try modules.tray.start()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while modules.tray.files.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(modules.tray.files.map(\.id) == [saved.id] && modules.tray.rows.isEmpty)
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.screenshots) == 2)
        #expect(try Data(contentsOf: saved.url) == bytes)
    }
}
#endif
