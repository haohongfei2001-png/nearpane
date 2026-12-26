import Foundation
import SaytileKit
@testable import NearpaneVoice

@main struct FileReadback {
    enum Validation: Error { case mismatch, missingModel }
    @MainActor static func main() async {
        do { try await run() }
        catch { print("verification failed", error); exit(1) }
    }
    @MainActor static func run() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let module = VoiceModule(directory: root.appending(path: "Voice"))
        guard let models = module.localModels else { throw Validation.missingModel }
        let store = try SaytileStore(directory: root.appending(path: "Voice"))
        let controller = AudioController(store: store, startupRecoveryReady: false)
        do { try await models.apply(to: controller) }
        catch { print("no model",error.localizedDescription); throw Validation.missingModel }
        guard models.current == .qwen else { print("Not Qwen"); throw Validation.missingModel }
        print("route=qwen-small")
        var failed = false
        var ids = Set<UUID>()
        for path in CommandLine.arguments.dropFirst() {
            let url = URL(fileURLWithPath: path)
            let expected = try String(contentsOf: url.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)
            let began = Date()
            let task = Task { @MainActor in try await controller.replayLocalFixture(url) }
            var preview = false
            var onset: Double?
            while true {
                try await Task.sleep(for: .milliseconds(75))
                let rows = try await store.listRecordings().filter { !ids.contains($0.id) }
                if rows.contains(where: { !$0.text.isEmpty }) {
                    if onset == nil { onset = Date().timeIntervalSince(began) }
                    if rows.contains(where: { !$0.text.isEmpty && $0.isRecording }) { preview = true }
                }
                if controller.state == .paused || Date().timeIntervalSince(began) > 60 { break }
            }
            _ = try await task.value
            let rows = try await store.listRecordings().filter { !ids.contains($0.id) }
            ids.formUnion(rows.map(\.id))
            func normalize(_ text:String) -> String {
                String(text.filter { !$0.isWhitespace && !$0.isPunctuation })
            }
            let heard = rows.sorted { $0.createdAt < $1.createdAt }.map(\.text).joined()
            let reference = normalize(expected)
            let recognized = normalize(heard)
            let exact = recognized == reference
            let good = rows.allSatisfy { $0.recognitionState == .completed && $0.audioState == .available }
            print(url.lastPathComponent, "count", rows.count, "onset", onset ?? -1, "preview", preview, "completed", good, "exact", exact, "chars", heard.count,
                  "reference", reference.count, "recognized", recognized.count,
                  "seconds", Date().timeIntervalSince(began))
            for r in rows where r.recognitionState != .completed { print("failure", r.displayedError ?? "unknown") }
            if !exact { print("fixture mismatch", url.lastPathComponent) }
            if !good || !exact || (expected.isEmpty && !rows.isEmpty) { failed = true }
        }
        let old = try await store.listRecordings()
        var chunks = [(Data, Int64)]()
        if CommandLine.arguments.contains("1.wav") {
            guard let first = old.min(by: { $0.createdAt < $1.createdAt }) else { throw Validation.mismatch }
            for chunk in try await store.audioChunks(recordingID: first.id) {
                let url = try await store.audioURL(for: chunk)
                chunks.append((try Data(contentsOf: url), chunk.frames))
            }
            guard !chunks.isEmpty else { throw Validation.mismatch }
        }
        await controller.shutdown()
        try await store.close()
        try module.start()
        await module.waitForTransition()
        let copied = await module.copiedParagraph(nil)
        // Compare the complete reopened text, not just a non-empty prefix.
        // All fixtures in this check fit the 60-entry visible window.
        let visible = module.boardParagraphs.last?.text
        let ok = module.rows == old.reversed() && copied?.isEmpty == false && copied == visible
        print("reopen",ok,"copy",copied?.count ?? 0,"records",old.count)
        module.stop()
        await module.waitForTransition()
        await models.release()
        guard !failed, ok else { throw Validation.mismatch }
        if CommandLine.arguments.contains("1.wav") {
            let folder = root.appending(path: "Retry")
            let seed = try SaytileStore(directory: folder)
            let r = try await seed.createRecording()
            let dir = seed.audioDirectory.appending(path: r.id.uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var originals = [(URL, Data)]()
            for (i, chunk) in chunks.enumerated() {
                let name = String(format: "%04d.wav", i)
                let url = dir.appending(path: name)
                try chunk.0.write(to: url)
                originals.append((url, chunk.0))
                try await seed.registerAudioChunk(recordingID: r.id, relativePath: r.id.uuidString + "/" + name, frames: chunk.1)
            }
            let ticket = try await seed.beginRecognition(recordingID: r.id)
            try await seed.finishRecording(id: r.id)
            try await seed.failRecognition(ticket: ticket, message: "RecogRejected")
            try await seed.close()
            let retry = VoiceModule(directory: folder)
            try retry.start()
            await retry.waitForTransition()
            await retry.retry(r.id)
            for _ in 0..<250 {
                try await Task.sleep(for: .milliseconds(100))
                await retry.refresh()
                if retry.rows.first?.recognitionState == .completed || retry.issue != nil { break }
            }
            let result = await retry.copiedParagraph(nil)?.filter { !$0.isWhitespace && !$0.isPunctuation }
            let same = try originals.allSatisfy { try Data(contentsOf: $0.0) == $0.1 }
            let recovered = retry.rows.count == 1 && retry.rows.first?.id == r.id &&
                retry.rows.first?.recognitionState == .completed && result == "今天测试语音" && same
            print("retry", recovered, "same audio", same, retry.issue ?? "")
            retry.stop()
            await retry.waitForTransition()
            guard recovered else { throw Validation.mismatch }
        }
    }
}
