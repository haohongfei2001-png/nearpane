/// Visibility changes must never be interpreted as a request to end a session.
@MainActor protocol DotPanelLifecycle: AnyObject {
    func hide()
    func stop()
}
