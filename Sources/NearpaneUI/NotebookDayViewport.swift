import AppKit

/// Only the sidebar has a writing viewport. The scroll document is still the
/// entire NSTextView in chronological order. A downward trackpad gesture thus
/// reveals earlier text using AppKit's native scrolling, including momentum.
@MainActor final class NotebookDayViewport: NSObject {
    private weak var scroll: NotebookTextEditor.PaperScrollView?
    private weak var notebook: SidebarNotebook?
    private var page: NotebookWritingPage?
    private var blankPresentedOn: String?
    private var revision: UInt64?
    private var deadline: Timer?
    private var followEnd = false
    private var pendingComposition = false
    private var opening = false
    private var resizeAnchor: (character: Int, offset: CGFloat, revision: UInt64?)?
    private(set) var paperTop: CGFloat = 0

    func attach(to scroll: NotebookTextEditor.PaperScrollView, notebook: SidebarNotebook) {
        self.scroll = scroll
        self.notebook = notebook
        let center = NotificationCenter.default
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange,
                     NSApplication.didBecomeActiveNotification, NSApplication.didChangeScreenParametersNotification] {
            center.addObserver(self, selector: #selector(clockChanged(_:)), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(clockChanged(_:)),
            name: NSWorkspace.didWakeNotification, object: nil)
        opening = true
        refresh()
    }

    func detach() {
        deadline?.invalidate()
        deadline = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        resizeAnchor = nil
        followEnd = false
        notebook = nil
        scroll = nil
    }

    @objc private nonisolated func clockChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func documentUpdated() {
        guard revision != notebook?.textRevision || pendingComposition else { return }
        refresh()
    }

    // Schedule the single actual boundary, not a poll. A keystroke close to or
    // after midnight can extend it without establishing a new writing session.
    private func schedule(_ date: Date?) {
        if let date, let deadline, deadline.isValid {
            if deadline.fireDate != date { deadline.fireDate = date }
            return
        }
        deadline?.invalidate()
        deadline = nil
        guard let date else { return }
        let next = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.deadline = nil
                self?.refresh()
            }
        }
        RunLoop.main.add(next, forMode: .common)
        deadline = next
    }

    func refresh(at now: Date = Date(), timeZone: TimeZone = .current) {
        guard let notebook, let scroll, let editor = scroll.documentView as? NotebookTextEditor.TextView else { return }
        if editor.hasMarkedText() || editor.isProcessingNativeInput {
            pendingComposition = true
            return
        }
        pendingComposition = false
        let next = notebook.writingPage(at: now, timeZone: timeZone)
        schedule(next.refreshAt)
        revision = notebook.textRevision
        // Remounting a retained NSTextView can precede its SwiftUI text sync.
        // Recalculate only after the native offsets refer to this revision.
        guard (editor.delegate as? NotebookTextEditor.Coordinator)?.displayedRevision == revision else {
            revision = nil
            return
        }
        let blankDay = next.isBlank ? SidebarNotebook.localDayKey(for: now, timeZone: timeZone) : nil
        guard opening || page != next || blankPresentedOn != blankDay else { return }
        defer { opening = false }
        let selection = editor.selectedRange()
        let atEnd = selection == NSRange(location: editor.textStorage?.length ?? 0, length: 0)
        let wasAtBottom = scroll.contentView.bounds.maxY >= editor.bounds.maxY - 1
        let newBlank = next.isBlank && blankPresentedOn != blankDay
        blankPresentedOn = blankDay
        // A remount on the same day can be a round trip to a different board.
        // Keep the user's history caret and native scroll origin in that case.
        if opening && newBlank && selection.length == 0 {
            editor.setSelectedRange(NSRange(location: next.start, length: 0))
            scroll.restoredOrigin = nil
            followEnd = true
        } else if atEnd && ((newBlank && wasAtBottom) || (opening && scroll.restoredOrigin == nil)) {
            followEnd = true
        }
        // Browsing, historical edits and selection keep the viewport still.
        // The new writable space is already reachable below them.
        page = next
        editor.applyLineBreaks(next.lineBreaks)
        scroll.needsLayout = true
    }

    // A pixel offset cannot identify the same line after rewrapping. Remember
    // one visible character before AppKit changes the text container width.
    func willResize(in scroll: NotebookTextEditor.PaperScrollView) {
        guard resizeAnchor == nil, !followEnd, scroll.restoredOrigin == nil, scroll.window != nil,
              let editor = scroll.documentView as? NotebookTextEditor.TextView, !editor.hasMarkedText(),
              let manager = editor.layoutManager, let container = editor.textContainer,
              let count = editor.textStorage?.length, count > 0 else { return }
        let visible = scroll.contentView.bounds
        if visible.maxY >= editor.bounds.maxY - 1, editor.selectedRange() == NSRange(location: count, length: 0) {
            followEnd = true
            return
        }
        let origin = editor.textContainerOrigin.y
        let point = NSPoint(x: 0, y: max(0, visible.minY - origin + 1))
        var glyph = manager.glyphIndex(for: point, in: container)
        let selection = editor.selectedRange()
        if selection.location < count {
            let caret = manager.glyphIndexForCharacter(at: selection.location)
            let line = manager.lineFragmentRect(forGlyphAt: caret, effectiveRange: nil)
            if line.offsetBy(dx: 0, dy: origin).intersects(visible) { glyph = caret }
        }
        guard glyph < manager.numberOfGlyphs else { return }
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        resizeAnchor = (manager.characterIndexForGlyph(at: glyph), line.minY + origin - visible.minY, revision)
    }

    func layout(in scroll: NotebookTextEditor.PaperScrollView, editor: NotebookTextEditor.TextView) {
        guard let page, let manager = editor.layoutManager, let container = editor.textContainer,
              let storage = editor.textStorage, !editor.hasMarkedText(),
              page.start <= storage.length, scroll.contentSize.width > 0 else { return }
        let size = scroll.contentSize
        if page.start > 0 {
            // The last glyph of history exists even when today's first glyph
            // does not. It also handles a trailing newline and an empty day.
            let previous = page.start - 1
            manager.ensureLayout(forCharacterRange: NSRange(location: previous, length: 1))
            let glyph = manager.glyphIndexForCharacter(at: previous)
            paperTop = ceil(editor.textContainerOrigin.y + manager.lineFragmentRect(forGlyphAt: glyph,
                effectiveRange: nil).maxY)
        } else { paperTop = 0 }
        let minimum = paperTop + size.height
        if editor.minSize.height != minimum {
            editor.minSize = NSSize(width: 0, height: minimum)
            editor.sizeToFit()
        }
        // AppKit can grow NSTextView.minSize toward negative Y, retaining
        // the old lower edge. The clip view already owns the entire scroll
        // offset. Applying both translations hides the first lines of history
        // and puts today's caret above the visible paper.
        if editor.frame.origin != .zero { editor.setFrameOrigin(.zero) }
        editor.blankInsertion = page.isBlank && page.start > 0 ? (page.start, paperTop) : nil
        let latest = editor.selectedRange() == NSRange(location: storage.length, length: 0)
        guard scroll.window != nil else { return }
        defer { followEnd = false; resizeAnchor = nil }
        let top: CGFloat
        if followEnd, latest {
            manager.ensureLayout(for: container)
            top = max(paperTop, editor.bounds.height - size.height)
        } else if let anchor = resizeAnchor, anchor.revision == revision, anchor.character < storage.length {
            let glyph = manager.glyphIndexForCharacter(at: anchor.character)
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            top = line.minY + editor.textContainerOrigin.y - anchor.offset
        } else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // The date boundary is layout only. Never let the first backward
    // deletion edit an invisible glyph, even after today's first input.
    func revealPreviousLineIfNeeded(in editor: NotebookTextEditor.TextView, repeating: Bool,
                                    proposedDeletion: NSRange? = nil) -> Bool {
        let caret = editor.selectedRange()
        guard let page, page.start > 0, !editor.hasMarkedText(), editor.selectedRanges.count == 1,
              caret.length == 0,
              let scroll, let count = editor.textStorage?.length, page.start <= count,
              let manager = editor.layoutManager else { return false }
        let firstAffectedCharacter: Int
        if let proposedDeletion {
            // Yesterday's last line may already be on screen while the
            // beginning of the word or wrapped paragraph is still hidden.
            guard caret.location >= page.start, proposedDeletion.location >= 0,
                  proposedDeletion.location < page.start,
                  NSMaxRange(proposedDeletion) == caret.location else { return false }
            firstAffectedCharacter = proposedDeletion.location
        } else {
            guard caret.location == page.start else { return false }
            firstAffectedCharacter = page.start - 1
        }
        manager.ensureLayout(forCharacterRange: NSRange(location: firstAffectedCharacter, length: 1))
        let glyph = manager.glyphIndexForCharacter(at: firstAffectedCharacter)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let top = line.minY + editor.textContainerOrigin.y
        // A held key is still the original request, including the events
        // delivered after the line has come into view.
        guard scroll.contentView.bounds.minY > top + 1 else { return repeating }
        followEnd = false
        resizeAnchor = nil
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, top)))
        scroll.reflectScrolledClipView(scroll.contentView)
        return true
    }

    func returnedToEnd(in scroll: NSScrollView) {
        guard let page, page.isBlank, let editor = scroll.documentView as? NotebookTextEditor.TextView,
              !editor.hasMarkedText(), editor.selectedRange().length == 0,
              editor.textStorage?.length == page.start, scroll.contentView.bounds.minY >= paperTop - 1 else { return }
        editor.setSelectedRange(NSRange(location: page.start, length: 0))
    }
}
