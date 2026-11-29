import Foundation

/// The host supplies only its verified installed official module directory.
/// An explicit directory has no embedded/development fallback, even if deleted.
public enum RiftletModuleResources {
    private final class Location: @unchecked Sendable {
        let lock = NSLock()
        var directory: URL?
    }
    private static let location = Location()

    public static func configure(directory: URL?) {
        location.lock.lock()
        defer { location.lock.unlock() }
        location.directory = directory
    }

    static func resolve() throws -> Bundle {
        location.lock.lock()
        let installed = location.directory
        location.lock.unlock()
        if let installed {
            let url = installed.appendingPathComponent("Riftlet_RiftletAdapters.bundle", isDirectory: true)
            guard url.standardizedFileURL == url.resolvingSymlinksInPath(),
                  FileManager.default.fileExists(atPath: url.path),
                  let bundle = Bundle(url: url) else { throw WebAdapterError.programUnavailable }
            return bundle
        }
        if Bundle.main.bundleURL.pathExtension == "app" {
            guard let url = Bundle.main.resourceURL?.appendingPathComponent("Riftlet_RiftletAdapters.bundle"),
                  let bundle = Bundle(url: url) else { throw WebAdapterError.programUnavailable }
            return bundle
        }
        return .module
    }
}
