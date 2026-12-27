import AppKit
import SwiftUI
import Testing
import LyricCore
@testable import LyricUI

/// Exercise the production native text view inside its SwiftUI scroll surface.
/// Menu hit-testing and copy use the real AppKit control in an offscreen
/// window and a private pasteboard. Physical drag/edge autoscroll remain
/// native candidate acceptance paths, not synthetic Swift Testing events.
@MainActor @Suite(.serialized)
struct LyricReaderInteractionTests {
    @Test func repeatedEmbeddedReaderDragsReplaceTheCopyAfterClickAndLeftArrow() async throws {
        let fixture = try await Fixture(embedded: true)
        defer { fixture.window.close() }
        let view = fixture.view
        let first = try #require(view.lineRect("46"))
        let last = try #require(view.lineRect("47"))
        let a = view.convert(NSPoint(x: first.minX + 1, y: first.midY), to: nil)
        let b = view.convert(NSPoint(x: last.maxX - 1, y: last.midY), to: nil)
        let inside = view.convert(NSPoint(x: first.midX, y: first.midY), to: nil)
        try #require(fixture.window.makeFirstResponder(view))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func gesture(from start: NSPoint, to end: NSPoint, number: Int) throws {
            let down = try fixture.event(.leftMouseDown, at: start, number: number)
            let up = try fixture.event(.leftMouseUp, at: end, number: number + 2)
            let drag = try fixture.event(.leftMouseDragged, at: end, number: number + 1)
            NSApp.postEvent(up, atStart: true)
            if start != end { NSApp.postEvent(drag, atStart: true) }
            view.mouseDown(with: down)
        }
        for turn in 0..<3 {
            if turn == 1 { try gesture(from: inside, to: inside, number: 4) }
            if turn == 2 { view.moveLeft(nil) }
            try #require(view.selectedRange().length == 0)
            try gesture(from: turn == 1 ? b : a, to: turn == 1 ? a : b, number: turn * 10 + 1)
            let expected = "PATROL LINE 46\nPATROL LINE 47"
            #expect((view.string as NSString).substring(with: view.selectedRange()) == expected)
            board.clearContents()
            try #require(board.setString("old-\(turn)", forType: .string))
            let previous = board.changeCount
            try #require(view.writeSelection(to: board, types: view.writablePasteboardTypes))
            #expect(board.changeCount > previous)
            #expect(board.string(forType: .string) == expected)
            #expect(fixture.state.jumped.isEmpty)
        }
    }

    @Test func menuSeekDoesNotLeaveAnIncidentalSelectionForTheNextDrag() async throws {
        let fixture = try await Fixture()
        defer { fixture.window.close() }
        let view = fixture.view
        let first = try #require(view.lineRect("46"))
        let last = try #require(view.lineRect("47"))
        let space = NSRange(location: 46 * 15 + 6, length: 1)
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        let bounds = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: space,
            actualCharacterRange: nil), in: container)
        let point = CGPoint(x: bounds.midX + view.textContainerOrigin.x, y: bounds.midY + view.textContainerOrigin.y)
        let event = try fixture.event(.rightMouseDown, at: view.convert(point, to: nil), number: 1)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let menu = try #require(view.menu(for: event))
        // The native context menu can select text even when the user only
        // wants to seek. Keep Copy available while the menu is displayed.
        let menuSelection = view.selectedRange()
        #expect(menu.items.contains { $0.action == NSSelectorFromString("copy:") })
        let item = try #require(menu.items.first { $0.identifier?.rawValue == "lyrics-play-from-line" })
        #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
        #expect(fixture.state.jumped == ["46"])
        #expect(view.selectedRange().length == 0, "Seek must not leave the incidental range \(menuSelection) selected.")

        // Starting in the same location must select actual text across rows.
        let middle = CGPoint(x: last.midX, y: last.midY)
        let expected = NSRange(location: view.characterIndexForInsertion(at: point),
            length: view.characterIndexForInsertion(at: middle) - view.characterIndexForInsertion(at: point))
        try #require(expected.length > 1)
        view.setSelectedRange(expected)
        #expect(view.selectedRange() == expected)
        #expect(try fixture.copy() == (view.string as NSString).substring(with: expected))
        #expect(try fixture.copy().contains("\n"))
        let start = CGPoint(x: first.minX + 1, y: first.midY)
        let end = CGPoint(x: last.maxX - 1, y: last.midY)
        for (a, b) in [(start, end), (end, start)] {
            let anchor = view.characterIndexForInsertion(at: a)
            let extent = view.characterIndexForInsertion(at: b)
            view.setSelectedRange(NSRange(location: min(anchor, extent), length: abs(anchor - extent)),
                affinity: anchor < extent ? .downstream : .upstream, stillSelecting: false)
            #expect(try fixture.copy() == "PATROL LINE 46\nPATROL LINE 47")
        }
        // An actual selection predating a menu remains available for Copy,
        // and is not overwritten by an incidental selection on another line.
        let chosen = view.selectedRange()
        let other = try #require(view.lineRect("48"))
        let otherMenu = try #require(view.menu(for: fixture.event(.rightMouseDown,
            at: view.convert(CGPoint(x: other.midX, y: other.midY), to: nil), number: 2)))
        let otherItem = try #require(otherMenu.items.first { $0.identifier?.rawValue == "lyrics-play-from-line" })
        #expect(NSApp.sendAction(try #require(otherItem.action), to: otherItem.target, from: otherItem))
        #expect(fixture.state.jumped == ["46", "48"])
        #expect(view.selectedRange() == chosen)
        #expect(try fixture.copy() == "PATROL LINE 46\nPATROL LINE 47")
    }

    @Test func queuedPlaybackRevealCannotMoveANewerSelectionButExplicitReturnCan() async throws {
        let fixture = try await Fixture()
        defer { fixture.window.close() }
        let view = fixture.view, scroll = fixture.scroll
        let clip = scroll.contentView
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        let before = clip.bounds.origin
        view.highlight("60", follow: true, reveal: fixture.state.reveal)
        // Native selection can be established before the queued follow
        // callback, without a mouseDown (keyboard and accessibility input).
        let selection = NSRange(location: 0, length: 14)
        view.setSelectedRange(selection)
        await fixture.settle()
        #expect(clip.bounds.origin == before)
        #expect(view.selectedRange() == selection)
        #expect(try fixture.copy() == "PATROL LINE 00")

        let resume = UUID()
        view.highlight("45", follow: true, reveal: resume)
        await fixture.settle()
        let returned = clip.bounds.origin
        #expect(returned.y > before.y + 500)
        #expect(view.selectedRange() == selection)
        #expect(try fixture.copy() == "PATROL LINE 00")

        // Keep following the same song beyond the initial viewport even
        // when the reader retains the previously copied passage.
        view.highlight("62", follow: true, reveal: resume)
        await fixture.settle()
        #expect(clip.bounds.minY > returned.y + clip.bounds.height)
        #expect(view.selectedRange() == selection)
        #expect(try fixture.copy() == "PATROL LINE 00")

        let advanced = clip.bounds.origin
        let newer = NSRange(location: 62 * 15, length: 14)
        view.setSelectedRange(newer)
        view.highlight("72", follow: true, reveal: resume)
        await fixture.settle()
        #expect(clip.bounds.origin == advanced)
        #expect(try fixture.copy() == "PATROL LINE 62")
    }

    @Test func newerSelectionsTakePrecedenceOverInitialAndExplicitReveals() async throws {
        let fixture = try await Fixture()
        defer { fixture.window.close() }
        let view = fixture.view, scroll = fixture.scroll
        let clip = scroll.contentView
        clip.scroll(to: .zero)
        scroll.reflectScrolledClipView(clip)
        let before = clip.bounds.origin
        let next = NSRange(location: 15, length: 14)

        // A first update after installing a new document is not a button click.
        view.install(fixture.state.cues, documentID: UUID())
        view.highlight("60", follow: true, reveal: UUID())
        view.setSelectedRange(next)
        await fixture.settle()
        #expect(clip.bounds.origin == before)
        #expect(try fixture.copy() == "PATROL LINE 01")

        // A return may move an existing selection offscreen, but never a
        // selection that was created or changed after the return request.
        for length in [0, 14] {
            view.setSelectedRange(NSRange(location: 0, length: length))
            view.highlight("60", follow: true, reveal: UUID())
            view.setSelectedRange(next)
            await fixture.settle()
            #expect(clip.bounds.origin == before)
            #expect(view.selectedRange() == next)
            #expect(try fixture.copy() == "PATROL LINE 01")
        }
    }

    @MainActor private final class State: ObservableObject {
        @Published var follow = true
        let reveal = UUID(), document = UUID()
        var jumped: [String] = []
        let cues: [LyricDomain.Cue] = (0..<80).map { i in
            .init(id: String(i), text: String(format: "PATROL LINE %02d", i),
                  sourceStartMS: Int64(i * 1000), sourceEndMS: nil, tokens: [], linkedCueID: nil, agentID: nil)
        }
    }

    private struct Reader: View {
        @ObservedObject var state: State
        var embedded = false
        var body: some View {
            ScrollView {
                LyricSelectableLine(cues: state.cues, documentID: state.document,
                    currentID: "46", follow: state.follow, reveal: state.reveal, canSeek: true,
                    seekTitle: "Jump", seek: { state.jumped.append($0.id) }, interact: { state.follow = false },
                    reader: embedded ? ReaderOptions(text: { $0.text }, translation: false, font: 20,
                        spacing: 24, match: nil, range: nil, bookmark: nil, save: { _ in }) : nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22)
            }
            .scrollIndicators(.never)
        }
    }

    @MainActor private final class Fixture {
        let state: State
        let window: Panel
        let host: NSHostingView<Reader>
        let view: LyricSelectableLine.TextView
        let scroll: NSScrollView
        init(embedded: Bool = false) async throws {
            _ = NSApplication.shared
            let state = State()
            let host = NSHostingView(rootView: Reader(state: state, embedded: embedded))
            let desktop = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
            let origin = desktop.isNull ? CGPoint(x: 10_000, y: 10_000)
                : CGPoint(x: desktop.maxX + 2048, y: desktop.maxY + 2048)
            let window = Panel(contentRect: CGRect(origin: origin, size: CGSize(width: 740, height: 552)),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            do {
                let deadline = ContinuousClock.now.advanced(by: .seconds(3))
                repeat {
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(20))
                    if let candidate = Self.find(host), let scroll = candidate.enclosingScrollView,
                       candidate.bounds.height > 2000, scroll.contentView.bounds.origin.y > 1000 {
                        self.state = state; self.host = host; self.window = window
                        self.view = candidate; self.scroll = scroll
                        return
                    }
                } while ContinuousClock.now < deadline
                throw CocoaError(.featureUnsupported)
            } catch {
                window.close()
                throw error
            }
        }
        private static func find(_ view: NSView) -> LyricSelectableLine.TextView? {
            if let value = view as? LyricSelectableLine.TextView { return value }
            for child in view.subviews { if let value = find(child) { return value } }
            return nil
        }
        func settle() async {
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        func event(_ type: NSEvent.EventType, at point: CGPoint, number: Int) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime + Double(number) * 0.02,
                windowNumber: window.windowNumber, context: nil, eventNumber: number,
                clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        }
        func copy() throws -> String {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            try #require(view.writeSelection(to: board, types: view.writablePasteboardTypes))
            return try #require(board.string(forType: .string))
        }
    }

    @MainActor private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }
}
