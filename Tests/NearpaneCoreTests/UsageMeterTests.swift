import Foundation
import Testing
@testable import NearpaneCore

struct UsageMeterTests {
    @Test(arguments: [true, false])
    func retirementRespectsExclusionAndCannotResumeAQueuedBatch(excluded: Bool) throws {
        let name = "NearpaneRetirement-" + UUID().uuidString
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set(Data([255, 1]), forKey: "consentedUsageWindowV1")
        store.set(99999, forKey: "usageNextAllowedDayV1")
        store.set(excluded, forKey: "excludeThisMac")
        store.set("retained", forKey: "unrelated")
        for _ in 0..<2 {
            RetiredUsage.discardLocalBatch(in: store)
            #expect(store.object(forKey: "consentedUsageWindowV1") == nil)
            #expect(store.object(forKey: "usageNextAllowedDayV1") == nil)
            #expect(store.object(forKey: "excludeThisMac") as? Bool == excluded)
            #expect(store.string(forKey: "unrelated") == "retained")
        }
    }

    @Test func newProfilesDoNotCreateAUsageIdentifierOrRateLimit() throws {
        let name = "NearpaneUnused-" + UUID().uuidString
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        RetiredUsage.discardLocalBatch(in: store)
        #expect(store.persistentDomain(forName: name)?.isEmpty != false)
    }
}
