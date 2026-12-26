import AppKit

/// The same session deadline drives both surfaces. The sidebar gets a blank
/// viewport and the library gets just a heading and one writable line below
/// history. Neither ever inserts a placeholder into the shared document.
@MainActor final class NotebookDayViewport: NSObject {
    private let document: Bool
    init(document: Bool) {
        self.document = document
        super.init()
    }

    private weak var scroll: NotebookTextEditor.PaperScrollView?
    private weak var notebook: SidebarNotebook?
    private var page: NotebookWritingPage?
    private var blankPresentedOn: String?
    private var revision: UInt64?
    private var deadline: Timer?
    private var followEnd = false
    private var pendingComposition = false
    private var opening = false
    private struct ReadingAnchor {
        let character: Int?
        let offset: CGFloat
        let revision: UInt64?
        let size: CGSize
    }
    private var resizeAnchor: ReadingAnchor?
    private var remountAnchor: ReadingAnchor?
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
        // A retained native editor can be remounted at a different width when
        // another board was used or the display settings changed. Preserve
        // the old line/end identity before that reflow, not just a pixel Y.
        remountAnchor = scroll.flatMap { readingAnchor(in: $0) }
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
        // AppKit can deliver the first Return before the SwiftUI echo of
        // the new date. Resolve its real heading before retiring the preview.
        if document, let notebook, let editor = scroll?.documentView as? NotebookTextEditor.TextView,
           editor.writingMarker != nil, !editor.hasMarkedText(), !editor.isProcessingNativeInput,
           let owner = editor.delegate as? NotebookTextEditor.Coordinator,
           owner.displayedRevision == notebook.textRevision, owner.parent.revision != notebook.textRevision {
            editor.dateMarkers = notebook.documentDateMarkers
        }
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
        let blankDay = next.isBlank ? notebook.writingSessionForEdit(at: now, timeZone: timeZone).localDayKey : nil
        let previousMarker = editor.writingMarker
        if document {
            let end = editor.textStorage?.length ?? 0
            if let blankDay, end > 0 {
                editor.writingMarker = .init(offset: end, title: blankDay)
            } else {
                editor.writingMarker = editor.trailingMarker
            }
        }
        guard opening || page != next || blankPresentedOn != blankDay || previousMarker != editor.writingMarker else {
            return
        }
        defer { opening = false }
        let selection = editor.selectedRange()
        let atEnd = selection == NSRange(location: editor.textStorage?.length ?? 0, length: 0)
        let wasAtBottom = scroll.contentView.bounds.maxY >= editor.bounds.maxY - 1
        let newBlank = next.isBlank && blankPresentedOn != blankDay
        blankPresentedOn = blankDay
        // A remount on the same day can be a round trip to a different board.
        // Keep the user's history caret and native scroll origin in that case.
        if opening && newBlank && selection.length == 0 && (!document || atEnd) {
            editor.setSelectedRange(NSRange(location: next.start, length: 0))
            scroll.restoredOrigin = nil
            followEnd = true
        } else if atEnd && ((newBlank && wasAtBottom) || (opening && scroll.restoredOrigin == nil) ||
                            (document && wasAtBottom && previousMarker != nil && editor.writingMarker == nil)) {
            followEnd = true
        }
        // Browsing, historical edits and selection keep the viewport still.
        // The new writable space is already reachable below them.
        page = next
        if !document { editor.applyLineBreaks(next.lineBreaks) }
        scroll.needsLayout = true
    }

    // A pixel offset cannot identify the same line after rewrapping. Remember
    // one visible character before AppKit changes the text container width.
    func willResize(in scroll: NotebookTextEditor.PaperScrollView) {
        guard resizeAnchor == nil, !followEnd, scroll.restoredOrigin == nil, scroll.window != nil,
              let anchor = readingAnchor(in: scroll) else { return }
        if anchor.character == nil { followEnd = true }
        else { resizeAnchor = anchor }
    }

    private func readingAnchor(in scroll: NotebookTextEditor.PaperScrollView) -> ReadingAnchor? {
        guard let editor = scroll.documentView as? NotebookTextEditor.TextView, !editor.hasMarkedText(),
              !editor.isProcessingNativeInput, let manager = editor.layoutManager,
              let container = editor.textContainer, let count = editor.textStorage?.length,
              count > 0, scroll.contentSize.width > 0 else { return nil }
        let visible = scroll.contentView.bounds
        if visible.maxY >= editor.bounds.maxY - 1, editor.selectedRange() == NSRange(location: count, length: 0) {
            return .init(character: nil, offset: 0, revision: revision, size: scroll.contentSize)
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
        guard glyph < manager.numberOfGlyphs else { return nil }
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return .init(character: manager.characterIndexForGlyph(at: glyph), offset: line.minY + origin - visible.minY,
                     revision: revision, size: scroll.contentSize)
    }

    func layout(in scroll: NotebookTextEditor.PaperScrollView, editor: NotebookTextEditor.TextView) {
        guard let page, let manager = editor.layoutManager, let container = editor.textContainer,
              let storage = editor.textStorage, !editor.hasMarkedText(),
              page.start <= storage.length, scroll.contentSize.width > 0 else { return }
        let size = scroll.contentSize
        let start = document ? editor.writingMarker?.offset ?? 0 : page.start
        guard start <= storage.length else { return }
        if start > 0 {
            // The last glyph of history exists even when today's first glyph
            // does not. It also handles a trailing newline and an empty day.
            let previous = start - 1
            manager.ensureLayout(forCharacterRange: NSRange(location: previous, length: 1))
            let glyph = manager.glyphIndexForCharacter(at: previous)
            var bottom = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).maxY
            // TextKit adds paragraph line spacing to a line terminated by
            // Return, but omits it at the unterminated end of a document.
            // Give the pending heading the same baseline in either case.
            if document && !NotebookTextProjection.isLineSeparator((storage.string as NSString).character(at: previous)) {
                bottom += editor.defaultParagraphStyle?.lineSpacing ?? 0
            }
            paperTop = ceil(editor.textContainerOrigin.y + bottom)
        } else { paperTop = 0 }
        let blank = document ? editor.writingMarker != nil : page.isBlank
        let minimum: CGFloat
        if document {
            if blank {
                paperTop += NotebookTextEditor.TextView.dateMarkerHeight
                let line = ceil(manager.defaultLineHeight(for: editor.font ?? .systemFont(ofSize: 15)))
                minimum = max(size.height, paperTop + line + editor.textContainerOrigin.y)
            } else { minimum = size.height }
        } else { minimum = paperTop + size.height }
        if editor.minSize.height != minimum {
            editor.minSize = NSSize(width: 0, height: minimum)
            editor.sizeToFit()
        }
        // AppKit can grow NSTextView.minSize toward negative Y, retaining
        // the old lower edge. The clip view already owns the entire scroll
        // offset. Applying both translations hides the first lines of history
        // and puts today's caret above the visible paper.
        if editor.frame.origin != .zero { editor.setFrameOrigin(.zero) }
        editor.blankInsertion = blank && start > 0 ? (start, paperTop) : nil
        let latest = editor.selectedRange() == NSRange(location: storage.length, length: 0)
        guard scroll.window != nil else { return }
        if let anchor = remountAnchor {
            remountAnchor = nil
            // Same-width history returns preserve the precise old scroll origin.
            // A new writing day can intentionally discard it. Only replace an
            // origin still pending for the same text revision after reflow.
            if scroll.restoredOrigin != nil, anchor.revision != nil, anchor.revision == revision {
                let reflowed = abs(anchor.size.width - size.width) > 0.5
                let heightChanged = abs(anchor.size.height - size.height) > 0.5
                if anchor.character == nil, latest, reflowed || heightChanged {
                    scroll.restoredOrigin = nil
                    followEnd = true
                } else if reflowed, let character = anchor.character, character < storage.length {
                    scroll.restoredOrigin = nil
                    resizeAnchor = anchor
                }
            }
        }
        defer { followEnd = false; resizeAnchor = nil }
        let top: CGFloat
        if followEnd, latest {
            manager.ensureLayout(for: container)
            top = max(document ? 0 : paperTop, editor.bounds.height - size.height)
        } else if let anchor = resizeAnchor, anchor.revision == revision,
                  let character = anchor.character, character < storage.length {
            let glyph = manager.glyphIndexForCharacter(at: character)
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
        guard !document, let page, page.start > 0, !editor.hasMarkedText(), editor.selectedRanges.count == 1,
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
        guard !document, let page, page.isBlank, let editor = scroll.documentView as? NotebookTextEditor.TextView,
              !editor.hasMarkedText(), editor.selectedRange().length == 0,
              editor.textStorage?.length == page.start, scroll.contentView.bounds.minY >= paperTop - 1 else { return }
        editor.setSelectedRange(NSRange(location: page.start, length: 0))
    }
}
