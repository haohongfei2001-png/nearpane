import AppKit
import SwiftUI

// macOS 26 can publish an unlabelled cell for a SwiftUI slider in a
// nested scroll view. Keep the tracking, focus ring and AX actions native.
struct NativePreferenceSlider: NSViewRepresentable {
    let label: String
    let identifier: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let editing: (Bool) -> Void

    final class Control: NSSlider {
        var editing: ((Bool) -> Void)?
        var change: ((Double) -> Void)?
        private(set) var trackingPointer = false

        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            trackingPointer = true
            editing?(true)
            defer {
                trackingPointer = false
                editing?(false)
            }
            super.mouseDown(with: event)
        }

        @objc func changed() { change?(doubleValue.rounded()) }
    }

    func makeNSView(context: Context) -> Control {
        let slider = Control(frame: .zero)
        slider.isContinuous = true
        slider.target = slider
        slider.action = #selector(Control.changed)
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: Control, context: Context) {
        slider.editing = editing
        slider.change = { [binding = $value] in binding.wrappedValue = $0 }
        slider.setAccessibilityLabel(label)
        slider.setAccessibilityIdentifier(identifier)
        (slider.cell as? NSSliderCell)?.setAccessibilityLabel(label)
        slider.isEnabled = context.environment.isEnabled && range.lowerBound < range.upperBound
        slider.trackFillColor = context.environment.colorSchemeContrast == .increased ? nil
            : NSColor(cgColor: Color.accentColor.resolve(in: context.environment).cgColor)
        if !slider.trackingPointer {
            slider.minValue = range.lowerBound
            slider.maxValue = max(range.upperBound, range.lowerBound + 1)
            slider.doubleValue = value
        }
    }
}
