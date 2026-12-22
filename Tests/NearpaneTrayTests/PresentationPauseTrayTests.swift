import Foundation
import RiftletCore
@testable import RiftletCapture
@testable import NearpaneTray
import Testing

private actor PresentationTestLocation: CaptureLocationProviding {
    let url: URL
    init(_ url: URL) { self.url = url }
    func currentDirectory() async throws -> URL { url }
    func start(onChange: @escaping @Sendable () async -> Void) async throws {}
    func stop() async {}
}

@MainActor struct PresentationPauseTrayTests {
    @Test func privacySuspendsWatchWithoutForgettingOrRegrantingConsent() async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("tray-pause-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let library = base.appendingPathComponent("library")
        let source = base.appendingPathComponent("screenshots")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        let tray = TrayModule(productAttachments: true) { change, error in
            TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(),
                      captureEntry: true, pin: { throw LibraryError.incompatible },
                      permission: { _,_ in .denied }, notify: change, report: error)
        }
        tray.captureLocation = { PresentationTestLocation(source) }
        try tray.start()
        await tray.connect()
        await tray.collect(from: source)
        try #require(tray.collectionEnabled && tray.hasSavedCollection)
        let consent = CaptureFolderConsent.location(in: library)
        let original = try Data(contentsOf: consent)
        tray.setPresentationPause(active: true, privacy: false)
        #expect(tray.collectionEnabled)
        for _ in 0..<3 {
            tray.setPresentationPause(active: true, privacy: true)
            #expect(!tray.collectionEnabled && tray.hasSavedCollection)
            tray.startBoardCapture()
            #expect(!tray.captureSessionActive)
            tray.setPresentationPause(active: false, privacy: false)
        }
        let limit = ContinuousClock.now.advanced(by: .seconds(5))
        while !tray.collectionEnabled && ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(tray.collectionEnabled && tray.hasSavedCollection)
        #expect(try Data(contentsOf: consent) == original)
        tray.setPresentationPause(active: true, privacy: true)
        tray.stopCollecting()
        tray.setPresentationPause(active: false, privacy: false)
        #expect(!tray.hasSavedCollection && !fm.fileExists(atPath: consent.path))
        tray.stop()
        await tray.finishStopping()
    }
}
