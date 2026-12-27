import AppKit
import NearpaneCore
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor
struct PreferenceAccessibilityTests {
    @Test(arguments: [true, false], [CGFloat(420), 528])
    func settingReceivesOneClickAcrossTheLabelAndSwitch(enabled: Bool, width: CGFloat) async throws {
        _ = NSApplication.shared
        final class Trace {
            var writes: [Bool] = []
        }
        let trace = Trace()
        let panel = NSPanel(contentRect: NSRect(x: 30000, y: 30000, width: width, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.orderOut(nil); panel.close() }
        let row = PreferenceGroup {
            PreferenceSwitch(width == 420 ? "在菜单栏显示 Nearpane 图标" : "全屏时显示纵向按钮板",
                             height: width == 420 ? 52 : 55, isOn: Binding(
                get: { trace.writes.last ?? false }, set: { trace.writes.append($0) }))
                .disabled(!enabled)
        }
        let view = NSHostingView(rootView: row.font(.system(size: 14)).controlSize(.small)
            .padding(.horizontal, 24).frame(width: width, height: 100))
        panel.contentView = view
        panel.orderFront(nil)
        panel.makeKey()
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        // Deliver only to this fixture window. Posting the pair together also
        // supplies mouseUp to an NSSwitch that tracks inside mouseDown.
        for (index, x) in [CGFloat(58), width - 128, width - 56].enumerated() {
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: kind, location: NSPoint(x: x, y: 50),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: index * 2 + (kind == .leftMouseDown ? 0 : 1),
                    clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(200))
            #expect(trace.writes.count == (enabled ? index + 1 : 0))
        }
        #expect(trace.writes == (enabled ? [true, false, true] : []))
    }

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
        let cell = try #require(slider.cell as? NSSliderCell)
        trace.widths.removeAll()
        slider.minValue = 240
        slider.maxValue = 414
        slider.doubleValue = 240
        slider.step = WorkbenchButtonGrid.railPitch
        #expect(cell.accessibilityPerformIncrement())
        #expect(slider.doubleValue == 298 && trace.widths == [298])
        #expect(cell.accessibilityPerformDecrement())
        #expect(slider.doubleValue == 240 && trace.widths == [298, 240])
        slider.isEnabled = false
        #expect(!cell.accessibilityPerformIncrement())
        #expect(!trace.pointerEditing && trace.widths.count == 2)
        let popup = try #require(find(AccentPicker.Control.self, host))
        #expect(popup.accessibilityIdentifier() == "nearpane-accent")
        #expect((popup.cell as? NSPopUpButtonCell)?.accessibilityLabel() == "强调色")
        popup.selectItem(withTitle: "蓝色")
        _ = popup.sendAction(popup.action, to: popup.target)
        #expect(trace.accents == [.blue])
        #expect(!panel.isVisible && !panel.isKeyWindow)
    }
}
