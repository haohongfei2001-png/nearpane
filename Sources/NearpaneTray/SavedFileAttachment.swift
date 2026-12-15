import AppKit
import CryptoKit
import Darwin
import Foundation
import Observation
import RiftletAdapters
import RiftletCore
import UniformTypeIdentifiers

enum AttachmentAccessPrompt {
    static func afterGrant(item: String) -> String {
        "浏览器已授权。请回到目标草稿，再点一次\(item)。"
    }
}

enum SavedFileAttachmentOutcome: Equatable, Sendable {
    case submitted, notSubmitted, rejected, unknown, permissionGranted
    var message: String {
        switch self {
        case .submitted: "已交给草稿，请在草稿中查看。"
        case .notSubmitted: "这次未能附加，请检查草稿后重试。"
        case .rejected: "草稿未能接收此文件，请查看草稿中的提示。"
        case .unknown: "暂未确认附加结果，请查看草稿；可再次点击重试。"
        case .permissionGranted: AttachmentAccessPrompt.afterGrant(item: "文件")
        }
    }
}

enum SavedFileAttachmentError: Error { case fileUnavailable, fileTooLarge, permissionDenied, permissionUnconfirmed }

/// The visible operation and its last cancellable boundary share the main
/// actor. A cancel accepted here cannot race a later commit into the draft.
@MainActor @Observable final class SavedFileAttachmentProgress {
    enum Phase { case waiting, preparing, transferring, submitting, cancelling }
    private(set) var phase = Phase.waiting
    private(set) var fraction: Double?

    var canCancel: Bool { phase == .preparing || phase == .transferring }
    var message: String {
        switch phase {
        case .waiting: "正在附加…"
        case .preparing: "正在准备…"
        case .transferring: "正在传送 \(Int((fraction ?? 0) * 100))%"
        case .submitting: "正在确认草稿…"
        case .cancelling: "正在取消…"
        }
    }

    func prepare() { if phase == .waiting { phase = .preparing } }

    func transferred(_ count: Int64, total: Int64) {
        guard phase != .cancelling && phase != .submitting else { return }
        let next = total > 0 ? min(1, Double(count) / Double(total)) : 1
        phase = .transferring
        // A large file can contain thousands of chunks. Update visible
        // progress by percent, not by every bridge acknowledgement.
        if fraction == nil || Int(next * 100) != Int((fraction ?? 0) * 100) { fraction = next }
    }

    @discardableResult func requestCancellation() -> Bool {
        guard canCancel else { return false }
        phase = .cancelling
        return true
    }

    func beginSubmission() throws {
        guard phase != .cancelling else { throw CancellationError() }
        phase = .submitting
        fraction = nil
    }
}

@MainActor protocol SavedFileAttaching: AnyObject {
    func prepare()
    func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval) throws -> Task<SavedFileAttachmentOutcome, Error>
    func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval,
                progress: SavedFileAttachmentProgress) throws -> Task<SavedFileAttachmentOutcome, Error>
}

extension SavedFileAttaching {
    func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval,
                progress: SavedFileAttachmentProgress) throws -> Task<SavedFileAttachmentOutcome, Error> {
        // A service without a witnessed pre-commit boundary remains usable,
        // but its pending operation must not advertise cancellability.
        try attach(file, root: root, eventUptime: eventUptime)
    }
}

/// Keep the user's browser remembered before the Host takes focus. Preparing
/// the shared program sends no browser event; only attach() freezes a target.
@MainActor final class SavedFileAttachmentService: SavedFileAttaching {
    private let focus = ProductAttachmentFocus()
    private let executor = ChromeAppleEventsExecutor()
    private var program: WebPageProgram?
    private var warming: Task<WebPageProgram, Error>?

    func prepare() {
        guard program == nil, warming == nil else { return }
        let work = Task.detached(priority: .utility) { try SavedFileAttachmentProgram.load() }
        warming = work
        Task { [weak self] in
            let result = try? await work.value
            guard let self else { return }
            if let result { program = result }
            warming = nil
        }
    }

    func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval) throws -> Task<SavedFileAttachmentOutcome, Error> {
        try attach(file, root: root, eventUptime: eventUptime, progress: SavedFileAttachmentProgress())
    }

    func attach(_ file: SavedTrayFile, root: URL, eventUptime: TimeInterval,
                progress: SavedFileAttachmentProgress) throws -> Task<SavedFileAttachmentOutcome, Error> {
        // A cold first click loads only the small signed program. Do not await
        // its prewarm and accidentally choose another browser after that wait.
        let program = try self.program ?? SavedFileAttachmentProgram.load()
        self.program = program
        progress.prepare()
        guard let process = focus.processForClick() else { throw WebAdapterError.browserNotFrontmost }
        let target: Task<TargetLease, Error>
        do { target = try executor.targetForUserClick(program: program, process: process, eventUptime: eventUptime) }
        catch let error as WebAdapterError where error == .nativeEventFailed(-1743) || error == .nativeEventFailed(-1744) {
            return Task {
                try Task.checkCancellation()
                let gate = AutomationPermissionGate(requiresChrome: true,
                    checker: NativeAutomationPermissionChecker(browsers: AttachmentBrowser.allCases))
                let state = await gate.requestFromUserAction(expectedSession: process.session)
                try Task.checkCancellation()
                return try Self.permissionResult(state)
            }
        }
        return Self.transfer(file, root: root, target: target, executor: executor, program: program, progress: progress)
    }

    static func permissionResult(_ state: AutomationPermissionState) throws -> SavedFileAttachmentOutcome {
        switch state {
        case .granted: return .permissionGranted
        case .denied: throw SavedFileAttachmentError.permissionDenied
        case .browserNotRunning, .browserNotInstalled: throw WebAdapterError.browserNotFrontmost
        case .notRequested, .unavailable, .notNeeded: throw SavedFileAttachmentError.permissionUnconfirmed
        }
    }

    /// The click already chose a specific draft. Prepare the file concurrently,
    /// but take ownership of that draft before any file error can escape.
    static func transfer(_ file: SavedTrayFile, root: URL, target: Task<TargetLease, Error>,
                         executor: any WebClickTargetPinning, program: WebPageProgram,
                         progress: SavedFileAttachmentProgress? = nil)
        -> Task<SavedFileAttachmentOutcome, Error> {
        Task {
            let source = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return try SavedFileAttachmentReader(file: file, root: root)
            }
            return try await withTaskCancellationHandler {
                // A rejected tab must not keep hashing a large file. A resolved
                // tab must be retired even on a missing copy or cancelled click.
                defer { source.cancel() }
                let lease = try await target.value
                defer { executor.abandonFrozenTarget(lease, program: program) }
                try Task.checkCancellation()
                let reader = try await source.value
                try Task.checkCancellation()
                return try await SavedFileAttachmentTransport.send(reader, target: lease, executor: executor,
                                                                    program: program, progress: progress)
            } onCancel: {
                source.cancel()
                target.cancel()
            }
        }
    }
}

/// A bounded streaming read of one owned copy, not an image conversion. The
/// original name, MIME type and exact bytes go to the receiving file handler.
actor SavedFileAttachmentReader {
    struct Metadata: Sendable {
        let id: UUID
        let name: String
        let mediaType: String
        let byteCount: Int64
        let sha256: String
    }
    nonisolated let metadata: Metadata
    private let handle: FileHandle
    private let url: URL
    private let fingerprint: TrayFileFingerprint
    private var sent: Int64 = 0
    private var sentHash = SHA256()

    init(file: SavedTrayFile, root: URL) throws {
        let before = try file.ownedFingerprint(in: root)
        guard before.size <= SavedFileAttachmentProgram.maximumBytes else { throw SavedFileAttachmentError.fileTooLarge }
        let descriptor = open(file.url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw SavedFileAttachmentError.fileUnavailable }
        let stream = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, opened.st_mode & S_IFMT == S_IFREG,
              opened.st_dev == before.identity.device, opened.st_ino == before.identity.inode,
              opened.st_size == before.size else { throw TrayFileSourceChanged() }
        var count: Int64 = 0, hash = SHA256()
        while let bytes = try stream.read(upToCount: 256 * 1024), !bytes.isEmpty {
            try Task.checkCancellation()
            count += Int64(bytes.count); hash.update(data: bytes)
            guard count <= before.size else { throw TrayFileSourceChanged() }
        }
        guard count == before.size, try TrayFileFingerprint.read(file.url) == before else { throw TrayFileSourceChanged() }
        try stream.seek(toOffset: 0)
        handle = stream; url = file.url; fingerprint = before
        metadata = .init(id: file.id, name: file.url.lastPathComponent,
            mediaType: UTType(filenameExtension: file.url.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
            byteCount: count, sha256: hash.finalize().map { String(format: "%02x", $0) }.joined())
    }

    func nextChunk(maximumBytes: Int) throws -> Data? {
        try Task.checkCancellation()
        guard let bytes = try handle.read(upToCount: maximumBytes), !bytes.isEmpty else { return nil }
        sent += Int64(bytes.count); sentHash.update(data: bytes)
        guard sent <= metadata.byteCount else { throw TrayFileSourceChanged() }
        return bytes
    }

    func finish() throws {
        guard sent == metadata.byteCount, try TrayFileFingerprint.read(url) == fingerprint,
              sentHash.finalize().map({ String(format: "%02x", $0) }).joined() == metadata.sha256 else {
            throw TrayFileSourceChanged()
        }
        try handle.close()
    }
}

enum SavedFileAttachmentTransport {
    private struct Acknowledgement: Decodable { let operationID: UUID; let attempt: Int; let nextChunk: Int }
    private struct Reply: Decodable {
        struct Observation: Decodable {
            let identity: ObservationIdentity
            let state: String
            let belongsToOriginalDraft: Bool
            let hasError: Bool
            let inputExecutionPending: Bool?
            let preInputRetirement: ObservedPreInputRetirement?
        }
        let observation: Observation
    }

    static func send(_ reader: SavedFileAttachmentReader, target: TargetLease,
                     executor: any WebBridgeExecutor, program: WebPageProgram,
                     progress: SavedFileAttachmentProgress? = nil) async throws -> SavedFileAttachmentOutcome {
        guard (1...256 * 1024).contains(program.maximumChunkBytes) else { throw WebAdapterError.programUnavailable }
        let file = reader.metadata
        let identity = ObservationIdentity(operationID: UUID(), assetID: file.id, attempt: 1, assetSHA256: file.sha256, target: target)
        let invocation = UUID()
        func command(_ action: WebBridgeAction, index: Int? = nil, data: Data? = nil) -> WebBridgeCommand {
            .savedFileCommand(action: action, identity: identity, invocationID: invocation,
                uploadName: action == .begin ? file.name : nil,
                mediaType: action == .begin ? file.mediaType : nil,
                byteCount: action == .begin ? file.byteCount : nil, chunkIndex: index,
                chunkBase64: data?.base64EncodedString())
        }
        func acknowledge(_ data: Data, next: Int) throws {
            let reply = try JSONDecoder().decode(Acknowledgement.self, from: data)
            guard reply.operationID == identity.operationID, reply.attempt == identity.attempt, reply.nextChunk == next else {
                throw WebAdapterError.invalidReply
            }
        }
        do {
            try Task.checkCancellation()
            await progress?.transferred(0, total: file.byteCount)
            try acknowledge(await executor.execute(command(.begin), program: program), next: 0)
            var index = 0
            var sent: Int64 = 0
            while let bytes = try await reader.nextChunk(maximumBytes: program.maximumChunkBytes) {
                try Task.checkCancellation()
                try acknowledge(await executor.execute(command(.chunk, index: index, data: bytes), program: program), next: index + 1)
                index += 1
                sent += Int64(bytes.count)
                await progress?.transferred(sent, total: file.byteCount)
            }
            try await reader.finish()
            try Task.checkCancellation()
            // Atomically close the UI cancellation window before entering the
            // existing commit/observe-only boundary. A late user action cannot
            // claim to retract bytes the receiving draft may already have used.
            try await progress?.beginSubmission()
            // From this line on a missing response is uncertainty, never a
            // reason to submit again or fall back to clipboard/paste input.
            let first = try? await executor.execute(command(.commit, index: index), program: program)
            if let result = outcome(first, identity: identity, invocation: invocation) { return result }
            let deadline = ContinuousClock.now.advanced(by: .seconds(program.inputDiscoveryTimeout + 0.5))
            repeat {
                // Observation alone may finish a menu discovery whose native
                // response was lost. It cannot create another file input.
                let reply = try? await executor.execute(command(.observe), program: program)
                if let result = outcome(reply, identity: identity, invocation: invocation) { return result }
                if Task.isCancelled { return .unknown }
                try? await Task.sleep(for: .milliseconds(150))
            } while ContinuousClock.now < deadline
            return .unknown
        } catch {
            // All throwing paths above precede commit. Discard only removes
            // this invocation's staged bytes, never the user's draft/attachments.
            _ = try? await executor.execute(command(.discard), program: program)
            throw error
        }
    }

    private static func outcome(_ data: Data?, identity: ObservationIdentity, invocation: UUID) -> SavedFileAttachmentOutcome? {
        guard let data, data.count <= ObservationDecoder.maximumPayloadBytes,
              let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.observation.identity == identity else { return nil }
        let observation = reply.observation
        if let retirement = observation.preInputRetirement,
           retirement.invocationID == invocation, retirement.commitInvoked, retirement.commitWorkSettled,
           retirement.irreversiblyRetired, !retirement.inputSideEffectEntered, retirement.inputCount == 0 { return .notSubmitted }
        if observation.hasError && observation.belongsToOriginalDraft { return .rejected }
        if observation.belongsToOriginalDraft,
           ["inputTriggered", "uploadStarted", "attached", "ready"].contains(observation.state), !observation.hasError { return .submitted }
        return observation.inputExecutionPending == true ? nil : .unknown
    }
}
