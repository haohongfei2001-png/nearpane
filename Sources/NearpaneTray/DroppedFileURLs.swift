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

    private struct Request {
        // Keep the provider alive through its callback even after the
        // originating drop target is unmounted during shutdown.
        let provider: NSItemProvider
        let stream: AsyncStream<Delivery>
        let sender: AsyncStream<Delivery>.Continuation
        let progress: Progress

        init(_ provider: NSItemProvider) {
            let (stream, sender) = AsyncStream<Delivery>.makeStream(bufferingPolicy: .bufferingOldest(1))
            self.provider = provider
            self.stream = stream
            self.sender = sender
            progress = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                    sender.yield(.file(url))
                } else {
                    sender.yield(.failed("未能读取拖入的文件，请重新拖入。"))
                }
                sender.finish()
            }
        }

        func expire() {
            // The stream keeps the first result, even if a previous file is
            // still being written. A late callback cannot start a second copy.
            if case .enqueued = sender.yield(.failed("拖入来源未及时提供文件，请重新拖入未保存的文件。")) {
                sender.finish()
                progress.cancel()
            }
        }
    }

    private let deadline: ContinuousClock.Instant
    private let requests: [Request]

    @MainActor init(_ providers: [NSItemProvider], timeout: Duration = DroppedFileURLs.timeout) {
        deadline = ContinuousClock.now + timeout
        requests = providers.map(Request.init)
    }

    @MainActor func receive(_ accept: @MainActor (Delivery) async -> Void) async {
        await receiveIndexed { _, delivery in await accept(delivery) }
    }

    @MainActor func receiveIndexed(_ accept: @MainActor (Int, Delivery) async -> Void) async {
        let expiry = Task {
            try await Task.sleep(until: deadline, clock: .continuous)
            for request in requests { request.expire() }
        }
        defer { expiry.cancel() }
        // A missing first reply must not delay the other files. Only the
        // streams cross isolation. Keep providers alive and publish serially
        // on the caller's actor, preserving each provider's original index.
        await withTaskGroup(of: (Int, Delivery).self) { group in
            for (index, request) in requests.enumerated() {
                let stream = request.stream
                group.addTask {
                    for await delivery in stream { return (index, delivery) }
                    return (index, .failed("未能读取拖入的文件，请重新拖入。"))
                }
            }
            for await (index, delivery) in group { await accept(index, delivery) }
        }
    }
}
