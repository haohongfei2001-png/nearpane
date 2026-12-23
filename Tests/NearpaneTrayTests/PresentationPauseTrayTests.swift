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
    @Test func retryOfFailedEndKeepsTheRealGapAndEarlierHistory() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: base) }
        let file = base.appendingPathComponent(".private-capture-periods.json")
        var ledger = PresentationExclusions()
        func time(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
        try ledger.record(privateMode: true, in: base, now: time(10))
        try ledger.record(privateMode: false, in: base, now: time(20))
        try ledger.record(privateMode: true, in: base, now: time(30))
        let original = try Data(contentsOf: file)
        let damaged = Data("unreadable".utf8)
        try damaged.write(to: file)
        #expect(throws: (any Error).self) { try ledger.record(privateMode: false, in: base, now: time(40)) }
        #expect(try Data(contentsOf: file) == damaged)
        try original.write(to: file)
        try ledger.record(privateMode: true, in: base, now: time(50))
        try ledger.record(privateMode: false, in: base, now: time(60))
        let periods = try PresentationExclusions.dates(in: base, now: time(70))
        #expect(periods == [10.0, 30, 50].map { DateInterval(start: time($0), duration: 10) })
        #expect(!ledger.hasPending)
    }

    @Test(arguments: ["link", "alias", "unrecognized"])
    func inPlaceRevocationRefusesSharedOrUnknownFiles(_ kind: String) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: false)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
            try? fm.removeItem(at: base)
        }
        let path = CaptureFolderConsent.location(in: base)
        let other = base.appendingPathComponent("unrelated")
        let bytes = try JSONEncoder().encode(CaptureFolderConsent(selected: base))
        try bytes.write(to: other)
        switch kind {
        case "link": try fm.linkItem(at: other, to: path)
        case "alias": try fm.createSymbolicLink(at: path, withDestinationURL: other)
        default: try Data("unrecognized".utf8).write(to: path)
        }
        let before = try Data(contentsOf: path)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: base.path)
        #expect(throws: (any Error).self) { try CaptureFolderConsent.forget(in: base) }
        #expect(try Data(contentsOf: path) == before)
        #expect(try Data(contentsOf: other) == bytes)
    }

    @Test(arguments: [false, true])
    func explicitStopSurvivesRemovalFailureAndReconnect(denyFileWrite: Bool) async throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        let library = base.appendingPathComponent("library")
        let source = base.appendingPathComponent("screenshots")
        let grant = CaptureFolderConsent.location(in: library)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: library.path)
            try? fm.removeItem(at: base)
        }
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        let image = source.appendingPathComponent("existing.png")
        let bytes = Data("original".utf8)
        try bytes.write(to: image)
        let store = try QueueStore(databaseURL: library.appendingPathComponent("queue.sqlite"))
        func makeTray() -> TrayModule {
            let tray = TrayModule(productAttachments: true) { change, error in
                TrayOwner(store: store, root: library, adapter: UnavailableAdapter(), policy: .init(),
                          captureEntry: true, pin: { throw LibraryError.incompatible },
                          permission: { _,_ in .denied }, notify: change, report: error)
            }
            tray.captureLocation = { PresentationTestLocation(source) }
            return tray
        }
        let tray = makeTray()
        try tray.start()
        await tray.connect()
        await tray.collect(from: source)
        try #require(tray.collectionEnabled && tray.hasSavedCollection)
        if denyFileWrite { try fm.setAttributes([.posixPermissions: 0o400], ofItemAtPath: grant.path) }
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: library.path)
        tray.stopCollecting()
        #expect(!tray.collectionEnabled && tray.collectionStopPending == denyFileWrite)
        if denyFileWrite {
            #expect(tray.issue?.contains("重开") == true)
            tray.disconnect()
            await tray.finishStopping()
            await tray.connect()
            await tray.recheckCollection()
            #expect(tray.connected && tray.collectionStopPending && !tray.collectionEnabled)
            #expect(try CaptureFolderConsent.read(in: library) != nil)
        } else {
            #expect(try CaptureFolderConsent.read(in: library) == nil)
        }
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: library.path)
        if denyFileWrite { tray.stopCollecting() }
        #expect(!tray.hasSavedCollection && !tray.collectionStopPending)
        tray.stop()
        await tray.finishStopping()
        let reopened = makeTray()
        try reopened.start()
        await reopened.connect()
        #expect(reopened.connected && !reopened.collectionEnabled && !reopened.hasSavedCollection)
        await reopened.collect(from: source)
        #expect(reopened.collectionEnabled)
        reopened.stopCollecting()
        reopened.stop()
        await reopened.finishStopping()
        #expect(try Data(contentsOf: image) == bytes)
    }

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
