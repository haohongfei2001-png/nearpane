import AppKit
import SwiftUI
import RiftletCapture

/// The host observes the real selection session; showing a cancel key never
/// invents a second capture state machine or replaces the upstream controller.
@MainActor
protocol TrayInteractiveCapture: AnyObject {
    var isActive: Bool { get }
    var isCapturing: Bool { get }
    var state: InteractiveScreenshotState { get }
    var onCapture: ((InteractiveScreenshotCapture) -> Void)? { get set }
    var onCancel: (() -> Void)? { get set }
    var onError: ((InteractiveScreenshotError) -> Void)? { get set }
    var onStateChange: ((InteractiveScreenshotState) -> Void)? { get set }
    var onCaptureVisibilityChanged: ((Bool) -> Void)? { get set }
    func start(mode: ScreenshotMode, options: InteractiveScreenshotOptions)
    func setEnabled(_ enabled: Bool)
    func cancel()
}

extension InteractiveScreenshotController: TrayInteractiveCapture {}

/// Selection overlays sit above ordinary floating panels. Raise the *existing*
/// board containing the cancel key, in both the sidebar and full-screen tools,
/// so its mouse target remains reachable. No extra module window is created.
struct TrayCaptureWindowLevel: NSViewRepresentable {
    let active: Bool
    func makeNSView(context: Context) -> CaptureControlWindowView { CaptureControlWindowView() }
    func updateNSView(_ view: CaptureControlWindowView, context: Context) { view.setActive(active) }
    static func dismantleNSView(_ view: CaptureControlWindowView, coordinator: ()) { view.restore() }
}

@MainActor
final class CaptureControlWindowView: NSView {
    @MainActor private final class Lease: NSObject {
        let originalLevel: NSWindow.Level
        var holders = Set<UUID>()
        init(level: NSWindow.Level) { originalLevel = level }
    }
    // A full-screen collapse may mount the rail before dismantling the board.
    // Both temporarily inhabit the same NSPanel; only the final holder may
    // restore its initial level. Weak keys do not retain closed panels.
    private static let leases = NSMapTable<NSWindow, Lease>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private let leaseID = UUID()
    private weak var raisedWindow: NSWindow?
    private var active = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setActive(_ value: Bool) { active = value; updateLevel() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateLevel() }

    private func updateLevel() {
        if !active || raisedWindow !== window { releaseLease() }
        guard active, let window else { return }
        if raisedWindow == nil {
            raisedWindow = window
            let lease = Self.leases.object(forKey: window) ?? Lease(level: window.level)
            lease.holders.insert(leaseID)
            Self.leases.setObject(lease, forKey: window)
        }
        window.level = InteractiveScreenshotController.controlsWindowLevel
    }

    func restore() {
        active = false
        releaseLease()
    }

    private func releaseLease() {
        guard let raisedWindow else { return }
        if let lease = Self.leases.object(forKey: raisedWindow) {
            lease.holders.remove(leaseID)
            if lease.holders.isEmpty {
                if raisedWindow.level == InteractiveScreenshotController.controlsWindowLevel {
                    raisedWindow.level = lease.originalLevel
                }
                Self.leases.removeObject(forKey: raisedWindow)
            }
        }
        self.raisedWindow = nil
    }
}
