import AppKit
import SwiftUI
import RiftletCapture

/// The host observes the real selection session; showing a cancel key never
/// invents a second capture state machine or replaces the upstream controller.
@MainActor
protocol TrayInteractiveCapture: AnyObject {
    var isActive: Bool { get }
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
    private weak var raisedWindow: NSWindow?
    private var savedLevel: NSWindow.Level?
    private var active = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setActive(_ value: Bool) { active = value; updateLevel() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateLevel() }

    private func updateLevel() {
        if !active || raisedWindow !== window { restore() }
        guard active, let window else { return }
        if raisedWindow == nil {
            raisedWindow = window
            savedLevel = window.level
        }
        window.level = InteractiveScreenshotController.controlsWindowLevel
    }

    func restore() {
        if let raisedWindow, let savedLevel,
           raisedWindow.level == InteractiveScreenshotController.controlsWindowLevel {
            raisedWindow.level = savedLevel
        }
        raisedWindow = nil; savedLevel = nil
    }
}
