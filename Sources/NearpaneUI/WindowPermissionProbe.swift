import CoreGraphics
import Foundation

/// Many cards can draw in a single frame. A denial prevents every one from
/// reading pixels, so they can share it briefly. A grant is always checked live.
@MainActor final class WindowPermissionProbe {
    static let screen = WindowPermissionProbe(read: CGPreflightScreenCaptureAccess)

    private let read: () -> Bool
    private let uptime: () -> TimeInterval
    private var deniedUntil: TimeInterval = -.infinity

    init(read: @escaping () -> Bool, uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.read = read
        self.uptime = uptime
    }

    func allowed() -> Bool {
        let now = uptime()
        guard now >= deniedUntil else { return false }
        #if DEBUG
        let began = ProcessInfo.processInfo.systemUptime
        defer {
            let elapsed = ProcessInfo.processInfo.systemUptime - began
            if elapsed >= 0.05 {
                IndependentStageTrace.record("preview-permission-check-slow", ["beganUptime": began, "durationMS": elapsed * 1_000])
            }
        }
        #endif
        if read() { return true }
        deniedUntil = now + 2
        return false
    }

    func invalidate() { deniedUntil = -.infinity }
}
