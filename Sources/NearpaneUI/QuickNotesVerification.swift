#if DEBUG
import Foundation
import NearpaneCore

/// Read-only observations and explicitly labelled seed content for the isolated
/// native acceptance profile. This mirrors the timeline document, not a second store.
public struct QuickNotesVerificationRecord: Codable, Equatable, Sendable {
    public let id: UUID
    public let body: String
    public let kind: String
    public let createdAt: Date
    public let updatedAt: Date
    public let isCompleted: Bool
    public let completedAt: Date?
    public let dateOrigin: String
    public let localDayKey: String?
    public let timeZoneIdentifier: String?
}

public struct QuickNotesVerificationState: Codable, Equatable, Sendable {
    public let notebookID: UUID
    public let dayKeys: [String]
    public let undatedRecordIDs: [UUID]
    public let records: [QuickNotesVerificationRecord]
    public let calculation: String
    public let wordSources: [String]
    public let readable: Bool
    public let hasUnsavedChanges: Bool
}

extension EmbeddedModules {
    @MainActor public var quickNotesVerificationPriority: Int {
        sidebarUsage.priority(of: BuiltinCatalog.memo)
    }

    @MainActor public var quickNotesVerificationState: QuickNotesVerificationState {
        Self.quickNotesState(notebook)
    }

    @MainActor public func quickNotesVerificationReload(directory: URL) -> QuickNotesVerificationState {
        Self.quickNotesState(SidebarNotebook(directory: directory))
    }

    @MainActor @discardableResult public func quickNotesActivate() -> Bool {
        guard NativeVerificationAccessibility.isEnabled else { return false }
        return notebook.activate()
    }

    @MainActor @discardableResult public func quickNotesEnsureCurrentWritingBlock() -> UUID? {
        guard NativeVerificationAccessibility.isEnabled else { return nil }
        return notebook.ensureCurrentWritingBlock()
    }

    @MainActor @discardableResult public func quickNotesAppendTextBlock() -> UUID? {
        guard NativeVerificationAccessibility.isEnabled else { return nil }
        return notebook.appendTextBlock()
    }

    @MainActor @discardableResult public func quickNotesAppendTaskBlock(_ body: String = "") -> UUID? {
        guard NativeVerificationAccessibility.isEnabled else { return nil }
        return notebook.appendTaskBlock(body: body)
    }

    @MainActor @discardableResult public func quickNotesUpdateRecord(_ id: UUID, body: String) -> Bool {
        guard NativeVerificationAccessibility.isEnabled else { return false }
        return notebook.updateRecord(id, body: body)
    }

    @MainActor @discardableResult public func quickNotesSetCompleted(_ id: UUID, completed: Bool) -> Bool {
        guard NativeVerificationAccessibility.isEnabled else { return false }
        return notebook.setCompleted(id, completed: completed)
    }

    @MainActor public func quickNotesSearch(_ query: String) -> [UUID] {
        guard NativeVerificationAccessibility.isEnabled else { return [] }
        return notebook.search(query).map { $0.block.id }
    }

    @MainActor private static func quickNotesState(_ source: SidebarNotebook) -> QuickNotesVerificationState {
        QuickNotesVerificationState(
            notebookID: source.contents.notebookID,
            dayKeys: source.days.map(\.dateKey),
            undatedRecordIDs: source.contents.undatedBlocks.map(\.id),
            records: source.records.map {
                .init(id: $0.id, body: $0.body, kind: $0.kind.rawValue,
                      createdAt: $0.createdAt, updatedAt: $0.updatedAt,
                      isCompleted: $0.isCompleted, completedAt: $0.completedAt,
                      dateOrigin: $0.dateOrigin.rawValue,
                      localDayKey: $0.localDayKey, timeZoneIdentifier: $0.timeZoneIdentifier)
            },
            calculation: source.contents.calculation,
            wordSources: source.contents.words.map(\.source),
            readable: source.readable,
            hasUnsavedChanges: source.hasUnsavedChanges)
    }
}
#endif
