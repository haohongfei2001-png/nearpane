import Foundation
import CoreGraphics
import Testing
import NearpaneCore
@testable import NearpaneHost

struct MainWindowGeometryTests {
    @Test func temporarySidebarFitsRestoreThePreferredFrameUnlessAnotherActorTakesOver() throws {
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let initial = CGRect(x: 200, y: 60, width: 920, height: 680)
        func fit(_ current: CGRect, width: CGFloat, previous: MainWindowPlacement?, display: UInt32 = 1) throws -> MainWindowPlacement {
            let area = MainWindowGeometry.workArea(in: visible,
                sidebarFrame: CGRect(x: width, y: 400, width: visible.width - width, height: 240), edge: .right)
            var step = try #require(MainWindowPlacement(current: current, displayID: display, in: area, previous: previous))
            step.apply { $0 }
            return step
        }
        let minimized = try fit(initial, width: 1206, previous: nil)
        let expanded = try fit(minimized.applied, width: 778, previous: minimized)
        #expect(expanded.applied == CGRect(x: 0, y: 60, width: 770, height: 680))
        let partial = try fit(expanded.applied, width: 960, previous: expanded)
        #expect(partial.applied == CGRect(x: 32, y: 60, width: 920, height: 680))
        let closed = try fit(partial.applied, width: 1206, previous: partial)
        #expect(closed.applied == initial)
        for manual in [CGRect(x: 10, y: 80, width: 740, height: 620), expanded.applied.offsetBy(dx: 0, dy: 15)] {
            let kept = try fit(manual, width: 1206, previous: expanded)
            #expect(kept.applied == manual)
        }
        let transferred = try fit(expanded.applied, width: 1206, previous: expanded, display: 2)
        #expect(transferred.applied == expanded.applied)
    }

    @Test func roundedAppKitResultDoesNotCauseAResizeLoopOrForgetTheOriginal() throws {
        let initial = CGRect(x: 40, y: 40, width: 920, height: 680)
        let area = CGRect(x: 0, y: 0, width: 778.25, height: 800)
        var step = try #require(MainWindowPlacement(current: initial, displayID: 1, in: area, previous: nil))
        step.apply { CGRect(x: $0.minX, y: $0.minY, width: $0.width.rounded(), height: $0.height) }
        var next = try #require(MainWindowPlacement(current: step.applied, displayID: 1, in: area, previous: step))
        next.apply { frame in Issue.record("Repeated the same fractional frame request"); return frame }
        var restored = try #require(MainWindowPlacement(current: next.applied, displayID: 1,
            in: CGRect(x: 0, y: 0, width: 1206, height: 800), previous: next))
        restored.apply { $0 }
        #expect(restored.applied == initial)
    }

    @Test func growingSidebarShiftedByTheSystemRailKeepsTheOpenMainWindowClear() throws {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let main = CGRect(x: 172, y: 22, width: 1052, height: 878)
        let compact = CGRect(x: 1224, y: 851, width: 240, height: 68)
        let shifted = CGRect(x: 1104, y: 791, width: 240, height: 128)
        #expect(MainWindowGeometry.fitting(main,
            in: MainWindowGeometry.workArea(in: screen, sidebarFrame: compact, edge: .right)) == CGRect(x: 164, y: 22, width: 1052, height: 878))
        try #require(main.intersects(shifted))
        let available = MainWindowGeometry.workArea(in: screen, sidebarFrame: shifted, edge: .right)
        let fitted = try #require(MainWindowGeometry.fitting(main, in: available))
        #expect(fitted == CGRect(x: 44, y: 22, width: 1052, height: 878))
        #expect(!fitted.intersects(shifted) && fitted.size == main.size)
        #expect(abs((shifted.minX - fitted.maxX) - DesktopWorkArea.avoidanceClearance) < 0.01)
        #expect(MainWindowGeometry.fitting(fitted, in: available) == fitted)
        #expect(MainWindowGeometry.fitting(fitted,
            in: MainWindowGeometry.workArea(in: screen, sidebarFrame: compact, edge: .right)) == fitted)
    }

    @Test func zoomAvoidsTheActualSidebarOnEveryEdgeAndPreservesOtherDisplays() throws {
        let screen = CGRect(x: -1920, y: 30, width: 1920, height: 1050)
        let cases: [(SurfaceEdge, CGRect)] = [
            (.left, CGRect(x: -1914, y: 390, width: 240, height: 684)),
            (.right, CGRect(x: -246, y: 390, width: 240, height: 684)),
            (.top, CGRect(x: -1500, y: 834, width: 900, height: 240)),
            (.bottom, CGRect(x: -1500, y: 36, width: 900, height: 240))
        ]
        for (edge, sidebar) in cases {
            let available = MainWindowGeometry.workArea(in: screen, sidebarFrame: sidebar, edge: edge)
            let zoom = try #require(MainWindowGeometry.fitting(screen, in: available))
            #expect(screen.contains(zoom))
            #expect(!zoom.intersects(sidebar))
            #expect(MainWindowGeometry.fitting(zoom, in: available) == zoom)
        }
        #expect(MainWindowGeometry.workArea(in: screen, sidebarFrame: nil, edge: .left) == screen)
        #expect(MainWindowGeometry.workArea(in: screen,
            sidebarFrame: CGRect(x: 6, y: 34, width: 240, height: 684), edge: .left) == screen)
    }

    @Test func validRestoredPlacementIsNotRecenteredOrResized() throws {
        let visible = CGRect(x: -1200, y: 40, width: 1200, height: 1000)
        let restored = CGRect(x: -1110, y: 230, width: 920, height: 692)
        let result = try #require(MainWindowGeometry.fitting(restored, in: visible))
        #expect(result == restored)
    }

    @Test func actualPortraitOverflowFitsWithoutChangingUsableSize() throws {
        let visible = CGRect(x: -800, y: 0, width: 800, height: 1100)
        let observed = CGRect(x: -891, y: 240, width: 800, height: 692)
        let result = try #require(MainWindowGeometry.fitting(observed, in: visible))
        #expect(result == CGRect(x: -800, y: 240, width: 800, height: 692))
        #expect(visible.contains(result))
    }

    @Test func completeFrameIncludesTitleBarAndRespectsDockAndMenuBar() throws {
        let visible = CGRect(x: 0, y: 48, width: 800, height: 652)
        let fullNativeFrame = CGRect(x: -60, y: 20, width: 920, height: 692)
        let result = try #require(MainWindowGeometry.fitting(fullNativeFrame, in: visible))
        #expect(result == visible)
        #expect(visible.contains(result))
    }

    @Test func removedDisplayPlacementMovesIntoRemainingWorkArea() throws {
        let remaining = CGRect(x: 0, y: 36, width: 1440, height: 839)
        let oldDisplay = CGRect(x: -1000, y: 1000, width: 800, height: 600)
        let result = try #require(MainWindowGeometry.fitting(oldDisplay, in: remaining))
        #expect(result == CGRect(x: 0, y: 275, width: 800, height: 600))
        #expect(remaining.contains(result))
        #expect(MainWindowGeometry.fitting(result, in: remaining) == result)
    }

    @Test func smallerWorkAreaCapsOuterSizeAndKeepsTitleBarAccessible() throws {
        let visible = CGRect(x: 80, y: -300, width: 640, height: 480)
        let result = try #require(MainWindowGeometry.fitting(CGRect(x: 60, y: -400, width: 740, height: 552), in: visible))
        #expect(result == visible)
    }

    @Test func nativeResizeProposalAndFinalFitShareTheActualWorkbenchBudget() throws {
        let screen = CGRect(x: 0, y: 0, width: 1024, height: 744)
        let sidebar = CGRect(x: 778, y: 200, width: 240, height: 536)
        let current = CGRect(x: 0, y: 80, width: 740, height: 552)
        let available = MainWindowGeometry.workArea(in: screen, sidebarFrame: sidebar, edge: .right)
        let proposed = CGSize(width: 910, height: 635)
        let capped = MainWindowGeometry.liveResizeSize(proposed, current: current, in: available)
        #expect(capped == CGSize(width: 770, height: 635))
        #expect(MainWindowGeometry.fitting(CGRect(origin: current.origin, size: capped), in: available)?.size == capped)
        #expect(MainWindowGeometry.liveResizeSize(CGSize(width: 740, height: 560), current: current, in: available)
            == CGSize(width: 740, height: 560))
        #expect(MainWindowGeometry.liveResizeSize(proposed, current: current, in: screen) == proposed)
        #expect(MainWindowGeometry.liveResizeSize(proposed, current: current, in: .zero) == proposed)
        let top = CGRect(x: 10, y: 550, width: 1004, height: 188)
        let short = MainWindowGeometry.workArea(in: screen, sidebarFrame: top, edge: .top)
        #expect(MainWindowGeometry.liveResizeSize(proposed, current: current, in: short)
            == CGSize(width: 910, height: 542))
    }

    @Test(arguments: [CGFloat(28), CGFloat(30), CGFloat(32), CGFloat(48)])
    func repeatedOuterResizeUsesLiveChromeAndKeepsTheTitleEdge(_ titleHeight: CGFloat) throws {
        let area = CGRect(x: 0, y: 34, width: 778, height: 677)
        let requested = CGRect(x: 0, y: 161, width: 740, height: 550)
        let minimum = CGSize(width: 740, height: 520 + titleHeight)
        let expectedHeight = max(requested.height, minimum.height)
        let live = MainWindowGeometry.liveResizeSize(requested.size, current: area, in: area, minimumFrameSize: minimum)
        #expect(live == CGSize(width: 740, height: expectedHeight))
        var previous: MainWindowPlacement?
        for _ in 0..<2 {
            var placement = try #require(MainWindowPlacement(current: requested, displayID: 1, in: area,
                                                            previous: previous, minimumFrameSize: minimum))
            placement.apply { $0 }
            #expect(placement.applied.maxY == requested.maxY)
            #expect(placement.applied.size == live)
            #expect(area.contains(placement.applied))
            previous = placement
        }
    }

    @Test func temporarySmallerWorkAreaCanShrinkBelowTheMinimumAndStillRestore() throws {
        let room = CGRect(x: -1024, y: 30, width: 1024, height: 700)
        let short = CGRect(x: -1024, y: 245, width: 712, height: 485)
        let minimum = CGSize(width: 740, height: 552)
        let preferred = CGRect(x: -960, y: 90, width: 810, height: 620)
        var small = try #require(MainWindowPlacement(current: preferred, displayID: 5, in: short,
                                                    previous: nil, minimumFrameSize: minimum))
        small.apply { $0 }
        #expect(small.applied == short)
        var normal = try #require(MainWindowPlacement(current: small.applied, displayID: 5, in: room,
                                                     previous: small, minimumFrameSize: minimum))
        normal.apply { $0 }
        #expect(normal.applied == preferred)
    }

    @Test func invalidScreenGeometryDoesNotProduceAWindowMutation() {
        let frame = CGRect(x: 10, y: 10, width: 920, height: 692)
        #expect(MainWindowGeometry.fitting(frame, in: .zero) == nil)
        #expect(MainWindowGeometry.fitting(frame, in: .infinite) == nil)
    }
}
