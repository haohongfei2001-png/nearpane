import Foundation

/// Only facts about the original audio. Recognition diagnostics, transcript
/// text and file paths must never be copied into this index.
public enum NearpaneAudioLoss: String, Sendable, Hashable {
    case truncated, interrupted
}

extension SaytileStore {
    private func hasNearpaneAudioLossTable() throws -> Bool {
        try !db.rows("SELECT 1 FROM sqlite_master WHERE type='table' AND name='nearpane_audio_loss'").isEmpty
    }

    /// Install on the active writer before recovery repairs any file or
    /// recognition can reset last_error. The repair and its evidence commit
    /// atomically. Reopening an existing library only checks the schema.
    public func installNearpaneAudioIntegrity() throws {
        try db.transaction {
            let needsBackfill = try !hasNearpaneAudioLossTable()
            try db.script("""
                CREATE TABLE IF NOT EXISTS nearpane_audio_loss(
                    recording_id TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL CHECK(kind IN ('truncated','interrupted')),
                    PRIMARY KEY(recording_id,kind)
                ) WITHOUT ROWID;
                CREATE TRIGGER IF NOT EXISTS nearpane_audio_shortened AFTER UPDATE OF frames ON chunks
                WHEN NEW.frames < OLD.frames BEGIN
                    INSERT OR IGNORE INTO nearpane_audio_loss VALUES(NEW.recording_id,'truncated');
                END;
                CREATE TRIGGER IF NOT EXISTS nearpane_capture_interrupted AFTER UPDATE OF last_error ON recordings
                WHEN NEW.deleted=0 AND NEW.last_error LIKE '采集已中断：%。未确认的尾部不计入已保存范围。' BEGIN
                    INSERT OR IGNORE INTO nearpane_audio_loss VALUES(NEW.id,'interrupted');
                END;
                CREATE TRIGGER IF NOT EXISTS nearpane_audio_forget AFTER UPDATE OF deleted ON recordings
                WHEN NEW.deleted=1 BEGIN
                    DELETE FROM nearpane_audio_loss WHERE recording_id=NEW.id;
                END;
                """)
            if needsBackfill {
                // Older hosts have only these specific warnings. Never infer
                // a shortened file from a failed recognition or a short clip.
                try db.script("""
                    INSERT OR IGNORE INTO nearpane_audio_loss
                    SELECT id, CASE WHEN last_error='原音文件曾被截断，现已恢复可读取的部分。'
                        THEN 'truncated' ELSE 'interrupted' END
                    FROM recordings WHERE deleted=0 AND (
                        last_error='原音文件曾被截断，现已恢复可读取的部分。' OR
                        last_error LIKE '采集已中断：%。未确认的尾部不计入已保存范围。'
                    );
                    """)
            }
        }
    }

    /// Passive archive and backup visits are read-only. They may encounter a
    /// profile that has never been opened by the new active voice module.
    public func nearpaneAudioLoss(for page: [TimelineEntry]) throws -> [UUID: Set<NearpaneAudioLoss>] {
        var result = [UUID: Set<NearpaneAudioLoss>]()
        for entry in page {
            guard let message = entry.recording.lastError else { continue }
            if message == "原音文件曾被截断，现已恢复可读取的部分。" {
                result[entry.id, default: []].insert(.truncated)
            } else if message.hasPrefix("采集已中断：") && message.hasSuffix("。未确认的尾部不计入已保存范围。") {
                result[entry.id, default: []].insert(.interrupted)
            }
        }
        guard !page.isEmpty, try hasNearpaneAudioLossTable() else { return result }
        let slots = Array(repeating: "?", count: page.count).joined(separator: ",")
        let rows = try db.rows("SELECT recording_id,kind FROM nearpane_audio_loss WHERE recording_id IN (\(slots))",
                               page.map { .text($0.id.uuidString) })
        for row in rows {
            guard let raw = row["recording_id"], let id = UUID(uuidString: raw),
                  let kind = row["kind"].flatMap(NearpaneAudioLoss.init(rawValue:)) else {
                throw StoreError.database("无法核实原音完整性记录。")
            }
            result[id, default: []].insert(kind)
        }
        return result
    }
}
