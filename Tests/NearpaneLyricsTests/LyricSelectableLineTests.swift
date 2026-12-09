import AppKit
import Testing
@testable import LyricUI

@MainActor struct LyricSelectableLineTests {
    @Test func nativeTextMenuKeepsCopyAndTheExactLineActionWhilePlaybackUpdates() throws {
        _ = NSApplication.shared
        let view = LyricSelectableLine.TextView(frame: NSRect(x: 0, y: 0, width: 420, height: 80))
        view.isEditable = false; view.isSelectable = true
        view.string = "An authored lyric line for native menu verification."
        view.seekTitle = "从这一句播放"
        var originalLine = 0, laterLine = 0, interaction = 0
        view.seek = { originalLine += 1 }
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
        view.seek = { laterLine += 1 }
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
}
