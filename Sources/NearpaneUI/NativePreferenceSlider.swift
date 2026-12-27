import AppKit
import SwiftUI

// macOS 26 can publish an unlabelled cell for a SwiftUI slider in a
// nested scroll view. Keep the tracking, focus ring and AX actions native.
struct NativePreferenceSlider: NSViewRepresentable {
    let label: String
    let identifier: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let editing: (Bool) -> Void

    // Inside a nested scroll view AppKit can expose the cell, not the
    // slider, as the actionable AXSlider. Both must advance the same stop.
    private final class Cell: NSSliderCell {
        override func accessibilityPerformIncrement() -> Bool {
            guard let slider = controlView as? Control, slider.step != nil else {
                return super.accessibilityPerformIncrement()
            }
            return slider.accessibilityPerformIncrement()
        }

        override func accessibilityPerformDecrement() -> Bool {
            guard let slider = controlView as? Control, slider.step != nil else {
                return super.accessibilityPerformDecrement()
            }
            return slider.accessibilityPerformDecrement()
        }
    }

    final class Control: NSSlider {
        override class var cellClass: AnyClass? {
            get { Cell.self }
            set {}
        }
        var editing: ((Bool) -> Void)?
        var change: ((Double) -> Void)?
        var step: Double?
        private(set) var trackingPointer = false

        override func accessibilityPerformIncrement() -> Bool {
            guard let step else { return super.accessibilityPerformIncrement() }
            return move(by: step)
        }

        override func accessibilityPerformDecrement() -> Bool {
            guard let step else { return super.accessibilityPerformDecrement() }
            return move(by: -step)
        }

        private func move(by delta: Double) -> Bool {
            guard isEnabled else { return false }
            doubleValue = min(maxValue, max(minValue, doubleValue + delta))
            changed()
            return true
        }

        override func keyDown(with event: NSEvent) {
            if let step {
                switch event.keyCode {
                case 123, 125: _ = move(by: -step); return
                case 124, 126: _ = move(by: step); return
                default: break
                }
            }
            super.keyDown(with: event)
        }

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

        @objc func changed() {
            if let step, !trackingPointer {
                let offset = doubleValue - minValue
                doubleValue = minValue + (offset / step).rounded() * step
            }
            change?(step == nil ? doubleValue.rounded() : doubleValue)
        }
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
        slider.step = step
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
