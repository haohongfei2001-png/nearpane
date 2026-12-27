import AppKit
import LyricCore
import SwiftUI

/// Additional navigation owned by the embedded reader. Keep the standalone
/// view's existing playback and native menu behavior when this is absent.
struct ReaderOptions {
    let text: (LyricDomain.Cue) -> String
    let translation: Bool
    let font: CGFloat
    let spacing: CGFloat
    let match: String?
    let range: NSRange?
    let bookmark: String?
    let save: (String) -> Void
}

extension LyricAppModel {
    public func selectableReader(current: String?, follow: Bool, reveal: UUID, font: CGFloat, spacing: CGFloat,
                                 match: String?, range: NSRange?, bookmark: String?,
                                 save: @escaping (String) -> Void, interact: @escaping () -> Void) -> some View {
        let selected = snapshot.selection
        let identity = displayDocumentID
        return LyricSelectableLine(cues: leadCues, documentID: identity, currentID: current,
            follow: follow, reveal: reveal, canSeek: canSeek, seekTitle: "跳到这一句",
            seek: { [weak self] cue in
                guard let self, self.displayDocumentID == identity,
                      Self.sameSession(self.snapshot.selection, selected) else { return }
                self.seek(to: cue)
            }, interact: interact, reader: ReaderOptions(text: readingText, translation: settings.showTranslation,
                font: font, spacing: spacing, match: match, range: range, bookmark: bookmark, save: save))
    }
}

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
    var reader: ReaderOptions? = nil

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
        view.reader = reader
        view.install(cues, documentID: documentID)
        view.updateSearch()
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
        var reader: ReaderOptions?
        private var translated = false
        private var fontSize: CGFloat = 18
        private var spacing: CGFloat = 18
        private var ids: [String] = []
        private var marked: NSRange?
        private var lastMatch: String?
        private var pendingTarget: String?
        private var ranges: [NSRange] = []
        private var indices: [String: Int] = [:]
        private var highlighted: String?
        private var reveal: UUID?
        private var following = false
        private var pendingReveal = false
        // "Current line" resumes playback tracking while keeping this exact
        // passage available for Copy. A newer selection takes precedence.
        private var resumedSelection: [NSValue] = []
        private var scheduled = false

        func install(_ cues: [LyricDomain.Cue], documentID: UUID?) {
            let newSize = reader?.font ?? 18, newSpacing = reader?.spacing ?? 18
            let newTranslation = reader?.translation ?? false
            let changed = self.documentID != documentID || translated != newTranslation
            guard changed || fontSize != newSize || spacing != newSpacing else { return }
            let saved = selectedRanges
            fontSize = newSize
            spacing = newSpacing
            translated = newTranslation
            marked = nil
            lastMatch = nil
            ids = cues.map(\.id)
            pendingTarget = reader?.bookmark
            self.documentID = documentID
            indices.removeAll(keepingCapacity: true)
            ranges.removeAll(keepingCapacity: true)
            highlighted = nil
            reveal = nil
            cancelReveal()
            var text = ""
            var offset = 0
            for cue in cues {
                if !ranges.isEmpty { text.append("\n"); offset += 1 }
                let content = reader?.text(cue) ?? cue.text
                let length = content.utf16.count
                indices[cue.id] = ranges.count
                ranges.append(NSRange(location: offset, length: length))
                text.append(content)
                offset += length
            }
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = spacing
            textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: style
            ]))
            if changed { setSelectedRange(NSRange(location: 0, length: 0)) }
            else { selectedRanges = saved }
            invalidateIntrinsicContentSize()
        }

        func updateSearch() {
            guard let reader else { return }
            var next: NSRange?
            if let id = reader.match, let i = indices[id], let range = reader.range,
               range.location >= 0, range.length > 0, range.location <= ranges[i].length,
               range.length <= ranges[i].length - range.location {
                next = NSRange(location: ranges[i].location + range.location, length: range.length)
            }
            guard next != marked || reader.match != lastMatch else { return }
            if let marked { textStorage?.removeAttribute(.backgroundColor, range: marked) }
            if let next {
                textStorage?.addAttribute(.backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.32), range: next)
            }
            lastMatch = reader.match
            marked = next
            pendingTarget = reader.match ?? reader.bookmark
            scheduleReveal()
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
            if !follow {
                cancelReveal()
                scheduleReveal()
            } else if requested {
                resumedSelection = selectedRanges
                requestFollowingReveal()
            } else if initial || changed || begin {
                requestFollowingReveal()
            }
        }

        private func setStyle(_ index: Int, current: Bool) {
            textStorage?.addAttributes([
                .font: NSFont.systemFont(ofSize: fontSize, weight: current ? (reader == nil ? .medium : .semibold) : .regular),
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
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
            if window != nil, reader != nil, let clip = enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(saveTop),
                    name: NSView.boundsDidChangeNotification, object: clip)
            }
            scheduleReveal()
        }

        @objc private func saveTop() {
            guard let reader, lastMatch == nil, pendingTarget == nil, !following,
                  let clip = enclosingScrollView?.contentView, bounds.height > 1 else { return }
            let point = convert(NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + 1), from: clip)
            let index = characterIndexForInsertion(at: point)
            guard let i = ranges.firstIndex(where: { index <= NSMaxRange($0) }), ids.indices.contains(i) else { return }
            let id = ids[i], identity = documentID
            DispatchQueue.main.async { [weak self] in
                guard let self, self.documentID == identity, self.lastMatch == nil, !self.following else { return }
                reader.save(id)
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            let changed = newSize != frame.size
            super.setFrameSize(newSize)
            if changed && following { requestFollowingReveal() }
            else if changed { scheduleReveal() }
        }

        private func cancelReveal() {
            pendingReveal = false
            resumedSelection = []
        }

        private func selectionAllowsFollowing() -> Bool {
            let selection = selectedRanges
            if selection == resumedSelection { return true }
            resumedSelection = []
            return !selection.contains { $0.rangeValue.length > 0 }
        }

        private func requestFollowingReveal() {
            pendingTarget = nil
            pendingReveal = selectionAllowsFollowing()
            scheduleReveal()
        }

        private func scheduleReveal() {
            guard pendingReveal || pendingTarget != nil, !scheduled, window != nil else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                guard (self.pendingReveal && self.following) || self.pendingTarget != nil, self.window != nil else { return }
                // Native selection can begin after scheduling but before this
                // callback, including through keyboard or accessibility input.
                if self.pendingTarget == nil && !self.selectionAllowsFollowing() {
                    self.pendingReveal = false
                    return
                }
                guard let scroll = self.enclosingScrollView, let document = scroll.documentView,
                      self.bounds.height > 1, scroll.contentView.bounds.height > 1 else { return }
                let clip = scroll.contentView
                let restore = self.pendingTarget != nil && self.lastMatch == nil
                let target = (self.pendingTarget ?? self.highlighted).flatMap { self.lineRect($0) }
                let y = target.map { rect -> CGFloat in
                    let line = document.convert(rect, from: self)
                    return restore ? line.minY : line.midY - clip.bounds.height / 2
                } ?? 0
                self.pendingTarget = nil
                let maximum = max(0, document.bounds.height - clip.bounds.height)
                self.pendingReveal = false
                clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(maximum, max(0, y))))
                scroll.reflectScrolledClipView(clip)
            }
        }

        func action(at character: Int) -> (() -> Void)? {
            guard let index = ranges.firstIndex(where: { character >= $0.location && character <= NSMaxRange($0) })
            else { return nil }
            return seek?(index)
        }

        // The insertion point on the trailing half of the last glyph belongs
        // to the following newline. A click targets the glyph itself.
        func cueIndex(at point: NSPoint) -> Int? {
            guard let layout = layoutManager, let container = textContainer else { return nil }
            let local = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let glyph = layout.glyphIndex(for: local, in: container)
            guard glyph < layout.numberOfGlyphs,
                  layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                    .contains(local) else { return nil }
            let character = layout.characterIndexForGlyph(at: glyph)
            return ranges.firstIndex { NSLocationInRange(character, $0) }
        }

        override func mouseDown(with event: NSEvent) {
            following = false
            cancelReveal()
            interact?()
            pendingTarget = nil
            let initial = documentID
            let point = convert(event.locationInWindow, from: nil)
            let click = reader != nil && event.clickCount == 1 && selectedRange().length == 0 &&
                event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
            let index = click ? cueIndex(at: point) : nil
            let jump = index.flatMap { seek?($0) }
            super.mouseDown(with: event)
            guard let jump, documentID == initial, selectedRange().length == 0,
                  let window, cueIndex(at: point) == index else { return }
            let end = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if hypot(end.x - point.x, end.y - point.y) < 3 { jump() }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let point = convert(event.locationInWindow, from: nil)
            let character = characterIndexForInsertion(at: point)
            let action = self.action(at: character)
            let originalSelection = selectedRanges
            let originalAffinity = selectionAffinity
            let originalDocument = documentID
            following = false
            cancelReveal()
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
