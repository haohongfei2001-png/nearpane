import ApplicationServices
import Testing
@testable import NearpaneCore

struct AXWindowListTests {
    @Test func anEmptyWholeArrayIsEvidenceAndAnAXErrorIsNotAnEmptyList() {
        let empty = [] as CFArray
        let list = AXWindowList.collect(limit: 64, array: { (.success, empty) })
        #expect(list.windows?.isEmpty == true && list.actualCount == 0 && list.arrayStatus == .success)
        for status in [AXError.illegalArgument, .noValue, .cannotComplete, .apiDisabled, .invalidUIElement] {
            let failed = AXWindowList.collect(limit: 64, array: { (status, empty) })
            #expect(failed.windows == nil && failed.arrayStatus == status && failed.actualCount == nil)
        }
    }

    @Test func eachCompleteCurrentListSuppliesItsOwnCountAndOriginalElements() throws {
        let a = AXUIElementCreateApplication(1001), b = AXUIElementCreateApplication(1002), c = AXUIElementCreateApplication(1003)
        for elements in [[a,b,c], [a,b], [b,a,c], [], [c]] {
            var reads = 0
            let reply = AXWindowList.collect(limit: 64, array: { reads += 1; return (.success, elements as CFArray) })
            #expect(reads == 1 && reply.actualCount == elements.count && reply.arrayStatus == .success)
            #expect(try #require(reply.windows).elementsEqual(elements, by: { CFEqual($0, $1) }))
        }
    }

    @Test func malformedOrOversizedCompleteListsCannotReachTheIdentityScan() {
        let a = AXUIElementCreateApplication(1001)
        for count in [64,65] {
            let elements = Array(repeating: a, count: count)
            let reply = AXWindowList.collect(limit: 64, array: { (.success, elements as CFArray) })
            #expect(reply.actualCount == count && (reply.windows != nil) == (count == 64))
        }
        let malformedElements: [Any] = [a, "not an AX object"]
        let malformed = AXWindowList.collect(limit: 64, array: { (.success, malformedElements as CFArray) })
        #expect(malformed.windows == nil && malformed.actualCount == 2)
        let malformedContainers: [CFTypeRef?] = [nil, kCFBooleanFalse]
        for raw in malformedContainers {
            let reply = AXWindowList.collect(limit: 64, array: { (.success, raw) })
            #expect(reply.windows == nil && reply.actualCount == nil)
        }
    }

    @Test func aMissingReadPermitOrInvalidLimitNeverQueriesTheApplication() {
        for limit in [0,-1] {
            let reply = AXWindowList.collect(limit: limit, array: { Issue.record("unbounded read"); return (.success,nil) })
            #expect(reply.windows == nil && reply.arrayStatus == nil)
        }
        var permits = 0
        let reply = AXWindowList.read(AXUIElementCreateApplication(1001), limit: 64,
                                      canRead: { permits += 1; return false })
        #expect(permits == 1 && reply.windows == nil && reply.arrayStatus == .cannotComplete && reply.actualCount == nil)
    }
}
