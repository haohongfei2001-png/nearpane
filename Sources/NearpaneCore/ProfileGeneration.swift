import Foundation
import Darwin

/// All versions using profile format 1 must hold this lease until every domain and helper has stopped.
public final class ProfileLease: Sendable {
    public static let marker = Data("Nearpane P5.3\n".utf8)
    public let root: URL
    private let descriptor: Int32
    private let ownerPID = getpid()

    public init(root: URL) throws {
        try Self.checkPath(root)
        let fd = open(root.appendingPathComponent("writer.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == getuid() else {
            Darwin.close(fd)
            throw CocoaError(.fileWriteNoPermission)
        }
        var result: Int32
        repeat { result = flock(fd, LOCK_EX | LOCK_NB) } while result == -1 && errno == EINTR
        guard result == 0 else {
            let reason = errno
            Darwin.close(fd)
            guard reason == EWOULDBLOCK else { throw POSIXError(POSIXErrorCode(rawValue: reason) ?? .EIO) }
            throw NSError(domain: "Nearpane.Profile", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "另一个 Nearpane 正在使用这份资料。请先退出该版本，再重新打开。"])
        }
        self.root = root
        descriptor = fd
    }

    deinit {
        // A helper in fork/exec may momentarily hold the same open file description,
        // even with O_CLOEXEC. The owning Host has drained its writers at this point.
        if getpid() == ownerPID { _ = flock(descriptor, LOCK_UN) }
        Darwin.close(descriptor)
    }

    public static func checkPath(_ url: URL) throws {
        guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw CocoaError(.fileReadNoPermission) }
    }

    /// A fresh user library may not have Application Support yet. Establish the
    /// parent before staging the atomic profile, without following symbolic links.
    public static func ensureProfileParent(_ parent: URL) throws {
        let fm = FileManager.default
        var current = parent
        var missing: [URL] = []
        // Inspect the missing chain before writing anything. A dangling link is
        // an existing non-directory, not permission to create its destination.
        while true {
            try checkPath(current)
            var info = stat()
            if lstat(current.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileWriteNoPermission) }
                break
            }
            guard errno == ENOENT else { throw CocoaError(.fileWriteNoPermission) }
            missing.append(current)
            let next = current.deletingLastPathComponent()
            guard next.path != current.path else { throw CocoaError(.fileWriteNoPermission) }
            current = next
        }
        for directory in missing.reversed() {
            try checkPath(directory)
            do { try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
            catch {
                // Another normal first launch may have created the same parent.
                // Accept only a real directory, then reapply the path check.
                var info = stat()
                guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { throw error }
            }
            try checkPath(directory)
        }
        try checkPath(parent)
        var info = stat()
        guard lstat(parent.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == getuid() else { throw CocoaError(.fileWriteNoPermission) }
    }

    package static func syncDirectory(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { Darwin.close(fd) }
        var result: Int32
        repeat { result = fsync(fd) } while result == -1 && errno == EINTR
        guard result == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    public func activeGeneration() throws -> URL {
        try activeGeneration(publicRelease: PublicReleasePreset.isActive)
    }

    // Read only after acquiring the lease. A damaged index must not wait on a
    // pipe, or make the host allocate the entire contents of a misplaced file.
    private func readMetadata(_ url: URL, limit: Int) throws -> Data {
        try Self.checkPath(url)
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_size > 0, info.st_size <= limit else { throw CocoaError(.fileReadCorruptFile) }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count == info.st_size else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    /// Validate just the index and format for read-only rescue. This must
    /// never be used to open a writable profile or skip its store checks.
    package func recoveryGeneration() throws -> URL {
        var transaction = stat()
        guard lstat(root.appendingPathComponent("transaction.json").path, &transaction) == -1, errno == ENOENT else {
            throw CocoaError(.fileReadCorruptFile)
        }
        struct Index: Decodable { let format: Int, active: String, previous: String? }
        let pointer = root.appendingPathComponent("profile-index.json")
        let data = try readMetadata(pointer, limit: 1024 * 1024)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], json["imports"] is [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let index = try JSONDecoder().decode(Index.self, from: data)
        guard index.format == 1, UUID(uuidString: index.active)?.uuidString.lowercased() == index.active,
              index.previous.map({ UUID(uuidString: $0)?.uuidString.lowercased() == $0 && $0 != index.active }) ?? true else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let generation = root.appendingPathComponent("generations/").appendingPathComponent(index.active)
        guard try readMetadata(generation.appendingPathComponent("profile.version"), limit: Self.marker.count) == Self.marker else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return generation
    }

    package func activeGeneration(publicRelease: Bool) throws -> URL {
        let generation = try recoveryGeneration()
        // The public preset does not initialize unshipped voice storage or the
        // optional screenshot database. Existing stores still require safe files.
        let deferredFiles: Set<String> = publicRelease
            ? ["Nearpane/Voice/Saytile.sqlite", "Nearpane/Voice/.writer-lock", "Riftlet/queue.sqlite"] : []
        for path in ["profile.version", "Nearpane/host-configuration.json", "Nearpane/Voice/Saytile.sqlite",
                     "Nearpane/Voice/.writer-lock", "Riftlet/queue.sqlite", "Riftlet/instance.lock"] {
            let file = generation.appendingPathComponent(path)
            try Self.checkPath(file)
            var info = stat()
            let exists = lstat(file.path, &info) == 0
            if !exists {
                guard deferredFiles.contains(path), errno == ENOENT else { throw CocoaError(.fileReadCorruptFile) }
                // A missing child below a dangling/symbolic directory is not an
                // uninitialized store. Foundation can leave such paths unresolved.
                var parent = file.deletingLastPathComponent()
                while parent.path != generation.path {
                    var directory = stat()
                    if lstat(parent.path, &directory) == 0 {
                        guard directory.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileReadCorruptFile) }
                    } else if errno != ENOENT { throw CocoaError(.fileReadCorruptFile) }
                    parent.deleteLastPathComponent()
                }
            } else if info.st_mode & S_IFMT != S_IFREG || info.st_nlink != 1 {
                throw CocoaError(.fileReadCorruptFile)
            }
            if publicRelease && path.hasSuffix(".sqlite") {
                for suffix in ["-wal", "-shm", "-journal"] {
                    var sidecar = stat()
                    if lstat(file.path + suffix, &sidecar) != 0 {
                        guard errno == ENOENT else { throw CocoaError(.fileReadCorruptFile) }
                        continue
                    }
                    // Public builds never open or seed the retired voice store.
                    // Preserve its regular recovery files, even without a DB.
                    // A missing screenshot index still cannot be treated as new.
                    guard exists || path == "Nearpane/Voice/Saytile.sqlite",
                          sidecar.st_mode & S_IFMT == S_IFREG, sidecar.st_nlink == 1,
                          sidecar.st_uid == getuid() else { throw CocoaError(.fileReadCorruptFile) }
                }
            }
        }
        return generation
    }
}
