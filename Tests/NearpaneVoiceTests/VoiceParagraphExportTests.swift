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
}
