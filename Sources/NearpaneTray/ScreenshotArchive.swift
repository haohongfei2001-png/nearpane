import AppKit
import CryptoKit
import Darwin
import Foundation
import ImageIO
import RiftletCore

struct ScreenshotArchiveEntry: Identifiable, Equatable {
    let record: AssetRecord
    let attachment: String?
    var id: UUID { record.id }
    var date: Date { record.image.capturedAt ?? record.image.firstSeenAt }

    init(_ row: QueueHistoryRecord, policy: ReceiptPolicy, mode: StoreMode) {
        record = row.record
        switch row.attachmentState {
        case .available: attachment = nil
        case .preparing: attachment = "正在准备附加"
        case .needsReview:
            attachment = ProductAttachmentPresentation.inputSubmitted(record: record, operation: row.operation, receipt: row.receipt)
                ? ProductAttachmentPresentation.submitted : "结果待核对"
        case .checkDraft: attachment = "结果待核对"
        case .handedOff: attachment = "已交给草稿，请在草稿中查看。"
        case .originalCardFailed: attachment = "原草稿中的附件显示失败"
        case .confirmedFailure: attachment = "附加失败"
        case .notAttached: attachment = nil
        case .attached:
            if let op = row.operation, let receipt = row.receipt,
               record.status == .used, record.activeOperationID == op.id,
               op.phase == .succeeded, receipt.operationID == op.id, receipt.assetID == record.id,
               op.assetID == record.id, receipt.attempt == op.attempt, receipt.target == op.target,
               receipt.assetSHA256 == record.image.sha256,
               policy.allowsConsumption(receipt: receipt, asset: record.image, mode: mode) {
                attachment = nil
            } else {
                attachment = "结果待核对"
            }
        }
    }
}

struct ScreenshotArchivePage {
    static let size = 24
    let entries: [ScreenshotArchiveEntry]
    let hasOlder: Bool

    init(_ batch: [QueueHistoryRecord], policy: ReceiptPolicy, mode: StoreMode) {
        entries = batch.prefix(Self.size).map { ScreenshotArchiveEntry($0, policy: policy, mode: mode) }
        hasOlder = batch.count > Self.size
    }

    enum Period: CaseIterable {
        case today, yesterday, earlier

        var title: String {
            switch self {
            case .today: "今天"
            case .yesterday: "昨天"
            case .earlier: "更早"
            }
        }
    }

    struct DateSection {
        let period: Period
        let entries: [ScreenshotArchiveEntry]
    }

    func dateSections(now: Date = Date(), calendar: Calendar = .current) -> [DateSection] {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        let grouped = Dictionary(grouping: entries) { entry -> Period in
            if calendar.isDate(entry.date, inSameDayAs: today) { return .today }
            if let yesterday, calendar.isDate(entry.date, inSameDayAs: yesterday) { return .yesterday }
            return .earlier
        }
        return Period.allCases.compactMap { period in
            grouped[period].map { DateSection(period: period, entries: $0) }
        }
    }
}

/// Preserve the grid in place beneath the reader. Only add a filmstrip if
/// there is room for the entire standard reader and a usable thumbnail rail.
struct ScreenshotArchiveLayout {
    static let paneSpacing: CGFloat = 12
    static let dividerWidth: CGFloat = 1
    static var splitSpacing: CGFloat { paneSpacing * 2 + dividerWidth }
    let libraryWidth: CGFloat
    let detailWidth: CGFloat
    let showsLibrary: Bool
    let showsDivider: Bool

    init(width: CGFloat, showingDetail: Bool) {
        let width = max(0, width)
        showsDivider = showingDetail && width >= 900
        showsLibrary = !showingDetail || showsDivider
        libraryWidth = showsDivider ? min(272, floor(width * 0.23)) : width
        detailWidth = showingDetail ? (showsDivider ? width - libraryWidth - Self.splitSpacing : width) : 0
    }
}

struct ScreenshotArchivePreview {
    static let inset: CGFloat = 10
    static let magnification: CGFloat = 2
    let frame: CGRect
    private let bounds: CGSize

    init(for image: ImportedAsset, in bounds: CGSize) {
        self.bounds = bounds
        let width = CGFloat(image.pixelWidth), height = CGFloat(image.pixelHeight)
        let available = CGRect(origin: .zero, size: bounds).insetBy(dx: Self.inset, dy: Self.inset)
        guard width > 0, height > 0, !available.isEmpty else { frame = .zero; return }
        let scale = min(available.width / width, available.height / height)
        let size = CGSize(width: width * scale, height: height * scale)
        frame = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                       width: size.width, height: size.height)
    }

    func zoomOffset(at point: CGPoint) -> CGSize? {
        guard !frame.isEmpty, frame.contains(point) else { return nil }
        return offset(CGSize(width: (frame.midX - point.x) * Self.magnification,
                             height: (frame.midY - point.y) * Self.magnification))
    }

    // Only the part of the scaled image beyond the viewport can be panned.
    // Re-clamp the old origin before applying a drag after a window resize.
    func offset(_ start: CGSize, translatedBy shift: CGSize = .zero) -> CGSize {
        func clamp(_ origin: CGFloat, _ delta: CGFloat, image: CGFloat, viewport: CGFloat) -> CGFloat {
            let limit = max(0, (image * Self.magnification - viewport) / 2)
            let current = min(limit, max(-limit, origin))
            return min(limit, max(-limit, current + delta))
        }
        return CGSize(width: clamp(start.width, shift.width, image: frame.width, viewport: bounds.width),
                      height: clamp(start.height, shift.height, image: frame.height, viewport: bounds.height))
    }

    /// Decode for the image's fitted size on this display, preserving its
    /// aspect ratio. Buckets avoid a new bitmap for every point of live resize.
    static func pixels(for image: ImportedAsset, in bounds: CGSize, displayScale: CGFloat) -> Int {
        let frame = Self(for: image, in: bounds).frame
        guard !frame.isEmpty else { return 0 }
        let original = max(image.pixelWidth, image.pixelHeight)
        let fitted = min(CGFloat(original), ceil(max(frame.width, frame.height) * max(1, displayScale)))
        return min(original, max(1, Int(ceil(fitted / 512)) * 512))
    }
}

/// The archive includes old media that may have gone missing or been replaced since import.
/// Read from one no-follow descriptor and decode only the bytes matching Riftlet's manifest.
actor ScreenshotArchiveMedia {
    typealias OriginalReader = @Sendable (ImportedAsset, URL) -> Data?
    static let shared = ScreenshotArchiveMedia()
    private final class CachedPreview: NSObject {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }
    private let previews = NSCache<NSString, CachedPreview>()
    private final class PendingPreview {
        let id = UUID()
        let image: ImportedAsset
        let root: URL
        let size: Int
        let stamp: String
        var waiters: [UUID: (detail: Bool, result: CheckedContinuation<CGImage?, Never>)] = [:]
        var worker: Task<Void, Never>?

        init(image: ImportedAsset, root: URL, size: Int, stamp: String) {
            self.image = image
            self.root = root
            self.size = size
            self.stamp = stamp
        }
    }

    private var pendingPreviews: [String: PendingPreview] = [:]
    private var queuedPreviews: [String] = []
    private var renderingPreview = false
    var previewWaiterCount: Int { pendingPreviews.values.reduce(0) { $0 + $1.waiters.count } }
    typealias PreviewReader = @Sendable (ImportedAsset, URL) async -> Data?
    private let readPreview: PreviewReader
    private let readOriginal: OriginalReader

    init(readPreview: PreviewReader? = nil, readOriginal: OriginalReader? = nil) {
        self.readOriginal = readOriginal ?? Self.readOriginalBytes
        self.readPreview = readPreview ?? { image, root in Self.readOriginalBytes(image, root: root) }
        previews.totalCostLimit = 48 * 1024 * 1024
        previews.countLimit = 128
    }

    /// Originals use an independent executor. A queue of thumbnails must never
    /// prevent a user copy/drag from reaching its full-resolution bytes.
    func originalBytes(_ image: ImportedAsset, root: URL) async -> Data? {
        guard !Task.isCancelled else { return nil }
        let readOriginal = self.readOriginal
        let reading = Task.detached(priority: .userInitiated) { readOriginal(image, root) }
        return await withTaskCancellationHandler {
            let bytes = await reading.value
            return Task.isCancelled ? nil : bytes
        } onCancel: {
            reading.cancel()
        }
    }

    // A missing or replaced leaf is definitive only inside a trusted directory.
    // An unavailable directory or transient I/O failure must not prune a draft.
    private static func openOriginal(_ image: ImportedAsset, root: URL) throws -> Int32? {
        guard image.byteCount > 0, image.byteCount <= ScreenshotImportLimits.bytes,
              !image.fileName.isEmpty, image.fileName != ".", image.fileName != "..",
              !image.fileName.contains("/"), !image.fileName.utf8.contains(0) else { return nil }
        let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let rootFD = open(root.path, directoryFlags)
        guard rootFD >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { close(rootFD) }
        let mediaFD = openat(rootFD, "media", directoryFlags)
        guard mediaFD >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { close(mediaFD) }
        let file = openat(mediaFD, image.fileName, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if file >= 0 { return file }
        if errno == ENOENT || errno == ELOOP { return nil }
        throw CocoaError(.fileReadUnknown)
    }

    private static func readOriginalBytes(_ image: ImportedAsset, root: URL) -> Data? {
        try? readVerifiedOriginal(image, root: root)?.bytes
    }

    /// Bind a cached URL to the exact descriptor whose bytes passed SHA-256.
    /// A receiver needs the native URL. Reopen through the same no-follow
    /// directory chain at handoff, without reading or hashing the bytes again.
    struct DragOriginal: Sendable {
        let root: URL
        let image: ImportedAsset
        let verified: TrayFileFingerprint
        var url: URL { root.appendingPathComponent("media", isDirectory: true).appendingPathComponent(image.fileName) }

        var isCurrent: Bool {
            guard let fd = try? ScreenshotArchiveMedia.openOriginal(image, root: root) else { return false }
            defer { close(fd) }
            var info = stat()
            return fstat(fd, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
                && info.st_nlink == 1 && ScreenshotArchiveMedia.stamp(info) == verified
        }
    }

    enum RestoreFailure: String, Error {
        case missing = "找不到原图。放回原文件后可重试。"
        case replaced = "原图已被替换或内容不符。放回原文件后可重试。"
        case unreadable = "原图暂时无法读取，请检查访问权限后重试。"
    }

    /// Serialize integrity checks separately from interactive copy and drag.
    /// Only a confirmed absent leaf is missing. A temporarily unavailable
    /// parent directory cannot establish anything about the original.
    actor RestoreVerifier {
        static let shared = RestoreVerifier()
        func source(_ image: ImportedAsset, root: URL) throws -> DragOriginal {
            try Task.checkCancellation()
            let media = root.appendingPathComponent("media", isDirectory: true)
            guard ScreenshotArchiveMedia.hasNoRedirect(root), ScreenshotArchiveMedia.hasNoRedirect(media),
                  !image.fileName.isEmpty, !image.fileName.contains("/"), !image.fileName.utf8.contains(0)
            else { throw RestoreFailure.replaced }
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            let directory = open(media.path, flags)
            guard directory >= 0 else { throw RestoreFailure.unreadable }
            defer { close(directory) }
            var leaf = stat()
            guard fstatat(directory, image.fileName, &leaf, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw errno == ENOENT ? RestoreFailure.missing : RestoreFailure.unreadable
            }
            guard leaf.st_mode & S_IFMT == S_IFREG, leaf.st_nlink == 1 else { throw RestoreFailure.replaced }
            guard let verified = try ScreenshotArchiveMedia.readVerifiedStamp(image, root: root),
                  ScreenshotArchiveMedia.stamp(leaf) == verified else { throw RestoreFailure.replaced }
            return DragOriginal(root: root, image: image, verified: verified)
        }
    }

    func dragOriginal(_ image: ImportedAsset, root: URL) async -> DragOriginal? {
        try? await checkedOriginal(image, root: root)
    }

    func checkedOriginal(_ image: ImportedAsset, root: URL) async throws -> DragOriginal? {
        try Task.checkCancellation()
        let reading = Task.detached(priority: .userInitiated) {
            try Self.readVerifiedStamp(image, root: root)
        }
        return try await withTaskCancellationHandler {
            let result = try await reading.value
            try Task.checkCancellation()
            guard let verified = result else { return nil }
            return DragOriginal(root: root, image: image, verified: verified)
        } onCancel: {
            reading.cancel()
        }
    }

    /// Only an actual deletion overlapping a live export needs an open
    /// descriptor. A rename to Trash must not invalidate the recipient.
    func holdOriginal(_ image: ImportedAsset, root: URL) -> FileHandle? {
        guard let fd = try? Self.openOriginal(image, root: root) else { return nil }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private static func readVerifiedOriginal(_ image: ImportedAsset, root: URL) throws -> (bytes: Data, stamp: TrayFileFingerprint)? {
        guard !Task.isCancelled, let file = try openOriginal(image, root: root) else { return nil }
        return try verify(image, handle: FileHandle(fileDescriptor: file, closeOnDealloc: true))
    }

    /// A drag URL or restore admission needs the verified identity, not a
    /// full Data copy. Preserve the same descriptor and digest checks, and
    /// reject a source whose identity or times change during streamed reading.
    private static func readVerifiedStamp(_ image: ImportedAsset, root: URL) throws -> TrayFileFingerprint? {
        try Task.checkCancellation()
        guard let file = try openOriginal(image, root: root) else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var before = stat(), after = stat()
        guard fstat(file, &before) == 0 else { throw CocoaError(.fileReadUnknown) }
        guard before.st_mode & S_IFMT == S_IFREG, before.st_size == image.byteCount,
              before.st_nlink == 1 else { return nil }
        guard try ScreenshotFileDigest.sha256(handle, byteCount: image.byteCount) == image.sha256
        else { return nil }
        try Task.checkCancellation()
        guard fstat(file, &after) == 0 else { throw CocoaError(.fileReadUnknown) }
        guard after.st_mode & S_IFMT == S_IFREG, after.st_nlink == 1, stamp(before) == stamp(after)
        else { return nil }
        return stamp(after)
    }

    private static func verify(_ image: ImportedAsset, handle: FileHandle, held: Bool = false) throws -> (bytes: Data, stamp: TrayFileFingerprint)? {
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size == image.byteCount,
              info.st_nlink == 1 || (held && info.st_nlink == 0) else { return nil }
        guard let bytes = try handle.read(upToCount: Int(info.st_size)),
              bytes.count == info.st_size else { throw CocoaError(.fileReadUnknown) }
        guard !Task.isCancelled,
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == image.sha256,
              !Task.isCancelled else { return nil }
        return (bytes, stamp(info))
    }

    /// Serialize only transfer reads. No batch-sized fan-out of detached
    /// work or batch-sized collection of completed tasks retaining Data.
    actor DragReader {
        static let shared = DragReader()
        private let cache = NSCache<NSUUID, NSData>()
        private(set) var readCount = 0

        init() {
            cache.totalCostLimit = 24 * 1024 * 1024
            cache.countLimit = 12
        }

        func read(_ image: ImportedAsset, root: URL, key: UUID, held: FileHandle?) -> Data? {
            guard !Task.isCancelled else { return nil }
            if let cached = cache.object(forKey: key as NSUUID) { return cached as Data }
            readCount += 1
            let data: Data?
            if let held {
                do { try held.seek(toOffset: 0) } catch { return nil }
                data = try? ScreenshotArchiveMedia.verify(image, handle: held, held: true)?.bytes
            } else {
                data = ScreenshotArchiveMedia.readOriginalBytes(image, root: root)
            }
            if let data, data.count <= cache.totalCostLimit {
                cache.setObject(data as NSData, forKey: key as NSUUID, cost: data.count)
            }
            return data
        }
    }

    private static func fingerprint(_ image: ImportedAsset, root: URL) -> String? {
        guard let fd = try? openOriginal(image, root: root) else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == image.byteCount, info.st_nlink == 1 else { return nil }
        return "\(info.st_dev):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec):\(info.st_ctimespec.tv_sec):\(info.st_ctimespec.tv_nsec)"
    }

    func preview(_ image: ImportedAsset, root: URL, pixels: Int, detail: Bool = false) async -> CGImage? {
        guard pixels > 0, !Task.isCancelled, let stamp = Self.fingerprint(image, root: root) else { return nil }
        let size = min(pixels, max(image.pixelWidth, image.pixelHeight))
        let key = root.path + "/" + image.fileName + ":" + image.sha256 + ":" + stamp + ":" + String(size)
        if let cached = previews.object(forKey: key as NSString) { return cached.image }
        let waiter = UUID()
        let rendered: CGImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                let request: PendingPreview
                if let pending = pendingPreviews[key] { request = pending }
                else {
                    request = PendingPreview(image: image, root: root, size: size, stamp: stamp)
                    pendingPreviews[key] = request
                    queuedPreviews.append(key)
                }
                request.waiters[waiter] = (detail, continuation)
                startNextPreview()
            }
        } onCancel: {
            Task { await self.withdrawPreview(key: key, waiter: waiter) }
        }
        return Task.isCancelled ? nil : rendered
    }

    private func withdrawPreview(key: String, waiter: UUID) {
        guard let request = pendingPreviews[key],
              let removed = request.waiters.removeValue(forKey: waiter) else { return }
        removed.result.resume(returning: nil)
        guard request.waiters.isEmpty else { return }
        pendingPreviews[key] = nil
        queuedPreviews.removeAll { $0 == key }
        request.worker?.cancel()
    }

    /// Submit only the running job. Queued requests remain withdrawable and
    /// a detail joining an existing thumbnail immediately raises its priority.
    private func startNextPreview() {
        guard !renderingPreview, !queuedPreviews.isEmpty else { return }
        let index = queuedPreviews.firstIndex { key in
            pendingPreviews[key]?.waiters.values.contains(where: { $0.detail }) == true
        } ?? 0
        let key = queuedPreviews.remove(at: index)
        guard let request = pendingPreviews[key] else { startNextPreview(); return }
        renderingPreview = true
        let priority: TaskPriority = request.waiters.values.contains { $0.detail } ? .userInitiated : .utility
        let image = request.image, root = request.root, size = request.size, stamp = request.stamp
        let id = request.id, reader = readPreview
        request.worker = Task.detached(priority: priority) {
            let rendered: CGImage?
            if !Task.isCancelled, let bytes = await reader(image, root), !Task.isCancelled,
               let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
               let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: size,
                    kCGImageSourceShouldCacheImmediately: true
               ] as CFDictionary), !Task.isCancelled, Self.fingerprint(image, root: root) == stamp {
                rendered = thumbnail
            } else { rendered = nil }
            await self.finishPreview(key: key, id: id, rendered: rendered)
        }
    }

    private func finishPreview(key: String, id: UUID, rendered: CGImage?) {
        renderingPreview = false
        defer { startNextPreview() }
        // The same asset may have been requested again after all original
        // waiters left. A cancelled worker must never consume the new waiters.
        guard let request = pendingPreviews[key], request.id == id else { return }
        pendingPreviews[key] = nil
        if let rendered { previews.setObject(CachedPreview(rendered), forKey: key as NSString,
                                              cost: rendered.bytesPerRow * rendered.height) }
        for waiter in request.waiters.values { waiter.result.resume(returning: rendered) }
    }

    private static func stamp(_ info: stat) -> TrayFileFingerprint {
        .init(identity: .init(device: info.st_dev, inode: info.st_ino,
                             birthSeconds: info.st_birthtimespec.tv_sec, birthNanoseconds: info.st_birthtimespec.tv_nsec),
              size: info.st_size, modifiedSeconds: info.st_mtimespec.tv_sec,
              modifiedNanoseconds: info.st_mtimespec.tv_nsec, changedSeconds: info.st_ctimespec.tv_sec,
              changedNanoseconds: info.st_ctimespec.tv_nsec)
    }

    /// Only a proven absence, redirected path or changed identity permits
    /// retiring the index alone. In particular, EACCES and I/O errors must
    /// reach the caller while the user can still retry the record.
    private static func unavailable(_ code: Int32) throws -> TrayFileFingerprint? {
        if code == ENOENT || code == ELOOP || code == ENOTDIR { return nil }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    private static func hasNoRedirect(_ directory: URL) -> Bool {
        // A directory URL may carry a trailing slash, and Darwin exposes the
        // same temporary directory under both /var and /private/var.
        func path(_ url: URL) -> String {
            let path = url.path
            if path.hasPrefix("/private/var/") || path.hasPrefix("/private/tmp/") {
                return String(path.dropFirst("/private".count))
            }
            return path
        }
        return directory.isFileURL && path(directory.standardizedFileURL) == path(directory.resolvingSymlinksInPath())
    }

    func deletionIdentity(_ image: ImportedAsset, root: URL,
                          matching verified: TrayFileFingerprint? = nil) throws -> TrayFileFingerprint? {
        let name = image.fileName
        let managedName = name.hasPrefix(image.id.uuidString.lowercased() + ".")
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\\"),
              !name.utf8.contains(0), managedName,
              image.sha256.utf8.count == 64, image.sha256.allSatisfy(\.isHexDigit)
        else { return nil }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let rootFD = open(root.path, flags)
        guard rootFD >= 0 else { return try Self.unavailable(errno) }
        defer { close(rootFD) }
        let mediaFD = openat(rootFD, "media", flags)
        guard mediaFD >= 0 else { return try Self.unavailable(errno) }
        defer { close(mediaFD) }
        let media = root.appendingPathComponent("media", isDirectory: true)
        guard Self.hasNoRedirect(root), Self.hasNoRedirect(media) else { return nil }
        var info = stat()
        guard fstatat(mediaFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return try Self.unavailable(errno) }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == geteuid(),
              info.st_size == image.byteCount else { return nil }
        let fd = openat(mediaFD, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return try Self.unavailable(errno) }
        defer { close(fd) }
        var opened = stat()
        guard fstat(fd, &opened) == 0 else { throw CocoaError(.fileReadUnknown) }
        let stamp = Self.stamp(opened)
        guard opened.st_nlink == 1, opened.st_mode & S_IFMT == S_IFREG, opened.st_uid == geteuid(),
              stamp.identity == Self.stamp(info).identity, stamp.size == image.byteCount,
              verified == nil || verified?.identity == stamp.identity else { return nil }
        guard image.byteCount > 0, image.byteCount <= ScreenshotImportLimits.bytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        if stamp != verified {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            guard let data = try handle.read(upToCount: Int(image.byteCount)), data.count == image.byteCount else {
                throw CocoaError(.fileReadUnknown)
            }
            guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == image.sha256.lowercased()
            else { return nil }
        }
        // The importer creates the private staging inode before recording
        // importedAt, then promotes it. A later birth is evidence of a new
        // copy even if its bytes match. Neither capture date nor ctime is
        // used as its import date (chmod legitimately changes ctime).
        let birth = TimeInterval(stamp.identity.birthSeconds) + Double(stamp.identity.birthNanoseconds) / 1e9
        if birth > image.importedAt.timeIntervalSince1970 + 0.001 { return nil }
        // Check the actual URL after descriptor reads, including any parent
        // directory substitution, immediately before returning for the move.
        let url = media.appendingPathComponent(name)
        guard lstat(url.path, &info) == 0 else { return try Self.unavailable(errno) }
        guard info.st_nlink == 1, Self.stamp(info).identity == stamp.identity, info.st_size == stamp.size else { return nil }
        guard Self.stamp(info) == stamp else { throw CocoaError(.fileReadUnknown) }
        return stamp
    }

    /// No suspension between the final identity check and the system Trash
    /// call. A disappearing/replaced leaf after retirement is also index-only.
    @discardableResult
    func trashOriginal(_ image: ImportedAsset, root: URL, matching verified: TrayFileFingerprint? = nil,
                       using move: @Sendable (URL) throws -> Void) throws -> Bool {
        guard let stamp = try deletionIdentity(image, root: root, matching: verified) else { return false }
        let url = root.appendingPathComponent("media", isDirectory: true).appendingPathComponent(image.fileName)
        do { try move(url) }
        catch {
            if try deletionIdentity(image, root: root, matching: stamp) == nil { return false }
            throw error
        }
        previews.removeAllObjects()
        return true
    }
}

extension ScreenshotArchiveMedia {
    /// A capture delivery authorizes at most this one temporary inode. This
    /// snapshot is made in the callback, before scheduling the import task.
    struct PrivateCapture: Sendable, Equatable {
        let root: URL
        let name: String
        let parent: TrayFileFingerprint.Identity
        let file: TrayFileFingerprint

        static func directory(_ root: URL) -> Int32? {
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            let path = root.appendingPathComponent("captures", isDirectory: true)
            guard ScreenshotArchiveMedia.hasNoRedirect(root), ScreenshotArchiveMedia.hasNoRedirect(path) else { return nil }
            let base = open(root.path, flags)
            guard base >= 0 else { return nil }
            defer { close(base) }
            let fd = openat(base, "captures", flags)
            guard fd >= 0 else { return nil }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid() else { close(fd); return nil }
            return fd
        }

        init?(_ url: URL, root: URL) {
            let name = url.lastPathComponent
            let stem = name.dropFirst(name.hasPrefix(".") ? 1 : 0).dropLast(4)
            guard url.isFileURL, name.hasSuffix(".png"), stem.count == 36, UUID(uuidString: String(stem)) != nil,
                  url.deletingLastPathComponent().standardizedFileURL.path ==
                    root.appendingPathComponent("captures", isDirectory: true).standardizedFileURL.path,
                  let directory = Self.directory(root) else { return nil }
            defer { close(directory) }
            var folder = stat(), leaf = stat()
            guard fstat(directory, &folder) == 0,
                  fstatat(directory, name, &leaf, AT_SYMLINK_NOFOLLOW) == 0,
                  leaf.st_mode & S_IFMT == S_IFREG, leaf.st_uid == geteuid(), leaf.st_nlink == 1,
                  leaf.st_size > 0, leaf.st_size <= ScreenshotImportLimits.bytes else { return nil }
            self.root = root
            self.name = name
            parent = ScreenshotArchiveMedia.stamp(folder).identity
            file = ScreenshotArchiveMedia.stamp(leaf)
        }

        /// The pinned Riftlet importer records volume UUID, inode and birth
        /// time. An identical PNG with a different identity is never ours.
        func belongs(to image: ImportedAsset, descriptor: Int32) -> Bool {
            var attributes = attrlist()
            attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            attributes.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_UUID)
            var volume: (UInt32, uuid_t) = (0, (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
            let size = MemoryLayout.size(ofValue: volume)
            guard fgetattrlist(descriptor, &attributes, &volume, size, 0) == 0, volume.0 == size else { return false }
            let id = file.identity
            let prefix = "volume:" + UUID(uuid: volume.1).uuidString.lowercased()
            return image.sourceKey == "\(prefix):\(id.inode):\(id.birthSeconds):\(id.birthNanoseconds)"
        }
    }

    /// Old builds retained capture inputs. Look for the exact source only
    /// when its corresponding library item is explicitly being removed.
    func retireLegacyCapture(_ image: ImportedAsset, root: URL, verified: TrayFileFingerprint) throws {
        guard image.origin == .applicationScreenshot, image.sourceKey.hasPrefix("volume:"),
              let folder = PrivateCapture.directory(root) else { return }
        defer { close(folder) }
        let directory = root.appendingPathComponent("captures", isDirectory: true)
        let parts = image.sourceKey.split(separator: ":")
        guard parts.count == 5, let inode = UInt64(parts[2]) else { return }
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) where name.hasSuffix(".png") {
            var entry = stat()
            guard fstatat(folder, name, &entry, AT_SYMLINK_NOFOLLOW) == 0, entry.st_ino == inode,
                  let delivered = PrivateCapture(directory.appendingPathComponent(name), root: root),
                  delivered.file.identity == Self.stamp(entry).identity else { continue }
            let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
            defer { close(fd) }
            guard delivered.belongs(to: image, descriptor: fd) else { continue }
            // Even an in-place edit of a historical source belongs to its
            // current owner. Do not rename it, or block retiring the media.
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            guard try Self.verify(image, handle: handle)?.stamp == delivered.file else { return }
            guard retireCapture(delivered, image: image, verified: verified) else { throw CocoaError(.fileWriteUnknown) }
            return
        }
    }

    /// A successful database insert alone is insufficient. Confirm the durable
    /// media copy, and isolate the exact input with an exclusive rename before
    /// unlinking. On any discrepancy restore the name without replacing a new file.
    func retireCapture(_ delivery: PrivateCapture, image: ImportedAsset,
                       verified: TrayFileFingerprint? = nil) -> Bool {
        let root = delivery.root, name = delivery.name
        guard image.origin == .applicationScreenshot, image.byteCount == delivery.file.size,
              let media = try? deletionIdentity(image, root: root, matching: verified),
              media.identity != delivery.file.identity, let directory = PrivateCapture.directory(root) else { return false }
        defer { close(directory) }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var parent = stat(), entry = stat()
        guard fstat(directory, &parent) == 0, Self.stamp(parent).identity == delivery.parent,
              fstat(fd, &entry) == 0, Self.stamp(entry) == delivery.file, entry.st_nlink == 1,
              delivery.belongs(to: image, descriptor: fd),
              fstatat(directory, name, &entry, AT_SYMLINK_NOFOLLOW) == 0, Self.stamp(entry) == delivery.file
        else { return false }
        let isolated = "." + UUID().uuidString.lowercased() + ".png"
        guard renameatx_np(directory, name, directory, isolated, UInt32(RENAME_EXCL)) == 0 else { return false }
        var removed = false
        defer {
            if !removed { _ = renameatx_np(directory, isolated, directory, name, UInt32(RENAME_EXCL)) }
        }
        let held = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let current = try? Self.verify(image, handle: held)?.stamp, current.identity == delivery.file.identity,
              current.modifiedSeconds == delivery.file.modifiedSeconds,
              current.modifiedNanoseconds == delivery.file.modifiedNanoseconds,
              DragOriginal(root: root, image: image, verified: media).isCurrent,
              fstatat(directory, isolated, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              entry.st_nlink == 1, Self.stamp(entry) == current, unlinkat(directory, isolated, 0) == 0 else { return false }
        removed = true
        _ = fsync(directory)
        return true
    }
}

struct ScreenshotArchiveBatch {
    let entries: [ScreenshotArchiveEntry]
    let hasOlder: Bool
    let throughSequence: Int64
    let hasNewCaptures: Bool

    init(_ page: LibraryHistoryPage, policy: ReceiptPolicy, mode: StoreMode) {
        entries = page.records.map { ScreenshotArchiveEntry($0, policy: policy, mode: mode) }
        hasOlder = page.hasNext
        throughSequence = page.throughSequence
        hasNewCaptures = page.hasNewCaptures
    }
}

struct ScreenshotArchiveDay: Identifiable {
    let date: Date
    let entries: [ScreenshotArchiveEntry]
    var id: Date { date }
    func title(now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "今天" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "昨天" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
    static func sections(_ entries: [ScreenshotArchiveEntry], calendar: Calendar = .current) -> [Self] {
        Dictionary(grouping: entries, by: { calendar.startOfDay(for: $0.date) })
            .map { Self(date: $0.key, entries: $0.value) }.sorted { $0.date > $1.date }
    }
}
