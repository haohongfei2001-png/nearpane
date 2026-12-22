import Foundation
import NearpaneCore
import Testing
@testable import NearpaneTray

struct LocalScreenshotDraftTests {
    @Test func draggedRailKeepsItsKeysOutsideTheDraft() {
        let area = CGRect(x: -1280, y: -170, width: 1280, height: 720)
        for edge in SurfaceEdge.allCases {
            for x in [area.minX, area.midX, area.maxX - 68] {
                for y in [area.minY, area.midY, area.maxY - 248] {
                    let rail = CGRect(x: x, y: y, width: 68, height: 248)
                    let draft = DraftPlacement.frame(in: area, beside: rail, edge: edge)
                    #expect(area.contains(draft))
                    #expect(draft.size == CGSize(width: 350, height: 248))
                    #expect(draft.intersection(rail.insetBy(dx: -10, dy: -10)).isEmpty)
                }
            }
        }
    }

    @Test func draftKeepsTheDockSideWhenItFitsAndStaysInsideSmallScreens() {
        let area = CGRect(x: 30, y: 20, width: 1440, height: 900)
        let panel = CGRect(x: 620, y: 400, width: 240, height: 160)
        for edge in SurfaceEdge.allCases {
            let rect = DraftPlacement.frame(in: area, beside: panel, edge: edge)
            switch edge {
            case .top: #expect(rect.maxY == panel.minY - 10)
            case .bottom: #expect(rect.minY == panel.maxY + 10)
            case .left: #expect(rect.minX == panel.maxX + 10)
            case .right: #expect(rect.maxX == panel.minX - 10)
            }
            let small = CGRect(x: -430, y: -62, width: 312, height: 214)
            #expect(DraftPlacement.frame(in: small, beside: small, edge: edge) == small)
        }
    }

    @Test func duplicatesDoNotConsumeUndoAndRemovalRestoresOrder() {
        var history = ScreenshotSelectionHistory()
        let a = UUID(), b = UUID(), c = UUID()
        for id in [a, b, c] { history.insert(id) }
        history.remove(b)
        let duplicate = history.insert(a)
        #expect(!duplicate)
        history.undo()
        #expect(history.ids == [a, b, c])
        history.undo()
        #expect(history.ids == [a, b])
    }

    @Test func purgedScreenshotsCannotReappearViaUndo() {
        var history = ScreenshotSelectionHistory()
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        for id in [a, b, c, d] { history.insert(id) }
        history.remove(b)
        history.remove(c)
        history.invalidate([a, c])
        history.undo()
        #expect(history.ids == [b, d])
        while history.canUndo {
            history.undo()
            #expect(!history.ids.contains(a) && !history.ids.contains(c))
        }
        #expect(history.ids.isEmpty)
    }
}
