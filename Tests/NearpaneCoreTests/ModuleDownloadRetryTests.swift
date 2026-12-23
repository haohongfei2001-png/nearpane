import Foundation
import Testing
@testable import NearpaneCore

private actor ModuleTransferFixture {
    private var replies: [Int]
    private(set) var delays: [Int] = []
    private(set) var calls = 0
    private(set) var files: [URL] = []
    let retryAfter: String?

    init(_ replies: [Int], retryAfter: String? = nil) {
        self.replies = replies
        self.retryAfter = retryAfter
    }

    func fetch() throws -> (URL, URLResponse) {
        calls += 1
        guard !replies.isEmpty else { throw OfficialModuleError.integrity }
        let status = replies.removeFirst()
        if status < 0 { throw NSError(domain: NSURLErrorDomain, code: status) }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("body-\(status)".utf8).write(to: path)
        files.append(path)
        return (path, HTTPURLResponse(url: URL(string: "https://example.invalid")!,
                                      statusCode: status, httpVersion: nil,
                                      headerFields: retryAfter.map { ["Retry-After": $0] })!)
    }

    func pause(_ seconds: Int) { delays.append(seconds) }

    func run() async throws -> URL {
        try await OfficialModuleStore.downloadWithRetry(
            fetch: { try await self.fetch() }, pause: { await self.pause($0) })
    }
}

struct ModuleDownloadRetryTests {
    @Test func recoversOnlyTransientFailuresAndRemovesTemporaryBodies() async throws {
        let f = ModuleTransferFixture([URLError.networkConnectionLost.rawValue, 429, 200], retryAfter: "3")
        let archive = try await f.run()
        defer { try? FileManager.default.removeItem(at: archive) }
        #expect(try Data(contentsOf: archive) == Data("body-200".utf8))
        #expect(await f.calls == 3)
        #expect(await f.delays == [1, 3])
        let files = await f.files
        #expect(!files.contains { FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test func exhaustsTemporaryServiceFailuresWithinThreeAttempts() async {
        let f = ModuleTransferFixture([503, 502, 504, 200])
        await #expect(throws: OfficialModuleError.serverUnavailable) { try await f.run() }
        #expect(await f.calls == 3)
        #expect(await f.delays == [1, 2])
        let files = await f.files
        #expect(!files.contains { FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test func stopsOnPermanentErrorsAndLongRetryAfter() async {
        for status in [404, 410, 401, 403, 501, 429, URLError.secureConnectionFailed.rawValue] {
            let f = ModuleTransferFixture([status, 200], retryAfter: status == 429 ? "90" : nil)
            let expected: OfficialModuleError = status < 0 ? .unavailable :
                ([404, 410].contains(status) ? .notPublished : .serverUnavailable)
            await #expect(throws: expected) { try await f.run() }
            #expect(await f.calls == 1)
            #expect(await f.delays.isEmpty)
        }
    }

    @Test func cancellationDuringTransferOrBackoffNeverRetries() async {
        let transfer = ModuleTransferFixture([URLError.cancelled.rawValue, 200])
        await #expect(throws: CancellationError.self) { try await transfer.run() }
        #expect(await transfer.calls == 1)
        let waiting = ModuleTransferFixture([503, 200])
        await #expect(throws: CancellationError.self) {
            try await OfficialModuleStore.downloadWithRetry(
                fetch: { try await waiting.fetch() }, pause: { _ in throw CancellationError() })
        }
        #expect(await waiting.calls == 1)
    }
}
