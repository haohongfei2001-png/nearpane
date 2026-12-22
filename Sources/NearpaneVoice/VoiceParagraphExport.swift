import AVFoundation
import Darwin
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

    var summary: String {
        var result = "\(entries.count) 个片段"
        if includeAudio { result += "，\(clips.count) 个原音文件" }
        if missing > 0 { result += "，\(missing) 个片段原音缺失或不完整" }
        if untranscribed > 0 { result += "，\(untranscribed) 个片段无转写" }
        return result
    }

    static func prepare(id: Int64, includeAudio: Bool, store: SaytileStore) async throws -> Self {
        var entries: [TimelineEntry] = [], clips: [Clip] = [], lines: [String] = []
        var missing = 0, untranscribed = 0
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
                    if names.isEmpty || names.count != chunks.count {
                        missing += 1
                        names.append("原音缺失或不完整")
                    }
                    lines.append("原音 · " + names.joined(separator: "、"))
                }
                lines.append("")
            }
            if !page.hasNewer { break }
            guard last.position < Int64.max else { throw Failure.changed }
            window = .starting(at: last.position + 1)
        }
        guard clips.count > 0 || untranscribed < entries.count else { throw Failure.empty }
        return Self(id: id, includeAudio: includeAudio, entries: entries, clips: clips,
                    text: lines.joined(separator: "\n"), missing: missing, untranscribed: untranscribed)
    }

    func write(to destination: URL, store: SaytileStore) async throws -> URL {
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
              try await Self.prepare(id: id, includeAudio: includeAudio, store: store) == self
        else { throw Failure.changed }
        try Task.checkCancellation()
        let folder = target.appendingPathComponent("Nearpane 语音 " + token.prefix(8))
        try fm.moveItem(at: stage, to: folder)
        return folder
    }
}
