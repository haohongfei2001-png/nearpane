import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor struct NotebookDateLayoutTests {
    @MainActor private final class Text {
        var value: String
        init(_ value: String) { self.value = value }
    }

    @MainActor private struct Fixture {
        let value: Text
        let editor: NotebookTextEditor.TextView
        let coordinator: NotebookTextEditor.Coordinator
        let window: NSWindow

        init(_ text: String, width: CGFloat = 420, font: NSFont? = nil) {
            _ = NSApplication.shared
            let value = Text(text)
            self.value = value
            coordinator = NotebookTextEditor(text: Binding(get: { value.value }, set: { value.value = $0 }),
                identifier: "notebook-date-layout").makeCoordinator()
            editor = NotebookTextEditor.TextView(frame: NSRect(x: 0, y: 0, width: width, height: 400))
            editor.isRichText = false
            editor.allowsUndo = true
            editor.isHorizontallyResizable = false
            editor.isVerticallyResizable = true
            editor.textContainerInset = .zero
            editor.textContainer?.lineFragmentPadding = 0
            editor.textContainer?.widthTracksTextView = false
            editor.textContainer?.size = NSSize(width: width, height: 10_000)
            editor.string = text
            editor.font = font ?? NSFont.monospacedSystemFont(ofSize: 16, weight: .regular)
            editor.delegate = coordinator
            editor.layoutManager?.delegate = editor
            window = NSWindow(contentRect: editor.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = editor
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(editor)
        }

        func dates(_ offsets: [Int]) {
            let markers = offsets.enumerated().map {
                NotebookTextEditor.DateMarker(offset: $0.element, title: "2026-12-0\($0.offset + 1)")
            }
            // Match updateNSView: composition completion reads the accepted
            // projection from its coordinator before refreshing native layout.
            coordinator.parent.dateMarkers = markers
            editor.dateMarkers = markers
        }

        func lines() throws -> [(characters: NSRange, rect: NSRect)] {
            let layout = try #require(editor.layoutManager)
            let container = try #require(editor.textContainer)
            layout.ensureLayout(for: container)
            var result: [(NSRange, NSRect)] = []
            var glyph = 0
            while glyph < layout.numberOfGlyphs {
                var range = NSRange()
                let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range)
                try #require(NSMaxRange(range) > glyph)
                result.append((layout.characterRange(forGlyphRange: range, actualGlyphRange: nil), rect))
                glyph = NSMaxRange(range)
            }
            return result
        }

        func export(_ filename: String) throws {
            guard let directory = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] else { return }
            let root = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let bitmap = try #require(editor.bitmapImageRepForCachingDisplay(in: editor.bounds))
            editor.cacheDisplay(in: editor.bounds, to: bitmap)
            let bytes = try #require(bitmap.representation(using: .png, properties: [:]))
            try bytes.write(to: root.appendingPathComponent(filename))
        }
    }

    @Test func datesSplitShortNativeLinesWithoutChangingTextOrCopy() throws {
        let fixture = Fixture("ABCDEF")
        defer { fixture.window.close() }
        fixture.editor.setSelectedRange(NSRange(location: 1, length: 4))
        fixture.dates([0, 2, 4])
        let lines = try fixture.lines()
        #expect(lines.map(\.characters) == [NSRange(location: 0, length: 2),
            NSRange(location: 2, length: 2), NSRange(location: 4, length: 2)])
        try #require(lines.count == 3)
        #expect(lines[1].rect.minY >= lines[0].rect.maxY - 0.5)
        #expect(lines[2].rect.minY >= lines[1].rect.maxY - 0.5)
        #expect(fixture.editor.string == "ABCDEF" && fixture.editor.textStorage?.string == "ABCDEF")
        #expect(fixture.editor.selectedRange() == NSRange(location: 1, length: 4))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        fixture.editor.setSelectedRange(NSRange(location: 0, length: 6))
        #expect(fixture.editor.writeSelection(to: pasteboard, types: fixture.editor.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == "ABCDEF")

        fixture.dates([])
        #expect(try fixture.lines().count == 1)
        #expect(fixture.editor.string == "ABCDEF" && fixture.editor.selectedRange() == NSRange(location: 0, length: 6))
        fixture.dates([0, 2, 4])
        #expect(try fixture.lines().count == 3)

        let reading = Fixture("昨日正文 Yesterday今日正文 Today次日正文 Tomorrow",
            font: NSFont.systemFont(ofSize: 16))
        defer { reading.window.close() }
        reading.dates([0, 14, 24])
        #expect(try reading.lines().map(\.characters) == [NSRange(location: 0, length: 14),
            NSRange(location: 14, length: 10), NSRange(location: 24, length: 13)])
        #expect(reading.editor.string == "昨日正文 Yesterday今日正文 Today次日正文 Tomorrow")
        reading.window.makeFirstResponder(nil)
        try reading.export("continuous-notebook-multiple-dates.png")
    }

    @Test func existingHardAndSoftLineBreaksDoNotGainEmptyLines() throws {
        for (text, offsets) in [("AB\nCD\nEF", [0, 3, 6]), ("AB\r\nCD\r\nEF", [0, 4, 8]),
                                ("AB\nCD\nEF", [0, 2, 5])] {
            let fixture = Fixture(text)
            defer { fixture.window.close() }
            let before = try fixture.lines()
            fixture.dates(offsets)
            let after = try fixture.lines()
            #expect(before.count == 3 && after.map(\.characters) == before.map(\.characters))
            #expect(fixture.editor.string == text)
            if before.count == 3, after.count == 3 {
                #expect(abs(after[1].rect.minY - before[1].rect.minY - NotebookTextEditor.TextView.dateMarkerHeight) < 0.5)
                #expect(abs(after[2].rect.minY - before[2].rect.minY - 2 * NotebookTextEditor.TextView.dateMarkerHeight) < 0.5)
            }
        }

        let font = NSFont.monospacedSystemFont(ofSize: 16, weight: .regular)
        let width = ("AB" as NSString).size(withAttributes: [.font: font]).width + 0.1
        let fixture = Fixture("ABCDEF", width: width, font: font)
        defer { fixture.window.close() }
        let before = try fixture.lines()
        try #require(before.map(\.characters) == [NSRange(location: 0, length: 2),
            NSRange(location: 2, length: 2), NSRange(location: 4, length: 2)])
        fixture.dates([0, 2, 4])
        #expect(try fixture.lines().map(\.characters) == before.map(\.characters))
    }

    @Test func boundariesSurviveFontRunsAndUnicodeGlyphMapping() throws {
        for (text, offsets, lengths) in [("ABCDEF", [0, 2, 4], [2, 2, 2]),
                                         ("A🧪中文e\u{301}F", [0, 3, 5], [3, 2, 3]),
                                         ("Ae\u{301}中文EF", [0, 3, 5], [3, 2, 2]),
                                         ("fi", [0, 1], [1, 1])] {
            let fixture = Fixture(text, font: try #require(NSFont(name: "Times-Roman", size: 18)))
            defer { fixture.window.close() }
            if text == "ABCDEF" {
                fixture.editor.textStorage?.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 18),
                    range: NSRange(location: offsets[1], length: lengths[1]))
            } else if text == "fi" {
                fixture.editor.textStorage?.addAttribute(.ligature, value: 1, range: NSRange(location: 0, length: 2))
            }
            fixture.dates(offsets)
            let lines = try fixture.lines()
            #expect(lines.map(\.characters) == zip(offsets, lengths).map { NSRange(location: $0.0, length: $0.1) })
            #expect(fixture.editor.string == text && fixture.value.value == text)
            let layout = try #require(fixture.editor.layoutManager)
            let container = try #require(fixture.editor.textContainer)
            for offset in offsets {
                let glyph = layout.glyphIndexForCharacter(at: offset)
                let properties = layout.propertyForGlyph(at: glyph)
                #expect(!properties.contains(.null) && !properties.contains(.controlCharacter))
                let bounds = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
                #expect(bounds.width > 0 && bounds.height > 0)
            }
        }
    }

    @Test func dateLayoutPreservesMarkedTextAndNativeUndo() throws {
        let fixture = Fixture("ABCDEF")
        defer { fixture.window.close() }
        fixture.dates([0, 2, 4])
        #expect(try fixture.lines().count == 3)
        let history = try #require(fixture.editor.undoManager)
        history.groupsByEvent = false
        history.beginUndoGrouping()
        fixture.editor.setMarkedText("拼音", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: 2, length: 0))
        let selection = fixture.editor.selectedRange()
        try #require(fixture.editor.hasMarkedText())
        #expect(fixture.editor.markedRange() == NSRange(location: 2, length: 2))
        _ = try fixture.lines()
        #expect(fixture.editor.hasMarkedText() && fixture.editor.selectedRange() == selection)
        #expect(fixture.editor.string == "AB拼音CDEF")
        fixture.editor.insertText("中文", replacementRange: fixture.editor.markedRange())
        history.endUndoGrouping()
        #expect(!fixture.editor.hasMarkedText() && fixture.editor.string == "AB中文CDEF")
        #expect(fixture.value.value == fixture.editor.string)
        history.undo()
        #expect(fixture.editor.string == "ABCDEF" && fixture.value.value == "ABCDEF")
        #expect(try fixture.lines().count == 3)
        history.redo()
        #expect(fixture.editor.string == "AB中文CDEF" && fixture.value.value == "AB中文CDEF")
    }
}
