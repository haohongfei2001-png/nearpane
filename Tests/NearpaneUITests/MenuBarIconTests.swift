import AppKit
import Testing
@testable import NearpaneUI

@MainActor struct MenuBarIconTests {
    @Test func ownBrandMarkIsAnEighteenPointTransparentTemplate() throws {
        let image = NearpaneMenuBarIcon.image()
        #expect(image.isTemplate && image.size == NSSize(width: 18, height: 18))
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cg)
        var filled = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { filled += 1 }
            }
        }
        #expect(filled > 35 && filled < bitmap.pixelsWide * bitmap.pixelsHigh / 2)
        #expect((bitmap.colorAt(x: 0, y: 0)?.alphaComponent ?? 1) == 0)
    }
}
