import AppKit
import Testing
@testable import NearpaneUI

@MainActor struct MenuBarIconTests {
    @Test(arguments: [1, 2])
    func pairedBrandMarkIsACentredTransparentTemplate(scale: Int) throws {
        let image = NearpaneMenuBarIcon.image()
        #expect(image.isTemplate && image.size == NSSize(width: 18, height: 18))
        #expect(image.accessibilityDescription == "Nearpane")
        let bitmap = try rasterized(image, scale: scale)
        var filled = Set<Int>()
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if alpha > 0.5 { filled.insert(y * bitmap.pixelsWide + x) }
                if x == 0 || y == 0 || x == bitmap.pixelsWide - 1 || y == bitmap.pixelsHigh - 1 {
                    #expect(alpha == 0)
                }
            }
        }
        #expect(filled.count > 140 * scale * scale && filled.count < 200 * scale * scale)

        let xs = filled.map { $0 % bitmap.pixelsWide }
        let ys = filled.map { $0 / bitmap.pixelsWide }
        let minX = try #require(xs.min()), maxX = try #require(xs.max())
        let minY = try #require(ys.min()), maxY = try #require(ys.max())
        #expect(abs(Double(minX + maxX + 1) / 2 - Double(bitmap.pixelsWide) / 2) <= 0.5 * Double(scale))
        #expect(abs(Double(minY + maxY + 1) / 2 - Double(bitmap.pixelsHigh) / 2) <= 0.5 * Double(scale))
        #expect(maxX - minX > maxY - minY)

        // A visible seam must separate two substantial panes at both backing
        // scales. This also rejects the former n mark with its thin side rail.
        var remaining = filled
        var componentSizes: [Int] = []
        while let first = remaining.first {
            remaining.remove(first)
            var pending = [first]
            var count = 0
            while let pixel = pending.popLast() {
                count += 1
                let x = pixel % bitmap.pixelsWide, y = pixel / bitmap.pixelsWide
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, nx < bitmap.pixelsWide, ny >= 0, ny < bitmap.pixelsHigh else { continue }
                    let neighbour = ny * bitmap.pixelsWide + nx
                    if remaining.remove(neighbour) != nil { pending.append(neighbour) }
                }
            }
            componentSizes.append(count)
        }
        // At a curved tip, a single antialiased pixel may meet its neighbour
        // diagonally. It must not be mistaken for a third piece of the mark.
        let substantialComponents = componentSizes.filter { $0 > scale * scale }
        #expect(substantialComponents.count == 2)
        #expect(substantialComponents.allSatisfy { $0 > filled.count / 4 })
        #expect(componentSizes.filter { $0 <= scale * scale }.reduce(0, +) <= scale * scale)
    }

    private func rasterized(_ image: NSImage, scale: Int) throws -> NSBitmapImageRep {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 18 * scale, pixelsHigh: 18 * scale,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.cgContext.clear(CGRect(x: 0, y: 0, width: 18, height: 18))
        image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        return bitmap
    }
}
