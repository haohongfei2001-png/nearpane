import AppKit
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct DotWebPanelTests {
    @Test func onlyUseBundledRendererAndRejectInvalidFrames() {
        #expect(DotChromiumPanel.executable(in: .main) == nil)
        for size in [CGSize(width: 127, height: 400), CGSize(width: 240, height: 95),
                     CGSize(width: 8200, height: 500), CGSize(width: 200, height: CGFloat.infinity)] {
            #expect(DotChromiumPanel.boardCommand(.init(origin: .zero, size: size), desktopTop: 900) == nil)
        }
    }

    @Test func boardIsBoundedOnEveryEdgeAndDoesNotSpendAnOverflowSlot() throws {
        let id = DualSurfacePolicy.dot
        for edge in [SurfaceEdge.left, .right, .top, .bottom] {
            for column in [nil, SurfaceEdge.left, .right] {
                let horizontal = edge.isHorizontal && column == nil
                let w = horizontal ? 800.0 : 240
                let h = horizontal ? 300.0 : 540
                let layout = DualSurfaceLayout(width: w, height: h, settings: .init(), content: .full,
                    enabledModuleIDs: [], favoriteButtonCount: 0, activeModuleID: id,
                    showsDotShortcut: true, edge: edge, viewport: .init(width: w, height: h, column: column))
                let board = try #require(layout.buttonBoard)
                let rect = try #require(layout.content.frame(for: id))
                #expect(layout.activeModuleID == id && layout.overflowBoard == nil)
                #expect(rect.width >= 240 && rect.height >= 300)
                #expect(rect.x >= 0 && rect.y >= 0 && rect.x + rect.width <= layout.width &&
                        rect.y + rect.height <= layout.height)
                #expect(rect.x >= board.x + board.width || rect.y >= board.y + board.height ||
                        rect.x + rect.width <= board.x || rect.y + rect.height <= board.y)
            }
        }
        #expect(DotChromiumPanel.boardCommand(.init(x: -480, y: 90, width: 240, height: 540),
                                               desktopTop: 900) == "board -480 270 240 540")
        #expect(DotChromiumPanel.boardCommand(.zero, desktopTop: 900) == nil)
    }
}
