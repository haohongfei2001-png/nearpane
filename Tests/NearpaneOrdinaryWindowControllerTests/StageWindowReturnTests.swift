import AppKit
import Testing
@testable import NearpaneCore
@testable import NearpaneOrdinaryWindowRuntime

struct StageWindowReturnTests {
    let id = ManagedWindowID(pid: 77, launch: 1234, number: 101, element: UUID())
    let home = OrdinaryDesktopIdentity(display: "display", record: "41", uuid: UUID())
    let layout = SurfaceRect(x: 40, y: 60, width: 500, height: 300)

    func matches(forward: [UInt64] = [41], reverse: [UInt32] = [101], actual: CGRect? = nil, expected: SurfaceRect? = nil,
                 minimized: Bool? = false, allowMinimized: Bool = false, pid: Int32 = 77,
                 number: UInt32 = 101, layer: Int = 0, requireCGFrameMatch: Bool = false, cgFrame: CGRect? = nil) -> Bool {
        let inventory: [[String: Any]] = [["Display Identifier": "display",
            "Current Space": ["id64": UInt64(42), "type": 4, "uuid": UUID().uuidString],
            "Spaces": [["id64": UInt64(41), "type": 0, "uuid": home.uuid.uuidString]]]]
        // The OS may shrink/move the presentation in an overview without moving its AX layout.
        let transformed = CGRect(x: 900, y: 20, width: 100, height: 60)
        let cg: [String: Any] = [kCGWindowNumber as String: number, kCGWindowOwnerPID as String: pid,
            kCGWindowLayer as String: layer, kCGWindowBounds as String: (cgFrame ?? transformed).dictionaryRepresentation,
            kCGWindowIsOnscreen as String: false]
        return StageWindowPhysicalReader.returnedHomeMatches(id, home: home, expected: expected ?? layout,
            frame: actual ?? CGRect(x: layout.x, y: layout.y, width: layout.width, height: layout.height),
            minimized: minimized, allowMinimized: allowMinimized, inventory: inventory,
            forward: forward, reverse: reverse, window: cg, requireCGFrameMatch: requireCGFrameMatch)
    }

    @Test func systemHandoffUsesExactAXLayoutAndBidirectionalHomeMembershipWithoutFocusOrCGTransforms() {
        #expect(matches())
        #expect(!matches(forward: [98]))
        #expect(!matches(forward: [41, 98]))
        #expect(!matches(reverse: []))
        #expect(!matches(reverse: [101, 101]))
        #expect(!matches(actual: CGRect(x: 41, y: 60, width: 500, height: 300)))
        #expect(!matches(pid: 78))
        #expect(!matches(number: 102))
        #expect(!matches(layer: 3))
    }

    @Test func onlyAnIncompleteYellowButtonTransactionMayRemainNativelyMinimized() {
        #expect(!matches(minimized: true))
        #expect(!matches(minimized: nil))
        #expect(matches(minimized: true, allowMinimized: true))
        #expect(matches(minimized: false, allowMinimized: true))
        #expect(!matches(minimized: nil, allowMinimized: true))
        #expect(!matches(forward: [98], minimized: true, allowMinimized: true))
    }

    @Test func aCompletedColdOwnerUsesTwoStableCurrentLayoutsWhileHotReturnKeepsItsOriginalLayout() throws {
        let moved = CGRect(x: 130, y: 90, width: 640, height: 420)
        let first = try #require(StageWindowPhysicalReader.coldReturnFrame(moved, matching: nil))
        #expect(first != layout)
        #expect(matches(actual: moved, expected: first))
        let second = try #require(StageWindowPhysicalReader.coldReturnFrame(moved, matching: first))
        #expect(second == first && matches(actual: moved, expected: second))
        #expect(!matches(actual: moved))
        for changed in [CGRect(x: 131, y: 90, width: 640, height: 420),
                        CGRect(x: 130, y: 90, width: 641, height: 420)] {
            #expect(StageWindowPhysicalReader.coldReturnFrame(changed, matching: first) == nil)
        }
        // Accepting the user's newer geometry grants no exception for identity,
        // hidden membership, or an originally visible window now minimized.
        #expect(!matches(forward: [41, 98], actual: moved, expected: first))
        #expect(!matches(reverse: [], actual: moved, expected: first))
        #expect(!matches(actual: moved, expected: first, pid: 78))
        #expect(!matches(actual: moved, expected: first, number: 102))
        #expect(!matches(actual: moved, expected: first, minimized: true))
        #expect(!matches(actual: moved, expected: first, minimized: nil, allowMinimized: true))
        #expect(matches(actual: moved, expected: first, minimized: true, allowMinimized: true))
    }

    @Test func aNativeFullScreenReturnMeasuresTheNewOrdinaryFrameWithoutAcceptingCGTransforms() throws {
        let actual = CGRect(x: 400, y: 386, width: 250, height: 202)
        let measured = try #require(StageWindowPhysicalReader.coldReturnFrame(actual, matching: nil))
        #expect(measured != layout)
        #expect(matches(actual: actual, expected: measured, requireCGFrameMatch: true, cgFrame: actual))
        // Hot return and normal selection retain their old-layout constraint.
        #expect(!matches(actual: actual, requireCGFrameMatch: true, cgFrame: actual))
        // Mission Control's presentation transform remains legal for the old
        // exact AX layout, but cannot supply a new native-return layout.
        #expect(matches())
        #expect(!matches(actual: actual, expected: measured, requireCGFrameMatch: true))
        #expect(!matches(actual: actual, expected: measured, requireCGFrameMatch: true,
                         cgFrame: CGRect(x: 401, y: 386, width: 250, height: 202)))
        #expect(!matches(forward: [41, 98], actual: actual, expected: measured, requireCGFrameMatch: true, cgFrame: actual))
        #expect(!matches(reverse: [], actual: actual, expected: measured, requireCGFrameMatch: true, cgFrame: actual))
        #expect(!matches(actual: actual, expected: measured, pid: 78, requireCGFrameMatch: true, cgFrame: actual))
        #expect(!matches(actual: actual, expected: measured, number: 102, requireCGFrameMatch: true, cgFrame: actual))
        #expect(!matches(actual: actual, expected: measured, minimized: true, requireCGFrameMatch: true, cgFrame: actual))
    }

    @Test func anUnreadableColdReturnLayoutCannotBecomeItsOwnBaseline() {
        for invalid in [CGRect(x: 0, y: 0, width: 0, height: 200),
                        CGRect(x: 0, y: 0, width: 200, height: 0),
                        CGRect(x: CGFloat.nan, y: 0, width: 200, height: 200),
                        CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 200)] {
            #expect(StageWindowPhysicalReader.coldReturnFrame(invalid, matching: nil) == nil)
        }
    }

    @Test func aMissingManagedRowIsNotEvidenceThatAHiddenSpaceWasDestroyed() {
        // The full classic inventory, not the managed-display roster, supplies
        // positive absence. A live private ID instead needs an actual empty read.
        #expect(StageWindowPhysicalReader.hiddenSpacesReleased([99], inventory: [41], occupants: { _ in nil }))
        #expect(StageWindowPhysicalReader.hiddenSpacesReleased([99], inventory: [41, 99], occupants: { _ in [] }))
        #expect(!StageWindowPhysicalReader.hiddenSpacesReleased([99], inventory: [41, 99], occupants: { _ in nil }))
        #expect(!StageWindowPhysicalReader.hiddenSpacesReleased([99], inventory: [41, 99], occupants: { _ in [101] }))
        #expect(!StageWindowPhysicalReader.hiddenSpacesReleased([99], inventory: nil, occupants: { _ in [] }))
        #expect(!StageWindowPhysicalReader.hiddenSpacesReleased([], inventory: [], occupants: { _ in [] }))
    }
}
