import AppKit
import Combine
import Darwin
import QuickLookUI
import SwiftUI

private typealias QuickLookState<Value> = State<Value>

/// A content sheet over the archive. It owns no archive navigation or selection
/// state and previews only the record's saved copy, never its import source.
@MainActor
struct FileQuickLookSheet: View {
    let file: SavedTrayFile
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: FileQuickLookSession
    @QuickLookState private var openFailed = false

    init(file: SavedTrayFile, savedFilesDirectory: URL) {
        self.file = file
        _session = StateObject(wrappedValue: FileQuickLookSession(file: file, root: savedFilesDirectory))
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
                    FileQuickLookPreview(url: url, title: file.url.lastPathComponent, revision: session.revision)
                        .accessibilityIdentifier("file-quick-look-content")
                } else {
                    ContentUnavailableView("无法预览保存副本", systemImage: "doc.questionmark",
                        description: Text("此副本已移走或无法读取。"))
                        .accessibilityIdentifier("file-quick-look-unavailable")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Spacer()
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

/// One watch, only while the sheet is visible. There is no background polling
/// or observation of the original file or the user's other folders.
private final class FileQuickLookWatch: @unchecked Sendable {
    private let source: DispatchSourceFileSystemObject

    init(url: URL, changed: @escaping @Sendable () -> Void) throws {
        let fd = Darwin.open(url.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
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
    private let file: SavedTrayFile
    private let root: URL
    private var watch: FileQuickLookWatch?
    private var active = false
    private var generation: UInt64 = 0

    init(file: SavedTrayFile, root: URL) {
        self.file = file
        self.root = root
        previewURL = try? Self.ownedURL(file, root: root)
    }

    func start() {
        guard !active else { return }
        active = true
        refresh()
    }

    func refresh() {
        guard active else { return }
        generation &+= 1
        let generation = generation
        watch?.cancel()
        watch = nil
        guard let url = try? Self.ownedURL(file, root: root) else {
            previewURL = nil
            return
        }
        watch = try? FileQuickLookWatch(url: url) { [weak self] in
            Task { @MainActor in
                guard let self, self.active, self.generation == generation else { return }
                self.refresh()
            }
        }
        // A removal between admission and installing the watch must not leave
        // a stale preview until the app next becomes active.
        previewURL = try? Self.ownedURL(file, root: root)
        if previewURL == nil { watch?.cancel(); watch = nil }
        revision &+= 1
    }

    func currentURL() -> URL? {
        refresh()
        return previewURL
    }

    func stop() {
        active = false
        generation &+= 1
        watch?.cancel()
        watch = nil
        previewURL = nil
    }

    deinit { watch?.cancel() }

    private static func ownedURL(_ file: SavedTrayFile, root: URL) throws -> URL {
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
        _ = try TrayFileFingerprint.read(file.url)
        guard FileManager.default.isReadableFile(atPath: file.url.path) else {
            throw CocoaError(.fileReadNoPermission)
        }
        return file.url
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

    func makeNSView(context: Context) -> FileQuickLookHostView {
        let view = FileQuickLookHostView(frame: .zero)
        view.present(url: url, title: title, revision: revision)
        return view
    }

    func updateNSView(_ view: FileQuickLookHostView, context: Context) {
        view.present(url: url, title: title, revision: revision)
    }

    static func dismantleNSView(_ view: FileQuickLookHostView, coordinator: ()) {
        view.closePreview()
    }
}

@MainActor
final class FileQuickLookHostView: NSView {
    private(set) var preview: QLPreviewView?
    private var item: FileQuickLookItem?
    private var revision: UInt64?

    func present(url: URL, title: String, revision: UInt64) {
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
        guard let preview else { return }
        preview.previewItem = nil
        preview.close()
        preview.removeFromSuperview()
        self.preview = nil
        item = nil
        revision = nil
    }
}
