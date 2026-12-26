import Testing
import Foundation
import AVFoundation
@testable import SaytileKit
@testable import NearpaneVoice

@MainActor struct VoiceParagraphExportTests {
    private func fixture(_ run: (SaytileStore, URL) async throws -> Void) async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SaytileStore(directory: root.appendingPathComponent("Voice"))
        let dest = root.appendingPathComponent("output")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        do { try await run(store, dest) }
        catch { try? await store.close(); throw error }
        try await store.close()
    }

    private func add(_ store: SaytileStore, at time: Int, text: String, chunks: Int) async throws -> (UUID, [URL]) {
        let row = try await store.createRecording(createdAt: Date(timeIntervalSince1970: Double(time)))
        var files: [URL] = []
        if chunks > 0 {
            let writer = try PCMJournal(directory: store.audioDirectory, recordingID: row.id)
            for index in 0..<chunks {
                try writer.openChunk()
                try writer.append(Data(repeating: UInt8(index + 1), count: 3200))
                try writer.closeChunk()
                try await store.registerAudioChunk(recordingID: row.id, relativePath: writer.relativePath, frames: writer.frames)
                files.append(store.audioDirectory.appendingPathComponent(writer.relativePath))
            }
        }
        if !text.isEmpty {
            let ticket = try await store.beginRecognition(recordingID: row.id)
            _ = try await store.applyRecognition(ticket: ticket, text: text, isFinal: true)
            try await store.finishRecognition(ticket: ticket)
        }
        try await store.finishRecording(id: row.id)
        return (row.id, files)
    }

    @Test(arguments: [false, true])
    func portableBackupPaginatesAndReportsGapsWithoutExposingDrafts(audio: Bool) async throws {
        try await fixture { store, destination in
            for n in 0..<27 {
                let (id, _) = try await add(store, at: 100 + 1000 * n, text: n == 0 ? "" : "第\(n)段", chunks: n == 1 ? 0 : 1)
                try await store.saveDraft(recordingID: id, text: "不要带走")
            }
            let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
                Issue.record("Export requested microphone input")
                return ScriptedInput(notify)
            })
            try module.start()
            await module.waitForTransition()
            let plan = try await module.previewVoiceBackup(includeAudio: audio)
            #expect(plan.summary.contains("27 段语音") && plan.summary.contains("1 个片段无转写"))
            #expect(plan.summary.contains("1 个片段原音缺失") == audio)
            try await module.stageVoiceBackup(plan, in: destination)
            let fm = FileManager.default
            let groups = try fm.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil)
            #expect(groups.count == 27)
            var bytes: Int64 = 0
            var recordings = 0
            var texts = ""
            for folder in groups {
                for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                    let data = try Data(contentsOf: file)
                    bytes += Int64(data.count)
                    if file.pathExtension == "wav" {
                        recordings += 1
                        #expect(try AVAudioFile(forReading: file).length == 1600)
                    } else {
                        #expect(file.lastPathComponent == "语音转写.txt")
                        texts += String(decoding: data, as: UTF8.self)
                    }
                }
            }
            #expect(recordings == (audio ? 26 : 0) && bytes == plan.bytes)
            #expect(!texts.contains("不要带走") && texts.contains("第26段") && texts.contains("第1段"))
            #expect(texts.contains("原音缺失") == audio)
            _ = try await add(store, at: 80000, text: "新段", chunks: 0)
            let other = destination.appendingPathComponent("other")
            try fm.createDirectory(at: other, withIntermediateDirectories: false)
            await #expect(throws: VoiceParagraphExport.Failure.changed) {
                try await module.stageVoiceBackup(plan, in: other)
            }
            module.stop()
            await module.waitForTransition()
        }
    }

    @Test func exportSpansPagesWithoutDraftsOrAdjacentParagraphs() async throws {
        try await fixture { store, destination in
            let (owner, files) = try await add(store, at: 100, text: "旧文字", chunks: 2)
            _ = try await store.saveEdit(recordingID: owner, text: "新文字")
            try await store.saveDraft(recordingID: owner, text: "未保存的私密草稿")
            for i in 1...65 { _ = try await add(store, at: i + 100, text: "第\(i)条", chunks: 0) }
            _ = try await add(store, at: 300, text: "其他段落", chunks: 0)
            let page = try await store.archiveParagraphPage(.latest, query: "", filter: .all, limit: 10)
            let id = try #require(page.paragraphs.first?.id)
            for include in [false, true] {
                let export = try await VoiceParagraphExport.prepare(id: id, includeAudio: include, store: store)
                #expect(export.summary.contains("66 个片段"))
                let folder = try await export.write(to: destination, store: store)
                let text = try String(contentsOf: folder.appendingPathComponent("语音转写.txt"), encoding: .utf8)
                #expect(text.contains("第65条") && text.contains("新文字"))
                for forbidden in ["旧文字", "未保存的私密草稿", "其他段落"] { #expect(!text.contains(forbidden)) }
                #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == (include ? 3 : 1))
                #expect(export.summary.contains("65 个片段原音缺失") == include)
                if include {
                    for (index, file) in files.enumerated() {
                        let name = "0001-00\(index + 1).wav"
                        #expect(text.contains(name))
                        #expect(try Data(contentsOf: folder.appendingPathComponent(name)) == Data(contentsOf: file))
                    }
                }
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).count == 2)
        }
    }

    @Test func activeRecordingAndCancelledExportNeverLeaveFragments() async throws {
        try await fixture { store, destination in
            let row = try await store.createRecording()
            let writer = try PCMJournal(directory: store.audioDirectory, recordingID: row.id)
            for _ in 0..<12 {
                try writer.openChunk()
                try writer.append(Data(repeating: 8, count: 480_000))
                try writer.closeChunk()
                try await store.registerAudioChunk(recordingID: row.id, relativePath: writer.relativePath, frames: writer.frames)
            }
            let page = try await store.archiveParagraphPage(.latest, query: "", filter: .all, limit: 10)
            let id = try #require(page.paragraphs.first?.id)
            await #expect(throws: VoiceParagraphExport.Failure.active) {
                try await VoiceParagraphExport.prepare(id: id, includeAudio: true, store: store)
            }
            try await store.finishRecording(id: row.id)
            let plan = try await VoiceParagraphExport.prepare(id: id, includeAudio: true, store: store)
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await plan.write(to: destination, store: store)
            }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
            let folder = try await plan.write(to: destination, store: store)
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            let audio = urls.filter { $0.pathExtension == "wav" }
            #expect(audio.count == 12)
            var total = 0
            for url in audio {
                let file = try AVAudioFile(forReading: url)
                let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 240_000))
                try file.read(into: buffer)
                total += Int(buffer.frameLength)
            }
            #expect(total == 180 * 16_000)
        }
    }

    @Test func audioOnlyMissingChunksAndChangesCannotMasqueradeAsComplete() async throws {
        try await fixture { store, destination in
            let (owner, files) = try await add(store, at: 100, text: "", chunks: 2)
            let page = try await store.archiveParagraphPage(.latest, query: "", filter: .all, limit: 10)
            let id = try #require(page.paragraphs.first?.id)
            await #expect(throws: VoiceParagraphExport.Failure.empty) {
                try await VoiceParagraphExport.prepare(id: id, includeAudio: false, store: store)
            }
            let plan = try await VoiceParagraphExport.prepare(id: id, includeAudio: true, store: store)
            #expect(plan.summary.contains("1 个片段无转写"))
            await #expect(throws: VoiceParagraphExport.Failure.internalFolder) {
                try await plan.write(to: store.audioDirectory, store: store)
            }
            try Data("截断".utf8).write(to: files[1])
            await #expect(throws: VoiceParagraphExport.Failure.changed) {
                try await plan.write(to: destination, store: store)
            }
            try FileManager.default.removeItem(at: files[1])
            let retry = try await VoiceParagraphExport.prepare(id: id, includeAudio: true, store: store)
            #expect(retry.summary.contains("1 个片段原音缺失"))
            _ = try await store.saveEdit(recordingID: owner, text: "新修订")
            await #expect(throws: VoiceParagraphExport.Failure.changed) {
                try await retry.write(to: destination, store: store)
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
            let next = try await VoiceParagraphExport.prepare(id: id, includeAudio: true, store: store)
            let folder = try await next.write(to: destination, store: store)
            let text = try String(contentsOf: folder.appendingPathComponent("语音转写.txt"), encoding: .utf8)
            #expect(text.contains("原音缺失") && text.contains("新修订"))
        }
    }

    @Test func portableCopiesDiscloseRetainedUnfinishedTextAndKnownAudioLossWithoutDiscardingData() async throws {
        try await fixture { store, destination in
            let (healthy, _) = try await add(store, at: 100, text: "完整原文", chunks: 1)
            // Real capture registers an empty rotation tail before new samples.
            let empty = try PCMJournal(directory: store.audioDirectory, recordingID: healthy)
            try empty.openChunk()
            try empty.closeChunk()
            try await store.registerAudioChunk(recordingID: healthy, relativePath: empty.relativePath, frames: 0)

            let (failed, _) = try await add(store, at: 101, text: "", chunks: 1)
            let failedTicket = try await store.beginRecognition(recordingID: failed)
            _ = try await store.applyRecognition(ticket: failedTicket, text: "已保存的部分", isFinal: false)
            try await store.failRecognition(ticket: failedTicket, message: "INTERNAL-RECOGNITION-DIAGNOSTIC")
            try await store.saveDraft(recordingID: failed, text: "未保存草稿")

            let (queued, _) = try await add(store, at: 102, text: "等待再次识别的旧文字", chunks: 1)
            try await store.queueRecognition(recordingID: queued)
            let (running, _) = try await add(store, at: 103, text: "", chunks: 1)
            let runningTicket = try await store.beginRecognition(recordingID: running)
            _ = try await store.applyRecognition(ticket: runningTicket, text: "正在继续的已保存文字", isFinal: false)

            let (shortened, files) = try await add(store, at: 104, text: "原文字仍可用", chunks: 2)
            let chunks = try await store.audioChunks(recordingID: shortened)
            let damaged = try #require(files.last)
            let indexed = try #require(chunks.last)
            let handle = try FileHandle(forUpdating: damaged)
            try handle.truncate(atOffset: 44 + 800 * 2)
            try handle.close()
            // This is the actual upstream crash-tail recovery path: a valid
            // smaller WAV plus an updated index, not an unreadable fake file.
            let repaired = try PCMJournal.repair(damaged, indexedFrames: indexed.frames)
            #expect(repaired == 800 && indexed.frames == 1600)
            try await store.reconcileAudioChunk(recordingID: shortened, path: indexed.relativePath, actualFrames: repaired)
            #expect(try await store.recording(id: shortened)?.lastError == "原音文件曾被截断，现已恢复可读取的部分。")

            let (interrupted, _) = try await add(store, at: 105, text: "中断前的文字", chunks: 1)
            try await store.recordCaptureFailure(recordingID: interrupted,
                message: "采集已中断：INTERNAL-CAPTURE-DIAGNOSTIC。未确认的尾部不计入已保存范围。")

            let page = try await store.archiveParagraphPage(.latest, query: "", filter: .all, limit: 10)
            #expect(page.paragraphs.count == 1)
            let id = try #require(page.paragraphs.first?.id)
            let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
                Issue.record("Portable export must not open the microphone")
                return ScriptedInput(notify)
            })
            try module.start()
            await module.waitForTransition()

            for includeAudio in [false, true] {
                let plan = try await VoiceParagraphExport.prepare(id: id, includeAudio: includeAudio, store: store)
                let expected = "6 个片段" + (includeAudio ? "，7 个原音文件，2 个片段原音缺失或不完整" : "")
                    + "，4 个含文字的片段识别未完成"
                #expect(plan.summary == expected)
                let folder = try await plan.write(to: destination, store: store)
                let body = try String(contentsOf: folder.appendingPathComponent("语音转写.txt"), encoding: .utf8)
                // A healthy completed row and its normal empty rotation tail
                // must still export exactly like an ordinary unaffected row.
                #expect(body.contains(includeAudio ? "完整原文\n原音 · 0001-001.wav\n\n" : "完整原文\n\n"))
                #expect(body.contains("已保存的部分\n转写状态 · 识别失败（保留已保存文字）"))
                #expect(body.contains("等待再次识别的旧文字\n转写状态 · 等待识别（保留已保存文字）"))
                #expect(body.contains("正在继续的已保存文字\n转写状态 · 识别尚未结束（保留已保存文字）"))
                #expect(body.contains("原音曾被截断，仅含已恢复部分") == includeAudio)
                #expect(body.contains("采集曾中断，仅含已保存部分") == includeAudio)
                #expect(!body.contains("INTERNAL-") && !body.contains("未保存草稿"))
                #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == (includeAudio ? 8 : 1))
                if includeAudio {
                    let exportedRecovered = folder.appendingPathComponent("0005-002.wav")
                    #expect(try AVAudioFile(forReading: exportedRecovered).length == 800)
                    #expect(try Data(contentsOf: exportedRecovered) == Data(contentsOf: damaged))
                }
                // The whole-profile supplement consumes exactly the same
                // paragraph formatter, records, original copies and summary.
                let backup = try await module.previewVoiceBackup(includeAudio: includeAudio)
                #expect(backup.summary == "1 段语音，6 个片段"
                    + (includeAudio ? "，7 个原音文件，2 个片段原音缺失或不完整" : "，不含原音")
                    + "，4 个含文字的片段识别未完成")
                let stage = destination.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
                try await module.stageVoiceBackup(backup, in: stage)
                let copied = stage.appendingPathComponent(String(id))
                #expect(try String(contentsOf: copied.appendingPathComponent("语音转写.txt"), encoding: .utf8) == body)
                if includeAudio {
                    #expect(try Data(contentsOf: copied.appendingPathComponent("0005-002.wav")) == Data(contentsOf: damaged))
                }
            }
            module.stop()
            await module.waitForTransition()
        }
    }
}

extension VoiceParagraphExportTests {
    @Test(arguments: [false, true])
    func audioLossOutlivesFailedAndSuccessfulRecognitionAndReopen(repairedBeforeUpgrade: Bool) async throws {
        let root = VoiceTests().directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = root.appendingPathComponent("Voice")
        let store = try SaytileStore(directory: dir)
        let module = VoiceModule(openStore: { store }, makeInput: { _, notify in
            Issue.record("Synthetic retries must not access a microphone")
            return ScriptedInput(notify)
        })
        if !repairedBeforeUpgrade {
            try module.start()
            await module.waitForTransition()
        }
        let (shortened, _) = try await add(store, at: 100, text: "原文", chunks: 1)
        let chunk = try #require(try await store.audioChunks(recordingID: shortened).first)
        #expect(chunk.frames == 1600)
        try await store.registerAudioChunk(recordingID: shortened, relativePath: chunk.relativePath, frames: 3200)
        try await store.reconcileAudioChunk(recordingID: shortened, path: chunk.relativePath, actualFrames: 1600)
        let (interrupted, _) = try await add(store, at: 101, text: "中断前", chunks: 1)
        try await store.recordCaptureFailure(recordingID: interrupted,
            message: "采集已中断：INTERNAL-ONLY。未确认的尾部不计入已保存范围。")
        _ = try await add(store, at: 102, text: "完整对照", chunks: 1)
        if repairedBeforeUpgrade {
            try module.start()
            await module.waitForTransition()
        }
        let page = try await store.archiveParagraphPage(.latest, query: "", filter: .all, limit: 10)
        let paragraph = try #require(page.paragraphs.first?.id)
        let destination = root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for succeeds in [false, true] {
            for id in [shortened, interrupted] {
                let ticket = try await store.beginRecognition(recordingID: id)
                if succeeds {
                    _ = try await store.applyRecognition(ticket: ticket, text: "重新识别", isFinal: true)
                    try await store.finishRecognition(ticket: ticket)
                    #expect(try await store.recording(id: id)?.lastError == nil)
                } else {
                    try await store.failRecognition(ticket: ticket, message: "RETRY-ONLY")
                    #expect(try await store.recording(id: id)?.lastError == "RETRY-ONLY")
                }
            }
            let export = try await VoiceParagraphExport.prepare(id: paragraph, includeAudio: true, store: store)
            #expect(export.summary.contains("2 个片段原音缺失或不完整"))
            let output = try await export.write(to: destination, store: store)
            let text = try String(contentsOf: output.appendingPathComponent("语音转写.txt"), encoding: .utf8)
            #expect(text.contains("原音曾被截断，仅含已恢复部分"))
            #expect(text.contains("采集曾中断，仅含已保存部分"))
            #expect(!text.contains("INTERNAL-ONLY") && !text.contains("RETRY-ONLY"))
            #expect(text.contains("识别失败") != succeeds)
        }
        module.stop()
        await module.waitForTransition()
        let reopened = VoiceModule(openStore: { try SaytileStore(directory: dir) },
                                   makeInput: { _, notify in ScriptedInput(notify) })
        try reopened.start()
        await reopened.waitForTransition()
        let backup = try await reopened.previewVoiceBackup(includeAudio: true)
        #expect(backup.summary.contains("2 个片段原音缺失或不完整"))
        let staged = root.appendingPathComponent("backup")
        try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: false)
        try await reopened.stageVoiceBackup(backup, in: staged)
        let index = staged.appendingPathComponent(String(paragraph)).appendingPathComponent("语音转写.txt")
        let body = try String(contentsOf: index, encoding: .utf8)
        #expect(body.contains("原音曾被截断，仅含已恢复部分") && body.contains("采集曾中断，仅含已保存部分"))
        #expect(body.contains("完整对照") && !body.contains("识别失败"))
        reopened.stop()
        await reopened.waitForTransition()
    }
}
