import AppKit
import Observation
import os
import SwiftUI
import Testing
import Foundation
@testable import SaytileKit
@testable import NearpaneVoice

@MainActor @Suite struct VoiceArchiveTests {
    @Test func disabledVoiceReadsOnlySavedTranscriptsWithoutOpeningAWriter() async throws {
        let dir = VoiceTests().directory()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: dir) }
        let empty = try await VoiceModule.retainedText(in: dir, probe: true)
        #expect(!empty.1 && !fm.fileExists(atPath: dir.path))
        let store = try SaytileStore(directory: dir)
        let row = try await store.createRecording()
        try await store.finishRecording(id: row.id)
        _ = try await store.saveEdit(recordingID: row.id, text: "已保存的转写")
        try await store.saveDraft(recordingID: row.id, text: "未确认修改")
        try await store.close()
        let url = dir.appendingPathComponent("Saytile.sqlite")
        let original = try Data(contentsOf: url)
        let probe = try await VoiceModule.retainedText(in: dir, probe: true)
        #expect(probe.0.isEmpty && probe.1)
        let page = try await VoiceModule.retainedText(in: dir)
        #expect(page.0.contains("已保存的转写") && !page.0.contains("未确认修改") && !page.1)
        #expect(try Data(contentsOf: url) == original)
        let link = dir.appendingPathComponent("external")
        try fm.linkItem(at: url, to: link)
        await #expect(throws: (any Error).self) { _ = try await VoiceModule.retainedText(in: dir) }
    }

    @Test func scrollingKeepsTheBookmarkWithoutRecomputingSearchOrRows() {
        let module = VoiceModule(directory: VoiceTests().directory())
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = module.archiveLocation.query
            _ = module.archiveLocation.pinnedOnly
        } onChange: { changed.withLock { $0 = true } }
        for tick in 1...600 { module.rememberArchivePosition(84, inset: CGFloat(tick) / 32) }
        #expect(!changed.withLock { $0 })
        #expect(module.archiveLocation.anchor == 84 && module.archiveLocation.inset == 18.75)
        module.archiveLocation.query = "片段"
        #expect(changed.withLock { $0 } && module.archiveLocation.anchor == nil)
        module.rememberArchivePosition(16, inset: 3)
        module.archiveLocation.query = ""
        #expect(module.archiveLocation.anchor == 84 && module.archiveLocation.inset == 18.75)
    }

    @Test func voiceCalendarUsesVisibleCivilDaysAndActualMinutesWithinAGroup() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let midnight = try #require(calendar.date(from: .init(year: 2026, month: 12, day: 24)))
        for seconds in [-180, 3600, 3635, 3670, 3900] {
            let row = try await store.createRecording(createdAt: midnight.addingTimeInterval(Double(seconds)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            let text = seconds == 3635 || seconds == -180 ? "检索内容" : "平常记录"
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            if seconds == 3600 || seconds == -180 { try await store.setPinned(recordingID: row.id, pinned: true) }
        }
        try await store.close()
        let module = VoiceModule(directory: dir)
        let page = try await module.archivePage(.latest, query: "")
        try #require(page.rows.count == 5)
        #expect(page.rows.map { $0.dayTitle != nil } == [true, false, false, false, true])
        #expect(page.rows[1].paragraph.group == page.rows[3].paragraph.group)
        #expect(page.rows.map(\.timeTitle) == ["01:05", "01:01", "01:00", nil, "23:57"])
        let end = TimelineWindow.ending(at: page.rows[3].id)
        let earlier = try await module.archivePage(end, query: "", limit: 1)
        #expect(earlier.rows.first?.dayTitle == page.rows.first?.dayTitle)
        #expect(earlier.rows.first?.timeTitle == "01:00")
        let search = try await module.archivePage(.latest, query: "检索")
        let stars = try await module.archivePage(.latest, query: "", pinnedOnly: true)
        for filtered in [search, stars] {
            #expect(filtered.rows.count == 2)
            #expect(filtered.rows.compactMap(\.dayTitle) == page.rows.compactMap(\.dayTitle))
            #expect(filtered.rows.map(\.timeTitle) == ["01:00", "23:57"])
        }
    }

    @Test func shutdownWaitsForADraftAdmittedDuringArchiveCommit() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Saving drafts must not activate capture")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        _ = try await store.saveEdit(recordingID: id, text: "原文")
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let editor = VoiceArchiveBuffer(row)
        editor.submit("仓库修订", module: module)
        try #require(module.archiveWrites[row.id] === editor)
        // Admit a new board draft exactly when the archive writer retires,
        // after the first draft drain. Keep its SQLite write queued.
        withObservationTracking {
            _ = module.archiveWrites.isEmpty
        } onChange: {
            MainActor.assumeIsolated {
                _ = module.queueEdit(failure: nil) { _ in
                    try await Task.sleep(for: .milliseconds(100))
                }
                module.stageDraft(id, text: "最后的草稿")
            }
        }
        #expect(await module.finishDraftSaving())
        #expect(try await store.loadDraft(recordingID: id) == "最后的草稿")
        #expect(try await store.recording(id: id)?.text == "仓库修订")
        module.stop()
        await module.waitForTransition()
    }

    @Test func inlineCorrectionsKeepOriginalOwnersAndRefuseConflictingHumanEdits() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("An archive edit must never activate capture")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        var recordings: [UUID] = []
        for (index, text) in ["春天", "去看海", "。"].enumerated() {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(100 + index)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            recordings.append(row.id)
        }
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let editor = VoiceArchiveBuffer(row)
        editor.submit("春天去看山。", module: module)
        #expect(await module.finishDraftSaving())
        #expect(editor.failure == nil && editor.document.text == "春天去看山。")
        #expect(try await store.recording(id: recordings[0])?.text == "春天")
        #expect(try await store.recording(id: recordings[1])?.text == "去看山")
        #expect(try await store.recording(id: recordings[2])?.text == "。")
        let versions = try await store.revisions(recordingID: recordings[1])
        #expect(versions.contains { $0.text == "去看海" && $0.origin == .final })
        _ = try await store.saveEdit(recordingID: recordings[1], text: "去看花")
        editor.submit("春天去看云。", module: module)
        await editor.flush(module: module)
        #expect(editor.failure != nil && editor.text == "春天去看云。")
        #expect(module.archiveWrites[row.id] === editor)
        #expect(try await store.recording(id: recordings[1])?.text == "去看花")
        #expect(await module.finishDraftSaving() == false)
        _ = try await store.saveEdit(recordingID: recordings[1], text: "去看山")
        await editor.flush(module: module)
        #expect(editor.failure == nil && module.archiveWrites.isEmpty)
        module.stop()
        await module.waitForTransition()
        let reopened = VoiceModule(directory: dir)
        let saved = try await reopened.archivePage(.latest, query: "")
        #expect(saved.rows.first?.document.text == "春天去看云。")
        #expect(!reopened.isListening)
    }

    @Test func reviewedConflictMustStillMatchAndPreserveTheIndependentDraft() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Reviewing a conflict cannot open audio input")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        let recording = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: recording.id)
        _ = try await store.applyRecognition(ticket: ticket, text: "初稿", isFinal: true)
        try await store.finishRecording(id: recording.id)
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let editor = VoiceArchiveBuffer(row)
        _ = try await store.saveEdit(recordingID: recording.id, text: "另一处的修订")
        try await store.saveDraft(recordingID: recording.id, text: "独立草稿")
        editor.submit("本次校订", module: module)
        #expect(await module.finishDraftSaving() == false)
        await editor.compareVersions(module: module)
        #expect(editor.conflicts.first?.current == "另一处的修订")
        _ = try store.editArchiveParagraph(id: row.id, edits: [
            .init(id: recording.id, before: "另一处的修订", after: "核对后又发生的修订")
        ])
        await editor.saveReviewedCorrection(module: module)
        #expect(editor.failure != nil && editor.text == "本次校订")
        #expect(try await store.recording(id: recording.id)?.text == "核对后又发生的修订")
        await editor.compareVersions(module: module)
        #expect(editor.conflicts.first?.current == "核对后又发生的修订")
        await editor.saveReviewedCorrection(module: module)
        #expect(editor.failure == nil && module.archiveWrites.isEmpty)
        #expect(try await store.recording(id: recording.id)?.text == "本次校订")
        let history = try await store.revisions(recordingID: recording.id)
        #expect(Set(history.map(\.text)).isSuperset(of: ["初稿", "另一处的修订", "核对后又发生的修订", "本次校订"]))
        #expect(try await store.loadDraft(recordingID: recording.id) == "独立草稿")
        module.stop()
        await module.waitForTransition()
    }

    @Test(arguments: ["adopt", "adopt-with-edit", "save"])
    func reviewedDecisionRequiresTheSameRevisionEvenWhenTextReturns(action: String) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Reviewing a conflict cannot open audio input")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        var ids = [UUID]()
        for (index, text) in ["今天", "去看山。"].enumerated() {
            let recording = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(100 + index)))
            try await store.finishRecording(id: recording.id)
            _ = try await store.saveEdit(recordingID: recording.id, text: text)
            ids.append(recording.id)
        }
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let editor = VoiceArchiveBuffer(row)
        _ = try await store.saveEdit(recordingID: ids[0], text: "昨天")
        editor.submit("明天去看山。", module: module)
        if action == "adopt-with-edit" { editor.submit("明天去看海。", module: module) }
        let local = editor.text
        #expect(await module.finishDraftSaving() == false)
        await editor.compareVersions(module: module)
        try #require(editor.conflicts.map(\.current) == ["昨天"])
        // Another editor changes the recording and then returns to identical text.
        // Neither an adoption nor a local correction can approve this new revision.
        _ = try await store.saveEdit(recordingID: ids[0], text: "上周")
        let latest = try await store.saveEdit(recordingID: ids[0], text: "昨天")
        try await store.saveDraft(recordingID: ids[0], text: "独立草稿")
        if action == "save" { await editor.saveReviewedCorrection(module: module) }
        else { await editor.adoptReviewedVersion(module: module) }
        #expect(editor.failure != nil && editor.conflicts.isEmpty && editor.text == local)
        #expect(module.pendingDraftCopy == local)
        #expect(try await store.recording(id: ids[0])?.preferredRevisionID == latest.id)
        #expect(try await store.recording(id: ids[1])?.text == "去看山。")
        await editor.compareVersions(module: module)
        if action == "save" { await editor.saveReviewedCorrection(module: module) }
        else { await editor.adoptReviewedVersion(module: module) }
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.recording(id: ids[0])?.text == (action == "save" ? "明天" : "昨天"))
        #expect(try await reopened.recording(id: ids[1])?.text == (action == "adopt-with-edit" ? "去看海。" : "去看山。"))
        #expect(try await reopened.loadDraft(recordingID: ids[0]) == "独立草稿")
        try await reopened.close()
    }

    @Test func adoptingSavedFragmentsRechecksTheReviewAndKeepsOtherCorrections() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Resolving a transcript conflict cannot open audio input")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        var ids: [UUID] = []
        for (index, text) in ["今天", "去看", "山。"].enumerated() {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(100 + index)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            ids.append(row.id)
        }
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let editor = VoiceArchiveBuffer(row)
        _ = try await store.saveEdit(recordingID: ids[0], text: "昨天")
        try await store.saveDraft(recordingID: ids[0], text: "独立草稿")
        editor.submit("明天去看山。", module: module)
        editor.submit("明天去看海。", module: module)
        #expect(await module.finishDraftSaving() == false)
        await editor.compareVersions(module: module)
        #expect(editor.conflicts.map(\.current) == ["昨天"])
        _ = try store.editArchiveParagraph(id: row.id, edits: [
            .init(id: ids[0], before: "昨天", after: "上周")
        ])
        await editor.adoptReviewedVersion(module: module)
        #expect(editor.failure != nil && editor.conflicts.isEmpty && editor.text == "明天去看海。")
        #expect(try await store.recording(id: ids[2])?.text == "山。")
        await editor.compareVersions(module: module)
        #expect(editor.conflicts.map(\.current) == ["上周"])
        let view = VoiceArchiveTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        view.receive(row, buffer: editor, query: "")
        #expect(view.string == "明天去看海。")
        let count = try await store.revisions(recordingID: ids[0]).count
        await editor.adoptReviewedVersion(module: module)
        #expect(editor.text == "上周去看海。" && editor.document.text == editor.text)
        #expect(!editor.history.isUndoRegistrationEnabled)
        #expect(!editor.history.canUndo && !editor.history.canRedo)
        #expect(view.string == editor.text)
        #expect(editor.failure == nil && module.archiveWrites.isEmpty)
        #expect(try await store.revisions(recordingID: ids[0]).count == count)
        #expect(try await store.recording(id: ids[2])?.text == "海。")
        #expect(try await store.loadDraft(recordingID: ids[0]) == "独立草稿")
        #expect(await module.finishDraftSaving())

        // A conflict-only decision must also refresh the local baseline and unblock quit.
        _ = try store.editArchiveParagraph(id: row.id, edits: [
            .init(id: ids[0], before: "上周", after: "下周")
        ])
        editor.submit("后天去看海。", module: module)
        #expect(await module.finishDraftSaving() == false)
        await editor.compareVersions(module: module)
        // A new native edit while the review was open must not be overwritten.
        view.string = "正在输入"
        await editor.adoptReviewedVersion(module: module)
        #expect(editor.failure != nil && view.string == "正在输入")
        #expect(editor.text == "后天去看海。")
        view.string = editor.text
        await editor.compareVersions(module: module)
        await editor.adoptReviewedVersion(module: module)
        #expect(editor.text == "下周去看海。" && view.string == editor.text && editor.failure == nil)
        #expect(!editor.history.isUndoRegistrationEnabled && !editor.history.canUndo)
        view.string = "下周去看山。"
        editor.submit(view.string, module: module)
        #expect(await module.finishDraftSaving())
        #expect(editor.history.canUndo && !editor.history.isUndoRegistrationEnabled)
        view.undo(nil)
        #expect(view.string == "下周去看海。" && editor.text == view.string)
        #expect(editor.history.canRedo && !editor.history.canUndo)
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let reopened = VoiceModule(directory: dir)
        let saved = try await reopened.archivePage(.latest, query: "")
        #expect(saved.rows.first?.document.text == "下周去看海。")
    }

    @Test func retirementDrainsRapidEditsWithoutMergingOwnersOrReplacingSeparateDrafts() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Saving the archive cannot open audio input")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        var ids: [UUID] = []
        for (index, text) in ["今天", "去看", "山。"].enumerated() {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(index)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            ids.append(row.id)
        }
        try await store.saveDraft(recordingID: ids[0], text: "已有草稿")
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let buffer = VoiceArchiveBuffer(row)
        buffer.submit("明天去看山。", module: module)
        buffer.submit("明天去看海。", module: module)
        module.stop()
        await module.waitForTransition()
        #expect(module.archiveWrites.isEmpty && buffer.failure == nil)
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.recording(id: ids[0])?.text == "明天")
        #expect(try await reopened.recording(id: ids[1])?.text == "去看")
        #expect(try await reopened.recording(id: ids[2])?.text == "海。")
        #expect(try await reopened.loadDraft(recordingID: ids[0]) == "已有草稿")
        try await reopened.close()
    }

    @Test func sustainedArchiveRevisionsCoalesceWithoutStarvingUserNavigation() {
        var refresh = VoiceArchiveRefresh()
        let search = refresh.begin()
        for revision in 1...1000 { refresh.changed(revision) }
        #expect(refresh.trigger == 0 && refresh.owns(search))
        refresh.finish(search, readRevision: 0, latestRevision: 1000, cancelled: false)
        #expect(refresh.trigger == 1)
        for revision in 1001...1100 { refresh.changed(revision) }
        #expect(refresh.trigger == 1)
        let followUp = refresh.begin()
        // A user change replaces the old read, even if it has not returned.
        let newQuery = refresh.begin()
        refresh.finish(followUp, readRevision: 1000, latestRevision: 1100, cancelled: true)
        #expect(refresh.owns(newQuery) && !refresh.owns(followUp) && refresh.trigger == 1)
        refresh.finish(newQuery, readRevision: 1100, latestRevision: 1100, cancelled: false)
        refresh.changed(1100) // A delayed notification for an already-read version.
        #expect(refresh.trigger == 1)
        refresh.changed(1101)
        #expect(refresh.trigger == 2)
    }

    @Test func largeArchiveRetainsBoundedPagesAndCompleteParagraphCopy() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Reading the synthetic archive must never start the microphone")
            return ScriptedInput(notify)
        })
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        // Forty natural paragraphs, each twenty-five fragments. All records are
        // synthetic text, no microphone, credentials, external audio or user data.
        for group in 0..<40 {
            for member in 0..<25 {
                let date = midnight.addingTimeInterval(Double(group * 120 + member))
                let row = try await store.createRecording(createdAt: date)
                let ticket = try await store.beginRecognition(recordingID: row.id)
                let text = member == 24 ? "测试终点\(group)" : "合成片段\(group)项\(member)。"
                _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
                try await store.finishRecording(id: row.id)
            }
        }
        try module.start()
        await module.waitForTransition()
        defer { module.stop() }
        let clock = ContinuousClock()
        let latestStart = clock.now
        let latest = try await module.archivePage(.latest, query: "测试终点")
        let latestElapsed = latestStart.duration(to: clock.now)
        #expect(latest.rows.count == 24 && latest.hasOlder)
        #expect(latest.rows.allSatisfy { $0.document.text.contains("测试终点") && !$0.matchedHistoricalText })
        let oldest = try #require(latest.rows.last)
        let earlierStart = clock.now
        let earlier = try await module.archivePage(.ending(at: oldest.id - 1), query: "测试终点")
        let earlierElapsed = earlierStart.duration(to: clock.now)
        #expect(earlier.rows.count == 16 && !earlier.hasOlder && earlier.hasNewer)
        #expect(Set(earlier.rows.map(\.id)).isDisjoint(with: latest.rows.map(\.id)))
        let newest = try #require(latest.rows.first)
        let copyStart = clock.now
        let full = try await module.archiveParagraphText(newest.id)
        let copyElapsed = copyStart.duration(to: clock.now)
        #expect(full.contains("合成片段39项0") && full.contains("合成片段39项23") && full.hasSuffix("测试终点39"))
        #expect(!module.isListening)
        print("Voice archive 1000-fragment synthetic read: latest=\(latestElapsed), earlier=\(earlierElapsed), whole-copy=\(copyElapsed)")
    }

    @Test(arguments: ["main", "-wal", "-journal", "-shm", ".writer-lock", "empty-main"])
    func uncertainVoiceFilesCannotBeClaimedBySQLite(_ scenario: String) async throws {
        let dir = VoiceTests().directory()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        try await store.close()
        let main = dir.appendingPathComponent("Saytile.sqlite")
        let foreign = dir.appendingPathComponent("independent-file")
        let initial = scenario == "main" ? try Data(contentsOf: main) : Data("must remain unchanged".utf8)
        try initial.write(to: foreign)
        let name = scenario == "main" ? "Saytile.sqlite" : scenario == ".writer-lock" ? scenario
            : "Saytile.sqlite" + (scenario == "empty-main" ? "-wal" : scenario)
        let target = dir.appendingPathComponent(name)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        if scenario == "empty-main" {
            try Data().write(to: main)
            try initial.write(to: target)
        } else {
            try fm.linkItem(at: foreign, to: target)
        }
        let module = VoiceModule(directory: dir, requireExistingPermissions: true)
        var failed = false
        module.openingFailed = { failed = true }
        try module.start()
        await module.waitForTransition()
        #expect(failed && !module.active)
        if module.active { module.stop(); await module.waitForTransition() }
        #expect(try Data(contentsOf: foreign) == initial)
        #expect(try Data(contentsOf: target) == initial)
        if scenario == "empty-main" { #expect(try Data(contentsOf: main).isEmpty) }
    }

    @Test(arguments: ["-wal", "-shm", "-journal"])
    func orphanRecoveryFilesAreNotAnEmptyVoiceStore(_ suffix: String) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let db = dir.appendingPathComponent("Saytile.sqlite")
        let recovery = dir.appendingPathComponent("Saytile.sqlite" + suffix)
        let original = Data("recovery".utf8)
        try original.write(to: recovery)
        let module = VoiceModule(directory: dir, requireExistingPermissions: true)
        var reported = false
        module.openingFailed = { reported = true }
        try module.start()
        await module.waitForTransition()
        #expect(reported)
        #expect(!module.active)
        #expect(module.issue != nil)
        #expect(!FileManager.default.fileExists(atPath: db.path))
        #expect(try Data(contentsOf: recovery) == original)
    }

    @Test func exportFollowsTheNonKeyArchiveAndStopsWhenItLeaves() async throws {
        _ = NSApplication.shared
        let owner = VoiceExportAnchor.Owner()
        let host = NSHostingView(rootView: VoiceExportAnchor(owner: owner))
        let frame = NSRect(x: -5000, y: -5000, width: 240, height: 100)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = host
        panel.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(40))
        #expect(owner.window === panel && NSApp.keyWindow !== panel)
        panel.orderOut(nil)
        #expect(owner.window == nil)
        panel.orderFront(nil)
        #expect(owner.window === panel)
        panel.contentView = nil
        #expect(owner.window == nil)
    }

    @Test(arguments: ["search", "start", "cancel", "throw"])
    func inactiveArchiveReadOwnsTheDatabaseUntilItsLastAwait(_ action: String) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let seed = try SaytileStore(directory: dir)
        let row = try await seed.createRecording()
        try await seed.finishRecording(id: row.id)
        try await seed.close()
        var opened = 0
        let module = VoiceModule(openStore: {
            opened += 1
            return try SaytileStore(directory: dir)
        }, makeInput: { _, update in
            Issue.record("Visiting saved speech never starts the microphone")
            return ScriptedInput(update)
        })
        let entered = AsyncStream<Void>.makeStream()
        var pending: CheckedContinuation<Void, Never>?
        let first = Task {
            defer { entered.continuation.finish() }
            return try await module.withArchiveRead { store in
                await withCheckedContinuation { pending = $0; entered.continuation.yield() }
                if action == "throw" { throw CocoaError(.fileReadUnknown) }
                return try await store.recording(id: row.id) != nil
            }
        }
        var ready = entered.stream.makeAsyncIterator()
        _ = await ready.next()
        try #require(pending != nil)
        let queued = AsyncStream<Void>.makeStream()
        let second = Task {
            queued.continuation.yield()
            if action == "start" { try module.start(); await module.waitForTransition(); return module.active }
            return try await module.withArchiveRead { _ in true }
        }
        var admitted = queued.stream.makeAsyncIterator()
        _ = await admitted.next()
        #expect(opened == 1)
        if action == "cancel" { first.cancel() }
        pending?.resume()
        do {
            #expect(try await first.value)
            #expect(action == "search")
        } catch is CancellationError {
            #expect(action == "start" || action == "cancel")
        } catch {
            #expect(action == "throw" && (error as? CocoaError)?.code == .fileReadUnknown)
        }
        #expect(try await second.value)
        #expect(module.active == (action == "start"))
        #expect(opened == 2 && !module.isListening)
        module.stop()
        await module.waitForTransition()
        let fresh = try SaytileStore(directory: dir)
        try await fresh.close()
    }

    @Test func wholeParagraphCopySpansPagesAndFreezesTheVisibleRevision() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Reading and copying never start audio")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        let midnight = Calendar.current.startOfDay(for: Date())
        func add(_ time: Int, _ text: String) async throws -> UUID {
            let row = try await store.createRecording(createdAt: midnight.addingTimeInterval(Double(time)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            return row.id
        }
        _ = try await add(-20, "开头")
        for i in 0..<70 { _ = try await add(i, "字") }
        let end = try await add(70, "结尾")
        await module.refresh()
        let text = "开头" + String(repeating: "字", count: 70)
        #expect(module.hasEarlier)
        #expect(module.boardParagraphs.count == 1)
        #expect(await module.copiedParagraph(nil) == text + "结尾")
        let first = try #require(module.boardParagraphs.first?.id)
        _ = try await store.saveEdit(recordingID: end, text: "修订")
        #expect(await module.copiedParagraph(first) == text + "结尾")
        let owner = try #require(module.boardParagraphs.first?.document.entries.last)
        #expect(owner.id == end)
        #expect(await module.copiedParagraph(first, editing: owner, draft: "草稿") == text + "草稿")
        _ = try await add(100, "新段落")
        await module.refresh()
        #expect(module.boardParagraphs.count == 2)
        #expect(await module.copiedParagraph(nil) == "新段落")
        #expect(await module.copiedParagraph(first) == text + "修订")
        #expect(await module.copiedParagraph(-100) == nil)
        await module.loadEarlier()
        #expect(!module.hasEarlier && module.boardParagraphs.count == 2)
        #expect(module.boardParagraphs.first?.text == text + "修订")
        #expect(await module.copiedParagraph(nil) == "新段落")
        module.stop()
        await module.waitForTransition()
        #expect(await module.copiedParagraph(nil) == nil)
    }

    @Test func boardCopyKeepsTheClickedBoundaryAndRejectsSupersededOrRetiredReads() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Copying must not borrow audio input")
            return ScriptedInput(notify)
        })
        try module.start(); await module.waitForTransition()
        func append(_ time: Double, _ text: String) async throws -> UUID {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: time))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: row.id)
            return row.id
        }
        let first = try await append(100, "原文字")
        await module.refresh()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let click = module.beginVoiceCopyIntent(board)
        let frozen = try #require(module.prepareBoardCopy(nil, intent: click))
        _ = try await store.saveEdit(recordingID: first, text: "修订")
        _ = try await append(102, "后来")
        await module.refresh()
        #expect(module.boardParagraphs.count == 1)
        #expect(await module.copiedParagraph(frozen) == "原文字")
        let next = module.beginVoiceCopyIntent(board)
        let newest = try #require(module.prepareBoardCopy(nil, intent: next))
        #expect(!module.isCurrentVoiceCopy(click))
        #expect(await module.copiedParagraph(frozen) == nil)
        #expect(await module.copiedParagraph(newest) == "修订后来")
        module.stop(); await module.waitForTransition()
        #expect(!module.isCurrentVoiceCopy(next))
        #expect(await module.copiedParagraph(newest) == nil)
    }

    @Test(arguments: [false, true])
    func boardReviewBelongsToTheEditorThatRequestedIt(keepLocal: Bool) async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in
            Issue.record("Review must not use the microphone")
            return ScriptedInput(update)
        })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        let initial = try await store.saveEdit(recordingID: id, text: "原稿")
        let a = try #require(await module.boardEdit(id))
        let b = try #require(await module.boardEdit(id))
        let draft = keepLocal ? "同样的修改" : "乙的草稿"
        module.stageDraft(id, text: draft, base: b.base)
        try #require(await module.finishDraftSaving())
        let stamp = try #require(try await store.boardDraft(recordingID: id)?.stamp)
        _ = try await store.saveEdit(recordingID: id, text: "仓库更新", clearingDraftMatching: "仓库更新", basedOn: initial.id)
        // Two boards can show the same recording. Only A has compared this revision.
        let local = keepLocal ? draft : "甲的修改"
        try #require(await module.saveEdit(id, text: local, base: a.base) == false)
        let reviewed = try #require(module.boardEditConflict(id, base: a.base))
        #expect(module.boardEditConflict(id, base: b.base) == nil)
        if keepLocal {
            #expect(await module.saveEdit(id, text: draft, base: b.base, reviewed: reviewed) == false)
        } else {
            #expect(await module.discardDraft(id, base: b.base, reviewed: reviewed) == false)
        }
        #expect(try await store.recording(id: id)?.text == "仓库更新")
        #expect(try await store.boardDraft(recordingID: id)?.stamp == stamp)
        #expect(module.boardEditConflict(id, base: a.base)?.id == reviewed.id)
        #expect(await module.discardDraft(id, base: a.base, reviewed: reviewed))
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: root)
        #expect(try await reopened.loadDraft(recordingID: id) == draft)
        #expect(try await reopened.recording(id: id)?.text == "仓库更新")
        try await reopened.close()
    }

    @Test(arguments: [false, true])
    func renewedReviewKeepsTheRescuedDraftWithItsEditor(keepLocal: Bool) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, update in
            Issue.record("Draft recovery must not activate the microphone")
            return ScriptedInput(update)
        })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        let first = try await store.saveEdit(recordingID: id, text: "第一稿")
        let editor = try #require(await module.boardEdit(id))
        let local = "本次修改"
        module.stageDraft(id, text: local, base: editor.base)
        try #require(await module.finishDraftSaving())
        let other = try #require(await module.boardEdit(id))
        let next = try await store.saveEdit(recordingID: id, text: "第二稿", clearingDraftMatching: "第二稿", basedOn: first.id)
        try #require(await module.saveEdit(id, text: local, base: editor.base) == false)
        let review = try #require(module.boardEditConflict(id, base: editor.base))
        // The second editor cancels the draft it opened while the first
        // compares versions. Another save then invalidates that comparison.
        try #require(await module.discardDraft(id, base: other.base))
        try #require(try await store.loadDraft(recordingID: id) == nil)
        _ = try await store.saveEdit(recordingID: id, text: "第三稿", clearingDraftMatching: "第三稿", basedOn: next.id)
        try #require(await module.saveEdit(id, text: local, base: editor.base, reviewed: review) == false)
        let updated = try #require(module.boardEditConflict(id, base: editor.base))
        #expect(updated.saved.text == "第三稿")
        #expect(try await store.loadDraft(recordingID: id) == local)
        if keepLocal {
            #expect(await module.saveEdit(id, text: local, base: editor.base, reviewed: updated))
        } else {
            #expect(await module.discardDraft(id, base: editor.base, reviewed: updated))
        }
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.recording(id: id)?.text == (keepLocal ? local : "第三稿"))
        #expect(try await reopened.loadDraft(recordingID: id) == nil)
        try await reopened.close()
    }

    @Test(arguments: [false, true])
    func sidebarRejectsUnreviewedHumanChangesEvenAfterDraftRecovery(keepLocal: Bool) async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Review must not use the microphone")
            return ScriptedInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        let original = try await store.saveEdit(recordingID: id, text: "原始转写")
        let edit = try #require(await module.boardEdit(id))
        #expect(edit.base.revision == original.id && edit.text == "原始转写")
        let row = try #require(try await module.archivePage(.latest, query: "").rows.first)
        let buffer = VoiceArchiveBuffer(row)
        buffer.submit("仓库新稿", module: module)
        #expect(await module.finishDraftSaving())
        // The first key arrives after the warehouse commit, before any
        // previous draft existed. Its base must still be the opening revision.
        let local = "原始转写侧栏"
        module.stageDraft(id, text: local, base: edit.base)
        #expect(await module.finishDraftSaving())
        #expect(try await store.archiveDraft(recordingID: id)?.base == original.id)
        #expect(await module.saveEdit(id, text: local, base: edit.base) == false)
        #expect(module.boardEditConflict(id, base: edit.base)?.saved.text == "仓库新稿")
        #expect(try await store.recording(id: id)?.text == "仓库新稿")
        #expect(try await store.loadDraft(recordingID: id) == local)
        module.stop()
        await module.waitForTransition()

        let reopened = try SaytileStore(directory: root)
        let next = VoiceModule(openStore: { reopened }, makeInput: { _, changed in ScriptedInput(changed) })
        try next.start()
        await next.waitForTransition()
        #expect(await next.editText(id) == local)
        #expect(await next.saveEdit(id, text: local) == false)
        let first = try #require(next.boardEditConflict(id))
        let current = try #require(try await next.archivePage(.latest, query: "").rows.first)
        VoiceArchiveBuffer(current).submit("仓库再改", module: next)
        #expect(await next.finishDraftSaving())
        if keepLocal {
            #expect(await next.saveEdit(id, text: local, reviewed: first) == false)
        } else {
            #expect(await next.discardDraft(id, reviewed: first) == false)
        }
        let second = try #require(next.boardEditConflict(id))
        #expect(second.saved.text == "仓库再改" && second.local == local && first.id != second.id)
        #expect(try await reopened.loadDraft(recordingID: id) == local)
        #expect(await next.saveEdit(id, text: local, reviewed: first) == false)
        if keepLocal {
            #expect(await next.saveEdit(id, text: local, reviewed: second))
        } else {
            #expect(await next.discardDraft(id, reviewed: second))
        }
        #expect(next.boardEditConflict(id) == nil)
        #expect(try await reopened.loadDraft(recordingID: id) == nil)
        #expect(try await reopened.recording(id: id)?.text == (keepLocal ? local : "仓库再改"))
        next.stop()
        await next.waitForTransition()
    }

    @Test func editingKeepsItsRecordingWhenLiveSpeechRollsTheBoardForward() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("An edit never borrows capture")
            return ScriptedInput(notify)
        })
        try module.start()
        await module.waitForTransition()
        @discardableResult func append(_ time: Int, _ text: String) async throws -> UUID {
            let r = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(time)))
            let ticket = try await store.beginRecognition(recordingID: r.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecording(id: r.id)
            return r.id
        }
        let first = try await append(0, "原文")
        await module.refresh()
        let paragraph = try #require(module.boardParagraphs.first)
        let owner = try #require(paragraph.member(at: 0))
        #expect(owner.id == first)
        #expect(await module.editText(first) == "原文")
        module.stageDraft(first, text: "修改🪴")
        for i in 1...64 { try await append(i, "字") }
        await module.refresh()
        #expect(module.hasEarlier && !module.rows.contains { $0.id == first })
        let expected = "修改🪴" + String(repeating: "字", count: 64)
        #expect(await module.copiedParagraph(paragraph.id, editing: owner, draft: "修改🪴") == expected)
        for i in 200...264 { try await append(i, "新") }
        await module.refresh()
        #expect(!module.boardParagraphs.contains { $0.id == paragraph.id })
        #expect(await module.editText(first) == "修改🪴")
        #expect(await module.editText(UUID()) == nil)
        #expect(await module.copiedParagraph(paragraph.id, editing: owner, draft: "修改🪴") == expected)
        #expect(await module.copiedParagraph(nil) == String(repeating: "新", count: 65))
        #expect(await module.copiedParagraph(nil, editing: owner, draft: "修改🪴") == expected)
        #expect(await module.copiedParagraph(paragraph.id) == nil)
        let archiveBeforeEdit = module.archiveRevision
        #expect(await module.saveEdit(first, text: "修改🪴"))
        #expect(module.archiveRevision > archiveBeforeEdit)
        let found = try await module.archivePage(.latest, query: "修改🪴")
        #expect(found.rows.first?.matchedHistoricalText == false)
        #expect(found.rows.first?.document.text == expected)
        let missing = UUID()
        #expect(await module.saveEdit(missing, text: "不可新建") == false)
        #expect(try await store.recording(id: missing) == nil)
        #expect(!module.rows.contains { $0.id == first })
        module.stop()
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.recording(id: first)?.text == "修改🪴")
        #expect(try await reopened.loadDraft(recordingID: first) == nil)
        try await reopened.close()
    }

    @Test func openArchiveSearchFollowsSavedDraftAndDiscardWithoutRefreshingAnUnfilteredList() async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Draft search must not activate capture")
            return ScriptedInput(changed)
        })
        try module.start()
        await module.waitForTransition()
        let recording = try await store.createRecording()
        let ticket = try await store.beginRecognition(recordingID: recording.id)
        _ = try await store.applyRecognition(ticket: ticket, text: "已存原文", isFinal: true)
        try await store.finishRecording(id: recording.id)
        await module.refresh()
        let initial = module.archiveRevision
        module.stageDraft(recording.id, text: "草稿")
        #expect(await module.finishDraftSaving())
        #expect(module.archiveRevision == initial)
        let term = "检索目标"
        module.archiveLocation.query = term
        #expect(try await module.archivePage(.latest, query: term).rows.isEmpty)
        for value in ["检索", "检索目", term] { module.stageDraft(recording.id, text: value) }
        #expect(await module.finishDraftSaving())
        for _ in 0..<100 where module.archiveRevision == initial {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(module.archiveRevision > initial)
        let results = try await module.archivePage(.latest, query: term)
        #expect(results.rows.first?.matchedHistoricalText == true)
        #expect(results.rows.first?.document.text == "已存原文")
        let beforeDiscard = module.archiveRevision
        #expect(await module.discardDraft(recording.id))
        #expect(module.archiveRevision > beforeDiscard)
        #expect(try await module.archivePage(.latest, query: term).rows.isEmpty)
        #expect(try await store.recording(id: recording.id)?.text == "已存原文")
        module.stop()
        await module.waitForTransition()
    }

    @Test func archiveReadsTheCompleteParagraphAndLocatesCurrentAndPastMatches() async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root)
        let module = VoiceModule(openStore: { store }, makeInput: { _, changed in
            Issue.record("Browsing previews must not create a capture controller")
            return ScriptedInput(changed)
        })
        try module.start(); await module.waitForTransition()
        let midnight = Calendar.current.startOfDay(for: Date())
        func append(_ second: Int, text: String) async throws -> UUID {
            let row = try await store.createRecording(createdAt: midnight.addingTimeInterval(Double(second)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            if text.isEmpty {
                try await store.finishRecording(id: row.id)
                try await store.failRecognition(ticket: ticket, message: "合成失败")
            } else {
                _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
                try await store.finishRecording(id: row.id)
            }
            return row.id
        }
        // Force the editor to cross the 64-member page without loading the whole
        // archive. These are explicitly text-only synthetic failures.
        for second in 100..<165 { _ = try await append(second, text: "") }
        _ = try await append(165, text: "首句真实文字")
        let target = try await append(166, text: String(repeating: "前文", count: 120) + "寻找目标" + "后文")
        let edited = try await append(167, text: "仅旧修订的关键词")
        _ = try await store.saveEdit(recordingID: edited, text: "当前已修订")
        _ = try await append(300, text: "")
        let all = try await module.archivePage(.latest, query: "")
        try #require(all.rows.count == 2)
        #expect(all.rows.first?.document.text == "")
        let paragraph = try #require(all.rows.last)
        let complete = "首句真实文字" + String(repeating: "前文", count: 120) + "寻找目标后文当前已修订"
        #expect(paragraph.document.text == complete)
        #expect(!paragraph.matchedHistoricalText)
        let found = try await module.archivePage(.latest, query: "寻找目标")
        try #require(found.rows.count == 1)
        let hit = try #require(found.rows.first)
        #expect(hit.id == paragraph.id)
        #expect(hit.document.text == complete && !hit.matchedHistoricalText)
        #expect(hit.document.entries.count == 68)
        let historical = try await module.archivePage(.latest, query: "仅旧修订的关键词")
        try #require(historical.rows.count == 1)
        #expect(historical.rows.first?.id == paragraph.id)
        #expect(historical.rows.first?.document.text == complete)
        #expect(historical.rows.first?.matchedHistoricalText == true)
        #expect(historical.rows.first?.document.text.contains("旧修订") == false)
        try await store.saveDraft(recordingID: target, text: "草稿_%关键词")
        let draft = try await module.archivePage(.latest, query: "_%关键词")
        for (page, expected) in [(found, target), (historical, edited), (draft, target)] {
            module.archiveLocation.query = page.query
            let original = try #require(page.rows.first)
            #expect(original.document.text == complete)
            #expect(original.document.entries.first { $0.position == original.matchPosition }?.id == expected)
            #expect(try await module.archiveParagraphText(paragraph.id) == complete)
        }
        module.archiveLocation.query = ""
        #expect(module.capture == .paused)
        module.stop(); await module.waitForTransition()
    }

    @Test func archiveUsesNaturalParagraphsSearchesOldVersionsAndKeepsThePanelSeparate() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        var firstOpen = true
        let module = VoiceModule(openStore: {
            // The live module owns the seeded store's exclusive lease. Once it
            // stops, passive archive reads must acquire a new, short-lived one.
            if firstOpen { firstOpen = false; return store }
            return try SaytileStore(directory: dir)
        }, makeInput: { _, notify in
            Issue.record("Browsing must not open the audio controller"); return ScriptedInput(notify)
        })
        try module.start(); await module.waitForTransition()
        #expect(try await module.archivePage(.latest, query: "").rows.isEmpty)
        var ids: [UUID] = []
        for time in [100, 102, 200, 300] {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(time)))
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: "原文 " + String(time), isFinal: true)
            try await store.finishRecording(id: row.id)
            ids.append(row.id)
        }
        _ = try await store.saveEdit(recordingID: ids[1], text: "用户已修订")
        try await store.saveDraft(recordingID: ids[1], text: "待核对的草稿")
        await module.refresh()
        let originalPanel = module.transcript
        let first = try await module.archivePage(.latest, query: "", limit: 2)
        #expect(first.rows.map(\.document.text) == ["原文 300", "原文 200"])
        #expect(first.hasOlder && !first.hasNewer)
        let oldest = try #require(first.rows.last)
        let next = try await module.archivePage(.ending(at: oldest.id - 1), query: "", limit: 2)
        #expect(next.rows.count == 1 && next.hasNewer && !next.hasOlder)
        let paragraph = try #require(next.rows.first)
        #expect(paragraph.paragraph.memberCount == 2)
        let page = try await module.archiveMembers(of: paragraph.id, window: .starting(at: 0), limit: 1)
        let entry = try #require(page.entries.first)
        #expect(entry.id == ids[0] && page.hasNewer)
        let following = try await module.archiveMembers(of: paragraph.id, window: .starting(at: entry.position + 1))
        #expect(following.entries.map(\.recording.text) == ["用户已修订"])
        #expect(try await module.archiveParagraphText(paragraph.id) == "原文 100用户已修订")
        for term in ["原文 102", "待核对", "已修订"] {
            #expect(try await module.archivePage(.latest, query: term).rows.map(\.id) == [paragraph.id])
        }
        let versions = try await module.archiveVersions(of: ids[1])
        #expect(versions.draft == "待核对的草稿")
        let hasOriginal = versions.revisions.contains { (revision: TranscriptRevision) -> Bool in
            revision.origin == .final && revision.text == "原文 102"
        }
        let hasSavedEdit = versions.revisions.contains { (revision: TranscriptRevision) -> Bool in
            revision.origin == .userEdit && revision.text == "用户已修订"
        }
        #expect(hasOriginal)
        #expect(hasSavedEdit)
        #expect(module.transcript == originalPanel && module.capture == .paused)
        module.archiveLocation.query = "待核对"
        let result = try await module.archivePage(.latest, query: module.archiveLocation.query)
        #expect(result.rows.first?.matchPosition == entry.position + 1)
        module.rememberArchivePosition(paragraph.id, inset: 6.5)
        module.stop(); await module.waitForTransition()
        try module.start(); await module.waitForTransition()
        let restored = module.archiveLocation
        #expect(restored.query == "待核对" && restored.anchor == paragraph.id && restored.inset == 6.5)
        let matching = try await module.archivePage(restored.window, query: restored.query)
        #expect(matching.rows.map(\.id) == [paragraph.id])
        #expect(matching.rows.first?.document.entries.map(\.id) == ids.prefix(2).map { $0 })
        module.archiveLocation.reconcile(.init(rows: [], hasOlder: false, hasNewer: false))
        #expect(module.archiveLocation.anchor == nil && module.archiveLocation.window == .latest)
        module.archiveLocation.query = ""
        #expect(module.archiveLocation == VoiceArchiveLocation())
        module.stop(); await module.waitForTransition()
        let saved = try await module.archivePage(.latest, query: "")
        #expect(saved.rows.count == 3)
        #expect(!module.active && module.capture == .paused)
        #expect(try await module.archiveParagraphText(paragraph.id) == "原文 100用户已修订")
    }

    @Test func selectedTextBelongsToTheVisibleViewOnly() {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(x: -5000, y: -5000, width: 240, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let selection = TranscriptSelection()
        let view = TranscriptLine.TextView(frame: .zero)
        panel.contentView = view
        view.selection = selection
        view.string = "🌧️只复制选区，保留其他文字"
        view.setSelectedRange((view.string as NSString).range(of: "只复制选区"), affinity: .downstream, stillSelecting: false)
        #expect(selection.text == "只复制选区")
        panel.contentView = nil
        #expect(selection.text == nil)
    }

    @Test func clearingOnlyHidesTextAndAudioRemovalKeepsDraftAndPin() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in ScriptedInput(notify) })
        try module.start()
        await module.waitForTransition()
        let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 100))
        let folder = store.audioDirectory.appendingPathComponent(row.id.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 0, count: 3200).write(to: folder.appendingPathComponent("0001.caf"))
        try await store.registerAudioChunk(recordingID: row.id, relativePath: row.id.uuidString + "/0001.caf", frames: 1600)
        let ticket = try await store.beginRecognition(recordingID: row.id)
        _ = try await store.applyRecognition(ticket: ticket, text: "旧段", isFinal: true)
        try await store.finishRecording(id: row.id)
        try await store.saveDraft(recordingID: row.id, text: "保留草稿")
        await module.refresh()
        let id = try #require(module.boardParagraphs.first?.id)
        try await module.togglePin(id)
        do {
            try await module.removeAudioOnly(row.id)
            Issue.record("The running recognizer still owns the audio")
        } catch StoreError.recordingActive {}
        #expect(try await store.recording(id: row.id)?.audioState == .available)
        try await store.finishRecognition(ticket: ticket)
        try await module.removeAudioOnly(row.id)
        #expect(try await store.recording(id: row.id)?.audioState == .deleted)
        #expect(try await store.loadDraft(recordingID: row.id) == "保留草稿")
        let pinned = try await module.archivePage(.latest, query: "", pinnedOnly: true)
        #expect(pinned.rows.map(\.id) == [id])
        #expect(pinned.rows.first?.document.text == "旧段")
        module.clearReadingSurface()
        await module.refresh()
        #expect(await module.copiedParagraph(nil) == nil)
        #expect(module.boardParagraphs.isEmpty)
        let next = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 102))
        let second = try await store.beginRecognition(recordingID: next.id)
        _ = try await store.applyRecognition(ticket: second, text: "新段", isFinal: true)
        try await store.finishRecording(id: next.id)
        await module.refresh()
        #expect(await module.copiedParagraph(nil) == "新段")
        #expect(try await store.recording(id: row.id)?.text == "旧段")
        module.stop()
        await module.waitForTransition()
    }

    @Test func clearingARefinedVoiceSearchRestoresTheOriginalPageOnlyOnce() {
        var location = VoiceArchiveLocation()
        location.move(to: .ending(at: 123))
        location.query = "词"
        #expect(location.window == .latest)
        location.move(to: .ending(at: 55))
        location.query = "词条"
        #expect(location.window == .latest)
        location.query = ""
        #expect(location.window == .ending(at: 123))
        location.move(to: .latest)
        location.query = "下一次"
        location.query = ""
        #expect(location == VoiceArchiveLocation())
    }

    @Test func retryRequiresAvailableAudioAtClickAndRetainsSilentFailuresInOrder() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        var input: ScriptedInput?
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            let device = ScriptedInput(notify); input = device; return device
        })
        try module.start(); await module.waitForTransition()
        func fail(_ time: Double, _ text: String, frames: Int64 = 1600) async throws -> UUID {
            let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: time))
            let folder = store.audioDirectory.appendingPathComponent(row.id.uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var audio = PCMJournal.header(frames: frames)
            audio.append(Data(repeating: 0, count: Int(frames * 2)))
            try audio.write(to: folder.appendingPathComponent("0001.wav"))
            try await store.registerAudioChunk(recordingID: row.id, relativePath: row.id.uuidString + "/0001.wav", frames: frames)
            let ticket = try await store.beginRecognition(recordingID: row.id)
            if !text.isEmpty {
                _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: false)
            }
            try await store.finishRecording(id: row.id)
            try await store.failRecognition(ticket: ticket, message: "fixture")
            return row.id
        }
        let empty = try await fail(100, "空音频", frames: 0)
        let lost = try await fail(102, "已保存")
        let valid = try await fail(104, "保留")
        let silent = try await fail(190, "")
        await module.refresh()
        #expect(module.boardParagraphs.count == 1)
        #expect(module.rows.filter(\.canRetryTranscription).map(\.id) == [lost, valid, silent])
        #expect(module.boardParagraphs.last?.text == "空音频已保存保留")
        #expect(await module.copiedParagraph(nil) == "空音频已保存保留")
        #expect(module.latestPreview == "空音频已保存保留")
        #expect(await module.copiedParagraph(module.boardParagraphs.first?.id) == "空音频已保存保留")
        await module.retry(empty)
        #expect(input == nil)
        #expect(module.archiveRetryFailure?.recordingID == empty)
        try await store.markAudioMissing(recordingID: lost, message: "missing")
        await module.retry(lost)
        #expect(input == nil)
        #expect(module.rows.first { $0.id == lost }?.audioState == .missing)
        #expect(module.rows.filter(\.canRetryTranscription).map(\.id) == [valid, silent])
        await module.retry(valid)
        #expect(input?.retried == valid)
        // A real engine can be busy with a previous asynchronous retry even
        // after the initial button action returned. Do not reset a second row.
        input?.archiveRetryRunning = true
        #expect(!module.canRetryArchive)
        await module.retry(silent)
        #expect(input?.retried == valid)
        #expect(module.archiveRetryFailure?.recordingID == silent)
        #expect(try await store.recording(id: silent)?.recognitionState == .failed)
        input?.archiveRetryRunning = false
        #expect(module.canRetryArchive)
        await module.retry(silent)
        #expect(input?.retried == silent)
        let validURL = store.audioDirectory.appendingPathComponent(valid.uuidString + "/0001.wav")
        let original = try Data(contentsOf: validURL)
        // Header corruption of the same byte count, missing samples and an
        // appended tail all used to pass the nonempty-file-only check.
        var badHeader = original
        badHeader[0] = 0
        let corruptions = [badHeader, Data(original.dropLast(2)), original + Data([0, 0])]
        for corrupt in corruptions {
            try corrupt.write(to: validURL)
            await module.retry(valid)
            #expect(input?.retried == silent)
            #expect(module.issue?.contains("原音") == true)
            #expect(module.archiveRetryFailure?.recordingID == valid)
            #expect(module.archiveRetryFailure?.message.contains("原音") == true)
            #expect(try await store.recording(id: valid)?.text == "保留")
            #expect(try Data(contentsOf: validURL) == corrupt)
        }
        try original.write(to: validURL)
        await module.retry(valid)
        #expect(input?.retried == valid)
        #expect(module.archiveRetryFailure == nil)
        await module.retry(silent)
        try FileManager.default.removeItem(at: validURL)
        await module.retry(valid)
        #expect(input?.retried == silent)
        #expect(module.issue?.contains("原音") == true)
        #expect(await module.copiedParagraph(module.boardParagraphs.first?.id) == "空音频已保存保留")
        #expect(input?.permissionRequests.isEmpty == true)
        // More silent fragments than a page must not displace readable text.
        for t in 200...264 { _ = try await fail(Double(t * 90), "") }
        await module.refresh()
        #expect(!module.rows.contains { $0.id == silent })
        #expect(module.boardParagraphs.count == 1 && !module.hasEarlier)
        #expect(await module.copiedParagraph(nil) == "空音频已保存保留")
        input?.retried = nil
        await module.retry(silent)
        #expect(input?.retried == silent)
        #expect(input?.permissionRequests.isEmpty == true)
        module.stop(); await module.waitForTransition()
    }

    @Test func onlyTheExplicitParagraphPlaysAndCaptureIsNeverBorrowed() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        var input: ScriptedInput?
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            let device = ScriptedInput(notify); input = device; return device
        })
        try module.start(); await module.waitForTransition()
        var ids: [UUID] = []
        for time in [100, 102, 300] {
            let r = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(time)))
            try await store.registerAudioChunk(recordingID: r.id, relativePath: r.id.uuidString + "/0001.caf", frames: 1600)
            try await store.finishRecording(id: r.id)
            ids.append(r.id)
        }
        let page = try await module.archivePage(.latest, query: "")
        let paragraph = try #require(page.rows.last?.paragraph)
        #expect(paragraph.hasAudio && input == nil)
        let play = try #require(module.playArchiveParagraph(paragraph))
        await play.value
        let device = try #require(input)
        #expect(device.played == Array(ids.prefix(2)) && module.archivePlaybackParagraph == paragraph.id)
        #expect(device.permissionRequests.isEmpty && module.capture == .paused)
        let firstNotice = try #require(device.playbackNotice)
        let firstEnded = try #require(device.playbackEnded)
        firstNotice("有 1 段原音已删除或不可用，已跳过")
        #expect(module.archivePlaybackIssue == "有 1 段原音已删除或不可用，已跳过")
        firstEnded()
        #expect(module.archivePlaybackParagraph == nil)
        // Natural completion keeps the partial result on its original row.
        let other = try #require(page.rows.first?.paragraph)
        try #require(other.id != paragraph.id)
        firstNotice(nil)
        #expect(module.playbackNotice(for: paragraph.id) == "有 1 段原音已删除或不可用，已跳过")
        #expect(module.playbackNotice(for: other.id) == nil)
        let switched = try #require(module.playArchiveParagraph(other))
        await switched.value
        firstNotice("旧回调")
        firstEnded()
        #expect(module.archivePlaybackParagraph == other.id && module.archivePlaybackIssue == nil)
        module.stopArchivePlayback()
        #expect(module.archivePlaybackParagraph == nil && device.playbackID == nil)
        #expect(module.archivePlaybackIssue == nil)
        await module.toggle(requestPermission: false)
        #expect(module.capture == .listening && module.playArchiveParagraph(paragraph) == nil)
        #expect(module.capture == .listening)
        let pause = try #require(module.interruptForHost(.fullscreen))
        #expect(module.playArchiveParagraph(paragraph) == nil)
        await pause.value
        let resumed = try #require(module.playArchiveParagraph(paragraph))
        await resumed.value
        #expect(device.playbackID == paragraph.firstRecordingID && device.permissionRequests == [false])
        device.playbackNotice?("有 2 段原音已删除或不可用，已跳过")
        firstNotice("过时反馈")
        firstEnded()
        #expect(module.archivePlaybackParagraph == paragraph.id)
        #expect(module.archivePlaybackIssue == "有 2 段原音已删除或不可用，已跳过")
        module.stopArchivePlayback()
        firstNotice("停止后的反馈")
        #expect(module.archivePlaybackIssue == nil)
        await module.toggle(requestPermission: false)
        await module.toggle(requestPermission: false)
        let immediate = try #require(module.playArchiveParagraph(paragraph))
        module.stop(); await module.waitForTransition()
        await immediate.value
        #expect(module.archivePlaybackParagraph == nil && device.playbackID == nil && device.closed)
    }
}

extension VoiceArchiveTests {
    @Test(arguments: [false, true])
    func clearingDuringSpeechHidesOnlyTheObservedLiveRevision(hasWords: Bool) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in ScriptedInput(notify) })
        try module.start()
        await module.waitForTransition()
        let old = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 100))
        _ = try await store.saveEdit(recordingID: old.id, text: "此前")
        try await store.finishRecording(id: old.id)
        let live = try await store.createRecording(createdAt: Date(timeIntervalSince1970: 102))
        let ticket = try await store.beginRecognition(recordingID: live.id)
        if hasWords { _ = try await store.applyRecognition(ticket: ticket, text: "甲", isFinal: false) }
        await module.refresh()
        module.clearReadingSurface()
        await module.refresh()
        #expect(module.boardParagraphs.isEmpty)
        #expect(await module.copiedParagraph(nil) == nil)
        _ = try await store.applyRecognition(ticket: ticket, text: "甲乙", isFinal: false)
        await module.refresh()
        #expect(module.boardParagraphs.map(\.text) == ["甲乙"])
        #expect(await module.copiedParagraph(nil) == "甲乙")
        module.clearReadingSurface()
        module.clearReadingSurface()
        await module.refresh()
        #expect(module.boardParagraphs.isEmpty)
        _ = try await store.applyRecognition(ticket: ticket, text: "甲乙丙丁", isFinal: true)
        try await store.finishRecording(id: live.id)
        try await store.finishRecognition(ticket: ticket)
        await module.refresh()
        #expect(module.boardParagraphs.map(\.text) == ["甲乙丙丁"])
        #expect(await module.copiedParagraph(nil) == "甲乙丙丁")
        #expect(try await store.recording(id: old.id)?.text == "此前")
        module.clearReadingSurface()
        await module.refresh()
        #expect(module.boardParagraphs.isEmpty)
        module.stop()
        await module.waitForTransition()
    }

    @Test(arguments: ["first-key", "next-key", "cancel", "cancel-unedited", "own"])
    func ordinaryBoardEditingProtectsReplacedDrafts(action: String) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in ScriptedInput(notify) })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        let initial = try await store.saveEdit(recordingID: id, text: "原文")
        try await store.saveBoardDraft(recordingID: id, text: "打开时的草稿", basedOn: initial.id)
        let edit = try #require(await module.boardEdit(id))
        if action != "first-key" && action != "cancel-unedited" {
            module.stageDraft(id, text: "本地一", base: edit.base)
            #expect(await module.finishDraftSaving())
            #expect(try await store.loadDraft(recordingID: id) == "本地一")
        }
        if action != "own" {
            try await store.saveBoardDraft(recordingID: id, text: "另一窗口", basedOn: initial.id)
        }
        if action == "first-key" || action == "next-key" || action == "own" {
            module.stageDraft(id, text: "本地二", base: edit.base)
            let flushed = await module.finishDraftSaving()
            #expect(flushed == (action == "own"))
            if !flushed { #expect(module.pendingDraftCopy == "本地二") }
            #expect(try await store.loadDraft(recordingID: id) == (action == "own" ? "本地二" : "另一窗口"))
        }
        #expect(await module.discardDraft(id, base: edit.base))
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.loadDraft(recordingID: id) == (action == "own" ? nil : "另一窗口"))
        #expect(try await reopened.recording(id: id)?.text == "原文")
        try await reopened.close()
    }

    @Test(arguments: ["save", "retry", "discard", "same-text"])
    func failedAutosaveCannotRetireAnIndependentDraft(action: String) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in ScriptedInput(notify) })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        let edit = try #require(await module.boardEdit(id))
        let db = try StoreDatabase(url: dir.appendingPathComponent("Saytile.sqlite"))
        try db.execute("CREATE TRIGGER deny_draft BEFORE INSERT ON editing_drafts BEGIN SELECT RAISE(ABORT, 'fixture'); END")
        module.stageDraft(id, text: "本地修改", base: edit.base)
        #expect(await module.finishDraftSaving() == false)
        try db.execute("DROP TRIGGER deny_draft")
        try db.close()
        let independent = action == "same-text" ? "本地修改" : "另一份修改"
        let stamp = try await store.saveBoardDraft(recordingID: id, text: independent, basedOn: edit.base.revision)
        if action == "retry" {
            #expect(await module.finishDraftSaving() == false)
            #expect(module.pendingDraftCopy == "本地修改")
        }
        if action == "discard" {
            #expect(await module.discardDraft(id))
        } else {
            #expect(await module.saveEdit(id, text: "本地修改", base: edit.base))
        }
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: dir)
        if action != "discard" { #expect(try await reopened.recording(id: id)?.text == "本地修改") }
        let remaining = try await reopened.boardDraft(recordingID: id)
        #expect(remaining?.text == independent)
        #expect(remaining?.stamp == stamp)
        try await reopened.close()
    }

    @Test(arguments: ["opening", "written", "different", "identical"])
    func adoptReviewedRevisionAfterRefusedDraftOnlyRetiresItsOwnVersion(action: String) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in ScriptedInput(notify) })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        let original = try await store.saveEdit(recordingID: id, text: "正文")
        try await store.saveBoardDraft(recordingID: id, text: "A", basedOn: original.id)
        let edit = try #require(await module.boardEdit(id))
        if action == "written" {
            module.stageDraft(id, text: "上次写入", base: edit.base)
            #expect(await module.finishDraftSaving())
        }
        let db = try StoreDatabase(url: dir.appendingPathComponent("Saytile.sqlite"))
        try db.execute("CREATE TRIGGER deny_draft BEFORE INSERT ON editing_drafts BEGIN SELECT RAISE(ABORT, 'fixture'); END")
        module.stageDraft(id, text: "B", base: edit.base)
        #expect(await module.finishDraftSaving() == false)
        _ = try await store.saveEdit(recordingID: id, text: "C", clearingDraftMatching: "C", basedOn: original.id)
        #expect(await module.saveEdit(id, text: "B", base: edit.base) == false)
        #expect(module.pendingDraftCopy == "B")
        let reviewed = try #require(module.boardEditConflict(id, base: edit.base))
        try db.execute("DROP TRIGGER deny_draft")
        try db.close()
        let other: String? = action == "different" ? "D" : action == "identical" ? "A" : nil
        if let other { try await store.saveBoardDraft(recordingID: id, text: other, basedOn: original.id) }
        #expect(await module.discardDraft(id, base: edit.base, reviewed: reviewed))
        #expect(await module.finishDraftSaving())
        module.stop()
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.recording(id: id)?.text == "C")
        #expect(try await reopened.loadDraft(recordingID: id) == other)
        try await reopened.close()
    }

    @Test(arguments: ["save-recovered", "late-cancel", "late-save", "two-failures", "late-type", "replaced"])
    func failedDraftSettlementBelongsToItsEditor(action: String) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in ScriptedInput(notify) })
        try module.start()
        await module.waitForTransition()
        let id = try await store.createRecording().id
        try await store.finishRecording(id: id)
        let original = try await store.saveEdit(recordingID: id, text: "正文")
        try await store.saveBoardDraft(recordingID: id, text: "上次的草稿", basedOn: original.id)
        let earlier = try #require(await module.boardEdit(id))
        let active = try #require(await module.boardEdit(id))
        let db = try StoreDatabase(url: dir.appendingPathComponent("Saytile.sqlite"))
        try db.execute("CREATE TRIGGER deny_draft BEFORE INSERT ON editing_drafts BEGIN SELECT RAISE(ABORT, 'fixture'); END")
        module.stageDraft(id, text: "正在修改", base: active.base)
        #expect(await module.finishDraftSaving() == false)
        if action == "two-failures" {
            module.stageDraft(id, text: "另一份修改", base: earlier.base)
            #expect(await module.finishDraftSaving() == false)
            #expect(module.pendingDraftCopy?.contains("正在修改") == true)
            #expect(module.pendingDraftCopy?.contains("另一份修改") == true)
        }
        if action == "late-cancel" || action == "two-failures" {
            #expect(await module.discardDraft(id, base: earlier.base))
        } else if action == "late-save" {
            #expect(await module.saveEdit(id, text: earlier.text, base: earlier.base))
        }
        try db.execute("DROP TRIGGER deny_draft")
        try db.close()
        if action == "late-type" {
            module.stageDraft(id, text: "另一份修改", base: earlier.base)
            #expect(await module.finishDraftSaving() == false)
        }
        if action == "replaced" {
            try await store.saveBoardDraft(recordingID: id, text: "另一份修改", basedOn: original.id)
        }
        #expect(module.pendingDraftCopy == "正在修改")
        if action == "late-save" {
            #expect(await module.saveEdit(id, text: "正在修改", base: active.base) == false)
            let conflict = try #require(module.boardEditConflict(id, base: active.base))
            #expect(await module.saveEdit(id, text: "正在修改", base: active.base, reviewed: conflict))
        } else {
            #expect(await module.saveEdit(id, text: "正在修改", base: active.base))
        }
        #expect(await module.finishDraftSaving())
        #expect(module.pendingDraftCopy == nil)
        module.stop()
        await module.waitForTransition()
        let reopened = try SaytileStore(directory: dir)
        #expect(try await reopened.recording(id: id)?.text == "正在修改")
        let expected = ["late-type", "replaced"].contains(action) ? "另一份修改" : nil
        #expect(try await reopened.loadDraft(recordingID: id) == expected)
        try await reopened.close()
    }

    @Test func revisionFailuresBelongToTheRecordingAndClearIndependently() async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in ScriptedInput(notify) })
        try module.start()
        await module.waitForTransition()
        let first = try await store.createRecording()
        try await store.finishRecording(id: first.id)
        let second = try await store.createRecording()
        try await store.finishRecording(id: second.id)
        let db = try StoreDatabase(url: dir.appendingPathComponent("Saytile.sqlite"))
        try db.execute("CREATE TRIGGER reject_revision BEFORE INSERT ON revisions BEGIN SELECT RAISE(ABORT, 'fixture'); END")
        let before = module.issue
        #expect(!(await module.saveEdit(first.id, text: "甲")))
        #expect(!(await module.saveEdit(second.id, text: "乙")))
        #expect(Set(module.boardEditFailures.keys) == [first.id, second.id])
        #expect(module.issue == before)
        try db.execute("DROP TRIGGER reject_revision")
        try db.close()
        #expect(await module.saveEdit(second.id, text: "乙"))
        #expect(Set(module.boardEditFailures.keys) == [first.id])
        #expect(try await store.recording(id: second.id)?.text == "乙")
        #expect(await module.saveEdit(first.id, text: "甲"))
        #expect(module.boardEditFailures.isEmpty && module.issue == before)
        #expect(try await store.recording(id: first.id)?.text == "甲")
        module.stop()
        await module.waitForTransition()
    }
}

extension VoiceArchiveTests {
    @Test(arguments: [false, true])
    func audioRemovalReportsCommittedIntentThenRetriesOrRecoversOnReopen(reopen: Bool) async throws {
        let dir = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let module = VoiceModule(openStore: { try SaytileStore(directory: dir) },
                                 makeInput: { _, notify in ScriptedInput(notify) })
        try module.start()
        await module.waitForTransition()
        let (id, folder) = try await module.withPanelRead { store in
            let row = try await store.createRecording()
            let writer = try PCMJournal(directory: store.audioDirectory, recordingID: row.id)
            try writer.openChunk()
            try writer.append(Data(repeating: 0, count: 3200))
            try writer.closeChunk()
            try await store.registerAudioChunk(recordingID: row.id, relativePath: writer.relativePath, frames: writer.frames)
            try await store.finishRecording(id: row.id)
            _ = try await store.saveEdit(recordingID: row.id, text: "保留转写")
            try await store.saveDraft(recordingID: row.id, text: "保留草稿")
            return (row.id, store.audioDirectory.appendingPathComponent(row.id.uuidString, isDirectory: false))
        }
        let saved = dir.appendingPathComponent("isolated-owned-audio")
        let files = FileManager.default
        try files.moveItem(at: folder, to: saved)
        // Deterministically trigger a post-admission filesystem refusal, even
        // on a runner privileged to ignore chmod. The target is fixture-only.
        try files.createSymbolicLink(at: folder, withDestinationURL: saved)
        let revision = module.archiveRevision
        #expect(try await module.removeAudioOnly(id) == .deletePending)
        #expect(module.archiveRevision > revision && !module.busy)
        let pending = try await module.withPanelRead { try await $0.recording(id: id)?.audioState }
        #expect(pending == .deletePending)
        #expect(try !files.contentsOfDirectory(atPath: saved.path).isEmpty)
        try files.removeItem(at: folder)
        try files.moveItem(at: saved, to: folder)
        if reopen {
            module.stop()
            await module.waitForTransition()
            try module.start()
            await module.waitForTransition()
        } else {
            #expect(try await module.removeAudioOnly(id) == .deleted)
        }
        let current = try await module.withPanelRead { try await $0.recording(id: id) }
        #expect(current?.audioState == .deleted && current?.text == "保留转写")
        #expect(try await module.archiveVersions(of: id).draft == "保留草稿")
        #expect(!files.fileExists(atPath: folder.path))
        #expect(try await module.removeAudioOnly(id) == .deleted)
        module.stop()
        await module.waitForTransition()
    }
}
