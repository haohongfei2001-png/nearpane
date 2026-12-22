#if canImport(AppKit)
import AppKit
import SwiftUI

/// Native clicks, keyboard and accessibility keep the SwiftUI button. A
/// short press in the draggable rim uses the same action on release, without
/// synthesizing another mouse sequence or depending on a tracking loop.
@MainActor public struct BoardKeyButton<Label: View>: View {
    private let id: String
    private let action: () -> Void
    private let label: Label

    public init(id: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.id = id
        self.action = action
        self.label = label()
    }

    public var body: some View {
        Button(action: action) {
            label.background {
                BoardKeyTarget(id: id, action: action)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

@MainActor public struct BoardKeyTarget: NSViewRepresentable {
    let id: String
    let action: () -> Void

    public final class Marker: NSView {
        fileprivate var key = ""
        fileprivate var activate: (() -> Void)?
        // A transparent NSPanel can pass a hollow symbol or its padding
        // through to the next window before SwiftUI evaluates contentShape.
        // Back only the rounded key, using the same floor as PanelDragMargin.
        public override func draw(_ dirtyRect: NSRect) {
            NSColor(white: 0.5, alpha: 0.012).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill()
        }
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { BoardKeyTarget.attached.add(self) }
            else { BoardKeyTarget.attached.remove(self) }
        }

        fileprivate func contains(_ point: CGPoint, in panel: NSWindow) -> Bool {
            guard window === panel, !isHiddenOrHasHiddenAncestor, activate != nil else { return false }
            let local = convert(point, from: nil)
            return visibleRect.contains(local) && NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11)
                .contains(local)
        }
    }

    private static let attached = NSHashTable<Marker>.weakObjects()
    public func makeNSView(context: Context) -> Marker {
        let view = Marker(frame: .zero)
        view.setAccessibilityElement(false)
        return view
    }

    public func updateNSView(_ view: Marker, context: Context) {
        view.key = id
        view.activate = context.environment.isEnabled ? action : nil
    }

    public static func dismantleNSView(_ nsView: Marker, coordinator: ()) {
        nsView.activate = nil
        attached.remove(nsView)
    }

    /// No action in gaps, on overlapping transitional views, or after a
    /// replacement. Do not retain the window, the hosted button or its model.
    public static func tap(at point: CGPoint, in panel: NSWindow) -> (@MainActor (CGPoint) -> Void)? {
        let hits = attached.allObjects.filter { $0.contains(point, in: panel) }
        guard hits.count == 1, let view = hits.first else { return nil }
        let id = view.key
        return { [weak view, weak panel] end in
            guard let panel, panel.isVisible, panel.alphaValue > 0, !panel.ignoresMouseEvents,
                  let view, view.key == id, view.contains(end, in: panel) else { return }
            view.activate?()
        }
    }
}
#endif
