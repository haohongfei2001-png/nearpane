import CoreMedia
import CoreVideo
import Foundation
import NearpaneCore
import Observation
import os
@preconcurrency import ScreenCaptureKit
@testable import NearpaneUI
import SwiftUI
import Testing

@MainActor struct WindowFrameStreamTests {
    // Synthetic pixels exercise the native sample handoff without enumerating or capturing the user's windows.
    private func sample(_ blue: UInt8, green: UInt8 = 0, red: UInt8 = 0, colorSpace: CGColorSpace? = nil,
                        padding: UInt8 = 0, width: Int = 4, pixelFormat: OSType = kCVPixelFormatType_32BGRA) throws -> CMSampleBuffer {
        var storage: CVPixelBuffer?
        #expect(CVPixelBufferCreate(nil, width, 4, pixelFormat,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &storage) == kCVReturnSuccess)
        let pixel = try #require(storage)
        CVPixelBufferLockBaseAddress(pixel, [])
        let base = try #require(CVPixelBufferGetBaseAddress(pixel))
        memset(base, Int32(padding), CVPixelBufferGetBytesPerRow(pixel) * 4)
        for y in 0..<4 {
            let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(pixel)).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                row[x * 4] = blue; row[x * 4 + 1] = green; row[x * 4 + 2] = red; row[x * 4 + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        if let colorSpace { CVBufferSetAttachment(pixel, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate) }
        var desc: CMVideoFormatDescription?
        #expect(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixel, formatDescriptionOut: &desc) == noErr)
        var out: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 60), presentationTimeStamp: .zero,
                                       decodeTimeStamp: .invalid)
        #expect(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixel, formatDescription: try #require(desc),
                sampleTiming: &timing, sampleBufferOut: &out) == noErr)
        return try #require(out)
    }

    @Test func rejectingStartRequiresTwoNativeInactiveReadsAndTwoEmptyDrainsAcrossRemoval() async {
        let start = NSError(domain: "CoreGraphicsErrorDomain", code: 1003)
        let stop = NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.attemptToStopStreamState.rawValue)
        func run(_ a: NSError?, _ b: NSError, capture: [Bool], empty: [Bool], removes: Bool) async -> Bool {
            var reads = capture, drains = empty
            return await WindowFrameStream.confirmRejectedStart(start: a, stop: b,
                capturing: { reads.isEmpty || reads.removeFirst() },
                emptyQueue: { !drains.isEmpty && drains.removeFirst() },
                detach: { if !removes { throw CocoaError(.fileReadUnknown) } })
        }
        #expect(await run(start, stop, capture: [false, false], empty: [true, true], removes: true))
        #expect(!(await run(nil, stop, capture: [false, false], empty: [true, true], removes: true)))
        #expect(!(await run(start, start, capture: [false, false], empty: [true, true], removes: true)))
        #expect(!(await run(start, stop, capture: [true], empty: [true, true], removes: true)))
        #expect(!(await run(start, stop, capture: [false, true], empty: [true, true], removes: true)))
        #expect(!(await run(start, stop, capture: [false, false], empty: [false, true], removes: true)))
        #expect(!(await run(start, stop, capture: [false, false], empty: [true, false], removes: true)))
        #expect(!(await run(start, stop, capture: [false, false], empty: [true, true], removes: false)))
    }

    @Test func nativeTerminalNotifiesOnlyItsOwnOutputIncludingLateRegistration() throws {
        let callbacks = OSAllocatedUnfairLock(initialState: 0)
        let (_, aEvents) = AsyncStream<WindowFrameStream.Update>.makeStream()
        let (_, bEvents) = AsyncStream<WindowFrameStream.Update>.makeStream()
        let a = WindowFrameStream.Output(aEvents, width: 4, height: 4)
        let b = WindowFrameStream.Output(bEvents, width: 4, height: 4)
        let frame = try sample(12)
        a.onTerminal { callbacks.withLock { $0 += 1 } }
        b.receive(frame, status: .stopped, now: 1)
        a.receive(frame, status: .suspended, now: 2)
        #expect(callbacks.withLock { $0 } == 0)
        a.receive(frame, status: .stopped, now: 3)
        a.receive(frame, status: .stopped, now: 4)
        #expect(callbacks.withLock { $0 } == 1)
        a.onTerminal { callbacks.withLock { $0 += 1 } }
        #expect(callbacks.withLock { $0 } == 2)
    }

    @Test func nativeFirstFrameDeadlineUsesArrivalBeforeConsumerPublicationAndResetsWithItsEpoch() async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let (_, lateEvents) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        let late = WindowFrameStream.Output(lateEvents, width: 4, height: 4)
        let frame = try sample(80)
        #expect(!output.receivedFirstFrame(by: 15))
        output.receive(frame, status: .started, now: 11)
        output.receive(frame, status: .complete, now: 17)
        late.receive(frame, status: .started, now: 16)
        // No consumer has run or published yet. The first stream met its
        // original deadline; a later latest buffer cannot erase that progress.
        #expect(output.receivedFirstFrame(by: 15))
        #expect(!late.receivedFirstFrame(by: 15))
        var consumer = updates.makeAsyncIterator()
        guard case let .frame(latest)? = await consumer.next() else {
            Issue.record("The timely native stream must retain its newest unpublished frame"); return
        }
        #expect(latest.received == 17)
        output.published(latest)
        output.receive(frame, status: .suspended, now: 18)
        #expect(!output.receivedFirstFrame(by: 15))
        output.receive(frame, status: .started, now: 21)
        #expect(!output.receivedFirstFrame(by: 15))
        #expect(output.receivedFirstFrame(by: 21))
        output.receive(frame, status: .stopped, now: 22)
        #expect(!output.receivedFirstFrame(by: 30))
        events.finish(); lateEvents.finish()
    }

    @Test func requestedColorSpaceSurvivesVideoToolboxAndTheProductionCard() throws {
        let config = WindowFrameStream.sRGBConfiguration()
        #expect(config.pixelFormat == kCVPixelFormatType_32BGRA)
        #expect(config.colorSpaceName == CGColorSpace.sRGB)
        let requested = try #require(CGColorSpace(name: config.colorSpaceName))
        // Exercise both the explicit CV attachment and VideoToolbox's fallback for this BGRA contract.
        for tag in [requested, nil] {
            let green = try sample(66, green: 186, red: 53, colorSpace: tag)
            let image = try #require(WindowFrameStream.Frame(sample: green, received: 1, epoch: 0, sequence: 1).image())
            #expect(image.colorSpace?.name == CGColorSpace.sRGB)
            let card = DesktopWindowCard(label: "Field Notes", icon: nil, image: image,
                pictureSize: CGSize(width: 32, height: 32), borderWidth: 0).frame(width: 32)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 1
            let rendered = try #require(renderer.cgImage)
            let center = try #require(rendered.cropping(to: CGRect(x: 15, y: 15, width: 1, height: 1)))
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { bytes in
                let context = try #require(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: requested, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            #expect(rgba == [53, 186, 66, 255])
        }
    }

    @Test func twoStableWindowFiltersDeliverDistinctLatestFramesAndBlankInvalidatesOnlyItsOwner() async throws {
        let (left, leftEvents) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let (right, rightEvents) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let a = WindowFrameStream.Output(leftEvents, width: 4, height: 4)
        let b = WindowFrameStream.Output(rightEvents, width: 4, height: 4)
        var la = left.makeAsyncIterator(), rb = right.makeAsyncIterator()
        let first = try sample(32), other = try sample(224)
        a.receive(first, status: .started, now: 1)
        b.receive(other, status: .complete, now: 2)
        a.receive(other, status: .complete, now: 3)
        guard case let .frame(l)? = await la.next(), case let .frame(r)? = await rb.next() else {
            Issue.record("Both bounded per-window outputs must deliver"); return
        }
        #expect(l.received == 3 && r.received == 2 && l.image()?.width == 4 && r.image()?.width == 4)
        #expect(l.epoch == a.epoch && r.epoch == b.epoch)
        a.receive(first, status: .blank, now: 4)
        a.receive(first, status: .idle, now: 8)
        #expect(a.epoch != l.epoch && b.epoch == r.epoch)
        guard case let .idle(epoch, received)? = await la.next() else { Issue.record("Expected idle from the new epoch"); return }
        #expect(epoch != l.epoch && received == 8)
        b.receive(other, status: .stopped, now: 9)
        #expect(b.epoch != r.epoch)
        guard case .unavailable? = await rb.next() else { Issue.record("Stopped stream must withdraw pixels"); return }
        #expect(await rb.next() == nil)
        leftEvents.finish()
    }

    @Test func changingOneWindowDoesNotRefreshUnrelatedCardOrLayoutObservers() {
        let cache = PreviewPixelCache<Int, String>()
        cache.store("left", for: 1, cost: 8)
        cache.store("right", for: 2, cost: 8)
        let left = OSAllocatedUnfairLock(initialState: false), right = OSAllocatedUnfairLock(initialState: false)
        let layout = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking({ _ = cache.peek(1) }, onChange: { left.withLock { $0 = true } })
        withObservationTracking({ _ = cache.peek(2) }, onChange: { right.withLock { $0 = true } })
        withObservationTracking({ _ = cache.contains(1); _ = cache.bytes }, onChange: { layout.withLock { $0 = true } })
        cache.store("new left", for: 1, cost: 8)
        #expect(left.withLock { $0 } && !right.withLock { $0 } && !layout.withLock { $0 })
        #expect(cache.peek(2) == "right")
    }

    @Test func onlyTheObservedWindowOnItsOwnDisplayInvalidatesAMountedCard() throws {
        let fixture = DesktopGalleryTargetTests()
        let windows = [fixture.window(number: 22), fixture.window(number: 23)]
        let target = try #require(DesktopWindowTarget(windows[0], in: fixture.sample(windows)))
        let peer = try #require(DesktopWindowKey(windows[1]))
        let gallery = DesktopWindowGallery(permitsWindow: { _ in true }, lifetime: { _ in nil })
        let changed = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking({ _ = gallery.image(for: target, permitted: true) },
            onChange: { changed.withLock { $0 = true } })
        gallery.setCard(peer, on: target.display, owner: UUID(), visible: true)
        gallery.setCard(target.key, on: "second-display", owner: UUID(), visible: true)
        #expect(!changed.withLock { $0 })
        let oldCard = UUID(), newCard = UUID()
        gallery.setCard(target.key, on: target.display, owner: oldCard, visible: true)
        #expect(changed.withLock { $0 })

        let remounted = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking({ _ = gallery.image(for: target, permitted: true) },
            onChange: { remounted.withLock { $0 = true } })
        let cancelled = UUID()
        gallery.setViewport(target.key, on: target.display, owner: oldCard, visible: false)
        #expect(gallery.priority(target) == 0)
        gallery.setCard(target.key, on: target.display, owner: cancelled, visible: true)
        #expect(gallery.priority(target) == 1)
        gallery.setViewport(target.key, on: target.display, owner: cancelled, visible: true)
        #expect(gallery.priority(target) == 2)
        gallery.setCard(target.key, on: target.display, owner: cancelled, visible: false)
        gallery.setViewport(target.key, on: target.display, owner: cancelled, visible: true)
        #expect(gallery.priority(target) == 0 && !remounted.withLock { $0 })
        gallery.setCard(target.key, on: target.display, owner: newCard, visible: true)
        gallery.setViewport(target.key, on: target.display, owner: newCard, visible: true)
        gallery.setCard(target.key, on: target.display, owner: newCard, visible: true)
        gallery.setViewport(target.key, on: target.display, owner: oldCard, visible: false)
        gallery.setCard(target.key, on: target.display, owner: oldCard, visible: false)
        gallery.setViewport(target.key, on: target.display, owner: oldCard, visible: false)
        #expect(gallery.priority(target) == 2 && !remounted.withLock { $0 })
        gallery.setCard(target.key, on: target.display, owner: newCard, visible: false)
        gallery.setViewport(target.key, on: target.display, owner: newCard, visible: true)
        #expect(gallery.priority(target) == 1 && remounted.withLock { $0 })
    }

    @Test func idleCannotDisplaceTheLastChangedFrameAndUnchangedDamageDoesNotRedecode() async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { events.finish() }
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        var next = updates.makeAsyncIterator()
        let first = try sample(38), changed = try sample(207)
        // Some compositors send an empty damage list on the first complete sample.
        output.receive(first, status: .complete, now: 1, hasDamage: false)
        output.receive(first, status: .idle, now: 6)
        guard case let .frame(baseline)? = await next.next() else { Issue.record("The first pixels were displaced"); return }
        let decoded = try #require(baseline.image())
        #expect(baseline.repeats(decoded))
        output.published(baseline)
        output.receive(first, status: .complete, now: 12, hasDamage: false)
        guard case .idle(baseline.epoch, 12)? = await next.next() else { Issue.record("Unchanged pixels were issued again"); return }
        output.receive(changed, status: .complete, now: 14, hasDamage: true)
        output.receive(changed, status: .idle, now: 20)
        guard case let .frame(last)? = await next.next() else { Issue.record("A heartbeat displaced the final document edit"); return }
        #expect(last.sequence == baseline.sequence + 1 && last.received == 14)
        #expect(!last.repeats(decoded))
        output.published(last)
        output.receive(changed, status: .suspended, now: 21)
        output.receive(first, status: .complete, now: 22, hasDamage: false)
        guard case let .frame(resumed)? = await next.next() else { Issue.record("Resume needs a new baseline"); return }
        #expect(resumed.epoch != last.epoch)
        #expect(resumed.repeats(decoded))
    }

    @Test func returningTheNativeSurfaceCannotChangeAPendingOrPublishedCard() async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { events.finish() }
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        var next = updates.makeAsyncIterator()
        let source = try sample(38), native = try #require(source.imageBuffer)
        output.receive(source, status: .started, now: 1)
        // Simulate immediate recycling before UI consumption. Only one visible
        // byte changes, and the next native damage list is empty.
        try #require(CVPixelBufferLockBaseAddress(native, []) == kCVReturnSuccess)
        if let base = CVPixelBufferGetBaseAddress(native) {
            base.assumingMemoryBound(to: UInt8.self)[0] = 39
        }
        CVPixelBufferUnlockBaseAddress(native, [])
        guard case let .frame(first)? = await next.next() else { Issue.record("No initial card"); return }
        let reference = try sample(38)
        let expected = try #require(WindowFrameStream.Frame(sample: reference, received: 1, epoch: 0, sequence: 1).image())
        #expect(first.repeats(expected))
        output.published(first)
        output.receive(source, status: .complete, now: 6, hasDamage: false)
        guard case let .frame(edit)? = await next.next() else { Issue.record("Lost an edit with empty damage"); return }
        #expect(!edit.repeats(expected) && first.repeats(expected))
        #expect(edit.sequence == first.sequence + 1 && edit.received == 6)
        output.published(edit)
        output.receive(source, status: .complete, now: 11, hasDamage: false)
        guard case .idle(edit.epoch, 11)? = await next.next() else { Issue.record("Republished duplicate"); return }
    }

    @Test func aQueuedDuplicateCanCatchUpWithoutBorrowingAnOldFrameAfterAChange() async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { events.finish() }
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        var next = updates.makeAsyncIterator()
        let original = try sample(47, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)), duplicate = try sample(47, padding: 215), edit = try sample(48)
        output.receive(original, status: .started, now: 1)
        guard case let .frame(first)? = await next.next() else { Issue.record("Missing first buffer"); return }
        let shown = try #require(first.image())
        output.receive(duplicate, status: .complete, now: 2)
        output.published(first)
        guard case let .frame(second)? = await next.next() else { Issue.record("Lost queued buffer"); return }
        #expect(!first.overlappedPublication && second.overlappedPublication)
        #expect(second.image(reusing: shown) === shown)
        output.receive(edit, status: .complete, now: 3)
        output.published(second)
        guard case let .frame(changed)? = await next.next() else { Issue.record("Lost pending edit"); return }
        #expect(changed.overlappedPublication && changed.sequence == 3)
        let edited = try #require(changed.image(reusing: shown))
        #expect(edited !== shown)
        output.published(changed)
        output.receive(duplicate, status: .complete, now: 4)
        guard case let .frame(restored)? = await next.next() else { Issue.record("Lost restoration"); return }
        #expect(!restored.overlappedPublication && restored.sequence == 4)
        output.receive(duplicate, status: .suspended, now: 5)
        output.receive(duplicate, status: .complete, now: 6)
        guard case let .frame(resumed)? = await next.next() else { Issue.record("Missing new stream"); return }
        #expect(!resumed.overlappedPublication && resumed.epoch != first.epoch)
    }

    @Test func identicalPublishedPixelsIgnoreDamageAndPaddingButNeverPendingChangesOrNewEpochs() async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { events.finish() }
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        var next = updates.makeAsyncIterator()
        let original = try sample(38, padding: 0)
        let repeated = try sample(38, padding: 211)
        let changed = try sample(38, padding: 97)
        // A change to only the last visible alpha byte is still a new picture.
        let pixel = try #require(changed.imageBuffer)
        #expect(CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess)
        let bytes = try #require(CVPixelBufferGetBaseAddress(pixel)).assumingMemoryBound(to: UInt8.self)
        bytes[3 * CVPixelBufferGetBytesPerRow(pixel) + 3 * 4 + 3] = 254
        CVPixelBufferUnlockBaseAddress(pixel, [])
        output.receive(original, status: .started, now: 1)
        guard case let .frame(first)? = await next.next() else { Issue.record("Missing first pixels"); return }
        output.published(first)
        // Damage metadata is a hint. Different allocator padding changes no pixels.
        output.receive(repeated, status: .complete, now: 5, hasDamage: true)
        guard case .idle(first.epoch, 5)? = await next.next() else { Issue.record("Identical pixels caused another publication"); return }
        output.receive(changed, status: .complete, now: 6, hasDamage: true)
        guard case let .frame(edit)? = await next.next() else { Issue.record("The one-byte edit was lost"); return }
        #expect(edit.sequence == first.sequence + 1)
        // The edit is still being consumed. Returning to the prior bytes must
        // replace that pending edit, not be mistaken for an unchanged heartbeat.
        output.receive(repeated, status: .complete, now: 10)
        guard case let .frame(restored)? = await next.next() else { Issue.record("The final change back was suppressed"); return }
        #expect(restored.sequence == edit.sequence + 1 && restored.received == 10)
        output.published(restored)
        output.receive(original, status: .complete, now: 14)
        guard case .idle(restored.epoch, 14)? = await next.next() else { Issue.record("Missing unchanged-pixel heartbeat"); return }
        output.receive(original, status: .suspended, now: 15)
        output.receive(repeated, status: .complete, now: 16, hasDamage: true)
        guard case let .frame(resumed)? = await next.next() else { Issue.record("A new epoch needs its own first frame"); return }
        #expect(resumed.epoch != restored.epoch && resumed.sequence == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func queuedIdleKeepsItsNativeTimeAcrossReadRecovery() async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { events.finish() }
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        let gallery = DesktopWindowGallery(permitsWindow: { _ in true }, lifetime: { _ in nil })
        var next = updates.makeAsyncIterator()
        let unchanged = try sample(38), began = ProcessInfo.processInfo.systemUptime - 20
        output.receive(unchanged, status: .started, now: began)
        guard case let .frame(first)? = await next.next() else { Issue.record("Missing original pixels"); return }
        output.published(first)
        gallery.beginReadGap()
        output.receive(unchanged, status: .complete, now: began + 4, hasDamage: false)
        gallery.finishReadGap()
        guard case let .idle(oldEpoch, oldReceived)? = await next.next() else { Issue.record("Missing queued heartbeat"); return }
        #expect(oldEpoch == first.epoch && oldReceived == began + 4)
        let resumed = try #require(gallery.readRecoveryUptime)
        // Consuming this queued heartbeat after recovery cannot turn its old
        // native confirmation into a new twelve-second picture lease.
        #expect(resumed - oldReceived > 12)
        output.receive(unchanged, status: .complete, now: resumed + 4, hasDamage: false)
        guard case let .idle(freshEpoch, freshReceived)? = await next.next() else { Issue.record("Static window lost its live heartbeat"); return }
        #expect(freshEpoch == first.epoch && freshReceived == resumed + 4)
        #expect(freshReceived > resumed && !gallery.awaitingReadRecovery)
        #expect(first.received == began && output.receivedFirstFrame(by: began))
    }

    @Test(.timeLimit(.minutes(1)))
    func aStaticNativePictureNeedsItsContinuousPublishedStreamRatherThanPeriodicHeartbeats() async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { events.finish() }
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        let fixture = DesktopGalleryTargetTests(), window = fixture.window()
        let target = try #require(DesktopWindowTarget(window, in: fixture.sample([window])))
        let appearance = UUID(), pixels = try sample(38)
        var next = updates.makeAsyncIterator()
        output.receive(pixels, status: .started, now: 10)
        guard case let .frame(first)? = await next.next() else { Issue.record("Missing original pixels"); return }
        let image = try #require(first.image())
        let still = DesktopWindowGallery.Still(target: target, lifetime: appearance,
            capture: .init(image: image, logicalSize: .init(width: 4, height: 4)), time: 11)
        output.published(first)

        // An unchanged source need not produce another callback. Its original
        // actual frame remains usable without inventing a receive or publish time.
        func matches(bound: Bool = true, readGap: Bool = false) -> Bool {
            still.matches(target, lifetime: appearance, now: 100,
                continuousStream: bound && !readGap && first.epoch == output.epoch)
        }
        #expect(matches())
        #expect(!matches(bound: false))
        #expect(!matches(readGap: true))
        #expect(!still.matches(target, lifetime: appearance, now: 100))
        #expect(!still.matches(target, lifetime: UUID(), now: 100, continuousStream: true))
        #expect(first.received == 10 && still.time == 11 && output.receivedFirstFrame(by: 10))

        // A native interruption invalidates that exact published epoch at once;
        // a later first frame cannot revive the old epoch's image.
        output.receive(pixels, status: .suspended, now: 101)
        guard case .unavailable? = await next.next() else { Issue.record("Missing native withdrawal"); return }
        #expect(!matches())
        output.receive(pixels, status: .started, now: 102)
        guard case let .frame(resumed)? = await next.next() else { Issue.record("Missing resumed pixels"); return }
        #expect(resumed.epoch != first.epoch && !matches())
        #expect(first.received == 10 && still.time == 11)
    }

    @Test(.timeLimit(.minutes(1)))
    func theLastChangedBufferSurvivesAReadGapWithoutFalselyAcknowledgingPublication() async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { events.finish() }
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        let fixture = DesktopGalleryTargetTests(), window = fixture.window()
        let target = try #require(DesktopWindowTarget(window, in: fixture.sample([window])))
        let appearance = UUID(), cache = PreviewPixelCache<DesktopWindowGallery.StillSlot, DesktopWindowGallery.Still>()
        let gallery = DesktopWindowGallery(permitsWindow: { _ in true }, cache: cache, lifetime: { _ in appearance })
        gallery.setCard(target.key, on: target.display, owner: UUID(), visible: true)
        var next = updates.makeAsyncIterator()
        let original = try sample(38), changed = try sample(207)
        let began = ProcessInfo.processInfo.systemUptime - 10
        output.receive(original, status: .started, now: began)
        guard case let .frame(first)? = await next.next() else { Issue.record("Missing original pixels"); return }
        let originalImage = try #require(first.image())
        cache.store(.init(target: target, lifetime: appearance,
            capture: .init(image: originalImage, logicalSize: .init(width: 4, height: 4)), time: began),
            for: .current(target.key), cost: try #require(PreviewPixelBudget.charge(originalImage)))
        output.published(first)
        gallery.beginReadGap()
        output.receive(changed, status: .complete, now: began + 2)
        guard case let .frame(pending)? = await next.next() else { Issue.record("Missing last changed pixels"); return }
        #expect(gallery.retainsStreamDuringReadGap(target, appearance: appearance))
        #expect(gallery.awaitingReadRecovery)
        // Only native idle follows the final change. The output correctly keeps
        // it suppressed until these exact changed pixels have been published.
        output.receive(changed, status: .idle, now: began + 6)
        switch events.yield(.unavailable) {
        case .enqueued: break
        default: Issue.record("An idle heartbeat bypassed the unacknowledged changed frame")
        }
        guard case .unavailable? = await next.next() else { Issue.record("Unexpected pending heartbeat"); return }
        #expect(cache.peek(.current(target.key))?.capture.image === originalImage)
        gallery.finishReadGap()
        // The consumer must keep this original pending buffer across the gap.
        // Its receive time stays unchanged; recovery does not fabricate a frame.
        #expect(!gallery.awaitingReadRecovery)
        let changedImage = try #require(pending.image())
        cache.store(.init(target: target, lifetime: appearance,
            capture: .init(image: changedImage, logicalSize: .init(width: 4, height: 4)), time: pending.received),
            for: .current(target.key), cost: try #require(PreviewPixelBudget.charge(changedImage)))
        #expect(cache.peek(.current(target.key))?.capture.image === changedImage)
        output.published(pending)
        output.receive(changed, status: .idle, now: began + 10)
        guard case let .idle(epoch, received)? = await next.next() else { Issue.record("Static window stayed permanently suppressed"); return }
        #expect(epoch == pending.epoch && received == began + 10)
        #expect(pending.received == began + 2 && pending.sequence == first.sequence + 1)
    }

    @Test(arguments: [true, false])
    func aChangedPixelFormatOrBufferSizeCannotBorrowThePublishedPixelProof(hasDamage: Bool) async throws {
        let (updates, events) = AsyncStream<WindowFrameStream.Update>.makeStream(bufferingPolicy: .bufferingNewest(1))
        defer { events.finish() }
        let output = WindowFrameStream.Output(events, width: 4, height: 4)
        var next = updates.makeAsyncIterator()
        output.receive(try sample(38), status: .started, now: 1)
        guard case let .frame(first)? = await next.next() else { Issue.record("Missing first pixels"); return }
        output.published(first)
        output.receive(try sample(38, pixelFormat: kCVPixelFormatType_32ARGB), status: .complete, now: 5, hasDamage: hasDamage)
        guard case let .frame(changed)? = await next.next() else { Issue.record("Different pixel interpretation was suppressed"); return }
        output.published(changed)
        output.receive(try sample(38, width: 8), status: .complete, now: 9, hasDamage: hasDamage)
        guard case .unavailable? = await next.next() else { Issue.record("An incompatible buffer must invalidate its epoch"); return }
        #expect(output.epoch != first.epoch)
        #expect(!output.receivedFirstFrame(by: 9))
        output.receive(try sample(38), status: .complete, now: 10, hasDamage: false)
        guard case let .frame(resumed)? = await next.next() else { Issue.record("Missing fresh baseline after invalidation"); return }
        #expect(resumed.epoch == output.epoch && resumed.sequence == 1)
    }

    @Test func budgetHandoffsServeNewCardsWithoutRepeatedlyPreemptingTheViewport() {
        #expect(DesktopWindowGallery.shouldYieldStream(serving: 0, waiting: 2, servingSince: 5, delivered: true, lastServedWaiting: 5, now: 5.1))
        #expect(!DesktopWindowGallery.shouldYieldStream(serving: 2, waiting: 0, servingSince: 5, delivered: true, lastServedWaiting: nil, now: 20))
        #expect(DesktopWindowGallery.shouldYieldStream(serving: 2, waiting: 2, servingSince: 5, delivered: true, lastServedWaiting: nil, now: 5.5))
        #expect(!DesktopWindowGallery.shouldYieldStream(serving: 2, waiting: 2, servingSince: 5, delivered: false, lastServedWaiting: nil, now: 6))
        #expect(DesktopWindowGallery.shouldYieldStream(serving: 2, waiting: 2, servingSince: 5, delivered: false, lastServedWaiting: nil, now: 8))
        #expect(!DesktopWindowGallery.shouldYieldStream(serving: 2, waiting: 2, servingSince: 5, delivered: true, lastServedWaiting: 4, now: 6))
        #expect(DesktopWindowGallery.shouldYieldStream(serving: 2, waiting: 2, servingSince: 5, delivered: true, lastServedWaiting: 4, now: 8))
    }

    @Test func fullscreenPicturesHaveNoOrdinaryInputAuthorityAndCannotCrossSpaces() throws {
        let fixture = DesktopGalleryTargetTests(), uuid = UUID()
        let rect = SurfaceRect(width: 900, height: 650)
        let window = WindowObservation(id: "normal-fullscreen-document", displayID: "display", bounds: rect,
            membership: .known(recordIDs: ["90"]), confidence: .unknown,
            metadata: .init(number: 213, pid: 71, launchMicroseconds: 99, element: nil, globalFrame: rect,
                frontToBack: 0, minimized: false, fullScreen: true, isOnscreen: true, onActiveDesktop: true,
                hasCatalogGeometry: true, overviewIsPresented: true, overviewOrdinaryRole: true,
                activeFullscreenSpaceID: "90"))
        var snapshot = fixture.sample([window])
        snapshot.scopes = [.init(id: "scope", displayID: "display", records: [.init(id: "90", isCurrent: true, fullscreenUUID: uuid)])]
        snapshot.native = .init(population: .workWindows, accessibility: .available, spaces: .observed, rows: [],
            windowLimitReached: false, beganUptime: 99, endedUptime: 100, catalogComplete: true)
        let preview = try #require(DesktopWindowTarget.preview(window, in: snapshot, now: fixture.time, uptime: 101))
        #expect(preview.present(in: snapshot, now: fixture.time, uptime: 101))
        #expect(DesktopWindowTarget(window, in: snapshot) == nil)
        #expect(DesktopWindowTarget.tilingCandidate(window, in: snapshot) == nil)
        snapshot.scopes = [.init(id: "scope", displayID: "display", records: [.init(id: "90", isCurrent: true, fullscreenUUID: UUID())])]
        #expect(!preview.present(in: snapshot, now: fixture.time, uptime: 101))
        snapshot.windows.removeAll()
        #expect(!preview.present(in: snapshot, now: fixture.time, uptime: 101))
    }
}
