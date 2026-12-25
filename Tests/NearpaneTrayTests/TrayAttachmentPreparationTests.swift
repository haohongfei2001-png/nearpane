import AppKit
import Foundation
import Testing
import RiftletCore
import RiftletAdapters
@testable import RiftletCapture
@testable import NearpaneTray

private actor SuspendedRestoreLocation: CaptureLocationProviding {
    let directory: URL
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    private(set) var waiting = false
    init(_ directory: URL) { self.directory = directory }
    func currentDirectory() async throws -> URL {
        if !released {
            waiting = true
            await withCheckedContinuation { continuation = $0 }
        }
        return directory
    }
    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
    func start(onChange: @escaping @Sendable () async -> Void) async throws {}
    func stop() async {}
}

@MainActor private final class PreparationReceiver: WebClickTargetPinning {
    private(set) var preparations = 0
    private(set) var retirements = 0
    func requestPreparation(program: WebPageProgram, invalidate: Bool, maintain: Bool) { preparations += 1 }
    func retirePreparation(program: WebPageProgram) { retirements += 1 }
    func stopPreparingForExit(program: WebPageProgram) {}
    func finishRetirementForExit() async {}
    func abandonFrozenTarget(_ target: TargetLease, program: WebPageProgram) {}
    func targetForClick(eventUptime: TimeInterval) throws -> TargetLease { throw CancellationError() }
    func execute(_ command: WebBridgeCommand, program: WebPageProgram) async throws -> Data {
        Issue.record("Permission preparation must not dispatch browser input")
        throw CancellationError()
    }
}

@MainActor @Suite(.serialized)
struct TrayAttachmentPreparationTests {
    @Test func disablingDuringSavedFolderRestoreCannotLeakAnActivationObserverIntoTheNextConnection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-restore-observer-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appendingPathComponent("library")
        let source = root.appendingPathComponent("screenshots")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        // CaptureService deliberately rejects simulation-mode QueueStores.
        // This temporary library uses real production storage semantics, while
        // the adapter below remains entirely synthetic and never dispatches input.
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        try await store.setCapturePaused(false)
        let authorized = try CaptureFolderConsent(selected: source)
        try authorized.save(in: library)
        let consentURL = CaptureFolderConsent.location(in: library)
        let originalConsent = try Data(contentsOf: consentURL)
        let location = SuspendedRestoreLocation(source)
        let notifications = NotificationCenter()
        let receiver = PreparationReceiver()
        var checks = 0
        var opens = 0
        let tray = TrayModule(productAttachments: true, activationNotifications: notifications) { changed, report in
            opens += 1
            let opened = TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(),
                captureEntry: true, pin: { throw CancellationError() }, permission: { ask, _ in
                    #expect(!ask)
                    checks += 1
                    return .granted
                }, notify: changed, report: report)
            // Exercise the still-supported preflight path without a browser,
            // TCC access or real attachment. Ordinary native clicks keep their
            // separate no-preflight behavior in the existing tests.
            opened.webAdapter = WebAttachmentAdapter(mediaDirectory: library.appendingPathComponent("media"),
                executor: receiver, program: .init(sourceID: "restore-observer", functionSource: "function(){}"),
                mode: .syntheticDevelopment)
            return opened
        }
        tray.captureLocation = { location }
        try tray.start()
        let deadline = ContinuousClock.now + .seconds(3)
        while !(await location.waiting), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let entered = await location.waiting
        if !entered {
            tray.stop()
            await location.release()
            await tray.finishStopping()
        }
        try #require(entered)
        // Stop precisely between admitting the saved folder and returning to
        // openConnection. With the old implementation the late continuation
        // subscribed after disconnect had already removed its observer.
        let firstChecks = checks // The initial warehouse refresh may prepare before folder restoration.
        tray.stop()
        await location.release()
        await tray.finishStopping()
        #expect(!tray.active && !tray.connected && !tray.collectionEnabled && checks == firstChecks)
        #expect(try Data(contentsOf: consentURL) == originalConsent)

        try tray.start()
        let restarted = ContinuousClock.now + .seconds(3)
        while (!tray.collectionEnabled || checks == firstChecks), ContinuousClock.now < restarted {
            try await Task.sleep(for: .milliseconds(10))
        }
        let active = tray.active, connected = tray.connected, collecting = tray.collectionEnabled
        let restoredSource = tray.collectionSourceDirectory
        let matchesSource = restoredSource.map { authorized.resolves($0) } == true
        let openCount = opens, checkCount = checks
        let connectionIssue = tray.issue ?? "无"
        #expect(active, "The second explicit start must be active")
        #expect(connected, "The second library must connect: \(connectionIssue)")
        #expect(collecting, "Actual saved-folder collection must resume: \(connectionIssue)")
        #expect(matchesSource, "The restored collector must use exactly the authorized directory identity")
        #expect(openCount == 2, "There must be one distinct owner per enabled lifetime")
        #expect(checkCount > firstChecks, "The new connection must carry out normal preparation")
        let ready = active && connected && collecting && matchesSource &&
            openCount == 2 && checkCount > firstChecks
        if !ready { tray.stop(); await tray.finishStopping() }
        try #require(ready, "The reopened real collector and preparation must both be operational")
        // Drain initial preparation before posting exactly one isolated event.
        try await Task.sleep(for: .milliseconds(80))
        let before = checks
        notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        let delivered = ContinuousClock.now + .seconds(3)
        while checks == before, ContinuousClock.now < delivered {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(80))
        #expect(checks == before + 1, "Only the current connection owns a browser activation")
        #expect(try Data(contentsOf: consentURL) == originalConsent)
        tray.stop(); await tray.finishStopping()
        let stoppedChecks = checks
        notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        try await Task.sleep(for: .milliseconds(80))
        #expect(checks == stoppedChecks && !tray.active && !tray.collectionEnabled)
    }

    @Test(arguments: [AutomationPermissionState.granted, .denied])
    func anOlderPermissionReplyCannotRetireTheNewlyPreparedDraft(oldReply: AutomationPermissionState) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-preparation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let receiver = PreparationReceiver()
        let web = WebAttachmentAdapter(mediaDirectory: root.appendingPathComponent("media"), executor: receiver,
            program: .init(sourceID: "preparation-race", functionSource: "function(){}"), mode: .syntheticDevelopment)
        var owner: TrayOwner?
        var replies: [Int: CheckedContinuation<AutomationPermissionState, Never>] = [:]
        var checkCount = 0
        let started = AsyncStream<Int>.makeStream()
        let tray = TrayModule(productAttachments: true, activationNotifications: NotificationCenter()) { changed, report in
            let opened = TrayOwner(store: store, root: root, adapter: UnavailableAdapter(), policy: .init(),
                captureEntry: true, pin: { throw CancellationError() }, permission: { ask, _ in
                    #expect(!ask)
                    checkCount += 1
                    let id = checkCount
                    return await withCheckedContinuation { replies[id] = $0; started.continuation.yield(id) }
                }, notify: changed, report: report)
            owner = opened
            return opened
        }
        try tray.start(); await tray.connect()
        // Attach the probe after ordinary connection, so these are exactly the
        // two overlapping activation/hover requests under examination.
        let opened = try #require(owner)
        opened.webAdapter = web
        var requests = started.stream.makeAsyncIterator()
        let older = try #require(tray.prepareAttachments())
        let firstStarted = await requests.next()
        let first = try #require(firstStarted)
        let newer = try #require(tray.prepareAttachments())
        let secondStarted = await requests.next()
        let second = try #require(secondStarted)
        let secondReply = replies.removeValue(forKey: second)
        try #require(secondReply).resume(returning: .granted)
        await newer.value
        #expect(tray.mayAttach && receiver.preparations == 1 && receiver.retirements == 0)
        let firstReply = replies.removeValue(forKey: first)
        try #require(firstReply).resume(returning: oldReply)
        await older.value
        #expect(tray.mayAttach && receiver.preparations == 1 && receiver.retirements == 0)

        // A current, genuine denial still retires the target and blocks input.
        let revoked = try #require(tray.prepareAttachments())
        let thirdStarted = await requests.next()
        let third = try #require(thirdStarted)
        let thirdReply = replies.removeValue(forKey: third)
        try #require(thirdReply).resume(returning: .denied)
        await revoked.value
        #expect(!tray.mayAttach && receiver.preparations == 1 && receiver.retirements == 1)
        tray.stop(); await tray.finishStopping()
    }
}
