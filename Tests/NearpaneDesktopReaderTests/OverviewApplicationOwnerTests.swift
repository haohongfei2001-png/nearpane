import AppKit
import Darwin
import Testing
import WindowGeometryCore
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

    @Test func onlyTheMissingOriginalOwnerAndItsExactReceiversCanBeRecheckedAtClosing() {
        func window(_ pid: Int32, _ birth: UInt64, _ number: UInt32) -> CGWindowMetadata {
            .init(process: .init(pid: pid, launchEpochMicroseconds: birth), windowID: number, title: nil,
                  frame: .init(0, 0, 200, 100))
        }
        let pid = app.processIdentifier
        var missing = [Missing(pid: pid, firstWindow: 68, opening: process(pid))]
        let peer = window(pid + 1, 998, 54)
        var opening = Reader.List(), partial = Reader.List()
        opening.backgroundCollectionComplete = true
        opening.census = .init()
        opening.census?.ownersAccepted = 2
        opening.windows = [window(pid, 123, 68), peer, window(pid, 123, 57)]
        partial.backgroundCollectionComplete = true
        partial.census = .init()
        partial.census?.ownersAccepted = 1
        partial.census?.ownersUnavailable = 1
        partial.windows = [peer]
        func admits(_ receivers: [UInt32]) -> Bool {
            Reader.singleClosingOwner(missing, rows: [pid: receivers], opening: opening, partial: partial) == pid
        }
        #expect(admits([68, 57]))
        #expect(!admits([68, 58]))
        #expect(!admits([68, 68]))
        #expect(!admits([68]))
        opening.windows[0] = window(pid, 124, 68)
        #expect(!admits([68, 57]))
        opening.windows[0] = window(pid, 123, 68)
        partial.windows = [window(pid + 1, 999, 54)]
        #expect(!admits([68, 57]))
        partial.windows = [peer]
        // An unrelated unresolved owner was already opaque in the opening
        // catalogue. It must not prevent reidentifying this original app.
        missing.append(Missing(pid: 999, firstWindow: 99, opening: process(999, 456)))
        opening.census?.ownersUnavailable = 1
        partial.census?.ownersUnavailable = 2
        #expect(admits([68, 57]))
    }

    @Test(arguments: ["opaque", "twoOriginalOwners", "targetReused", "peerReused", "newTargetReceiver", "lostTargetReceiver", "duplicateReceiver", "lostPeer", "newPeer", "incompleteBackground"])
    func closingRepairSelectsOnlyOnePreviouslyAcceptedOriginalAmongOpaqueOwners(_ change: String) {
        func window(_ pid: Int32, _ birth: UInt64, _ number: UInt32) -> CGWindowMetadata {
            .init(process: .init(pid: pid, launchEpochMicroseconds: birth), windowID: number, title: nil,
                frame: .init(0, 0, 200, 100))
        }
        let pid = app.processIdentifier
        var missing = [Missing(pid: 999, firstWindow: 90, opening: process(999, 456)),
                       Missing(pid: pid, firstWindow: 68, opening: process(pid, change == "targetReused" ? 124 : 123)),
                       Missing(pid: 998, firstWindow: 91, opening: process(998, 457))]
        var rows: [Int32: [UInt32]] = [999: [90], pid: [68, 57], 998: [91]]
        var opening = Reader.List(), partial = Reader.List()
        opening.backgroundCollectionComplete = true; partial.backgroundCollectionComplete = true
        opening.census = .init(); partial.census = .init()
        opening.census?.ownersAccepted = 2; opening.census?.ownersUnavailable = 1
        partial.census?.ownersAccepted = 1; partial.census?.ownersUnavailable = 3
        let peer = window(pid + 1, 998, 54)
        opening.windows = [window(pid, 123, 68), peer, window(pid, 123, 57)]
        partial.windows = [peer]
        switch change {
        case "twoOriginalOwners":
            missing.append(Missing(pid: pid + 1, firstWindow: 54, opening: process(pid + 1, 998)))
            rows[pid + 1] = [54]
            partial.windows = []; partial.census?.ownersAccepted = 0; partial.census?.ownersUnavailable = 4
        case "peerReused": partial.windows = [window(pid + 1, 999, 54)]
        case "newTargetReceiver": rows[pid]?.append(69)
        case "lostTargetReceiver": rows[pid] = [68]
        case "duplicateReceiver": rows[pid] = [68, 57, 57]
        case "lostPeer": partial.windows = []
        case "newPeer": partial.windows = [window(pid + 2, 1000, 54)]
        case "incompleteBackground": partial.backgroundCollectionComplete = false
        default: break
        }
        let recovered = Reader.singleClosingOwner(missing, rows: rows, opening: opening, partial: partial)
        #expect(recovered == (change == "opaque" ? pid : nil))
        #expect(recovered != 998 && recovered != 999)
    }

    @Test(arguments: ["same", "replacement", "originalExited"])
    func singlePartialRepairRequiresTheRetainedOpeningApplication(_ caseName: String) {
        let original = App()
        let closing = caseName == "same" ? original : App()
        if caseName == "originalExited" { original.isTerminated = true }
        var missing = [Missing(pid: original.processIdentifier, firstWindow: 68, opening: process(original.processIdentifier))]
        let resolved = Reader.resolveMissingOwners(&missing, deadline: 5, original: original, applications: { [closing] },
            byBundle: { _ in [closing] }, process: { self.process($0) }, now: { 4 })
        #expect((resolved?[original.processIdentifier]?.kind == .accepted) == (caseName == "same"))
        #expect(missing[0].equalsOpeningObject == (caseName == "same"))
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
