import Foundation
import Testing
@testable import NearpaneTray

struct LocalScreenshotDraftTests {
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
