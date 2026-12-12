import AppKit
import LyricCore
import SwiftUI

/// One native selection spans the complete document. UTF-16 ranges map the
/// glyph under a context click back to the authored cue, including wrapped
/// lines, emoji and reverse selections. Playback updates change attributes only.
struct LyricSelectableLine: NSViewRepresentable {
    let cues: [LyricDomain.Cue]
    let documentID: UUID?
    let currentID: String?
    let follow: Bool
    let reveal: UUID
    let canSeek: Bool
    let seekTitle: String
    let seek: (LyricDomain.Cue) -> Void
    let interact: () -> Void

    func makeNSView(context: Context) -> TextView {
        let view = TextView()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.setAccessibilityIdentifier("lyrics-full-text")
        return view
    }

    func updateNSView(_ view: TextView, context: Context) {
        view.interact = interact
        view.seekTitle = seekTitle
        view.seek = { index in
            guard canSeek, cues.indices.contains(index), cues[index].sourceStartMS != nil else { return nil }
            let cue = cues[index]
            return { seek(cue) }
        }
        view.install(cues, documentID: documentID)
        view.highlight(currentID, follow: follow, reveal: reveal)
        view.setAccessibilityCustomActions(canSeek ? [NSAccessibilityCustomAction(name: seekTitle, handler: { [weak view] in
            guard let view, let action = view.action(at: view.selectedRange().location) else { return false }
            view.interact?()
            action()
            return true
        })] : [])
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
        var seek: ((Int) -> (() -> Void)?)?
        var interact: (() -> Void)?
        private var documentID: UUID?
        private var ranges: [NSRange] = []
        private var indices: [String: Int] = [:]
        private var highlighted: String?
        private var reveal: UUID?
        private var following = false
        // nil means no request. Automatic scrolling permits no selection,
        // while "Current line" permits exactly the selection present at click.
        private var pendingReveal: [NSValue]?
        private var scheduled = false

        func install(_ cues: [LyricDomain.Cue], documentID: UUID?) {
            guard self.documentID != documentID else { return }
            self.documentID = documentID
            indices.removeAll(keepingCapacity: true)
            ranges.removeAll(keepingCapacity: true)
            highlighted = nil
            reveal = nil
            pendingReveal = nil
            var text = ""
            var offset = 0
            for cue in cues {
                if !ranges.isEmpty { text.append("\n"); offset += 1 }
                let length = cue.text.utf16.count
                indices[cue.id] = ranges.count
                ranges.append(NSRange(location: offset, length: length))
                text.append(cue.text)
                offset += length
            }
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 18
            textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: style
            ]))
            setSelectedRange(NSRange(location: 0, length: 0))
            invalidateIntrinsicContentSize()
        }

        func highlight(_ id: String?, follow: Bool, reveal: UUID) {
            let changed = id != highlighted
            let initial = self.reveal == nil
            let requested = !initial && self.reveal != reveal
            let begin = follow && !following
            self.reveal = reveal
            following = follow
            if changed {
                if let previous = highlighted, let index = indices[previous] { setStyle(index, current: false) }
                if let id, let index = indices[id] { setStyle(index, current: true) }
                highlighted = id
                invalidateIntrinsicContentSize()
            }
            // Only a new explicit "Current line" request may move a selected
            // passage out of view. A queued playback reveal is not equivalent.
            if !follow {
                pendingReveal = nil
            } else if requested {
                pendingReveal = selectedRanges
                scheduleReveal()
            } else if hasSelection {
                if pendingReveal != selectedRanges { pendingReveal = nil }
            } else if initial || changed || begin {
                requestFollowingReveal()
            }
        }

        private func setStyle(_ index: Int, current: Bool) {
            textStorage?.addAttributes([
                .font: NSFont.systemFont(ofSize: 18, weight: current ? .medium : .regular),
                .foregroundColor: current ? NSColor.labelColor : NSColor.secondaryLabelColor
            ], range: ranges[index])
        }

        func lineRect(_ id: String) -> CGRect? {
            guard let index = indices[id], let layout = layoutManager, let container = textContainer else { return nil }
            let glyphs = layout.glyphRange(forCharacterRange: ranges[index], actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            return rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleReveal()
        }

        override func setFrameSize(_ newSize: NSSize) {
            let changed = newSize != frame.size
            super.setFrameSize(newSize)
            if changed && following && !hasSelection { requestFollowingReveal() }
        }

        private var hasSelection: Bool {
            selectedRanges.contains { $0.rangeValue.length > 0 }
        }

        private func requestFollowingReveal() {
            if pendingReveal == nil { pendingReveal = [] }
            scheduleReveal()
        }

        private func scheduleReveal() {
            guard pendingReveal != nil, !scheduled, window != nil else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard let request = self.pendingReveal, self.following, self.window != nil else { return }
                // Native selection can begin after scheduling but before this
                // callback, including through keyboard or accessibility input.
                if self.hasSelection && self.selectedRanges != request {
                    self.pendingReveal = nil
                    return
                }
                guard let scroll = self.enclosingScrollView, let document = scroll.documentView,
                      self.bounds.height > 1, scroll.contentView.bounds.height > 1 else { return }
                let clip = scroll.contentView
                let target = self.highlighted.flatMap { self.lineRect($0) }
                let y = target.map { document.convert($0, from: self).midY - clip.bounds.height / 2 } ?? 0
                let maximum = max(0, document.bounds.height - clip.bounds.height)
                self.pendingReveal = nil
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(maximum, max(0, y))))
                scroll.reflectScrolledClipView(clip)
            }
        }

        func action(at character: Int) -> (() -> Void)? {
            guard let index = ranges.firstIndex(where: { character >= $0.location && character <= NSMaxRange($0) })
            else { return nil }
            return seek?(index)
        }

        override func mouseDown(with event: NSEvent) {
            following = false
            pendingReveal = nil
            interact?()
            super.mouseDown(with: event)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let point = convert(event.locationInWindow, from: nil)
            let character = characterIndexForInsertion(at: point)
            let action = self.action(at: character)
            let originalSelection = selectedRanges
            let originalAffinity = selectionAffinity
            let originalDocument = documentID
            following = false
            pendingReveal = nil
            interact?()
            let menu = (super.menu(for: event)?.copy() as? NSMenu) ?? NSMenu()
            // AppKit may select a word (even just a space) to offer its native
            // Copy menu. Retain that selection for Copy, but don't leave an
            // incidental selection when the user chose to seek instead.
            let menuSelection = selectedRanges
            let command = SeekAction(action.map { jump in
                { [weak self] in
                    if let self, self.documentID == originalDocument,
                       menuSelection != originalSelection, self.selectedRanges == menuSelection {
                        if originalSelection.contains(where: { $0.rangeValue.length > 0 }) {
                            self.setSelectedRanges(originalSelection, affinity: originalAffinity, stillSelecting: false)
                        } else {
                            self.setSelectedRange(NSRange(location: character, length: 0))
                        }
                    }
                    jump()
                }
            })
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
