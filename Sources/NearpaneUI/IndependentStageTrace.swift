import Foundation

/// Opt-in diagnostics for the real product path. These observations never grant
/// dispatch permission, synthesize an input, or replace a physical result.
@MainActor enum IndependentStageTrace {
    /// Installed only by the isolated acceptance process. Production-timing
    /// runs retain existing lifecycle events and bounded rejection scalars
    /// without diagnostic stderr I/O or additional window reads.
    static var acceptanceNavigation: (@MainActor ([String: Any]) -> Void)?

    private static let navigationPhases: Set<String> = ["navigation-selection-accepted", "navigation-dequeue",
        "navigation-job-finished", "navigation-user-activity-end", "preview-capture-stop-pending",
        "preview-capture-suspension-timeout", "navigation-preview-drain-began", "navigation-preview-drain-ended",
        "navigation-system-confirmation", "navigation-selection-began"]
    private static let timingPhases: Set<String> = ["witness-read-completed"]
    private static let rejectionPhases: Set<String> = ["witness-read-rejected", "host-freeze",
        "navigation-job-failed", "group-choice-activation-error"]

    static func acceptanceRejection(_ phase: String, fields: [String: Any]) -> [String: Any]? {
        guard rejectionPhases.contains(phase) else { return nil }
        var result: [String: Any] = ["rejection": true]
        func string(_ key: String, _ value: Any?) {
            if let value = value as? String { result[key] = String(value.prefix(256)) }
        }
        for key in ["step", "reason", "errorType", "observationPhase", "job", "epoch"] { string(key, fields[key]) }
        for key in ["pid", "window", "sequence", "bindings", "claims", "durationMS", "hostRevision"] {
            if let value = fields[key] as? NSNumber { result[key] = value }
        }
        let guardFacts = fields["guardRejection"] as? [String: Any]
        string("guardReason", guardFacts?["reason"])
        string("availabilityReason", (guardFacts?["availability"] as? [String: Any])?["reason"])
        for mode in ["ordinary", "restoring"] {
            let facts = guardFacts?[mode] as? [String: Any]
            string(mode + "Reason", facts?["reason"])
            string(mode + "AvailabilityReason", (facts?["availability"] as? [String: Any])?["reason"])
        }
        let roster = fields["rosterRejection"] as? [String: Any]
        string("rosterReason", roster?["reason"])
        string("rosterErrorType", roster?["errorType"])
        string("rosterErrorCode", roster?["errorCode"])
        if let code = roster?["errorCode"] as? NSNumber { result["rosterErrorCode"] = code }
        // Before the first binding, the outer reading key is still unset.
        // Preserve the candidate from the failed roster read without replacing it.
        if let pid = roster?["pid"] as? NSNumber { result["rosterPID"] = pid }
        if let window = roster?["window"] as? NSNumber { result["rosterWindow"] = window }
        let source = fields["source"] as? [String: Any]
        string("sourceFunction", source?["function"])
        if let line = source?["line"] as? NSNumber { result["sourceLine"] = line }
        return result
    }

    /// These timings already exist in the real read. Retain only small numeric
    /// summaries in the isolated measurement; no additional query or stderr I/O.
    static func acceptanceTiming(_ phase: String, fields: [String: Any]) -> [String: Any]? {
        guard timingPhases.contains(phase) else { return nil }
        var result: [String: Any] = [:]
        for key in ["sequence", "durationMS", "boundFallbackMS", "openingDirectoryMS", "bindingMS",
                    "physicalWindowsMS", "closingDirectoryMS", "sharedOpeningDirectory",
                    "inheritedOpeningDirectory", "preparedInitialDirectory", "boundDirectory"] {
            if let value = fields[key] as? NSNumber { result[key] = value }
        }
        return result
    }

    static func record(_ phase: String, _ fields: [String: Any] = [:]) {
        RapidStageSelectionEvidence.active?.navigation(phase, fields)
        let diagnostic = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
        let capture = acceptanceNavigation != nil &&
            (navigationPhases.contains(phase) || rejectionPhases.contains(phase) || timingPhases.contains(phase))
        guard diagnostic || capture else { return }
        var event = fields
        event["event"] = "independentStageProduct"
        event["phase"] = phase
        event["uptime"] = ProcessInfo.processInfo.systemUptime
        if capture {
            if var rejection = acceptanceRejection(phase, fields: fields) {
                rejection["event"] = event["event"]; rejection["phase"] = phase; rejection["uptime"] = event["uptime"]
                // This identifies the input current when a rejection was seen;
                // an older idle read may be the rejecting operation.
                rejection["selectionAtObservation"] = NativeSidebarNavigation.shared.generation.uuidString
                acceptanceNavigation?(rejection)
            } else if var timing = acceptanceTiming(phase, fields: fields) {
                timing["event"] = event["event"]; timing["phase"] = phase; timing["uptime"] = event["uptime"]
                timing["selectionAtObservation"] = NativeSidebarNavigation.shared.generation.uuidString
                acceptanceNavigation?(timing)
            } else { acceptanceNavigation?(event) }
        }
        guard diagnostic else { return }
        guard var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) else { return }
        data.append(0x0a)
        try? FileHandle.standardError.write(contentsOf: data)
    }
}
