import AppKit
import SwiftUI

/// Observe input before native content handles it, without adding a gesture,
/// replacing a hit target, activating a window or consuming an event.
struct DomainWorkspaceInteraction: NSViewRepresentable {
    let active: Bool
    let used: () -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView() }
    func updateNSView(_ view: ObserverView, context: Context) {
        view.used = used
        view.active = active
    }
    static func dismantleNSView(_ view: ObserverView, coordinator: ()) { view.dismantle() }

    final class ObserverView: NSView {
        var used: (() -> Void)?
        var active = false { didSet { updateObservation() } }
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            updateObservation()
        }

        func dismantle() {
            active = false
            used = nil
        }

        private func updateObservation() {
            guard active, window != nil else {
                if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
                return
            }
            guard monitor == nil else { return }
            // A drag that starts here begins with mouse-down. Merely dragging
            // through a workspace from elsewhere is not adoption; accepted
            // drops are reported by the domain's own drop handler.
            let input: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown,
                .scrollWheel, .keyDown]
            monitor = NSEvent.addLocalMonitorForEvents(matching: input) { [weak self] event in
                self?.observe(event)
                return event
            }
        }

        private func observe(_ event: NSEvent) {
            guard active, let window, event.window === window, window.isVisible,
                  !window.ignoresMouseEvents, !isHiddenOrHasHiddenAncestor else { return }
            let visible = bounds.intersection(visibleRect)
            guard !visible.isEmpty else { return }
            if event.type == .keyDown {
                // Native editors and controls expose their own visible bounds.
                // A window-wide hosting responder is not proof of content use.
                guard let responder = window.firstResponder as? NSView, responder.window === window else { return }
                let target = convert(responder.visibleRect, from: responder)
                guard !target.isEmpty, visible.contains(target) else { return }
            } else {
                if event.type == .scrollWheel {
                    guard event.momentumPhase.isEmpty,
                          event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
                }
                guard visible.contains(convert(event.locationInWindow, from: nil)) else { return }
            }
            used?()
        }
    }
}
