#if DEBUG && canImport(RiftletCore) && canImport(NearpaneLyricsModule)
import Foundation
import NearpaneCore
import Testing
@testable import NearpaneHost

@MainActor struct HostedCaptureProofTests {
    @Test func compactAcceptanceTargetsMatchBothOrientationsAndKeepTheCameraFixed() throws {
        for count in 1...4 {
            let idle = try #require(ExperienceV24Acceptance.defaultCentres(count: count))
            for position in -1..<(count == 4 ? 0 : count) {
                let camera = position < 0 ? nil : position
                let expected = try #require(ExperienceV24Acceptance.defaultCentres(count: count, camera: camera))
                let row = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 240, captureIndex: camera)
                let rail = WorkbenchButtonGrid(count: count, horizontal: false, thickness: 68,
                    captureIndex: camera, transposedLength: 240, railViewportHeight: 240)
                let horizontal = row.frames.map { CGFloat((240 - row.width) / 2 + $0.x + $0.width / 2) }
                let vertical = rail.frames.map { CGFloat($0.y + $0.height / 2) }
                #expect(expected == horizontal)
                #expect(expected == vertical)
                #expect(rail.frames.allSatisfy { $0.width == 56 && $0.height == 56 })
                if let camera {
                    let slot = try #require(rail.captureSlot)
                    #expect(vertical[slot] == idle[camera])
                }
            }
        }
    }

    @Test func onlyThePostedClickCanProveItsOwnRelease() {
        func matches(_ received: Int64?, down: Bool, posted: Bool = true,
                     sawDown: Bool = true, sawUp: Bool = false) -> Bool {
            ExperienceV24Acceptance.matchesClick(tag: 42, received: received, down: down,
                posted: posted, sawDown: sawDown, sawUp: sawUp)
        }
        #expect(!matches(nil, down: true, sawDown: false))
        #expect(!matches(41, down: true, sawDown: false))
        #expect(!matches(42, down: false, sawDown: false))
        #expect(matches(42, down: true, sawDown: false))
        #expect(!matches(42, down: true))
        #expect(!matches(42, down: false, posted: false))
        #expect(!matches(43, down: false))
        #expect(matches(42, down: false))
        #expect(!matches(42, down: false, sawUp: true))
    }

    @Test func cursorObstructionRestartsTheWholePreflight() {
        var proof = ExperienceV24Acceptance.HostedCaptureProof()
        let samples: [ExperienceV24Acceptance.HostedCaptureProof.Sample] = [
            .owned, .owned, .cursorObstruction, .owned, .owned, .owned
        ]
        let results = samples.map { proof.accepts($0, settling: true) }
        #expect(results == [false, false, false, false, false, true])
        #expect(!proof.stopped)
    }

    @Test func missingIdentityOrChangedPermissionCannotBeRetried() {
        var proof = ExperienceV24Acceptance.HostedCaptureProof()
        let rejected = proof.accepts(.rejected, settling: true)
        #expect(!rejected)
        #expect(proof.stopped)
        let later = proof.accepts(.owned)
        #expect(!later)
    }

    @Test func cursorReturningDuringExposureCannotBeClearedByLaterFrames() {
        var proof = ExperienceV24Acceptance.HostedCaptureProof()
        let admitted = proof.accepts(.owned)
        let exposure = proof.accepts(.cursorObstruction)
        let later = (0..<3).map { _ in proof.accepts(.owned, settling: true) }
        #expect(admitted)
        #expect(!exposure)
        #expect(proof.stopped)
        #expect(later == [false, false, false])
    }
}
#endif
