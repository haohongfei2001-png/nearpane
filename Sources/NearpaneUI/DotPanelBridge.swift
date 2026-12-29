/// Visibility changes must never be interpreted as a request to end a session.
@MainActor protocol DotPanelLifecycle: AnyObject {
    func setModuleEnabled(_ enabled: Bool)
    func hide()
    func stop()
}

extension DotPanelLifecycle {
    func setModuleEnabled(_ enabled: Bool) {
        if !enabled { stop() }
    }
}
