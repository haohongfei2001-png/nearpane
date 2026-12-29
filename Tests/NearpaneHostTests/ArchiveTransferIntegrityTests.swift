import CryptoKit
@testable import NearpaneUI
import Foundation
import os
import SQLite3
import Testing
@testable import NearpaneHost
@testable import NearpaneCore

struct ArchiveTransferIntegrityTests {
#if DEBUG
    @MainActor @Test(arguments: ["legacy", "index", "settings", "badWriting"])
    func fullBackupFailureOffersOnlyExplicitVerifiedWritingBackup(_ damage: String) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let live = base.appendingPathComponent("live/Nearpane")
        let target = base.appendingPathComponent("copies")
        let book = SidebarNotebook(directory: live)
        try #require(book.updateContinuousText("保留的笔记"))
        _ = try #require(book.appendTaskBlock(body: "保留的待办"))
        try #require(await book.finishSaving())
        let primary = live.appendingPathComponent("sidebar-notebook.json")
        let tray = base.appendingPathComponent("live/Riftlet")
        try fm.createDirectory(at: tray, withIntermediateDirectories: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        switch damage {
        case "legacy", "badWriting":
            try Data("old file".utf8).write(to: tray.appendingPathComponent("files"))
        case "index":
            try Data("not a database".utf8).write(to: tray.appendingPathComponent("queue.sqlite"))
        default:
            try fm.createSymbolicLink(at: live.appendingPathComponent("host-configuration.json"), withDestinationURL: primary)
        }
        if damage == "badWriting" { try Data("not a notebook".utf8).write(to: primary, options: .atomic) }
        let original = try Data(contentsOf: primary)
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.configure(root: live) { true }
        panel.testDestination = target
        func drain() async throws {
            for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
            try #require(!panel.busy)
        }
        // First action fails as a full backup. Nothing may be silently
        // published or narrowed until the user's second, limited action.
        panel.backup()
        try await drain()
        #expect(panel.canBackupWritingOnly)
        #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
        panel.backup(writingOnly: true)
        try await drain()
        #expect(!panel.canBackupWritingOnly)
        #expect(try Data(contentsOf: primary) == original)
        let folders = try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
        if damage == "badWriting" {
            #expect(folders.isEmpty)
            return
        }
        let copy = try #require(folders.first)
        #expect(folders.count == 1 && copy.lastPathComponent.hasPrefix("Nearpane Writing Backup "))
        #expect(panel.transferMessage.contains("已仅备份笔记和待办"))
        #expect(!fm.fileExists(atPath: copy.appendingPathComponent("Riftlet").path))
        #expect(!fm.fileExists(atPath: copy.appendingPathComponent("Nearpane/host-configuration.json").path))
        let manifest = try #require(JSONSerialization.jsonObject(with: Data(contentsOf:
            copy.appendingPathComponent("Nearpane-Backup.json"))) as? [String: Any])
        #expect(manifest["writingOnly"] as? Bool == true)
        let archive = PersonalArchive(root: live)
        let recovered = base.appendingPathComponent("recovered")
        try fm.createDirectory(at: recovered, withIntermediateDirectories: false)
        let preview = try archive.preview(copy, to: recovered)
        #expect(preview.writingOnly && preview.report.items.allSatisfy { $0.group == .notes })
        let result = try archive.recover(preview)
        let text = try NotebookRecoveryText.read(in: result.appendingPathComponent("Nearpane"))
        #expect(text.contains("保留的笔记") && text.contains("[ ] 保留的待办"))
        #expect(try Data(contentsOf: primary) == original)
    }

    @MainActor @Test(arguments: [false, true])
    func failedHistoryDisablePausesTheLiveSchedulerAndClearCannotRestartIt(clearAfterFailure: Bool) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("Nearpane")
        let book = SidebarNotebook(directory: root)
        try #require(book.updateContinuousText("用户明确保留的文字"))
        try #require(await book.finishSaving())
        let archive = PersonalArchive(root: root)
        try archive.setHistory(true)
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.configure(root: root) { true }
        try #require(panel.historyIsScheduled)
        panel.hide()
        #expect(panel.historyIsScheduled) // Hiding settings does not opt out.
        // Keep the pre-existing recognition marker nonempty so removal fails
        // deterministically, without touching any actual user data or ACL.
        let marker = archive.history.appendingPathComponent(".enabled-v1")
        let foreign = Data("unexpected marker".utf8)
        try foreign.write(to: marker, options: .atomic)
        panel.changeHistory()
        let refused = try #require(panel.historyChange)
        #expect(await refused.value == false)
        #expect(!panel.historyIsScheduled)
        #expect(panel.transferMessage.contains("本次会话已停止"))
        #expect(try Data(contentsOf: marker) == foreign)
        // A repaired marker does not itself restore a paused scheduler.
        try Data().write(to: marker, options: .atomic)
        // Reconfiguring the same active profile does not reinterpret its
        // still-present marker as new consent after a failed opt-out.
        panel.configure(root: root) { true }
        #expect(!panel.historyIsScheduled)
        let otherRoot = base.appendingPathComponent("other/Nearpane")
        let otherBook = SidebarNotebook(directory: otherRoot)
        try #require(otherBook.updateContinuousText("其他资料"))
        try #require(await otherBook.finishSaving())
        let other = PersonalArchive(root: otherRoot)
        try other.setHistory(true)
        panel.configure(root: otherRoot) { true }
        #expect(panel.historyIsScheduled)
        panel.configure(root: root) { true }
        #expect(!panel.historyIsScheduled)
        if clearAfterFailure {
            panel.changeHistory(clear: true)
            let cleared = try #require(panel.historyChange)
            #expect(await cleared.value)
            #expect(!panel.historyIsScheduled)
        }
        panel.changeHistory()
        let disabled = try #require(panel.historyChange)
        #expect(await disabled.value)
        #expect(!panel.historyIsScheduled)
        #expect(try !archive.historyOptIn())
    }

    @MainActor @Test(arguments: ["link", "missing", "corrupt", "journal", "missingNote", "badNote", "settings", "swap"])
    func explicitWritingRecoveryIgnoresOnlyUnselectedStores(_ damage: String) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let old = base.appendingPathComponent("old/Nearpane")
        let target = base.appendingPathComponent("copies")
        let live = base.appendingPathComponent("live/Nearpane")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let oldBook = SidebarNotebook(directory: old)
        try #require(oldBook.updateContinuousText("可靠文字"))
        let id = try #require(oldBook.appendTaskBlock(body: "可靠待办"))
        try #require(await oldBook.finishSaving())
        let pictures = base.appendingPathComponent("old/Riftlet/media")
        try fm.createDirectory(at: pictures, withIntermediateDirectories: true)
        try Data("photo".utf8).write(to: pictures.appendingPathComponent("item"))
        try Data("{}".utf8).write(to: old.appendingPathComponent("host-configuration.json"))
        let source = try PersonalArchive(root: old).backup(to: base)
        let asset = source.appendingPathComponent("Riftlet/media/item")
        let note = source.appendingPathComponent("Nearpane/sidebar-notebook.json")
        let config = source.appendingPathComponent("Nearpane/host-configuration.json")
        let manifest = source.appendingPathComponent("Nearpane-Backup.json")
        switch damage {
        case "link":
            let tray = source.appendingPathComponent("Riftlet")
            try fm.moveItem(at: tray, to: base.appendingPathComponent("original"))
            try fm.createSymbolicLink(at: tray, withDestinationURL: base.appendingPathComponent("original"))
        case "missing": try fm.removeItem(at: asset)
        case "corrupt": try Data("changed".utf8).write(to: asset)
        case "journal": try Data("busy".utf8).write(to: source.appendingPathComponent("Riftlet/queue.sqlite-wal"))
        case "missingNote": try fm.removeItem(at: note)
        case "badNote": try Data("{}".utf8).write(to: note)
        case "settings":
            try fm.removeItem(at: config)
            try fm.createSymbolicLink(at: config, withDestinationURL: asset)
        default: break
        }
        let modules = EmbeddedModules(support: live, testSession: base)
        try #require(modules.notebook.updateContinuousText("本机"))
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.configure(root: live) { true }
        panel.writingModules = modules
        panel.testPicker = { destination, finish in finish(destination ? target : source) }
        func drain() async throws {
            for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
            try #require(!panel.busy)
        }
        if damage != "swap" {
            panel.recover()
            try await drain()
            panel.confirmRecovery()
            try await drain()
            #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            #expect(panel.canRecoverWritingOnly)
        }
        panel.recover(writingOnly: true)
        try await drain()
        if damage != "missingNote" {
            let preview = try #require(panel.recoveryPreview)
            #expect(preview.writingOnly)
            #expect(preview.report.items.allSatisfy { $0.group == .notes })
        }
        if damage == "swap" { try Data(contentsOf: manifest).write(to: manifest, options: .atomic) }
        panel.confirmRecovery()
        try await drain()
        #expect(!panel.canRecoverWritingOnly)
        let contents = try fm.contentsOfDirectory(atPath: target.path)
        #expect(modules.notebook.continuousText == "本机")
        if ["swap", "missingNote", "badNote"].contains(damage) {
            #expect(contents.isEmpty)
            #expect(panel.recoveredWriting == nil)
            return
        }
        let copy = try #require(panel.recoveredWriting)
        #expect(contents == [copy.lastPathComponent])
        #expect(!fm.fileExists(atPath: copy.appendingPathComponent("Riftlet").path))
        #expect(!fm.fileExists(atPath: copy.appendingPathComponent("Nearpane/host-configuration.json").path))
        panel.reviewRecoveredWriting()
        try await drain()
        panel.confirmWriting()
        try await drain()
        let reopened = SidebarNotebook(directory: live)
        #expect(reopened.continuousText == "可靠文字\n本机")
        #expect(reopened.record(id)?.body == "可靠待办")
    }
#endif

#if DEBUG
    @MainActor @Test(arguments: ["confirm", "notes", "tasks", "tamper", "cancel", "leave", "lateEdit", "quit"])
    func addingRecoveredWritingRequiresSeparateReview(_ action: String) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let old = base.appendingPathComponent("old/Nearpane")
        let root = base.appendingPathComponent("live/Nearpane")
        let target = base.appendingPathComponent("copies")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let book = SidebarNotebook(directory: old)
        try #require(book.updateContinuousText("旧笔记"))
        let id = try #require(book.appendTaskBlock(body: "旧待办"))
        try #require(await book.finishSaving())
        let original = try PersonalArchive(root: old).backup(to: base)
        let modules = EmbeddedModules(support: root, testSession: base)
        let live = modules.notebook
        try #require(live.updateContinuousText("本机笔记"))
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        let quitting = OSAllocatedUnfairLock(initialState: false)
        panel.configure(root: root, acceptsWrites: { quitting.withLock { !$0 } }) { true }
        panel.writingModules = modules
        panel.testPicker = { destination, finish in finish(destination ? target : original) }
        func drain() async throws {
            for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
            try #require(!panel.busy)
        }
        panel.recover()
        try await drain()
        panel.confirmRecovery()
        try await drain()
        let copy = try #require(panel.recoveredWriting)
        let file = copy.appendingPathComponent("Nearpane/sidebar-notebook.json")
        if action == "tamper" {
            try Data(contentsOf: root.appendingPathComponent("sidebar-notebook.json")).write(to: file)
        }
        panel.reviewRecoveredWriting()
        try await drain()
        #expect(live.continuousText == "本机笔记")
        #expect(live.record(id) == nil)
        if action == "tamper" {
            #expect(panel.writingPlan == nil)
            #expect(panel.transferMessage == PersonalArchive.Failure.writingChanged.localizedDescription)
            return
        }
        let plan = try #require(panel.writingPlan)
        #expect(plan.notes == 1)
        #expect(plan.tasks == 1)
        switch action {
        case "cancel": panel.dismissWriting()
        case "leave": panel.concealForPresentation()
        case "lateEdit": try #require(live.updateContinuousText("本机追加"))
        case "quit": quitting.withLock { $0 = true }
        default: break
        }
        panel.confirmWriting(scope: action == "notes" ? .notes : (action == "tasks" ? .tasks : .all))
        panel.confirmWriting()
        if action == "confirm" {
            #expect(panel.transferWait?.contains("正在保存") == true)
            panel.stop()
            panel.leavePage()
        }
        try await drain()
        #expect(panel.transferWait == nil)
        let reopened = SidebarNotebook(directory: root)
        if action == "notes" || action == "tasks" {
            #expect(reopened.continuousText == (action == "notes" ? "旧笔记\n本机笔记" : "本机笔记"))
            #expect(reopened.record(id)?.body == (action == "tasks" ? "旧待办" : nil))
            #expect(panel.recoveredWriting == copy)
            panel.reviewRecoveredWriting()
            try await drain()
            #expect(panel.writingPlan?.notes == (action == "notes" ? 0 : 1))
            #expect(panel.writingPlan?.tasks == (action == "tasks" ? 0 : 1))
        } else if action == "confirm" {
            #expect(reopened.continuousText == "旧笔记\n本机笔记")
            #expect(reopened.record(id)?.body == "旧待办")
            try #require(reopened.updateRecord(id, body: "续写"))
            #expect(SidebarNotebook(directory: root).record(id)?.body == "续写")
            #expect(SidebarNotebook(directory: old).record(id)?.body == "旧待办")
        } else {
            #expect(reopened.continuousText == (action == "lateEdit" ? "本机追加" : "本机笔记"))
            #expect(reopened.record(id) == nil)
            if action == "lateEdit" {
                panel.reviewRecoveredWriting()
                try await drain()
                #expect(panel.writingPlan?.notes == 1)
            }
        }
    }
#endif

    private func fixture(_ run: (URL, URL) throws -> Void) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let support = base.appendingPathComponent("source")
        let target = base.appendingPathComponent("destination")
        for dir in [support.appendingPathComponent("Riftlet/media"), target] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try run(support, target)
    }

    @Test func damagedSourcesIdentifyTheModuleAndNeverProduceAnIncompleteBackup() throws {
        try fixture { source, target in
            let fm = FileManager.default
            let archive = PersonalArchive(root: source.appendingPathComponent("Nearpane"))
            let files = source.appendingPathComponent("Riftlet/files")
            let queue = source.appendingPathComponent("Riftlet/queue.sqlite")
            let image = source.appendingPathComponent("Riftlet/media/test.png")
            let bytes = Data("test".utf8)
            try bytes.write(to: image)
            try bytes.write(to: files)
            #expect(throws: PersonalArchive.Failure.previousFolder) { try archive.report() }
            #expect(throws: PersonalArchive.Failure.previousFolder) { try archive.backup(to: target) }
            #expect(try Data(contentsOf: files) == bytes)
            try fm.moveItem(at: files, to: queue)
            #expect(throws: PersonalArchive.Failure.database) { try archive.backup(to: target) }
            #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            #expect(try Data(contentsOf: queue) == bytes)
            try fm.removeItem(at: queue)
            let backup = try archive.backup(to: target)
            let recovered = try archive.recover(backup, to: target)
            #expect(try Data(contentsOf: recovered.appendingPathComponent("Riftlet/media/test.png")) == bytes)
        }
    }

    #if DEBUG
    @MainActor @Test(arguments: ["confirm", "cancel", "hide", "switch", "index", "target", "corrupt"])
    func recoveryChecksTheSelectedCopyAndDestinationAfterReview(_ action: String) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("live/Nearpane")
        let target = base.appendingPathComponent("copies")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let name = "host-configuration.json"
        let original = root.appendingPathComponent(name)
        try Data("before".utf8).write(to: original)
        let archive = PersonalArchive(root: root)
        let source = try archive.backup(to: base)
        try Data("active".utf8).write(to: original)
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.configure(root: root) { true }
        panel.testPicker = { destination, finish in finish(destination ? target : source) }
        func drain() async throws {
            for _ in 0..<500 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
            try #require(!panel.busy)
        }
        panel.recover()
        try await drain()
        let review = try #require(panel.recoveryPreview)
        #expect(review.report.count(.settings) == 1 && review.report.size == 6)
        #expect(review.counts.contains("主程序设置 1") && review.report.count(.speech) == 0)
        #expect(!panel.isTransferring)
        #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
        switch action {
        case "cancel": panel.dismissRecovery()
        case "hide": panel.concealForPresentation()
        case "switch": panel.configure(root: root) { true }
        case "index":
            let index = source.appendingPathComponent("Nearpane-Backup.json")
            try Data(contentsOf: index).write(to: index, options: .atomic)
        case "target":
            try fm.moveItem(at: target, to: base.appendingPathComponent("old"))
            try fm.createDirectory(at: target, withIntermediateDirectories: false)
        case "corrupt": try Data("edited".utf8).write(to: source.appendingPathComponent("Nearpane/" + name))
        default: break
        }
        panel.confirmRecovery()
        panel.confirmRecovery()
        try await drain()
        #expect(panel.recoveryPreview == nil)
        let copies = try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
        if action == "confirm" {
            try #require(copies.count == 1)
            #expect(try Data(contentsOf: copies[0].appendingPathComponent("Nearpane/" + name)) == Data("before".utf8))
        } else { #expect(copies.isEmpty) }
        #expect(try Data(contentsOf: original) == Data("active".utf8))
    }

    @MainActor @Test(arguments: [true, false])
    func aDismissedDirectorySheetCannotWriteOrReopenAfterConcealment(privacy: Bool) throws {
        try fixture { source, target in
            let panel = NearpaneDataPanel()
            defer { panel.hide() }
            panel.configure(root: source.appendingPathComponent("Nearpane")) { true }
            var picks = [(destination: Bool, finish: @MainActor (URL?) -> Void)]()
            panel.testPicker = { picks.append(($0, $1)) }
            @MainActor func leave() {
                if privacy { panel.concealForPresentation() }
                else { panel.leavePage() }
            }
            panel.recover()
            try #require(picks.map { $0.destination } == [false])
            leave()
            picks[0].finish(source)
            try #require(picks.count == 1)
            panel.recover()
            try #require(picks.count == 2)
            picks[1].finish(source)
            try #require(picks.map { $0.destination } == [false, false, true])
            leave()
            panel.backup()
            try #require(picks.count == 4)
            picks[2].finish(target)
            #expect(!panel.isTransferring && !panel.busy)
            panel.backup()
            #expect(picks.count == 4)
            picks[3].finish(target)
            #expect(panel.isTransferring)
            leave()
            #expect(panel.isTransferring)
        }
    }

    @MainActor @Test func shutdownExcludesNewCopiesAndWaitsForAcceptedHistoryWrites() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("support/Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let archive = PersonalArchive(root: root)
        try archive.setHistory(true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("host-configuration.json"))
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.testDestination = base
        let stopping = OSAllocatedUnfairLock(initialState: false)
        panel.configure(root: root, acceptsWrites: { stopping.withLock { !$0 } }) { true }

        panel.changeHistory()
        stopping.withLock { $0 = true }
        // No yield between the user's opt-out and the termination request.
        let pending = try #require(panel.historyChange)
        #expect(!panel.isTransferring)
        #expect(await pending.value)
        #expect(!archive.historyEnabled)
        #expect(panel.historyChange == nil)

        panel.changeHistory()
        #expect(!panel.busy && panel.historyChange == nil)
        panel.backup()
        #expect(!panel.busy && !panel.isTransferring)
        #expect(try fm.contentsOfDirectory(atPath: base.path) == ["support"])
        stopping.withLock { $0 = false }
        panel.backup()
        #expect(panel.isTransferring)
        for _ in 0..<400 where panel.busy { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!panel.busy)
        #expect(panel.transferMessage.contains("备份完成"))
        #expect(try fm.contentsOfDirectory(atPath: base.path).count == 2)
        #expect(!archive.historyEnabled)
    }

    @MainActor @Test func historyFailureReachesThePendingQuitButDoesNotPoisonARetry() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let archive = PersonalArchive(root: root)
        let panel = NearpaneDataPanel()
        defer { panel.hide() }
        panel.configure(root: root) { true }
        let original = Data("unrelated".utf8)
        try original.write(to: archive.history)
        panel.changeHistory()
        let change = try #require(panel.historyChange)
        #expect(await change.value == false)
        #expect(try Data(contentsOf: archive.history) == original)
        #expect(!panel.busy && panel.historyChange == nil)
        try fm.removeItem(at: archive.history)
        panel.changeHistory()
        let retry = try #require(panel.historyChange)
        #expect(await retry.value)
        #expect(archive.historyEnabled)
        panel.changeHistory()
        let off = try #require(panel.historyChange)
        #expect(await off.value)
        #expect(!archive.historyEnabled)
    }

    @MainActor @Test func backupRequiresTheCurrentModuleChoiceEvenAfterASaveFailure() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("source/Nearpane")
        let target = base.appendingPathComponent("target")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let blocked = OSAllocatedUnfairLock(initialState: false)
        let store = FileConfigurationStore(url: root.appendingPathComponent("host-configuration.json"),
                                           activeProfile: true, beforeWrite: {
            if blocked.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
        })
        var initial = HostConfiguration()
        initial.modules = [.init(id: BuiltinCatalog.memo, enabled: true)]
        try await store.save(initial)
        let host = HostSession(store: store, publicRelease: true)
        await host.start()
        defer { host.stop() }
        let panel = NearpaneDataPanel()
        panel.testDestination = target
        defer { panel.hide() }
        panel.configure(root: root, host: host) { true }
        func backup() async throws -> [URL] {
            panel.backup()
            for _ in 0..<200 where panel.isTransferring { try await Task.sleep(for: .milliseconds(5)) }
            try #require(!panel.isTransferring)
            return try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
        }

        panel.backup()
        panel.stop()
        for _ in 0..<200 where panel.isTransferring { try await Task.sleep(for: .milliseconds(5)) }
        #expect(panel.transferMessage.contains("已取消"))
        #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)

        blocked.withLock { $0 = true }
        try #require(await host.handle(.setEnabled(BuiltinCatalog.memo, false)) == .rejected(.configurationWriteFailed))
        let rejected = try await backup()
        #expect(rejected.isEmpty)
        #expect(panel.transferMessage.contains("设置") && !panel.transferMessage.contains("记事本"))
        #expect(try await store.load().modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == true)
        blocked.withLock { $0 = false }
        let saved = try await backup()
        #expect(saved.count == 1)
        let result = try #require(saved.first)
        let copy = FileConfigurationStore(url: result.appendingPathComponent("Nearpane/host-configuration.json"))
        #expect(try await copy.load().modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
        #expect(try await store.load().modules.first(where: { $0.id == BuiltinCatalog.memo })?.enabled == false)
        // A rejected placement never became live. It must not block the
        // next copy or override the previous durable choice.
        let edge = host.configuration.edge
        blocked.withLock { $0 = true }
        try #require(await host.setPlacement(edge: edge == .right ? .left : .right, displayID: nil) == false)
        let next = try await backup()
        #expect(next.count == 2)
        let other = try #require(next.first { $0 != result })
        let second = FileConfigurationStore(url: other.appendingPathComponent("Nearpane/host-configuration.json"))
        #expect(try await second.load().edge == edge)
        #expect(host.isRunning)
    }

    @MainActor @Test func cancelledPreparationEndsTransferAndAllowsImmediateRetry() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("support/Nearpane")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: root.appendingPathComponent("sidebar-notebook.json"))
        let panel = NearpaneDataPanel()
        panel.testDestination = base
        defer { panel.hide() }
        for saved in [true, false] {
            panel.configure(root: root) {
                #expect(panel.isTransferring)
                panel.stop()
                await Task.yield()
                return saved
            }
            panel.backup()
            for _ in 0..<200 where panel.isTransferring { try await Task.sleep(for: .milliseconds(5)) }
            #expect(!panel.isTransferring)
            #expect(panel.transferMessage.contains(saved ? "已取消" : "未保存"))
            #expect(try fm.contentsOfDirectory(atPath: base.path) == ["support"])
        }
        panel.configure(root: root) {
            panel.leavePage()
            panel.concealForPresentation()
            #expect(panel.busy && panel.isTransferring)
            return true
        }
        panel.backup()
        for _ in 0..<400 where panel.isTransferring { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!panel.isTransferring)
        #expect(panel.transferMessage.contains("备份完成"))
        #expect(try fm.contentsOfDirectory(atPath: base.path).count == 2)
    }
    #endif

    @Test func cancellationDuringCopyAndFinalVerificationLeavesNoPartialArchive() async throws {
        for cancelAt in [2, 3] {
            let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: base) }
            let source = base.appendingPathComponent("source")
            let target = base.appendingPathComponent("output")
            do {
                let media = source.appendingPathComponent("Riftlet/media")
                for dir in [media, target] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
                for i in 0..<129 { try Data([1]).write(to: media.appendingPathComponent("\(i)")) }
                let checks = OSAllocatedUnfairLock(initialState: 0)
                let archive = PersonalArchive(root: source.appendingPathComponent("Nearpane")) { _ in
                    checks.withLock { count in
                        count += 1
                        if count == cancelAt { withUnsafeCurrentTask { $0?.cancel() } }
                    }
                    return Int64.max
                }
                let task = Task.detached { try archive.backup(to: target) }
                await #expect(throws: CancellationError.self) { try await task.value }
                #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
            }
        }
    }

    @Test func portableSettingsKeepChosenValuesWithoutRestoringMachineState() throws {
        try fixture { source, target in
            let fm = FileManager.default
            let archive = PersonalArchive(root: source.appendingPathComponent("Nearpane"))
            let settings = [
                "Nearpane/PublicBoundary/preferences.json": #"{"format":1,"enabled":false}"#,
                "Nearpane/PublicBoundary/split-ratios.json":
                    #"{"format":1,"entries":[{"pair":{"first":"test.one","second":"test.two"},"ratio":0.63}]}"#,
                "Riftlet/tray-display-settings.json": #"{"version":1,"screenshotSeconds":300,"fileSeconds":null}"#,
                "Riftlet/capture-entry-settings.json": #"{"version":1,"defaultMode":"region","builtInScreenshotEnabled":false}"#
            ]
            let excluded = ["Nearpane/PublicBoundary/recovery.json", "Nearpane/PublicBoundary/unknown.json",
                            "Nearpane/PublicBoundary/split-ratios.json.tmp", "Nearpane/Dot/session",
                            "Riftlet/nearpane-capture-source.json", "Riftlet/.private-capture-periods.json",
                            "Riftlet/instance.lock", "Nearpane/Usage/events", "Nearpane/Permissions/state"]
            for path in Array(settings.keys) + excluded {
                let url = source.appendingPathComponent(path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data((settings[path] ?? "local-only").utf8).write(to: url)
            }
            #expect(try archive.report().count(.settings) == settings.count)
            let backup = try archive.backup(to: target)
            let restored = try archive.recover(backup, to: target)
            for folder in [backup, restored] {
                for (path, original) in settings {
                    #expect(try Data(contentsOf: folder.appendingPathComponent(path)) == Data(original.utf8))
                }
                for path in excluded { #expect(!fm.fileExists(atPath: folder.appendingPathComponent(path).path)) }
            }
            let boundary = archive.root.appendingPathComponent("PublicBoundary")
            let saved = archive.root.appendingPathComponent("old")
            try fm.moveItem(at: boundary, to: saved)
            try fm.createSymbolicLink(at: boundary, withDestinationURL: saved)
            #expect(throws: PersonalArchive.Failure.unsafe) { try archive.backup(to: target) }
        }
    }

    @Test func repeatedCapacityChecksIgnoreCachedVolumeValues() throws {
        try fixture { _, target in
            // A vanished destination cannot still have the first lookup's
            // free space. Rename by path to keep the same URL for the copy.
            let first = try #require(PersonalArchive.available(target))
            let moved = target.path + "-moved"
            try FileManager.default.moveItem(atPath: target.path, toPath: moved)
            #expect(PersonalArchive.available(target) == nil)
            try FileManager.default.moveItem(atPath: moved, toPath: target.path)
            #expect(PersonalArchive.available(target) != nil)
            #expect(first >= 0)
        }
    }

    @Test func aReplacedStagingDirectoryIsNeverDeletedOrPublished() throws {
        try fixture { source, target in
            let fm = FileManager.default
            let root = source.appendingPathComponent("Nearpane")
            try Data("asset".utf8).write(to: source.appendingPathComponent("Riftlet/media/a.png"))
            let original = target.appendingPathComponent("moved")
            let concurrent = PersonalArchive(root: root) { destination in
                let fm = FileManager.default
                let files = try fm.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
                guard let path = files.first(where: { $0.lastPathComponent.hasPrefix("Nearpane Incomplete ") })
                else { return Int64.max }
                try fm.moveItem(at: path, to: original)
                try fm.createDirectory(at: path, withIntermediateDirectories: false)
                try Data("external".utf8).write(to: path.appendingPathComponent("keep.txt"))
                return Int64.max
            }
            #expect(throws: PersonalArchive.Failure.incomplete) { try concurrent.backup(to: target) }
            let folders = try fm.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
            try #require(folders.count == 2)
            let other = try #require(folders.first { $0.lastPathComponent.hasPrefix("Nearpane Incomplete ") })
            let marker = other.appendingPathComponent("keep.txt")
            #expect(try Data(contentsOf: marker) == Data("external".utf8))
            #expect(try Data(contentsOf: original.appendingPathComponent("Riftlet/media/a.png")) == Data("asset".utf8))
            _ = try PersonalArchive(root: root).backup(to: target)
            #expect(try Data(contentsOf: marker) == Data("external".utf8))
        }
    }

    @Test func largeCopyRechecksCapacityAndCleansStagingOnBackupAndRecovery() throws {
        try fixture { source, target in
            let fm = FileManager.default
            let root = source.appendingPathComponent("Nearpane")
            let files = (0..<1024).map { "Riftlet/media/截图-\($0).png" }
            for path in files { try Data(path.utf8).write(to: source.appendingPathComponent(path)) }
            let constrained = PersonalArchive(root: root) { destination in
                // Simulate a competing writer taking the free space after the first batch.
                let stage = try FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
                    .first { $0.lastPathComponent.hasPrefix("Nearpane Incomplete ") }
                guard let stage else { return Int64.max }
                let copied = try FileManager.default.contentsOfDirectory(atPath: stage.appendingPathComponent("Riftlet/media").path)
                #expect(copied.count == 128)
                return 0
            }
            #expect(throws: PersonalArchive.Failure.lowSpace) { try constrained.backup(to: target) }
            #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            let archive = PersonalArchive(root: root)
            let backup = try archive.backup(to: target)
            #expect(throws: PersonalArchive.Failure.lowSpace) { try constrained.recover(backup, to: target) }
            #expect(try fm.contentsOfDirectory(atPath: target.path) == [backup.lastPathComponent])
            let restored = try archive.recover(backup, to: target)
            for path in files {
                let expected = Data(path.utf8)
                #expect(try Data(contentsOf: restored.appendingPathComponent(path)) == expected)
                #expect(try Data(contentsOf: source.appendingPathComponent(path)) == expected)
            }
        }
    }

    enum LateEdit { case source, copy, manifest }

    @Test(arguments: [LateEdit.source, .copy, .manifest], [false, true])
    func editsAfterCopyCannotPublishStaleSettings(_ edit: LateEdit, recovering: Bool) throws {
        try fixture { source, target in
            let fm = FileManager.default
            let root = source.appendingPathComponent("Nearpane")
            try fm.createDirectory(at: root, withIntermediateDirectories: false)
            let path = "Nearpane/host-configuration.json"
            let settings = source.appendingPathComponent(path)
            let first = Data(#"{"side":"left"}"#.utf8)
            let second = Data(#"{"side":"east"}"#.utf8)
            let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
            try first.write(to: settings)
            try fm.setAttributes([.modificationDate: timestamp], ofItemAtPath: settings.path)
            let plain = PersonalArchive(root: root)
            let input = recovering ? try plain.backup(to: target) : source
            let initial = try fm.contentsOfDirectory(atPath: target.path)
            let concurrent = PersonalArchive(root: root) { destination in
                let fm = FileManager.default
                // The final capacity check runs after copying and hashing the last item.
                guard let stage = try fm.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
                    .first(where: { $0.lastPathComponent.hasPrefix("Nearpane Incomplete ") }) else { return Int64.max }
                let item = (edit == .source ? input : stage).appendingPathComponent(path)
                if edit == .manifest {
                    let index = stage.appendingPathComponent("Nearpane-Backup.json")
                    var bytes = try Data(contentsOf: index)
                    try #require(!bytes.isEmpty)
                    bytes[0] = 0
                    try bytes.write(to: index)
                } else {
                    let handle = try FileHandle(forWritingTo: item)
                    try handle.write(contentsOf: second)
                    try handle.close()
                    // Sync tools can restore the original timestamp after an in-place edit.
                    try fm.setAttributes([.modificationDate: timestamp], ofItemAtPath: item.path)
                }
                return Int64.max
            }
            #expect(throws: PersonalArchive.Failure.changed) {
                if recovering { _ = try concurrent.recover(input, to: target) }
                else { _ = try concurrent.backup(to: target) }
            }
            #expect(try fm.contentsOfDirectory(atPath: target.path) == initial)
            let current = !recovering && edit == .source ? second : first
            #expect(try Data(contentsOf: settings) == current)
            let retry = try plain.backup(to: target)
            let copy = try plain.recover(retry, to: target)
            #expect(try Data(contentsOf: copy.appendingPathComponent(path)) == current)
        }
    }

    @Test(arguments: ["Nearpane-Backup.json", "Riftlet/queue.sqlite-journal", "Riftlet/queue.sqlite-shm", "Riftlet/queue.sqlite-wal"])
    func recoveryRejectsLateSourceChangesAndAllowsCleanRetry(path: String) throws {
        try fixture { source, target in
            let fm = FileManager.default
            let root = source.appendingPathComponent("Nearpane")
            let plain = PersonalArchive(root: root)
            try Data("image".utf8).write(to: source.appendingPathComponent("Riftlet/media/a.png"))
            let input = try plain.backup(to: target)
            let item = input.appendingPathComponent(path)
            let original = try? Data(contentsOf: item)
            let concurrent = PersonalArchive(root: root) { destination in
                if try FileManager.default.contentsOfDirectory(atPath: destination.path)
                    .contains(where: { $0.hasPrefix("Nearpane Incomplete ") }) {
                    try Data("changed".utf8).write(to: item, options: .atomic)
                }
                return Int64.max
            }
            #expect(throws: PersonalArchive.Failure.changed) { try concurrent.recover(input, to: target) }
            #expect(try fm.contentsOfDirectory(atPath: target.path) == [input.lastPathComponent])
            #expect(try Data(contentsOf: item) == Data("changed".utf8))
            #expect(throws: PersonalArchive.Failure.invalid) { try plain.recover(input, to: target) }
            if let original { try original.write(to: item) }
            else { try fm.removeItem(at: item) }
            let recovered = try plain.recover(input, to: target)
            #expect(try Data(contentsOf: recovered.appendingPathComponent("Riftlet/media/a.png")) == Data("image".utf8))
        }
    }

    @Test(arguments: ["-wal", "-shm", "-journal"])
    func orphanedIndexSidecarsCannotSilentlyDisappear(suffix: String) throws {
        try fixture { source, target in
            let archive = PersonalArchive(root: source.appendingPathComponent("Nearpane"))
            try Data("image".utf8).write(to: source.appendingPathComponent("Riftlet/media/a.png"))
            let item = source.appendingPathComponent("Riftlet/queue.sqlite" + suffix)
            try Data("pending".utf8).write(to: item)
            #expect(throws: PersonalArchive.Failure.database) { try archive.backup(to: target) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
            #expect(try Data(contentsOf: item) == Data("pending".utf8))
        }
    }

    enum IndexDamage: CaseIterable { case page, truncated, metadataOnly, viewInsteadOfTable }

    @Test(arguments: [false, true], IndexDamage.allCases)
    func damagedIndexPagesCannotProduceAHealthyArchive(recovering: Bool, damage: IndexDamage) throws {
        try fixture { source, target in
            let fm = FileManager.default
            let archive = PersonalArchive(root: source.appendingPathComponent("Nearpane"))
            let path = "Riftlet/queue.sqlite"
            let original = source.appendingPathComponent(path)
            let sql = "PRAGMA page_size=4096; CREATE TABLE assets(value TEXT); INSERT INTO assets VALUES ('截图');"
            do {
                var db: OpaquePointer?
                defer { sqlite3_close(db) }
                try #require(sqlite3_open(original.path, &db) == SQLITE_OK)
                try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            }
            let input = try recovering ? archive.backup(to: target) : source
            let queue = input.appendingPathComponent(path)
            let good = try Data(contentsOf: queue)
            var damaged = good
            // Preserve the SQLite header, schema and file length. Page two is
            // the assets table; a physical page copy alone still succeeds.
            try #require(damaged.count >= 8192 && damaged[4096] == 0x0d)
            switch damage {
            case .page:
                damaged[4096] = 0
            case .truncated:
                damaged = Data()
            case .metadataOnly, .viewInsteadOfTable:
                // These databases pass integrity_check but cannot be opened as a library.
                var db: OpaquePointer?
                defer { sqlite3_close(db) }
                try #require(sqlite3_open(queue.path, &db) == SQLITE_OK)
                try #require(sqlite3_exec(db, """
                    PRAGMA user_version=7;
                    CREATE TABLE metadata(key TEXT PRIMARY KEY, value TEXT);
                    INSERT INTO metadata VALUES ('mode','production');
                    DROP TABLE assets;
                    """, nil, nil, nil) == SQLITE_OK)
                if damage == .viewInsteadOfTable {
                    try #require(sqlite3_exec(db, "CREATE VIEW assets AS SELECT value FROM metadata", nil, nil, nil) == SQLITE_OK)
                }
                damaged = try Data(contentsOf: queue)
            }
            try damaged.write(to: queue)
            let expected: PersonalArchive.Failure = damage == .page ? .database : .missingAssets
            if recovering {
                // Model an old backup that faithfully copied a broken database.
                let url = input.appendingPathComponent("Nearpane-Backup.json")
                var manifest = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
                manifest["files"] = [path: Data(SHA256.hash(data: damaged)).base64EncodedString()]
                try JSONSerialization.data(withJSONObject: manifest).write(to: url)
                #expect(throws: expected) { try archive.recover(input, to: target) }
                #expect(try fm.contentsOfDirectory(atPath: target.path) == [input.lastPathComponent])
            } else {
                #expect(throws: expected) { try archive.backup(to: target) }
                #expect(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
            }
            #expect(try Data(contentsOf: queue) == damaged)
            try good.write(to: original)
            let retry = try archive.backup(to: target)
            _ = try archive.recover(retry, to: target)
        }
    }

    @Test func emptyAssetTableIsAValidQueueAcrossBackupAndRecovery() throws {
        try fixture { source, target in
            let archive = PersonalArchive(root: source.appendingPathComponent("Nearpane"))
            let path = "Riftlet/queue.sqlite"
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            try #require(sqlite3_open(source.appendingPathComponent(path).path, &db) == SQLITE_OK)
            try #require(sqlite3_exec(db, "PRAGMA journal_mode=WAL; CREATE TABLE assets(id TEXT);", nil, nil, nil) == SQLITE_OK)
            let backup = try archive.backup(to: target)
            let cache = backup.appendingPathComponent(path + "-shm")
            #expect(!FileManager.default.fileExists(atPath: cache.path))
            try Data(count: 32768).write(to: cache)
            for suffix in ["-wal", "-journal"] {
                let pending = backup.appendingPathComponent(path + suffix)
                try Data("pending".utf8).write(to: pending)
                #expect(throws: PersonalArchive.Failure.invalid) { try archive.recover(backup, to: target) }
                #expect(try Data(contentsOf: pending) == Data("pending".utf8))
                try FileManager.default.removeItem(at: pending)
            }
            let restored = try archive.recover(backup, to: target)
            #expect(!FileManager.default.fileExists(atPath: restored.appendingPathComponent(path + "-shm").path))
            #expect(try Data(contentsOf: cache) == Data(count: 32768))
            let copy = try Data(contentsOf: restored.appendingPathComponent(path))
            #expect(!copy.isEmpty)
            #expect(try Data(contentsOf: backup.appendingPathComponent(path)) == copy)
        }
    }

    @Test func commitAfterIndexCopyInvalidatesBackupEvenWhenOnlyWalChanges() throws {
        try fixture { source, target in
            let path = source.appendingPathComponent("Riftlet/queue.sqlite").path
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            try #require(sqlite3_open(path, &db) == SQLITE_OK)
            let sql = "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE assets(name);"
            try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
            let original = try Data(contentsOf: URL(fileURLWithPath: path))
            let root = source.appendingPathComponent("Nearpane")
            let archive = PersonalArchive(root: root) { destination in
                if try !FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty {
                    var writer: OpaquePointer?
                    defer { sqlite3_close(writer) }
                    try #require(sqlite3_open(path, &writer) == SQLITE_OK)
                    try #require(sqlite3_exec(writer, "INSERT INTO assets VALUES('late')", nil, nil, nil) == SQLITE_OK)
                }
                return Int64.max
            }
            #expect(throws: PersonalArchive.Failure.changed) { try archive.backup(to: target) }
            #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == original)
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
            let backup = try PersonalArchive(root: root).backup(to: target)
            #expect(!FileManager.default.fileExists(atPath: backup.appendingPathComponent("Riftlet/queue.sqlite-wal").path))
        }
    }
}
