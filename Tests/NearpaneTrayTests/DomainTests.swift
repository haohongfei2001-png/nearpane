import CryptoKit
import CSQLite
import Foundation
import Carbon
import AppKit
import Testing
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import RiftletCore
@testable import RiftletCapture
@testable import NearpaneTray

private func root() -> URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(ProcessInfo.processInfo.environment["NEARPANE_TEST_DIRECTORY"] ?? ".build/test-data").appendingPathComponent("tray-" + UUID().uuidString, isDirectory: true)
}

private func makePNG(_ original: URL) throws {
    let ctx = try #require(CGContext(data: nil, width: 40, height: 17, bitsPerComponent: 8, bytesPerRow: 0,
                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.setFillColor(CGColor(gray: 0.4, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 17))
    let writer = try #require(CGImageDestinationCreateWithURL(original as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(writer, try #require(ctx.makeImage()), nil)
    try #require(CGImageDestinationFinalize(writer))
}

private actor Location: CaptureLocationProviding {
    var url: URL
    private var changed: (@Sendable () async -> Void)?
    private(set) var starts = 0
    private(set) var stops = 0
    private var readDenied = false
    init(_ url: URL) { self.url = url }
    func currentDirectory() async throws -> URL {
        guard !readDenied else { throw CocoaError(.fileReadNoPermission) }
        return url
    }
    func denyRead() { readDenied = true }
    func start(onChange: @escaping @Sendable () async -> Void) async throws { starts += 1; changed = onChange }
    func stop() async { stops += 1; changed = nil }
    func update(_ next: URL) async { url = next; await changed?() }
}

private actor Transport: AttachmentAdapter {
    nonisolated let id = "simulation"
    let target = TargetLease(adapterID: "simulation", surface: .simulation, applicationID: "fixture",
                             sessionID: "test", windowID: "1", documentID: "one", composerID: "one", draftGeneration: "1")
    var accepted = true
    var outcome: ReceiptOutcome = .unknown
    var appends = 0
    var observations = 0
    func configure(_ state: ReceiptOutcome, valid: Bool = true) { outcome = state; accepted = valid }
    func captureTarget() async throws -> TargetLease { target }
    func validate(_ value: TargetLease) async throws -> Bool { accepted && value == target }
    func append(_ request: TransferRequest) async throws -> TransferReceipt {
        appends += 1; return receipt(request)
    }
    func reconcile(_ request: TransferRequest) async throws -> TransferReceipt {
        observations += 1; return receipt(request)
    }
    private func receipt(_ r: TransferRequest) -> TransferReceipt {
        .init(operationID: r.operation.id, assetID: r.asset.id, attempt: r.operation.attempt, assetSHA256: r.asset.sha256,
              target: r.operation.target, outcome: outcome, profileID: "simulation-v1", attachmentID: r.operation.id.uuidString,
              positiveReady: outcome == .verifiedReady, belongsToOriginalDraft: true, hasError: outcome == .definitiveFailure,
              isUploading: outcome == .uploadStarted, safeToRetry: outcome == .definitiveFailure,
              uploadStartEvidence: outcome == .uploadStarted ? .init(profileID: "simulation-upload-start-v1",
                  signal: .correlatedProgress, evidenceID: "fixture-start", inputCount: 1) : nil)
    }
}

/// Exercise the ordinary browser's independent input boundary without issuing
/// native events. The receipt can be uncertain after the one input returned.
private struct OrdinaryFileInput: IndependentFileInputAdapter {
    let transport: Transport
    let id = "simulation"
    func captureTarget() async throws -> TargetLease { try await transport.captureTarget() }
    func validate(_ target: TargetLease) async throws -> Bool { try await transport.validate(target) }
    func append(_ request: TransferRequest) async throws -> TransferReceipt { try await transport.append(request) }
    func reconcile(_ request: TransferRequest) async throws -> TransferReceipt { try await transport.reconcile(request) }
    func append(_ request: TransferRequest,
                onInputConfirmed: @escaping @Sendable (TransferReceipt) async -> Void) async throws -> TransferReceipt {
        try await append(request)
    }
    func append(_ request: TransferRequest,
                onInputExecutionReturned: @escaping @Sendable () async -> Void) async throws -> TransferReceipt {
        let receipt = try await append(request)
        await onInputExecutionReturned()
        return receipt
    }
}

/// The browser adapter returns from the click before its bounded observation completes.
private actor GatedFileInput: IndependentFileInputAdapter {
    nonisolated let id = "simulation"
    let target = TargetLease(adapterID: "simulation", surface: .simulation, applicationID: "fixture",
                             sessionID: "test", windowID: "1", documentID: "one", composerID: "one", draftGeneration: "1")
    private(set) var attempts = 0
    private(set) var waiting = false
    private var finish: CheckedContinuation<Void, Never>?
    func captureTarget() async throws -> TargetLease { target }
    func validate(_ value: TargetLease) async throws -> Bool { value == target }
    func append(_ request: TransferRequest) async throws -> TransferReceipt { throw LibraryError.incompatible }
    func append(_ request: TransferRequest, onInputConfirmed: @escaping @Sendable (TransferReceipt) async -> Void)
        async throws -> TransferReceipt { throw LibraryError.incompatible }
    func append(_ request: TransferRequest, onInputExecutionReturned: @escaping @Sendable () async -> Void)
        async throws -> TransferReceipt {
        attempts += 1
        await onInputExecutionReturned()
        waiting = true
        await withCheckedContinuation { finish = $0 }
        return try await reconcile(request)
    }
    func release() { finish?.resume(); finish = nil }
    func reconcile(_ request: TransferRequest) async throws -> TransferReceipt {
        .init(operationID: request.operation.id, assetID: request.asset.id, attempt: request.operation.attempt,
              assetSHA256: request.asset.sha256, target: request.operation.target, outcome: .unknown, profileID: "simulation-v1")
    }
}

@MainActor private final class FeedbackCaptureEnvironment: InteractiveScreenshotPermissionChecking, InteractiveScreenshotCapturing {
    func hasAccess() -> Bool { true }
    func requestAccess() -> Bool { Issue.record("Feedback regression requested TCC"); return false }
    func capture(_ request: InteractiveScreenshotRequest, outputDirectory: URL) async throws -> InteractiveScreenshotFile {
        Issue.record("Feedback regression unexpectedly requested screen pixels")
        throw CancellationError()
    }
    func cancel() {}
}

private enum DelayedAttachmentFeedback: CaseIterable, Sendable {
    case target, receipt, targetFailure
}

@MainActor @Suite(.serialized)
struct TrayDomainTests {
    @Test func successfulDragIsACopyWithoutChangingVisibilityChronologyOrAttachments() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let now = Date()
        var originals = [String: Data]()
        for index in 0..<3 {
            let name = "drag-\(index).png", file = media.appendingPathComponent("drag-\(index).png")
            try makePNG(file)
            let bytes = try Data(contentsOf: file)
            originals[name] = bytes
            _ = try await store.importAsset(ImportedAsset(sourceKey: name, fileName: name,
                sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 17, mediaType: "image/png",
                capturedAt: now.addingTimeInterval(Double(index - 3)), firstSeenAt: now,
                importedAt: now, origin: .synthetic))
        }
        let adapter = Transport()
        let module = TrayModule { change, report in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                pin: { Issue.record("Dragging must not resolve an attachment target"); throw CancellationError() },
                permission: { _, _ in .denied }, notify: change, report: report)
        }
        try module.start()
        defer { module.stop() }
        await module.connect()
        let session = try #require(module.archiveSession)
        let before = try await store.assets(includeUsed: true)
        let dragged = try #require(module.rows.first)
        let replacement = try #require(module.rows.dropFirst().first)
        let motherOrder = module.warehouseRows.map(\.id)
        let view = ThumbnailHit.HitView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        view.module = module; view.row = dragged

        let rejectedOperations: [NSDragOperation] = [[], .move]
        for operation in rejectedOperations {
            view.activeDrag = (module, dragged, session)
            #expect(view.finishDrag(operation) == nil)
            let unchanged = try #require(try await store.asset(id: dragged.id))
            #expect(unchanged.visibility == .visible && unchanged.visibilityRevision == dragged.visibilityRevision)
            #expect(unchanged.lastInteractionAt == dragged.lastInteractionAt)
        }
        await module.finishDrag(dragged, session: UUID())
        #expect(try await store.asset(id: dragged.id)?.visibility == .visible)

        view.activeDrag = (module, dragged, session)
        view.row = replacement
        view.abort() // A completed system drag still refers to the original image.
        let completed = try #require(view.finishDrag(.copy))
        await completed.value
        #expect(view.finishDrag(.copy) == nil)
        let shelved = try #require(try await store.asset(id: dragged.id))
        #expect(shelved.visibility == .visible && shelved.visibilityRevision == dragged.visibilityRevision)
        #expect(shelved.status == .pending && shelved.activeOperationID == nil)
        #expect(module.rows.map(\.id) == motherOrder)
        #expect(module.warehouseRows.map(\.id) == motherOrder)
        #expect(try await store.asset(id: replacement.id)?.visibility == .visible)
        let after = try await store.assets(includeUsed: true)
        #expect(after.map(\.id) == before.map(\.id) && after.map(\.sequence) == before.map(\.sequence))
        for (original, retained) in zip(before, after) {
            #expect(retained.image.capturedAt == original.image.capturedAt && retained.image.firstSeenAt == original.image.firstSeenAt)
            #expect(retained.image.importedAt == original.image.importedAt && retained.image.sha256 == original.image.sha256)
            #expect(try Data(contentsOf: media.appendingPathComponent(retained.image.fileName)) == originals[retained.image.fileName])
        }
        #expect(try await store.historySnapshot().allSatisfy { $0.operation == nil })
        #expect(await adapter.appends == 0)
        #expect(await adapter.observations == 0)
        module.stop(); await module.finishStopping()
    }

    @Test func archiveGroupsByLocalCaptureDayAndKeepsQueueOrderWithinEachSection() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 2)))
        let midnight = calendar.startOfDay(for: now)
        let dates: [Date?] = [midnight, midnight.addingTimeInterval(-1), nil, midnight.addingTimeInterval(-90000)]
        for (i, capturedAt) in dates.enumerated() {
            let image = ImportedAsset(sourceKey: "group-\(i)", fileName: "group-\(i).png",
                sha256: String(repeating: "0", count: 64), byteCount: 3, pixelWidth: 4, pixelHeight: 2,
                mediaType: "image/png", capturedAt: capturedAt, firstSeenAt: now, origin: .synthetic)
            _ = try await store.importAsset(image)
        }
        let page = ScreenshotArchivePage(try await store.historySnapshot(), policy: .init(), mode: .simulation)
        let sections = page.dateSections(now: now, calendar: calendar)
        #expect(sections.map(\.period) == [.today, .yesterday, .earlier])
        #expect(sections.map { $0.entries.map { $0.record.image.sourceKey } } ==
                [["group-2", "group-0"], ["group-1"], ["group-3"]])
    }

    @Test func archiveReadsEveryCaptureInSourceOrderWithoutTouchingQueueOrDrafts() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let adapter = Transport()
        let module = TrayModule { change, report in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                      pin: { Issue.record("Archive browsing attempted target selection"); throw LibraryError.incompatible },
                      permission: { _,_ in .denied }, notify: change, report: report)
        }
        var captures: [ImportedAsset] = []
        let sameTime = Date(timeIntervalSince1970: 300)
        for i in 0..<(ScreenshotArchivePage.size + 2) {
            let image = ImportedAsset(sourceKey: "asset-\(i)", fileName: "asset-\(i).png",
                sha256: String(repeating: "f", count: 64), byteCount: 3, pixelWidth: 8, pixelHeight: 8,
                mediaType: "image/png", firstSeenAt: sameTime, origin: .synthetic)
            _ = try await store.importAsset(image)
            captures.append(image)
        }
        let removed = try #require(captures.last)
        try await store.removeFromQueue(removed.id)
        let unresolved = captures[captures.count - 2]
        let operation = try await store.prepare(assetID: unresolved.id, target: adapter.captureTarget())
        try await store.markDispatchIntent(operation.id)
        try await store.markUnknown(operation.id, reason: "Synthetic unknown")
        try module.start()
        await module.connect()
        let session = try #require(module.archiveSession)
        let visible = module.visibleIDs
        let first = try await module.archivePage(offset: 0, session: session)
        let rest = try await module.archivePage(offset: ScreenshotArchivePage.size, session: session)
        let entries = first.entries + rest.entries

        #expect(first.hasOlder && !rest.hasOlder)
        #expect(entries.map(\.id) == captures.reversed().map(\.id))
        #expect(entries.first?.record.visibility == .removed)
        #expect(entries.first?.attachment == nil)
        #expect(entries[1].attachment == "结果待核对")
        #expect(try await store.operation(id: operation.id)?.phase == .unknown)
        #expect(!visible.contains(removed.id) && visible == module.visibleIDs)
        #expect(await adapter.appends == 0)
        #expect(await adapter.observations == 0)
        module.disconnect()
        await #expect(throws: CancellationError.self) { try await module.archivePage(offset: 0, session: session) }
        await module.connect()
        #expect(module.archiveSession != session)
        await #expect(throws: CancellationError.self) { try await module.archivePage(offset: 0, session: session) }
        module.stop()
        await module.finishStopping()
    }

    @Test func disabledScreenshotLibraryReadsCopiesAndDragsWithoutStartingServices() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let url = media.appendingPathComponent("saved.png")
        try makePNG(url)
        let data = try Data(contentsOf: url)
        let image = ImportedAsset(sourceKey: "saved", fileName: url.lastPathComponent,
            sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(data.count), pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        _ = try await store.importAsset(image)
        let adapter = Transport()
        var openings = 0
        let module = TrayModule { change, report in
            openings += 1
            return TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                pin: { Issue.record("Passive library attempted browser input"); throw LibraryError.incompatible },
                permission: { _, _ in Issue.record("Passive library requested a permission"); return .denied },
                notify: change, report: report)
        }
        await module.openArchive()
        let session = try #require(module.archiveSession)
        #expect(!module.active && !module.connected && !module.collectionEnabled)
        #expect(try await module.archivePage(offset: 0, session: session).entries.map(\.id) == [image.id])
        let clipboard = NSPasteboard(name: .init("nearpane-library-test-" + UUID().uuidString))
        defer { clipboard.releaseGlobally() }
        #expect(await module.copyArchiveImage(image, session: session, pasteboard: clipboard))
        #expect(clipboard.canReadObject(forClasses: [NSImage.self], options: nil))
        let provider = module.archiveDragProvider(image, session: session)
        #expect(provider.registeredTypeIdentifiers.contains(UTType.png.identifier))
        let dragged: Data? = await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { bytes, _ in
                continuation.resume(returning: bytes)
            }
        }
        let bitmap = try #require(dragged.flatMap { NSBitmapImageRep(data: $0) })
        #expect(bitmap.pixelsWide == 40 && bitmap.pixelsHigh == 17)
        #expect(await adapter.appends == 0)
        #expect(await adapter.observations == 0)
        module.closeArchive()
        await module.finishStopping()
        #expect(module.archiveSession == nil)
        await #expect(throws: CancellationError.self) { try await module.archivePage(offset: 0, session: session) }
        try module.start()
        await module.connect()
        #expect(openings == 2 && module.connected)
        module.stop(); await module.finishStopping()
    }

    @Test func expiredUnknownArchiveRecoveryRequiresConfirmationAndDoesNotReplayInput() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let imported = Date(timeIntervalSince1970: 1_800_000_000)
        let image = try restorationFixture(root: dir, key: "expired-recovery", imported: imported)
        let record = try await store.importAsset(image)
        let target = TargetLease(adapterID: "chatgpt-web", surface: .webChat, applicationID: "com.google.Chrome",
            sessionID: "recovery-fixture", windowID: "1", tabID: "2", documentID: "doc", composerID: "editor",
            draftGeneration: "draft", clickBindingID: UUID())
        let operation = try await store.prepare(assetID: image.id, target: target)
        // Exercise the real independent-input journal and unknown state, not a
        // synthetic success receipt or a claim of live browser attachment.
        let invocation = try await store.markIndependentFileInputIntent(operation.id, ownerID: UUID())
        try await store.markUnknown(operation.id, reason: "Recovery fixture lost its reply")
        let unknown = try #require(try await store.asset(id: image.id))
        let ticket = try await store.beginTraySelection(assetID: image.id,
            expectedRevision: unknown.visibilityRevision, fromHistory: false)
        await store.endTraySelection(ticket)
        let unresolved = try #require(try await store.asset(id: image.id))
        let adapter = Transport()
        let module = TrayModule { change, report in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                pin: { Issue.record("Preparing recovery must not pin a new target"); throw LibraryError.incompatible },
                permission: { _, _ in .denied }, notify: change, report: report)
        }
        module.visibilityNow = { imported.addingTimeInterval(3600) }
        try module.start(); await module.connect()
        defer { module.stop() }
        let session = try #require(module.archiveSession)
        #expect(module.visibleIDs.isEmpty)
        #expect(await module.archiveRestoration(unresolved, session: session) == "核对后重新附加")
        #expect(!(await module.restoreArchiveImage(unresolved, session: session, confirmedRecovery: false)))
        #expect(try await store.asset(id: image.id)?.visibilityRevision == unresolved.visibilityRevision)
        #expect(await module.restoreArchiveImage(unresolved, session: session, confirmedRecovery: true))
        let staged = try #require(try await store.asset(id: image.id))
        #expect(staged.visibility == .visible && staged.visibilityRevision > unresolved.visibilityRevision)
        #expect(staged.activeOperationID == operation.id && staged.status == .unknown)
        #expect(staged.image.importedAt == imported && staged.image.firstSeenAt == imported && staged.sequence == record.sequence)
        #expect(module.visibleIDs.isEmpty && module.slots.contains(.shot(image.id)))
        #expect(try await store.operation(id: operation.id)?.phase == .unknown)
        #expect(try await store.dispatchInvocationID(for: operation.id) == invocation)
        #expect(await adapter.appends == 0)
        #expect(await adapter.observations == 0)
        module.stop(); await module.finishStopping()
    }

    @Test func archivePreviewReadsRegisteredPixelsAndRefusesReplacedOrLinkedMedia() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let url = media.appendingPathComponent("capture.png")
        try makePNG(url)
        let data = try Data(contentsOf: url)
        let image = ImportedAsset(sourceKey: "preview", fileName: url.lastPathComponent,
            sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(data.count), pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let reader = ScreenshotArchiveMedia()
        let pixels = try #require(await reader.preview(image, root: dir, pixels: 40))
        #expect(pixels.width == 40 && pixels.height == 17)
        let cached = try #require(await reader.preview(image, root: dir, pixels: 40))
        #expect(cached === pixels)

        var changed = data
        changed[changed.startIndex] ^= 1
        try changed.write(to: url)
        #expect(await reader.preview(image, root: dir, pixels: 40) == nil)
        try FileManager.default.removeItem(at: url)
        let sibling = dir.appendingPathComponent("sibling.png")
        try data.write(to: sibling)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: sibling)
        #expect(await reader.preview(image, root: dir, pixels: 40) == nil)
        try FileManager.default.removeItem(at: url)
        #expect(await reader.preview(image, root: dir, pixels: 40) == nil)
    }
    @Test func chromeScriptRefusalIsDiagnosedOnlyAtTheGuardBeforeAnyInput() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "script-refusal", fileName: "test.png", sha256: String(repeating: "c", count: 64),
                                  byteCount: 3, pixelWidth: 8, pixelHeight: 8, mediaType: "image/png", origin: .synthetic)
        _ = try await store.importAsset(image)
        let adapter = Transport()
        var script = true, status: Int32 = 12, thrown = false, domain = NSOSStatusErrorDomain
        let module = TrayModule(productAttachments: true) { changed, reported in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true, pin: {
                _ = try AcceptanceBrowserRoute.checkedReply(executingJavaScript: script) {
                    if thrown { throw NSError(domain: domain, code: Int(status)) }
                    let reply = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEAnswer,
                                targetDescriptor: .null(), returnID: -1, transactionID: 0)
                    reply.setParam(.init(int32: status), forKeyword: keyErrorNumber)
                    return reply
                }
                return Task { try await adapter.captureTarget() }
            }, permission: { _,_ in .granted }, notify: changed, report: reported)
        }
        try module.start(); await module.connect(); await module.authorizeAttachments()
        let row = try #require(module.rows.first)
        for (isScript, code, isThrown, errorDomain, specific) in [
            (true, Int32(12), false, NSOSStatusErrorDomain, true),
            (true, 12, true, NSOSStatusErrorDomain, true),
            (false, 12, false, NSOSStatusErrorDomain, false),
            (true, -1743, true, NSOSStatusErrorDomain, false),
            (true, 12, true, NSCocoaErrorDomain, false)
        ] {
            (script, status, thrown, domain) = (isScript, code, isThrown, errorDomain)
            let press = module.beginPress(row)
            // A denied JavaScript entry is diagnosed immediately. Other target
            // failures can complete a v1.0.11 click into recent history, but a
            // cancelled mouse-down still creates no operation or visibility change.
            #expect((press == nil) == specific)
            if let press { module.cancelPress(press) }
            let message = try #require(module.issue)
            #expect(message.contains("JavaScript") == specific)
            #expect(module.visibleIDs == [image.id])
            #expect(try await store.asset(id: image.id)?.activeOperationID == nil)
        }
        #expect(await adapter.appends == 0)
        #expect(await adapter.observations == 0)
        module.stop(); await module.finishStopping()
    }
    @Test func failedHistoryReadKeepsConfirmedUploadInPlaceWithoutReplaying() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let database = dir.appendingPathComponent("queue.sqlite")
        let store = try QueueStore(databaseURL: database, mode: .simulation)
        let image = ImportedAsset(sourceKey: "exit", fileName: "exit.png", sha256: String(repeating: "a", count: 64),
                                  byteCount: 7, pixelWidth: 160, pixelHeight: 90, mediaType: "image/png", origin: .synthetic)
        let media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: media.appendingPathComponent(image.fileName))
        _ = try await store.importAsset(image)
        let adapter = Transport()
        await adapter.configure(.uploadStarted)
        let tray = TrayModule { change, error in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                      pin: { Task { try await adapter.captureTarget() } }, permission: { _,_ in .granted },
                      notify: change, report: error)
        }
        try tray.start()
        await tray.connect()
        defer { tray.stop() }
        await tray.authorizeAttachments()
        let row = try #require(tray.rows.first)
        let click = try #require(tray.beginPress(row))
        await tray.finishPress(click)
        #expect(tray.visibleIDs == [image.id])
        try mutateTrayFixture(database, sql: "ALTER TABLE assets RENAME TO unavailable_assets")
        await tray.refresh()
        #expect(tray.boardFeedbackRecovery == .reloadWarehouse)
        #expect(tray.visibleIDs == [image.id] && tray.rows.map(\.id) == [image.id])
        #expect(tray.displayedRow(image.id)?.visibility == .swallowed)
        try mutateTrayFixture(database, sql: "ALTER TABLE unavailable_assets RENAME TO assets")
        await tray.refresh()
        #expect(tray.warehouseRows.map(\.id) == [image.id])
        #expect(await adapter.appends == 1)
        tray.stop(); await tray.finishStopping()
    }

    @Test func oneStoreOwnsReconciliationAndKeepsAcceptedInputInPlace() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "fixture", fileName: "fixture.png", sha256: String(repeating: "a", count: 64),
                                  byteCount: 7, pixelWidth: 160, pixelHeight: 90, mediaType: "image/png", origin: .synthetic)
        let media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: media.appendingPathComponent(image.fileName))
        _ = try await store.importAsset(image)
        let adapter = Transport()
        let module = TrayModule { change, error in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                      pin: { Task { try await adapter.captureTarget() } }, permission: { _,_ in .granted },
                      notify: change, report: error)
        }
        try module.start()
        await module.connect()
        #expect(module.connected && !module.mayAttach)
        #expect(module.beginPress(try #require(module.rows.first)) == nil)
        await module.authorizeAttachments()
        func click() async throws {
            let first = try #require(module.rows.first)
            let press = try #require(module.beginPress(first))
            await module.finishPress(press)
        }
        try await click()
        #expect(try await store.asset(id: image.id)?.status == .unknown)
        #expect(module.rows.map(\.id) == [image.id])
        let old = try #require(try await store.asset(id: image.id)?.activeOperationID)
        try await click()
        #expect(await adapter.appends == 1)
        #expect(await adapter.observations > 0)
        await adapter.configure(.definitiveFailure)
        try await click()
        #expect(try await store.operation(id: old)?.phase == .failed)
        #expect(try await store.asset(id: image.id)?.status == .failed && module.rows.count == 1)
        await adapter.configure(.uploadStarted)
        try await click()
        #expect(await adapter.appends == 2)
        #expect(try await store.asset(id: image.id)?.visibilityReason == .uploadStarted)
        #expect(module.visibleIDs == [image.id] && module.rows.map(\.id) == [image.id])
        #expect(try await store.history().count == 1)
        #expect(try await store.asset(id: image.id)?.status != .used)
        module.disconnect()
        await module.connect()
        #expect(module.visibleIDs == [image.id] && !module.mayAttach)
        #expect(await adapter.appends == 2)
        module.stop()
    }

    @Test func staleDraftAndCancelledPressNeverInput() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let record = try await store.importAsset(.init(sourceKey: "change", fileName: "x.png", sha256: String(repeating: "f", count: 64),
            byteCount: 1, pixelWidth: 16, pixelHeight: 9, mediaType: "image/png", origin: .synthetic))
        let adapter = Transport()
        let module = TrayModule { change, error in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: false,
                      pin: { Task { try await adapter.captureTarget() } }, permission: { _,_ in .granted }, notify: change, report: error)
        }
        try module.start(); await module.connect(); await module.authorizeAttachments()
        let press = try #require(module.beginPress(record))
        module.surfaceHidden(true); await module.finishPress(press)
        #expect(await adapter.appends == 0)
        module.surfaceHidden(false)
        let second = try #require(module.beginPress(record))
        await adapter.configure(.verifiedReady, valid: false)
        await module.finishPress(second)
        #expect(await adapter.appends == 0 && module.rows.map(\.id) == [record.id])
        module.stop()
    }

    @Test func revokedAutomationBetweenPressAndTransferRetainsTheQueueWithoutReplay() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let record = try await store.importAsset(.init(sourceKey: "revoked", fileName: "revoked.png",
            sha256: String(repeating: "e", count: 64), byteCount: 1, pixelWidth: 16, pixelHeight: 9,
            mediaType: "image/png", origin: .synthetic))
        let adapter = Transport()
        var authorized = true, checks = [Bool]()
        let module = TrayModule { change, error in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: false,
                pin: { Task { try await adapter.captureTarget() } },
                permission: { ask, _ in checks.append(ask); return authorized ? .granted : .denied }, notify: change, report: error)
        }
        try module.start()
        await module.connect()
        await module.authorizeAttachments()
        let press = try #require(module.beginPress(record))
        authorized = false
        await module.finishPress(press)
        #expect(checks.first == true && checks.dropFirst().contains(false))
        #expect(await adapter.appends == 0 && module.visibleIDs == [record.id])
        module.disconnect()
        await module.connect()
        #expect(!module.mayAttach && module.visibleIDs == [record.id])
        await module.refresh()
        #expect(await adapter.appends == 0)
        module.stop(); await module.finishStopping()
    }

    @Test func hideAndShowWhileDraftResolutionIsPendingCannotReplayTheClick() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = dir.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: media.appendingPathComponent("frame.png"))
        let row = try await store.importAsset(.init(sourceKey: "frame", fileName: "frame.png", sha256: String(repeating: "a", count: 64),
            byteCount: 7, pixelWidth: 20, pixelHeight: 10, mediaType: "image/png", origin: .synthetic))
        let adapter = Transport()
        var releasePin: CheckedContinuation<Void, Never>?
        let module = TrayModule { change, error in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                pin: { Task { @MainActor in
                    await withCheckedContinuation { releasePin = $0 }
                    return try await adapter.captureTarget()
                } }, permission: { _,_ in .granted }, notify: change, report: error)
        }
        try module.start(); await module.connect(); await module.authorizeAttachments()
        let press = try #require(module.beginPress(row))
        var processing = false
        let finishing = Task { @MainActor in processing = true; await module.finishPress(press) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while (!processing || releasePin == nil) && ContinuousClock.now < deadline { await Task.yield() }
        try #require(processing)
        let gate = try #require(releasePin)
        module.surfaceHidden(true); module.surfaceHidden(false)
        gate.resume(); await finishing.value
        #expect(await adapter.appends == 0)
        #expect(try await store.asset(id: row.id)?.status == .pending && module.issue == nil)
        module.stop()
    }

    @Test func explicitConnectionRecoversAnInterruptedImportOnceWithoutAnyExternalInput() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let lock = try ApplicationInstanceOwnership(root: dir)
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let output = dir.appendingPathComponent("captures")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let source = output.appendingPathComponent("fixture.png")
        try makePNG(source)
        let original = try Data(contentsOf: source)
        let broken = PrivateAssetImporter(privateRoot: dir, store: store, fault: { context in
            if context.boundary == .mediaSynced { throw SimulatedImportInterruption(boundary: .mediaSynced) }
        })
        await #expect(throws: SimulatedImportInterruption.self) {
            _ = try await broken.importBuiltInScreenshot(original: source, outputDirectory: output)
        }
        #expect(try await store.assets().isEmpty)
        lock.close()
        let module = TrayModule(existingRoot: dir)
        try module.start()
        #expect(module.rows.isEmpty && !module.connected)
        await module.connect()
        let row = try #require(module.rows.first)
        #expect(module.rows.count == 1 && row.status == .pending && !module.mayAttach)
        module.disconnect(); await module.connect()
        #expect(module.rows.map(\.id) == [row.id] && !module.mayAttach)
        #expect(try Data(contentsOf: source) == original)
        module.stop()
    }

    @Test func existingLibraryRejectsMissingBusyAndWrongFormatWithoutCreatingAQueue() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: LibraryError.self) { try ExistingLibrary.open(dir) }
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        let held = try ApplicationInstanceOwnership(root: dir)
        let db = dir.appendingPathComponent("queue.sqlite")
        let original = Data("not a database".utf8)
        try original.write(to: db)
        #expect(throws: LibraryError.busy) { try ExistingLibrary.open(dir) }
        held.close()
        #expect(throws: LibraryError.incompatible) { try ExistingLibrary.open(dir) }
        #expect(try Data(contentsOf: db) == original)
    }

    @Test(arguments: [false, true])
    func futureScreenshotIndexRejectsBothOpenPathsAndPreservesTheOriginal(inWAL: Bool) async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("queue.sqlite")
        let wal = dir.appendingPathComponent("queue.sqlite-wal")
        let output = dir.appendingPathComponent("captures", isDirectory: true)
        let source = output.appendingPathComponent("synthetic.png")
        let row: AssetRecord
        do {
            let library = try ExistingLibrary.open(dir, createIfMissing: true)
            defer { library.lock.close() }
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try makePNG(source)
            let importer = PrivateAssetImporter(privateRoot: dir, store: library.store)
            row = try await importer.importBuiltInScreenshot(original: source, outputDirectory: output)
        }
        let media = dir.appendingPathComponent("media").appendingPathComponent(row.image.fileName)
        let original = try Data(contentsOf: source)
        let reopened = try ExistingLibrary.open(dir)
        #expect(try await reopened.store.assets().map(\.id) == [row.id])
        reopened.lock.close()

        // Keep SQLite connected without the app lock so a committed format
        // change can be visible only through its WAL, as after an interrupted upgrade.
        try withExtendedLifetime(reopened) {
            try mutateTrayFixture(db, sql: "PRAGMA wal_checkpoint(TRUNCATE)")
            let compatible = try Data(contentsOf: db)
            let future = try #require(RiftletLibraryFormat.supported.max()) + 1
            try mutateTrayFixture(db, sql: "PRAGMA user_version = \(future)")
            if !inWAL { try mutateTrayFixture(db, sql: "PRAGMA wal_checkpoint(TRUNCATE)") }
            let index = try Data(contentsOf: db)
            let journal = try Data(contentsOf: wal)
            try #require((index == compatible) == inWAL)
            try #require(journal.isEmpty != inWAL)
            #expect(ExistingLibrary.savedImages(at: dir) == .unavailable)
            for create in [false, true] {
                #expect(throws: LibraryError.incompatible) { try ExistingLibrary.open(dir, createIfMissing: create) }
                #expect(try Data(contentsOf: db) == index)
                #expect(try Data(contentsOf: wal) == journal)
                #expect(try Data(contentsOf: media) == original)
            }
        }
    }

    @Test func independentProcessHoldingTheRiftletLockIsRejectedBeforeAnyProductionFormatWrite() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let first = try ApplicationInstanceOwnership(root: dir)
        let database = dir.appendingPathComponent("queue.sqlite")
        _ = try QueueStore(databaseURL: database)
        first.close()
        let before = try Data(contentsOf: database)
        let process = Process(), input = Pipe(), signal = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", """
            import fcntl, select, sys
            with open(sys.argv[1], "r+b") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                print("1", flush=True)
                select.select([sys.stdin], [], [], 15)
            """, dir.appendingPathComponent("instance.lock").path]
        process.standardInput = input; process.standardOutput = signal
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        try #require(try signal.fileHandleForReading.read(upToCount: 1) == Data("1".utf8))
        let module = TrayModule(existingRoot: dir)
        try module.start(); await module.connect()
        #expect(!module.connected && module.issue == LibraryError.busy.localizedDescription)
        #expect(try Data(contentsOf: database) == before)
        try input.fileHandleForWriting.close(); process.waitUntilExit()
        await module.connect()
        #expect(module.connected && module.rows.isEmpty && !module.mayAttach)
        module.disconnect(); await module.finishStopping()
        let nextOwner = try ApplicationInstanceOwnership(root: dir)
        nextOwner.close(); module.stop()
    }

    @Test func reopenWaitsForAnEarlierConnectionAndItsAdmittedWorkToReleaseOwnership() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        var openGate: CheckedContinuation<Void, Never>?
        var workGate: CheckedContinuation<Void, Never>?
        var opens = 0
        weak var lastOwner: TrayOwner?
        let adapter = Transport()
        let module = TrayModule { change, error in
            opens += 1
            if opens == 1 { await withCheckedContinuation { openGate = $0 } }
            let owner = TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: false,
                                  pin: { Task { try await adapter.captureTarget() } }, permission: { _,_ in .denied },
                                  notify: change, report: error)
            lastOwner = owner
            return owner
        }
        try module.start()
        let first = Task { await module.connect() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while openGate == nil && ContinuousClock.now < deadline { await Task.yield() }
        let releaseOpening = try #require(openGate)
        module.disconnect()
        let next = Task { await module.connect() }
        await Task.yield()
        #expect(opens == 1)
        releaseOpening.resume(); await first.value; await next.value
        try #require(opens == 2 && module.connected)
        let owner = try #require(lastOwner)
        let admitted = Task { try await owner.performWork { await withCheckedContinuation { workGate = $0 } } }
        while workGate == nil && ContinuousClock.now < deadline { await Task.yield() }
        let releaseWork = try #require(workGate)
        module.stop()
        var drained = false
        let stopping = Task { await module.finishStopping(); drained = true }
        await Task.yield()
        #expect(!drained && !module.connected)
        releaseWork.resume(); try await admitted.value; await stopping.value
        #expect(drained)
    }

    @Test func presentationSkipsPrivateCapturesAfterResumeAndReconnect() async throws {
        try await checkPresentation(.resume)
    }

    enum PresentationExit { case resume, interrupted, unreadable, revoked }

    @Test(arguments: [PresentationExit.interrupted, .unreadable, .revoked])
    func presentationBoundariesSurviveCollectionChanges(_ exit: PresentationExit) async throws {
        try await checkPresentation(exit)
    }

    private func checkPresentation(_ exit: PresentationExit) async throws {
        let base = root()
        defer { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("library")
        let source = base.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        func makeTray() -> TrayModule {
            let tray = TrayModule(productAttachments: true) { change, error in
                TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                          pin: { throw LibraryError.incompatible }, permission: { _,_ in .denied }, notify: change, report: error)
            }
            tray.captureLocation = { Location(source) }
            return tray
        }
        var tray = makeTray()
        func capture(_ name: String) throws {
            let file = source.appendingPathComponent(name)
            try makePNG(file)
            let tag = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
            try #require(tag.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0) } == 0)
        }
        try tray.start()
        defer { tray.stop() }
        await tray.connect()
        await tray.collect(from: source)
        try #require(tray.collectionEnabled)
        let fm = FileManager.default
        let periods = library.appendingPathComponent(".private-capture-periods.json")
        if exit == .unreadable { try fm.createDirectory(at: periods, withIntermediateDirectories: false) }
        tray.setPresentationPause(active: true, privacy: true)
        try await Task.sleep(for: .milliseconds(40))
        try capture("private.png")
        try await Task.sleep(for: .milliseconds(40))
        if exit == .interrupted {
            // Discard all in-memory state without delivering the end-of-presentation event.
            tray.stop()
            await tray.finishStopping()
            try capture("while-away.png")
            tray = makeTray()
            try tray.start()
            await tray.connect()
        } else {
            if exit == .revoked { tray.stopCollecting() }
            tray.setPresentationPause(active: false, privacy: false)
            if exit == .unreadable {
                try #require(!tray.collectionEnabled && tray.issue != nil)
                try fm.removeItem(at: periods)
            }
            if exit == .unreadable || exit == .revoked {
                try await Task.sleep(for: .milliseconds(40))
                try capture("between.png")
                if exit == .unreadable {
                    tray.setPresentationPause(active: true, privacy: true)
                    try await Task.sleep(for: .milliseconds(40))
                    try capture("second-private.png")
                    tray.setPresentationPause(active: false, privacy: false)
                } else {
                    try #require(!tray.hasSavedCollection && !tray.collectionEnabled)
                    await tray.collect(from: source)
                }
                let ranges = try JSONDecoder().decode([DateInterval].self, from: Data(contentsOf: periods))
                let date = try #require(try fm.attributesOfItem(atPath: source.appendingPathComponent("between.png").path)[.creationDate] as? Date)
                #expect(!ranges.contains { $0.contains(date) })
            }
        }
        try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: source.appendingPathComponent("private.png").path)
        let between = exit == .unreadable || exit == .revoked
        for i in 1...2 {
            let limit = ContinuousClock.now.advanced(by: .seconds(6))
            while !tray.collectionEnabled && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(20)) }
            try #require(tray.collectionEnabled)
            try capture("ordinary-\(i).png")
            var expected = Set((1...i).map { "ordinary-\($0).png" })
            if between { expected.insert("between.png") }
            while tray.rows.count < expected.count && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(50)) }
            try await Task.sleep(for: .milliseconds(250))
            let records = try await store.assets()
            #expect(records.count == expected.count)
            // Imported filenames are UUIDs. Verify the identities of the actual originals.
            let keys = try Set(expected.map { try FileSignature.read(at: source.appendingPathComponent($0)).sourceKey })
            #expect(Set(records.map(\.image.sourceKey)) == keys)
            if i == 1 {
                tray.stop()
                await tray.finishStopping()
                try tray.start()
                await tray.connect()
            }
        }
        #expect(FileManager.default.fileExists(atPath: source.appendingPathComponent("private.png").path))
    }

    @Test func actualFolderWatcherImportsOnlyTaggedNewScreenshotIntoTheOriginalStore() async throws {
        let base = root(); defer { try? FileManager.default.removeItem(at: base) }
        let dir = base.appendingPathComponent("library"), source = base.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let module = TrayModule { change, error in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                      pin: { throw LibraryError.incompatible }, permission: { _,_ in .denied }, notify: change, report: error)
        }
        try module.start(); await module.connect()
        await module.collect(from: source, provider: Location(base.appendingPathComponent("not-authorized")))
        #expect(!module.collectionEnabled)
        let location = Location(source)
        await module.collect(from: source, provider: location)
        try #require(module.collectionEnabled)
        module.setBuiltInCaptureEnabled(false)
        #expect(!module.captureEntry && module.builtInCaptureDisabled && module.collectionEnabled)
        let starts = await location.starts, stops = await location.stops
        #expect(starts == 1)
        module.surfaceHidden(true)
        try makePNG(source.appendingPathComponent("ordinary.png"))
        let file = source.appendingPathComponent("generated.png")
        try makePNG(file)
        let metadata = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
        try #require(metadata.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0) } == 0)
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while module.rows.isEmpty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(module.rows.map(\.image.origin) == [.systemScreenshot])
        #expect(try await store.assets().map(\.id) == module.rows.map(\.id))
        let acceptedIDs = module.visibleIDs
        for _ in 0..<3 {
            module.surfaceHidden(false)
            module.surfaceHidden(true)
        }
        module.surfaceHidden(false)
        #expect(module.collectionEnabled && module.visibleIDs == acceptedIDs)
        #expect(await location.starts == starts)
        #expect(await location.stops == stops)
        module.stop(); await module.finishStopping()
        #expect(await location.stops > stops)
    }

    @Test func disconnectKeepsQueueExclusiveUntilTheDirectoryImportFinishes() async throws {
        let base = root(); defer { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("library"), source = base.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        let location = Location(source)
        var holdImport = false
        var pendingImport: CheckedContinuation<Void, Never>?
        let tray = TrayModule { change, error in
            TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                      ownership: try ApplicationInstanceOwnership(root: library), pin: { throw LibraryError.incompatible },
                      permission: { _, _ in .denied }, notify: {
                          if holdImport {
                              holdImport = false
                              await withCheckedContinuation { pendingImport = $0 }
                          }
                          await change()
                      }, report: error)
        }
        try tray.start(); await tray.connect()
        await tray.collect(from: source, provider: location)
        try #require(tray.collectionEnabled)
        holdImport = true
        let png = source.appendingPathComponent("synthetic.png")
        try makePNG(png)
        let marker = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
        try #require(marker.withUnsafeBytes {
            setxattr(png.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0)
        } == 0)
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while pendingImport == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let release = try #require(pendingImport)
        let ids = try await store.assets().map(\.id)
        #expect(ids.count == 1)
        tray.disconnect()
        var drained = false
        let stopping = Task { await tray.finishStopping(); drained = true }
        let stopDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while await location.stops == 0, ContinuousClock.now < stopDeadline { await Task.yield() }
        #expect(await location.stops == 1)
        try await Task.sleep(for: .milliseconds(30))
        #expect(!drained)
        #expect(throws: ApplicationInstanceOwnership.Failure.self) { try ApplicationInstanceOwnership(root: library) }
        release.resume()
        await stopping.value
        #expect(drained)
        let successor = try ApplicationInstanceOwnership(root: library)
        successor.close()
        await tray.connect()
        #expect(tray.connected && tray.visibleIDs == ids)
        tray.stop(); await tray.finishStopping()
    }

    @Test func unsupportedScreenshotReportsTheFileIssueAndKeepsTheDirectoryWatch() async throws {
        let base = root(); defer { try? FileManager.default.removeItem(at: base) }
        let library = base.appendingPathComponent("library"), source = base.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        let tray = TrayModule { change, error in
            TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(), captureEntry: false,
                      pin: { throw LibraryError.incompatible }, permission: { _, _ in .denied }, notify: change, report: error)
        }
        try tray.start(); await tray.connect()
        await tray.collect(from: source, provider: Location(source))
        try #require(tray.collectionEnabled)
        let unsupported = source.appendingPathComponent("synthetic.png")
        let bytes = Data("%PDF-1.7\n%%EOF\n".utf8)
        try bytes.write(to: unsupported)
        let marker = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
        try #require(marker.withUnsafeBytes {
            setxattr(unsupported.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, $0.count, 0, 0)
        } == 0)
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while tray.issue == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(tray.issue == CaptureDiagnostic(code: .unsupportedFormat).userMessage)
        #expect(tray.collectionEnabled && tray.rows.isEmpty)
        #expect(try Data(contentsOf: unsupported) == bytes)
        tray.stopCollecting()
        #expect(!tray.collectionEnabled && tray.active && tray.connected)
        #expect(tray.issue == CaptureDiagnostic(code: .unsupportedFormat).userMessage)
        tray.stop(); await tray.finishStopping()
    }

    @Test func stopWaitsForTheOriginalPhasedAppendButDoesNotReplayDurableUnknown() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = dir.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let image = ImportedAsset(sourceKey: "fixture", fileName: "fixture.png", sha256: String(repeating: "a", count: 64),
                                  byteCount: 7, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        try Data("fixture".utf8).write(to: media.appendingPathComponent(image.fileName))
        let row = try await store.importAsset(image)
        let adapter = GatedFileInput()
        let tray = TrayModule { change, error in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                      ownership: try ApplicationInstanceOwnership(root: dir), pin: { Task { try await adapter.captureTarget() } },
                      permission: { _, _ in .granted }, notify: change, report: error)
        }
        try tray.start(); await tray.connect(); await tray.authorizeAttachments()
        let press = try #require(tray.beginPress(row))
        await tray.finishPress(press)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while await !adapter.waiting, ContinuousClock.now < deadline { await Task.yield() }
        try #require(await adapter.waiting)
        #expect(await tray.updateRequiresTrayToFinish())
        tray.stop()
        var drained = false
        let stopping = Task { await tray.finishStopping(); drained = true }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!drained)
        #expect(throws: ApplicationInstanceOwnership.Failure.self) { try ApplicationInstanceOwnership(root: dir) }
        await adapter.release()
        await stopping.value
        #expect(drained)
        let id = try #require(try await store.asset(id: row.id)?.activeOperationID)
        #expect(try await store.operation(id: id)?.phase == .unknown)
        try tray.start(); await tray.connect()
        #expect(tray.connected && !tray.mayAttach)
        #expect(await !tray.updateRequiresTrayToFinish())
        tray.stop(); await tray.finishStopping()
        #expect(await adapter.attempts == 1)
    }

    @Test func realImporterAndThumbnailUseSameExistingLibraryAndPreserveMediaAcrossReconnect() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let lock = try ApplicationInstanceOwnership(root: dir)
        let db = dir.appendingPathComponent("queue.sqlite")
        _ = try QueueStore(databaseURL: db) // initialize ONLY the test fixture, never the app path
        lock.close()
        let owner = try await TrayOwner.existing(root: dir, notify: {}, report: { _ in })
        let output = dir.appendingPathComponent("captures", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let original = output.appendingPathComponent("synthetic.png")
        try makePNG(original)
        let image = try await owner.importer.importBuiltInScreenshot(original: original, outputDirectory: output)
        #expect(image.image.origin == .applicationScreenshot)
        #expect(try await owner.store.assets().map(\.id) == [image.id])
        let rendered: CGImage? = await withCheckedContinuation { continuation in
            owner.thumbnails.image(for: image.image, maxPixelSize: 80) { continuation.resume(returning: $0) }
        }
        #expect(rendered != nil && image.image.pixelWidth == 40 && image.image.pixelHeight == 17)
        let media = dir.appendingPathComponent("media").appendingPathComponent(image.image.fileName)
        #expect(try Data(contentsOf: media) == Data(contentsOf: original))
        #expect(throws: LibraryError.busy) { try ExistingLibrary.open(dir) }
        owner.close()
        // Reopening a read/write handle on the very same DB sees the same ID, not a mirrored Host record.
        let same = try QueueStore(databaseURL: db)
        #expect(try await same.assets().map(\.id) == [image.id])
    }
}

@MainActor private final class SyntheticCaptureChild: SystemCaptureProcess {
    var shouldFail = false
    var output: URL?
    var ended: (@MainActor @Sendable (Int32) async -> Void)?
    var terminations = 0
    func start(output: URL, ended: @escaping @MainActor @Sendable (Int32) async -> Void) throws {
        if shouldFail { throw CocoaError(.fileWriteUnknown) }
        self.output = output; self.ended = ended
    }
    func terminate() { terminations += 1 } // The test controls when the OS callback actually arrives.
}

extension TrayDomainTests {
    @Test(arguments: [ImportBoundary.journalRenamed, .journalSynced, .mediaRenamed, .mediaSynced, .databaseCommitted])
    func directCaptureReopensWithExactlyOneOriginal(boundary: ImportBoundary) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("queue.sqlite")
        let output = dir.appendingPathComponent("captures", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let url = output.appendingPathComponent("." + UUID().uuidString + ".png")
        try makePNG(url)
        let bytes = try Data(contentsOf: url)
        let delivery = try #require(ScreenshotArchiveMedia.PrivateCapture(url, root: dir))
        let seen = Date(timeIntervalSince1970: 500)
        do {
            let store = try QueueStore(databaseURL: db)
            let importer = PrivateAssetImporter(privateRoot: dir, store: store, fault: { info in
                if info.boundary == boundary { throw SimulatedImportInterruption(boundary: boundary) }
            })
            do {
                _ = try await importer.adoptCapture(at: url, firstSeenAt: seen) {
                    ScreenshotArchiveMedia.PrivateCapture(url, root: dir) == delivery
                }
                Issue.record("Failed to exercise interrupted capture")
            } catch let failure as SimulatedImportInterruption { #expect(failure.boundary == boundary) }
        }
        let reopened = try QueueStore(databaseURL: db)
        let importer = PrivateAssetImporter(privateRoot: dir, store: reopened)
        let report = try await importer.recover()
        #expect(report.invalid.isEmpty && report.missing.isEmpty)
        #expect(try await importer.recover().adopted == 0)
        let rows = try await reopened.assets()
        #expect(rows.count == 1)
        let image = try #require(rows.first?.image)
        #expect(image.firstSeenAt == seen)
        #expect(await ScreenshotArchiveMedia.shared.originalBytes(image, root: dir) == bytes)
        let media = dir.appendingPathComponent("media").appendingPathComponent(image.fileName)
        let attrs = try FileManager.default.attributesOfItem(atPath: media.path)
        #expect((attrs[.systemFileNumber] as? NSNumber)?.uint64Value == delivery.file.identity.inode)
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("staging").path).isEmpty)

        // A separate, deliberate capture of identical pixels is a new occurrence.
        let next = output.appendingPathComponent(UUID().uuidString + ".png")
        try bytes.write(to: next)
        let nextDelivery = try #require(ScreenshotArchiveMedia.PrivateCapture(next, root: dir))
        let another = try await importer.adoptCapture(at: next, firstSeenAt: seen) {
            ScreenshotArchiveMedia.PrivateCapture(next, root: dir) == nextDelivery
        }
        #expect(another.id != image.id && another.image.sha256 == image.sha256)
        #expect(try await reopened.assets().count == 2)
    }

    @Test func interruptedDirectCaptureNeverTakesAnIdenticalReplacement() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let output = dir.appendingPathComponent("captures", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let url = output.appendingPathComponent(UUID().uuidString + ".png")
        try makePNG(url)
        let bytes = try Data(contentsOf: url)
        let admitted = try #require(ScreenshotArchiveMedia.PrivateCapture(url, root: dir))
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let importer = PrivateAssetImporter(privateRoot: dir, store: store, fault: { info in
            if info.boundary == .journalSynced { try bytes.write(to: url, options: .atomic) }
        })
        do {
            _ = try await importer.adoptCapture(at: url, firstSeenAt: Date()) {
                ScreenshotArchiveMedia.PrivateCapture(url, root: dir) == admitted
            }
            Issue.record("A replacement PNG was moved")
        } catch CaptureError.unstableFile {}
        let reopened = PrivateAssetImporter(privateRoot: dir, store: store)
        #expect(try await reopened.recover().invalid.count == 1)
        #expect(try await store.assets().isEmpty)
        #expect(try Data(contentsOf: url) == bytes)
    }

    @Test(arguments: [false, true])
    func privateCaptureRetiresOnlyTheAdmittedOriginalAndSurvivesReopen(hidden: Bool) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("queue.sqlite")
        let store = try QueueStore(databaseURL: db)
        let importer = PrivateAssetImporter(privateRoot: dir, store: store)
        let output = dir.appendingPathComponent("captures", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let name = (hidden ? "." : "") + UUID().uuidString.lowercased() + ".png"
        let source = output.appendingPathComponent(name)
        try makePNG(source)
        let data = try Data(contentsOf: source)
        let external = dir.appendingPathComponent(name)
        try data.write(to: external)
        #expect(ScreenshotArchiveMedia.PrivateCapture(external, root: dir) == nil)
        let link = output.appendingPathComponent(UUID().uuidString + ".png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: external)
        #expect(ScreenshotArchiveMedia.PrivateCapture(link, root: dir) == nil)
        let attachment = dir.appendingPathComponent("delivered.png")
        try data.write(to: attachment)
        let capture = try #require(ScreenshotArchiveMedia.PrivateCapture(source, root: dir))
        let row = try await importer.importBuiltInScreenshot(original: source, outputDirectory: output)
        #expect(await ScreenshotArchiveMedia.shared.retireCapture(capture, image: row.image))
        #expect(!FileManager.default.fileExists(atPath: source.path))
        let reopened = try QueueStore(databaseURL: db)
        #expect(try await reopened.asset(id: row.id)?.image.sha256 == row.image.sha256)
        #expect(await ScreenshotArchiveMedia.shared.originalBytes(row.image, root: dir) == data)
        try data.write(to: source)
        #expect(!(await ScreenshotArchiveMedia.shared.retireCapture(capture, image: row.image)))
        let substitute = try #require(ScreenshotArchiveMedia.PrivateCapture(source, root: dir))
        #expect(!(await ScreenshotArchiveMedia.shared.retireCapture(substitute, image: row.image)))
        #expect(try Data(contentsOf: source) == data)
        #expect(try Data(contentsOf: external) == data)
        #expect(try Data(contentsOf: attachment) == data)
        let hardLink = output.appendingPathComponent(UUID().uuidString + ".png")
        try FileManager.default.linkItem(at: source, to: hardLink)
        #expect(ScreenshotArchiveMedia.PrivateCapture(hardLink, root: dir) == nil)
    }

    @Test(arguments: [false, true])
    func legacyPrivateCaptureFollowsItsExplicitLibraryDeletion(hidden: Bool) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let importer = PrivateAssetImporter(privateRoot: dir, store: store)
        let output = dir.appendingPathComponent("captures", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let source = output.appendingPathComponent((hidden ? "." : "") + UUID().uuidString + ".png")
        try makePNG(source)
        let original = try Data(contentsOf: source)
        let sibling = output.appendingPathComponent(UUID().uuidString + ".png")
        try original.write(to: sibling)
        let row = try await importer.importBuiltInScreenshot(original: source, outputDirectory: output)
        let module = TrayModule { changed, report in
            TrayOwner(store: store, root: dir, adapter: Transport(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        let trash = dir.appendingPathComponent("simulated-trash.png")
        module.moveArchiveFileToTrash = { try FileManager.default.moveItem(at: $0, to: trash) }
        try module.start(); await module.connect()
        let session = try #require(module.archiveSession)
        #expect(await module.deleteArchiveImage(row, session: session))
        module.stop(); await module.finishStopping()
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(try Data(contentsOf: trash) == original)
        #expect(try Data(contentsOf: sibling) == original)
        #expect(try await store.isRetiredMedia(row.id))
    }

    @Test func aFailedSystemImportKeepsItsUnadmittedPNG() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let child = SyntheticCaptureChild()
        let owner = TrayOwner(store: store, root: dir, adapter: Transport(), policy: .init(), captureEntry: true,
            makeSystemCapture: { child }, pin: { throw CancellationError() }, permission: { _, _ in .denied },
            notify: {}, report: { _ in })
        owner.capture(.system)
        let file = try #require(child.output)
        let bytes = Data("truncated image".utf8)
        try bytes.write(to: file)
        let finish = try #require(child.ended)
        await finish(0)
        await owner.finishWork()
        #expect(try await store.assets().isEmpty)
        #expect(try Data(contentsOf: file) == bytes)
        owner.close()
    }

    @Test func explicitCancelWaitsForTheChildButNeverImportsItsLateSuccessfulOutput() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let child = SyntheticCaptureChild()
        var reports = 0
        let owner = TrayOwner(store: store, root: dir, adapter: Transport(), policy: .init(), captureEntry: true,
            makeSystemCapture: { child }, pin: { throw CancellationError() }, permission: { _, _ in .denied },
            notify: {}, report: { _ in reports += 1 })
        owner.capture(.system)
        let end = try #require(child.ended)
        owner.cancelCapture(); owner.cancelCapture()
        #expect(child.terminations == 1 && owner.hasPendingWork && owner.activeCapture == nil)
        let target = try #require(child.output)
        let sibling = target.deletingLastPathComponent().appendingPathComponent("previous.png")
        try makePNG(sibling)
        let original = try Data(contentsOf: sibling)
        try makePNG(target)
        await end(0); await end(0)
        await owner.finishWork()
        #expect(!owner.hasPendingWork && reports == 0)
        #expect(try await store.assets().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: target.path))
        #expect(try Data(contentsOf: sibling) == original)
        owner.close()
    }

    @Test func systemCaptureUsesUniqueWritableNamesAndRejectsMissingOutputEvenOnZeroExit() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let child = SyntheticCaptureChild()
        var reports = 0
        let owner = TrayOwner(store: store, root: dir, adapter: Transport(), policy: .init(), captureEntry: true,
            makeSystemCapture: { child }, pin: { throw CancellationError() }, permission: { _,_ in .denied },
            notify: {}, report: { _ in reports += 1 })
        var paths = Set<URL>()
        for _ in 0..<2 {
            owner.capture(.system)
            let output = try #require(child.output)
            #expect(output.deletingLastPathComponent().path == dir.appendingPathComponent("captures").path)
            #expect(output.pathExtension == "png" && UUID(uuidString: output.deletingPathExtension().lastPathComponent) != nil)
            #expect(paths.insert(output).inserted)
            let end = try #require(child.ended)
            await end(0); await end(0)
        }
        #expect(!owner.hasPendingWork && reports == 2)
        #expect(try await store.assets().isEmpty)
    }

    @Test func captureLaunchFailureAndUserCancellationReleaseExactlyOneJob() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let child = SyntheticCaptureChild(), adapter = Transport()
        var reports = 0
        let owner = TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
            makeSystemCapture: { child }, pin: { throw CancellationError() }, permission: { _,_ in .denied },
            notify: {}, report: { _ in reports += 1 })
        child.shouldFail = true
        owner.capture(.system)
        #expect(!owner.hasPendingWork && reports == 1)
        child.shouldFail = false
        owner.capture(.system)
        #expect(owner.hasPendingWork)
        let end = try #require(child.ended)
        await end(1); await end(1)
        await owner.finishWork()
        #expect(!owner.hasPendingWork && reports == 2 && child.terminations == 0)
        #expect(try await store.assets().isEmpty)
    }

    @Test func successfulChildDrainsOnlyAfterDelayedImportCallbackAndIgnoresDuplicateExit() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let child = SyntheticCaptureChild(), adapter = Transport()
        var finish: CheckedContinuation<Void,Never>?
        var notifications = 0, drained = false
        let owner = TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
            makeSystemCapture: { child }, pin: { throw CancellationError() }, permission: { _,_ in .denied },
            notify: { notifications += 1; await withCheckedContinuation { finish = $0 } }, report: { _ in })
        owner.capture(.system)
        let png = try #require(child.output)
        try makePNG(png)
        let capture = try #require(ScreenshotArchiveMedia.PrivateCapture(png, root: dir))
        let end = try #require(child.ended)
        let waiter = Task { await owner.finishWork(); drained = true }
        let callback = Task { await end(0) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while finish == nil && ContinuousClock.now < deadline { await Task.yield() }
        let release = try #require(finish)
        owner.close(); await end(0)
        #expect(owner.hasPendingWork && !drained && child.terminations == 0 && notifications == 1)
        release.resume(); await callback.value; await waiter.value
        #expect(drained && !owner.hasPendingWork)
        let saved = try await store.assets()
        #expect(saved.count == 1)
        let row = try #require(saved.first)
        let media = dir.appendingPathComponent("media").appendingPathComponent(row.image.fileName)
        let attrs = try FileManager.default.attributesOfItem(atPath: media.path)
        #expect((attrs[.systemFileNumber] as? NSNumber)?.uint64Value == capture.file.identity.inode)
        #expect(!FileManager.default.fileExists(atPath: png.path))
    }

    @Test func disconnectAndImmediateReconnectWaitForTheActualChildExit() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"))
        let child = SyntheticCaptureChild(), adapter = Transport()
        var opens = 0, drained = false
        weak var current: TrayOwner?
        let module = TrayModule { change,error in
            opens += 1
            let owner = TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                ownership: try ApplicationInstanceOwnership(root: dir), makeSystemCapture: { child },
                pin: { throw CancellationError() }, permission: { _,_ in .denied }, notify: change, report: error)
            current = owner; return owner
        }
        try module.start(); await module.connect(); current?.capture(.system)
        let end = try #require(child.ended)
        let pendingPNG = try #require(child.output)
        try makePNG(pendingPNG)
        module.disconnect()
        let waiter = Task { await module.finishStopping(); drained = true }
        let reconnect = Task { await module.connect() }
        for _ in 0..<10 { await Task.yield() }
        #expect(!drained && opens == 1 && child.terminations == 1 && !module.connected)
        #expect(throws: LibraryError.busy) { try ExistingLibrary.open(dir) }
        child.ended = nil
        await end(0); await waiter.value; await reconnect.value
        #expect(drained && opens == 2 && module.connected)
        #expect(!FileManager.default.fileExists(atPath: pendingPNG.path))
        await end(0)
        #expect(try await store.assets().isEmpty)
        module.stop(); await module.finishStopping()
    }
}

@Suite @MainActor struct CaptureConsentTests {
    @Test func firstUseDistinguishesMissingWrongAndUnreadableScreenshotLocations() async throws {
        let fm = FileManager.default, base = root()
        defer { try? fm.removeItem(at: base) }
        let library = base.appendingPathComponent("library"), source = base.appendingPathComponent("screenshots")
        let alternate = base.appendingPathComponent("another-folder"), absent = base.appendingPathComponent("unavailable-folder")
        for directory in [source, alternate] { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        let tray = TrayModule(productAttachments: true) { change, error in
            TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw LibraryError.incompatible }, permission: { _,_ in .denied }, notify: change, report: error)
        }
        try tray.start(); await tray.connect()
        let missing = Location(absent)
        await tray.collect(from: absent, provider: missing)
        #expect(tray.issue?.contains("不存在") == true && !tray.collectionEnabled && !tray.hasSavedCollection)
        #expect(await missing.starts == 0)
        let wrong = Location(source)
        await tray.collect(from: alternate, provider: wrong)
        #expect(tray.issue?.contains("保存位置不同") == true && !tray.collectionEnabled)
        #expect(await wrong.starts == 0)
        let denied = Location(source)
        await denied.denyRead()
        await tray.collect(from: source, provider: denied)
        #expect(tray.issue?.contains("无法读取 macOS") == true && !tray.collectionEnabled)
        #expect(await denied.starts == 0)
        #expect(try CaptureFolderConsent.read(in: library) == nil)
        tray.stop(); await tray.finishStopping()
    }

    @Test func restartRestoresOnlyTheSelectedSystemFolderAndStopRevokesConsent() async throws {
        let fm = FileManager.default, base = root()
        defer { try? fm.removeItem(at: base) }
        let library = base.appendingPathComponent("library"), source = base.appendingPathComponent("screenshots")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        try await store.setCapturePaused(true)
        func host() -> TrayModule {
            let tray = TrayModule(productAttachments: true) { change, error in
                TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                          pin: { throw LibraryError.incompatible }, permission: { _,_ in .denied }, notify: change, report: error)
            }
            tray.captureLocation = { Location(source) }
            return tray
        }
        let initial = host()
        try initial.start(); await initial.connect()
        #expect(!initial.collectionEnabled)
        #expect(try await store.capturePaused())
        await initial.collect(from: source)
        try #require(initial.collectionEnabled && initial.hasSavedCollection)
        #expect(try await !store.capturePaused())
        initial.stop(); await initial.finishStopping()
        let next = host()
        try next.start(); await next.connect()
        try #require(next.collectionEnabled)
        let consentURL = CaptureFolderConsent.location(in: library)
        let savedConsent = library.appendingPathComponent("saved-capture-consent.json")
        try fm.moveItem(at: consentURL, to: savedConsent)
        try fm.createDirectory(at: consentURL, withIntermediateDirectories: false)
        next.stopCollecting()
        #expect(!next.collectionEnabled && next.hasSavedCollection)
        #expect(next.issue?.contains("未能移除保存的目录授权") == true)
        try fm.removeItem(at: consentURL)
        try fm.moveItem(at: savedConsent, to: consentURL)
        next.stopCollecting()
        #expect(next.issue == nil && !next.hasSavedCollection && next.active && next.connected)
        next.stop(); await next.finishStopping()
        let final = host()
        try final.start(); await final.connect()
        #expect(!final.collectionEnabled && !final.hasSavedCollection)
        #expect(try CaptureFolderConsent.read(in: library) == nil)
        final.stop(); await final.finishStopping()
    }

    @Test func liveDirectoryChangePausesUntilOriginalPickerGrantCanBeRechecked() async throws {
        let fm = FileManager.default, base = root()
        defer { try? fm.removeItem(at: base) }
        let library = base.appendingPathComponent("library"), source = base.appendingPathComponent("screenshots")
        let other = base.appendingPathComponent("other")
        for directory in [source, other] { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        let location = Location(source)
        let tray = TrayModule(productAttachments: true) { change, error in
            TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                      pin: { throw LibraryError.incompatible }, permission: { _,_ in .denied }, notify: change, report: error)
        }
        tray.captureLocation = { location }
        try tray.start(); await tray.connect()
        await tray.collect(from: source)
        try #require(tray.collectionEnabled)
        await location.update(other)
        #expect(!tray.collectionEnabled && tray.hasSavedCollection)
        await tray.recheckCollection()
        #expect(!tray.collectionEnabled && tray.hasSavedCollection)
        let original = try #require(try CaptureFolderConsent.read(in: library))
        #expect(original.resolves(source) && !original.resolves(other))
        await location.update(source)
        await tray.recheckCollection()
        #expect(tray.collectionEnabled)
        #expect(try await store.assets().isEmpty)
        try fm.createDirectory(at: library.appendingPathComponent(TrayDisplayPreferences.filename), withIntermediateDirectories: false)
        tray.setScreenshotDisplaySeconds(60)
        let preferencesIssue = try #require(tray.preferencesIssue)
        await location.update(other)
        #expect(!tray.collectionEnabled && tray.hasSavedCollection && tray.issue != nil && tray.issue != preferencesIssue)
        tray.stopCollecting()
        #expect(tray.issue == preferencesIssue && tray.preferencesIssue == preferencesIssue)
        #expect(!tray.hasSavedCollection && tray.active && tray.connected)
        #expect(try CaptureFolderConsent.read(in: library) == nil)
        tray.stop(); await tray.finishStopping()
    }

    @Test func replacedOrRenamedDirectoryNeverInheritsPriorPickerConsent() throws {
        let fm = FileManager.default, base = root()
        defer { try? fm.removeItem(at: base) }
        let source = base.appendingPathComponent("screenshots")
        let alias = base.appendingPathComponent("alias")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let consent = try CaptureFolderConsent(selected: source)
        try consent.save(in: base)
        try fm.moveItem(at: source, to: base.appendingPathComponent("moved"))
        try fm.createDirectory(at: source, withIntermediateDirectories: false)
        let reopened = try #require(try CaptureFolderConsent.read(in: base))
        #expect(!reopened.resolves(source))
        #expect(throws: (any Error).self) { try reopened.directory() }
        try fm.createSymbolicLink(at: alias, withDestinationURL: source)
        #expect(throws: (any Error).self) { try CaptureFolderConsent(selected: alias) }
    }
}

extension TrayDomainTests {
    @Test(arguments: [ReceiptOutcome.inputTriggered, .unknown, .definitiveFailure, .verifiedReady])
    func aNewUserClickCanReuseAnyFinishedOrdinaryInput(_ outcome: ReceiptOutcome) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "reusable", fileName: "one.png", sha256: String(repeating: "a", count: 64),
            byteCount: 7, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let first = try await store.importAsset(image)
        let media = dir.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: media.appendingPathComponent(image.fileName))
        // A removed product-level switch is not a persistent permission denial.
        try await store.saveCheckpoint(Data([0]), for: "nearpane-draft-attachments-enabled-v1")
        let transport = Transport()
        await transport.configure(outcome)
        let tray = TrayModule(productAttachments: true) { changed, report in
            let owner = TrayOwner(store: store, root: dir, adapter: OrdinaryFileInput(transport: transport),
                policy: .init(), captureEntry: true,
                pin: { Task { try await transport.captureTarget() } },
                permission: { _, _ in .unavailable }, permissionAtInput: true, notify: changed, report: report)
            owner.resolvesAttachmentTargetsOnClick = true
            owner.permissionSessionForClick = { "test" }
            return owner
        }
        try tray.start(); await tray.connect()
        #expect(await tray.refreshAttachmentAccess())
        #expect(tray.automationPermissionStatus.contains("暂不可核实") && tray.mayAttach)
        func finishInput() async throws {
            // finishPress admits a current click before the independent input
            // returns. Inspect a finished call, including its published row.
            let deadline = ContinuousClock.now + .seconds(2)
            while await tray.updateRequiresTrayToFinish(), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            try #require(await !tray.updateRequiresTrayToFinish())
            await tray.refresh()
        }
        let press = try #require(tray.beginPress(first))
        await tray.finishPress(press)
        try await finishInput()
        let afterFirst = try #require(try await store.asset(id: image.id))
        let previous = try #require(afterFirst.activeOperationID)
        if outcome == .definitiveFailure {
            #expect(afterFirst.visibility == .visible && tray.visibleIDs.contains(image.id))
            #expect(afterFirst.visibilityReason == .userRestored)
        }
        #expect(await transport.appends == 1)
        await transport.configure(.verifiedReady)
        let nextRow = try #require(tray.warehouseRows.first { $0.id == image.id })
        let next = try #require(tray.beginPress(nextRow))
        await tray.finishPress(next)
        try await finishInput()
        let afterNext = try #require(try await store.asset(id: image.id))
        #expect(await transport.appends == 2)
        #expect(afterNext.activeOperationID != previous)
        #expect(afterNext.sequence == first.sequence && afterNext.image == first.image)
        #expect(try Data(contentsOf: media.appendingPathComponent(image.fileName)) == Data("fixture".utf8))
        tray.stop(); await tray.finishStopping()
    }

    @Test func feedbackRetryStartsOneNewAttemptAndCannotReplayItsLaterUnknownResult() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "feedback-retry", fileName: "retry.png", sha256: String(repeating: "a", count: 64),
            byteCount: 7, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let media = dir.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let bytes = Data("fixture".utf8)
        try bytes.write(to: media.appendingPathComponent(image.fileName))
        let transport = Transport()
        await transport.configure(.definitiveFailure)
        let tray = TrayModule(productAttachments: true) { changed, report in
            TrayOwner(store: store, root: dir, adapter: transport, policy: .init(), captureEntry: true,
                pin: { Task { try await transport.captureTarget() } },
                permission: { _, _ in .granted }, notify: changed, report: report)
        }
        try tray.start(); await tray.connect()
        defer { tray.stop() }
        let press = try #require(tray.beginPress(row))
        await tray.finishPress(press)
        let previous = try #require(try await store.asset(id: image.id)?.activeOperationID)
        #expect(tray.boardFeedbackRecovery == .retryAttachment(image.id))
        #expect(await transport.appends == 1)

        await transport.configure(.unknown)
        await tray.recoverFromBoardFeedback(.retryAttachment(image.id))
        let retried = try #require(try await store.asset(id: image.id))
        #expect(retried.activeOperationID != previous && retried.status == .unknown)
        #expect(retried.image == image)
        #expect(await transport.appends == 2)
        #expect(tray.boardFeedback != nil && tray.boardFeedbackRecovery == nil)
        await tray.recoverFromBoardFeedback(.retryAttachment(image.id))
        #expect(await transport.appends == 2)
        #expect(try Data(contentsOf: media.appendingPathComponent(image.fileName)) == bytes)
        tray.stop(); await tray.finishStopping()
    }

    @Test func normalClickShowsDomainReceiptAndRestartOnlyReadsTheSelectedAsset() async throws {
        for outcome in [ReceiptOutcome.inputTriggered, .uploadStarted, .unknown, .definitiveFailure, .verifiedReady] {
            let dir = root()
            defer { try? FileManager.default.removeItem(at: dir) }
            let db = dir.appendingPathComponent("queue.sqlite")
            let transport = Transport()
            await transport.configure(outcome)
            var checks = 0, captures = 0
            func module(_ store: QueueStore) -> TrayModule {
                TrayModule(productAttachments: true) { change, report in
                    TrayOwner(store: store, root: dir, adapter: transport, policy: .init(), captureEntry: true,
                        pin: { captures += 1; return Task { try await transport.captureTarget() } },
                        permission: { _,_ in checks += 1; return .granted }, notify: change, report: report)
                }
            }
            let store = try QueueStore(databaseURL: db, mode: .simulation)
            let image = ImportedAsset(sourceKey: "controlled", fileName: "one.png", sha256: String(repeating: "a", count: 64),
                                      byteCount: 7, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
            _ = try await store.importAsset(image)
            let media = dir.appendingPathComponent("media")
            try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: media.appendingPathComponent(image.fileName))
            let tray = module(store)
            try tray.start()
            await tray.connect()
            // A fresh product profile accepts the user's click without a second
            // settings opt-in. Opening it still performs no attachment input.
            #expect(tray.mayAttach && checks == 0 && captures == 0)
            let pressRow = try #require(tray.rows.first)
            let press = try #require(tray.beginPress(pressRow))
            await tray.finishPress(press)
            let asset = try #require(try await store.asset(id: image.id))
            let operation = try #require(asset.activeOperationID)
            let expected: String
            switch outcome {
            case .inputTriggered: expected = "已提交附加"
            case .unknown: expected = "暂未确认结果"
            case .uploadStarted: expected = "已交给草稿"
            case .verifiedReady: expected = "已附加到草稿"
            default: expected = "未能附加"
            }
            #expect(tray.attachmentFeedback?.contains(expected) == true)
            if outcome == .unknown || outcome == .definitiveFailure {
                #expect(tray.boardFeedback == tray.attachmentFeedback)
                #expect(tray.feedbackHeight > 0)
            } else {
                #expect(tray.boardFeedback == nil)
                #expect(tray.feedbackHeight == 0)
            }
            #expect(tray.boardFeedbackRecovery == (outcome == .definitiveFailure ? .retryAttachment(image.id) : nil))
            if outcome == .unknown {
                // A stale button from a preceding failed result must not replay
                // an unconfirmed write. Clicking the image remains a new intent.
                await tray.recoverFromBoardFeedback(.retryAttachment(image.id))
            }
            #expect(await transport.appends == 1)
            #expect(captures == 1)
            if outcome == .inputTriggered {
                let persisted = try #require(try await store.receipt(for: operation))
                #expect(persisted.outcome == .inputTriggered && persisted.belongsToOriginalDraft)
                #expect(!persisted.positiveReady && !persisted.safeToRetry)
                #expect(try await store.operation(id: operation)?.phase == .unknown)
                #expect(try await store.uploadStartReceipt(for: operation) == nil)
                let history = try #require(try await store.historySnapshot().first { $0.record.id == image.id })
                let entry = ScreenshotArchiveEntry(history, policy: .init(), mode: .simulation)
                #expect(entry.attachment == ProductAttachmentPresentation.submitted)
                #expect(tray.attachmentFeedback?.contains("结果未知") == false)
                #expect(try await store.receipt(for: operation) == persisted)
            }
            if outcome == .uploadStarted {
                // The web handoff retains START while its final remote outcome
                // remains unknown. Present the known handoff, not a false error.
                try await store.markUnknown(operation, reason: "Handed to the draft; final outcome unconfirmed")
                await tray.refresh()
                #expect(try await store.operation(id: operation)?.phase == .unknown)
                #expect(try await store.receipt(for: operation)?.positiveReady == false)
                #expect(tray.attachmentFeedback?.contains("已交给草稿，请在草稿中查看。") == true)
                #expect(tray.attachmentFeedback?.contains("结果未知") == false)
                let history = try #require(try await store.historySnapshot().first { $0.record.id == image.id })
                #expect(history.attachmentState == .handedOff)
                let entry = ScreenshotArchiveEntry(history, policy: .init(), mode: .simulation)
                #expect(entry.attachment == "已交给草稿，请在草稿中查看。")
            }
            tray.stop()
            await tray.finishStopping()
            let beforeChecks = checks, beforeObservations = await transport.observations
            let reopened = try QueueStore(databaseURL: db, mode: .simulation)
            let next = module(reopened)
            try next.start()
            await next.connect()
            #expect(next.mayAttach && next.attachmentFeedback?.contains(expected) == true)
            #expect(next.boardFeedback == nil)
            #expect(next.feedbackHeight == 0)
            #expect(try await reopened.asset(id: image.id)?.activeOperationID == operation)
            #expect(checks == beforeChecks && captures == 1)
            #expect(await transport.observations == beforeObservations)
            #expect(await transport.appends == 1)
            await next.disableAttachments()
            next.stop(); await next.finishStopping()
            try next.start(); await next.connect()
            #expect(!next.mayAttach && next.attachmentFeedback?.contains(expected) == true)
            #expect(next.boardFeedback == nil)
            next.stop(); await next.finishStopping()
        }
    }

    @Test func oneThumbnailClickPinsTheDraftBeforeCaptureExitAndAttachesTheOriginalOnce() async throws {
        _ = NSApplication.shared
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = dir.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let file = media.appendingPathComponent("frame.png")
        try makePNG(file)
        let bytes = try Data(contentsOf: file)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let row = try await store.importAsset(.init(sourceKey: "frame", fileName: "frame.png",
            sha256: digest, byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 17,
            mediaType: "image/png", origin: .synthetic))
        let transport = Transport()
        await transport.configure(.verifiedReady)
        let environment = FeedbackCaptureEnvironment()
        let display = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 1)
        let controller = InteractiveScreenshotController(outputDirectory: dir.appendingPathComponent("captures"),
            permission: environment, capturer: environment, displays: { [display] }, windows: { [] }, presentsPanels: false)
        var bindings = 0
        let tray = TrayModule(productAttachments: true) { changed, report in
            TrayOwner(store: store, root: dir, adapter: transport, policy: .init(), captureEntry: true,
                defaultMode: .region, makeInteractiveCapture: { _ in controller }, pin: {
                    #expect(controller.isActive)
                    bindings += 1
                    return Task { try await transport.captureTarget() }
                }, permission: { _, _ in .granted }, notify: changed, report: report)
        }
        try tray.start()
        await tray.connect()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        let thumbnail = ThumbnailHit.HitView(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        panel.contentView = thumbnail
        defer { thumbnail.abort(); panel.close(); tray.stop() }
        thumbnail.configure(row: row, module: tray)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: 10, y: 20), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        tray.startBoardCapture()
        thumbnail.mouseButtonIsDown = { true }
        thumbnail.mouseReleaseCount = { 40 }
        thumbnail.mouseDown(with: try event(.leftMouseDown))
        #expect(controller.isActive && bindings == 1)
        // The physical release can be visible before AppKit dispatches it.
        thumbnail.mouseButtonIsDown = { false }
        thumbnail.mouseReleaseCount = { 41 }
        #expect(await tray.updateRequiresTrayToFinish())
        #expect(thumbnail.held?.id == row.id && tray.pointer.isHolding)
        thumbnail.mouseUp(with: try event(.leftMouseUp))
        #expect(!controller.isActive && !tray.captureSessionActive)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while tray.attachmentFeedback?.contains("已附加到草稿") != true, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await transport.appends == 1)
        #expect(bindings == 1 && tray.attachmentFeedback?.contains("已附加到草稿") == true)
        let operationID = try #require(try await store.asset(id: row.id)?.activeOperationID)
        let operation = try #require(try await store.operation(id: operationID))
        let target = await transport.target
        #expect(operation.target == target)
        #expect(try Data(contentsOf: file) == bytes)
        await thumbnail.dragLoad?.value
    }

    @Test(arguments: DelayedAttachmentFeedback.allCases)
    private func captureSupersedesPendingAttachmentPresentationWithoutLosingItsResult(_ delayed: DelayedAttachmentFeedback) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = dir.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: media.appendingPathComponent("frame.png"))
        let row = try await store.importAsset(.init(sourceKey: "frame", fileName: "frame.png", sha256: String(repeating: "a", count: 64),
            byteCount: 7, pixelWidth: 20, pixelHeight: 10, mediaType: "image/png", origin: .synthetic))
        let adapter = GatedFileInput(), environment = FeedbackCaptureEnvironment()
        let display = InteractiveScreenshotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            quartzFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 1)
        let controller = InteractiveScreenshotController(outputDirectory: dir.appendingPathComponent("captures"),
            permission: environment, capturer: environment, displays: { [display] }, windows: { [] }, presentsPanels: false)
        var releasePin: CheckedContinuation<Void, Never>?
        let tray = TrayModule(productAttachments: true) { change, report in
            TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true, defaultMode: .region,
                makeInteractiveCapture: { _ in controller }, pin: { Task { @MainActor in
                    if delayed != .receipt { await withCheckedContinuation { releasePin = $0 } }
                    if delayed == .targetFailure { throw LibraryError.incompatible }
                    return try await adapter.captureTarget()
                } }, permission: { _, _ in .granted }, notify: change, report: report)
        }
        try tray.start(); await tray.connect(); await tray.authorizeAttachments()
        let press = try #require(tray.beginPress(row))
        let finishing = Task { @MainActor in await tray.finishPress(press) }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        if delayed == .receipt {
            while await !adapter.waiting, ContinuousClock.now < deadline { await Task.yield() }
            try #require(await adapter.waiting)
            await tray.refresh()
            #expect(tray.attachmentFeedback != nil && tray.boardFeedback == nil)
        } else {
            while releasePin == nil, ContinuousClock.now < deadline { await Task.yield() }
            try #require(releasePin != nil)
        }
        tray.toggleMenu()
        #expect(controller.isActive && tray.captureSelection == .region && tray.boardFeedback == nil)
        #expect(tray.feedbackHeight == 0)
        tray.capture(.fullScreen)
        #expect(tray.captureSelection == .fullScreen && tray.boardFeedback == nil)
        // Finish the newer capture BEFORE the older target/receipt returns.
        // Merely hiding text while captureSelection != nil would fail this case.
        tray.collapseMenu()
        #expect(!controller.isActive && tray.captureSelection == nil)
        var newerIssue: String?
        if delayed == .targetFailure {
            // A genuinely newer settings failure must remain visible when the
            // older attachment target subsequently fails to resolve.
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("capture-entry-settings.json"),
                                                    withIntermediateDirectories: false)
            tray.setDefaultCapture(.window)
            newerIssue = try #require(tray.issue)
            #expect(newerIssue?.contains("默认截图方式") == true && tray.boardFeedback == newerIssue)
        }
        releasePin?.resume(); releasePin = nil
        await finishing.value
        if delayed == .targetFailure {
            #expect(tray.issue == newerIssue)
            #expect(try await store.asset(id: row.id)?.activeOperationID == nil)
            #expect(await adapter.attempts == 0)
        } else {
            let pendingDeadline = ContinuousClock.now.advanced(by: .seconds(3))
            while await !adapter.waiting, ContinuousClock.now < pendingDeadline { await Task.yield() }
            try #require(await adapter.waiting)
            await adapter.release()
            let drainDeadline = ContinuousClock.now.advanced(by: .seconds(3))
            while await tray.updateRequiresTrayToFinish(), ContinuousClock.now < drainDeadline { await Task.yield() }
            #expect(await !tray.updateRequiresTrayToFinish())
            await tray.refresh()
            #expect(tray.attachmentFeedback?.contains("暂未确认结果") == true)
            let operation = try #require(try await store.asset(id: row.id)?.activeOperationID)
            #expect(try await store.operation(id: operation)?.phase == .unknown)
            #expect(await adapter.attempts == 1)
        }
        #expect(tray.boardFeedback == newerIssue)
        tray.stop(); await tray.finishStopping()
    }

    @Test func settingsAuthorizationExcludesHeadlessBrowsersWithoutGuessingBetweenInteractiveInstances() throws {
        func candidate(_ pid: pid_t, _ arguments: [String]?) -> TrayPermissionBrowserSelection.Candidate {
            .init(identity: PermissionBrowserIdentity(pid: pid, launched: Date(timeIntervalSince1970: Double(pid))),
                  headless: arguments.map(TrayPermissionBrowserSelection.hasHeadlessSwitch))
        }
        let headless = candidate(82376, ["Chrome", "--headless=new", "--remote-debugging-port=9333"])
        let interactive = candidate(87774, ["Chrome", "--no-startup-window"])
        let secondInteractive = candidate(87775, ["Chrome", "--user-data-dir=another-profile"])
        #expect(TrayPermissionBrowserSelection.select([headless, interactive], foregroundPID: 34446) == interactive.identity)
        #expect(TrayPermissionBrowserSelection.select([headless], foregroundPID: 34446) == nil)
        #expect(TrayPermissionBrowserSelection.select([interactive, secondInteractive], foregroundPID: 34446) == nil)
        #expect(TrayPermissionBrowserSelection.select([interactive, secondInteractive], foregroundPID: 87774) == interactive.identity)
        #expect(TrayPermissionBrowserSelection.select([candidate(82376, nil), interactive], foregroundPID: 34446) == nil)

        // An environment value or an argument after "--" must not masquerade as a launch switch.
        var argc: Int32 = 2
        var raw = withUnsafeBytes(of: &argc) { Array($0) }
        raw += Array("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome\0\0Chrome\0--no-startup-window\0EXAMPLE=--headless=new\0".utf8)
        let arguments = try #require(TrayPermissionBrowserSelection.launchArguments(raw))
        #expect(arguments == ["Chrome", "--no-startup-window"])
        #expect(!TrayPermissionBrowserSelection.hasHeadlessSwitch(arguments))
        #expect(!TrayPermissionBrowserSelection.hasHeadlessSwitch(["Chrome", "--", "--headless=new"]))
    }

    @Test func attachmentSettingsRequestsSystemConsentOnlyAfterAnUndecidedPassiveCheck() async {
        actor Checker: AutomationPermissionChecking {
            let current: AutomationPermissionState
            var flags: [Bool] = [], sessions: [String?] = []
            init(_ current: AutomationPermissionState) { self.current = current }
            func check(askUserIfNeeded: Bool) async -> AutomationPermissionState {
                await check(askUserIfNeeded: askUserIfNeeded, expectedSession: nil)
            }
            func check(askUserIfNeeded: Bool, expectedSession: String?) async -> AutomationPermissionState {
                flags.append(askUserIfNeeded)
                sessions.append(expectedSession)
                return askUserIfNeeded ? .granted : current
            }
        }
        for current: AutomationPermissionState in [.granted, .denied, .browserNotRunning, .browserNotInstalled, .unavailable, .notRequested] {
            let checker = Checker(current)
            let check = TrayOwner.attachmentPermission(executorAvailable: true, mayPrompt: true, checker: checker)
            let result = await check(true, "original")
            let expectedFlags = current == .notRequested ? [false, true] : [false]
            #expect(result == (current == .notRequested ? .granted : current))
            #expect(await checker.flags == expectedFlags)
            #expect(await checker.sessions == expectedFlags.map { _ in "original" })
        }
        let checker = Checker(.notRequested)
        let ordinary = TrayOwner.attachmentPermission(executorAvailable: true, mayPrompt: true, checker: checker)
        let acceptance = TrayOwner.attachmentPermission(executorAvailable: true, mayPrompt: false, checker: checker)
        let unavailable = TrayOwner.attachmentPermission(executorAvailable: false, mayPrompt: true, checker: checker)
        #expect(await ordinary(false, "click") == .notRequested)
        #expect(await acceptance(true, "acceptance") == .notRequested)
        #expect(await unavailable(true, nil) == .unavailable)
        #expect(await checker.flags == [false, false])
        #expect(await checker.sessions == ["click", "acceptance"])
    }

    @Test func browserAvailabilityAndSystemConsentRemainDistinctAcrossRestart() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("queue.sqlite"), transport = Transport()
        var checks = 0, pins = 0, state: AutomationPermissionState = .notRequested
        func module() throws -> TrayModule {
            let store = try QueueStore(databaseURL: db, mode: .simulation)
            return TrayModule(productAttachments: true) { change, report in
                TrayOwner(store: store, root: dir, adapter: transport, policy: .init(), captureEntry: true,
                          pin: { pins += 1; return Task { try await transport.captureTarget() } },
                          permission: { _,_ in checks += 1; return state }, notify: change, report: report)
            }
        }
        let first = try module()
        try first.start(); await first.connect()
        for (result, reason): (AutomationPermissionState, String) in [
            (.notRequested, "尚未授予"), (.denied, "系统设置"), (.browserNotInstalled, "未找到 Chrome"),
            (.unavailable, "无法核实"), (.browserNotRunning, "请打开 Chrome")
        ] {
            state = result
            await first.authorizeAttachments()
            #expect(first.attachmentAccessNotice?.contains(reason) == true)
            #expect(!first.mayAttach && first.savedAttachmentConsent)
        }
        state = .granted
        await first.authorizeAttachments()
        #expect(first.mayAttach && first.savedAttachmentConsent)
        state = .browserNotRunning
        await first.authorizeAttachments()
        #expect(!first.mayAttach && first.savedAttachmentConsent)
        first.stop(); await first.finishStopping()
        let before = checks, next = try module()
        try next.start(); await next.connect()
        #expect(!next.mayAttach && next.savedAttachmentConsent && checks == before)
        state = .granted
        await next.refreshAttachmentAccess()
        #expect(next.mayAttach && next.attachmentAccessNotice == nil)
        await next.disableAttachments()
        #expect(!next.savedAttachmentConsent && !next.mayAttach && pins == 0)
        #expect(await transport.appends == 0)
        next.stop(); await next.finishStopping()
    }

    @Test func firstConsentRequiresTheMatchingPhysicalReleaseInsideTheThumbnail() async throws {
        _ = NSApplication.shared
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "mouse-consent", fileName: "one.png", sha256: String(repeating: "a", count: 64),
                                  byteCount: 7, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let transport = Transport()
        var requests = 0
        let tray = TrayModule(productAttachments: true) { change, report in
            let owner = TrayOwner(store: store, root: dir, adapter: transport, policy: .init(), captureEntry: true,
                pin: { throw DraftAutomationUnavailable(state: .notRequested) },
                permission: { ask, session in
                    if ask { requests += 1 }
                    #expect(session == "selected-browser")
                    return .granted
                }, notify: change, report: report)
            owner.resolvesAttachmentTargetsOnClick = true
            owner.permissionSessionForClick = { "selected-browser" }
            return owner
        }
        try tray.start(); await tray.connect()
        let window = NSWindow(contentRect: NSRect(x: 10_000, y: 10_000, width: 140, height: 60),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hit = ObservedThumbnailDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        window.contentView?.addSubview(hit)
        window.orderFront(nil)
        defer {
            hit.abort(); hit.cancelOriginalPreparation()
            window.orderOut(nil); window.close(); tray.stop()
        }
        hit.configure(row: row, module: tray)
        func event(_ type: NSEvent.EventType, x: CGFloat = 15) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        for interruption in ["outside", "drag", "hidden"] {
            NSApp.sendEvent(try event(.leftMouseDown))
            try #require(hit.held?.requestsAttachmentAccess == true && tray.pointer.isHolding)
            if interruption == "hidden" { tray.surfaceHidden(true); tray.surfaceHidden(false) }
            if interruption == "drag" { NSApp.sendEvent(try event(.leftMouseDragged, x: 35)) }
            NSApp.sendEvent(try event(.leftMouseUp, x: interruption == "outside" ? 125 : 35))
            #expect(hit.held == nil && !tray.pointer.isHolding && requests == 0)
            if interruption == "drag" {
                // No await between down and up: the original is still cold.
                // A cancelled hover read cannot leave a busy badge behind.
                hit.cancelOriginalPreparation()
                #expect(tray.dragBadge(for: row.id) == "请重试")
                #expect(tray.dragNotice(for: row.id)?.contains("未拖出") == true)
                #expect(hit.launches.isEmpty)
            }
        }
        NSApp.sendEvent(try event(.leftMouseDown))
        try #require(tray.pointer.isHolding && requests == 0)
        NSApp.sendEvent(try event(.leftMouseUp))
        let deadline = ContinuousClock.now + .seconds(2)
        while tray.boardFeedback != AttachmentAccessPrompt.afterGrant(item: "截图"),
              ContinuousClock.now < deadline { await Task.yield() }
        #expect(requests == 1 && !tray.pointer.isHolding)
        #expect(tray.dragNotice(for: row.id) == nil)
        #expect(tray.boardFeedback == AttachmentAccessPrompt.afterGrant(item: "截图"))
        #expect(await transport.appends == 0)
        #expect(try await store.asset(id: image.id)?.activeOperationID == nil)
    }

    @Test(arguments: [false, true])
    func grantWithoutAPinnedDraftCannotReplayIntoAnotherTabOfTheSameBrowser(initiallyDisabled: Bool) async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "click-consent", fileName: "one.png", sha256: String(repeating: "a", count: 64),
                                  byteCount: 7, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let media = dir.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data("fixture".utf8).write(to: media.appendingPathComponent(image.fileName))
        let transport = Transport()
        var state = AutomationPermissionState.notRequested, pins = 0, requests = [Bool]()
        let tray = TrayModule(productAttachments: true) { change, report in
            let owner = TrayOwner(store: store, root: dir, adapter: transport, policy: .init(), captureEntry: true,
                pin: {
                    pins += 1
                    guard state == .granted else { throw DraftAutomationUnavailable(state: state) }
                    return Task { try await transport.captureTarget() }
                }, permission: { ask, session in
                    requests.append(ask)
                    #expect(session == "test")
                    if ask { state = .granted }
                    return state
                }, notify: change, report: report)
            owner.permissionSessionForClick = { "test" }
            return owner
        }
        try tray.start(); await tray.connect()
        if initiallyDisabled {
            await tray.disableAttachments()
            await tray.refreshAttachmentAccess()
            #expect(!tray.mayAttach && requests.isEmpty)
        }
        let dragged = try #require(tray.beginPress(row))
        #expect(dragged.requestsAttachmentAccess && requests.isEmpty)
        tray.cancelPress(dragged)
        await tray.finishPress(dragged)
        #expect(requests.isEmpty)
        let clicked = try #require(tray.beginPress(row))
        await tray.finishPress(clicked)
        let permissionDeadline = ContinuousClock.now + .seconds(2)
        while tray.boardFeedback != AttachmentAccessPrompt.afterGrant(item: "截图"),
              ContinuousClock.now < permissionDeadline { await Task.yield() }
        try #require(tray.mayAttach)
        #expect(tray.boardFeedback == AttachmentAccessPrompt.afterGrant(item: "截图"))
        #expect(requests.filter { $0 } == [true])
        #expect(pins == (initiallyDisabled ? 0 : 1))
        #expect(await transport.appends == 0)
        #expect(try await store.asset(id: image.id)?.activeOperationID == nil)
        #expect(tray.visibleIDs.contains(image.id))
        // The first real press with access still delivers exactly once.
        let selected = try #require(tray.beginPress(row))
        await tray.finishPress(selected)
        let deadline = ContinuousClock.now + .seconds(2)
        while await transport.appends == 0, ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(requests.filter { $0 } == [true])
        #expect(pins == (initiallyDisabled ? 1 : 2))
        #expect(await transport.appends == 1)
        #expect(try await store.asset(id: image.id)?.activeOperationID != nil)
        #expect(tray.visibleIDs == [image.id])
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: [false, true])
    func aLatePermissionReplyCannotReenableAttachmentsAfterExplicitDisable(readOnly: Bool) async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let entered = AsyncStream<Void>.makeStream()
        var answer: CheckedContinuation<AutomationPermissionState, Never>?
        let tray = TrayModule(productAttachments: true) { change, report in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                      pin: { throw LibraryError.incompatible }, permission: { _,_ in
                          await withCheckedContinuation { answer = $0; entered.continuation.yield() }
                      }, notify: change, report: report)
        }
        try tray.start(); await tray.connect()
        let checking = Task {
            if readOnly { _ = await tray.refreshAttachmentAccess() }
            else { await tray.authorizeAttachments() }
        }
        var entry = entered.stream.makeAsyncIterator()
        _ = try #require(await entry.next())
        await tray.disableAttachments()
        try #require(answer).resume(returning: .granted)
        await checking.value
        #expect(!tray.mayAttach && !tray.savedAttachmentConsent)
        tray.disconnect(); await tray.connect()
        #expect(!tray.mayAttach && !tray.savedAttachmentConsent)
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: [false, true])
    func aSuspendedPermissionCheckDoesNotKeepTheStoppedLibraryLocked(readOnly: Bool) async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let entered = AsyncStream<Void>.makeStream()
        var answer: CheckedContinuation<AutomationPermissionState, Never>?
        let tray = TrayModule(productAttachments: true) { change, report in
            let library = try ExistingLibrary.open(dir, createIfMissing: true)
            return TrayOwner(store: library.store, root: dir, adapter: UnavailableAdapter(), policy: .init(),
                captureEntry: true, ownership: library.lock, pin: { throw LibraryError.incompatible },
                permission: { _, _ in
                    await withCheckedContinuation { answer = $0; entered.continuation.yield() }
                }, notify: change, report: report)
        }
        defer { answer?.resume(returning: .granted); tray.stop() }
        try tray.start(); await tray.connect()
        let checking = Task {
            if readOnly { _ = await tray.refreshAttachmentAccess() }
            else { await tray.authorizeAttachments(expectedSession: "fixture") }
        }
        var entry = entered.stream.makeAsyncIterator()
        _ = try #require(await entry.next())

        tray.stop(); await tray.finishStopping()
        // The system check is deliberately still suspended. A normal reopen
        // must succeed now, without waiting, retrying or force-closing a lock.
        let reopened = try ExistingLibrary.open(dir)
        #expect(!tray.active && !tray.connected && !tray.mayAttach)
        reopened.lock.close()

        let reply = try #require(answer)
        answer = nil
        reply.resume(returning: .granted)
        await checking.value
        #expect(!tray.active && !tray.connected && !tray.mayAttach && !tray.savedAttachmentConsent)
    }

    @Test func revokedAutomationRejectsHeldClicksAndSystemRestorationAutomaticallyRecovers() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "revoked", fileName: "one.png", sha256: String(repeating: "b", count: 64),
                                  byteCount: 5, pixelWidth: 8, pixelHeight: 8, mediaType: "image/png", origin: .synthetic)
        _ = try await store.importAsset(image)
        let transport = Transport()
        var state = AutomationPermissionState.granted, pins = 0
        let tray = TrayModule(productAttachments: true) { change, report in
            TrayOwner(store: store, root: dir, adapter: transport, policy: .init(), captureEntry: true,
                      pin: {
                          pins += 1
                          guard state == .granted else { throw DraftAutomationUnavailable(state: state) }
                          return Task { try await transport.captureTarget() }
                      }, permission: { _,_ in state }, notify: change, report: report)
        }
        try tray.start(); await tray.connect(); await tray.authorizeAttachments()
        let row = try #require(tray.rows.first)
        let held = try #require(tray.beginPress(row))
        state = .denied
        #expect(tray.beginPress(row) == nil && !tray.mayAttach && tray.savedAttachmentConsent)
        #expect(tray.attachmentAccessNotice?.contains("系统设置") == true)
        await tray.finishPress(held)
        let retry = try #require(tray.beginPress(row))
        #expect(retry.requestsAttachmentAccess && pins == 2)
        tray.cancelPress(retry)
        tray.disconnect(); await tray.connect()
        #expect(!tray.mayAttach && tray.savedAttachmentConsent && pins == 2)
        #expect(try await store.asset(id: image.id)?.activeOperationID == nil)
        #expect(await transport.appends == 0)
        state = .granted
        await tray.refreshAttachmentAccess()
        #expect(tray.mayAttach && tray.attachmentAccessNotice == nil)
        tray.stop(); await tray.finishStopping()
    }

    @Test func disconnectOrRevocationCannotFinishAHeldProductClick() async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let adapter = Transport()
        let image = ImportedAsset(sourceKey: "held", fileName: "held.png", sha256: String(repeating: "b", count: 64),
                                  byteCount: 5, pixelWidth: 8, pixelHeight: 8, mediaType: "image/png", origin: .synthetic)
        _ = try await store.importAsset(image)
        var revocations = 0
        let tray = TrayModule(productAttachments: true) { changed, reported in
            let owner = TrayOwner(store: store, root: dir, adapter: adapter, policy: .init(), captureEntry: true,
                pin: { Task { try await adapter.captureTarget() } }, permission: { _,_ in .granted }, notify: changed, report: reported)
            owner.cancelDraftSelections = { revocations += 1 }
            return owner
        }
        try tray.start(); await tray.connect(); await tray.authorizeAttachments()
        let heldRow = try #require(tray.rows.first)
        let held = try #require(tray.beginPress(heldRow))
        await tray.disableAttachments(); await tray.finishPress(held)
        #expect(revocations > 0 && !tray.mayAttach)
        #expect(try await store.asset(id: image.id)?.activeOperationID == nil)
        await tray.authorizeAttachments()
        let staleRow = try #require(tray.rows.first)
        let stale = try #require(tray.beginPress(staleRow))
        tray.disconnect(); await tray.connect(); await tray.finishPress(stale)
        #expect(await adapter.appends == 0)
        #expect(try await store.asset(id: image.id)?.activeOperationID == nil)
        tray.stop(); await tray.finishStopping()
    }
}


// Faults affect only a test-owned SQLite database. Exercise the production
// store and module instead of replacing their reads/writes with mock results.
private func mutateTrayFixture(_ database: URL, sql: String) throws {
    var handle: OpaquePointer?
    guard sqlite3_open_v2(database.path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
          let handle else { throw CocoaError(.fileReadUnknown) }
    defer { sqlite3_close(handle) }
    guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
        throw NSError(domain: "TrayFixtureSQLite", code: Int(sqlite3_errcode(handle)),
                      userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(handle))])
    }
}

extension ScreenshotArchiveDeletionTests {
    // Reuse the simulation transport and a real SQLite write fault. Neither
    // path submits anything to an external application or the user's Trash.
    @Test(arguments: [ReceiptOutcome.verifiedReady, .uploadStarted], [false, true])
    func deletingAfterHandoffPreservesTheTargetAndItsReceiptAcrossAFailedCommit(_ outcome: ReceiptOutcome, missing: Bool) async throws {
        try await verifyHandoffDeletion(outcome, missing: missing, legacyCleanup: false)
    }

    @Test func explicitDeleteDismissesTheStillVisibleHandoffAfterLegacyCleanup() async throws {
        try await verifyHandoffDeletion(.uploadStarted, missing: true, legacyCleanup: true)
    }

    private func verifyHandoffDeletion(_ outcome: ReceiptOutcome, missing: Bool, legacyCleanup: Bool) async throws {
        let dir = root()
        defer { try? FileManager.default.removeItem(at: dir) }
        let database = dir.appendingPathComponent("queue.sqlite")
        let store = try QueueStore(databaseURL: database, mode: .simulation)
        let id = UUID(), media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let source = media.appendingPathComponent(id.uuidString.lowercased() + ".png")
        let destination = dir.appendingPathComponent("draft-attachment.png")
        let trash = dir.appendingPathComponent("trashed-image.png")
        try makePNG(source)
        let bytes = try Data(contentsOf: source)
        let image = ImportedAsset(id: id, sourceKey: "handoff-" + id.uuidString, fileName: source.lastPathComponent,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let transport = Transport()
        await transport.configure(outcome)
        let tray = TrayModule(productAttachments: true) { changed, report in
            TrayOwner(store: store, root: dir, adapter: transport, policy: .init(), captureEntry: true,
                pin: { Task { try await transport.captureTarget() } },
                permission: { _, _ in .granted }, notify: changed, report: report)
        }
        tray.moveArchiveFileToTrash = { file in try FileManager.default.moveItem(at: file, to: trash) }
        try tray.start(); await tray.connect()
        let session = try #require(tray.archiveSession)
        let press = try #require(tray.beginPress(row))
        await tray.finishPress(press)
        let deadline = ContinuousClock.now + .seconds(2)
        while await tray.updateRequiresTrayToFinish(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await transport.appends == 1)
        let handed = try #require(try await store.asset(id: id))
        let operationID = try #require(handed.activeOperationID)
        if outcome == .uploadStarted {
            try await store.markUnknown(operationID, reason: "Draft received a copy; final outcome unknown")
        }
        try FileManager.default.copyItem(at: source, to: destination)
        let before = try #require(try await store.operation(id: operationID))
        let receipt = try #require(try await store.receipt(for: operationID))
        let uploadStart = try await store.uploadStartReceipt(for: operationID)
        let page = try await tray.archiveBatch(query: .init(), offset: 0, throughSequence: nil, session: session)
        var current = try #require(page.entries.first?.record)
        try #require(current.id == id)
        if outcome == .verifiedReady {
            #expect(handed.status == .used && receipt.positiveReady)
        } else {
            try #require(current.status == .unknown && before.phase == .unknown && uploadStart != nil)
            let history = try #require(try await store.historySnapshot().first)
            #expect(history.attachmentState == .handedOff && !history.isHandled)
        }
        if legacyCleanup {
            // Earlier maintenance could have retired the original just before
            // the draft's outcome became uncertain. Keep that decision visible
            // until the user explicitly asks to remove this archive item.
            let earlierTrash = dir.appendingPathComponent("legacy-trash.png")
            try FileManager.default.moveItem(at: source, to: earlierTrash)
            let oldBatch = UUID().uuidString
            try mutateTrayFixture(database, sql: "INSERT INTO retired_media(asset_id,batch) VALUES('\(id.uuidString)','\(oldBatch)')")
            let historical = try await tray.archiveBatch(query: .init(), offset: 0, throughSequence: page.throughSequence, session: session)
            try #require(historical.entries.map(\.id) == [id])
            current = try #require(historical.entries.first?.record)
            #expect(await tray.deleteArchiveImages([current], session: session) == [id])
            #expect(try Data(contentsOf: earlierTrash) == bytes)
        } else {
            if missing { try FileManager.default.removeItem(at: source) }
            try mutateTrayFixture(database, sql: """
                CREATE TRIGGER reject_retirement BEFORE INSERT ON retired_media
                BEGIN SELECT RAISE(ABORT, 'fixture retirement failed'); END;
                """)
            #expect(await !tray.deleteArchiveImage(current, session: session))
            #expect(try await !store.isRetiredMedia(id))
            #expect(try await tray.archivePage(offset: 0, session: session).entries.map(\.id) == [id])
            if !missing { #expect(try Data(contentsOf: source) == bytes) }
            let failed = try await tray.archiveBatch(query: .init(text: image.fileName), offset: 0,
                                                    throughSequence: page.throughSequence, session: session)
            #expect(failed.entries.map(\.id) == [id])
            #expect(!FileManager.default.fileExists(atPath: trash.path))
            #expect(try Data(contentsOf: destination) == bytes)
            try mutateTrayFixture(database, sql: "DROP TRIGGER reject_retirement")
            #expect(await tray.deleteArchiveImage(current, session: session))
        }
        #expect(try await store.isRetiredMedia(id))
        #expect(try await tray.archivePage(offset: 0, session: session).entries.isEmpty)
        let visible = try await tray.archiveBatch(query: .init(), offset: 0, throughSequence: page.throughSequence, session: session)
        #expect(visible.entries.isEmpty)
        #expect(try await tray.archiveEntry(id: id, session: session) == nil)
        #expect(!FileManager.default.fileExists(atPath: source.path))
        if missing { #expect(!FileManager.default.fileExists(atPath: trash.path)) }
        else { #expect(try Data(contentsOf: trash) == bytes) }
        #expect(try Data(contentsOf: destination) == bytes)
        #expect(try await store.operation(id: operationID) == before)
        #expect(try await store.receipt(for: operationID) == receipt)
        #expect(try await store.uploadStartReceipt(for: operationID) == uploadStart)
        #expect(await transport.appends == 1)
        tray.stop(); await tray.finishStopping()
    }
}

extension TrayDomainTests {
    @Test func transientWarehouseReadFailureKeepsImagesAndAnchorAndClearsOnlyItsOwnWarning() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let database = dir.appendingPathComponent("queue.sqlite")
        let store = try QueueStore(databaseURL: database, mode: .simulation)
        var reportIssue: ((String) -> Void)?
        let tray = TrayModule { changed, report in
            reportIssue = report
            return TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(),
                captureEntry: true, pin: { throw CancellationError() }, permission: { _, _ in .denied },
                notify: changed, report: report)
        }
        for index in 0..<24 {
            _ = try await store.importAsset(.init(sourceKey: "retained-\(index)", fileName: "retained-\(index).png",
                sha256: String(repeating: "a", count: 64), byteCount: 10, pixelWidth: 40, pixelHeight: 17,
                mediaType: "image/png", firstSeenAt: .now.addingTimeInterval(Double(index - 24)), origin: .synthetic))
        }
        try tray.start(); await tray.connect()
        let originalIDs = tray.warehouseRows.map(\.id), originalSlots = tray.slots
        let anchor = TrayWarehouseAnchor(slot: .shot(try #require(originalIDs.dropFirst(12).first)), offsetWithinRow: 7)
        tray.warehouseScrollAnchor = anchor
        tray.recordScrollOffset(621, browsing: true)
        for pass in 0..<2 {
            try mutateTrayFixture(database, sql: "ALTER TABLE assets RENAME TO unavailable_assets")
            await tray.refresh()
            #expect(tray.warehouseRows.map(\.id) == originalIDs && tray.slots == originalSlots)
            #expect(tray.warehouseScrollAnchor == anchor && tray.historyScrollOffset == 621 && tray.browsingWarehouse)
            #expect(tray.issue?.contains("暂时无法读取截图仓库") == true)
            #expect(tray.boardFeedbackRecovery == .reloadWarehouse)
            #expect(tray.boardFeedbackRecovery?.title == "重新读取")
            // The visible recovery retries only the read. A still-unavailable
            // store keeps both the content and the same usable recovery action.
            await tray.recoverFromBoardFeedback(.reloadWarehouse)
            #expect(tray.warehouseRows.map(\.id) == originalIDs && tray.slots == originalSlots)
            #expect(tray.warehouseScrollAnchor == anchor && tray.historyScrollOffset == 621)
            #expect(tray.boardFeedbackRecovery == .reloadWarehouse)
            if pass == 1 {
                reportIssue?("另一项操作尚未完成。")
                #expect(tray.boardFeedbackRecovery == nil)
            }
            try mutateTrayFixture(database, sql: "ALTER TABLE unavailable_assets RENAME TO assets")
            if pass == 0 { await tray.recoverFromBoardFeedback(.reloadWarehouse) }
            else {
                // An explanation superseded by another action cannot reuse
                // its stale recovery to clear the newer message.
                await tray.recoverFromBoardFeedback(.reloadWarehouse)
                #expect(tray.issue == "另一项操作尚未完成。")
                await tray.refresh()
            }
            #expect(tray.warehouseRows.map(\.id) == originalIDs && tray.slots == originalSlots)
            #expect(tray.warehouseScrollAnchor == anchor && tray.historyScrollOffset == 621 && tray.browsingWarehouse)
            #expect(tray.issue == (pass == 1 ? "另一项操作尚未完成。" : nil))
            #expect(tray.boardFeedbackRecovery == nil)
        }
        // A successful empty read still publishes genuine deletion.
        try mutateTrayFixture(database, sql: "DELETE FROM assets")
        await tray.refresh()
        #expect(tray.warehouseRows.isEmpty && tray.rows.isEmpty)
        tray.stop(); await tray.finishStopping()
    }

    @Test func completedDeletionCannotReofferItsCachedDragURLWhenTheNextReadFails() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let database = dir.appendingPathComponent("queue.sqlite")
        let store = try QueueStore(databaseURL: database, mode: .simulation)
        let media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let id = UUID()
        let original = media.appendingPathComponent(id.uuidString.lowercased() + ".png")
        try makePNG(original)
        let bytes = try Data(contentsOf: original)
        let image = ImportedAsset(id: id, sourceKey: "delete-read-fault", fileName: original.lastPathComponent,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), byteCount: Int64(bytes.count),
            pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let tray = TrayModule { changed, report in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try tray.start(); await tray.connect()
        let session = try #require(tray.archiveSession)
        #expect(await tray.archiveOriginalURL(image, session: session) == original)
        let moved = dir.appendingPathComponent("test-trash.png")
        tray.moveArchiveFileToTrash = { source in
            try FileManager.default.moveItem(at: source, to: moved)
            try mutateTrayFixture(database, sql: "ALTER TABLE assets RENAME TO unavailable_assets")
        }
        defer { try? mutateTrayFixture(database, sql: "ALTER TABLE unavailable_assets RENAME TO assets") }
        #expect(await tray.deleteArchiveImage(row, session: session))
        #expect(tray.issue?.contains("暂时无法读取截图仓库") == true)
        #expect(!tray.warehouseRows.contains { $0.id == row.id } && !tray.rows.contains { $0.id == row.id })
        #expect(tray.beginNativeDrag(row, session: session) == nil)
        #expect(try Data(contentsOf: moved) == bytes)
        try mutateTrayFixture(database, sql: "ALTER TABLE unavailable_assets RENAME TO assets")
        tray.stop(); await tray.finishStopping()
    }

    @Test func optionalFeedbackBookmarkFailureCannotCancelAnAuthorizedAttachment() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let database = dir.appendingPathComponent("queue.sqlite")
        let store = try QueueStore(databaseURL: database, mode: .simulation)
        let media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let file = media.appendingPathComponent("attachment.png")
        try makePNG(file)
        let bytes = try Data(contentsOf: file)
        let image = ImportedAsset(sourceKey: "feedback-write-fault", fileName: file.lastPathComponent,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let transport = Transport()
        await transport.configure(.verifiedReady)
        let tray = TrayModule(productAttachments: true) { changed, report in
            let owner = TrayOwner(store: store, root: dir, adapter: OrdinaryFileInput(transport: transport),
                policy: .init(), captureEntry: true, pin: { Task { try await transport.captureTarget() } },
                permission: { _, _ in .granted }, permissionAtInput: true, notify: changed, report: report)
            owner.resolvesAttachmentTargetsOnClick = true
            return owner
        }
        try tray.start(); await tray.connect()
        try mutateTrayFixture(database, sql: """
            CREATE TRIGGER reject_feedback_insert BEFORE INSERT ON checkpoints
            WHEN NEW.key = 'nearpane-last-selected-asset-v1'
            BEGIN SELECT RAISE(FAIL, 'synthetic optional feedback failure'); END;
            CREATE TRIGGER reject_feedback_update BEFORE UPDATE ON checkpoints
            WHEN NEW.key = 'nearpane-last-selected-asset-v1'
            BEGIN SELECT RAISE(FAIL, 'synthetic optional feedback failure'); END;
            """)
        let press = try #require(tray.beginPress(row))
        await tray.finishPress(press)
        let deadline = ContinuousClock.now + .seconds(2)
        while await tray.updateRequiresTrayToFinish(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await !tray.updateRequiresTrayToFinish())
        #expect(await transport.appends == 1)
        let delivered = try #require(try await store.asset(id: row.id))
        #expect(delivered.status == .used && delivered.image.sha256 == image.sha256)
        #expect(try Data(contentsOf: file) == bytes)
        #expect(try await store.checkpoint(for: "nearpane-last-selected-asset-v1") == nil)
        #expect(try await store.historySnapshot().filter { $0.operation != nil }.count == 1)
        tray.stop(); await tray.finishStopping()
    }
}


@MainActor private final class ObservedThumbnailDrag: ThumbnailHit.HitView {
    private(set) var launches: [(url: URL?, eventType: NSEvent.EventType, frame: CGRect)] = []
    override func startDragging(_ item: NSDraggingItem, event: NSEvent) {
        launches.append((item.item as? URL, event.type, item.draggingFrame))
    }
}

@MainActor private final class OtherClickTarget: NSView {
    private(set) var presses = 0
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { presses += 1 }
    override func mouseUp(with event: NSEvent) {}
}

extension TrayDomainTests {
    @Test(arguments: ["newPress", "hiddenSurface", "hiddenView", "buttonUp", "interruptedClick", "otherControl", "transparent", "inputSuppressed", "closedAndReopened"])
    func interruptedThumbnailCannotBorrowAnotherPressWhileTheOriginalLoads(interruption: String) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        func imported(_ name: String) async throws -> AssetRecord {
            try await store.importAsset(.init(sourceKey: name, fileName: name + ".png",
                sha256: String(repeating: name, count: 64), byteCount: 10, pixelWidth: 40, pixelHeight: 17,
                mediaType: "image/png", origin: .synthetic))
        }
        let first = try await imported("a")
        let second = try await imported("b")
        let tray = TrayModule(productAttachments: true) { changed, report in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try tray.start(); await tray.connect()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: 60),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let old = ObservedThumbnailDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        let next = ObservedThumbnailDrag(frame: NSRect(x: 110, y: 0, width: 100, height: 60))
        defer {
            for view in [old, next] { view.abort(); view.cancelOriginalPreparation(); _ = view.finishDrag([]) }
            window.close(); tray.stop()
        }
        window.contentView?.addSubview(old); window.contentView?.addSubview(next)
        window.center(); window.orderFront(nil)
        try #require(window.isVisible && old.window === window && next.window === window)
        old.configure(row: first, module: tray); next.configure(row: second, module: tray)
        old.mouseButtonIsDown = { true }; next.mouseButtonIsDown = { true }
        func event(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }

        old.mouseDown(with: try event(.leftMouseDown, 15))
        try #require(old.held?.id == first.id && tray.pointer.isHolding)
        if interruption != "interruptedClick" && interruption != "otherControl" {
            old.mouseDragged(with: try event(.leftMouseDragged, 40))
            try #require(old.held == nil && old.downPoint != nil && old.launches.isEmpty)
        }
        let firstURL = dir.appendingPathComponent("media/a.png")
        switch interruption {
        case "otherControl":
            // The old cell remains attached. No thumbnail sees the next press.
            let control = OtherClickTarget(frame: NSRect(x: 100, y: 0, width: 10, height: 60))
            window.contentView?.addSubview(control)
            #expect(await tray.updateRequiresTrayToFinish())
            NSApplication.shared.sendEvent(try event(.leftMouseDown, 105))
            NSApplication.shared.sendEvent(try event(.leftMouseUp, 105))
            #expect(control.presses == 1)
            #expect(old.held == nil && !tray.pointer.isHolding && tray.pressedThumbnail == nil)
            #expect(await !tray.updateRequiresTrayToFinish())
        case "transparent":
            window.alphaValue = 0
            window.alphaValue = 1
        case "inputSuppressed":
            window.ignoresMouseEvents = true
            window.ignoresMouseEvents = false
        case "closedAndReopened":
            window.orderOut(nil)
            window.orderFront(nil)
        case "hiddenSurface": tray.surfaceHidden(true); tray.surfaceHidden(false)
        case "hiddenView": old.isHidden = true; old.isHidden = false
        case "buttonUp":
            old.mouseButtonIsDown = { false }
            old.originalPrepared(firstURL)
            old.mouseButtonIsDown = { true }
        default: break
        }
        if interruption == "newPress" || interruption == "interruptedClick" {
            next.mouseDown(with: try event(.leftMouseDown, 130))
        }
        // No mouse-up reached the old view. A late read must never launch a
        // session, even after the same window and button are active again.
        old.originalPrepared(firstURL)
        #expect(old.downPoint == nil && old.launches.isEmpty && !tray.dragOriginalInUse(first.id))
        if next.downPoint == nil { next.mouseDown(with: try event(.leftMouseDown, 130)) }
        ThumbnailHit.dismantleNSView(old, coordinator: ())
        #expect(next.held?.id == second.id && tray.pointer.isHolding)

        // A layout change alone cannot convert a one-point movement into a drag.
        next.setFrameOrigin(CGPoint(x: 120, y: 0))
        next.mouseDragged(with: try event(.leftMouseDragged, 131))
        #expect(next.held?.id == second.id && tray.pointer.isHolding)
        next.mouseDragged(with: try event(.leftMouseDragged, 160))
        let secondURL = dir.appendingPathComponent("media/b.png")
        next.originalPrepared(secondURL)
        next.cancelOriginalPreparation()
        #expect(next.launches.count == 1 && next.launches.first?.url == secondURL)
        #expect(tray.dragOriginalInUse(second.id) && !tray.pointer.isHolding)
        tray.surfaceHidden(true)
        #expect(tray.dragOriginalInUse(second.id))
        _ = next.finishDrag([])
        #expect(await !tray.updateRequiresTrayToFinish())
        #expect(try await store.historySnapshot().allSatisfy { $0.operation == nil && $0.record.visibility == .visible })
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: [NSDragOperation.copy, NSDragOperation(), NSDragOperation.move])
    func nativeDragDefersUpdateUntilItsAcceptedRejectedOrCancelledSessionEnds(operation: NSDragOperation) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "drag-update", fileName: "original.png", sha256: String(repeating: "a", count: 64),
            byteCount: 10, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let tray = TrayModule { changed, report in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try tray.start(); await tray.connect()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close(); tray.stop() }
        let view = ObservedThumbnailDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        window.contentView = view
        window.center(); window.orderFront(nil)
        try #require(window.isVisible && view.window === window)
        view.configure(row: row, module: tray); view.mouseButtonIsDown = { true }
        func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
                timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        #expect(await !tray.updateRequiresTrayToFinish())
        view.mouseDown(with: try event(.leftMouseDown, x: 10))
        view.mouseDragged(with: try event(.leftMouseDragged, x: 40))
        view.originalPrepared(dir.appendingPathComponent("media/original.png"))
        view.cancelOriginalPreparation()
        #expect(view.launches.count == 1 && view.held == nil && !tray.pointer.isHolding)
        // The attachment press has ended, but AppKit still owns the user's
        // drag. Replacing the application now would abort that handoff.
        #expect(await tray.updateRequiresTrayToFinish())
        view.abort(); window.contentView = nil
        #expect(await tray.updateRequiresTrayToFinish())
        let completion = view.finishDrag(operation)
        await completion?.value
        #expect(await !tray.updateRequiresTrayToFinish())
        #expect(try await store.asset(id: row.id)?.visibility == .visible)
        #expect(try await store.historySnapshot().allSatisfy { $0.operation == nil })
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: [CGSize(width: 100, height: 60), CGSize(width: 3, height: 59), CGSize(width: 96, height: 3)])
    func originalReadyResumesHeldDragWithoutAnotherMoveAndKeepsSourceUntilCompletion(imageSize: CGSize) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "drag-readiness", fileName: "drag.png", sha256: String(repeating: "a", count: 64),
            byteCount: 10, pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let tray = TrayModule { changed, report in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try tray.start(); await tray.connect()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        func event(_ type: NSEvent.EventType, x: CGFloat, time: TimeInterval) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
                timestamp: time, windowNumber: window.windowNumber, context: nil, eventNumber: Int(time), clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1))
        }
        let originalURL = dir.appendingPathComponent("media").appendingPathComponent(image.fileName)
        weak var retainedView: ObservedThumbnailDrag?
        // AppKit autoreleases temporary references while attaching/detaching a
        // content view. Drain those before checking the drag source's own cycle.
        try autoreleasepool {
            var view: ObservedThumbnailDrag? = ObservedThumbnailDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
            retainedView = view
            window.contentView = view
            window.center(); window.orderFront(nil)
            try #require(window.isVisible && view?.window === window)
            view?.imageSize = imageSize
            view?.configure(row: row, module: tray); view?.mouseButtonIsDown = { true }
            view?.mouseDown(with: try event(.leftMouseDown, x: 10, time: 1))
            view?.mouseDragged(with: try event(.leftMouseDragged, x: 40, time: 2))
            #expect(view?.launches.isEmpty == true && view?.held == nil)
            view?.originalPrepared(originalURL) // Controlled completion of the already-verified original request.
            #expect(view?.launches.count == 1 && view?.launches.first?.url == originalURL)
            #expect(view?.launches.first?.eventType == .leftMouseDown)
            let expectedPreview = CGRect(x: (100 - imageSize.width) / 2, y: (60 - imageSize.height) / 2,
                                         width: imageSize.width, height: imageSize.height)
            #expect(view?.launches.first?.frame == expectedPreview)
            view?.dragLoad?.cancel()
            view?.abort(); window.orderOut(nil); window.contentView = nil; view = nil
            #expect(retainedView != nil) // The drag source outlives a dismantled SwiftUI cell.
            #expect(retainedView?.finishDrag([]) == nil)
        }
        #expect(retainedView == nil) // Rejected/cancelled completion releases the retained source.
        #expect(try await store.asset(id: row.id)?.visibility == .visible)
        tray.stop(); await tray.finishStopping()
    }

    @Test(arguments: ["replace", "link", "remove", "movedFolder"])
    func cachedDragRechecksTheOriginalAtHandoffAndRecoversOnRetry(change: String) async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let media = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let original = media.appendingPathComponent("original.png")
        try makePNG(original)
        let bytes = try Data(contentsOf: original)
        let image = ImportedAsset(sourceKey: "cached-drag", fileName: original.lastPathComponent,
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            byteCount: Int64(bytes.count), pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let tray = TrayModule { changed, report in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try tray.start(); await tray.connect()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = ObservedThumbnailDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        defer { view.abort(); _ = view.finishDrag([]); window.close(); tray.stop() }
        window.contentView = view
        window.center(); window.orderFront(nil)
        try #require(window.isVisible && view.window === window)
        view.configure(row: row, module: tray)
        view.mouseButtonIsDown = { true }
        func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }

        view.mouseDown(with: try event(.leftMouseDown, x: 10))
        await view.dragLoad?.value
        try #require(view.dragURL == original)
        let location = change == "movedFolder" ? media : original
        let moved = dir.appendingPathComponent("saved", isDirectory: change == "movedFolder")
        try FileManager.default.moveItem(at: location, to: moved)
        if change == "replace" {
            var changed = bytes
            changed[changed.startIndex] ^= 1
            try changed.write(to: original)
        } else if change == "link" || change == "movedFolder" {
            // Moving the directory leaves the leaf identity and timestamps
            // unchanged. A cached lookup must still reject a redirected path.
            try FileManager.default.createSymbolicLink(at: location, withDestinationURL: moved)
        }
        view.mouseDragged(with: try event(.leftMouseDragged, x: 40))
        await view.dragLoad?.value
        #expect(view.launches.isEmpty && view.dragURL == nil && !tray.dragOriginalInUse(image.id))
        #expect(view.held == nil && !tray.pointer.isHolding)
        view.mouseUp(with: try event(.leftMouseUp, x: 40))
        #expect(try await store.asset(id: image.id)?.visibility == .visible)

        if change != "remove" { try FileManager.default.removeItem(at: location) }
        try FileManager.default.moveItem(at: moved, to: location)
        view.mouseDown(with: try event(.leftMouseDown, x: 10))
        view.mouseDragged(with: try event(.leftMouseDragged, x: 40))
        await view.dragLoad?.value
        #expect(view.launches.count == 1 && view.launches.first?.url == original)
        #expect(tray.dragOriginalInUse(image.id))
        _ = view.finishDrag([])
        #expect(!tray.dragOriginalInUse(image.id))
        #expect(try Data(contentsOf: original) == bytes)
        #expect(try await store.historySnapshot().allSatisfy { $0.operation == nil })
        tray.stop(); await tray.finishStopping()
    }

    @Test func withdrawnSourceCannotBeginALateNativeDrag() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let image = ImportedAsset(sourceKey: "withdrawn-drag", fileName: "original.png",
            sha256: String(repeating: "a", count: 64), byteCount: 10,
            pixelWidth: 40, pixelHeight: 17, mediaType: "image/png", origin: .synthetic)
        let row = try await store.importAsset(image)
        let tray = TrayModule { changed, report in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try tray.start(); await tray.connect()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 60),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close(); tray.stop() }
        let view = ObservedThumbnailDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        window.contentView = view
        window.center(); window.orderFront(nil)
        try #require(window.isVisible && view.window === window)
        view.configure(row: row, module: tray); view.mouseButtonIsDown = { true }
        func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, x: 10))
        view.mouseDragged(with: try event(.leftMouseDragged, x: 40))
        window.orderOut(nil)
        try #require(!window.isVisible)
        view.originalPrepared(dir.appendingPathComponent("media/original.png"))
        view.cancelOriginalPreparation()
        #expect(view.launches.isEmpty && view.activeDrag == nil)
        #expect(view.downPoint == nil)
        #expect(await !tray.updateRequiresTrayToFinish())
        #expect(try await store.asset(id: row.id)?.visibility == .visible)
        view.abort()
        tray.stop(); await tray.finishStopping()
    }

    @Test func releaseBeforeOriginalIsReadyCannotStartALateDragOrBecomeAnAttachmentClick() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try QueueStore(databaseURL: dir.appendingPathComponent("queue.sqlite"), mode: .simulation)
        let row = try await store.importAsset(.init(sourceKey: "released-drag", fileName: "released.png",
            sha256: String(repeating: "a", count: 64), byteCount: 10, pixelWidth: 40, pixelHeight: 17,
            mediaType: "image/png", origin: .synthetic))
        let tray = TrayModule { changed, report in
            TrayOwner(store: store, root: dir, adapter: UnavailableAdapter(), policy: .init(), captureEntry: true,
                pin: { throw CancellationError() }, permission: { _, _ in .denied }, notify: changed, report: report)
        }
        try tray.start(); await tray.connect()
        let view = ObservedThumbnailDrag(frame: NSRect(x: 0, y: 0, width: 100, height: 60))
        view.configure(row: row, module: tray); view.mouseButtonIsDown = { true }
        func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 20), modifierFlags: [],
                timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, x: 10))
        view.mouseDragged(with: try event(.leftMouseDragged, x: 40))
        view.mouseUp(with: try event(.leftMouseUp, x: 40))
        #expect(view.held == nil && view.downPoint == nil && view.launches.isEmpty)
        let pendingIssue = try #require(tray.issue)
        let neighbor = try await store.importAsset(.init(sourceKey: "neighbor", fileName: "neighbor.png",
            sha256: String(repeating: "b", count: 64), byteCount: 10, pixelWidth: 40, pixelHeight: 17,
            mediaType: "image/png", origin: .synthetic))
        let neighborView = ObservedThumbnailDrag(frame: view.frame)
        neighborView.configure(row: neighbor, module: tray)
        neighborView.originalPrepared(dir.appendingPathComponent("media/neighbor.png"))
        #expect(tray.issue == pendingIssue) // An unrelated prefetch cannot dismiss this drag's warning.
        view.originalPrepared(dir.appendingPathComponent("media/released.png"))
        #expect(tray.issue != pendingIssue)
        #expect(tray.dragBadge(for: row.id) == "未拖出")
        #expect(tray.dragNotice(for: row.id)?.contains("请重新拖动") == true)
        #expect(view.launches.isEmpty && view.activeDrag == nil)
        #expect(try await store.asset(id: row.id)?.visibility == .visible)
        #expect(try await store.historySnapshot().allSatisfy { $0.operation == nil })
        view.dragLoad?.cancel()
        neighborView.dragLoad?.cancel()
        tray.stop(); await tray.finishStopping()
    }
}
