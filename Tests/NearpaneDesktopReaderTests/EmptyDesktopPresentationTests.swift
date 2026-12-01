import Foundation
import CoreGraphics
import NearpaneCore
import Testing
import WindowGeometryCore
@testable import NearpaneDesktopReader

struct EmptyDesktopPresentationTests {
    private let displays = [
        DisplayObservation(id: "left", frame: .init(x: -1000, y: 100, width: 1000, height: 800),
            rotationDegrees: 0, backingScale: 2, usable: .init(y: 24, width: 1000, height: 740)),
        DisplayObservation(id: "right", frame: .init(y: 100, width: 1200, height: 900),
            rotationDegrees: 90, backingScale: 1, usable: .init(y: 24, width: 1200, height: 840))
    ]

    private func row(number: UInt32 = 7, pid: Int32 = 40, layer: Int = 0,
                     frame: Rect = Rect(-400, 200, 200, 180)) -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: number),
         kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowAlpha as String: NSNumber(value: 1.0),
         kCGWindowBounds as String: ["X": frame.x, "Y": frame.y, "Width": frame.width, "Height": frame.height] as NSDictionary]
    }

    private func empty(_ rows: [[String: Any]], tools: Set<UInt32> = []) throws -> [String] {
        let inventory = try #require(EmptyDesktopPresentationInventory(rows: rows))
        return inventory.emptyDisplays(comparedTo: inventory, displays: displays, parentPID: 55, toolWindows: tools)
    }

    @Test func originalLayerZeroCandidatesIncludeUnknownOwnersAXAndHostWindowsOnEveryIntersectedDisplay() throws {
        #expect(try empty([]) == ["left", "right"])
        // No bundle, AX metadata or title is present in these raw public rows.
        #expect(try empty([row()]) == ["right"])
        #expect(try empty([row(pid: 55)], tools: [7]) == ["right"])
        #expect(try empty([row(frame: Rect(-80, 200, 160, 180))]).isEmpty)
        var invisible = row()
        invisible[kCGWindowAlpha as String] = NSNumber(value: 0.0)
        #expect(try empty([invisible]) == ["left", "right"])
    }

    @Test func highLevelFullscreenSizedSurfaceVetoesUnlessItIsAnExactLiveHostTool() throws {
        let cover = Rect(-1000, 100, 1000, 800)
        #expect(try empty([row(layer: 3, frame: cover)]) == ["right"])
        #expect(try empty([row(pid: 40, layer: 3, frame: cover)], tools: [7]) == ["right"])
        #expect(try empty([row(pid: 55, layer: 3, frame: cover)], tools: [8]) == ["right"])
        #expect(try empty([row(pid: 55, layer: 3, frame: cover)], tools: [7]) == ["left", "right"])
        #expect(try empty([row(layer: 24, frame: cover)]) == ["right"])
        // A complete menu-strip rectangle alone is not a fullscreen owner.
        #expect(try empty([row(layer: 24, frame: Rect(-1000, 100, 1000, 24))]) == ["left", "right"])
    }

    @Test func missingMalformedDuplicateOrChangedPublicRowsCannotProduceAnEmptyReceipt() throws {
        for key in [kCGWindowNumber, kCGWindowOwnerPID, kCGWindowLayer, kCGWindowAlpha, kCGWindowBounds] {
            var incomplete = row(layer: 3)
            incomplete.removeValue(forKey: key as String)
            #expect(EmptyDesktopPresentationInventory(rows: [incomplete]) == nil)
        }
        for value: Any in [NSNumber(value: -1.0), NSNumber(value: Double.nan), NSNumber(value: true)] {
            var invalid = row()
            invalid[kCGWindowAlpha as String] = value
            #expect(EmptyDesktopPresentationInventory(rows: [invalid]) == nil)
        }
        var notOnScreen = row()
        notOnScreen[kCGWindowIsOnscreen as String] = NSNumber(value: false)
        #expect(EmptyDesktopPresentationInventory(rows: [notOnScreen]) == nil)
        #expect(EmptyDesktopPresentationInventory(rows: [row(), row()]) == nil)
        let before = try #require(EmptyDesktopPresentationInventory(rows: []))
        let changed = try #require(EmptyDesktopPresentationInventory(rows: [row()]))
        #expect(before.emptyDisplays(comparedTo: changed, displays: displays, parentPID: 55, toolWindows: []).isEmpty)
        #expect(before.emptyDisplays(comparedTo: nil, displays: displays, parentPID: 55, toolWindows: []).isEmpty)
    }
}
