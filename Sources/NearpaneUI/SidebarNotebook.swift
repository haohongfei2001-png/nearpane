import AppKit
import NearpaneCore
import SwiftUI

/// The registry controls visibility. Private text stays inside the profile and never enters the Host bus.
@MainActor final class NotebookModule: HostModule {
    private let finished: () -> Void
    init(finished: @escaping () -> Void = {}) { self.finished = finished }
    func start() throws {}
    func stop() { finished() }
    func suspend() {}
    func resume() throws {}
    func perform(_ action: ModuleAction) throws {}
    func snapshot() throws -> ModuleProjection { .init(message: "") }
}

/// The active profile owns one continuous notebook, its calculation draft and vocabulary.
@MainActor @Observable final class SidebarNotebook {
    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        var title: String
        var done = false
    }
    struct Word: Codable, Identifiable, Equatable {
        var id = UUID()
        let source: String
        let translation: String
        let language: String
        var sourceLanguage: String?
        var providerVersion: String?
        var committedAt: Date?
        var requestID: UUID?
        var sourceSHA256: String?

        var normalizedSource: String {
            source.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
        }
    }
    private let file: URL
    private let recoveryFile: URL
    private let legacyFile: URL
    private let journalFile: URL
    private let migrateOnLoad: Bool
    private var pendingLegacyBackup: Data?
    private var pendingLegacyVersion = 1
    private var hasUnpersistedBlocks = false
    private var recoverableContents: Contents?
    private var blockLocations: [UUID: (day: Int, block: Int)] = [:]
    private var undatedBlockLocations: [UUID: Int] = [:]
    private var taskLocations: [UUID: Int] = [:]
    private var blockRecords: [UUID: Record] = [:]
    @ObservationIgnored var continuousProjectionCache: NotebookTextProjection?
    private(set) var contents = Contents()
    private(set) var issue: String?
    private(set) var readable = true
    private(set) var hasUnsavedChanges = false
    private(set) var recoveryAvailable = false
    // Actual interaction starts the current board session. Merely loading the
    // continuous notebook, its always-present writing block, hover or focus
    // does not. Presentation changes do not terminate an ongoing read/edit.
    private(set) var isUsingBoard = false
    func markBoardInUse() {
        guard readable else { return }
        isUsingBoard = true
    }
    func finishBoardUse() { isUsingBoard = false }
    // A task's live native editor owns this short interaction. Completing a
    // checkbox is not an editing session, and an old editor cannot end a new one.
    private var taskEditorID: ObjectIdentifier?
    var isUsingTasksBoard: Bool { taskEditorID != nil }
    func markTasksBoardInUse(_ editor: NSTextView) {
        guard readable, let window = editor.window, window.isKeyWindow,
              window.firstResponder === editor else { return }
        let identity = ObjectIdentifier(editor)
        if taskEditorID != identity { taskEditorID = identity }
    }
    func finishTasksBoardUse(_ editor: NSTextView) {
        guard taskEditorID == ObjectIdentifier(editor) else { return }
        taskEditorID = nil
    }
    func finishTasksBoardUse() { taskEditorID = nil }
    init(directory: URL, migrateOnLoad: Bool = true) {
        self.migrateOnLoad = migrateOnLoad
        file = directory.appendingPathComponent("sidebar-notebook.json")
        recoveryFile = directory.appendingPathComponent("sidebar-notebook.recovery.json")
        legacyFile = directory.appendingPathComponent("sidebar-notebook.v1-backup.json")
        journalFile = directory.appendingPathComponent("sidebar-notebook.journal-v1.jsonl")
        do {
            let data = try Data(contentsOf: file)
            let decoder = JSONDecoder()
            decoder.userInfo[.notebookMigrationDate] =
                (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]) as? Date ?? Date()
            // A v1 backup carries the only trustworthy signal that some v2 timestamps
            // were generated from a file-level migration date rather than item history.
            decoder.userInfo[.notebookLegacyBackup] = try? Data(contentsOf: legacyFile)
            contents = try decoder.decode(Contents.self, from: data)
            try contents.validate()
            if contents.migratedFromLegacy {
                pendingLegacyBackup = data
                pendingLegacyVersion = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["schemaVersion"] as? Int ?? 1
                hasUnsavedChanges = migrateOnLoad
            }
            replayJournalIfNeeded()
            if migrateOnLoad, pendingLegacyBackup != nil { _ = retrySave() }
        } catch let error as NotebookStorageError {
            readable = false
            issue = error.errorDescription
            if case .unsupportedVersion = error { return }
            findRecoveryCopy()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // A missing primary beside an existing recovery copy is not a new notebook.
            if FileManager.default.fileExists(atPath: recoveryFile.path) ||
                FileManager.default.fileExists(atPath: journalFile.path) {
                readable = false
                issue = "记录文件暂时不可用。恢复副本和增量写入记录均已保留。"
                findRecoveryCopy()
            }
        } catch {
            readable = false
            issue = "暂时无法打开已保存的工具资料。原文件已保留。"
            findRecoveryCopy()
        }
        rebuildBlockIndex()
    }

    func cachedRecord(_ id: UUID) -> Record? { blockRecords[id] }

    @discardableResult func ensureWritingPlaceholder() -> UUID? {
        guard readable else { return nil }
        let now = Date()
        let today = Self.localDayKey(for: now)
        if let last = contents.days.last(where: {
            $0.dateKey == today && $0.timeZoneIdentifier == TimeZone.current.identifier
        })?.blocks.last, last.kind == .note { return last.id }
        let item = Record(body: "", createdAt: now, updatedAt: now, joinsPrevious: true)
        contents.appendForSidebar(item, at: now)
        rebuildBlockIndex()
        // An empty placeholder is editor state, not user content. Do not write
        // it or migrate a legacy file merely because the panel calculated layout.
        hasUnpersistedBlocks = true
        return item.id
    }

    /// Panel geometry may instantiate the lazy notebook while the module is
    /// disabled. Commit migration and replayed journal changes only when opened.
    @discardableResult func activate() -> Bool {
        guard readable else { return false }
        guard contents.migratedFromLegacy || pendingLegacyBackup != nil || hasUnsavedChanges else { return true }
        hasUnsavedChanges = true
        return retrySave()
    }

    func rebuildBlockIndex() {
        continuousProjectionCache = nil
        var locations: [UUID: (day: Int, block: Int)] = [:]
        var undatedLocations: [UUID: Int] = [:]
        var records: [UUID: Record] = [:]
        var tasks: [UUID: Int] = [:]
        for (dayIndex, day) in contents.days.enumerated() {
            for (blockIndex, block) in day.blocks.enumerated() {
                locations[block.id] = (dayIndex, blockIndex)
                records[block.id] = block
            }
        }
        for (index, block) in contents.undatedBlocks.enumerated() {
            undatedLocations[block.id] = index
            records[block.id] = block
        }
        for (index, block) in contents.taskRecords.enumerated() {
            tasks[block.id] = index
            records[block.id] = block
        }
        taskLocations = tasks
        blockLocations = locations
        undatedBlockLocations = undatedLocations
        blockRecords = records
    }

    func words(matching query: String) -> [Word] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return contents.words }
        return contents.words.filter { $0.source.localizedStandardContains(term) || $0.translation.localizedStandardContains(term) }
    }

    /// A saved answer can stand on its own only for the same text and known translation direction.
    func savedTranslation(for source: String, from: String, to: String) -> String? {
        guard readable else { return nil }
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let answers = Set(contents.words.compactMap { word -> String? in
            guard word.sourceLanguage == from, word.language == to,
                  word.source.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return nil }
            let answer = word.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            return answer.isEmpty ? nil : answer
        })
        return answers.count == 1 ? answers.first : nil
    }

    func diskWord(for request: UUID) throws -> Word? {
        do {
            return try JSONDecoder().decode(Contents.self, from: Data(contentsOf: file)).words.first { $0.requestID == request }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    func commit(_ request: TranslationRequest, answer: String, from: String, to: String, provider: String) throws -> Word {
        if let saved = try diskWord(for: request.id) { return saved }
        let word = Word(source: request.source, translation: answer, language: to, sourceLanguage: from,
                        providerVersion: provider, committedAt: Date(), requestID: request.id, sourceSHA256: request.hash)
        guard edit({ data in
            data.words.removeAll { $0.normalizedSource == word.normalizedSource && $0.language == to &&
                $0.sourceLanguage == from && $0.providerVersion == provider }
            data.words.insert(word, at: 0)
        }), let readback = try diskWord(for: request.id), readback == word else { throw CocoaError(.fileWriteUnknown) }
        return readback
    }

    @discardableResult func edit(_ body: (inout Contents) -> Void) -> Bool {
        guard readable else { return false }
        var next = contents
        body(&next)
        guard next != contents || hasUnsavedChanges else { return true }
        do { try next.validate() }
        catch { issue = "无法保存这次更改：" + error.localizedDescription; return false }
        // Keep the user's text visible if a disk write fails; retry never needs retyping.
        contents = next
        rebuildBlockIndex()
        hasUnsavedChanges = true
        return retrySave()
    }

    /// Text edits are appended as small, synchronised write-ahead records. The
    /// full document is compacted on structural changes, startup replay, or size limit.
    @discardableResult func journalUpdateRecord(_ id: UUID, body: String) -> Bool {
        guard readable else { return false }
        guard var current = blockRecords[id] else { return false }
        guard current.body != body else { return !hasUnsavedChanges || retrySave() }
        let updatedAt = Date()
        // Mutate the unique document storage directly. No flattening, full-document
        // copy, or whole-history validation is performed for an ordinary keystroke.
        if let location = blockLocations[id] {
            guard contents.days.indices.contains(location.day),
                  contents.days[location.day].blocks.indices.contains(location.block),
                  contents.days[location.day].blocks[location.block].id == id else { return false }
            contents.days[location.day].blocks[location.block].body = body
            contents.days[location.day].blocks[location.block].updatedAt = updatedAt
        } else if let index = undatedBlockLocations[id], contents.undatedBlocks.indices.contains(index),
                  contents.undatedBlocks[index].id == id {
            contents.undatedBlocks[index].body = body
            contents.undatedBlocks[index].updatedAt = updatedAt
        } else if let index = taskLocations[id], contents.taskRecords.indices.contains(index),
                  contents.taskRecords[index].id == id {
            contents.taskRecords[index].body = body
            contents.taskRecords[index].updatedAt = updatedAt
        } else {
            return false
        }
        current.body = body
        current.updatedAt = updatedAt
        blockRecords[id] = current
        continuousProjectionCache = nil

        // If the edited block is still an in-memory placeholder or the legacy
        // schema has not been committed, write a complete snapshot only after
        // updating memory. A failed save must never discard the latest text.
        if pendingLegacyBackup != nil || hasUnsavedChanges || hasUnpersistedBlocks {
            hasUnsavedChanges = true
            return retrySave()
        }
        do {
            try appendJournalEntry(.init(blockID: id, body: body, updatedAt: updatedAt))
            hasUnsavedChanges = false // the write-ahead journal has been synchronised
            issue = nil
            let attributes = try? FileManager.default.attributesOfItem(atPath: journalFile.path)
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            if size >= 1_048_576 { return retrySave() }
            return true
        } catch {
            hasUnsavedChanges = true
            issue = "增量保存失败：" + error.localizedDescription
            return false
        }
    }

    @discardableResult func retrySave() -> Bool {
        guard readable else { return false }
        do {
            try contents.validate()
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            if let original = pendingLegacyBackup {
                let versionedBackup = file.deletingLastPathComponent()
                    .appendingPathComponent("sidebar-notebook.v\(pendingLegacyVersion)-backup.json")
                let destination: URL
                if FileManager.default.fileExists(atPath: versionedBackup.path),
                   (try Data(contentsOf: versionedBackup)) != original {
                    destination = file.deletingLastPathComponent()
                        .appendingPathComponent("sidebar-notebook.v\(pendingLegacyVersion)-backup-" + UUID().uuidString + ".json")
                } else { destination = versionedBackup }
                if !FileManager.default.fileExists(atPath: destination.path) {
                    try original.write(to: destination, options: .withoutOverwriting)
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
                    try synchronizeFile(destination)
                }
                pendingLegacyBackup = nil
            }
            let data = try JSONEncoder().encode(contents)
            try writeDocument(data, to: file)
            hasUnpersistedBlocks = false
            hasUnsavedChanges = false
            contents.migratedFromLegacy = false
            issue = nil
            // Keep the journal until both snapshots are durable. An interrupted
            // compaction must not regress the older recovery mirror.
            do {
                try writeDocument(data, to: recoveryFile)
                try? FileManager.default.removeItem(at: journalFile)
            } catch { issue = "记录已保存，但恢复副本暂时无法更新。" }
            return true
        } catch { issue = "保存失败：" + error.localizedDescription; return false }
    }

    /// Recovery is explicit, so an unreadable or newer primary is never silently overwritten.
    @discardableResult func recoverLastSavedCopy() -> Bool {
        guard !readable, recoveryAvailable, let recovered = recoverableContents else { return false }
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                let preserved = file.deletingLastPathComponent()
                    .appendingPathComponent("sidebar-notebook.unreadable-" + UUID().uuidString + ".json")
                try FileManager.default.copyItem(at: file, to: preserved)
            }
            let data = try JSONEncoder().encode(recovered)
            try writeDocument(data, to: file)
            try writeDocument(data, to: recoveryFile)
            try? FileManager.default.removeItem(at: journalFile)
            contents = recovered
            rebuildBlockIndex()
            readable = true
            hasUnsavedChanges = false
            recoveryAvailable = false
            recoverableContents = nil
            issue = nil
            return true
        } catch { issue = "暂时无法恢复记录：" + error.localizedDescription; return false }
    }

    private func findRecoveryCopy() {
        guard let data = try? Data(contentsOf: recoveryFile),
              var recovered = try? JSONDecoder().decode(Contents.self, from: data) else { return }
        _ = applyJournal(to: &recovered)
        guard (try? recovered.validate()) != nil else { return }
        recoverableContents = recovered
        recoveryAvailable = true
    }

    private struct JournalEntry: Codable {
        let blockID: UUID
        let body: String
        let updatedAt: Date
    }

    private func appendJournalEntry(_ entry: JournalEntry) throws {
        try FileManager.default.createDirectory(at: journalFile.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !FileManager.default.fileExists(atPath: journalFile.path) {
            guard FileManager.default.createFile(atPath: journalFile.path, contents: nil,
                attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        }
        var data = try JSONEncoder().encode(entry)
        data.append(0x0A)
        let handle = try FileHandle(forWritingTo: journalFile)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        try handle.synchronize()
    }

    @discardableResult private func applyJournal(to target: inout Contents) -> Bool {
        guard let data = try? Data(contentsOf: journalFile), !data.isEmpty else { return false }
        var applied = false
        var invalidLine = false
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            guard let entry = try? JSONDecoder().decode(JournalEntry.self, from: Data(line)) else {
                invalidLine = true
                continue
            }
            if target.applyJournalUpdate(id: entry.blockID, body: entry.body, updatedAt: entry.updatedAt) {
                applied = true
            }
        }
        if invalidLine {
            let preserved = journalFile.deletingLastPathComponent()
                .appendingPathComponent("sidebar-notebook.journal-preserved-" + UUID().uuidString + ".jsonl")
            try? data.write(to: preserved, options: .withoutOverwriting)
        }
        return applied
    }

    private func replayJournalIfNeeded() {
        var replayed = contents
        guard applyJournal(to: &replayed) else { return }
        do {
            try replayed.validate()
            contents = replayed
            rebuildBlockIndex()
            hasUnsavedChanges = true
            if migrateOnLoad { _ = retrySave() }
        } catch {
            issue = "增量写入记录无法合并：" + error.localizedDescription
            hasUnsavedChanges = true
        }
    }

    private func writeDocument(_ data: Data, to destination: URL) throws {
        try data.write(to: destination, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        try synchronizeFile(destination)
    }

    private func synchronizeFile(_ destination: URL) throws {
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        try handle.synchronize()
    }
}

/// A numeric expression in the note never executes code or resolves variable names.
enum NoteArithmetic {
    private enum ParseError: Error { case invalid }
    static func result(_ text: String) -> String? {
        var parser = Parser(input: Array(text.replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-")))
        guard let number = try? parser.expression(), parser.next == nil, !number.isNaN else { return nil }
        return NSDecimalNumber(decimal: number).stringValue
    }
    private struct Parser {
        let input: [Character]
        var position = 0
        var depth = 0
        var next: Character? {
            mutating get {
                while position < input.count && input[position].isWhitespace { position += 1 }
                return position < input.count ? input[position] : nil
            }
        }
        mutating func expression() throws -> Decimal {
            var value = try term()
            while let op = next, op == "+" || op == "-" {
                position += 1
                let other = try term()
                value = op == "+" ? value + other : value - other
            }
            return value
        }
        mutating func term() throws -> Decimal {
            var value = try factor()
            while let op = next, op == "*" || op == "/" {
                position += 1
                let other = try factor()
                guard op != "/" || other != 0 else { throw ParseError.invalid }
                value = op == "*" ? value * other : value / other
            }
            return value
        }
        mutating func factor() throws -> Decimal {
            var negative = false
            while let op = next, op == "-" || op == "+" {
                if op == "-" { negative.toggle() }
                position += 1
            }
            let value: Decimal
            if next == "(" {
                guard depth < 64 else { throw ParseError.invalid }
                position += 1
                depth += 1
                value = try expression()
                guard next == ")" else { throw ParseError.invalid }
                position += 1
                depth -= 1
            } else {
                let start = position
                while position < input.count && ("0123456789.".contains(input[position])) { position += 1 }
                let token = String(input[start..<position])
                guard token.contains(where: { $0.isNumber }), token.filter({ $0 == "." }).count <= 1,
                      let parsed = Decimal(string: token, locale: Locale(identifier: "en_US_POSIX")) else { throw ParseError.invalid }
                value = parsed
            }
            return negative ? -value : value
        }
    }
}

private typealias NotebookState<T> = State<T>

struct WordbookSection: View {
    let notebook: SidebarNotebook
    @NotebookState private var query = ""

    var body: some View {
        DisclosureGroup("单词本") {
            if !notebook.readable {
                Text(notebook.issue ?? "暂时无法打开单词本。").font(.caption)
            } else if notebook.contents.words.isEmpty {
                Text("尚无查询记录").font(.caption)
            } else {
                HStack {
                    TextField("查找原文或译文", text: $query)
                        .accessibilityIdentifier("wordbook-search")
                    if !query.isEmpty {
                        Button("清除搜索") { query = "" }.buttonStyle(.borderless)
                    }
                }
                let matches = notebook.words(matching: query)
                if matches.isEmpty { Text("没有匹配的词条").font(.caption) }
                ForEach(matches) { word in
                    LabeledContent(word.source, value: word.translation).textSelection(.enabled)
                }
            }
        }
    }
}
