import CryptoKit
import Foundation

extension CodingUserInfoKey {
    static let notebookMigrationSource = CodingUserInfoKey(rawValue: "nearpane.notebook.migrationSource")!
    static let notebookMigrationDate = CodingUserInfoKey(rawValue: "nearpane.notebook.migrationDate")!
    static let notebookLegacyBackup = CodingUserInfoKey(rawValue: "nearpane.notebook.legacyBackup")!
}

enum NotebookStorageError: LocalizedError {
    case unsupportedVersion(Int)
    case invalidContents

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion:
            "这些资料由更新版本的 Nearpane 保存。请更新应用后打开；原有资料未被修改。"
        case .invalidContents:
            "记事本资料不完整，原文件已保留。"
        }
    }
}

extension SidebarNotebook {
    enum RecordKind: String, Codable, CaseIterable, Sendable { case note, task }

    enum Filter: String, CaseIterable {
        case all, notes, unfinished, completed
        var title: String {
            switch self {
            case .all: "全部内容"
            case .notes: "文字"
            case .unfinished: "未完成"
            case .completed: "已完成"
            }
        }
    }

    enum DateOrigin: String, Codable, Sendable {
        case captured
        case inferredFromTimestamp
        case unknownLegacyDate
    }

    /// A block is an internal editing unit in one notebook, never a user-facing note.
    struct Record: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        var body: String
        var kind: RecordKind = .note
        var createdAt = Date()
        var updatedAt = Date()
        var isCompleted = false
        var completedAt: Date?
        var dateOrigin: DateOrigin = .captured
        /// Immutable local calendar placement captured at write time.
        var localDayKey: String?
        var timeZoneIdentifier: String?
        /// A date boundary can fall inside a sentence. It must not insert text.
        var joinsPrevious = false

        var isEmpty: Bool { body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var preview: String { body.split(whereSeparator: \.isNewline).first.map(String.init) ?? "" }

        init(id: UUID = UUID(), body: String, kind: RecordKind = .note,
             createdAt: Date = Date(), updatedAt: Date? = nil, isCompleted: Bool = false,
             completedAt: Date? = nil, dateOrigin: DateOrigin = .captured,
             localDayKey: String? = nil, timeZoneIdentifier: String? = nil,
             joinsPrevious: Bool = false) {
            self.id = id
            self.body = body
            self.kind = kind
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
            self.isCompleted = isCompleted
            self.completedAt = completedAt
            self.dateOrigin = dateOrigin
            self.localDayKey = localDayKey
            self.timeZoneIdentifier = timeZoneIdentifier
            self.joinsPrevious = joinsPrevious
        }

        private enum CodingKeys: String, CodingKey {
            case id, body, kind, createdAt, updatedAt, isCompleted, completedAt
            case dateOrigin, localDayKey, timeZoneIdentifier, joinsPrevious
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            body = try c.decode(String.self, forKey: .body)
            kind = try c.decodeIfPresent(RecordKind.self, forKey: .kind) ?? .note
            createdAt = try c.decode(Date.self, forKey: .createdAt)
            updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
            isCompleted = try c.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
            completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
            dateOrigin = try c.decodeIfPresent(DateOrigin.self, forKey: .dateOrigin) ?? .captured
            localDayKey = try c.decodeIfPresent(String.self, forKey: .localDayKey)
            timeZoneIdentifier = try c.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)
            joinsPrevious = try c.decodeIfPresent(Bool.self, forKey: .joinsPrevious) ?? body.isEmpty
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(body, forKey: .body)
            try c.encode(kind, forKey: .kind)
            try c.encode(createdAt, forKey: .createdAt)
            try c.encode(updatedAt, forKey: .updatedAt)
            try c.encode(isCompleted, forKey: .isCompleted)
            try c.encodeIfPresent(completedAt, forKey: .completedAt)
            try c.encode(dateOrigin, forKey: .dateOrigin)
            try c.encodeIfPresent(localDayKey, forKey: .localDayKey)
            try c.encodeIfPresent(timeZoneIdentifier, forKey: .timeZoneIdentifier)
            try c.encode(joinsPrevious, forKey: .joinsPrevious)
        }
    }

    struct Day: Codable, Identifiable, Equatable, Sendable {
        var id: String { blocks.first?.id.uuidString ?? dateKey + "@" + timeZoneIdentifier }
        var dateKey: String
        var timeZoneIdentifier: String
        var firstEntryAt: Date
        var blocks: [Record]
    }

    struct WritingSession: Codable, Equatable, Sendable {
        var startedAt: Date
        var lastEditedAt: Date
        var localDayKey: String
        var timeZoneIdentifier: String

        static let idleInterval: TimeInterval = 30 * 60

        func continued(at now: Date, timeZone: TimeZone) -> Self {
            let idle = now.timeIntervalSince(lastEditedAt)
            if idle >= 0 && idle < Self.idleInterval {
                var next = self
                next.lastEditedAt = now
                return next
            }
            return Self(startedAt: now, lastEditedAt: now,
                localDayKey: SidebarNotebook.localDayKey(for: now, timeZone: timeZone),
                timeZoneIdentifier: timeZone.identifier)
        }

        var isValid: Bool {
            startedAt.timeIntervalSinceReferenceDate.isFinite &&
            lastEditedAt.timeIntervalSinceReferenceDate.isFinite && lastEditedAt >= startedAt &&
            localDayKey.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil &&
            TimeZone(identifier: timeZoneIdentifier) != nil
        }
    }

    /// Schema 6 adds the writing session to the existing notebook/task payload and v2
    /// delta journal. Schema 7 is reserved for a checkpoint that must not be
    /// opened by readers that would replay a quarantined journal (140/141).
    /// The flattened records API below exists only as a source-compatibility adapter
    /// for older internal callers and acceptance fixtures; it is not persisted.
    struct Contents: Codable, Equatable, Sendable {
        var notebookID = UUID()
        var days: [Day] = []
        var undatedBlocks: [Record] = []
        var taskRecords: [Record] = []
        var calculation = ""
        var words: [Word] = []
        var migratedFromLegacy = false
        var writingSession: WritingSession?
        // Optional on disk for compatibility with existing v6 snapshots.
        var partialJournalRecovery = false
        // Only a checkpoint written while foreign journals are present.
        // Their archived bytes must not override this snapshot on restart.
        var excludedJournalDigests: [Data] = []
        // A partially written last JSON line can be completed on another device.
        // Retain the exact boundary even when that line has no terminator.
        var excludedJournalLengths: [Int] = []
        var preservedExternalEdit = false

        mutating func clearJournalExclusions() {
            excludedJournalDigests.removeAll()
            excludedJournalLengths.removeAll()
        }

        var records: [Record] {
            get { undatedBlocks + days.flatMap(\.blocks) + taskRecords }
            set { replaceBlocks(newValue) }
        }

        var activeRecordID: UUID? {
            get { days.last?.blocks.last(where: { $0.kind == .note })?.id ?? undatedBlocks.last(where: { $0.kind == .note })?.id }
            set { /* Active editor identity is presentation state, not document structure. */ }
        }

        init() {}

        var memo: String {
            get { days.last?.blocks.last(where: { $0.kind == .note })?.body ?? undatedBlocks.last(where: { $0.kind == .note })?.body ?? "" }
            set {
                if let id = activeRecordID, let index = locate(id) {
                    update(index, body: newValue)
                } else if !newValue.isEmpty {
                    append(Record(body: newValue), at: Date())
                }
            }
        }

        var tasks: [Entry] {
            get { records.filter { $0.kind == .task }.map { Entry(id: $0.id, title: $0.body, done: $0.isCompleted) } }
            set {
                let retained = records.filter { $0.kind != .task }
                let old = Dictionary(uniqueKeysWithValues: records.filter { $0.kind == .task }.map { ($0.id, $0) })
                let now = Date()
                let replacements = newValue.map { item -> Record in
                    var value = old[item.id] ?? Record(id: item.id, body: item.title, kind: .task,
                                                       createdAt: now, updatedAt: now)
                    value.body = item.title
                    value.isCompleted = item.done
                    value.completedAt = item.done ? (value.completedAt ?? now) : nil
                    return value
                }
                replaceBlocks(retained + replacements)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case schemaVersion, notebookID, days, undatedBlocks, taskRecords, calculation, words, writingSession
            case records, activeRecordID, memo, tasks, partialJournalRecovery, excludedJournalDigests
            case excludedJournalLengths, preservedExternalEdit
        }

        // Only the writer's one or two nonempty, length-bound exclusions need
        // v7. Preserve older v6 snapshots that carried only a digest.
        private var requiresProtectedReplay: Bool {
            (1...2).contains(excludedJournalDigests.count) &&
            excludedJournalDigests.allSatisfy { $0.count == 32 } &&
            excludedJournalLengths.count == excludedJournalDigests.count &&
            excludedJournalLengths.allSatisfy { $0 > 0 }
        }

        mutating func decodeJournalExclusions(from decoder: Decoder, version: Int) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            do {
                excludedJournalDigests = try c.decodeIfPresent([Data].self, forKey: .excludedJournalDigests) ?? []
                excludedJournalLengths = try c.decodeIfPresent([Int].self, forKey: .excludedJournalLengths) ?? []
            } catch {
                if version == 7 { throw NotebookStorageError.unsupportedVersion(version) }
                throw error
            }
            // Do not offer an older recovery copy for an unrecognized v7.
            if version == 7 && !requiresProtectedReplay { throw NotebookStorageError.unsupportedVersion(version) }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let version = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            guard (1...7).contains(version) else { throw NotebookStorageError.unsupportedVersion(version) }
            try decodeJournalExclusions(from: decoder, version: version)
            calculation = try c.decode(String.self, forKey: .calculation)
            words = try c.decode([Word].self, forKey: .words)
            writingSession = try c.decodeIfPresent(WritingSession.self, forKey: .writingSession)
            partialJournalRecovery = try c.decodeIfPresent(Bool.self, forKey: .partialJournalRecovery) ?? false
            preservedExternalEdit = try c.decodeIfPresent(Bool.self, forKey: .preservedExternalEdit) ?? false

            if version >= 3 {
                notebookID = try c.decode(UUID.self, forKey: .notebookID)
                days = try c.decode([Day].self, forKey: .days)
                undatedBlocks = try c.decode([Record].self, forKey: .undatedBlocks)
                if version >= 4 { taskRecords = try c.decode([Record].self, forKey: .taskRecords) }
            } else if version == 1 {
                // V1 stored one memo and an ordered task array without per-item timestamps.
                // File modification time is not promoted into a fabricated historical date.
                let migrationDate = decoder.userInfo[.notebookMigrationDate] as? Date ?? Date()
                let memo = try c.decode(String.self, forKey: .memo)
                let tasks = try c.decode([Entry].self, forKey: .tasks)
                // V1 has no memo ID and can contain repeated task IDs. Only
                // synthesize missing identities, based on the original snapshot
                // and slot, so reopening an independent copy is idempotent.
                let source = (decoder.userInfo[.notebookMigrationSource] as? Data).map { SHA256.hash(data: $0) }
                func generatedID(_ slot: Int) -> UUID {
                    guard let source else { return UUID() }
                    var digest = SHA256()
                    digest.update(data: Data(source))
                    digest.update(data: Data("nearpane-v1:\(slot)".utf8))
                    var bytes = Array(digest.finalize().prefix(16))
                    bytes[6] = (bytes[6] & 0x0f) | 0x80
                    bytes[8] = (bytes[8] & 0x3f) | 0x80
                    return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
                }
                if !memo.isEmpty {
                    undatedBlocks.append(Record(id: generatedID(0), body: memo, createdAt: migrationDate,
                        updatedAt: migrationDate, dateOrigin: .unknownLegacyDate))
                }
                var used = Set(undatedBlocks.map(\.id))
                for (index, task) in tasks.enumerated() {
                    let id = used.contains(task.id) ? generatedID(index + 1) : task.id
                    used.insert(id)
                    undatedBlocks.append(Record(id: id, body: task.title, kind: .task,
                        createdAt: migrationDate, updatedAt: migrationDate,
                        isCompleted: task.done, completedAt: task.done ? migrationDate : nil,
                        dateOrigin: .unknownLegacyDate))
                }
                migratedFromLegacy = true
            } else {
                let legacy = try c.decode([Record].self, forKey: .records)
                // Only v2 derives date provenance from a v1 backup. Never
                // load a second, potentially large file for modern snapshots.
                var backup: Data?
                if let url = decoder.userInfo[.notebookLegacyBackup] as? URL,
                   try NotebookPersistence.regularFileExists(url) {
                    backup = try NotebookPersistence.read(url)
                }
                let legacyMetadata = Self.legacyMetadata(backup)
                var usedUnknown = Set<UUID>()
                var blocks = legacy.enumerated().map { index, original -> (Int, Record) in
                    var item = original
                    let matchesBackupTask = legacyMetadata.taskIDs.contains(item.id)
                    let matchesBackupMemo = item.kind == .note && item.body == legacyMetadata.memo
                    if matchesBackupTask || matchesBackupMemo {
                        item.dateOrigin = .unknownLegacyDate
                        usedUnknown.insert(item.id)
                    } else {
                        item.dateOrigin = .inferredFromTimestamp
                    }
                    return (index, item)
                }
                blocks.sort {
                    if $0.1.dateOrigin == .unknownLegacyDate || $1.1.dateOrigin == .unknownLegacyDate {
                        if $0.1.dateOrigin != $1.1.dateOrigin { return $0.1.dateOrigin == .unknownLegacyDate }
                        return $0.0 < $1.0
                    }
                    if $0.1.createdAt != $1.1.createdAt { return $0.1.createdAt < $1.1.createdAt }
                    return $0.0 < $1.0
                }
                for (_, item) in blocks {
                    if item.dateOrigin == .unknownLegacyDate {
                        undatedBlocks.append(item)
                    } else {
                        append(item, at: item.createdAt, origin: .inferredFromTimestamp)
                    }
                }
                migratedFromLegacy = true
            }
            if version < 4 {
                taskRecords = undatedBlocks.filter { $0.kind == .task } + taskRecords
                undatedBlocks.removeAll { $0.kind == .task }
                for index in days.indices {
                    taskRecords += days[index].blocks.filter { $0.kind == .task }
                    days[index].blocks.removeAll { $0.kind == .task }
                }
                days.removeAll { $0.blocks.isEmpty }
                migratedFromLegacy = true
            }
            // A v6 checkpoint must be durable before deltas include session
            // metadata. Preserve the prior snapshot before this format upgrade.
            if version < 6 { migratedFromLegacy = true }
            try validate()
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(requiresProtectedReplay ? 7 : 6, forKey: .schemaVersion)
            try c.encode(notebookID, forKey: .notebookID)
            try c.encode(days, forKey: .days)
            try c.encode(undatedBlocks, forKey: .undatedBlocks)
            try c.encode(taskRecords, forKey: .taskRecords)
            try c.encode(calculation, forKey: .calculation)
            try c.encode(words, forKey: .words)
            try c.encodeIfPresent(writingSession, forKey: .writingSession)
            if partialJournalRecovery { try c.encode(true, forKey: .partialJournalRecovery) }
            if !excludedJournalDigests.isEmpty { try c.encode(excludedJournalDigests, forKey: .excludedJournalDigests) }
            if !excludedJournalLengths.isEmpty { try c.encode(excludedJournalLengths, forKey: .excludedJournalLengths) }
            if preservedExternalEdit { try c.encode(true, forKey: .preservedExternalEdit) }
        }

        private struct LegacyMetadata {
            var memo = ""
            var taskIDs: Set<UUID> = []
        }

        private static func legacyMetadata(_ data: Data?) -> LegacyMetadata {
            guard let data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .init() }
            var result = LegacyMetadata()
            result.memo = object["memo"] as? String ?? ""
            if let tasks = object["tasks"] as? [[String: Any]] {
                result.taskIDs = Set(tasks.compactMap { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) })
            }
            return result
        }

        private mutating func append(_ item: Record, at instant: Date, origin: DateOrigin = .captured) {
            var value = item
            value.dateOrigin = origin
            let currentZone = TimeZone.current
            let zone = value.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? currentZone
            let key = value.localDayKey ?? Self.dayKey(for: instant, timeZone: zone)
            value.localDayKey = key
            value.timeZoneIdentifier = zone.identifier
            if value.kind == .task { taskRecords.append(value); return }
            if let index = days.indices.last,
               days[index].dateKey == key && days[index].timeZoneIdentifier == zone.identifier {
                days[index].blocks.append(value)
            } else {
                days.append(Day(dateKey: key, timeZoneIdentifier: zone.identifier,
                                firstEntryAt: instant, blocks: [value]))
            }
        }

        private mutating func replaceBlocks(_ values: [Record]) {
            days = []
            undatedBlocks = []
            taskRecords = []
            for value in values {
                if value.kind == .task {
                    if value.dateOrigin == .unknownLegacyDate { taskRecords.append(value) }
                    else { append(value, at: value.createdAt, origin: value.dateOrigin) }
                } else if value.dateOrigin == .unknownLegacyDate {
                    undatedBlocks.append(value)
                } else {
                    append(value, at: value.createdAt, origin: value.dateOrigin)
                }
            }
        }

        private func locate(_ id: UUID) -> (day: Int, block: Int)? {
            for day in days.indices {
                if let block = days[day].blocks.firstIndex(where: { $0.id == id }) { return (day, block) }
            }
            return nil
        }

        private mutating func update(_ index: (day: Int, block: Int), body: String) {
            days[index.day].blocks[index.block].body = body
            days[index.day].blocks[index.block].updatedAt = Date()
        }

        mutating func applyJournalUpdate(id: UUID, body: String, updatedAt: Date) -> Bool {
            if let location = locate(id) {
                guard updatedAt > days[location.day].blocks[location.block].updatedAt else { return false }
                days[location.day].blocks[location.block].body = body
                days[location.day].blocks[location.block].updatedAt = updatedAt
                return true
            }
            if let index = undatedBlocks.firstIndex(where: { $0.id == id }) {
                guard updatedAt > undatedBlocks[index].updatedAt else { return false }
                undatedBlocks[index].body = body
                undatedBlocks[index].updatedAt = updatedAt
                return true
            }
            if let index = taskRecords.firstIndex(where: { $0.id == id }) {
                guard updatedAt > taskRecords[index].updatedAt else { return false }
                taskRecords[index].body = body
                taskRecords[index].updatedAt = updatedAt
                return true
            }
            return false
        }

        private static func dayKey(for date: Date, timeZone: TimeZone) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }

        func validate() throws {
            let all = records
            guard writingSession?.isValid != false, excludedJournalDigests.count <= 2,
                  excludedJournalDigests.allSatisfy({ $0.count == 32 }),
                  excludedJournalLengths.isEmpty || excludedJournalLengths.count == excludedJournalDigests.count,
                  excludedJournalLengths.allSatisfy({ $0 >= 0 }),
                  Set(all.map(\.id)).count == all.count,
                  days.allSatisfy({ day in
                      day.dateKey.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil &&
                      TimeZone(identifier: day.timeZoneIdentifier) != nil &&
                      day.firstEntryAt.timeIntervalSinceReferenceDate.isFinite &&
                      !day.blocks.isEmpty && day.blocks.allSatisfy({ $0.kind == .note && $0.dateOrigin != .unknownLegacyDate })
                  }),
                  days.allSatisfy({ day in
                      TimeZone(identifier: day.timeZoneIdentifier) != nil &&
                      day.blocks.allSatisfy({
                          $0.localDayKey == day.dateKey &&
                          TimeZone(identifier: $0.timeZoneIdentifier ?? day.timeZoneIdentifier) != nil
                      })
                  }),
                  undatedBlocks.allSatisfy({ $0.kind == .note && $0.dateOrigin == .unknownLegacyDate && $0.localDayKey == nil }),
                  taskRecords.allSatisfy({ $0.kind == .task }),
                  all.allSatisfy({ item in
                      item.createdAt.timeIntervalSinceReferenceDate.isFinite &&
                      item.updatedAt.timeIntervalSinceReferenceDate.isFinite &&
                      (item.completedAt?.timeIntervalSinceReferenceDate.isFinite ?? true) &&
                      (item.kind == .task || (!item.isCompleted && item.completedAt == nil)) &&
                      (item.isCompleted == (item.completedAt != nil))
                  }) else { throw NotebookStorageError.invalidContents }
        }
    }

    var days: [Day] { contents.days }
    var records: [Record] { contents.records }
    var activeRecordID: UUID? { contents.activeRecordID }
    var activeRecord: Record? { activeRecordID.flatMap(record) }
    var taskRecords: [Record] { contents.taskRecords }
    /// Keep the persisted order intact; presentation puts the user's current
    /// actions first and keeps completed history available without crowding it.
    var visibleTaskRecords: [Record] {
        guard !taskDrafts.isEmpty else { return taskRecords }
        var result = taskRecords
        for draft in taskDrafts {
            if let index = result.firstIndex(where: { $0.id == draft.id }) {
                result[index] = result[index].presentingTaskDraft(draft)
            } else { result.append(draft) }
        }
        return result
    }
    var currentTasks: [Record] { visibleTaskRecords.reversed().filter { !$0.isCompleted } }
    var completedTasks: [Record] { visibleTaskRecords.reversed().filter(\.isCompleted) }
    var notebookRecords: [Record] { contents.undatedBlocks + contents.days.flatMap(\.blocks) }
    var unfinishedTasks: [Record] { contents.taskRecords.filter { $0.kind == .task && !$0.isCompleted } }

    func record(_ id: UUID) -> Record? { cachedRecord(id) }

    func records(matching query: String = "", filter: Filter = .all) -> [Record] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return contents.records.filter { item in
            guard !item.isEmpty, term.isEmpty || item.body.localizedStandardContains(term) else { return false }
            switch filter {
            case .all: return true
            case .notes: return item.kind == .note
            case .unfinished: return item.kind == .task && !item.isCompleted
            case .completed: return item.kind == .task && item.isCompleted
            }
        }
    }

    /// Creates an internal editable paragraph at the current local calendar date.
    @discardableResult func ensureCurrentWritingBlock() -> UUID? {
        ensureWritingPlaceholder()
    }

    @discardableResult func appendTextBlock() -> UUID? {
        guard readable else { return nil }
        let now = Date(), item = Record(body: "", createdAt: now, updatedAt: now)
        guard edit({ $0.appendForSidebar(item, at: now) }) else { return nil }
        return item.id
    }

    @discardableResult func appendTaskBlock(body: String = "", asynchronously: Bool = false) -> UUID? {
        guard readable else { return nil }
        let now = Date(), item = Record(body: body, kind: .task, createdAt: now, updatedAt: now,
            localDayKey: Self.localDayKey(for: now), timeZoneIdentifier: TimeZone.current.identifier)
        if item.isEmpty {
            // Several add events can arrive before the first editor mounts.
            // Reuse only a new draft, never a saved task being rewritten.
            if let draft = taskDrafts.first(where: { draft in
                draft.isEmpty && !taskRecords.contains { $0.id == draft.id }
            }) { return draft.id }
            stageTask(item)
            return item.id
        }
        guard edit(asynchronously: asynchronously, { $0.appendForSidebar(item, at: now) }) else { return nil }
        return item.id
    }

    nonisolated static func localDayKey(for date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Compatibility entry point for older record callers. All appended writing
    /// uses the same persisted editing-session rule as the continuous editor.
    @discardableResult func updateSidebarBody(_ id: UUID, body: String, asynchronously: Bool = false) -> Bool {
        guard let existing = record(id) else { return false }
        if id == activeRecordID, existing.kind == .note,
           let section = continuousProjection.sections.first(where: { $0.id == id }) {
            let change = NotebookTextProjection.difference(from: existing.body, to: body)
            let global = NotebookTextChange(range: NSRange(location: section.bodyRange.location + change.range.location,
                length: change.range.length), replacement: change.replacement)
            let next = (continuousText as NSString).replacingCharacters(in: global.range, with: global.replacement)
            return applyContinuousEdit(global, text: next, asynchronously: asynchronously)
        }
        return journalUpdateRecord(id, body: body, asynchronously: asynchronously)
    }

    func acceptRecordEdit(_ id: UUID, change: NotebookTextChange, body: String) -> NotebookTextAcceptance? {
        guard let existing = record(id), let resolved = change.rebased(onto: existing.body),
              resolved.isValid(in: existing.body) else { return nil }
        let acceptedBody = change.baseText == nil ? body :
            (existing.body as NSString).replacingCharacters(in: resolved.range, with: resolved.replacement)
        let reconciled = change.baseText != nil && !acceptedBody.utf16.elementsEqual(body.utf16)
        if existing.kind == .note {
            guard updateSidebarBody(id, body: acceptedBody, asynchronously: true) else { return nil }
            return .init(revision: !reconciled && record(id)?.body == body ? textRevision : nil)
        }
        guard updateTaskBody(existing, body: acceptedBody, change: resolved, asynchronously: true) else { return nil }
        usage?.used(.tasks)
        return .init(revision: reconciled ? nil : taskRevision)
    }

    private func updateTaskBody(_ existing: Record, body: String, change: NotebookTextChange?,
                                asynchronously: Bool) -> Bool {
        var next = existing
        next.body = body
        if next.isEmpty {
            if !existing.isEmpty || taskDrafts.contains(where: { $0.id == existing.id }) {
                stageTask(next)
                return true
            }
        }
        if taskDrafts.contains(where: { $0.id == existing.id }) {
            discardTaskDraft(existing.id)
            if contents.taskRecords.contains(where: { $0.id == existing.id }) {
                // The durable base is still the last nonempty text, not the
                // temporary blank presentation used for the native edit.
                return journalUpdateRecord(existing.id, body: body, asynchronously: asynchronously)
            }
            next.updatedAt = Date()
            return edit(asynchronously: asynchronously) { $0.appendForSidebar(next, at: next.createdAt) }
        }
        return journalUpdateRecord(existing.id, body: body, change: change, asynchronously: asynchronously)
    }

    func writingSessionForEdit(at now: Date, timeZone: TimeZone) -> WritingSession {
        contents.writingSession?.continued(at: now, timeZone: timeZone) ??
            WritingSession(startedAt: now, lastEditedAt: now,
                localDayKey: Self.localDayKey(for: now, timeZone: timeZone),
                timeZoneIdentifier: timeZone.identifier)
    }

    private static func currentDayKey() -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // Kept only for older internal acceptance harnesses; the live board uses the timeline APIs.
    @discardableResult func beginNote() -> UUID? { ensureCurrentWritingBlock() }
    @discardableResult func updateActiveBody(_ body: String) -> Bool {
        guard let id = activeRecordID else { return body.isEmpty }
        return updateRecord(id, body: body)
    }
    @discardableResult func endNote() -> Bool { readable }
    @discardableResult func focusRecord(_ id: UUID) -> Bool { record(id) != nil }

    @discardableResult func updateRecord(_ id: UUID, body: String, asynchronously: Bool = false) -> Bool {
        guard let existing = record(id) else { return false }
        if existing.kind == .task {
            return updateTaskBody(existing, body: body, change: nil, asynchronously: asynchronously)
        }
        return journalUpdateRecord(id, body: body, asynchronously: asynchronously)
    }

    @discardableResult func createTask(body: String) -> UUID? { appendTaskBlock(body: body) }

    @discardableResult func convertRecord(_ id: UUID, to kind: RecordKind, activate: Bool = true) -> Bool {
        guard record(id) != nil else { return false }
        return edit { data in
            data.records = data.records.map { original in
                guard original.id == id else { return original }
                var item = original
                item.kind = kind
                item.isCompleted = false
                item.completedAt = nil
                item.updatedAt = Date()
                return item
            }
        }
    }

    @discardableResult func setCompleted(_ id: UUID, completed: Bool, asynchronously: Bool = false) -> Bool {
        guard let item = record(id), item.kind == .task else { return false }
        guard item.isCompleted != completed else { return asynchronously || !hasUnsavedChanges || retrySave() }
        let now = Date()
        return setTaskCompletion(id, completedAt: completed ? now : nil, updatedAt: now, asynchronously: asynchronously)
    }

    /// Restoring a previous completion must preserve its actual completion time.
    @discardableResult func setTaskCompletion(_ id: UUID, completedAt: Date?, updatedAt: Date,
                                              asynchronously: Bool) -> Bool {
        guard let index = taskRecords.firstIndex(where: { $0.id == id }) else { return false }
        let accepted = edit(asynchronously: asynchronously) { data in
            data.taskRecords[index].isCompleted = completedAt != nil
            data.taskRecords[index].completedAt = completedAt
            data.taskRecords[index].updatedAt = updatedAt
        }
        if accepted { usage?.used(.tasks) }
        return accepted
    }

    @discardableResult func deleteRecord(_ id: UUID, asynchronously: Bool = false) -> Bool {
        discardTaskDraft(id)
        return edit(asynchronously: asynchronously) { data in
            data.removeForSidebar(id)
        }
    }

    func search(_ query: String) -> [(day: Day?, block: Record)] {
        let projection = continuousProjection
        let ranges = NotebookTextSearch.ranges(in: projection.text, query: query, dayBreaks: projection.dayBreaks) ?? []
        var matching = Set<UUID>(), sectionIndex = 0
        for span in ranges {
            while sectionIndex < projection.sections.count,
                  NSMaxRange(projection.sections[sectionIndex].bodyRange) <= span.location { sectionIndex += 1 }
            var index = sectionIndex
            while index < projection.sections.count,
                  projection.sections[index].bodyRange.location < NSMaxRange(span) {
                let section = projection.sections[index]
                if NSIntersectionRange(section.bodyRange, span).length > 0 { matching.insert(section.id) }
                index += 1
            }
        }
        var result: [(Day?, Record)] = contents.undatedBlocks.filter { matching.contains($0.id) }.map { (nil, $0) }
        for day in contents.days {
            for block in day.blocks where matching.contains(block.id) {
                result.append((day, block))
            }
        }
        return result
    }
}

extension SidebarNotebook.Contents {
    mutating func appendForSidebar(_ item: SidebarNotebook.Record, at date: Date) {
        appendForSidebarInternal(item, at: date)
    }
    mutating func appendForSidebarInternal(_ item: SidebarNotebook.Record, at date: Date) {
        var copy = self
        let now = date
        let zone = item.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
        let key = item.localDayKey ?? SidebarNotebook.localDayKey(for: date, timeZone: zone)
        var stored = item
        stored.localDayKey = key
        stored.timeZoneIdentifier = zone.identifier
        if stored.kind == .task {
            copy.taskRecords.append(copyDateOrigin(stored))
            self = copy
            return
        }
        // A notebook is append-ordered, including travel or clock changes.
        // Returning to an earlier local date must not insert text into history.
        if let index = copy.days.indices.last,
           copy.days[index].dateKey == key && copy.days[index].timeZoneIdentifier == zone.identifier {
            copy.days[index].blocks.append(copyDateOrigin(stored))
        } else {
            copy.days.append(.init(dateKey: key, timeZoneIdentifier: zone.identifier,
                                   firstEntryAt: now, blocks: [copyDateOrigin(stored)]))
        }
        self = copy
    }
    func copyDateOrigin(_ item: SidebarNotebook.Record) -> SidebarNotebook.Record {
        var value = item
        value.dateOrigin = .captured
        return value
    }
    static func dayKeyForSidebar(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    func locationForSidebar(_ id: UUID) -> (day: Int, block: Int)? {
        for day in days.indices {
            if let block = days[day].blocks.firstIndex(where: { $0.id == id }) { return (day, block) }
        }
        if let block = undatedBlocks.firstIndex(where: { $0.id == id }) { return (-1, block) }
        if let block = taskRecords.firstIndex(where: { $0.id == id }) { return (-2, block) }
        return nil
    }
    mutating func updateForSidebar(_ location: (day: Int, block: Int), body: String) {
        mutateForSidebar(location) { item in item.body = body; item.updatedAt = Date() }
    }
    mutating func mutateForSidebar(_ location: (day: Int, block: Int), _ body: (inout SidebarNotebook.Record) -> Void) {
        if location.day == -2 {
            taskRecords[location.block].withMutation(body)
        } else if location.day == -1 {
            undatedBlocks[location.block].withMutation(body)
        } else {
            days[location.day].blocks[location.block].withMutation(body)
        }
    }
    mutating func removeForSidebar(_ id: UUID) {
        if let location = locationForSidebar(id) {
            if location.day == -2 {
                taskRecords.remove(at: location.block)
            } else if location.day == -1 {
                undatedBlocks.remove(at: location.block)
            } else {
                days[location.day].blocks.remove(at: location.block)
                if days[location.day].blocks.isEmpty { days.remove(at: location.day) }
            }
        }
    }
}

private extension SidebarNotebook.Record {
    mutating func withMutation(_ body: (inout SidebarNotebook.Record) -> Void) { body(&self) }
}

extension SidebarNotebook.Record {
    /// An empty editing buffer owns only the text. Completion and timestamps
    /// still belong to the saved task, including undo/redo from another view.
    func presentingTaskDraft(_ draft: Self) -> Self {
        var visible = self
        visible.body = draft.body
        return visible
    }
}
