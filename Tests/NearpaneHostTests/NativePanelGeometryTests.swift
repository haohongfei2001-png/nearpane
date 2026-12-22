#if canImport(RiftletCore) && canImport(SaytileKit)
import AppKit
import Foundation
import Testing
@testable import NearpaneHost

@MainActor
struct NativePanelGeometryTests {
    #if DEBUG
    // A hosted document can answer a semantic hit even when its enclosing
    // scroll area only exposes the viewport, with no listed AX children.
    private final class Viewport: NSScrollView {
        override func accessibilityHitTest(_ point: NSPoint) -> Any? { self }
    }
    private final class Document: NSView {
        var target: AnyObject?
        override func accessibilityRole() -> NSAccessibility.Role? { .unknown }
        override func accessibilityHitTest(_ point: NSPoint) -> Any? {
            guard let window, visibleRect.contains(convert(window.convertPoint(fromScreen: point), from: nil))
                else { return nil }
            return target
        }
    }
    private final class Action: NSAccessibilityElement {
        var count = 0
        override func accessibilityPerformPress() -> Bool { count += 1; return true }
    }

    @Test func scrollDocumentRequiresOwnedSemanticAction() async throws {
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 140, height: 100)
        let panel = NSPanel(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        let other = NSPanel(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        defer { panel.close(); other.close() }
        let viewport = Viewport(frame: bounds)
        panel.contentView = viewport
        let document = Document(frame: bounds)
        viewport.documentView = document
        viewport.layoutSubtreeIfNeeded()
        let key = "document-commit"
        let foreign = NSButton(frame: bounds)
        foreign.setAccessibilityIdentifier(key)
        other.contentView = foreign
        document.target = foreign
        #expect(!UnifiedWorkbenchAcceptance.containsAccessibilityIdentifier(key, in: panel))
        let action = Action()
        action.setAccessibilityIdentifier(key)
        action.setAccessibilityRole(.button)
        action.setAccessibilityParent(document)
        action.setAccessibilityEnabled(true)
        action.setAccessibilityFrame(panel.convertToScreen(bounds))
        document.target = action
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: output) }
        #expect(try await UnifiedWorkbenchAcceptance.press(key, in: panel, diagnostics: output))
        #expect(action.count == 1)
    }
    #endif

    #if DEBUG && canImport(NearpaneLyricsModule)
    @Test func rightEdgeNeverRecoversHistoricalBrowserWidths() {
        var frame = CGRect(x: 0, y: 31, width: 776, height: 678)
        for (available, expected) in [(948, 776), (700, 700), (948, 700), (776, 700), (668, 668), (776, 668)] {
            frame = BrowserFullscreenAcceptance.expectedRightFrame(previous: frame,
                area: CGRect(x: 0, y: 31, width: available, height: 679))
            #expect(frame == CGRect(x: 0, y: 31, width: expected, height: 678))
        }
    }
    #endif
    @Test func secondaryPanelChecksActualAdaptiveExtentAndDisplay() {
        let screen = CGRect(x: -800, y: -200, width: 800, height: 1250)
        let compact = CGRect(x: -240, y: 982, width: 240, height: 68)
        let expanded = CGRect(x: -240, y: 802, width: 240, height: 248)
        func matches(_ request: CGRect?, _ observed: CGRect) -> Bool {
            NativeAcceptanceProbe.matchesPlacement(requested: request, observed: observed, area: screen)
        }
        #expect(matches(compact, compact))
        #expect(matches(expanded, expanded.offsetBy(dx: -0.5, dy: -0.5)))
        #expect(!matches(compact, expanded))
        #expect(!matches(nil, compact))
        #expect(!matches(compact, compact.offsetBy(dx: 0, dy: -30)))
        let wrongDisplay = compact.offsetBy(dx: 800, dy: 0)
        #expect(!matches(wrongDisplay, wrongDisplay))
        let aboveMenu = compact.offsetBy(dx: 0, dy: 30)
        #expect(!matches(aboveMenu, aboveMenu))
        #expect(!matches(.zero, .zero))
    }
}
#endif
