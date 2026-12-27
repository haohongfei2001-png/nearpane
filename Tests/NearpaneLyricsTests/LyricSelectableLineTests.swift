import AppKit
import Testing
import LyricCore
@testable import LyricUI

@MainActor struct LyricSelectableLineTests {
    @Test func nativeTextMenuKeepsCopyAndTheExactLineActionWhilePlaybackUpdates() throws {
        _ = NSApplication.shared
        let view = LyricSelectableLine.TextView(frame: NSRect(x: 0, y: 0, width: 420, height: 80))
        view.isEditable = false; view.isSelectable = true
        view.install([cue("An authored lyric line for native menu verification.")], documentID: UUID())
        view.seekTitle = "从这一句播放"
        var originalLine = 0, laterLine = 0, interaction = 0
        view.seek = { _ in { originalLine += 1 } }
        view.interact = { interaction += 1 }
        let window = NSWindow(contentRect: view.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        view.setSelectedRange(NSRange(location: 0, length: (view.string as NSString).length))
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 20, y: 60),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try #require(view.menu(for: event))
        let seek = try #require(menu.items.first { $0.identifier?.rawValue == "lyrics-play-from-line" })
        #expect(seek.title == "从这一句播放" && seek.isEnabled)
        #expect(menu.items.contains { $0.action == NSSelectorFromString("copy:") })
        #expect(interaction == 1)
        view.seek = { _ in { laterLine += 1 } }
        let action = try #require(seek.action)
        // NSObject.perform(_:) is the Swift spelling of performSelector:.
        // Dispatching that inherited selector treats the menu item as a SEL.
        try #require(action == NSSelectorFromString("seekToLyricLine:"))
        let sent = NSApp.sendAction(action, to: seek.target, from: seek)
        #expect(sent)
        #expect(originalLine == 1 && laterLine == 0)
        view.seek = nil
        let untimedMenu = try #require(view.menu(for: event))
        #expect(untimedMenu.items.first?.isEnabled == false)
        #expect(view.isSelectable && view.string == "An authored lyric line for native menu verification.")
    }

    private func cue(_ text: String) -> LyricDomain.Cue {
        .init(id: text, text: text, sourceStartMS: 0, sourceEndMS: nil,
              tokens: [], linkedCueID: nil, agentID: nil)
    }

    @Test func bothHalvesOfTheLastGlyphSeekTheSameCueAndTrailingSpaceDoesNot() throws {
        _ = NSApplication.shared
        let view = LyricSelectableLine.TextView(frame: NSRect(x: 0, y: 0, width: 420, height: 250))
        view.install([cue("读到这里"), cue("A second line")], documentID: UUID())
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        layout.ensureLayout(for: container)
        for (index, suffix) in ["里", "e"].enumerated() {
            let range = (view.string as NSString).range(of: suffix, options: .backwards)
            try #require(range.location != NSNotFound)
            let glyph = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let box = layout.boundingRect(forGlyphRange: glyph, in: container)
                .offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y)
            let right = NSPoint(x: box.minX + box.width * 0.75, y: box.midY)
            #expect(view.characterIndexForInsertion(at: right) == NSMaxRange(range))
            #expect(view.cueIndex(at: NSPoint(x: box.minX + box.width * 0.25, y: box.midY)) == index)
            #expect(view.cueIndex(at: right) == index)
            #expect(view.cueIndex(at: NSPoint(x: box.maxX + 12, y: box.midY)) == nil)
        }
    }

    @Test func oneNativeSelectionIncludesLineBreaksAndSurvivesPlaybackHighlightChanges() throws {
        _ = NSApplication.shared
        let view = LyricSelectableLine.TextView(frame: NSRect(x: 0, y: 0, width: 420, height: 250))
        view.isEditable = false
        view.isSelectable = true
        let lines = ["一段🎶abc", "第二行xyz", "third"]
        let documentID = UUID()
        let cues = lines.map { cue($0) }
        view.install(cues, documentID: documentID)
        #expect(view.string == lines.joined(separator: "\n"))
        let expected = "🎶abc\n第二行"
        let range = (view.string as NSString).range(of: expected)
        try #require(range.location != NSNotFound)
        view.setSelectedRange(range)
        view.highlight(lines[0], follow: false, reveal: UUID())
        view.install(cues, documentID: documentID)
        view.highlight(lines[1], follow: false, reveal: UUID())
        #expect(view.selectedRange() == range)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(view.writeSelection(to: board, types: view.writablePasteboardTypes))
        #expect(board.string(forType: .string) == expected)
        var jumped: [Int] = []
        view.seek = { index in { jumped.append(index) } }
        view.action(at: range.location)?()
        view.action(at: NSMaxRange(range))?()
        #expect(jumped == [0, 1])
        #expect(view.selectedRange() == range)
        // Selection affinity and a repeated copy must not change line breaks
        // or split non-BMP characters. Use a private native pasteboard.
        for snippet in ["第二行xyz", "行xyz\nthird", "🎶abc\n第二行xyz\nthird"] {
            let selection = (view.string as NSString).range(of: snippet)
            try #require(selection.location != NSNotFound)
            view.setSelectedRange(selection, affinity: .upstream, stillSelecting: false)
            view.highlight(lines[2], follow: false, reveal: UUID())
            view.install(cues, documentID: documentID)
            board.clearContents()
            #expect(view.writeSelection(to: board, types: view.writablePasteboardTypes))
            #expect(board.string(forType: .string) == snippet)
        }
        view.install([cue("New recording")], documentID: UUID())
        #expect(view.selectedRange() == NSRange(location: 0, length: 0))
        #expect(view.string == "New recording")
    }

    @Test func hostedSongMenuOffersOnlyInPlaceActionsAndRespectsOfflineMode() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "LyricMenu-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        var settings = LyricSettings()
        settings.onlineLyrics = false
        settings.save(to: defaults)
        let model = LyricAppModel(storageURL: root, defaults: defaults)
        let board = LyricSongMenu.Coordinator(model: model, allowsManagement: false)
        let offline = board.makeMenu().items.compactMap { $0.representedObject as? String }
        #expect(offline == ["player", "import", "reject"])
        let standalone = LyricSongMenu.Coordinator(model: model, allowsManagement: true)
        let other = standalone.makeMenu().items.compactMap { $0.representedObject as? String }
        #expect(!other.contains("versions") && !other.contains("retry") && !other.contains("timing"))
        #expect(other.contains("full") && other.contains("import"))
        model.show(.candidates)
        #expect(model.presentation == nil && model.candidateTask == nil)
    }
}
