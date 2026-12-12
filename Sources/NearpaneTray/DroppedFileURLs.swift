import AppKit
import UniformTypeIdentifiers

/// Request only the URLs up front. A provider that never calls back must not
/// pin the entire drop (and therefore normal quit) indefinitely. All providers
/// share one deadline shorter than the Host's 15-second quit preparation.
struct DroppedFileURLs {
    static let timeout: Duration = .seconds(10)
    enum Delivery: Sendable {
        case file(URL)
        case failed(String)
    }

    struct Reply: Sendable {
        let delivery: Delivery
        let fingerprint: TrayFileFingerprint?

        init(_ delivery: Delivery, fingerprint: TrayFileFingerprint? = nil) {
            self.delivery = delivery
            self.fingerprint = fingerprint
        }

        // A provider grants a URL to this version, not whichever file
        // happens to occupy the same path once an earlier copy finishes.
        static func file(_ url: URL) -> Self {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do { return .init(.file(url), fingerprint: try TrayFileFingerprint.read(url)) }
            catch { return .init(.failed(FileTrayModule.importMessage(error, name: url.lastPathComponent))) }
        }
    }

    private struct Request {
        // Keep the provider alive through its callback even after the
        // originating drop target is unmounted during shutdown.
        let provider: NSItemProvider
        let stream: AsyncStream<Reply>
        let sender: AsyncStream<Reply>.Continuation
        let progress: Progress

        init(_ provider: NSItemProvider) {
            let (stream, sender) = AsyncStream<Reply>.makeStream(bufferingPolicy: .bufferingOldest(1))
            self.provider = provider
            self.stream = stream
            self.sender = sender
            // Keep validation and self-drop detection in the same store path.
            // Never fall back to a staged file if the original has disappeared.
            let local = ArchiveFileExport.localRecordType.identifier
            let type = provider.hasItemConformingToTypeIdentifier(local) ? local : UTType.fileURL.identifier
            progress = provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                    sender.yield(.file(url))
                } else {
                    sender.yield(.init(.failed("未能读取拖入的文件，请重新拖入。")))
                }
                sender.finish()
            }
        }

        func expire() {
            // The stream keeps the first result, even if a previous file is
            // still being written. A late callback cannot start a second copy.
            if case .enqueued = sender.yield(.init(.failed("拖入来源未及时提供文件，请重新拖入未保存的文件。"))) {
                sender.finish()
                progress.cancel()
            }
        }
    }

    private let deadline: ContinuousClock.Instant
    private let requests: [Request]

    /// Direct URL batches have no provider reply. Bind every queued source
    /// before writing the first one. Single items go straight to the store,
    /// whose coordinated copy takes its own initial snapshot.
    static func snapshots(_ urls: [URL]) async -> [Reply] {
        if urls.count == 1 { return [.init(.file(urls[0]))] }
        return urls.map(Reply.file)
    }

    @MainActor init(_ providers: [NSItemProvider], timeout: Duration = DroppedFileURLs.timeout) {
        deadline = ContinuousClock.now + timeout
        requests = providers.map(Request.init)
    }

    @MainActor func receive(_ accept: @MainActor (Delivery) async -> Void) async {
        await receiveIndexed { _, reply in
            if case .file(let url) = reply.delivery,
               (try? TrayFileFingerprint.read(url)) != reply.fingerprint {
                await accept(.failed(FileTrayModule.importMessage(TrayFileSourceChanged(), name: url.lastPathComponent)))
            } else {
                await accept(reply.delivery)
            }
        }
    }

    @MainActor func receiveIndexed(_ accept: @MainActor (Int, Reply) async -> Void) async {
        let expiry = Task {
            try await Task.sleep(until: deadline, clock: .continuous)
            for request in requests { request.expire() }
        }
        defer { expiry.cancel() }
        // A missing first reply must not delay the other files. Only the
        // streams cross isolation. Keep providers alive and publish serially
        // on the caller's actor, preserving each provider's original index.
        await withTaskGroup(of: (Int, Reply).self) { group in
            for (index, request) in requests.enumerated() {
                let stream = request.stream
                group.addTask {
                    for await delivery in stream { return (index, delivery) }
                    return (index, .init(.failed("未能读取拖入的文件，请重新拖入。")))
                }
            }
            for await (index, delivery) in group { await accept(index, delivery) }
        }
    }
}
