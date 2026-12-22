import Foundation
import Testing
import NearpaneCore
@testable import NearpaneHost

@MainActor struct PortableSettingsTests {
    @Test(arguments: ["legacy", "Europe/Paris", "cleared"])
    func independentRestoreHonorsClockPrecedence(_ kind: String) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("original/Nearpane")
        let file = root.appendingPathComponent("host-configuration.json")
        let clock = root.appendingPathComponent("clock-time-zone.v1.json")
        var original = HostConfiguration()
        original.clockTimeZoneID = "Asia/Shanghai"
        try await FileConfigurationStore(url: file).save(original)
        if kind != "legacy" {
            var current = original
            current.clockTimeZoneID = kind == "cleared" ? nil : kind
            try await FileConfigurationStore(url: file, activeProfile: true).saveClock(current)
        }
        try Data("private".utf8).write(to: root.appendingPathComponent("clock-recovery-1-2"))
        let archive = PersonalArchive(root: root)
        let backup = try archive.backup(to: base)
        let target = base.appendingPathComponent("another-machine")
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        let copy = try archive.recover(backup, to: target)
        let restored = copy.appendingPathComponent("Nearpane")
        #expect(!fm.fileExists(atPath: restored.appendingPathComponent("clock-recovery-1-2").path))
        #expect(fm.fileExists(atPath: restored.appendingPathComponent(clock.lastPathComponent).path) == (kind != "legacy"))
        let store = FileConfigurationStore(url: restored.appendingPathComponent(file.lastPathComponent), activeProfile: true)
        let read = try await store.load()
        #expect(read.clockTimeZoneID == (kind == "legacy" ? "Asia/Shanghai" : kind == "cleared" ? nil : kind))
        #expect(!store.clockNeedsAttention)
        #expect(fm.fileExists(atPath: clock.path) == (kind != "legacy"))
    }
}
