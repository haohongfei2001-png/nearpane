import AppKit
import Foundation
import Testing
import RiftletCore
import RiftletAdapters
@testable import NearpaneTray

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
