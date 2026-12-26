import Foundation
import CoreGraphics
import CryptoKit
import NearpaneCore
import Testing
import WindowGeometryCore
@testable import NearpaneDesktopReader

struct OverviewWindowOrderTests {
    @Test func bothTitleSourcesKeepTheSamePrivateSessionToken() {
        let a = UUID(), b = UUID()
        #expect(Reader.titleToken("", session: a) == nil)
        for title in ["文稿 ①🧪", "chapter", "a\u{301}", String(repeating: "长", count: 512)] {
            let original = SHA256.hash(data: Data((a.uuidString + title).utf8))
                .map { String(format: "%02x", $0) }.joined()
            #expect(Reader.titleToken(title, session: a) == original)
            #expect(Reader.titleToken(title, session: b) != original)
        }
    }

    @Test func directoryIDsKeepExactIntegerSemanticsOnBothPaths() {
        let legal = [NSNumber(value: UInt32.max), NSNumber(value: Int16(2)), NSNumber(value: 1)]
        #expect(Reader.windowNumberOrder(legal) == [UInt32.max, 2, 1])
        #expect(Reader.windowNumberSet(legal) == Set([UInt32.max, 2, 1]))
        for invalid in [NSNumber(value: true), NSNumber(value: 2.0), NSNumber(value: -7),
                        NSNumber(value: 0), NSNumber(value: UInt64.max), NSNumber(value: UInt64(UInt32.max) + 1)] {
            #expect(Reader.windowNumberSet([invalid]) == nil)
            #expect(Reader.windowNumberOrder([invalid]) == nil)
        }
        #expect(Reader.windowNumberSet(legal + legal) == nil)
        #expect(Reader.windowNumberOrder(legal + legal) == nil)
    }

    private func row(_ number: UInt32, pid: Int32) -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: number), kCGWindowOwnerPID as String: NSNumber(value: pid)]
    }

    @Test @MainActor func missingNumbersShareOneReadWithoutAssumingBatchOrder() {
        var calls = 0
        let rows = Reader.missingWindowRows([86, 156], batch: { requested in
            calls += 1
            #expect(requested == [86, 156])
            return [row(156, pid: 42), row(86, pid: 41)]
        }, single: { _ in Issue.record("complete batch must not query each window again"); return nil })
        #expect(calls == 1)
        #expect(rows.compactMap { $0[kCGWindowNumber as String] as? UInt32 } == [86, 156])
    }

    @Test @MainActor func aDisappearingBatchMemberKeepsTheOtherExactOwnerAndRetriesOnlyTheMissingNumber() {
        var retried = [UInt32]()
        let rows = Reader.missingWindowRows([86, 156], batch: { _ in [row(86, pid: 41)] }, single: {
            retried.append($0)
            return [] // Closed between the independent number and description reads.
        })
        #expect(retried == [156])
        #expect(rows.count == 1 && rows[0][kCGWindowOwnerPID as String] as? Int32 == 41)
    }

    @Test(arguments: ["unavailable", "duplicate", "unrequested", "missingNumber"])
    @MainActor func invalidBatchesRetainTheOriginalExactNumberLookup(_ defect: String) {
        var retried = [UInt32]()
        let rows = Reader.missingWindowRows([86, 156], batch: { _ in
            switch defect {
            case "unavailable": return nil
            case "duplicate": return [row(86, pid: 41), row(86, pid: 42)]
            case "unrequested": return [row(86, pid: 41), row(157, pid: 42)]
            default: return [row(86, pid: 41), [:]]
            }
        }, single: {
            retried.append($0)
            return [row($0, pid: 43)]
        })
        #expect(retried == [86, 156])
        #expect(rows.count == 2 && rows.allSatisfy { $0[kCGWindowOwnerPID as String] as? Int32 == 43 })
    }

    @Test @MainActor func parkedOriginalUsesOneExactBatchWithoutGivingItAnOrdering() {
        let keys = [NativeSpaceWindow(pid: 41, birth: 1, number: 86), .init(pid: 41, birth: 1, number: 156)]
        let known: Set<UInt32> = [86], ordered: Set<UInt32> = [86, 200]
        let missing = Reader.missingNumbers(ordered: ordered, known: known, originals: keys)
        #expect(missing == [156, 200])
        #expect(Reader.missingNumbers(ordered: ordered, known: known, originals: nil) == [200])
        #expect(Reader.missingNumbers(ordered: ordered, known: known, originals: keys + keys) == [200])
        let rows = Reader.missingWindowRows(missing, batch: {
            #expect($0 == [156, 200])
            return [row(200, pid: 42), row(156, pid: 41)]
        }, single: { _ in Issue.record("no second query"); return nil })
        let selected = Reader.boundWindowRows([row(86, pid: 41)] + rows, originals: keys)
        #expect(selected.complete && selected.rows.count == 2)
        #expect(!ordered.contains(156))
    }

    @Test(arguments: [true, false])
    @MainActor func absentOrReusedParkedNumberStillNeedsAFullDirectory(_ reused: Bool) {
        let keys = [NativeSpaceWindow(pid: 41, birth: 1, number: 156)]
        let missing = Reader.missingNumbers(ordered: [], known: [], originals: keys)
        let rows = Reader.missingWindowRows(missing, batch: { _ in reused ? [row(156, pid: 42)] : [] },
            single: { _ in nil })
        #expect(!Reader.boundWindowRows(rows, originals: keys).complete)
    }

    @Test @MainActor func anUnrelatedTemporarySurfaceCannotInvalidateTheSameBoundOwnerCensus() {
        let originals = [NativeSpaceWindow(pid: 41, birth: 1, number: 86), .init(pid: 41, birth: 1, number: 156)]
        let stable = [row(86, pid: 41), row(156, pid: 41)]
        // The actual failing catalogue had an unrelated PID 702 / 66x20 surface
        // disappear. It grants no authority or membership to the original owner.
        let opening = Reader.boundWindowRows([row(146606, pid: 702)] + stable, originals: originals)
        let closing = Reader.boundWindowRows(stable, originals: originals)
        #expect(opening.complete && closing.complete && opening.rows.count == 2 && closing.rows.count == 2)
        let ranks = Reader.overviewRanks(windows: [window(86, frame: Rect(10, 10, 100, 100), onscreen: true)],
                                         onscreen: [146606, 86])
        #expect(ranks[86] == 1) // Still uses the new full compositor order.
    }

    @Test(arguments: ["missingOriginal", "reusedNumber", "duplicate", "unknownOwner", "truncatedPID", "truncatedID"])
    @MainActor func aChangedOwnerOrUnidentifiableSurfaceRequiresTheFullDirectory(_ change: String) {
        let originals = [NativeSpaceWindow(pid: 41, birth: 1, number: 86), .init(pid: 41, birth: 1, number: 156)]
        var rows = [row(86, pid: 41), row(156, pid: 41)]
        switch change {
        case "missingOriginal": rows.removeLast()
        case "reusedNumber": rows[0] = row(86, pid: 42)
        case "duplicate": rows.append(rows[0])
        case "truncatedPID": rows[0][kCGWindowOwnerPID as String] = NSNumber(value: UInt64(UInt32.max) + 42)
        case "truncatedID": rows[0][kCGWindowNumber as String] = NSNumber(value: UInt64(UInt32.max) + 87)
        default: rows.append([kCGWindowNumber as String: NSNumber(value: 99)])
        }
        #expect(!Reader.boundWindowRows(rows, originals: originals).complete)
    }

    @Test @MainActor func sameOwnerRawSurfacesArePreservedUntilTheExistingWorkWindowClassification() {
        let originals = [NativeSpaceWindow(pid: 41, birth: 1, number: 86), .init(pid: 41, birth: 1, number: 156)]
        let selected = Reader.boundWindowRows([row(86, pid: 41), row(156, pid: 41), row(157, pid: 41)], originals: originals)
        #expect(selected.complete)
        #expect(selected.rows.count == 3)
        let retainedExtra = (selected.rows.last?[kCGWindowNumber as String] as? NSNumber)?.uint32Value
        #expect(retainedExtra == 157)
        // Raw coverage grants no private-read completeness: the new surface must
        // still pass the same two-boundary classification as the full reader.
    }

    private func window(_ number: UInt32, frame: Rect, onscreen: Bool?) -> CGWindowMetadata {
        .init(process: .init(pid: 41, launchEpochMicroseconds: 1), windowID: number,
              title: nil, frame: frame, isOnscreen: onscreen, frontToBackIndex: 0)
    }

    @Test func overlappingWindowsUseOnscreenDepthEvenWhenInventoryIsReversed() {
        let note = window(86, frame: Rect(222, 186, 973, 715), onscreen: true)
        let code = window(156, frame: Rect(643, 57, 1005, 734), onscreen: true)
        // The all-window inventory lists code first; the real note overlaps it.
        let inventory = [code, note]
        let order = Reader.windowNumberOrder([86, 156])!
        let ranks = Reader.overviewRanks(windows: inventory, onscreen: order)
        #expect(ranks[156] == 1 && ranks[86] == 0)
        #expect(note.frame.intersection(code.frame) != nil)
    }

    @Test func visibleDepthNeverFallsBackToInventoryWhenOrderIsMissingOrInvalid() {
        let visible = window(86, frame: Rect(10, 10, 100, 100), onscreen: true)
        #expect(Reader.overviewRanks(windows: [visible], onscreen: nil)[86] == nil)
        #expect(Reader.overviewRanks(windows: [visible], onscreen: [156])[86] == nil)
        #expect(Reader.overviewRanks(windows: [visible], onscreen: [86, 86])[86] == nil)
        for raw: [NSNumber]? in [nil, [86, 86], [0], [-1], [NSNumber(value: true)],
                                 [NSNumber(value: 1.25)], [NSNumber(value: UInt64(UInt32.max) + 1)]] {
            #expect(Reader.windowNumberOrder(raw) == nil)
        }
    }

    @Test func nonvisibleInventoryKeepsRelativeOrderWithoutCollidingWithOnscreenRanks() {
        let hidden = window(80, frame: Rect(10, 10, 100, 100), onscreen: false)
        let code = window(156, frame: Rect(10, 10, 100, 100), onscreen: true)
        let unknown = window(81, frame: Rect(10, 10, 100, 100), onscreen: nil)
        let note = window(86, frame: Rect(10, 10, 100, 100), onscreen: true)
        let ranks = Reader.overviewRanks(windows: [hidden, code, unknown, note], onscreen: [999, 86, 156])
        #expect(ranks[86] == 1 && ranks[156] == 2)
        #expect(ranks[80] == 3 && ranks[81] == 5)
        #expect(Set(ranks.values).count == 4)
        #expect(Reader.overviewRanks(windows: [hidden, unknown], onscreen: nil) == [80: 0, 81: 1])
    }

    @Test func independentOnscreenOrderWinsWhenTheInventoryVisibilityFlagIsAbsent() {
        let unknown = window(86, frame: Rect(10, 10, 100, 100), onscreen: nil)
        let ranks = Reader.overviewRanks(windows: [unknown], onscreen: [156, 86])
        #expect(ranks[86] == 1)
        #expect(unknown.isOnscreen == nil)
    }
}
