import Foundation

/// Opt-in diagnostics for the real product path. These observations never grant
/// dispatch permission, synthesize an input, or replace a physical result.
@MainActor enum IndependentStageTrace {
    /// Installed only by the isolated acceptance process. Production-timing
    /// runs retain four existing lifecycle events without diagnostic stderr I/O.
    static var acceptanceNavigation: (@MainActor ([String: Any]) -> Void)?

    static func record(_ phase: String, _ fields: [String: Any] = [:]) {
        RapidStageSelectionEvidence.active?.navigation(phase, fields)
        let diagnostic = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] != nil
        let capture = acceptanceNavigation != nil &&
            ["navigation-selection-accepted", "navigation-dequeue", "navigation-job-finished", "navigation-user-activity-end"].contains(phase)
        guard diagnostic || capture else { return }
        var event = fields
        event["event"] = "independentStageProduct"
        event["phase"] = phase
        event["uptime"] = ProcessInfo.processInfo.systemUptime
        if capture { acceptanceNavigation?(event) }
        guard diagnostic else { return }
        guard var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys]) else { return }
        data.append(0x0a)
        try? FileHandle.standardError.write(contentsOf: data)
    }
}
