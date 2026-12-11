import AppKit

/// Only the sidebar has a writing viewport. The scroll document is still the
/// entire NSTextView in chronological order. A downward trackpad gesture thus
/// reveals earlier text using AppKit's native scrolling, including momentum.
@MainActor final class NotebookDayViewport: NSObject {
    private weak var scroll: NotebookTextEditor.PaperScrollView?
    private weak var notebook: SidebarNotebook?
    private var page: NotebookWritingPage?
    private var revision: UInt64?
    private var deadline: Timer?
    private var followEnd = false
    private var pendingComposition = false
    private var opening = false
    private var lastSize: NSSize = .zero
    private var lastBottom: CGFloat = 0
    private(set) var paperTop: CGFloat = 0

    func attach(to scroll: NotebookTextEditor.PaperScrollView, notebook: SidebarNotebook) {
        self.scroll = scroll
        self.notebook = notebook
        let center = NotificationCenter.default
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, .NSSystemClockDidChange,
                     NSApplication.didBecomeActiveNotification, NSApplication.didChangeScreenParametersNotification] {
            center.addObserver(self, selector: #selector(clockChanged), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(clockChanged),
            name: NSWorkspace.didWakeNotification, object: nil)
        opening = true
        refresh()
    }

    func detach() {
        deadline?.invalidate()
        deadline = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        notebook = nil
        scroll = nil
    }

    @objc private nonisolated func clockChanged() {
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func documentUpdated() {
        guard revision != notebook?.textRevision || pendingComposition else { return }
        refresh()
    }

    // Schedule the single actual boundary, not a poll. A keystroke close to or
    // after midnight can extend it without establishing a new writing session.
    private func schedule(_ date: Date?) {
        if let deadline, deadline.isValid, deadline.fireDate == date { return }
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
        guard opening || page != next else { return }
        defer { opening = false }
        let selection = editor.selectedRange()
        let atEnd = selection == NSRange(location: editor.textStorage?.length ?? 0, length: 0)
        let wasAtBottom = scroll.contentView.bounds.maxY >= editor.bounds.maxY - 1
        let newBlank = next.isBlank && page?.isBlank != true
        if opening && next.isBlank && selection.length == 0 {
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

    func layout(in scroll: NotebookTextEditor.PaperScrollView, editor: NotebookTextEditor.TextView) {
        guard let page, let manager = editor.layoutManager, let container = editor.textContainer,
              let storage = editor.textStorage, !editor.hasMarkedText(),
              page.start <= storage.length, scroll.contentSize.width > 0 else { return }
        let size = scroll.contentSize
        let resizedAtBottom = lastSize != .zero && lastSize != size &&
            abs(scroll.contentView.bounds.minY - lastBottom) <= 1
        lastSize = size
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
        if (followEnd || resizedAtBottom), latest, scroll.window != nil {
            manager.ensureLayout(for: container)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(paperTop, editor.bounds.height - size.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if scroll.window != nil { followEnd = false }
        lastBottom = max(0, editor.bounds.height - size.height)
    }

    func returnedToEnd(in scroll: NSScrollView) {
        guard let page, page.isBlank, let editor = scroll.documentView as? NotebookTextEditor.TextView,
              !editor.hasMarkedText(), editor.selectedRange().length == 0,
              editor.textStorage?.length == page.start, scroll.contentView.bounds.minY >= paperTop - 1 else { return }
        editor.setSelectedRange(NSRange(location: page.start, length: 0))
    }
}
