import AppKit
import Combine
import Darwin
import PDFKit
import QuickLookUI
import SwiftUI

private typealias QuickLookState<Value> = State<Value>

/// A content sheet over the archive. It owns no archive navigation or selection
/// state and previews only the record's saved copy, never its import source.
@MainActor
struct FileQuickLookSheet: View {
    let savedFilesDirectory: URL
    let results: [SavedTrayFile]
    @QuickLookState private var focusedID: UUID

    init(file: SavedTrayFile, savedFilesDirectory: URL, results: [SavedTrayFile]? = nil) {
        self.savedFilesDirectory = savedFilesDirectory
        self.results = results ?? [file]
        _focusedID = QuickLookState(initialValue: file.id)
    }

    var body: some View {
        // Keep the preview cursor separate from the archive selection. Resolve
        // against the live result so a renamed file never exports its old path.
        if let index = results.firstIndex(where: { $0.id == focusedID }) {
            let file = results[index]
            FilePreviewPage(file: file, root: savedFilesDirectory,
                            position: index, count: results.count) { delta in
                let next = index + delta
                if results.indices.contains(next) { focusedID = results[next].id }
            }
            .id(file.url)
        } else {
            MissingPreview()
        }
    }

    private struct MissingPreview: View {
        @Environment(\.dismiss) private var dismiss
        var body: some View {
            ContentUnavailableView {
                Label("这份文件已不在当前结果中", systemImage: "doc.questionmark")
            } actions: {
                Button("返回文件仓库") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .frame(width: 640, height: 480)
        }
    }
}

/// Each page owns its saved-copy observation. Changing focus closes the old Quick
/// Look renderer before later file events can update the new page.
@MainActor
private struct FilePreviewPage: View {
    let file: SavedTrayFile
    let root: URL
    let position: Int
    let count: Int
    let move: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: FileQuickLookSession
    @QuickLookState private var openFailed = false

    init(file: SavedTrayFile, root: URL, position: Int, count: Int, move: @escaping (Int) -> Void) {
        self.file = file
        self.root = root
        self.position = position
        self.count = count
        self.move = move
        _session = StateObject(wrappedValue: FileQuickLookSession(file: file, root: root))
    }

    private func navigationButton(previous: Bool) -> some View {
        let title = previous ? "上一个文件" : "下一个文件"
        return Button { move(previous ? -1 : 1) } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title).accessibilityLabel(title)
        .accessibilityIdentifier(previous ? "file-quick-look-previous" : "file-quick-look-next")
        .keyboardShortcut(previous ? .leftArrow : .rightArrow, modifiers: [])
        .disabled(previous ? position == 0 : position + 1 == count)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(file.url.lastPathComponent)
                    .font(.headline).lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("file-quick-look-name")
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 24, height: 24)
                        .contentShape(.interaction, Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                .help("关闭快速查看").accessibilityLabel("关闭快速查看")
                .accessibilityIdentifier("file-quick-look-close")
            }
            .padding(16)
            Divider()
            Group {
                if let url = session.previewURL {
                    FileQuickLookPreview(url: url, title: file.url.lastPathComponent,
                                         revision: session.revision, session: session)
                        .accessibilityIdentifier("file-quick-look-content")
                } else {
                    ContentUnavailableView("无法预览保存副本", systemImage: "doc.questionmark",
                        description: Text("此副本已移走或无法读取。"))
                        .accessibilityIdentifier("file-quick-look-unavailable")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 8) {
                if count > 1 {
                    navigationButton(previous: true)
                    Text("\(position + 1) / \(count)").monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityIdentifier("file-quick-look-position")
                    navigationButton(previous: false)
                }
                Spacer()
                if session.previewURL != nil {
                    Label("拖出此文件", systemImage: "doc")
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                        .draggable(ArchiveFileExport(file: file, root: root))
                        .accessibilityIdentifier("file-quick-look-drag-" + file.id.uuidString)
                }
                Button("打开保存副本") {
                    // Recheck the owned copy at this separate, explicit action.
                    guard let url = session.currentURL() else { return }
                    openFailed = !NSWorkspace.shared.open(url)
                }
                .disabled(session.previewURL == nil)
                .accessibilityIdentifier("file-quick-look-open")
            }
            .padding(12)
        }
        .frame(width: 640, height: 480)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("file-quick-look")
        .onAppear { session.start() }
        .onDisappear { session.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            session.refresh()
        }
        .alert("无法打开保存副本", isPresented: $openFailed) {
            Button("好", role: .cancel) { }
        } message: {
            Text("可以继续快速查看，或关闭后重新选择文件。")
        }
    }
}

/// Observe only the saved file and its managed location while previewing.
/// A descriptor for a removed file cannot report its subsequent restoration.
private final class FileQuickLookWatch: @unchecked Sendable {
    private let source: DispatchSourceFileSystemObject

    init(url: URL, directory: Bool = false, changed: @escaping @Sendable () -> Void) throws {
        let fd = Darwin.open(url.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else {
            Darwin.close(fd)
            throw CocoaError(.fileReadNoSuchFile)
        }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename, .delete, .revoke],
            queue: DispatchQueue(label: "com.holdsnow.nearpane.file-preview", qos: .utility))
        source.setEventHandler(handler: changed)
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
    }

    func cancel() { source.cancel() }
    deinit { source.cancel() }
}

@MainActor
final class FileQuickLookSession: ObservableObject {
    @Published private(set) var previewURL: URL?
    @Published private(set) var revision: UInt64 = 0
    private(set) var fingerprint: TrayFileFingerprint?
    private let file: SavedTrayFile
    private let root: URL
    private var watch: FileQuickLookWatch?
    private var directoryWatch: FileQuickLookWatch?
    private var active = false
    private var generation: UInt64 = 0

    init(file: SavedTrayFile, root: URL) {
        self.file = file
        self.root = root
        fingerprint = try? Self.inspect(file, root: root)
        previewURL = fingerprint == nil ? nil : file.url
    }

    func start() {
        guard !active else { return }
        active = true
        refresh()
    }

    func refresh() {
        guard active else { return }
        let current = try? Self.inspect(file, root: root)
        // A foreground notification and an explicit Open both recheck the
        // saved copy. Neither is an instruction to restart an unchanged
        // renderer (or discard its scroll position and text selection).
        if watch != nil, directoryWatch != nil, current != nil, current == fingerprint { return }
        generation &+= 1
        let generation = generation
        watch?.cancel()
        watch = nil
        directoryWatch?.cancel()
        directoryWatch = nil
        let changed: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self, self.active, self.generation == generation else { return }
                self.refresh()
            }
        }
        // Never observe a caller-supplied parent. The store names one
        // directory per UUID and the base itself may not be a link.
        var info = stat()
        if root.isFileURL, lstat(root.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR {
            let directory = root.appendingPathComponent(file.id.uuidString, isDirectory: true)
            directoryWatch = (try? FileQuickLookWatch(url: directory, directory: true, changed: changed))
                ?? (try? FileQuickLookWatch(url: root, directory: true, changed: changed))
        }
        if current != nil {
            watch = try? FileQuickLookWatch(url: file.url, changed: changed)
        }
        // A removal between admission and installing the watch must not leave
        // a stale preview until the app next becomes active.
        let observed = try? Self.inspect(file, root: root)
        if observed == nil || observed?.identity != current?.identity {
            watch?.cancel()
            watch = nil
        }
        if fingerprint != observed {
            fingerprint = observed
            previewURL = observed == nil ? nil : file.url
            revision &+= 1
        }
        // An atomic save can replace the inode while the watch is being
        // installed. Arm the replacement, never the detached descriptor.
        if observed != nil, observed?.identity != current?.identity {
            Task { @MainActor [weak self] in
                guard let self, self.generation == generation else { return }
                self.refresh()
            }
        }
    }

    func currentURL() -> URL? {
        refresh()
        return previewURL
    }

    func stillOwns(_ snapshot: TrayFileFingerprint) -> Bool {
        guard active else { return false }
        refresh()
        return fingerprint == snapshot
    }

    func stop() {
        active = false
        generation &+= 1
        watch?.cancel()
        watch = nil
        directoryWatch?.cancel()
        directoryWatch = nil
        fingerprint = nil
        previewURL = nil
    }

    deinit { watch?.cancel(); directoryWatch?.cancel() }

    nonisolated static func ownedURL(_ file: SavedTrayFile, root: URL) throws -> URL {
        _ = try inspect(file, root: root)
        return file.url
    }

    private nonisolated static func inspect(_ file: SavedTrayFile, root: URL) throws -> TrayFileFingerprint {
        let directory = root.appendingPathComponent(file.id.uuidString, isDirectory: true)
        guard root.isFileURL, file.url.isFileURL,
              file.url.deletingLastPathComponent().resolvingSymlinksInPath() == directory.resolvingSymlinksInPath(),
              !file.url.lastPathComponent.isEmpty else { throw CocoaError(.fileReadNoPermission) }
        // Match the store's admission for a saved copy. Fresh lstat calls reject
        // a replaced directory or payload link; cached URL metadata is not used.
        for location in [root, directory] {
            var info = stat()
            guard lstat(location.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
                throw CocoaError(.fileReadNoSuchFile)
            }
        }
        let snapshot = try TrayFileFingerprint.read(file.url)
        guard FileManager.default.isReadableFile(atPath: file.url.path) else {
            throw CocoaError(.fileReadNoPermission)
        }
        return snapshot
    }
}

private final class FileQuickLookItem: NSObject, QLPreviewItem {
    let previewItemURL: URL?
    let previewItemTitle: String?

    init(url: URL, title: String) {
        previewItemURL = url
        previewItemTitle = title
    }
}

@MainActor
struct FileQuickLookPreview: NSViewRepresentable {
    let url: URL
    let title: String
    let revision: UInt64
    let session: FileQuickLookSession

    func makeNSView(context: Context) -> FileQuickLookHostView {
        let view = FileQuickLookHostView(frame: .zero)
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: FileQuickLookHostView, context: Context) {
        view.present(url: url, title: title, revision: revision, fingerprint: session.fingerprint) {
            [weak session] snapshot in session?.stillOwns(snapshot) == true
        }
    }

    static func dismantleNSView(_ view: FileQuickLookHostView, coordinator: ()) {
        view.closePreview()
    }
}

@MainActor
final class FileQuickLookHostView: NSView {
    private(set) var preview: QLPreviewView?
    private(set) var pdf: PDFView?
    private var loading: Task<Void, Never>?
    private var item: FileQuickLookItem?
    private var revision: UInt64?
    private var target: URL?

    func present(url: URL, title: String, revision: UInt64, fingerprint: TrayFileFingerprint? = nil,
                 validate: (@MainActor (TrayFileFingerprint) -> Bool)? = nil) {
        if target == url, self.revision == revision,
           pdf != nil || loading != nil || (preview != nil && item?.previewItemTitle == title) { return }
        if pdf != nil || loading != nil { closePreview() }
        target = url
        // Rapid navigation otherwise starts and tears down a new remote PDF
        // generator for every page. Open ordinary PDFs off the UI thread and
        // give the visible page sole ownership of its read-only snapshot.
        if url.pathExtension.lowercased() == "pdf", let fingerprint,
           fingerprint.size > 0, fingerprint.size <= 32 * 1024 * 1024 {
            closeQuickLook()
            self.revision = revision
            loading = Task { [weak self] in
                let document = await Self.loadPDF(url, matching: fingerprint)
                guard !Task.isCancelled, let self else { return }
                self.loading = nil
                // Recheck the managed path as well as the bytes. A replacement
                // must trigger a new revision even if the file watch missed it.
                guard validate?(fingerprint) ?? ((try? TrayFileFingerprint.read(url)) == fingerprint) else { return }
                guard let document else {
                    self.presentQuickLook(url: url, title: title, revision: revision)
                    return
                }
                let reader = PDFView(frame: self.bounds)
                reader.autoresizingMask = [.width, .height]
                reader.displayMode = .singlePageContinuous
                reader.autoScales = true
                self.addSubview(reader)
                reader.document = document
                self.pdf = reader
            }
            return
        }
        presentQuickLook(url: url, title: title, revision: revision)
    }

    // Keep large, password-protected and unsupported files on system Quick
    // Look. A closed or superseded page never installs its late completion.
    private nonisolated static func loadPDF(_ url: URL, matching snapshot: TrayFileFingerprint) async -> sending PDFDocument? {
        guard !Task.isCancelled else { return nil }
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_dev == snapshot.identity.device, info.st_ino == snapshot.identity.inode,
              info.st_size == snapshot.size,
              let data = try? handle.read(upToCount: Int(snapshot.size)), data.count == snapshot.size,
              !Task.isCancelled, (try? TrayFileFingerprint.read(url)) == snapshot,
              let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0
        else { return nil }
        return document
    }

    private func presentQuickLook(url: URL, title: String, revision: UInt64) {
        if preview == nil {
            let native: QLPreviewView? = QLPreviewView(frame: bounds, style: .normal)
            guard let native else { return }
            // This controls movie playback, not asynchronous document loading.
            // developer.apple.com/documentation/quicklookui/qlpreviewview/autostarts
            native.autostarts = false
            // SwiftUI can remove this view without closing the archive window.
            // Apple requires explicit close when shouldCloseWithWindow is false:
            // developer.apple.com/documentation/quicklookui/qlpreviewview/close()
            native.shouldCloseWithWindow = false
            native.translatesAutoresizingMaskIntoConstraints = false
            addSubview(native)
            NSLayoutConstraint.activate([
                native.leadingAnchor.constraint(equalTo: leadingAnchor),
                native.trailingAnchor.constraint(equalTo: trailingAnchor),
                native.topAnchor.constraint(equalTo: topAnchor),
                native.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
            preview = native
        }
        if item?.previewItemURL != url || item?.previewItemTitle != title {
            item = FileQuickLookItem(url: url, title: title)
            preview?.previewItem = item
        } else if self.revision != revision {
            preview?.refreshPreviewItem()
        }
        self.revision = revision
    }

    func closePreview() {
        loading?.cancel()
        loading = nil
        pdf?.document = nil
        pdf?.removeFromSuperview()
        pdf = nil
        target = nil
        revision = nil
        closeQuickLook()
    }

    private func closeQuickLook() {
        guard let preview else { return }
        preview.previewItem = nil
        preview.close()
        preview.removeFromSuperview()
        self.preview = nil
        item = nil
        revision = nil
    }
}
