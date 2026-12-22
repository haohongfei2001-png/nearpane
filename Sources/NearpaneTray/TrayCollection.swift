import Foundation
import Darwin
import RiftletCapture
import RiftletCore

/// The live watch is bound to a directory identity. Never import
/// Riftlet's bookmarks or silently authorize a replacement folder at the same path.
private final class FolderGrant: @unchecked Sendable {
    let directory: URL
    let device: dev_t
    let inode: ino_t
    let scoped: Bool
    init(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        let info: stat
        do { info = try CaptureFolderFailure.directoryIdentity(url) }
        catch {
            if scoped { url.stopAccessingSecurityScopedResource() }
            throw error
        }
        self.scoped = scoped; directory = url; device = info.st_dev; inode = info.st_ino
    }
    func permits(_ url: URL) -> Bool {
        var info = stat()
        return url.standardizedFileURL.path == directory.standardizedFileURL.path &&
            lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR &&
            device == info.st_dev && inode == info.st_ino
    }
    deinit { if scoped { directory.stopAccessingSecurityScopedResource() } }
}

/// A stopped watcher scans the directory again on restart. Keep private
/// creation times out of that scan, including after a quit during a presentation.
struct PresentationExclusions {
    // Keep each unsaved boundary until the whole replacement succeeds. A later
    // presentation must neither overwrite a failed one nor cover the gap.
    private var pending: [DateInterval] = []
    var hasPending: Bool { !pending.isEmpty }

    mutating func record(privateMode: Bool, in root: URL, now: Date = Date()) throws {
        if privateMode {
            pending.append(DateInterval(start: now, end: .distantFuture))
        } else if let open = pending.last, open.end == .distantFuture {
            pending[pending.count - 1] = DateInterval(start: open.start, end: max(open.start, now))
        }
        try flush(in: root)
    }

    mutating func flush(in root: URL) throws {
        guard !pending.isEmpty else { return }
        _ = try Self.dates(in: root, adding: pending)
        // Remember that the end must be recorded even if the grant is revoked.
        if let open = pending.last, open.end == .distantFuture { pending = [open] }
        else { pending.removeAll() }
    }

    static func dates(in root: URL, adding updates: [DateInterval] = [], now: Date = Date()) throws -> [DateInterval] {
        let file = root.appendingPathComponent(".private-capture-periods.json")
        var periods: [DateInterval]
        do { periods = try JSONDecoder().decode([DateInterval].self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { periods = [] }
        if let last = periods.last, last.end == .distantFuture {
            // An interrupted session stays excluded through the next resume.
            let start = min(last.start, updates.first?.start ?? last.start)
            let end = max(start, updates.first?.end ?? now)
            periods[periods.count - 1] = DateInterval(start: start, end: end)
            periods.append(contentsOf: updates.dropFirst())
        } else if updates.isEmpty { return periods }
        else { periods.append(contentsOf: updates) }
        try JSONEncoder().encode(periods).write(to: file, options: .atomic)
        return periods
    }
}

@MainActor
final class TrayCollection {
    let binding: CaptureSourceBinding
    let sourceDirectory: URL
    private let service: CaptureService
    init(owner: TrayOwner, selected: URL, provider: any CaptureLocationProviding, consent: CaptureFolderConsent? = nil,
         invalidated: @escaping @MainActor @Sendable (String) -> Void = { _ in }) throws {
        let grant = try FolderGrant(selected)
        let root = owner.root.standardizedFileURL.path
        let source = selected.resolvingSymlinksInPath().path
        guard consent?.resolves(selected) != false, source != root, !source.hasPrefix(root + "/"), !root.hasPrefix(source + "/") else {
            throw CocoaError(.fileReadNoPermission)
        }
        sourceDirectory = selected
        let change = owner.notify, report = owner.report
        let magnet = owner.magnetEnabled
        let arrival: @MainActor @Sendable (TrayArrival) -> Void = { [weak owner] in owner?.arrived?($0) }
        service = CaptureService(store: owner.store, privateRoot: owner.root, sourceDirectory: selected,
            excludedDates: try PresentationExclusions.dates(in: owner.root),
            permitsRead: { grant.permits($0) && consent?.resolves($0) != false }, onChange: { await change() },
            onImported: { row, observation in
                guard magnet else { return }
                Task(priority: .utility) {
                    guard case let .success(metadata) = observation.readMetadata() else { return }
                    await arrival(.init(id: row.id, ready: observation.readyUptime, source: .system(metadata)))
                }
            },
            onDiagnostic: { diagnostic in
                if [.sourceUnavailable, .sourcePreferenceUnreadable, .sourceVolumeUnidentified].contains(diagnostic.code) {
                    await invalidated(diagnostic.code == .sourceUnavailable
                        ? CaptureFolderFailure.unavailableNotice(for: selected) : diagnostic.userMessage)
                } else { await report(diagnostic.userMessage) }
            })
        binding = CaptureSourceBinding(service: service, provider: provider, permitsSource: { grant.permits($0) && consent?.resolves($0) != false },
            onIssue: { await invalidated($0) })
    }

    func start() async throws {
        try await binding.start()
        let status = await service.statusSnapshot()
        // A file-event subscription alone cannot prove folder/TCC access.
        guard status.isRunning, status.sourceAccessible else { throw CaptureFolderFailure.accessDenied }
    }

    func finish() async {
        await binding.stop()
        // A filesystem scan can still be awaiting an import or its journal callback.
        // Keep this collection's store and exclusive lock alive through that work.
        await service.finishForApplicationExit()
    }
}
