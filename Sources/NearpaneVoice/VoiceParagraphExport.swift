import AVFoundation
import Darwin
import CryptoKit
import Foundation
import SaytileKit

/// A user-selected paragraph, never an entire profile. Keep the export readable
/// without Nearpane and do not include drafts, old revisions or account data.
struct VoiceParagraphExport: Sendable, Equatable {
    enum Failure: String, LocalizedError {
        case changed = "这段语音已发生变化，请重新导出。"
        case active = "本段仍在收音，请在收音结束后导出。"
        case empty = "没有可导出的已保存文字或原音。"
        case internalFolder = "请选择语音资料库以外的位置。"
        var errorDescription: String? { rawValue }
    }

    private struct Clip: Sendable, Equatable {
        let url: URL
        let name: String
        let frames: Int64
        let inode: UInt64
        let size: Int64
        let seconds: Int
        let nanos: Int

        init?(_ url: URL, name: String, frames: Int64) {
            var s = stat()
            guard frames > 0, url.pathExtension.lowercased() == "wav",
                  lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1,
                  s.st_size >= 44, frames <= (s.st_size - 44) / 2,
                  let file = try? AVAudioFile(forReading: url), file.length == frames,
                  file.fileFormat.channelCount == 1, file.fileFormat.sampleRate == 16_000
            else { return nil }
            self.url = url
            self.name = name
            self.frames = frames
            inode = s.st_ino
            size = s.st_size
            seconds = s.st_ctimespec.tv_sec
            nanos = s.st_ctimespec.tv_nsec
        }
    }

    private let id: Int64
    private let includeAudio: Bool
    private let entries: [TimelineEntry]
    private let clips: [Clip]
    private let text: String
    private let missing: Int
    private let untranscribed: Int
    private let unfinishedText: Int

    var summary: String {
        var result = "\(entries.count) 个片段"
        if includeAudio { result += "，\(clips.count) 个原音文件" }
        if missing > 0 { result += "，\(missing) 个片段原音缺失或不完整" }
        if untranscribed > 0 { result += "，\(untranscribed) 个片段无转写" }
        if unfinishedText > 0 { result += "，\(unfinishedText) 个含文字的片段识别未完成" }
        return result
    }

    static func prepare(id: Int64, includeAudio: Bool, store: SaytileStore, keepEmpty: Bool = false) async throws -> Self {
        var entries: [TimelineEntry] = [], clips: [Clip] = [], lines: [String] = []
        var missing = 0, untranscribed = 0, unfinishedText = 0
        var window = TimelineWindow.starting(at: 0)
        let time = ISO8601DateFormatter()
        while true {
            try Task.checkCancellation()
            let page = try await store.paragraphMembers(paragraphID: id, window)
            guard let last = page.entries.last else { throw Failure.changed }
            for entry in page.entries {
                try Task.checkCancellation()
                let row = entry.recording
                guard !row.isRecording else { throw Failure.active }
                entries.append(entry)
                time.timeZone = TimeZone(secondsFromGMT: entry.groupUTCOffset) ?? .gmt
                lines.append("\(entries.count) · " + time.string(from: row.createdAt))
                if row.text.isEmpty { untranscribed += 1 }
                lines.append(row.text.isEmpty ? "（无转写）" : row.text)
                // A saved preferred revision can be a partial ASR result, or
                // an earlier final/user edit retained after a failed retry.
                // Preserve it exactly without implying that recognition finished.
                if !row.text.isEmpty, row.recognitionState != .completed {
                    unfinishedText += 1
                    let state: String
                    switch row.recognitionState {
                    case .queued: state = "等待识别"
                    case .running: state = "识别尚未结束"
                    case .failed: state = "识别失败"
                    case .cancelled: state = "识别已取消"
                    case .completed: state = ""
                    }
                    lines.append("转写状态 · " + state + "（保留已保存文字）")
                }
                if includeAudio {
                    let chunks = try await store.audioChunks(recordingID: row.id).filter { $0.frames > 0 }
                    var names: [String] = []
                    for (index, chunk) in chunks.enumerated() {
                        try Task.checkCancellation()
                        let name = String(format: "%04d-%03d.wav", entries.count, index + 1)
                        let source = try await store.audioURL(for: chunk)
                        if let clip = Clip(source, name: name, frames: chunk.frames) {
                            clips.append(clip)
                            names.append(name)
                        }
                    }
                    let fileGap = names.isEmpty || names.count != chunks.count
                    if fileGap { names.append("原音缺失或不完整") }
                    // The pinned Saytile Store.reconcileAudioChunk can repair
                    // a shorter file AND lower the indexed frames. Its explicit
                    // persisted warning is the only remaining evidence of that
                    // known loss. AudioCapture records an analogous interruption.
                    // Do not expose raw diagnostics or invent an original duration.
                    let repairedShorter = row.lastError == "原音文件曾被截断，现已恢复可读取的部分。"
                    let captureInterrupted = row.lastError.map {
                        $0.hasPrefix("采集已中断：") && $0.hasSuffix("。未确认的尾部不计入已保存范围。")
                    } ?? false
                    if repairedShorter { names.append("原音曾被截断，仅含已恢复部分") }
                    if captureInterrupted { names.append("采集曾中断，仅含已保存部分") }
                    if fileGap || repairedShorter || captureInterrupted { missing += 1 }
                    lines.append("原音 · " + names.joined(separator: "、"))
                }
                lines.append("")
            }
            if !page.hasNewer { break }
            guard last.position < Int64.max else { throw Failure.changed }
            window = .starting(at: last.position + 1)
        }
        guard keepEmpty || clips.count > 0 || untranscribed < entries.count else { throw Failure.empty }
        return Self(id: id, includeAudio: includeAudio, entries: entries, clips: clips,
                    text: lines.joined(separator: "\n"), missing: missing, untranscribed: untranscribed,
                    unfinishedText: unfinishedText)
    }

    func write(to destination: URL, store: SaytileStore, forBackup: Bool = false) async throws -> URL {
        try Task.checkCancellation()
        let target = destination.resolvingSymlinksInPath().standardizedFileURL
        let source = store.audioDirectory.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        guard target.path != source.path, !target.path.hasPrefix(source.path + "/") else { throw Failure.internalFolder }
        let fm = FileManager.default
        let token = UUID().uuidString
        let stage = target.appendingPathComponent(".nearpane-voice-" + token)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let index = stage.appendingPathComponent("语音转写.txt")
        let data = Data(text.utf8)
        try data.write(to: index, options: .withoutOverwriting)
        for clip in clips {
            try Task.checkCancellation()
            let copy = stage.appendingPathComponent(clip.name)
            try fm.copyItem(at: clip.url, to: copy)
            guard let checked = Clip(copy, name: clip.name, frames: clip.frames),
                  checked.size == clip.size, fm.contentsEqual(atPath: clip.url.path, andPath: copy.path)
            else { throw Failure.changed }
        }
        guard try Data(contentsOf: index) == data,
              try await Self.prepare(id: id, includeAudio: includeAudio, store: store, keepEmpty: forBackup) == self
        else { throw Failure.changed }
        try Task.checkCancellation()
        let folder = target.appendingPathComponent(forBackup ? String(id) : "Nearpane 语音 " + token.prefix(8))
        try fm.moveItem(at: stage, to: folder)
        return folder
    }
}

/// A portable supplement, not a copy of the speech database. Retain a small
/// receipt for each paragraph, never all of the recordings or transcripts.
public struct VoiceBackupPlan: Sendable, Equatable {
    fileprivate struct Receipt: Sendable, Equatable {
        let id: Int64
        let digest: SHA256.Digest
        let rows, files, incomplete, silent, unfinishedText: Int
        let bytes: Int64
    }
    fileprivate let paragraphs: [Receipt]
    public let includeAudio: Bool
    public var bytes: Int64 { paragraphs.reduce(0) { $0 + $1.bytes } }
    public var summary: String {
        let rows = paragraphs.reduce(0) { $0 + $1.rows }
        let files = paragraphs.reduce(0) { $0 + $1.files }
        let incomplete = paragraphs.reduce(0) { $0 + $1.incomplete }
        let silent = paragraphs.reduce(0) { $0 + $1.silent }
        let unfinishedText = paragraphs.reduce(0) { $0 + $1.unfinishedText }
        var info = "\(paragraphs.count) 段语音，\(rows) 个片段"
        info += includeAudio ? "，\(files) 个原音文件" : "，不含原音"
        if incomplete > 0 { info += "，\(incomplete) 个片段原音缺失或不完整" }
        if silent > 0 { info += "，\(silent) 个片段无转写" }
        if unfinishedText > 0 { info += "，\(unfinishedText) 个含文字的片段识别未完成" }
        return info
    }

    fileprivate static func scan(_ store: SaytileStore, audio: Bool, writing plan: Self? = nil,
                                 to destination: URL? = nil) async throws -> Self {
        var receipts: [Receipt] = []
        var cursor = TimelineWindow.latest
        var upper: Int64?
        var useful = false
        while true {
            try Task.checkCancellation()
            let page = try await store.archiveParagraphPage(cursor, query: "", filter: .all, limit: 24)
            for row in page.paragraphs.reversed() {
                guard row.id >= 0, upper.map({ row.id < $0 }) ?? true else { throw VoiceParagraphExport.Failure.changed }
                let part = try await VoiceParagraphExport.prepare(id: row.id, includeAudio: audio, store: store, keepEmpty: true)
                let receipt = part.receipt
                if let plan, let destination {
                    guard plan.paragraphs.indices.contains(receipts.count),
                          plan.paragraphs[receipts.count] == receipt else { throw VoiceParagraphExport.Failure.changed }
                    _ = try await part.write(to: destination, store: store, forBackup: true)
                }
                receipts.append(receipt)
                useful = useful || receipt.rows > receipt.silent || receipt.files > 0
                upper = row.id
            }
            guard page.hasOlder else { break }
            guard !page.paragraphs.isEmpty, let upper, upper > 0 else { throw VoiceParagraphExport.Failure.changed }
            cursor = .ending(at: upper - 1)
        }
        if let plan, receipts != plan.paragraphs { throw VoiceParagraphExport.Failure.changed }
        guard useful else { throw VoiceParagraphExport.Failure.empty }
        return Self(paragraphs: receipts, includeAudio: audio)
    }
}

extension VoiceParagraphExport {
    fileprivate var receipt: VoiceBackupPlan.Receipt {
        var hash = SHA256()
        hash.update(data: Data(text.utf8))
        for row in entries { hash.update(data: Data(row.recording.id.uuidString.utf8)) }
        for clip in clips {
            hash.update(data: Data("\(clip.name):\(clip.inode):\(clip.size):\(clip.frames):\(clip.seconds):\(clip.nanos)\n".utf8))
        }
        return .init(id: id, digest: hash.finalize(), rows: entries.count, files: clips.count,
                     incomplete: missing, silent: untranscribed, unfinishedText: unfinishedText,
                     bytes: clips.reduce(Int64(text.utf8.count)) { $0 + $1.size })
    }
}

extension VoiceModule {
    public func previewVoiceBackup(includeAudio: Bool) async throws -> VoiceBackupPlan {
        guard !isListening else { throw VoiceParagraphExport.Failure.active }
        return try await withArchiveRead { store in
            try await VoiceBackupPlan.scan(store, audio: includeAudio)
        }
    }

    /// Caller owns a fresh private staging folder and discards it on any error.
    public func stageVoiceBackup(_ plan: VoiceBackupPlan, in folder: URL) async throws {
        guard !isListening else { throw VoiceParagraphExport.Failure.active }
        try await withArchiveRead { store in
            _ = try await VoiceBackupPlan.scan(store, audio: plan.includeAudio, writing: plan, to: folder)
            guard try await VoiceBackupPlan.scan(store, audio: plan.includeAudio) == plan else {
                throw VoiceParagraphExport.Failure.changed
            }
        }
    }
}
