import AppKit

/// Nearpane's own n + companion rail mark, derived from the existing website
/// favicon. No outer app tile, accent colour, system sidebar glyph or font file.
public enum NearpaneMenuBarIcon {
    public static func image() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState(); defer { context.restoreGState() }
            context.translateBy(x: 1, y: 16.5)
            context.scaleBy(x: 0.5, y: -0.5)
            context.translateBy(x: -16, y: -17)
            context.setFillColor(NSColor.black.cgColor)
            let n = CGMutablePath()
            n.move(to: CGPoint(x: 16, y: 43))
            [CGPoint(x: 16, y: 22), CGPoint(x: 22, y: 22), CGPoint(x: 22, y: 25)].forEach { n.addLine(to: $0) }
            n.addCurve(to: CGPoint(x: 30, y: 21), control1: CGPoint(x: 24, y: 22), control2: CGPoint(x: 27, y: 21))
            n.addCurve(to: CGPoint(x: 40, y: 32), control1: CGPoint(x: 36, y: 21), control2: CGPoint(x: 40, y: 25))
            [CGPoint(x: 40, y: 43), CGPoint(x: 34, y: 43), CGPoint(x: 34, y: 33)].forEach { n.addLine(to: $0) }
            n.addCurve(to: CGPoint(x: 29, y: 27), control1: CGPoint(x: 34, y: 29), control2: CGPoint(x: 32, y: 27))
            n.addCurve(to: CGPoint(x: 22, y: 34), control1: CGPoint(x: 25, y: 27), control2: CGPoint(x: 22, y: 30))
            n.addLine(to: CGPoint(x: 22, y: 43)); n.closeSubpath()
            context.addPath(n); context.fillPath()
            context.fill(CGRect(x: 45, y: 17, width: 3, height: 30))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Nearpane"
        return image
    }
}
