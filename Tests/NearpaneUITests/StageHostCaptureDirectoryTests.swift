import Foundation
import NearpaneCore
import Testing
@testable import NearpaneUI

@MainActor private final class CaptureDirectoryFixture {
    private let sampleFixture = StageHostGroupProjectionTests()
    private let profile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let navigation = NativeSidebarNavigation(beginUserActivity: { {} })
    var requests = [DesktopReadRequest](), publications = 0
    var holdNext = false, failNext = false, incompleteNext = false
    var held: (DesktopReadRequest, CheckedContinuation<DesktopSnapshot, any Error>)?
    lazy var feed = CurrentDesktopWindows(read: { [weak self] request in
        guard let self else { throw ReaderFailure.unavailable }
        return try await self.read(request)
    }, sessionAvailable: { true }, fingerprint: { nil }, stageGroupProfile: profile, navigation: navigation)

    func signal() { changes.continuation.yield(()) }
    func until(_ predicate: () -> Bool) async throws {
        var iterator = changes.stream.makeAsyncIterator()
        while !predicate() {
            guard await iterator.next() != nil else { throw ReaderFailure.unavailable }
        }
    }
    func sample(_ request: DesktopReadRequest, complete: Bool = true) -> DesktopSnapshot {
        var row = sampleFixture.window(17, rank: 0)
        row.metadata?.overviewOrdinaryRole = true
        row.metadata?.minimized = false; row.metadata?.fullScreen = false
        return sampleFixture.snapshot([row], complete: complete, request: request, accessibility: .partial)
    }
    private func read(_ request: DesktopReadRequest) async throws -> DesktopSnapshot {
        requests.append(request); signal()
        if holdNext {
            holdNext = false
            return try await withCheckedThrowingContinuation { held = (request, $0); signal() }
        }
        if failNext { failNext = false; throw ReaderFailure.unavailable }
        let complete = !incompleteNext; incompleteNext = false
        return sample(request, complete: complete)
    }
    func start() {
        feed.didSample = { [weak self] in self?.publications += 1; self?.signal() }
        feed.observeManagement(true)
    }
    func finishHeld() throws -> DesktopReadRequest {
        let pending = try #require(held)
        held = nil
        pending.1.resume(returning: sample(pending.0))
        return pending.0
    }
    func close() {
        feed.makeManagementCaptureSuspension = nil
        feed.observeManagement(false)
        held?.1.resume(throwing: ReaderFailure.unavailable); held = nil
        changes.continuation.finish()
        try? FileManager.default.removeItem(at: profile)
    }
}

@MainActor @Suite(.serialized) struct StageHostCaptureDirectoryTests {
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func observerPreservesAnUnfinishedFirstFrameAndManagementStillRequiresItsRealStop(_ stopped: Bool) async throws {
        let fixture = CaptureDirectoryFixture(), gate = StagePreviewCaptureGate()
        let capture = try #require(gate.begin())
        var cancelled = 0, acquired = 0
        gate.onCancellation(capture) { cancelled += 1 }
        fixture.feed.makeManagementCaptureSuspension = {
            acquired += 1
            return gate.suspend()
        }
        defer { gate.finish(capture); fixture.close() }
        fixture.start()
        try await fixture.until { fixture.publications == 1 }
        #expect(fixture.feed.managementSnapshot != nil && fixture.feed.snapshot != nil)
        #expect(gate.current(capture) && acquired == 0 && cancelled == 0)
        // A genuinely failed directory still withdraws its own evidence, without
        // cancelling the independent capture or promoting its private result.
        fixture.failNext = true
        fixture.feed.changed()
        try await fixture.until { fixture.publications >= 2 }
        #expect(fixture.feed.managementSnapshot == nil && fixture.feed.snapshot == nil)
        #expect(gate.current(capture) && acquired == 0 && cancelled == 0)
        let management = try #require(fixture.feed.suspendCapturesForManagement())
        defer { management.resume() }
        #expect(acquired == 1 && cancelled == 1 && !gate.current(capture))
        var entered = false, confirmed: Bool?
        let waiter = Task {
            entered = true; fixture.signal()
            confirmed = await management.drain()
        }
        try await fixture.until { entered }
        #expect(confirmed == nil && gate.pendingCount == 1)
        gate.finish(capture, stopped: stopped)
        await waiter.value
        #expect(confirmed == stopped && gate.pendingCount == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func previewYieldsToReservedManagementRevisionAndResumesAfterwards() async throws {
        let fixture = CaptureDirectoryFixture()
        defer { fixture.close() }
        fixture.holdNext = true
        fixture.start()
        try await fixture.until { fixture.held != nil }
        let skipped = await fixture.feed.readForPreview()
        #expect(skipped == nil && fixture.requests.count == 1)
        let initial = try fixture.finishHeld()
        try await fixture.until { fixture.publications == 1 }
        let next = try #require(await fixture.feed.readForPreview())
        #expect(next.revision == initial.revision + 1)
        #expect(fixture.feed.managementSnapshot?.revision == initial.revision)
    }

    @Test(.timeLimit(.minutes(1)))
    func aLatePreviewReadCannotReviveFailedManagementOrReuseItsRequestIdentity() async throws {
        let fixture = CaptureDirectoryFixture()
        defer { fixture.close() }
        fixture.start()
        try await fixture.until { fixture.publications == 1 }
        let original = try #require(fixture.feed.managementSnapshot)
        fixture.holdNext = true
        let preview = Task { await fixture.feed.readForPreview() }
        defer { preview.cancel() }
        try await fixture.until { fixture.held != nil }
        let previewRequest = try #require(fixture.held?.0)
        #expect(fixture.feed.revision == original.revision)
        fixture.failNext = true
        let failed = await fixture.feed.readNow()
        let failedRevision = fixture.feed.revision
        #expect(failed == nil && fixture.feed.managementSnapshot == nil)
        #expect(failedRevision > previewRequest.revision)
        _ = try fixture.finishHeld()
        let picture = await preview.value
        #expect(picture?.revision == previewRequest.revision)
        #expect(fixture.feed.revision == failedRevision && fixture.feed.managementSnapshot == nil)
        #expect(fixture.feed.snapshot == original && fixture.publications == 1)
        fixture.incompleteNext = true
        let rejectedPicture = await fixture.feed.readForPreview()
        #expect(rejectedPicture == nil && fixture.feed.managementSnapshot == nil)
        #expect(fixture.feed.revision == failedRevision)
        let fresh = await fixture.feed.readNow()
        #expect(fresh?.revision == fixture.feed.revision && fixture.feed.revision > failedRevision)
        #expect(fixture.feed.managementSnapshot == fresh)
        let revisions = fixture.requests.map(\.revision)
        #expect(Set(revisions).count == revisions.count && revisions == revisions.sorted())
    }
}
