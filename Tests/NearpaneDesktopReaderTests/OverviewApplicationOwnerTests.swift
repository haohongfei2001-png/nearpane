import AppKit
import Darwin
import Testing
@testable import NearpaneDesktopReader

@MainActor struct OverviewApplicationOwnerTests {
    private typealias ProcessRead = Reader.OwnerProcessRead
    private typealias Missing = Reader.MissingOwnerRead
    private final class App: NSObject, OverviewApplicationOwner {
        var processIdentifier: pid_t = 120
        var isTerminated = false
        var isHidden = false
        var activationPolicy = NSApplication.ActivationPolicy.regular
        var bundleIdentifier: String? = "org.example.fixture"
    }
    private let app = App()

    private func process(_ pid: Int32, _ birth: UInt64? = 123, status: UInt32 = 2) -> ProcessRead {
        .init(queriedPID: pid, returnedBytes: birth == nil ? 0 : Int32(MemoryLayout<proc_bsdinfo>.size),
              systemErrno: birth == nil ? EACCES : nil, reportedPID: birth == nil ? nil : UInt32(pid), status: status, birth: birth)
    }

    @Test func twoEmptyRostersWithAnyUnresolvedLookupCollapseStayIncomplete() {
        let complete = Reader.List()
        var incomplete = Reader.List()
        incomplete.unresolvedOwnerCollapse = true
        #expect(Reader.overviewRosterIssue(complete, complete) == nil)
        #expect(Reader.overviewRosterIssue(incomplete, complete) == "applicationOwnerCensusUnavailable")
        #expect(Reader.overviewRosterIssue(complete, incomplete) == "applicationOwnerCensusUnavailable")
        #expect(Reader.overviewRosterIssue(incomplete, incomplete) == "applicationOwnerCensusUnavailable")
    }

    @Test func openingAndClosingEachRequireFreshMatchingAppKitAndKernelReads() throws {
        let pid = app.processIdentifier
        var rosters = 0, lookups = 0, kernel = 0
        for _ in 0..<2 {
            var missing = [Missing(pid: pid, firstWindow: 12, opening: process(pid))]
            let repaired = Reader.resolveMissingOwners(&missing, deadline: 5, applications: {
                rosters += 1; return [self.app]
            }, byBundle: { _ in lookups += 1; return [self.app] }, direct: { _ in Issue.record("unexpected second PID construction"); return nil },
               process: { kernel += 1; return self.process($0) }, now: { 4 })
            #expect(repaired?[pid] != nil && missing[0].equalsWorkspaceObject == true)
            #expect(missing[0].opening.liveBirth == missing[0].closing?.liveBirth)
        }
        #expect(rosters == 2 && lookups == 2 && kernel == 4)
    }

    @Test(arguments: ["noKernel", "pidReused", "zombie", "missingBatch", "ambiguousBatch", "confirmingRosterMissing", "otherInstance", "terminated", "otherOwner", "expired"])
    func missingIdentityCannotBeRepairedByAnotherSource(_ defect: String) {
        let pid = app.processIdentifier
        var missing = [Missing(pid: pid, firstWindow: 12, opening: process(pid))]
        var kernel = 0
        if defect == "terminated" { app.isTerminated = true }
        let repaired = Reader.resolveMissingOwners(&missing, deadline: 5, applications: {
            defect == "missingBatch" ? [] : (defect == "ambiguousBatch" ? [self.app, self.app] : [self.app])
        }, byBundle: { _ in defect == "confirmingRosterMissing" ? [] : [defect == "otherInstance" ? App() : self.app] }, direct: { _ in self.app }, process: {
            kernel += 1
            if defect == "noKernel" { return self.process($0, nil) }
            if defect == "pidReused" && kernel > 1 { return self.process($0, 124) }
            if defect == "zombie" { return self.process($0, status: UInt32(SZOMB)) }
            if defect == "otherOwner" { return self.process($0+1) }
            return self.process($0)
        }, now: { defect == "expired" ? 5 : 4 })
        #expect(repaired == nil)
    }

    @Test func multiInstanceBundleIsReadOnceAndMatchedByPIDInsideThisCensus() {
        let other = App()
        other.processIdentifier = app.processIdentifier + 1
        let pair = [app, other]
        var missing = pair.map { Missing(pid: $0.processIdentifier, firstWindow: 13, opening: process($0.processIdentifier)) }
        var reads = 0
        let repaired = Reader.resolveMissingOwners(&missing, deadline: 5, applications: { pair },
            byBundle: { _ in reads += 1; return pair.reversed() }, process: { self.process($0) }, now: { 4 })
        #expect(reads == 1 && repaired?.count == 2)
        #expect(missing.map(\.confirmingObjectPID) == pair.map(\.processIdentifier))
    }

    @Test func onlyExplicitNonregularOwnerWithoutBundleCanUseFreshPIDConfirmation() {
        let pid = app.processIdentifier
        app.bundleIdentifier = nil
        for policy in [NSApplication.ActivationPolicy.regular, .accessory] {
            app.activationPolicy = policy
            var missing = [Missing(pid: pid, firstWindow: 12, opening: process(pid))]
            var pidReads = 0
            let repaired = Reader.resolveMissingOwners(&missing, deadline: 5, applications: { [self.app] },
                byBundle: { _ in Issue.record("unexpected bundle lookup"); return [] },
                direct: { _ in pidReads += 1; return self.app }, process: { self.process($0) }, now: { 4 })
            #expect(pidReads == (policy == .regular ? 0 : 1))
            #expect((repaired?[pid]?.kind == .nonregular) == (policy == .accessory))
        }
    }

    @Test func absentWorkspaceEntryOnlyAllowsAnExplicitNonregularExclusion() {
        let pid = app.processIdentifier
        for policy in [NSApplication.ActivationPolicy.regular, .accessory] {
            app.activationPolicy = policy
            var missing = [Missing(pid: pid, firstWindow: 12, opening: process(pid))]
            let repaired = Reader.resolveMissingOwners(&missing, deadline: 5, applications: { [] },
                byBundle: { _ in Issue.record("unexpected bundle lookup"); return [] },
                direct: { _ in self.app }, process: { self.process($0) }, now: { 4 })
            #expect((repaired?[pid]?.kind == .nonregular) == (policy == .accessory))
            #expect(missing[0].workspaceObjectCount == 0 && missing[0].closing?.liveBirth == 123)
        }
    }

    @Test func losingOneOfTwoOwnersDiscardsEveryPartialResolution() {
        let pid = app.processIdentifier
        var missing = [Missing(pid: pid, firstWindow: 12, opening: process(pid)),
                       Missing(pid: pid+1, firstWindow: 13, opening: process(pid+1))]
        let repaired = Reader.resolveMissingOwners(&missing, deadline: 5, applications: { [self.app] },
            byBundle: { _ in [self.app] }, direct: { _ in nil }, process: { self.process($0) }, now: { 4 })
        #expect(repaired == nil)
        #expect(missing[0].classification != nil && missing[1].workspaceObjectCount == 0)
    }
}
