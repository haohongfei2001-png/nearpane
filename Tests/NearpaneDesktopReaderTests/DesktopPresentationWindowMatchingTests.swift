import Foundation
import Testing
import WindowGeometryCore
@testable import NearpaneDesktopReader

struct DesktopPresentationWindowMatchingTests {
    private let process = ProcessIdentity(pid: 77, launchEpochMicroseconds: 1_790_000_000_000_000)
    private let frame = Rect(10, 30, 1670, 1050)

    private func cg(process: ProcessIdentity? = nil) -> CGWindowMetadata {
        .init(process: process ?? self.process, windowID: 41, title: "earlier CG title", frame: frame)
    }
    private func ax(number: UInt32? = 41, process: ProcessIdentity? = nil, frame: Rect? = nil,
                    subrole: String = "AXStandardWindow") -> AXWindowMetadata {
        .init(process: process ?? self.process, elementToken: UUID(), identifier: nil,
              title: "updated AX title", subrole: subrole, frame: frame ?? self.frame,
              standardWindowNumber: number)
    }

    @Test func changedTitleKeepsTheExactLiveWindowAvailableForPresentationOnly() {
        let window = cg(), element = ax()
        let match = DesktopPresentationWindowMatching.matches(cg: [window], ax: [element])[0]
        #expect(match.confidence == .corroboratedMetadata && match.axCandidateIndices == [0])
        // Window actions retain their existing resolver and title policy.
        #expect(WindowMatcher.matches(cg: [window], ax: [element])[0].confidence == .unknown)
        let snapshot = WindowSnapshot(stamp: .init(observerSession: UUID(), revision: 1,
            sourceBuild: "title-change", topologyToken: "single-display", beganUptime: 10,
            endedUptime: 10.1, consistent: true), cg: [window], ax: [element], complete: true)
        #expect(throws: TargetRejection.insufficientEvidence) {
            try TargetResolver.issue(windowID: 41, in: snapshot, now: 10.2)
        }
    }

    @Test func changedTitleCannotBypassWindowNumberProcessGeometryOrRole() {
        let differentPID = ProcessIdentity(pid: 78, launchEpochMicroseconds: process.launchEpochMicroseconds)
        let restarted = ProcessIdentity(pid: process.pid, launchEpochMicroseconds: 1_790_000_000_000_001)
        let candidates = [ax(number: nil), ax(number: 42), ax(process: differentPID), ax(process: restarted),
                          ax(frame: Rect(13, 30, 1670, 1050)), ax(subrole: "AXDialog")]
        for element in candidates {
            #expect(DesktopPresentationWindowMatching.matches(cg: [cg()], ax: [element])[0].confidence == .unknown)
        }
        let noBirth = ProcessIdentity(pid: process.pid, launchEpochMicroseconds: nil)
        #expect(DesktopPresentationWindowMatching.matches(cg: [cg(process: noBirth)],
            ax: [ax(process: noBirth)])[0].confidence == .unknown)
    }

    @Test func duplicateExactIdentitiesRemainAmbiguous() {
        let window = cg(), element = ax()
        #expect(DesktopPresentationWindowMatching.matches(cg: [window],
            ax: [element, ax()])[0].confidence == .ambiguous)
        #expect(DesktopPresentationWindowMatching.matches(cg: [window, window],
            ax: [element]).allSatisfy { $0.confidence == .ambiguous })
    }
}
