import AppKit

/// A monochrome template of the approved 2026-12-05 paired brand mark.
/// The two contours are traced from the approved reference, without its app tile
/// or wordmark. A one-point optical seam keeps the pair distinct at menu size.
public enum NearpaneMenuBarIcon {
    public static func image() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState(); defer { context.restoreGState() }

            // The approved symbol occupies x157...550, y262...568 in the
            // reference. Preserve that 394:307 proportion, at 16 points wide.
            let scale: CGFloat = 16 / 394
            context.translateBy(x: 1, y: (18 + 307 * scale) / 2)
            context.scaleBy(x: scale, y: -scale)
            context.setShouldAntialias(true)
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(silhouette())
            context.fillPath()

            // The source's fine white S-seam is about 0.6 pt at this size.
            // Clear a 1 pt channel along its measured centre so macOS can tint
            // both pieces together without losing the seam on a 1x display.
            let seam = CGMutablePath()
            let seamPoints: [(CGFloat, CGFloat)] = [
                (329, -4), (307.5, 10), (301, 13), (289, 18), (275.5, 28),
                (265.5, 38), (251, 58), (241.5, 78), (235, 98), (232.5, 118),
                (232.5, 178), (232, 198), (228, 218), (221, 238), (210, 258),
                (193, 278), (182.5, 288), (165, 298), (153.5, 303), (140, 310)
            ]
            seam.addLines(between: seamPoints.map { CGPoint(x: $0.0, y: $0.1) })
            context.setBlendMode(.clear)
            context.setLineWidth(1 / scale)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(seam)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Nearpane"
        return image
    }

    private static func silhouette() -> CGPath {
        // Source: design/assets/brand-20261205/brand-reference-approved.png.
        // Coordinates are relative to (157, 262). Pixel-contour simplification
        // is limited to 2 source pixels (under 0.09 pt in this template).
        let contours: [[(CGFloat, CGFloat)]] = [
            [
                (156, 0), (319, 2), (302, 6), (276, 20), (251, 45),
                (236, 71), (226, 110), (226, 188), (223, 213), (214, 240),
                (195, 269), (169, 292), (141, 304), (90, 307), (56, 300),
                (34, 286), (19, 271), (1, 235), (0, 91), (2, 78),
                (8, 66), (8, 57), (17, 49), (19, 41), (34, 24),
                (64, 6), (91, 1)
            ],
            [
                (340, 9), (354, 11), (375, 23), (387, 39), (393, 56),
                (394, 224), (390, 246), (382, 264), (355, 293), (335, 303),
                (319, 307), (161, 307), (161, 304), (171, 302), (187, 293),
                (207, 275), (219, 259), (232, 232), (240, 194), (242, 101),
                (256, 63), (268, 45), (290, 24), (319, 11)
            ]
        ]
        let path = CGMutablePath()
        for contour in contours {
            guard let first = contour.first else { continue }
            path.move(to: CGPoint(x: first.0, y: first.1))
            for (x, y) in contour.dropFirst() { path.addLine(to: CGPoint(x: x, y: y)) }
            path.closeSubpath()
        }
        return path
    }
}
