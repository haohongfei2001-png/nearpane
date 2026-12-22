#if NEARPANE_LEGACY_FILES && canImport(NearpaneTray)
import Foundation
import Testing
import NearpaneCore
@testable import NearpaneTray
@testable import NearpaneUI

/// Real file import and reopened storage through the independent file board. This
/// exercises the drop handler's import path, without synthesizing a Finder drag.
@MainActor struct FileOnlySidebarUsageTests {
    @Test func filesGetTheirOwnContentPriorityAndReopeningReadsTheOriginalFile() async throws {
        let session = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let support = session.appendingPathComponent("Nearpane", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: session) }
        let source = session.appendingPathComponent("sample.txt")
        let bytes = Data(UUID().uuidString.utf8)
        try bytes.write(to: source)
        let modules = EmbeddedModules(support: support, testSession: session)
        try modules.fileTray.start()
        defer { modules.fileTray.stop() }
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.screenshots) == 5)
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.files) == 5)
        await modules.fileTray.importFiles([source])
        let saved = try #require(modules.fileTray.files.first, "Import state: \(modules.fileTray.issue ?? "no issue")")
        #expect(!modules.tray.active && modules.tray.rows.isEmpty && !modules.tray.sidebarInUse)
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.files) == 2)
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.screenshots) == 5)
        #expect(!modules.tray.slots.contains(.file(saved.id)))
        #expect(try Data(contentsOf: saved.url) == bytes)
        modules.fileTray.stop()
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.files) == 5)
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.screenshots) == 5)
        try modules.fileTray.start()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while modules.fileTray.files.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(modules.fileTray.files.map(\.id) == [saved.id] && modules.tray.rows.isEmpty)
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.files) == 2)
        #expect(modules.sidebarUsage.priority(of: BuiltinCatalog.screenshots) == 5)
        #expect(!modules.tray.active)
        #expect(try Data(contentsOf: saved.url) == bytes)
    }
}
#endif
