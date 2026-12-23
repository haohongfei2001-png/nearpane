import AppKit
import SwiftUI
import NearpaneCore

extension ProductAccent {
    public var color: Color {
        switch self {
        case .system: Color(nsColor: .controlAccentColor)
        case .purple: Color(nsColor: Self.referenceViolet)
        case .blue: Color(nsColor: .systemBlue)
        case .teal: Color(nsColor: .systemTeal)
        case .green: Color(nsColor: .systemGreen)
        case .orange: Color(nsColor: .systemOrange)
        case .pink: Color(nsColor: .systemPink)
        case .graphite: Color(nsColor: .systemGray)
        }
    }

    // The reference voice glyph uses violet on a light control. Keep its hue legible on dark glass.
    private static let referenceViolet = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.76, green: 0.68, blue: 1, alpha: 1)
            : NSColor(srgbRed: 0.52, green: 0.24, blue: 0.90, alpha: 1)
    }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .purple: "紫色"
        case .blue: "蓝色"
        case .teal: "青色"
        case .green: "绿色"
        case .orange: "橙色"
        case .pink: "粉色"
        case .graphite: "石墨色"
        }
    }
}

extension View {
    public func productAccent(_ accent: ProductAccent) -> some View {
        // Native SwiftUI controls read tint. AppKit representables resolve Color.accentColor
        // from their context; setting tint alone leaves those views on the system accent.
        tint(accent.color).accentColor(accent.color)
    }
}

public struct AccentSettings: View {
    let host: HostSession
    public init(host: HostSession) { self.host = host }

    public var body: some View {
        HStack {
            Text("强调色").accessibilityHidden(true)
            Spacer(minLength: 12)
            AccentPicker(selection: host.configuration.accent) { value in
                Task { await host.setAccent(value) }
            }.fixedSize()
        }
    }
}

struct AccentPicker: NSViewRepresentable {
    let selection: ProductAccent
    let select: (ProductAccent) -> Void

    final class Control: NSPopUpButton {
        var selectAccent: ((ProductAccent) -> Void)?

        @objc func changed() {
            let choices = ProductAccent.allCases
            guard choices.indices.contains(indexOfSelectedItem) else { return }
            selectAccent?(choices[indexOfSelectedItem])
        }
    }

    func makeNSView(context: Context) -> Control {
        let popup = Control(frame: .zero, pullsDown: false)
        for accent in ProductAccent.allCases {
            popup.addItem(withTitle: accent.label)
            let color = NSColor(accent.color)
            popup.lastItem?.image = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { _ in
                let path = NSBezierPath(ovalIn: NSRect(x: 2, y: 1, width: 14, height: 14))
                color.setFill()
                path.fill()
                NSColor.labelColor.withAlphaComponent(0.16).setStroke()
                path.lineWidth = 0.6
                path.stroke()
                return true
            }
        }
        popup.target = popup
        popup.action = #selector(Control.changed)
        popup.setAccessibilityLabel("强调色")
        popup.setAccessibilityIdentifier("nearpane-accent")
        (popup.cell as? NSPopUpButtonCell)?.setAccessibilityLabel("强调色")
        return popup
    }

    func updateNSView(_ popup: Control, context: Context) {
        popup.selectAccent = select
        popup.isEnabled = context.environment.isEnabled
        if let i = ProductAccent.allCases.firstIndex(of: selection), popup.indexOfSelectedItem != i {
            popup.selectItem(at: i)
        }
    }
}
