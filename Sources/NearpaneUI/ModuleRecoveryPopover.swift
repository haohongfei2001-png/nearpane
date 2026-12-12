import AppKit
import NearpaneCore
import SwiftUI

/// A recovery explanation is not a modal interaction. AppKit's transient
/// popover may discard the mouse-down used to dismiss it, leaving the next
/// domain unselected. Own its presentation lifetime, never the target's input.
@MainActor
struct ModuleRecoveryPopover<Content: View>: NSViewRepresentable {
    let id: String?
    let edge: SurfaceEdge
    let dismiss: (String) -> Void
    @ViewBuilder var content: () -> Content

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        view.update(id: id, edge: edge, content: AnyView(content()), dismiss: dismiss)
    }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.dismantle() }

    final class Anchor: NSView, NSPopoverDelegate {
        private var requestedID: String?
        private var presentedID: String?
        private var content = AnyView(EmptyView())
        private var edge: SurfaceEdge = .right
        private var dismissAction: ((String) -> Void)?
        private var popover: NSPopover?
        private var hosted: NSHostingController<AnyView>?
        private var localMonitor: Any?
        private var outsideMonitor: Any?
        private var windowObserver: NSObjectProtocol?
        private var epoch = UUID()
        private var scheduled = false
        var isPresenting: Bool { popover?.isShown == true }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update(id: String?, edge: SurfaceEdge, content: AnyView,
                    dismiss: @escaping (String) -> Void) {
            requestedID = id
            self.edge = edge
            self.content = content
            dismissAction = dismiss
            if id == nil { closePresentation(); return }
            schedulePresentation()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { closePresentation() }
            else { schedulePresentation() }
        }

        override func layout() {
            super.layout()
            if !isPresenting { schedulePresentation() }
        }

        override func viewDidHide() {
            super.viewDidHide()
            if let id = requestedID { dismissLater(id, epoch: epoch) }
        }

        private func schedulePresentation() {
            guard !scheduled, requestedID != nil else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                self.reconcile()
            }
        }

        private func reconcile() {
            guard let id = requestedID, let window, window.isVisible,
                  !isHiddenOrHasHiddenAncestor, !bounds.isEmpty else { return }
            if let hosted, presentedID == id, popover?.isShown == true {
                hosted.rootView = content
                return
            }
            closePresentation()
            let host = NSHostingController(rootView: content)
            host.sizingOptions = [.preferredContentSize]
            let popover = NSPopover()
            popover.behavior = .applicationDefined
            popover.animates = false
            popover.contentViewController = host
            popover.delegate = self
            self.popover = popover
            hosted = host
            presentedID = id
            let preferred: NSRectEdge
            switch edge {
            case .right: preferred = .minX
            case .left: preferred = .maxX
            case .top: preferred = .minY
            case .bottom: preferred = .maxY
            }
            popover.show(relativeTo: bounds, of: self, preferredEdge: preferred)
            guard popover.isShown else { closePresentation(); return }
            observeOutsideInput(owner: window)
        }

        private func observeOutsideInput(owner: NSWindow) {
            let token = epoch
            let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: mouse.union(.keyDown)) { [weak self] event in
                self?.observeLocal(event, epoch: token)
                // Never replace, replay or swallow the original mouse event.
                return event
            }
            // Mouse-only observation lasts just as long as the visible notice.
            // Clicking another application closes it; no keyboard or data is read.
            outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouse) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.epoch == token, let id = self.presentedID else { return }
                    self.dismissLater(id, epoch: token)
                }
            }
            windowObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: owner, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.epoch == token, self.window?.isVisible != true,
                          let id = self.presentedID else { return }
                    self.dismissLater(id, epoch: token)
                }
            }
        }

        private func observeLocal(_ event: NSEvent, epoch token: UUID) {
            guard epoch == token, let id = presentedID else { return }
            let noticeWindow = hosted?.view.window
            if event.type == .keyDown {
                guard event.keyCode == 53, event.window === window || event.window === noticeWindow else { return }
            } else if let noticeWindow, event.window === noticeWindow {
                return
            }
            // Close after the current mouse-down has been routed to its actual
            // receiver. The normal domain button runs its original action once.
            dismissLater(id, epoch: token)
        }

        private func dismissLater(_ id: String, epoch token: UUID) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.epoch == token, self.requestedID == id else { return }
                self.dismissCurrent()
            }
        }

        private func dismissCurrent() {
            guard let id = requestedID else { closePresentation(); return }
            requestedID = nil
            closePresentation()
            dismissAction?(id)
        }

        func popoverDidClose(_ notification: Notification) {
            guard let closed = notification.object as? NSPopover, closed === popover else { return }
            // An OS-driven close must not leave stale SwiftUI presentation state.
            if let id = presentedID { dismissLater(id, epoch: epoch) }
        }

        private func closePresentation() {
            epoch = UUID()
            if let localMonitor { NSEvent.removeMonitor(localMonitor); self.localMonitor = nil }
            if let outsideMonitor { NSEvent.removeMonitor(outsideMonitor); self.outsideMonitor = nil }
            if let windowObserver { NotificationCenter.default.removeObserver(windowObserver); self.windowObserver = nil }
            let closing = popover
            popover = nil
            presentedID = nil
            hosted = nil
            closing?.delegate = nil
            closing?.close()
        }

        func dismantle() {
            requestedID = nil
            dismissAction = nil
            closePresentation()
        }
    }
}
