import AppKit
@testable import NearpaneUI
import SwiftUI
import Darwin
import Foundation
import Testing
@testable import NearpaneHost

struct ProfileFootprintTests {
    @MainActor @Test(arguments: [510, 850])
    func storageDisclosureLoadsOnDemandAndKeepsTheWindowPassive(width: Int) async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let root = temp.appendingPathComponent("support/Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("host-configuration.json"))
        let modules = EmbeddedModules(support: root, testSession: temp)
        let model = NearpaneDataPanel()
        model.writingModules = modules
        model.configure(root: root) { true }
        let screens = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let frame = CGRect(x: screens.maxX + 1600, y: screens.maxY + 1600, width: CGFloat(width), height: 780)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: model.content(in: panel)
            .frame(width: frame.width, height: frame.height).environment(\.accessibilityEnabled, true))
        defer { model.hide(); panel.close() }
        panel.contentView = host
        panel.orderFront(nil)
        // onAppear reads the backup inventory asynchronously. It must finish
        // before we press the disclosure, without starting a disk usage scan.
        for _ in 0..<300 {
            try #require(!model.measuring && model.diskUsage == nil)
            if !model.busy && !model.transferMessage.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!model.transferMessage.isEmpty && !model.canBackupWritingOnly)
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        try #require(!model.busy && model.diskUsage == nil)
        func press(_ identifier: String) throws {
            var pressed = false
            var trace = Set<String>()
            outer: for y in stride(from: 4, to: 780, by: 8) {
                for x in [33, 43, 65, 100, 155, width - 76, width - 100] {
                    let screen = panel.convertPoint(toScreen: host.convert(CGPoint(x: x, y: y), to: nil))
                    guard let hit = host.accessibilityHitTest(screen) as? NSObject else { continue }
                    func value(_ name: String) -> String? {
                        let action = NSSelectorFromString(name)
                        guard hit.responds(to: action) else { return nil }
                        return hit.perform(action)?.takeUnretainedValue() as? String
                    }
                    let id = value("accessibilityIdentifier") ?? ""
                    let role = value("accessibilityRole") ?? ""
                    trace.insert(role + "/" + id)
                    guard id == identifier else { continue }
                    let press = NSSelectorFromString("accessibilityPerformPress")
                    guard hit.responds(to: press) else { continue }
                    typealias Press = @convention(c) (AnyObject, Selector) -> Bool
                    if unsafeBitCast(hit.method(for: press), to: Press.self)(hit, press) {
                        pressed = true
                        break outer
                    }
                }
            }
            try #require(pressed, "Accessible controls \(trace)")
        }
        try press("storage-profile-usage")
        for _ in 0..<150 where model.diskUsage == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.diskUsage?.groups[.other]?.count == 1)
        let old = temp.appendingPathComponent("from/Nearpane")
        try #require(SidebarNotebook(directory: old).updateContinuousText("过去的内容"))
        let backup = try PersonalArchive(root: old).backup(to: temp)
        let target = temp.appendingPathComponent("selected")
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        model.testPicker = { destination, finish in finish(destination ? target : backup) }
        model.recover()
        for _ in 0..<150 where model.recoveryPreview == nil { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.recoveryPreview != nil)
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        try press("storage-confirm-recovery")
        for _ in 0..<300 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.recoveryPreview == nil && model.transferMessage.contains("已取回独立副本"))
        #expect(try fm.contentsOfDirectory(atPath: target.path).count == 1)
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        try press("storage-review-writing")
        for _ in 0..<300 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.writingPlan?.notes == 1)
        #expect(modules.notebook.continuousText.isEmpty)
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        try press("storage-confirm-writing")
        for _ in 0..<300 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.transferMessage.contains("已加入 1 段笔记"))
        #expect(SidebarNotebook(directory: root).continuousText == "过去的内容")
        #expect(panel.isVisible && !panel.isKeyWindow && !panel.isMainWindow && !screens.intersects(panel.frame))
    }

    @MainActor @Test func storageDetailKeepsTheCompletedBackupAndResetsWithItsProfile() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let root = temp.appendingPathComponent("support/Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("host-configuration.json"))
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.configure(root: root) { true }
        panel.testDestination = temp
        panel.backup()
        for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
        let message = panel.transferMessage
        try #require(message.contains("备份完成"))
        panel.measure()
        for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(panel.diskUsage?.groups[.other]?.count == 1 && panel.transferMessage == message)
        try Data("new".utf8).write(to: root.appendingPathComponent("sidebar-notebook.json"))
        panel.refresh()
        for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(panel.diskUsage?.groups[.notebook]?.count == 1)
        panel.collapseUsage()
        panel.refresh()
        for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(panel.diskUsage == nil)
        panel.hide()
        #expect(panel.diskUsage == nil)
    }

    @MainActor @Test func closingUsageDuringRefreshDoesNotReopenTheRetiredMeasurement() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let root = temp.appendingPathComponent("Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("host-configuration.json"))
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.configure(root: root) { true }
        panel.measure()
        for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
        try #require(panel.diskUsage != nil)
        panel.refresh()
        // The inventory is still useful, but this particular detailed usage
        // view has been explicitly dismissed before it can publish.
        panel.collapseUsage()
        for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!panel.busy && panel.diskUsage == nil)
        panel.measure()
        for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(panel.diskUsage != nil)
    }

    @Test func inventoryUsesBlocksAndOnlyTheSelectedProfileWithoutChangingIt() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let root = dir.appendingPathComponent("Nearpane")
        let files: [(String, ProfileFootprint.Group)] = [
            ("Nearpane/sidebar-notebook.json", .notebook),
            ("Nearpane/Notebook History/本机副本.txt", .history),
            ("Nearpane/Voice/Audio/1/0001.wav", .audio), ("Nearpane/Voice/Saytile.sqlite-wal", .speech),
            ("Nearpane/Modules/Installed/1/a", .modules), ("Nearpane/Modules/.install-2/new", .staging),
            ("Nearpane/Lyrics/test", .music), ("Nearpane/host-configuration.json", .other),
            ("Riftlet/media/image.png", .images), ("Riftlet/files/legacy", .legacy), ("Riftlet/queue.sqlite", .tray)
        ]
        var expected: [ProfileFootprint.Group: Int64] = [:]
        for (path, group) in files {
            let url = dir.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: 32_765).write(to: url)
            if group == .audio {
                let fh = try FileHandle(forWritingTo: url)
                try fh.truncate(atOffset: 100_000_000)
                try fh.close()
            }
            var info = stat()
            try #require(lstat(url.path, &info) == 0)
            expected[group] = info.st_blocks * 512
        }
        try fm.linkItem(at: root.appendingPathComponent("Lyrics/test"), to: root.appendingPathComponent("Lyrics/shared"))
        let outside = dir.appendingPathComponent("other")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 800_000).write(to: outside.appendingPathComponent("foreign"))
        let clean = try ProfileFootprint.read(root: root)
        #expect(!clean.incomplete)
        #expect(clean.groups.mapValues(\.bytes) == expected)
        #expect(clean.total == expected.values.reduce(0, +))
        #expect(clean.groups[.music]?.count == 1)
        let link = root.appendingPathComponent("Voice/Audio/other")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        try #require(mkfifo(root.appendingPathComponent("pipe").path, 0o600) == 0)
        let partial = try ProfileFootprint.read(root: root)
        #expect(partial.incomplete && partial.total == clean.total)
        #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == outside.path)
        #expect(try Data(contentsOf: outside.appendingPathComponent("foreign")).count == 800_000)
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try ProfileFootprint.read(root: root)
        }
        await #expect(throws: CancellationError.self) { _ = try await job.value }
    }
}
