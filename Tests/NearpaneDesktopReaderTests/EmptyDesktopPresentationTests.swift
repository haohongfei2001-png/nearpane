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
         kCGWindowSharingState as String: NSNumber(value: 1),
         kCGWindowBounds as String: ["X": frame.x, "Y": frame.y, "Width": frame.width, "Height": frame.height] as NSDictionary]
    }

    private func empty(_ rows: [[String: Any]], tools: Set<UInt32> = [],
                       screenshot: ScreenshotPresentationOwner? = nil,
                       dock: DockPresentationOwner? = nil) throws -> [String] {
        let inventory = try #require(EmptyDesktopPresentationInventory(rows: rows))
        return inventory.emptyDisplays(comparedTo: inventory, displays: displays, parentPID: 55,
                                       toolWindows: tools, screenshotOwner: screenshot, dockOwner: dock)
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

    private func screenshot(pid: Int32 = 40, birth: UInt64 = 900,
                            executable: String = ScreenshotPresentationOwner.executable,
                            signed: Bool = true, axOwner: Int32? = 40, frontmost: Bool? = false,
                            windows: Int? = 0, children: Int? = 0) -> ScreenshotPresentationOwner? {
        .init(image: .init(pid: pid, birth: birth, executable: executable), liveAppleSignature: signed,
              axOwner: axOwner, frontmost: frontmost, windows: windows, children: children)
    }

    @Test func screenshotExemptionRequiresTheSameVerifiedNoninteractiveProcessAcrossBothReads() throws {
        let valid = try #require(screenshot())
        #expect(ScreenshotPresentationOwner.matching(valid, valid) == valid)
        for invalid in [screenshot(pid: 0), screenshot(birth: 0), screenshot(executable: "/tmp/screencaptureui"),
                        screenshot(signed: false), screenshot(axOwner: nil), screenshot(axOwner: 41),
                        screenshot(frontmost: nil), screenshot(frontmost: true), screenshot(windows: nil),
                        screenshot(windows: 1), screenshot(children: nil), screenshot(children: 1)] {
            #expect(invalid == nil)
        }
        let recycled = try #require(screenshot(birth: 901))
        let replacement = try #require(screenshot(pid: 41, axOwner: 41))
        let mismatched: [ScreenshotPresentationOwner?] = [nil, recycled, replacement]
        for changed in mismatched {
            #expect(ScreenshotPresentationOwner.matching(valid, changed) == nil)
            #expect(ScreenshotPresentationOwner.matching(changed, valid) == nil)
        }
    }

    @Test func exactScreenshotSystemPlaneDoesNotEraseUnknownWindowsOrOtherScreenshotShapes() throws {
        let owner = try #require(screenshot())
        let cover = displays[0].frame.geometry
        let systemPlane = row(layer: 24, frame: cover)
        #expect(try empty([systemPlane]) == ["right"])
        #expect(try empty([systemPlane], screenshot: owner) == ["left", "right"])
        #expect(try empty([row(layer: 24, frame: displays[1].frame.geometry)], screenshot: owner) == ["left", "right"])
        for other in [row(pid: 41, layer: 24, frame: cover), row(layer: 0, frame: cover),
                      row(layer: 25, frame: cover), row(layer: -1, frame: cover),
                      row(layer: 24, frame: Rect(-1000, 124, 1000, 740)),
                      row(layer: 24, frame: Rect(-1000, 100, 2200, 900))] {
            let remaining = try empty([other], screenshot: owner)
            #expect(!remaining.contains("left"))
        }
        var fading = systemPlane
        fading[kCGWindowAlpha as String] = NSNumber(value: 0.5)
        let remaining = try empty([fading], screenshot: owner)
        #expect(!remaining.contains("left"))
        var protected = systemPlane
        protected[kCGWindowSharingState as String] = NSNumber(value: 0)
        var unconfirmedSharing = systemPlane
        unconfirmedSharing.removeValue(forKey: kCGWindowSharingState as String)
        for differentSharing in [protected, unconfirmedSharing] {
            let remaining = try empty([differentSharing], screenshot: owner)
            #expect(!remaining.contains("left"))
        }
        let unknown = row(number: 8, pid: 41)
        #expect(try empty([systemPlane, unknown], screenshot: owner) == ["right"])

        let before = try #require(EmptyDesktopPresentationInventory(rows: [systemPlane]))
        let changed = try #require(EmptyDesktopPresentationInventory(rows: [row(number: 8, layer: 24, frame: cover)]))
        #expect(before.emptyDisplays(comparedTo: changed, displays: displays, parentPID: 55,
            toolWindows: [], screenshotOwner: owner).isEmpty)
        let sharingChanged = try #require(EmptyDesktopPresentationInventory(rows: [protected]))
        #expect(before.emptyDisplays(comparedTo: sharingChanged, displays: displays, parentPID: 55,
            toolWindows: [], screenshotOwner: owner).isEmpty)
        let overlapping = DisplayObservation(id: "overlapping-physical-display", frame: displays[0].frame,
            rotationDegrees: 0, backingScale: 2, usable: displays[0].usable)
        #expect(!before.emptyDisplays(comparedTo: before, displays: displays + [overlapping], parentPID: 55,
            toolWindows: [], screenshotOwner: owner).contains("left"))
    }

    private func dock(pid: Int32 = 40, birth: UInt64 = 900,
                      executable: String = DockPresentationOwner.executable,
                      signed: Bool = true, axOwner: Int32? = 40, rootRole: String? = "AXApplication",
                      children: [DockPresentationOwner.Child]? = [.init(pid: 40, role: "AXList", identifier: .absent)],
                      windows: DockPresentationOwner.WindowsRead = .unsupported) -> DockPresentationOwner? {
        .init(image: .init(pid: pid, birth: birth, executable: executable), liveAppleSignature: signed,
              axOwner: axOwner, rootRole: rootRole, children: children, windows: windows)
    }

    @Test func dockCanvasRequiresOneVerifiedOrdinaryListAndTheSameLiveProcess() throws {
        let valid = try #require(dock())
        #expect(DockPresentationOwner.matching(valid, valid) == valid)
        let invalid = [dock(pid: 0), dock(birth: 0), dock(executable: "/tmp/Dock"), dock(signed: false),
            dock(axOwner: nil), dock(axOwner: 41), dock(rootRole: nil), dock(rootRole: "AXWindow"),
            dock(children: nil), dock(children: []), dock(windows: .unavailable), dock(windows: .count(0)),
            dock(windows: .count(1)), dock(children: [.init(pid: nil, role: "AXList", identifier: .absent)]),
            dock(children: [.init(pid: 41, role: "AXList", identifier: .absent)]),
            dock(children: [.init(pid: 40, role: nil, identifier: .absent)]),
            dock(children: [.init(pid: 40, role: "AXList", identifier: .unavailable)])]
        for owner in invalid { #expect(owner == nil) }
        for identifier in ["mc", "appexpose", "unknown"] {
            // Both an overview replacing the list and one next to the list must
            // fail. An unknown identifier is not ordinary-Dock evidence either.
            let group = DockPresentationOwner.Child(pid: 40, role: "AXGroup", identifier: .value(identifier))
            #expect(dock(children: [group]) == nil)
            #expect(dock(children: [.init(pid: 40, role: "AXList", identifier: .absent), group]) == nil)
            #expect(dock(children: [.init(pid: 40, role: "AXList", identifier: .value(identifier))]) == nil)
        }
        let recycled = try #require(dock(birth: 901))
        let replacement = try #require(dock(pid: 41, axOwner: 41,
            children: [.init(pid: 41, role: "AXList", identifier: .absent)]))
        let changed: [DockPresentationOwner?] = [nil, recycled, replacement]
        for other in changed {
            #expect(DockPresentationOwner.matching(valid, other) == nil)
            #expect(DockPresentationOwner.matching(other, valid) == nil)
        }
    }

    @Test func exactOrdinaryDockCanvasDoesNotHideRealWindowsOrDifferentSystemSurfaces() throws {
        let owner = try #require(dock()), cover = displays[0].frame.geometry
        let dockLayer = Int(CGWindowLevelForKey(.dockWindow))
        let systemPlane = row(layer: dockLayer, frame: cover)
        #expect(try empty([systemPlane]) == ["right"])
        #expect(try empty([systemPlane], dock: owner) == ["left", "right"])
        #expect(try empty([row(layer: dockLayer, frame: displays[1].frame.geometry)], dock: owner) == ["left", "right"])
        let unknown = row(number: 8, pid: 41)
        #expect(try empty([systemPlane, unknown], dock: owner) == ["right"])
        for other in [row(pid: 41, layer: dockLayer, frame: cover), row(layer: 0, frame: cover),
                      row(layer: 24, frame: cover), row(layer: -1, frame: cover),
                      row(layer: dockLayer, frame: Rect(-1000, 124, 1000, 740)),
                      row(layer: dockLayer, frame: Rect(-1000, 100, 2200, 900))] {
            let remaining = try empty([other], dock: owner)
            #expect(!remaining.contains("left"))
        }
        var fading = systemPlane, protected = systemPlane, unconfirmedSharing = systemPlane
        fading[kCGWindowAlpha as String] = NSNumber(value: 0.5)
        protected[kCGWindowSharingState as String] = NSNumber(value: 0)
        unconfirmedSharing.removeValue(forKey: kCGWindowSharingState as String)
        for other in [fading, protected, unconfirmedSharing] {
            let remaining = try empty([other], dock: owner)
            #expect(!remaining.contains("left"))
        }

        let before = try #require(EmptyDesktopPresentationInventory(rows: [systemPlane]))
        for changed in [row(number: 8, layer: dockLayer, frame: cover), protected] {
            let after = try #require(EmptyDesktopPresentationInventory(rows: [changed]))
            #expect(before.emptyDisplays(comparedTo: after, displays: displays, parentPID: 55,
                toolWindows: [], dockOwner: owner).isEmpty)
        }
        let overlapping = DisplayObservation(id: "overlapping-physical-display", frame: displays[0].frame,
            rotationDegrees: 0, backingScale: 2, usable: displays[0].usable)
        #expect(!before.emptyDisplays(comparedTo: before, displays: displays + [overlapping], parentPID: 55,
            toolWindows: [], dockOwner: owner).contains("left"))
    }
}
