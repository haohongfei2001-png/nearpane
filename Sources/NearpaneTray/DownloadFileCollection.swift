import Darwin
import Foundation

struct DownloadFile: Sendable {
    let url: URL
    let fingerprint: TrayFileFingerprint
}

enum DownloadImportResult: Sendable { case saved, changed, failed(String), gone, stopped }
enum DownloadCollectionState: Equatable, Sendable { case watching, accessDenied, unavailable, saveFailed(String) }

/// One native directory watch. It never recursively observes the user's files.
private final class DownloadDirectoryWatch: @unchecked Sendable {
    let identity: TrayFileFingerprint.Identity
    private let source: DispatchSourceFileSystemObject

    init(_ directory: URL, changed: @escaping @Sendable () -> Void,
         lost: @escaping @Sendable () -> Void) throws {
        let fd = open(directory.path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            close(fd); throw CocoaError(.fileReadNoSuchFile)
        }
        identity = .init(device: info.st_dev, inode: info.st_ino,
            birthSeconds: info.st_birthtimespec.tv_sec, birthNanoseconds: info.st_birthtimespec.tv_nsec)
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .revoke, .attrib],
            queue: DispatchQueue(label: "com.holdsnow.nearpane.downloads", qos: .utility))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if !source.data.intersection([.rename, .delete, .revoke]).isEmpty { lost() }
            else { changed() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }
    func cancel() { source.cancel() }
    deinit { source.cancel() }

    static func currentIdentity(at url: URL) throws -> TrayFileFingerprint.Identity {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileReadNoSuchFile) }
        return .init(device: info.st_dev, inode: info.st_ino,
            birthSeconds: info.st_birthtimespec.tv_sec, birthNanoseconds: info.st_birthtimespec.tv_nsec)
    }
}

/// Automatic intake is a session over one Downloads folder, not a history
/// importer. Idle sessions have no timers. Only newly arrived, unsettled or
/// failed candidates are rechecked; their bytes are read by the existing store.
actor DownloadFileCollection {
    private struct Candidate {
        var file: DownloadFile
        var unchangedSince: Date
        var nextAttempt: Date
        var failures = 0
        var issue: String?
    }
    private let directory: URL
    private let savedFiles: URL
    private let quietInterval: TimeInterval
    private let retryInterval: TimeInterval
    private let importFiles: @Sendable ([DownloadFile]) async -> [TrayFileFingerprint.Identity: DownloadImportResult]
    private let stateChanged: @Sendable (DownloadCollectionState) async -> Void
    private var watch: DownloadDirectoryWatch?
    private var parentWatch: DownloadDirectoryWatch?
    private var directoryIdentity: TrayFileFingerprint.Identity?
    private var known = Set<TrayFileFingerprint.Identity>()
    private var candidates: [TrayFileFingerprint.Identity: Candidate] = [:]
    private var scheduled: Task<Void, Never>?
    private var scheduledAt: Date?
    private var watchGeneration: UInt64 = 0
    private var stopped = false
    private var working = false
    private var needsScan = false
    private var needsConnection = true
    private var lastState: DownloadCollectionState?

    init(directory: URL, savedFiles: URL, quietInterval: TimeInterval = 2,
         retryInterval: TimeInterval = 5,
         importFiles: @escaping @Sendable ([DownloadFile]) async -> [TrayFileFingerprint.Identity: DownloadImportResult],
         stateChanged: @escaping @Sendable (DownloadCollectionState) async -> Void) {
        self.directory = directory.standardizedFileURL.resolvingSymlinksInPath()
        self.savedFiles = savedFiles.standardizedFileURL.resolvingSymlinksInPath()
        self.quietInterval = quietInterval; self.retryInterval = retryInterval
        self.importFiles = importFiles; self.stateChanged = stateChanged
    }

    func start() async { await work() }

    deinit { scheduled?.cancel(); watch?.cancel(); parentWatch?.cancel() }

    func stop() {
        stopped = true
        scheduled?.cancel(); scheduled = nil; scheduledAt = nil
        watch?.cancel(); watch = nil; parentWatch?.cancel(); parentWatch = nil
        candidates = [:]; known = []
    }

    /// Wake and foreground events recover an unavailable directory or reconcile
    /// a missed event. Reattaching a replacement folder starts a fresh baseline.
    func resume(retryFailures: Bool = false) async {
        guard !stopped else { return }
        if retryFailures {
            for id in Array(candidates.keys) { candidates[id]?.nextAttempt = .distantPast }
        }
        needsConnection = watch == nil; needsScan = true
        await work()
    }

    private func changed(generation: UInt64) {
        guard !stopped, generation == watchGeneration else { return }
        needsScan = true
        schedule(at: Date().addingTimeInterval(0.15))
    }

    private func lost(generation: UInt64) async {
        guard !stopped, generation == watchGeneration else { return }
        watchGeneration &+= 1
        watch?.cancel(); watch = nil
        scheduled?.cancel(); scheduled = nil; scheduledAt = nil
        watchParent()
        needsConnection = true
        await publishState(.unavailable)
        schedule(at: Date().addingTimeInterval(0.15))
    }

    private func parentChanged() {
        guard !stopped, watch == nil else { return }
        needsConnection = true
        schedule(at: Date().addingTimeInterval(0.15))
    }

    private func watchParent() {
        guard parentWatch == nil, !stopped else { return }
        parentWatch = try? DownloadDirectoryWatch(directory.deletingLastPathComponent(),
            changed: { [weak self] in Task { await self?.parentChanged() } },
            lost: { [weak self] in Task { await self?.parentLost() } })
    }

    private func parentLost() {
        parentWatch?.cancel(); parentWatch = nil
        // Wake, application activation, or the explicit retry can reattach even
        // when the containing volume disappeared. There is no idle polling.
    }

    private func connect() async {
        needsConnection = false
        do {
            guard directory.path != savedFiles.path,
                  !savedFiles.path.hasPrefix(directory.path + "/"),
                  !directory.path.hasPrefix(savedFiles.path + "/") else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            watchGeneration &+= 1
            let generation = watchGeneration
            let newWatch = try DownloadDirectoryWatch(directory,
                changed: { [weak self] in Task { await self?.changed(generation: generation) } },
                lost: { [weak self] in Task { await self?.lost(generation: generation) } })
            let snapshot = try contents()
            if directoryIdentity != newWatch.identity {
                // Existing files, including a replacement folder's history,
                // are never a backlog. Browser temporary names are excluded,
                // so their later final rename is still a new arrival.
                known = Set(snapshot.keys); candidates = [:]
                directoryIdentity = newWatch.identity
            } else {
                merge(snapshot, now: .now)
            }
            watch = newWatch
            parentWatch?.cancel(); parentWatch = nil
            needsScan = true
            await publishState(.watching)
        } catch {
            watch?.cancel(); watch = nil
            watchParent()
            await publishState(Self.permissionDenied(error) ? .accessDenied : .unavailable)
        }
    }

    private func contents() throws -> [TrayFileFingerprint.Identity: DownloadFile] {
        // Listing the direct children establishes identities; it reads no file
        // contents and never traverses Downloads subfolders or packages.
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var files: [TrayFileFingerprint.Identity: DownloadFile] = [:]
        for url in urls where Self.isCompletedName(url.lastPathComponent) {
            guard let fingerprint = try? TrayFileFingerprint.read(url) else { continue }
            files[fingerprint.identity] = .init(url: url, fingerprint: fingerprint)
        }
        return files
    }

    static func isCompletedName(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !name.hasPrefix("."), !name.hasPrefix("~"), !name.hasSuffix("~") else { return false }
        return ![".crdownload", ".download", ".part", ".partial", ".tmp", ".temp", ".filepart"]
            .contains(where: lower.hasSuffix)
    }

    private func merge(_ files: [TrayFileFingerprint.Identity: DownloadFile], now: Date) {
        for (id, file) in files {
            if var pending = candidates[id] {
                if pending.file.url != file.url || pending.file.fingerprint != file.fingerprint {
                    pending.unchangedSince = now; pending.nextAttempt = now; pending.failures = 0
                    pending.issue = nil
                }
                pending.file = file; candidates[id] = pending
            } else if !known.contains(id) {
                candidates[id] = .init(file: file, unchangedSince: now, nextAttempt: now)
            }
        }
        candidates = candidates.filter { files[$0.key] != nil }
        known = Set(files.keys)
    }

    private func work() async {
        guard !stopped, !working else { return }
        scheduled?.cancel(); scheduled = nil; scheduledAt = nil
        working = true
        defer { working = false; scheduleNext() }
        if needsConnection { await connect() }
        guard !stopped, watch != nil else { return }
        do {
            if let watch, try DownloadDirectoryWatch.currentIdentity(at: directory) != watch.identity {
                watch.cancel(); self.watch = nil
                await connect()
            }
        } catch {
            watch?.cancel(); watch = nil; watchParent()
            await publishState(Self.permissionDenied(error) ? .accessDenied : .unavailable)
            return
        }
        guard !stopped, watch != nil else { return }
        if needsScan {
            needsScan = false
            do { merge(try contents(), now: .now) }
            catch {
                watch?.cancel(); watch = nil; watchParent()
                await publishState(Self.permissionDenied(error) ? .accessDenied : .unavailable)
                return
            }
        }
        let now = Date()
        var ready: [DownloadFile] = []
        for id in Array(candidates.keys) {
            guard var candidate = candidates[id] else { continue }
            do {
                let current = try TrayFileFingerprint.read(candidate.file.url)
                guard current.identity == id else { needsScan = true; continue }
                if current != candidate.file.fingerprint {
                    candidate.file = .init(url: candidate.file.url, fingerprint: current)
                    candidate.unchangedSince = now; candidate.nextAttempt = now; candidate.failures = 0
                    candidate.issue = nil
                    candidates[id] = candidate
                }
                if now >= candidate.nextAttempt, now.timeIntervalSince(candidate.unchangedSince) >= quietInterval {
                    // A quiet network download may still have its destination
                    // open for writing. Only recheck this pending item. Never
                    // follow later edits to an already committed copy.
                    if Self.hasOpenWriter(candidate.file) {
                        candidate.nextAttempt = now.addingTimeInterval(min(2, max(0.2, quietInterval)))
                        candidates[id] = candidate
                    } else {
                        ready.append(candidate.file)
                    }
                }
            } catch {
                if Self.isMissing(error) { needsScan = true }
                else {
                    candidate.nextAttempt = now.addingTimeInterval(retryInterval)
                    candidates[id] = candidate
                }
            }
        }
        guard !ready.isEmpty else { await publishPendingState(); return }
        let results = await importFiles(ready.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent })
        guard !stopped else { return }
        for file in ready {
            let id = file.fingerprint.identity
            guard var candidate = candidates[id] else { continue }
            switch results[id] ?? .stopped {
            case .saved, .stopped: candidates[id] = nil
            case .gone:
                // A missing pathname may have moved within Downloads. Keep
                // the identity pending until merge can locate or retire it.
                needsScan = true
                candidate.unchangedSince = .now
                candidates[id] = candidate
            case .changed:
                needsScan = true
                candidate.unchangedSince = .now
                candidate.nextAttempt = .now
                candidate.issue = nil
                candidates[id] = candidate
            case .failed(let issue):
                candidate.failures += 1
                candidate.issue = issue
                candidate.nextAttempt = Date().addingTimeInterval(min(300,
                    retryInterval * pow(2, Double(min(candidate.failures - 1, 6)))))
                candidates[id] = candidate
            }
        }
        await publishPendingState()
    }

    /// A metadata-only, per-candidate check after the ordinary settling
    /// period. Ask Darwin only for holders of this path under the current
    /// account. Read-only viewers and event observers do not block intake.
    /// If a volume cannot report holders, retain the normal fingerprint and
    /// coordinated-copy checks. No process identifiers or paths are retained.
    static func hasOpenWriter(_ file: DownloadFile) -> Bool {
        let identity = file.fingerprint.identity
        var holders = [pid_t](repeating: 0, count: 32)
        let bytes = holders.withUnsafeMutableBytes { buffer in
            proc_listpidspath(UInt32(PROC_UID_ONLY), getuid(), file.url.path,
                UInt32(PROC_LISTPIDSPATH_EXCLUDE_EVTONLY), buffer.baseAddress, Int32(buffer.count))
        }
        guard bytes > 0 else { return false }
        for pid in holders.prefix(Int(bytes) / MemoryLayout<pid_t>.stride) {
            let required = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard required > 0 else { continue }
            let stride = MemoryLayout<proc_fdinfo>.stride
            var entries = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(required) / stride + 8)
            let used = entries.withUnsafeMutableBytes { buffer in
                proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count))
            }
            guard used > 0 else { continue }
            for entry in entries.prefix(Int(used) / stride) where entry.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var details = vnode_fdinfo()
                let size = Int32(MemoryLayout<vnode_fdinfo>.size)
                guard proc_pidfdinfo(pid, entry.proc_fd, PROC_PIDFDVNODEINFO, &details, size) == size,
                      details.pfi.fi_openflags & UInt32(FWRITE) != 0 else { continue }
                let stat = details.pvi.vi_stat
                if stat.vst_dev == UInt32(bitPattern: identity.device), stat.vst_ino == identity.inode { return true }
            }
        }
        return false
    }

    private func publishPendingState() async {
        guard !stopped, watch != nil else { return }
        if let issue = candidates.values.compactMap(\.issue).sorted().first { await publishState(.saveFailed(issue)) }
        else { await publishState(.watching) }
    }

    private func publishState(_ state: DownloadCollectionState) async {
        guard !stopped, state != lastState else { return }
        lastState = state
        await stateChanged(state)
    }

    private func scheduleNext() {
        guard !stopped else { return }
        if needsConnection || (needsScan && watch != nil) { schedule(at: Date().addingTimeInterval(0.15)); return }
        guard watch != nil else { return }
        let next = candidates.values.map { max($0.nextAttempt, $0.unchangedSince.addingTimeInterval(quietInterval)) }.min()
        if let next { schedule(at: max(next, Date().addingTimeInterval(0.05))) }
    }

    private func schedule(at date: Date) {
        guard !stopped, !working else { return }
        if let scheduledAt, scheduledAt <= date { return }
        scheduled?.cancel(); scheduledAt = date
        scheduled = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) }
            catch { return }
            await self?.work()
        }
    }

    static func permissionDenied(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == NSPOSIXErrorDomain && [EACCES, EPERM].contains(Int32(value.code))
            || value.domain == NSCocoaErrorDomain && value.code == CocoaError.Code.fileReadNoPermission.rawValue
    }

    static func isMissing(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == NSPOSIXErrorDomain && [ENOENT, ENOTDIR].contains(Int32(value.code))
            || value.domain == NSCocoaErrorDomain
                && [CocoaError.Code.fileReadNoSuchFile.rawValue, CocoaError.Code.fileNoSuchFile.rawValue].contains(value.code)
    }
}
