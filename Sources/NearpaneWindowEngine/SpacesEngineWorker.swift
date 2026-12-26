import CNearpaneWindowEngine
import CryptoKit
import Darwin
import Foundation
import NearpaneCore
import Security

private struct EncodedMinimizationSibling: Sendable {
    let request: Data
    let input: [UInt32]
}

/// The worker remains the original native engine owner if the Host exits. Closing
/// either pipe starts release-only cleanup from its retained AX objects. There is
/// deliberately no same-process fallback and no reconstruction from saved IDs.
actor SpacesEngineWorker {
    struct MinimizationSibling: Sendable {
        let descriptor: NativeStageEngineRequest
        let inputCounters: [UInt32]
    }
    nonisolated let acquisitionEpoch: UInt64 = 1
    private nonisolated let channel: SpacesWorkerChannel

    nonisolated static func validProfileDirectory(_ profile: URL, installed: Bool) -> Bool {
        if installed {
            guard OrdinaryProcessImage.canonicalPath(profile) == profile.path else { return false }
        } else {
            // Foundation standardizes /private/tmp and /tmp to the same path.
            // Use the profile store's path check, including its symlink refusal,
            // instead of comparing that representation with the original URL.
            do { try ProfileLease.checkPath(profile) } catch { return false }
        }
        var directory = stat()
        return lstat(profile.path, &directory) == 0 && directory.st_uid == getuid() &&
            directory.st_mode & S_IFMT == S_IFDIR
    }

    init?(owner: StageEngineOwner, profile: URL, executable: URL) {
        do { channel = try SpacesWorkerChannel(owner: owner, profile: profile, executable: executable) }
        catch {
            SpacesWorkerLifecycle.trace("worker-initializer-rejected", ["error": String(describing: error)])
            return nil
        }
    }
    nonisolated func currentEpoch() throws -> UInt64 { try channel.currentEpoch() }
    nonisolated func revoke() { channel.revoke() }

    func launchSpaces(expectedEpoch: UInt64? = nil) async throws -> NativeStageEngineReceipt {
        try await submit(.init(backend: UInt32(NP_SPACES), operation: UInt32(NP_LAUNCH), intent: UUID()),
                         timeoutMilliseconds: 9_000, expectedEpoch: expectedEpoch)
    }
    func releaseSpaces(expectedEpoch: UInt64? = nil, systemOverviewReturn: Bool = false) async throws -> NativeStageEngineReceipt {
        var request = NativeStageEngineRequest(backend: UInt32(NP_SPACES), operation: UInt32(NP_RELEASE_SPACES), intent: UUID())
        request.systemOverviewReturn = systemOverviewReturn
        return try await submit(request, timeoutMilliseconds: 9_000, expectedEpoch: expectedEpoch)
    }
    struct PollStats: Sendable {
        var attempts = 0, completed = 0, queueMS: Double = 0
        var priorities = Set<UInt8>(), waitPriorities = Set<UInt8>()
    }

    // Exactly one detached consumer per accepted ticket. The cancellation
    // message travels independently of the exchange lock. Keep draining until
    // terminal evidence or a transport error, even on a cancelled parent.
    nonisolated static func drain<Reply: Sendable>(priority: TaskPriority, tracing: Bool,
        onCancel: @escaping @Sendable () -> Void, poll: @escaping @Sendable (Int, TimeInterval, TimeInterval) throws -> Reply?)
        async -> (Result<Reply, Error>, PollStats) {
        await withTaskCancellationHandler {
            let created = tracing ? ProcessInfo.processInfo.systemUptime : 0
            return await Task.detached(priority: priority) { () -> (Result<Reply, Error>, PollStats) in
                let entered = tracing ? ProcessInfo.processInfo.systemUptime : 0
                var stats = PollStats()
                stats.queueMS = (entered - created) * 1000
                do {
                    while true {
                        stats.attempts += 1
                        let reply = try poll(stats.attempts, created, entered)
                        stats.completed += 1
                        if tracing { stats.priorities.insert(Task.currentPriority.rawValue) }
                        if let reply { return (.success(reply), stats) }
                        if tracing { stats.waitPriorities.insert(Task.currentPriority.rawValue) }
                        try? await Task.sleep(for: .milliseconds(2), tolerance: .microseconds(200))
                        if tracing { stats.waitPriorities.insert(Task.currentPriority.rawValue) }
                    }
                } catch { return (.failure(error), stats) }
            }.value
        } onCancel: { onCancel() }
    }

    func submit(_ input: NativeStageEngineRequest, timeoutMilliseconds: UInt32 = 1000,
                expectedEpoch: UInt64? = nil, minimizationSibling: MinimizationSibling? = nil, originalInput: [UInt32]? = nil, originalHeld: NativeStageEngineRequest? = nil) async throws -> NativeStageEngineReceipt {
        let priority = Task.currentPriority, started = ProcessInfo.processInfo.systemUptime
        try Task.checkCancellation()
        guard input.backend == NP_SPACES else { throw NativeStageEngineError.correlation }
        let epoch = try expectedEpoch ?? channel.currentEpoch()
        let intent = input.intent.uuidString
        let tracing = ProcessInfo.processInfo.environment["NP_SPACES_LAUNCH_TRACE"] == "1"
        var polls = PollStats()
        var step = "submit", terminal: NativeStageEngineReceipt?
        defer {
            if tracing {
                var facts: [String: Any] = ["intent": intent, "operation": input.operation, "epoch": epoch,
                    "requestStartUptime": started, "durationMS": (ProcessInfo.processInfo.systemUptime - started) * 1000,
                    "requestedPriority": priority.rawValue, "returnPriority": Task.currentPriority.rawValue,
                    "step": step, "cancelled": Task.isCancelled, "terminalReceipt": terminal != nil,
                    "pollCount": polls.attempts, "completedPollCount": polls.completed,
                    "pollPriorities": polls.priorities.sorted(), "waitPriorities": polls.waitPriorities.sorted()]
                if polls.completed > 0 { facts["maxPollQueueMS"] = polls.queueMS }
                if let terminal {
                    facts["status"] = terminal.status; facts["detail"] = terminal.detail
                    facts["owned"] = terminal.owned; facts["flags"] = terminal.flags
                }
                SpacesWorkerLifecycle.trace("worker-request-exit", facts)
            }
        }
        SpacesWorkerLifecycle.trace("worker-request-enter", ["intent": intent, "operation": input.operation,
            "epoch": epoch, "requestStartUptime": started, "requestedPriority": priority.rawValue,
            "timeoutMilliseconds": timeoutMilliseconds])
        var raw = NativeStageWindowEngine.encode(input, timeout: timeoutMilliseconds, epoch: epoch)
        let payload = withUnsafeBytes(of: &raw) { Data($0) }, channel = channel
        guard originalInput == nil || (input.operation == NP_HIDE_MINIMIZED && minimizationSibling == nil && originalInput?.count == 5)
        else { throw NativeStageEngineError.correlation }
        guard originalHeld == nil || originalInput != nil else { throw NativeStageEngineError.correlation }
        let heldPayload = originalHeld.map {
            var held = NativeStageWindowEngine.encode($0, timeout: timeoutMilliseconds, epoch: epoch)
            return withUnsafeBytes(of: &held) { Data($0) }
        }
        let siblingBytes = originalInput.map { EncodedMinimizationSibling(request: heldPayload ?? payload, input: $0) } ?? minimizationSibling.map {
            var sibling = NativeStageWindowEngine.encode($0.descriptor, timeout: timeoutMilliseconds, epoch: epoch)
            return EncodedMinimizationSibling(request: withUnsafeBytes(of: &sibling) { Data($0) }, input: $0.inputCounters)
        }
        let operation = UInt32(siblingBytes == nil ? NP_SW_SUBMIT : NP_SW_SUBMIT_MINIMIZED_SIBLING)
        let submitCreated = ProcessInfo.processInfo.systemUptime
        let accepted = try await Task.detached(priority: priority) {
            let entered = ProcessInfo.processInfo.systemUptime
            SpacesWorkerLifecycle.trace("worker-request-submit-started", ["intent": intent, "operation": input.operation,
                "epoch": epoch, "requestStartUptime": started, "taskCreatedUptime": submitCreated,
                "taskStartedUptime": entered, "queueMS": (entered - submitCreated) * 1000,
                "taskPriority": Task.currentPriority.rawValue])
            return try channel.exchange(operation, request: payload, minimizationSibling: siblingBytes)
        }.value
        guard accepted.transport == NP_OK, accepted.ticket > 0 else {
            throw NativeStageEngineError.transport(accepted.transport)
        }
        let ticket = accepted.ticket
        step = "poll"
        let pollRequest = originalInput == nil ? nil : payload
        let (outcome, stats) = await Self.drain(priority: priority, tracing: tracing,
            onCancel: { channel.cancel(ticket) }) { count, created, entered -> SpacesWorkerResponse? in
            if count == 1 && tracing {
                SpacesWorkerLifecycle.trace("worker-request-poll-started", ["intent": intent, "operation": input.operation,
                    "epoch": epoch, "ticket": ticket, "requestStartUptime": started,
                    "taskCreatedUptime": created, "taskStartedUptime": entered, "taskPriority": Task.currentPriority.rawValue])
            }
            let response = try channel.exchange(UInt32(NP_SW_POLL), ticket: ticket, request: pollRequest)
            return response.transport == NP_PENDING ? nil : response
        }
        polls = stats
        let response = try outcome.get()
        step = "terminal-receipt"
        guard response.transport == NP_OK else { throw NativeStageEngineError.transport(response.transport) }
        let result = response.receipt
        guard result.intent == input.intent, result.epoch == epoch else {
            channel.disconnect()
            throw NativeStageEngineError.correlation
        }
        terminal = result; step = "complete"
        return result
    }
    func close() async -> Bool {
        let channel = channel
        do {
            let response = try await Task.detached { try channel.exchange(UInt32(NP_SW_CLOSE)) }.value
            guard response.transport == NP_OK else { return false }
            channel.finish()
            return true
        } catch {
            // Only this exact worker's clean exit can establish that its EOF
            // cleanup finished. Core separately reads every surviving window home.
            return await Task.detached { channel.waitForReleasedExit(seconds: 10) }.value
        }
    }
}

private struct SpacesWorkerResponse: Sendable {
    let transport: UInt32
    let ticket: UInt64
    let receipt: NativeStageEngineReceipt
}

/// Locks protect only bounded anonymous-pipe IO and the local revocation epoch.
/// Native work runs on the Rust worker, leaving both AppKit main loops responsive.
private final class SpacesWorkerChannel: @unchecked Sendable {
    private enum Failure: Error { case unavailable, protocolMismatch, channelLost }
    private let process: Process
    private let writer, reader, diagnostic: FileHandle
    private let exchangeLock = NSLock(), writeLock = NSLock(), stateLock = NSLock()
    private var epoch: UInt64 = 1, serial: UInt64 = 0
    private var ready = false, failed = false, closed = false

    init(owner: StageEngineOwner, profile: URL, executable: URL) throws {
        SpacesWorkerLifecycle.trace("worker-initializer-enter")
        let bundle = Bundle.main, root = bundle.bundleURL.resolvingSymlinksInPath()
        let installed = PublicReleasePreset.isR4
        let expected = installed ? SpacesWorkerLifecycle.installedWorker(in: profile) :
            root.appendingPathComponent("Contents/Helpers/NearpaneSpacesEngine")
        let host = root.appendingPathComponent("Contents/MacOS/NearpaneHost")
        guard (installed || IndependentStagePolicy.candidateHasScope),
              bundle.executableURL?.resolvingSymlinksInPath() == host,
              executable.path == expected.path,
              (installed ? OrdinaryProcessImage.canonicalPath(executable) == executable.path :
                  executable.resolvingSymlinksInPath() == executable),
              let seal = bundle.object(forInfoDictionaryKey: "NearpaneSpacesEngineSHA256") as? String,
              seal.count == 64, let bytes = try? Data(contentsOf: executable, options: .mappedIfSafe),
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == seal,
              let workerCDHash = Self.signingDigest(executable, installed: installed)
        else { SpacesWorkerLifecycle.trace("worker-image-or-seal-rejected"); throw Failure.unavailable }
        guard SpacesEngineWorker.validProfileDirectory(profile, installed: installed) else {
            SpacesWorkerLifecycle.trace("worker-profile-rejected"); throw Failure.unavailable
        }
        let nonce = UUID(), hostStamp = try SpacesWorkerLifecycle.ProcessStamp.read(getpid())
        if installed {
            let digest = try OrdinaryProcessImage.signingDigest(hostStamp.pid)
            guard digest.map({ String(format: "%02x", $0) }).joined() == owner.environment.hostCDHash else {
                throw Failure.unavailable
            }
        }
        let path = profile.appendingPathComponent("spaces-worker-" + nonce.uuidString.lowercased() + ".jsonl")
        let fd = open(path.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.unavailable }
        diagnostic = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let input = Pipe(), output = Pipe()
        writer = input.fileHandleForWriting; reader = output.fileHandleForReading
        process = Process()
        process.executableURL = executable; process.arguments = ["--stdio", nonce.uuidString.lowercased()]
        process.standardInput = input; process.standardOutput = output; process.standardError = diagnostic
        for endpoint in [writer, reader] {
            let descriptor = endpoint.fileDescriptor, flags = fcntl(descriptor, F_GETFL)
            guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0,
                  fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else { throw Failure.unavailable }
        }
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { throw Failure.unavailable }
        try process.run()
        SpacesWorkerLifecycle.trace("worker-child-started", ["pid": process.processIdentifier])
        // These copies must not keep either direction artificially alive after exit.
        try? input.fileHandleForReading.close(); try? output.fileHandleForWriting.close()
        do {
            let child = try SpacesWorkerLifecycle.ProcessStamp.read(process.processIdentifier, installed: installed)
            guard child.executable == executable.path, try OrdinaryProcessImage.signingDigest(child.pid) == workerCDHash else { throw Failure.unavailable }
            try SpacesWorkerLifecycle.publish(owner: owner, profile: profile, nonce: nonce,
                                              host: hostStamp, worker: child, installedWorkerSHA256: installed ? seal : nil)
            SpacesWorkerLifecycle.trace("worker-lifecycle-durable", ["pid": child.pid, "generation": owner.generation.uuidString])
        } catch {
            // No request has been submitted. The original child still consumes EOF
            // and destroys its empty engine; never leave an unbound writer usable.
            try? writer.close(); try? reader.close(); try? diagnostic.close()
            throw error
        }
    }
    deinit {
        // Do not terminate the child: it owns the only surviving native leases.
        try? writer.close(); try? reader.close(); try? diagnostic.close()
    }
    private static func signingDigest(_ file: URL, installed: Bool) -> Data? {
        var code: SecStaticCode?, requirement: SecRequirement?, info: CFDictionary?
        var rule = #"identifier "com.holdsnow.nearpane.spaces-engine""#
        if installed {
            rule += #" and anchor apple generic and certificate leaf[subject.OU] = "ZB9D4T66QB" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#
        }
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement, SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess,
              SecCodeCopySigningInformation(code, .init(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    }
    func currentEpoch() throws -> UInt64 {
        stateLock.lock(); defer { stateLock.unlock() }
        guard !failed, !closed, process.isRunning else { throw Failure.channelLost }
        return epoch
    }
    private func abort() {
        writeLock.lock(); defer { writeLock.unlock() }
        stateLock.lock(); failed = true; stateLock.unlock()
        try? writer.close() // EOF requests the same original owner's cleanup.
    }
    func disconnect() { abort() }
    func waitForReleasedExit(seconds: TimeInterval) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while true {
            stateLock.lock(); let wasClosed = closed, wasFailed = failed; stateLock.unlock()
            if wasClosed { return true }
            guard wasFailed else { return false }
            if !process.isRunning {
                guard process.terminationReason == .exit, process.terminationStatus == 0 else { return false }
                finish()
                return true
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
            Thread.sleep(forTimeInterval: 0.02)
        }
    }
    func finish() {
        writeLock.lock(); defer { writeLock.unlock() }
        stateLock.lock(); closed = true; stateLock.unlock()
        try? writer.close(); try? reader.close()
    }
    func revoke() {
        stateLock.lock()
        guard !closed, !failed, epoch < UInt64.max else { stateLock.unlock(); return }
        epoch += 1
        stateLock.unlock()
        control(UInt32(NP_SW_REVOKE), ticket: 0)
    }
    func cancel(_ ticket: UInt64) { control(UInt32(NP_SW_CANCEL), ticket: ticket) }
    private func control(_ operation: UInt32, ticket: UInt64) {
        do { try send(packet(operation, serial: 0, ticket: ticket), seconds: 0.1) }
        catch { abort() }
    }
    private func packet(_ operation: UInt32, serial: UInt64, ticket: UInt64,
                        request: Data? = nil, minimizationSibling: EncodedMinimizationSibling? = nil) throws -> Data {
        var message = NPSpacesWorkerRequest()
        message.magic = UInt32(NP_SW_MAGIC); message.version = UInt32(NP_SW_VERSION)
        message.operation = operation; message.size = UInt32(MemoryLayout<NPSpacesWorkerRequest>.size)
        message.serial = serial; message.ticket = ticket
        if let request {
            guard request.count == MemoryLayout<NPRequest>.size else { throw Failure.protocolMismatch }
            message.request = request.withUnsafeBytes { $0.loadUnaligned(as: NPRequest.self) }
        }
        if operation == NP_SW_SUBMIT_MINIMIZED_SIBLING {
            guard message.request.operation == NP_HIDE_MINIMIZED, let minimizationSibling,
                  minimizationSibling.request.count == MemoryLayout<NPRequest>.size, minimizationSibling.input.count == 5 else { throw Failure.protocolMismatch }
            var pair = NPSpacesSiblingWorkerRequest()
            message.size = UInt32(MemoryLayout<NPSpacesSiblingWorkerRequest>.size)
            pair.command = message
            pair.sibling = minimizationSibling.request.withUnsafeBytes { $0.loadUnaligned(as: NPRequest.self) }
            let input = minimizationSibling.input
            pair.hid = (input[0], input[1], input[2], input[3], input[4])
            return withUnsafeBytes(of: &pair) { Data($0) }
        }
        guard minimizationSibling == nil else { throw Failure.protocolMismatch }
        return withUnsafeBytes(of: &message) { Data($0) }
    }
    private func send(_ data: Data, seconds: TimeInterval) throws {
        writeLock.lock(); defer { writeLock.unlock() }
        stateLock.lock(); let usable = !failed && !closed; stateLock.unlock()
        guard usable else { throw Failure.channelLost }
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.write(writer.fileDescriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if written > 0 { offset += written; continue }
                if written < 0, errno == EINTR { continue }
                guard written < 0, errno == EAGAIN || errno == EWOULDBLOCK else { throw Failure.channelLost }
                try wait(writer.fileDescriptor, event: Int16(POLLOUT), deadline: deadline)
            }
        }
    }
    private func wait(_ fd: Int32, event: Int16, deadline: TimeInterval) throws {
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw Failure.channelLost }
            var descriptor = pollfd(fd: fd, events: event, revents: 0)
            let result = Darwin.poll(&descriptor, 1, Int32(min(5000, max(1, remaining * 1000))))
            if result < 0, errno == EINTR { continue }
            // POLLIN may accompany HUP: consume the final reply before observing EOF.
            if result > 0, descriptor.revents & event != 0 { return }
            throw Failure.channelLost
        }
    }
    private func readBytes(_ count: Int, deadline: TimeInterval) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let received = Darwin.read(reader.fileDescriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if received > 0 { offset += received; continue }
                if received < 0, errno == EINTR { continue }
                guard received < 0, errno == EAGAIN || errno == EWOULDBLOCK else { throw Failure.channelLost }
                try wait(reader.fileDescriptor, event: Int16(POLLIN), deadline: deadline)
            }
        }
        return data
    }
    private func receive(for original: NPRequest? = nil) throws -> (NPSpacesWorkerReply, StageNativeFocusEndpoint?) {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        let data = try readBytes(MemoryLayout<NPSpacesWorkerReply>.size, deadline: deadline)
        let reply = data.withUnsafeBytes { $0.loadUnaligned(as: NPSpacesWorkerReply.self) }
        guard reply.magic == NP_SW_MAGIC, reply.version == NP_SW_VERSION, reply.reserved == 0 else { throw Failure.protocolMismatch }
        if reply.size == data.count { return (reply,nil) }
        guard let original, reply.size == data.count + MemoryLayout<NPMinimizedHandoffEndpoint>.size,
              original.operation == NP_HIDE_MINIMIZED, original.backend == NP_SPACES, reply.operation == NP_SW_POLL,
              reply.transport == NP_OK, reply.receipt.status == NP_PASS, reply.receipt.epoch == original.epoch,
              reply.epoch == original.epoch, UUID(uuid: reply.receipt.intent) == UUID(uuid: original.intent),
              reply.receipt.owned > 0, reply.receipt.flags & UInt32(NP_HIDDEN | NP_OWNED | NP_VISIBLE) == UInt32(NP_HIDDEN | NP_OWNED),
              reply.receipt.native_id > 0, reply.receipt.native_id != original.native_id else { throw Failure.protocolMismatch }
        let body = try readBytes(MemoryLayout<NPMinimizedHandoffEndpoint>.size, deadline: deadline)
        let endpoint = body.withUnsafeBytes { $0.loadUnaligned(as: NPMinimizedHandoffEndpoint.self) }
        guard endpoint.pid > 1, endpoint.pid != original.pid, endpoint.birth > 0, endpoint.reserved == 0 else { throw Failure.protocolMismatch }
        switch (endpoint.kind, endpoint.number) {
        case (1, let n) where n > 0 && n != original.window:
            return (reply,.window(.init(pid: endpoint.pid,birth: endpoint.birth,number: n)))
        case (2, 0): return (reply,.finderDesktop(pid: endpoint.pid,birth: endpoint.birth))
        default: throw Failure.protocolMismatch
        }
    }
    func exchange(_ operation: UInt32, ticket: UInt64 = 0, request: Data? = nil, minimizationSibling: EncodedMinimizationSibling? = nil) throws -> SpacesWorkerResponse {
        exchangeLock.lock(); defer { exchangeLock.unlock() }
        do {
            _ = try currentEpoch()
            if !ready {
                let (hello, _) = try receive()
                guard hello.operation == NP_SW_READY, hello.serial == 0, hello.ticket == 0,
                      hello.transport == NP_OK, hello.epoch == 1 else { throw Failure.protocolMismatch }
                ready = true
            }
            serial += 1
            try send(packet(operation, serial: serial, ticket: ticket, request: request, minimizationSibling: minimizationSibling), seconds: 1)
            let original = operation == NP_SW_POLL ? request?.withUnsafeBytes { $0.loadUnaligned(as: NPRequest.self) } : nil
            let (reply, endpoint) = try receive(for: original)
            guard reply.operation == operation, reply.serial == serial,
                  operation == NP_SW_SUBMIT || operation == NP_SW_SUBMIT_MINIMIZED_SIBLING || reply.ticket == ticket,
                  reply.epoch > 0 || operation == NP_SW_CLOSE && reply.transport == NP_OK
            else { throw Failure.protocolMismatch }
            stateLock.lock(); epoch = max(epoch, reply.epoch); stateLock.unlock()
            let r = reply.receipt
            if operation == NP_SW_POLL, reply.transport == NP_OK {
                guard r.size == MemoryLayout<NPReceipt>.size, r.version == NP_ENGINE_ABI else { throw Failure.protocolMismatch }
            }
            return .init(transport: reply.transport, ticket: reply.ticket,
                         receipt: .init(minimizationHandoffEndpoint: endpoint, status: r.status, flags: r.flags, detail: r.detail, owned: r.owned,
                                        nativeID: r.native_id, epoch: r.epoch,
                                        frame: SurfaceRect(x: r.frame.x, y: r.frame.y, width: r.frame.width, height: r.frame.height),
                                        intent: UUID(uuid: r.intent)))
        } catch { abort(); throw error }
    }
}
