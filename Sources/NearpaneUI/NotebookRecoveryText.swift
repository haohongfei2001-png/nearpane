import Foundation

/// Use the validated read-only projection. Never instantiate a second writer,
/// compact a live journal or copy a partial replay into the history.
public enum NotebookRecoveryText {
    public static func read(in root: URL) throws -> String {
        let contents = try SidebarNotebook.retainedContents(in: root)
        guard !contents.partialJournalRecovery else { throw CocoaError(.fileReadCorruptFile) }
        var output = ""
        var lastDate: String?
        for entry in contents.records where entry.kind == .note && !entry.body.isEmpty {
            let date = entry.localDayKey ?? "日期不详"
            if lastDate != date {
                if !output.isEmpty { output += "\n" }
                output += "[\(date)]\n"
                lastDate = date
            }
            output += entry.body + "\n"
        }
        if !contents.taskRecords.isEmpty {
            output += "\n待办\n"
            for entry in contents.taskRecords {
                output += (entry.isCompleted ? "[x] " : "[ ] ") + entry.body + "\n"
            }
        }
        return output
    }
}
