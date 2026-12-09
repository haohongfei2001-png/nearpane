import AppKit
import SwiftUI

/// The selectable text owns its menu. A SwiftUI contextMenu outside selectable
/// Text loses to AppKit's native text menu when the user clicks actual glyphs.
struct LyricSelectableLine: NSViewRepresentable {
    let text: String
    let identifier: String
    let current: Bool
    let canSeek: Bool
    let seekTitle: String
    let seek: () -> Void
    let interact: () -> Void

    func makeNSView(context: Context) -> TextView {
        let view = TextView()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        return view
    }

    func updateNSView(_ view: TextView, context: Context) {
        let font = NSFont.systemFont(ofSize: 18, weight: current ? .medium : .regular)
        let needsLayout = view.string != text || view.font != font
        if view.string != text { view.string = text }
        if view.font != font { view.font = font }
        let color: NSColor = current ? .labelColor : .secondaryLabelColor
        if view.textColor != color { view.textColor = color }
        let menuChanged = view.seekTitle != seekTitle || (view.seek != nil) != canSeek
        view.seekTitle = seekTitle
        view.seek = canSeek ? seek : nil
        view.interact = interact
        view.setAccessibilityIdentifier(identifier)
        if menuChanged {
            view.setAccessibilityCustomActions(canSeek ? [NSAccessibilityCustomAction(name: seekTitle, handler: { [weak view] in
                guard let view, let action = view.seek else { return false }
                view.interact?()
                action()
                return true
            })] : [])
        }
        if needsLayout { view.invalidateIntrinsicContentSize() }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TextView, context: Context) -> CGSize? {
        guard let container = nsView.textContainer, let layout = nsView.layoutManager else { return nil }
        let proposed = proposal.width ?? 400
        let width = proposed.isFinite ? max(1, proposed) : 400
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        return NSSize(width: width, height: max(22, ceil(layout.usedRect(for: container).height)))
    }

    @MainActor final class TextView: NSTextView {
        var seekTitle = ""
        var seek: (() -> Void)?
        var interact: (() -> Void)?

        override func mouseDown(with event: NSEvent) {
            interact?()
            super.mouseDown(with: event)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let action = seek
            interact?()
            let menu = (super.menu(for: event)?.copy() as? NSMenu) ?? NSMenu()
            let command = SeekAction(action)
            let item = NSMenuItem(title: seekTitle, action: #selector(SeekAction.seekToLyricLine(_:)), keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier("lyrics-play-from-line")
            item.target = command
            item.representedObject = command // Keep this exact line's action alive while the menu is open.
            item.isEnabled = action != nil
            if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
            menu.insertItem(item, at: 0)
            return menu
        }
    }

    @MainActor private final class SeekAction: NSObject, NSMenuItemValidation {
        let action: (() -> Void)?
        init(_ action: (() -> Void)?) { self.action = action }
        @objc func seekToLyricLine(_ sender: NSMenuItem) { action?() }
        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { action != nil }
    }
}
