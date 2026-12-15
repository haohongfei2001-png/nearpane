import CryptoKit
import Foundation
import RiftletAdapters
import RiftletCore
import Testing
@testable import NearpaneTray

@MainActor final class FileInputReceiver: WebClickTargetPinning {
    enum Behavior: Sendable { case accept, loseCommitReply, rejectBeforeBegin, retireBeforeInput, wrongReceipt }
    let behavior: Behavior
    var commands: [WebBridgeCommand] = []
    var bytes = Data()
    var received: [(String, String, Data)] = []
    var begin: WebBridgeCommand?
    var onCommand: ((WebBridgeCommand) -> Void)?
    init(_ behavior: Behavior = .accept) { self.behavior = behavior }

    private(set) var retired: [TargetLease] = []
    func requestPreparation(program: WebPageProgram, invalidate: Bool, maintain: Bool) {}
    func retirePreparation(program: WebPageProgram) {}
    func stopPreparingForExit(program: WebPageProgram) {}
    func finishRetirementForExit() async {}
    func abandonFrozenTarget(_ target: TargetLease, program: WebPageProgram) { retired.append(target) }
    func targetForClick(eventUptime: TimeInterval) throws -> TargetLease {
        Issue.record("A file transfer must never select a second draft.")
        throw WebAdapterError.invalidTarget
    }

    func execute(_ command: WebBridgeCommand, program: WebPageProgram) async throws -> Data {
        commands.append(command)
        onCommand?(command)
        guard let identity = command.identity, let invocation = command.invocationID else { throw WebAdapterError.invalidRequest }
        if command.action == .begin {
            if behavior == .rejectBeforeBegin { throw WebAdapterError.nativeSelectionChanged }
            begin = command; bytes = Data()
        } else if command.action == .chunk {
            bytes.append(try #require(command.chunkBase64.flatMap { Data(base64Encoded: $0) }))
        } else if command.action == .commit {
            if behavior != .retireBeforeInput {
                let started = try #require(begin)
                received.append((try #require(started.uploadName), try #require(started.mediaType), bytes))
                if behavior == .loseCommitReply { throw WebAdapterError.invalidReply }
            }
        }
        if command.action == .begin || command.action == .chunk {
            return try JSONSerialization.data(withJSONObject: ["operationID": identity.operationID.uuidString,
                "attempt": identity.attempt, "nextChunk": command.action == .begin ? 0 : (command.chunkIndex ?? -1) + 1])
        }
        if command.action == .discard { return Data("{}".utf8) }
        let echoed = behavior == .wrongReceipt
            ? ObservationIdentity(operationID: UUID(), assetID: identity.assetID, attempt: identity.attempt,
                assetSHA256: identity.assetSHA256, target: identity.target) : identity
        var observation: [String: Any] = ["identity": try JSONSerialization.jsonObject(with: JSONEncoder().encode(echoed)),
            "state": behavior == .loseCommitReply || behavior == .wrongReceipt ? "unknown" : "inputTriggered",
            "belongsToOriginalDraft": true, "hasError": false, "inputExecutionPending": false]
        if behavior == .retireBeforeInput {
            observation["state"] = "invalidated"
            observation["preInputRetirement"] = ["version": 1, "invocationID": invocation.uuidString,
                "commitInvoked": true, "commitWorkSettled": true, "irreversiblyRetired": true,
                "inputSideEffectEntered": false, "inputCount": 0, "reason": "attachmentEntryUnavailable"]
        }
        return try JSONSerialization.data(withJSONObject: ["observation": observation])
    }
}

@MainActor private final class FileActionService: SavedFileAttaching {
    var pending: Task<SavedFileAttachmentOutcome, Error>?
    var prepared = 0
    var presses: [(UUID, TimeInterval)] = []
    func prepare() { prepared += 1 }
    func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval) throws -> Task<SavedFileAttachmentOutcome, Error> {
        presses.append((file.id, eventUptime))
        if let pending { return pending }
        return Task { .submitted }
    }
    func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval,
                progress: SavedFileAttachmentProgress) throws -> Task<SavedFileAttachmentOutcome, Error> {
        progress.prepare()
        return try attach(file, root: root, eventUptime: eventUptime)
    }
}

@MainActor struct SavedFileAttachmentTests {
    private func target() -> TargetLease {
        .init(adapterID: "chatgpt-web", surface: .webChat, applicationID: "com.google.Chrome",
            sessionID: "isolated-receiver", windowID: "1", tabID: "2", documentID: "document",
            composerID: "composer", draftGeneration: "draft", clickBindingID: UUID())
    }
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func program() throws -> WebPageProgram {
        let code = try SavedFileAttachmentProgram.adapt(ChatGPTWebPageProgram.load())
        return .init(sourceID: code.sourceID, functionSource: code.functionSource, maximumChunkBytes: 7,
            inputDiscoveryTimeout: 0, pinSource: code.pinSource)
    }
    private func reader(_ file: SavedTrayFile, root: URL) async throws -> SavedFileAttachmentReader {
        try await Task.detached { try SavedFileAttachmentReader(file: file, root: root) }.value
    }

    @Test(arguments: [("研究资料.pdf", "application/pdf", "%PDF-1.7\nowned document bytes\n%%EOF"),
                      ("notes.md", "text/markdown", "# Original note\n原文"),
                      ("table.csv", "text/csv", "name,value\nfirst,42"),
                      ("data.json", "application/json", "{\"value\":42}")])
    func supportedFilesKeepTheirOriginalNameTypeAndExactBytes(_ example: (String, String, String)) async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent(example.0), original = Data(example.2.utf8)
        try original.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source), browser = FileInputReceiver()
        let result = try await SavedFileAttachmentTransport.send(reader(saved, root: store.root), target: target(),
            executor: browser, program: program())
        #expect(result == .submitted)
        let received = try #require(browser.received.first)
        #expect(received.0 == example.0 && received.2 == original)
        if example.0 != "notes.md" { #expect(received.1 == example.1) }
        // UTType availability may return text/plain or octet-stream for Markdown;
        // it is never relabelled as PNG or rendered to image bytes.
        #expect(!received.1.hasPrefix("image/"))
        #expect(browser.received.count == 1 && browser.commands.filter { $0.action == .commit }.count == 1)
        #expect(try Data(contentsOf: saved.url) == original && Data(contentsOf: source) == original)
    }

    @Test func lostReplyDoesNotRepeatInputAndExplicitNewClickCanUseTheSameFile() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("notes.txt")
        try Data("unchanged saved document".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source), browser = FileInputReceiver(.loseCommitReply)
        for _ in 0..<2 {
            let result = try await SavedFileAttachmentTransport.send(reader(saved, root: store.root), target: target(),
                executor: browser, program: program())
            #expect(result == .unknown)
        }
        #expect(browser.received.count == 2)
        #expect(browser.commands.filter { $0.action == .commit }.count == 2)
        #expect(browser.commands.filter { $0.action == .observe }.count == 2)
        let operations = browser.commands.filter { $0.action == .begin }.compactMap { $0.identity?.operationID }
        #expect(Set(operations).count == 2)
        #expect(try await store.recent().count == 1)
    }

    @Test func acceptedCancellationDuringStagingCannotCrossTheCommitBoundary() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("cancel.txt"), original = Data("original bytes for staging".utf8)
        try original.write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source), browser = FileInputReceiver()
        let progress = SavedFileAttachmentProgress()
        var cancelled = false
        browser.onCommand = { command in
            if command.action == .chunk, !cancelled { cancelled = progress.requestCancellation() }
        }
        do {
            _ = try await SavedFileAttachmentTransport.send(reader(saved, root: store.root), target: target(),
                executor: browser, program: program(), progress: progress)
            Issue.record("An accepted pre-commit cancellation must not deliver a file")
        } catch { #expect(error is CancellationError) }
        // Deliberately do not cancel the Task: the shared decision itself must
        // close the race between a UI cancel and the last task cancellation check.
        #expect(cancelled && browser.received.isEmpty)
        #expect(!browser.commands.contains { $0.action == .commit })
        #expect(browser.commands.last?.action == .discard)
        #expect(try Data(contentsOf: saved.url) == original && Data(contentsOf: source) == original)
    }

    @Test(arguments: [FileInputReceiver.Behavior.accept, .loseCommitReply])
    func enteringCommitClosesCancellationBeforeTheReceiverCanAct(_ behavior: FileInputReceiver.Behavior) async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("delivered.txt")
        try Data("one delivery".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source), browser = FileInputReceiver(behavior)
        let progress = SavedFileAttachmentProgress()
        var cancellationAttempt: Bool?
        browser.onCommand = { command in
            if command.action == .commit {
                #expect(progress.phase == .submitting && !progress.canCancel)
                cancellationAttempt = progress.requestCancellation()
            }
        }
        let result = try await SavedFileAttachmentTransport.send(reader(saved, root: store.root), target: target(),
            executor: browser, program: program(), progress: progress)
        #expect(cancellationAttempt == false)
        #expect(result == (behavior == .accept ? .submitted : .unknown))
        #expect(browser.received.count == 1 && browser.commands.filter { $0.action == .commit }.count == 1)
        #expect(!browser.commands.contains { $0.action == .discard })
    }

    @Test(arguments: [FileInputReceiver.Behavior.rejectBeforeBegin, .retireBeforeInput, .wrongReceipt])
    func refusalOrUnrelatedReceiptCannotBeReportedAsAttachment(_ behavior: FileInputReceiver.Behavior) async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("readme.txt")
        try Data("selected file".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source), browser = FileInputReceiver(behavior)
        do {
            let result = try await SavedFileAttachmentTransport.send(reader(saved, root: store.root), target: target(),
                executor: browser, program: program())
            #expect(result == (behavior == .retireBeforeInput ? .notSubmitted : .unknown))
        } catch {
            #expect(behavior == .rejectBeforeBegin)
        }
        #expect(browser.commands.filter { $0.action == .commit }.count <= 1)
        if behavior != .wrongReceipt { #expect(browser.received.isEmpty) }
    }

    @Test func aChangedOwnedFileIsDiscardedBeforeAnyCommit() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("data.txt")
        try Data("before".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files"))
        let saved = try await store.save(source), opened = try await reader(saved, root: store.root)
        try Data("after!".utf8).write(to: saved.url)
        let browser = FileInputReceiver()
        await #expect(throws: TrayFileSourceChanged.self) {
            try await SavedFileAttachmentTransport.send(opened, target: target(), executor: browser, program: program())
        }
        #expect(browser.received.isEmpty && !browser.commands.contains { $0.action == .commit })
        #expect(browser.commands.last?.action == .discard)
        #expect(try Data(contentsOf: saved.url) == Data("after!".utf8))
    }

    @Test(arguments: ["missing", "cancelled", "success"])
    func aResolvedDraftIsRetiredExactlyOnceEvenIfItsFileCannotBeRead(_ scenario: String) async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("selected.txt")
        let original = Data("original".utf8)
        try original.write(to: source)
        let folder = root.appendingPathComponent("files")
        let saved = try await TrayFileStore(root: folder).save(source)
        let browser = FileInputReceiver(), lease = target()
        let pinned = Task<TargetLease, Error> { lease }
        _ = try await pinned.value
        if scenario == "missing" { try FileManager.default.removeItem(at: saved.url) }
        let action = SavedFileAttachmentService.transfer(saved, root: folder, target: pinned,
            executor: browser, program: try program())
        if scenario == "cancelled" { action.cancel() }
        let result = await action.result
        #expect(browser.retired == [lease])
        if scenario == "success" {
            #expect(try result.get() == .submitted)
            #expect(browser.received.count == 1 && browser.received.first?.2 == original)
        } else {
            guard case .failure(let error) = result else { Issue.record("Unexpected delivery"); return }
            if scenario == "cancelled" { #expect(error is CancellationError) }
            #expect(browser.commands.isEmpty && browser.received.isEmpty)
        }
        #expect(try Data(contentsOf: source) == original)
    }

    @Test func onlyAnActualDenialOffersTheAutomationSettingsRoute() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("draft.txt")
        try Data("draft".utf8).write(to: source)
        let service = FileActionService()
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("files")),
                                    attachmentService: service)
        try module.start()
        defer { module.stop() }
        await module.importFiles([source])
        let saved = try #require(module.archivedFiles.first)
        var routes = 0
        module.attachmentPermissionRequired = { routes += 1 }
        let states: [AutomationPermissionState] = [.unavailable, .notRequested, .browserNotRunning,
                                                  .browserNotInstalled, .notNeeded, .granted, .denied]
        for state in states {
            service.pending = Task { try SavedFileAttachmentService.permissionResult(state) }
            module.attach(saved)
            await module.finishStopping()
            #expect(routes == (state == .denied ? 1 : 0))
            let feedback = try #require(module.attachmentFeedback)
            #expect(feedback.contains("系统设置") == (state == .denied))
            if state == .granted { #expect(feedback.contains("再点一次文件")) }
            #expect(module.confirmedFileID == nil && module.archivedFiles == [saved])
        }
        #expect(service.presses.count == states.count)
    }

    @Test func delayedAttachmentCannotObscureALaterImportFailure() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("A.txt")
        try Data("saved".utf8).write(to: source)
        let service = FileActionService()
        let gate = AsyncStream<Void>.makeStream()
        service.pending = Task {
            for await _ in gate.stream { break }
            return .submitted
        }
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("saved")), attachmentService: service)
        try module.start()
        defer { module.stop() }
        await module.importFiles([source])
        let file = try #require(module.archivedFiles.first)
        module.attach(file)
        await module.importFiles([root.appendingPathComponent("B.txt")])
        #expect(module.feedback?.contains("B.txt") == true)
        gate.continuation.finish()
        await module.finishStopping()
        #expect(module.feedback?.contains("B.txt") == true && module.attachmentFeedback == nil)
        service.pending = nil
        module.attach(file)
        await module.finishStopping()
        #expect(module.attachmentFeedback?.contains("已交给草稿") == true)
        #expect(module.confirmedFileID == file.id)
        #expect(module.feedback?.contains("B.txt") == true)
    }

    @Test(arguments: [false, true])
    func aLateFailureBelongsToItsFileUnlessThatFileWasRetried(retrySameFile: Bool) async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = ["A.txt", "B.txt"].map { root.appendingPathComponent($0) }
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        let service = FileActionService()
        let gate = AsyncStream<Void>.makeStream()
        service.pending = Task {
            for await _ in gate.stream { break }
            throw SavedFileAttachmentError.permissionDenied
        }
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("saved")), attachmentService: service)
        try module.start()
        defer { module.stop() }
        await module.importFiles(sources)
        let first = try #require(module.archivedFiles.first { $0.url.lastPathComponent == "A.txt" })
        let other = try #require(module.archivedFiles.first { $0.url.lastPathComponent == "B.txt" })
        var prompts = 0
        module.attachmentPermissionRequired = { prompts += 1 }
        module.attach(first)
        service.pending = nil
        let latest = retrySameFile ? first : other
        module.attach(latest)
        for _ in 0..<500 where module.attachments == 2 { await Task.yield() }
        #expect(module.attachments == 1)
        #expect(!module.attachingFileIDs.contains(latest.id))
        #expect(module.attachingFileIDs.contains(first.id) == !retrySameFile)
        gate.continuation.finish()
        await module.finishStopping()
        #expect(module.attachmentFeedback?.contains(latest.url.lastPathComponent) == true)
        #expect(module.attachmentFeedback?.contains("已交给草稿") == true)
        #expect(module.confirmedFileID == latest.id)
        #expect(module.feedback == nil && module.feedbackHeight == 0)
        #expect(prompts == 0 && module.attachmentIssues[other.id] == nil)
        if retrySameFile {
            #expect(module.attachmentIssues.isEmpty)
        } else {
            #expect(module.attachmentIssues[first.id]?.contains("自动化") == true)
            module.attach(first)
            await module.finishStopping()
            #expect(module.attachmentIssues.isEmpty)
        }
    }

    @Test func aLateSuccessKeepsItsOwnConfirmationWithoutReplacingTheLatestFeedback() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = ["A.txt", "B.txt"].map { root.appendingPathComponent($0) }
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        let service = FileActionService(), gate = AsyncStream<Void>.makeStream()
        service.pending = Task {
            for await _ in gate.stream { break }
            return .submitted
        }
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("saved")), attachmentService: service)
        try module.start()
        defer { module.stop() }
        await module.importFiles(sources)
        let first = try #require(module.archivedFiles.first { $0.url.lastPathComponent == "A.txt" })
        let last = try #require(module.archivedFiles.first { $0.url.lastPathComponent == "B.txt" })
        module.attach(first)
        service.pending = nil
        module.attach(last)
        for _ in 0..<500 where module.attachments == 2 { await Task.yield() }
        try #require(module.attachments == 1 && module.confirmedFileIDs == [last.id])
        let latestFeedback = module.attachmentFeedback
        gate.continuation.finish()
        await module.finishStopping()
        #expect(module.confirmedFileIDs == [first.id, last.id])
        #expect(module.confirmedFileID == last.id && module.attachmentFeedback == latestFeedback)
        #expect(module.attachmentProgress.isEmpty && module.feedbackHeight == 0)
    }

    @Test(arguments: [false, true])
    func cancellingStagedFilePreservesTheCopyAndAnyLaterSharedFeedback(laterFile: Bool) async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = ["A.txt", "B.txt"].map { root.appendingPathComponent($0) }
        for source in sources { try Data(source.lastPathComponent.utf8).write(to: source) }
        let service = FileActionService(), gate = AsyncStream<Void>.makeStream()
        service.pending = Task {
            for await _ in gate.stream { break }
            try Task.checkCancellation()
            return .submitted
        }
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("saved")), attachmentService: service)
        try module.start()
        defer { module.stop() }
        await module.importFiles(sources)
        let first = try #require(module.archivedFiles.first { $0.url.lastPathComponent == "A.txt" })
        let last = try #require(module.archivedFiles.first { $0.url.lastPathComponent == "B.txt" })
        module.attach(first)
        let progress = try #require(module.attachmentProgress[first.id])
        #expect(progress.canCancel)
        if laterFile {
            service.pending = nil
            module.attach(last)
            for _ in 0..<500 where module.attachments == 2 { await Task.yield() }
            try #require(module.attachments == 1)
        }
        let latestFeedback = module.attachmentFeedback
        module.cancelAttachment(first)
        #expect(progress.phase == .cancelling && !progress.canCancel)
        gate.continuation.finish()
        await module.finishStopping()
        #expect(module.attachmentProgress.isEmpty && module.attachmentIssues.isEmpty)
        #expect(!module.confirmedFileIDs.contains(first.id) && module.feedbackHeight == 0)
        if laterFile {
            #expect(module.attachmentFeedback == latestFeedback && module.confirmedFileID == last.id)
        } else {
            #expect(module.attachmentFeedback?.contains("已取消") == true && module.confirmedFileID == nil)
        }
        #expect(module.archivedFiles.count == 2)
        #expect(try Data(contentsOf: first.url) == Data("A.txt".utf8))
        #expect(try Data(contentsOf: sources[0]) == Data("A.txt".utf8))
    }

    @Test func aMissingCopyDoesNotPromiseThatAnImmediateRetryWillWork() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("draft.txt")
        try Data("original".utf8).write(to: source)
        let service = FileActionService()
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("saved")), attachmentService: service)
        try module.start()
        defer { module.stop() }
        await module.importFiles([source])
        let saved = try #require(module.archivedFiles.first)
        try FileManager.default.removeItem(at: saved.url)
        service.pending = Task { throw CocoaError(.fileReadNoSuchFile) }
        module.attach(saved)
        await module.finishStopping()
        let message = try #require(module.feedback)
        #expect(message.contains("draft.txt") && message.contains("找不到"))
        #expect(module.confirmedFileID == nil && module.attachingFileIDs.isEmpty)
        #expect(service.presses.count == 1)
        #expect(try Data(contentsOf: source) == Data("original".utf8))
    }

    @Test(arguments: ["trash", "replace", "rename"])
    func changingACopyRetiresOnlyItsOwnPendingDelivery(_ change: String) async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = ["A.txt", "B.txt"].map { root.appendingPathComponent($0) }
        for source in sources { try Data("original".utf8).write(to: source) }
        let service = FileActionService()
        let module = FileTrayModule(store: TrayFileStore(root: root.appendingPathComponent("saved")), attachmentService: service)
        try module.start()
        defer { module.stop() }
        await module.importFiles(sources)
        let original = try #require(module.archivedFiles.first { $0.url.lastPathComponent == "A.txt" })
        let other = try #require(module.archivedFiles.first { $0.url.lastPathComponent == "B.txt" })
        let first = AsyncStream<Void>.makeStream(), second = AsyncStream<Void>.makeStream()
        defer { first.continuation.finish(); second.continuation.finish() }
        let inFlight = Task<SavedFileAttachmentOutcome, Error> {
            for await _ in first.stream { break }
            return .submitted
        }
        let unrelated = Task<SavedFileAttachmentOutcome, Error> {
            for await _ in second.stream { break }
            return .submitted
        }
        service.pending = unrelated
        module.attach(other)
        service.pending = inFlight
        module.attach(original)
        await module.refresh()
        #expect(!inFlight.isCancelled && module.attachingFileIDs == [original.id, other.id])
        switch change {
        case "trash":
            let trash = root.appendingPathComponent("removed")
            module.moveSavedFileToTrash = { try FileManager.default.moveItem(at: $0, to: trash) }
            let removed = await module.removeFiles([original.id])
            try #require(removed == [original.id])
        case "replace":
            try Data("replacement".utf8).write(to: original.url, options: .atomic)
            await module.refresh()
            let current = try #require(module.archivedFiles.first { $0.id == original.id })
            try #require(current.identity != original.identity && current.url == original.url)
            #expect(module.attachmentFeedback?.contains("核对草稿") == true)
        default:
            let renamed = await module.renameFile(original, to: "renamed.txt")
            try #require(renamed)
        }
        #expect(inFlight.isCancelled && !unrelated.isCancelled)
        #expect(module.attachingFileIDs == [other.id])
        first.continuation.finish()
        second.continuation.finish()
        await module.finishStopping()
        #expect(module.confirmedFileID == nil && module.attachmentIssues.isEmpty)
        #expect(module.attachmentFeedback?.contains("正在附加") != true)
        module.attach(original)
        #expect(service.presses.count == 2 && module.feedback?.contains("重新选择") == true)
        if change == "replace" {
            let replacement = try #require(module.archivedFiles.first { $0.id == original.id })
            service.pending = nil
            module.attach(replacement)
            await module.finishStopping()
            #expect(service.presses.count == 3 && module.confirmedFileID == replacement.id)
            try Data("newer".utf8).write(to: replacement.url, options: .atomic)
            await module.refresh()
            #expect(module.confirmedFileID == nil && module.attachmentFeedback == nil)
        }
        #expect(try Data(contentsOf: sources[0]) == Data("original".utf8))
    }

    @Test func fileBoardPrimaryActionIsIndependentAndDoesNotConsumeTheSavedCopy() async throws {
        let root = try root()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("action.txt")
        try Data("reusable".utf8).write(to: source)
        let store = TrayFileStore(root: root.appendingPathComponent("files")), service = FileActionService()
        let module = FileTrayModule(store: store, attachmentService: service)
        try module.start()
        await module.importFiles([source])
        let saved = try #require(module.archivedFiles.first)
        module.attach(saved, eventUptime: 11)
        await module.finishStopping()
        #expect(module.feedbackHeight == 0 && module.confirmedFileID == saved.id)
        module.attach(saved, eventUptime: 12)
        #expect(module.feedbackHeight == 0 && module.confirmedFileID == nil)
        #expect(module.attachingFileIDs.contains(saved.id))
        await module.finishStopping()
        #expect(service.prepared == 1 && service.presses.map(\.0) == [saved.id, saved.id])
        #expect(service.presses.map(\.1) == [11, 12])
        #expect(module.archivedFiles == [saved] && module.visibleIDs == [saved.id] && !module.isBusy)
        #expect(module.attachmentFeedback?.contains("已交给草稿") == true)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("queue.sqlite").path))
        module.stop()
        module.attach(saved, eventUptime: 13)
        #expect(service.presses.count == 2)
        await module.finishStopping()
    }
}
