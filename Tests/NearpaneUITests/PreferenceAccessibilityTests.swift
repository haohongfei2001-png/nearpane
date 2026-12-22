import AppKit
import NearpaneCore
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor
struct PreferenceAccessibilityTests {
    @Test func actionsSurviveNestedScrollContentWithoutKeyboardFocus() throws {
        final class Trace {
            var widths: [Double] = []
            var accents: [ProductAccent] = []
            var pointerEditing = false
        }
        let trace = Trace()
        let host = NSHostingView(rootView: ScrollView {
            PreferenceGroup {
                AccentPicker(selection: .system) { trace.accents.append($0) }
                NativePreferenceSlider(label: "侧栏宽度", identifier: "sidebar-width",
                    value: Binding(get: { 240 }, set: { trace.widths.append($0) }),
                    range: 180...480) { trace.pointerEditing = $0 }
            }
        })
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        defer { panel.contentView = nil }
        host.layoutSubtreeIfNeeded()
        func find<T: NSView>(_ type: T.Type, _ root: NSView) -> T? {
            if let item = root as? T { return item }
            for child in root.subviews {
                if let item = find(type, child) { return item }
            }
            return nil
        }
        let slider = try #require(find(NativePreferenceSlider.Control.self, host))
        #expect(slider.accessibilityIdentifier() == "sidebar-width")
        #expect((slider.cell as? NSSliderCell)?.accessibilityLabel() == "侧栏宽度")
        _ = slider.accessibilityPerformIncrement()
        #expect(trace.widths.count == 1)
        #expect((trace.widths.first ?? 0) > 240)
        #expect(!trace.pointerEditing)
        let popup = try #require(find(AccentPicker.Control.self, host))
        #expect(popup.accessibilityIdentifier() == "nearpane-accent")
        #expect((popup.cell as? NSPopUpButtonCell)?.accessibilityLabel() == "强调色")
        popup.selectItem(withTitle: "蓝色")
        _ = popup.sendAction(popup.action, to: popup.target)
        #expect(trace.accents == [.blue])
        #expect(!panel.isVisible && !panel.isKeyWindow)
    }
}
