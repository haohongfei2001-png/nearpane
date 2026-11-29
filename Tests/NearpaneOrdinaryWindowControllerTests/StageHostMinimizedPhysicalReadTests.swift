import AppKit
import Testing
@testable import NearpaneCore
@testable import NearpaneOrdinaryWindowRuntime

struct StageHostMinimizedPhysicalReadTests {
    typealias Sample = StageWindowPhysicalReader.MinimizedDescriptionSample
    let id = ManagedWindowID(pid: 77, launch: 1234, number: 101, element: UUID())
    let home = OrdinaryDesktopIdentity(display: "display", record: "41", uuid: UUID())
    let frame = CGRect(x: 40, y: 60, width: 500, height: 300)

    func sample() -> Sample {
        let record: [String: Any] = ["id64": UInt64(41), "type": 0, "uuid": home.uuid.uuidString]
        return .init(pid: id.pid, number: id.number, frame: frame, minimized: true,
            descriptions: [], onscreenNumbers: [99, 102], forward: [41], reverse: [99, 101, 102],
            inventory: [["Display Identifier": "display", "Current Space": record, "Spaces": [record]]])
    }

    func confirm(_ first: Sample, _ second: Sample?, allowed: Bool = true) -> Sample? {
        StageWindowPhysicalReader.confirmMinimizedWithoutDescription(id, home: home,
            allowed: allowed, opening: first, closing: { second })
    }

    @Test func onlyAnExistingBindingCanRequestASecondIndependentMinimizedSample() {
        let first = sample()
        var reads = 0
        func read() -> Sample? { reads += 1; return sample() }
        #expect(StageWindowPhysicalReader.confirmMinimizedWithoutDescription(id, home: home,
            allowed: false, opening: first, closing: read) == nil)
        #expect(reads == 0)
        let accepted = StageWindowPhysicalReader.confirmMinimizedWithoutDescription(id, home: home,
            allowed: true, opening: first, closing: read)
        #expect(reads == 1 && accepted?.frame == frame && accepted?.minimized == true)
        #expect(confirm(first, nil) == nil)
    }

    @Test func eitherSampleMustPositivelyProveTheOriginalMinimizedWindowAndAbsence() {
        let first = sample()
        let corruptions: [(inout Sample) -> Void] = [
            { $0.pid = nil }, { $0.pid = 78 }, { $0.number = nil }, { $0.number = 102 },
            { $0.frame = nil }, { $0.frame = .init(x: 40, y: 60, width: 0, height: 300) },
            { $0.frame = .init(x: CGFloat.infinity, y: 60, width: 500, height: 300) },
            { $0.minimized = nil }, { $0.minimized = false },
            { $0.descriptions = nil }, { $0.descriptions = [[:]] },
            { $0.onscreenNumbers = nil }, { $0.onscreenNumbers = [99, 101, 102] },
            { $0.onscreenNumbers = [0] }, { $0.onscreenNumbers = [99, 99] },
            { $0.forward = nil }, { $0.forward = [98] }, { $0.forward = [41, 98] },
            { $0.reverse = nil }, { $0.reverse = [99, 102] }, { $0.reverse = [101, 101] },
            { $0.inventory = nil }, { $0.inventory = [] }
        ]
        for change in corruptions {
            var changed = first; change(&changed)
            var closingReads = 0
            #expect(StageWindowPhysicalReader.confirmMinimizedWithoutDescription(id, home: home,
                allowed: true, opening: changed, closing: { closingReads += 1; return first }) == nil)
            #expect(closingReads == 0)
            #expect(confirm(first, changed) == nil)
        }
    }

    @Test func aRealReturnedDescriptionOrAnOnscreenNumberCannotBeReclassifiedAsAbsence() {
        let first = sample()
        var reappeared = first
        reappeared.descriptions = [[kCGWindowNumber as String: id.number,
            kCGWindowOwnerPID as String: id.pid, kCGWindowLayer as String: 0,
            kCGWindowBounds as String: frame.dictionaryRepresentation, kCGWindowIsOnscreen as String: false]]
        #expect(confirm(first, reappeared) == nil)
        #expect(confirm(reappeared, reappeared) == nil)
        // A description query can omit a disappearing row. The separate complete
        // on-screen ID list must still reject the same number if it was present.
        var omittedVisibleDescription = first
        omittedVisibleDescription.onscreenNumbers = [101]
        #expect(confirm(first, omittedVisibleDescription) == nil)
    }

    @Test func homeIdentityLayoutAndInventoryCannotChangeBetweenTheTwoSamples() {
        let first = sample()
        var moved = first; moved.frame = frame.offsetBy(dx: 1, dy: 0)
        #expect(confirm(first, moved) == nil)
        for kind in ["uuid", "nonordinary", "inactive", "new-record", "inventory-change"] {
            var changed = first
            var record: [String: Any] = ["id64": UInt64(41), "type": 0, "uuid": home.uuid.uuidString]
            if kind == "uuid" { record["uuid"] = UUID().uuidString }
            if kind == "nonordinary" { record["type"] = 4 }
            if kind == "new-record" { record["id64"] = UInt64(42) }
            let current: [String: Any] = kind == "inactive" ? ["id64": UInt64(42), "type": 0] : record
            var inventory: [String: Any] = ["Display Identifier": "display", "Current Space": current, "Spaces": [record]]
            if kind == "inventory-change" { inventory["newNativeField"] = 1 }
            changed.inventory = [inventory]
            #expect(confirm(first, changed) == nil)
        }
        // Unrelated visible-window order may change; the target's independently
        // proven absence and exact home/layout are the required facts.
        var reordered = first; reordered.onscreenNumbers = [102, 99]
        #expect(confirm(first, reordered) != nil)
    }
}
