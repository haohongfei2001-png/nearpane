import Foundation
import CoreGraphics
import Testing
@testable import RiftletCapture

private struct ProbeFailure: Error { let description: String }
@MainActor private final class HeldStream: FilteredScreenshotStreamResource {
    private(set) var calls = 0
    private var waiting: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?
    var released = false
    func stopAndDrain() async throws {
        calls += 1
        started?.resume(); started = nil
        if !released { await withCheckedContinuation { waiting = $0 } }
    }
    func awaitStop() async {
        if calls == 0 { await withCheckedContinuation { started = $0 } }
    }
    func release() { released = true; waiting?.resume(); waiting = nil }
}

@MainActor private final class InitiallyFailingStream: FilteredScreenshotStreamResource {
    private(set) var calls = 0
    func stopAndDrain() async throws {
        calls += 1
        if calls == 1 { throw ProbeFailure(description: "deliberate stop refusal") }
    }
}

/// Geometry and owned-resource regressions, without starting SCStream, opening
/// windows or requesting TCC. Real screenshot acceptance is recorded separately.
@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct FilteredScreenshotCaptureTests {

    @Test @MainActor func retiringAnOlderFilteredCaptureDoesNotClearItsSuccessor() {
        final class Job {}
        let retired = Job(), successor = Job()
        var current: Job? = retired
        InteractiveScreenshotFilteredCapture.clearRetiredCapture(retired, ifCurrent: &current)
        #expect(current == nil)
        current = successor
        InteractiveScreenshotFilteredCapture.clearRetiredCapture(retired, ifCurrent: &current)
        #expect(current === successor)
    }
    @Test func newlyOpenedWindowCanHighlightOnFirstMoveWithoutPiercingUnknownSurfaces() {
        let point = CGPoint(x: 40, y: 40)
        let base = InteractiveScreenshotWindow(id: 21, ownerPID: 228, rect: CGRect(x: 0, y: 0, width: 120, height: 120))
        let popup = InteractiveScreenshotWindow(id: 35, ownerPID: 450, rect: CGRect(x: 20, y: 20, width: 60, height: 50))
        var rows = [base]
        var now: TimeInterval = 20
        var nativeID: UInt32 = 21
        var reads = 0
        let controller = InteractiveScreenshotController(
            outputDirectory: FileManager.default.temporaryDirectory,
            permission: InteractiveScreenshotPermission(), capturer: InteractiveScreenshotSystemCapture(),
            displays: { [] }, windows: { reads += 1; return rows }, presentsPanels: false,
            windowHit: { _ in nativeID }, windowUptime: { now })
        #expect(controller.window(at: point) == base)
        now += 0.008
        rows = [popup, base]
        nativeID = popup.id
        #expect(controller.window(at: point) == popup)
        nativeID = 77
        for _ in 0..<120 { #expect(controller.window(at: point) == nil) }
        #expect(reads == 2)
        now += 0.1
        #expect(controller.window(at: point) == nil)
        #expect(reads == 3)
    }

    @Test func nativeHitRefreshesKnownMovingWindowWithoutSelectingThroughUnknownHit() throws {
        let first = InteractiveScreenshotWindow(id: 19, ownerPID: 228, rect: CGRect(x: 0, y: 0, width: 80, height: 80))
        let moved = InteractiveScreenshotWindow(id: 19, ownerPID: 228, rect: CGRect(x: 100, y: 0, width: 80, height: 80))
        var current = first
        var now: TimeInterval = 10
        var nativeID: UInt32 = 19
        var reads = 0
        let controller = InteractiveScreenshotController(
            outputDirectory: FileManager.default.temporaryDirectory,
            permission: InteractiveScreenshotPermission(), capturer: InteractiveScreenshotSystemCapture(),
            displays: { [] }, windows: { reads += 1; return [current] }, presentsPanels: false,
            windowHit: { _ in nativeID }, windowUptime: { now })
        #expect(controller.window(at: CGPoint(x: 20, y: 20)) == first)
        now += 0.010; current = moved
        #expect(controller.window(at: CGPoint(x: 120, y: 20)) == moved)
        #expect(reads == 2)
        now += 0.010; nativeID = 99
        #expect(controller.window(at: CGPoint(x: 120, y: 20)) == nil)
        #expect(reads == 2)
        nativeID = 19; current = first
        #expect(controller.window(at: CGPoint(x: 20, y: 20)) == nil)
        #expect(reads == 2, "A second contradiction is bounded by the same cache interval")
    }

    private func target(_ rect: CGRect, displays: [InteractiveScreenshotDisplay]) -> InteractiveScreenshotTarget {
        .init(rect: CGRect(x: rect.minX, y: 1080 - rect.maxY, width: rect.width, height: rect.height),
              quartzRect: rect, displays: displays, window: nil)
    }
    @Test func geometry() throws {
        let left = InteractiveScreenshotDisplay(id: 2, frame: CGRect(x: -800, y: -200, width: 800, height: 1280),
            quartzFrame: CGRect(x: -800, y: 0, width: 800, height: 1280), scale: 2)
        let right = InteractiveScreenshotDisplay(id: 3, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            quartzFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2)
        let selection = target(CGRect(x: -128, y: 200, width: 256, height: 128), displays: [left, right])
        let plan = try FilteredScreenshotPlan(target: selection, policy: .referenceDisplay)
        try #require(plan.width == 512 && plan.height == 256, "2x selection must remain 512x256")
        try #require(plan.tiles.count == 2, "Both physical displays must contribute")
        try #require(plan.tiles[0].sourceRect == CGRect(x: 672, y: 200, width: 128, height: 128), "Negative global x must become display-local source x")
        try #require(plan.tiles[1].sourceRect == CGRect(x: 0, y: 200, width: 128, height: 128), "Right source must start at the seam")
        try #require(plan.tiles[0].destination == CGRect(x: 0, y: 0, width: 256, height: 256), "Left tile's full pixels must be retained")
        try #require(plan.tiles[1].destination == CGRect(x: 256, y: 0, width: 256, height: 256), "Right tile must meet the seam without overlap or missing columns")
        let full = try FilteredScreenshotPlan(target: target(right.quartzFrame, displays: [right]), policy: .referenceDisplay)
        try #require(full.width == 3840 && full.height == 2160 && full.tiles[0].sourceRect == right.quartzFrame,
                    "Full display must retain native dimensions")
    }
    @Test func mixedScaleParameter() throws {
        let left = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: -100, y: 0, width: 100, height: 100),
            quartzFrame: CGRect(x: -100, y: 0, width: 100, height: 100), scale: 1)
        let right = InteractiveScreenshotDisplay(id: 2, frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            quartzFrame: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 2)
        let selection = target(CGRect(x: -50, y: 10, width: 100, height: 50), displays: [left, right])
        let reference = try FilteredScreenshotPlan(target: selection, policy: .referenceDisplay)
        let maximum = try FilteredScreenshotPlan(target: selection, policy: .largestNativeScale)
        try #require(reference.width == 100 && reference.height == 50, "Reference policy must remain explicit")
        try #require(maximum.width == 200 && maximum.height == 100, "Maximum policy must remain explicit")
        for plan in [reference, maximum] {
            try #require(plan.tiles.count == 2, "No mixed-scale display may be silently excluded")
            try #require(plan.tiles[0].destination.maxX == plan.tiles[1].destination.minX, "A parameter change cannot split the seam")
            try #require(plan.tiles[1].destination.maxX == CGFloat(plan.width), "The complete selection must survive either parameter")
        }
    }
    @Test func mixedScaleSelectionPreservesOffsetsAcrossAStaggeredSeamInEitherDirection() throws {
        let left = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: -100, y: 980, width: 100, height: 100),
            quartzFrame: CGRect(x: -100, y: 0, width: 100, height: 100), scale: 1)
        let right = InteractiveScreenshotDisplay(id: 2, frame: CGRect(x: 0, y: 955, width: 100, height: 100),
            quartzFrame: CGRect(x: 0, y: 25, width: 100, height: 100), scale: 2)
        let selection = CGRect(x: -30, y: 10, width: 90, height: 41)
        let directions: [([InteractiveScreenshotDisplay], CGFloat)] = [([left, right], 1), ([right, left], 2)]
        for (displays, scale) in directions {
            let plan = try FilteredScreenshotPlan(target: target(selection, displays: displays), policy: .referenceDisplay)
            let leftTile = try #require(plan.tiles.first { $0.displayID == left.id })
            let rightTile = try #require(plan.tiles.first { $0.displayID == right.id })
            #expect(plan.width == Int(90 * scale) && plan.height == Int(41 * scale))
            #expect(leftTile.sourceRect == CGRect(x: 70, y: 10, width: 30, height: 41))
            #expect(rightTile.sourceRect == CGRect(x: 0, y: 0, width: 60, height: 26))
            #expect(leftTile.destination == CGRect(x: 0, y: 0, width: 30 * scale, height: 41 * scale))
            #expect(rightTile.destination == CGRect(x: 30 * scale, y: 15 * scale, width: 60 * scale, height: 26 * scale))
        }
    }
    @Test func gapsAndBadGeometry() throws {
        let a = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: -100, y: 0, width: 100, height: 100),
            quartzFrame: CGRect(x: -100, y: 0, width: 100, height: 100), scale: 2)
        let b = InteractiveScreenshotDisplay(id: 2, frame: CGRect(x: 100, y: 0, width: 100, height: 100),
            quartzFrame: CGRect(x: 100, y: 0, width: 100, height: 100), scale: 2)
        let selection = target(CGRect(x: -50, y: 0, width: 200, height: 50), displays: [a, b])
        let plan = try FilteredScreenshotPlan(target: selection, policy: .referenceDisplay)
        try #require(plan.width == 400 && plan.tiles[1].destination.minX == 300, "A desktop gap must not collapse selected geometry")
        do {
            _ = try FilteredScreenshotPlan(target: target(CGRect(x: 0.5, y: 0, width: 10, height: 10), displays: [a]), policy: .referenceDisplay)
            throw ProbeFailure(description: "A fractional, unconfirmed rectangle was admitted")
        } catch is InteractiveScreenshotError { }
    }
    @Test func regionTranslationDoesNotOscillateAtHalfPointOnStationaryEvents() throws {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let display = InteractiveScreenshotDisplay(id: 1, frame: frame, quartzFrame: frame, scale: 2)
        let displays = [display]
        for direction: CGFloat in [1, -1] {
            var selection = InteractiveScreenshotRegionDrag(start: CGPoint(x: 100, y: 100))
            let end = CGPoint(x: 180, y: 170)
            selection.update(to: end, modifiers: [], translating: false, displays: displays)
            let original = try #require(selection.rect(displays: displays))
            let halfPoint = CGPoint(x: end.x + direction * 0.5, y: end.y - direction * 0.5)
            selection.update(to: halfPoint, modifiers: [], translating: true, displays: displays)
            let visible = try #require(selection.rect(displays: displays))
            #expect(visible.size == original.size)
            // A repeated drag sample and the mouse-up sample can have identical locations.
            for _ in 0..<3 {
                selection.update(to: halfPoint, modifiers: [], translating: true, displays: displays)
                #expect(selection.rect(displays: displays) == visible)
            }
            let next = CGPoint(x: halfPoint.x + direction, y: halfPoint.y - direction)
            selection.update(to: next, modifiers: [], translating: true, displays: displays)
            #expect(selection.rect(displays: displays) == visible.offsetBy(dx: direction, dy: -direction))
        }
    }
    @Test func cancelledDiscoveryRejectsLateResult() async throws {
        let completion = FilteredScreenshotCompletion<Int>()
        completion.resolve(.failure(CancellationError()))
        completion.resolve(.success(42))
        do {
            _ = try await withCheckedThrowingContinuation { completion.install($0) }
            throw ProbeFailure(description: "Late result revived cancelled discovery")
        } catch is CancellationError { }
        let token = FilteredScreenshotCancellation()
        token.cancel(timedOut: true); token.cancel(timedOut: false)
        do { try token.check(); throw ProbeFailure(description: "Timeout was lost") }
        catch let error as InteractiveScreenshotError { try #require(error == .captureTimedOut, "Timeout reason changed") }
    }
    @Test func teardownIsARealBarrier() async throws {
        let drain = FilteredScreenshotDrain()
        let a = HeldStream(), b = HeldStream()
        try await drain.insert(a); try await drain.insert(b)
        let stopping = Task { try await drain.stopAndDrain() }
        await a.awaitStop(); await b.awaitStop()
        try #require(!drain.isDrained && a.calls == 1 && b.calls == 1, "All stops must issue, but resources remain owned before acknowledgement")
        a.release()
        try #require(!drain.isDrained, "One display stopping cannot release another stream")
        b.release(); try await stopping.value
        try #require(drain.isDrained, "Acknowledged resources were not released")
        let late = HeldStream(); late.release()
        do { try await drain.insert(late); throw ProbeFailure(description: "A late-created stream escaped retirement") }
        catch is CancellationError { }
        try #require(late.calls == 1 && drain.isDrained, "Late-created stream must be stopped before rejection")
    }
    @Test func failedStopRetainsOwnership() async throws {
        let drain = FilteredScreenshotDrain(), stream = InitiallyFailingStream()
        try await drain.insert(stream)
        do { try await drain.stopAndDrain(); throw ProbeFailure(description: "Stop error was swallowed") }
        catch let failure as ProbeFailure { try #require(failure.description == "deliberate stop refusal", "Unexpected failure") }
        try #require(!drain.isDrained, "Failed teardown cannot count as released")
        try await drain.stopAndDrain()
        try #require(drain.isDrained && stream.calls == 2, "Retry must retire the retained resource")
        let late = InitiallyFailingStream()
        do { try await drain.insert(late); throw ProbeFailure(description: "Late failed stop was discarded") }
        catch let failure as ProbeFailure { try #require(failure.description == "deliberate stop refusal", "Unexpected late failure") }
        try #require(!drain.isDrained, "A late resource whose stop failed must remain owned")
        try await drain.stopAndDrain()
        try #require(drain.isDrained && late.calls == 2, "A late failed resource must remain available for cleanup")
    }
    @Test func descriptorPublication() async throws {
        try await Task.detached {
            let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent("nearpane-filter-storage-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let payload = Data("owned descriptor regression; not a screenshot".utf8)
            let token = FilteredScreenshotCancellation(), identifier = UUID()
            let output = try InteractiveScreenshotOwnedOutput.reserve(in: root, requestID: identifier)
            try output.writeOwnedPNG(payload, cancellation: token)
            let published = try output.publishWithoutReplacing()
            try #require(try Data(contentsOf: published.url) == payload, "Descriptor publication changed the payload")
            do {
                _ = try InteractiveScreenshotOwnedOutput.reserve(in: root, requestID: identifier)
                throw ProbeFailure(description: "Existing original could be overwritten")
            } catch let error as InteractiveScreenshotError {
                try #require(error == .unsafeOutputDirectory, "Existing original was not refused safely")
            }
            let cancelled = try InteractiveScreenshotOwnedOutput.reserve(in: root, requestID: UUID())
            let stopped = FilteredScreenshotCancellation(); stopped.cancel(timedOut: false)
            do {
                try cancelled.writeOwnedPNG(payload, cancellation: stopped)
                throw ProbeFailure(description: "Cancelled storage was written")
            } catch is CancellationError { }
            try #require(try Data(contentsOf: cancelled.stagedURL).isEmpty, "Cancelled reservation must remain empty")
            cancelled.removeOwnedEmptyEntries()
            let tampered = try InteractiveScreenshotOwnedOutput.reserve(in: root, requestID: UUID())
            let other = root.appendingPathComponent("unrelated-probe-file")
            try Data("untouched".utf8).write(to: other, options: .withoutOverwriting)
            try FileManager.default.removeItem(at: tampered.stagedURL)
            try FileManager.default.createSymbolicLink(at: tampered.stagedURL, withDestinationURL: other)
            do {
                try tampered.writeOwnedPNG(payload, cancellation: token)
                throw ProbeFailure(description: "A substituted link was followed")
            } catch let error as InteractiveScreenshotError {
                try #require(error == .unsafeOutputDirectory, "Link substitution did not fail safely")
            }
            try #require(try Data(contentsOf: other) == Data("untouched".utf8), "Unrelated target was modified")
        }.value
    }
    @Test func publishedCancellationBeforeDelivery() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("nearpane-filter-published-cancel-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let arrivals = AsyncStream<URL>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let beforeDelivery = FilteredScreenshotCompletion<Void>()
        let worker = Task.detached { () async throws -> URL in
            defer { arrivals.continuation.finish() }
            let output = try InteractiveScreenshotOwnedOutput.reserve(in: root, requestID: UUID())
            let token = FilteredScreenshotCancellation()
            let signature = try output.writeOwnedPNG(Data("publication race regression, not a screenshot".utf8), cancellation: token)
            let pending = FilteredScreenshotPendingOutput(output: output, signature: signature, cancellation: token)
            defer { pending.discardUnlessAcknowledged() }
            let file = try output.publishWithoutReplacing()
            output.removeOwnedEmptyEntries()
            arrivals.continuation.yield(file.url); arrivals.continuation.finish()
            // Reproduce a real task suspension after successful file publication
            // and before the controller's synchronous onCapture admission.
            try await withCheckedThrowingContinuation { beforeDelivery.install($0) }
            try pending.acknowledge()
            return file.url
        }
        var iterator = arrivals.stream.makeAsyncIterator()
        guard let url = await iterator.next() else { throw ProbeFailure(description: "Publication barrier was not reached") }
        try #require(FileManager.default.fileExists(atPath: url.path), "The test must cancel after actual publication, not before writing")
        worker.cancel()
        beforeDelivery.resolve(.success(()))
        do { _ = try await worker.value; throw ProbeFailure(description: "Cancelled delivery acknowledged a published screenshot") }
        catch is CancellationError { }
        try #require(!FileManager.default.fileExists(atPath: url.path), "Cancelled, unacknowledged final PNG survived for later recovery")
        try #require(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty,
                    "The cancelled publication left a recoverable stage or final file")
    }
    @Test func admissionAndOwnedCleanupBoundaries() async throws {
        try await Task.detached {
            let fm = FileManager.default
            let root = fm.temporaryDirectory.resolvingSymlinksInPath()
                .appendingPathComponent("nearpane-filter-admission-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: root) }
            let payload = Data("admission ownership regression, not a screenshot".utf8)
            func prepared() throws -> (InteractiveScreenshotOwnedOutput, FilteredScreenshotCancellation, FilteredScreenshotPendingOutput) {
                let output = try InteractiveScreenshotOwnedOutput.reserve(in: root, requestID: UUID())
                let token = FilteredScreenshotCancellation()
                let signature = try output.writeOwnedPNG(payload, cancellation: token)
                return (output, token, FilteredScreenshotPendingOutput(output: output, signature: signature, cancellation: token))
            }
            let (staged, stageToken, stagePending) = try prepared()
            stageToken.cancel(timedOut: false)
            stagePending.discardUnlessAcknowledged()
            try #require(!fm.fileExists(atPath: staged.stagedURL.path), "Cancellation after a full write left a recoverable stage")

            let (accepted, acceptedToken, acceptedPending) = try prepared()
            let committed = try accepted.publishWithoutReplacing()
            try acceptedPending.acknowledge()
            acceptedToken.cancel(timedOut: false)
            acceptedPending.discardUnlessAcknowledged()
            try #require(try Data(contentsOf: committed.url) == payload, "Later cancellation deleted an already acknowledged image")

            let (replaced, replacedToken, replacedPending) = try prepared()
            let displaced = try replaced.publishWithoutReplacing()
            let originalElsewhere = root.appendingPathComponent("displaced-original")
            try fm.moveItem(at: displaced.url, to: originalElsewhere)
            let foreign = Data("replacement must stay untouched".utf8)
            try foreign.write(to: displaced.url, options: .withoutOverwriting)
            replacedToken.cancel(timedOut: false)
            replacedPending.discardUnlessAcknowledged()
            try #require(try Data(contentsOf: displaced.url) == foreign, "Cleanup deleted a replacement inode")
            try #require(try Data(contentsOf: originalElsewhere) == payload, "Cleanup searched for or deleted a renamed original")

            let (modified, modifiedToken, modifiedPending) = try prepared()
            let changed = try modified.publishWithoutReplacing()
            try foreign.write(to: changed.url)
            modifiedToken.cancel(timedOut: false)
            modifiedPending.discardUnlessAcknowledged()
            try #require(try Data(contentsOf: changed.url) == foreign, "Cleanup ignored a changed full file signature")

            let (linked, linkedToken, linkedPending) = try prepared()
            let link = try linked.publishWithoutReplacing()
            try fm.removeItem(at: link.url)
            try fm.createSymbolicLink(at: link.url, withDestinationURL: displaced.url)
            linkedToken.cancel(timedOut: false)
            linkedPending.discardUnlessAcknowledged()
            try #require(try fm.destinationOfSymbolicLink(atPath: link.url.path) == displaced.url.path, "Cleanup removed a replacement symlink")
            try #require(try Data(contentsOf: displaced.url) == foreign, "Cleanup followed a replacement symlink")
        }.value
    }
}
