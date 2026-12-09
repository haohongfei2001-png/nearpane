import Foundation
import os
import Testing
import NearpaneCore
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct CurrentDesktopReadContinuityTests {
    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func aMissingOrSlowReadPreservesOnlyIdentityUntilFreshEvidenceReturns(slow: Bool) async throws {
        let fixture = StageHostGroupProjectionTests()
        let window = visibleWindow(fixture)
        let phase = OSAllocatedUnfairLock(initialState: 0)
        let (samples, sampled) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let feed = CurrentDesktopWindows(read: { request in
            let step = phase.withLock { $0 }
            if step == 1 && !slow { throw CocoaError(.fileReadUnknown) }
            var sample = await fixture.snapshot([window], request: request, accessibility: .available)
            if step == 1 {
                let native = try #require(sample.native)
                // The observed failure took 3.346 seconds inside the native read;
                // reproduce that invalid duration without sleeping or changing TTLs.
                sample.native = .init(population: native.population, accessibility: native.accessibility,
                    spaces: native.spaces, rows: native.rows, windowLimitReached: false,
                    beganUptime: native.beganUptime - 4, endedUptime: native.endedUptime,
                    stageManagerEnabled: false, catalogComplete: native.catalogComplete)
            }
            return sample
        }, sessionAvailable: { true }, fingerprint: { 0 })
        feed.didSample = { sampled.yield(()) }
        feed.observe(true)
        defer { feed.observe(false); sampled.finish() }
        func wait(_ ready: () -> Bool) async throws {
            if ready() { return }
            for await _ in samples { if ready() { return } }
            try #require(ready())
        }
        try await wait { feed.snapshot?.windows == [window] }
        let first = try #require(feed.snapshot)
        let target = try #require(DesktopWindowTarget.preview(window, in: first))
        let appearance = try #require(feed.lifetime(of: target.key))
        phase.withLock { $0 = 1 }; feed.changed()
        try await wait { feed.revision > first.revision && feed.snapshot == nil && feed.managementSnapshot == nil }
        let failedRevision = feed.revision
        #expect(feed.lifetime(of: target.key) == appearance)
        #expect(!target.present(in: feed.snapshot))
        #expect(feed.managementSnapshot == nil)
        phase.withLock { $0 = 2 }; feed.changed()
        try await wait { (feed.snapshot?.revision ?? 0) > failedRevision }
        #expect(feed.snapshot?.windows == [window])
        #expect(feed.lifetime(of: target.key) == appearance)
        #expect(target.present(in: feed.snapshot))
        #expect(feed.managementSnapshot == feed.snapshot)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["absent", "pid", "birth", "number", "session", "epoch", "unavailable"])
    func confirmedLossOrIdentityChangeRetiresTheOriginalAppearance(_ change: String) async throws {
        let fixture = StageHostGroupProjectionTests()
        let original = visibleWindow(fixture)
        let metadata = try #require(original.metadata)
        let changedMetadata = ObservedWindowMetadata(number: change == "number" ? 18 : metadata.number,
            pid: change == "pid" ? metadata.pid + 1 : metadata.pid,
            launchMicroseconds: change == "birth" ? 3500 : metadata.launchMicroseconds,
            element: nil, globalFrame: metadata.globalFrame, frontToBack: metadata.frontToBack,
            minimized: false, fullScreen: false, isOnscreen: true, onActiveDesktop: true,
            overviewSpaceID: metadata.overviewSpaceID, overviewOrdinaryRole: true)
        let changedWindow = WindowObservation(id: change == "number" ? "18" : original.id,
            displayID: original.displayID, bounds: original.bounds, membership: original.membership,
            confidence: original.confidence, metadata: changedMetadata)
        let phase = OSAllocatedUnfairLock(initialState: 0)
        var available = true
        let (samples, sampled) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let feed = CurrentDesktopWindows(read: { request in
            let step = phase.withLock { $0 }
            let windows = step == 1 ? (change == "absent" ? [] : [changedWindow]) : [original]
            var sample = await fixture.snapshot(windows, request: request, accessibility: .available)
            if step == 1 && change == "session" { sample.sessionID = UUID() }
            return sample
        }, sessionAvailable: { available }, fingerprint: { 0 })
        feed.didSample = { sampled.yield(()) }
        feed.observe(true)
        defer { feed.observe(false); sampled.finish() }
        func wait(_ ready: () -> Bool) async throws {
            if ready() { return }
            for await _ in samples { if ready() { return } }
            try #require(ready())
        }
        try await wait { feed.snapshot?.windows == [original] }
        let key = try #require(DesktopWindowKey(original))
        let appearance = try #require(feed.lifetime(of: key))
        let initialRevision = feed.revision
        phase.withLock { $0 = 1 }
        if change == "epoch" {
            feed.invalidate()
            #expect(feed.snapshot == nil && feed.managementSnapshot == nil)
            #expect(feed.lifetime(of: key) == nil)
        } else {
            if change == "unavailable" { available = false }
            feed.changed()
            try await wait {
                (change == "unavailable" || feed.revision > initialRevision) && feed.lifetime(of: key) == nil
            }
            if change == "session" || change == "unavailable" {
                #expect(feed.managementSnapshot == nil)
            }
        }
        let changedRevision = feed.revision
        phase.withLock { $0 = 2 }; available = true; feed.changed()
        try await wait { (feed.snapshot?.revision ?? 0) > changedRevision && feed.snapshot?.windows == [original] }
        #expect(feed.lifetime(of: key) != nil && feed.lifetime(of: key) != appearance)
    }

    private func visibleWindow(_ fixture: StageHostGroupProjectionTests) -> WindowObservation {
        var row = fixture.window(17)
        row.metadata?.overviewOrdinaryRole = true
        row.metadata?.minimized = false
        return row
    }
}
