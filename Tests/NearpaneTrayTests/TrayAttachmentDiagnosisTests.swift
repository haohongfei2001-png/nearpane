import AppKit
import Foundation
import Testing
import RiftletCore
import RiftletAdapters
@testable import NearpaneTray

@MainActor private final class AttachmentDiagnosisProbe {
    var immediateResult: ChromeSetupConnectionProbe.Result?
    private(set) var calls = 0
    private var pending: [CheckedContinuation<ChromeSetupConnectionProbe.Result, Never>] = []

    func run() async -> ChromeSetupConnectionProbe.Result {
        calls += 1
        if let immediateResult { return immediateResult }
        return await withCheckedContinuation { pending.append($0) }
    }

    func complete(_ result: ChromeSetupConnectionProbe.Result) {
        immediateResult = result
        let replies = pending
        pending.removeAll()
        for reply in replies { reply.resume(returning: result) }
    }
}

private actor AttachmentDiagnosisTransport: AttachmentAdapter {
    nonisolated let id = "simulation"
    let target = TargetLease(adapterID: "simulation", surface: .simulation, applicationID: "fixture",
        sessionID: "diagnosis", windowID: "1", documentID: "one", composerID: "one", draftGeneration: "1")
    private(set) var appends = 0
    func captureTarget() async throws -> TargetLease { target }
    func validate(_ value: TargetLease) async throws -> Bool { value == target }
    func append(_ request: TransferRequest) async throws -> TransferReceipt {
        appends += 1
        return receipt(request)
    }
    func reconcile(_ request: TransferRequest) async throws -> TransferReceipt { receipt(request) }
    private func receipt(_ request: TransferRequest) -> TransferReceipt {
        .init(operationID: request.operation.id, assetID: request.asset.id, attempt: request.operation.attempt,
            assetSHA256: request.asset.sha256, target: request.operation.target, outcome: .verifiedReady,
            profileID: "simulation-v1", attachmentID: request.operation.id.uuidString,
            positiveReady: true, belongsToOriginalDraft: true, hasError: false, isUploading: false, safeToRetry: false)
    }
}

@MainActor private final class AttachmentDiagnosisInput {
    let probe = AttachmentDiagnosisProbe()
    var hasTarget = false
    var pinFailure: Error?
    var pins = 0
    var probeBindings = 0
}

@MainActor private struct AttachmentDiagnosisFixture {
    let root: URL
    let store: QueueStore
    let tray: TrayModule
    let input: AttachmentDiagnosisInput
    let transport: AttachmentDiagnosisTransport
    let imageID: UUID

    init(browser: AttachmentBrowser, resolveOnClick: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Nearpane-diagnosis-" + UUID().uuidString)
        let store = try QueueStore(databaseURL: root.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let input = AttachmentDiagnosisInput()
        let transport = AttachmentDiagnosisTransport()
        let image = ImportedAsset(sourceKey: "diagnosis", fileName: "one.png", sha256: String(repeating: "a", count: 64),
            byteCount: 7, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        _ = try await store.importAsset(image)
        let media = root.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: media.appendingPathComponent(image.fileName))
        let tray = TrayModule(productAttachments: true, activationNotifications: NotificationCenter()) { changed, report in
            let owner = TrayOwner(store: store, root: root, adapter: transport, policy: .init(), captureEntry: true,
                pin: {
                    input.pins += 1
                    if let error = input.pinFailure { throw error }
                    guard input.hasTarget else {
                        throw RiftletError.adapterUnavailable("No verified target existed at selection; image retained")
                    }
                    return Task { try await transport.captureTarget() }
                }, permission: { _, _ in .granted }, notify: changed, report: report)
            owner.resolvesAttachmentTargetsOnClick = resolveOnClick
            owner.attachmentFailureProbe = {
                input.probeBindings += 1
                return .init(browser: browser, run: { await input.probe.run() })
            }
            return owner
        }
        self.root = root; self.store = store; self.tray = tray; self.input = input
        self.transport = transport; self.imageID = image.id
        try tray.start()
        await tray.connect()
    }

    func row() throws -> AssetRecord {
        try #require(tray.warehouseRows.first { $0.id == imageID })
    }

    func close() async {
        let diagnosis = tray.attachmentDiagnosisTask
        input.probe.complete(.unavailable)
        tray.stop()
        await diagnosis?.value
        await tray.finishStopping()
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor @Suite(.serialized)
struct TrayAttachmentDiagnosisTests {
    private func withFixture(browser: AttachmentBrowser = .chrome, resolveOnClick: Bool = false,
                             _ test: (AttachmentDiagnosisFixture) async throws -> Void) async throws {
        let fixture = try await AttachmentDiagnosisFixture(browser: browser, resolveOnClick: resolveOnClick)
        do { try await test(fixture) }
        catch { await fixture.close(); throw error }
        await fixture.close()
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition(), "The asynchronous diagnosis must make progress without waiting for its reply")
    }

    @Test(arguments: [false, true])
    func mouseDownAndCanceledDragDoNotReadBrowserSettings(hasTarget: Bool) async throws {
        try await withFixture { fixture in
            fixture.input.hasTarget = hasTarget
            #expect(fixture.input.pins == 0 && fixture.input.probe.calls == 0)
            let row = try fixture.row()
            let press = try #require(fixture.tray.beginPress(row))
            #expect(fixture.input.probeBindings == 1 && fixture.input.probe.calls == 0)
            fixture.tray.cancelPress(press)
            // A delayed mouse-up after the drag must not turn cancellation into
            // an attachment failure or a permission read.
            await fixture.tray.finishPress(press)
            #expect(fixture.input.probe.calls == 0 && fixture.tray.attachmentDiagnosisTask == nil)
            #expect(await !fixture.tray.updateRequiresTrayToFinish(), "A canceled drag must not keep updates waiting")
            #expect(fixture.tray.visibleIDs == [fixture.imageID])
            #expect(await fixture.transport.appends == 0)
        }
    }

    private final class DragSource: ThumbnailHit.HitView {
        var launches = 0
        override func startDragging(_ item: NSDraggingItem, event: NSEvent) { launches += 1 }
    }

    @Test(arguments: ["denied", "revoked", "noBrowser", "script"])
    func attachmentErrorsWaitForAnInsideReleaseAndNeverInterruptDragging(reason: String) async throws {
        _ = NSApplication.shared
        try await withFixture(resolveOnClick: true) { fixture in
            let tray = fixture.tray
            let row = try fixture.row()
            let denied = reason == "denied" || reason == "revoked"
            switch reason {
            case "denied": fixture.input.pinFailure = WebAdapterError.nativeEventFailed(-1743)
            case "revoked": fixture.input.pinFailure = DraftAutomationUnavailable(state: .denied)
            case "script": fixture.input.pinFailure = WebAdapterError.nativeEventFailed(12)
            default: fixture.input.pinFailure = WebAdapterError.browserNotFrontmost
            }
            var guides = 0
            tray.attachmentPermissionRequired = { guides += 1 }
            fixture.input.probe.immediateResult = .permissionDenied
            let window = NSWindow(contentRect: NSRect(x: 10_000, y: 10_000, width: 140, height: 60),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let source = DragSource(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
            window.contentView?.addSubview(source)
            window.orderFront(nil)
            defer {
                source.abort(); source.cancelOriginalPreparation(); _ = source.finishDrag([])
                window.close()
            }
            source.configure(row: row, module: tray)
            source.mouseButtonIsDown = { true }
            source.mouseReleaseCount = { 1 }
            source.originalPrepared(fixture.root.appendingPathComponent("media/one.png"))
            @MainActor func send(_ type: NSEvent.EventType, x: CGFloat = 15) throws {
                let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                NSApp.sendEvent(event)
            }
            try send(.leftMouseDown)
            try #require(source.held != nil && tray.pointer.isHolding)
            #expect(guides == 0 && tray.boardFeedback == nil && tray.feedbackHeight == 0)
            try send(.leftMouseDragged, x: 45)
            try #require(source.launches == 1 && tray.dragOriginalInUse(row.id))
            _ = source.finishDrag([])
            try send(.leftMouseUp, x: 45)
            try send(.leftMouseDown)
            try send(.leftMouseUp, x: 120)
            #expect(!tray.dragOriginalInUse(row.id) && !tray.pointer.isHolding)
            #expect(guides == 0 && tray.boardFeedback == nil && fixture.input.probe.calls == 0)
            #expect(await !tray.updateRequiresTrayToFinish())

            try send(.leftMouseDown)
            #expect(guides == 0 && tray.boardFeedback == nil)
            try send(.leftMouseUp)
            try await waitUntil { tray.boardFeedback != nil }
            await tray.attachmentDiagnosisTask?.value
            let message = try #require(tray.boardFeedback)
            #expect(message.contains(denied ? "自动化" : (reason == "script" ? "JavaScript" : "草稿")))
            #expect((tray.boardFeedbackRecovery == .attachmentPermission) == denied)
            #expect(guides == (denied ? 1 : 0))
            #expect(fixture.input.probeBindings == 0 && fixture.input.probe.calls == 0)
            #expect(await fixture.transport.appends == 0)
            #expect(try await fixture.store.asset(id: row.id)?.visibility == .visible)
        }
    }

    @Test func failedClickReturnsWhileTheReadOnlyDiagnosticIsStillPending() async throws {
        try await withFixture { fixture in
            let row = try fixture.row()
            let press = try #require(fixture.tray.beginPress(row))
            #expect(fixture.input.probe.calls == 0)
            var finished = false
            let finishing = Task { await fixture.tray.finishPress(press); finished = true }
            defer { finishing.cancel() }
            try await waitUntil { fixture.input.probe.calls == 1 && finished }
            await finishing.value
            let diagnosis = try #require(fixture.tray.attachmentDiagnosisTask)
            #expect(fixture.tray.issue?.contains("原位") == true)
            #expect(await fixture.transport.appends == 0)
            let retained = try #require(try await fixture.store.asset(id: fixture.imageID))
            #expect(retained.visibility == .visible && retained.activeOperationID == nil)
            #expect(fixture.tray.visibleIDs.contains(fixture.imageID))
            #expect(retained.image.importedAt == row.image.importedAt)
            fixture.input.probe.complete(.javaScriptDisabled)
            await diagnosis.value
            #expect(fixture.tray.issue?.contains("Chrome") == true)
            #expect(fixture.tray.issue?.contains("JavaScript") == true)
            #expect(fixture.tray.issue?.contains("原图已保留") == true)
        }
    }

    @Test(arguments: [ChromeSetupConnectionProbe.Result.javaScriptDisabled, .permissionDenied, .permissionNotRequested],
          [AttachmentBrowser.chrome, .edge])
    func confirmedReasonsIdentifyTheBrowserAndTheRecovery(result: ChromeSetupConnectionProbe.Result,
                                                        browser: AttachmentBrowser) async throws {
        try await withFixture(browser: browser) { fixture in
            var permissionGuides = 0
            fixture.tray.attachmentPermissionRequired = { permissionGuides += 1 }
            fixture.input.probe.immediateResult = result
            let row = try fixture.row()
            let press = try #require(fixture.tray.beginPress(row))
            await fixture.tray.finishPress(press)
            let diagnosis = try #require(fixture.tray.attachmentDiagnosisTask)
            await diagnosis.value
            let message = try #require(fixture.tray.issue)
            #expect(message.contains(browser == .chrome ? "Chrome" : "Edge"))
            #expect(!message.contains(browser == .chrome ? "Edge" : "Chrome"))
            switch result {
            case .javaScriptDisabled: #expect(message.contains("JavaScript") && message.contains("查看 → 开发者"))
            case .permissionDenied:
                #expect(message.contains("隐私与安全性 → 自动化"))
                #expect(fixture.tray.boardFeedbackRecovery == .attachmentPermission)
                #expect(permissionGuides == 1)
                await fixture.tray.recoverFromBoardFeedback(.attachmentPermission)
                #expect(permissionGuides == 2)
            case .permissionNotRequested: #expect(message.contains("macOS 提示") && message.contains("授权"))
            default: Issue.record("The fixture must provide a confirmed permission failure")
            }
            #expect(message.contains("原图已保留"))
            #expect(fixture.input.probe.calls == 1 && fixture.tray.boardFeedback == message)
            #expect(await fixture.transport.appends == 0)
        }
    }

    @Test(arguments: [ChromeSetupConnectionProbe.Result.ready, .noWindow, .unavailable])
    func inconclusiveReadsPreserveTheOriginalFailure(result: ChromeSetupConnectionProbe.Result) async throws {
        try await withFixture { fixture in
            let row = try fixture.row()
            let press = try #require(fixture.tray.beginPress(row))
            await fixture.tray.finishPress(press)
            try await waitUntil { fixture.input.probe.calls == 1 }
            let original = try #require(fixture.tray.issue)
            let diagnosis = try #require(fixture.tray.attachmentDiagnosisTask)
            fixture.input.probe.complete(result)
            await diagnosis.value
            #expect(fixture.tray.issue == original && fixture.tray.boardFeedback == original)
            #expect(!original.contains("JavaScript") && !original.contains("隐私与安全性"))
        }
    }

    @Test func aLateReplyCannotReplaceTheNextSuccessfulAttachment() async throws {
        try await withFixture { fixture in
            let firstRow = try fixture.row()
            let first = try #require(fixture.tray.beginPress(firstRow))
            await fixture.tray.finishPress(first)
            try await waitUntil { fixture.input.probe.calls == 1 }
            let oldDiagnosis = try #require(fixture.tray.attachmentDiagnosisTask)

            fixture.input.hasTarget = true
            let nextRow = try fixture.row()
            let next = try #require(fixture.tray.beginPress(nextRow))
            #expect(oldDiagnosis.isCancelled)
            await fixture.tray.finishPress(next)
            let feedback = try #require(fixture.tray.attachmentFeedback)
            #expect(feedback.contains("已附加到草稿"))
            #expect(fixture.tray.boardFeedback == nil && fixture.tray.feedbackHeight == 0)
            #expect(await fixture.transport.appends == 1)
            fixture.input.probe.complete(.javaScriptDisabled)
            await oldDiagnosis.value
            #expect(fixture.tray.attachmentFeedback == feedback && fixture.tray.boardFeedback == nil)
            #expect(fixture.input.probe.calls == 1, "Successful attachment must not run its captured diagnostic")
        }
    }

    @Test func stoppingDoesNotWaitForOrPublishAnOutstandingDiagnosis() async throws {
        try await withFixture { fixture in
            let row = try fixture.row()
            let press = try #require(fixture.tray.beginPress(row))
            await fixture.tray.finishPress(press)
            try await waitUntil { fixture.input.probe.calls == 1 }
            let diagnosis = try #require(fixture.tray.attachmentDiagnosisTask)
            fixture.tray.stop()
            var stopped = false
            let stopping = Task { await fixture.tray.finishStopping(); stopped = true }
            defer { stopping.cancel() }
            try await waitUntil { stopped }
            await stopping.value
            #expect(diagnosis.isCancelled && !fixture.tray.active && !fixture.tray.connected)
            fixture.input.probe.complete(.permissionDenied)
            await diagnosis.value
            #expect(fixture.tray.boardFeedback == nil && fixture.tray.issue == nil)
        }
    }
}
