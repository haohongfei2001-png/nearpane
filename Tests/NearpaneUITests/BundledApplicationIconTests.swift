import AppKit
import Testing
@testable import NearpaneUI

@MainActor
struct BundledApplicationIconTests {
    @Test func settingsSurfacesShareOneOffMainThreadReadAndDecodedImage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-icon-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Nearpane.icns")
        let resource = root.appendingPathComponent("Nearpane.icns")
        try FileManager.default.copyItem(at: source, to: resource)
        let reads = IconResourceReads()
        let loader = BundledApplicationIcon(resource: {
            reads.record()
            return resource
        })
        let firstSurface = Task { @MainActor in _ = await loader.image() }
        let secondSurface = Task { @MainActor in _ = await loader.image() }
        await firstSurface.value
        await secondSurface.value
        let image = try #require(await loader.image())
        #expect(image.isValid && !image.isTemplate)
        #expect(image.size.width > 0 && image.size.width == image.size.height)
        #expect(!image.representations.isEmpty)

        // Both settings surfaces keep the same decoded image; opening another
        // surface must not repeat a filesystem or system-icon lookup.
        try FileManager.default.removeItem(at: resource)
        let again = await loader.image()
        #expect(again === image)
        #expect(reads.mainThreadFlags == [false])
    }

    @Test func missingOrInvalidResourcesLeaveTheIconEmpty() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nearpane-missing-icon-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let corrupt = root.appendingPathComponent("corrupt.icns")
        try Data("not an icon".utf8).write(to: corrupt)
        let resources: [URL?] = [nil, root.appendingPathComponent("missing.icns"), corrupt,
                                 URL(string: "https://invalid.example/Nearpane.icns")]
        for resource in resources {
            let loader = BundledApplicationIcon(resource: { resource })
            #expect(await loader.image() == nil)
            #expect(await loader.image() == nil)
        }
    }
}

private final class IconResourceReads: @unchecked Sendable {
    private let lock = NSLock()
    private var flags: [Bool] = []

    func record() {
        lock.lock(); defer { lock.unlock() }
        flags.append(Thread.isMainThread)
    }

    var mainThreadFlags: [Bool] {
        lock.lock(); defer { lock.unlock() }
        return flags
    }
}
