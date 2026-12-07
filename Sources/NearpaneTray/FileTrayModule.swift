import AppKit
import NearpaneCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

private typealias FileBoardState<Value> = State<Value>

/// Independent product lifecycle over the existing saved file directory.
/// Starting this board never starts screenshot capture or browser observation.
@MainActor @Observable
public final class FileTrayModule: HostModule {
    @ObservationIgnored private let store: any TrayFileStorage
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var pending: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var readRevision: UInt64 = 0
    private(set) var files: [SavedTrayFile] = []
    private(set) var archivedFiles: [SavedTrayFile] = []
    /// Successful user imports, independent of passive archive reads. A view
    /// can observe this revision without treating startup history as an arrival.
    public private(set) var importedFilesRevision: UInt64 = 0
    public private(set) var lastImportedFileIDs: [UUID] = []
    public private(set) var active = false
    private(set) var imports = 0
    private(set) var importIssue: String?
    private(set) var readIssue: String?
    var issue: String? { importIssue ?? readIssue }
    public private(set) var preferencesIssue: String?
    public private(set) var fileDisplaySeconds: TimeInterval?
    public let savedFilesDirectory: URL
    var visibleFiles: [SavedTrayFile] { Array(files.prefix(4)) }
    public var visibleIDs: [UUID] { files.map(\.id) }
    public var rowCount: Int { visibleFiles.isEmpty ? 0 : (visibleFiles.count > 2 ? 2 : 1) }
    public var feedbackHeight: Double { 0 }
    public var isBusy: Bool { imports > 0 }

    public convenience init(existingRoot: URL) { self.init(store: TrayFileStore(root: existingRoot)) }
    init(store: any TrayFileStorage) {
        self.store = store
        savedFilesDirectory = store.root
        fileDisplaySeconds = nil
        let preferencesRoot = store.root.deletingLastPathComponent()
        // A new file board has no automatic expiry. Explicit settings from the
        // former combined tray retain their original duration, including nil.
        if FileManager.default.fileExists(atPath: preferencesRoot.appendingPathComponent(TrayDisplayPreferences.filename).path) {
            do { fileDisplaySeconds = try TrayDisplayPreferences.load(in: preferencesRoot).fileSeconds }
            catch { preferencesIssue = "文件显示时间暂时无法读取，原设置已保留。" }
        }
    }
    public func start() throws {
        guard !active else { return }
        active = true
        publishVisibleFiles()
        Task { await refresh() }
    }
    public func stop() { active = false; generation &+= 1; expiry?.cancel(); expiry = nil; files = [] }
    public func suspend() { stop() }
    public func resume() throws { try start() }
    public func perform(_ action: ModuleAction) throws {}
    public func snapshot() throws -> ModuleProjection { .init(message: "File board") }
    public func finishStopping() async {
        if imports > 0 { await withCheckedContinuation { pending.append($0) } }
    }
    public func setFileDisplaySeconds(_ seconds: TimeInterval?) {
        do {
            let parent = savedFilesDirectory.deletingLastPathComponent()
            var preferences = try TrayDisplayPreferences.load(in: parent)
            preferences.fileSeconds = seconds
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try preferences.save(in: parent)
            fileDisplaySeconds = seconds
            preferencesIssue = nil
            if active { Task { await refresh() } }
        } catch { preferencesIssue = "文件显示时间未能保存，原设置已保留。" }
    }
    func refresh() async {
        let token = generation
        readRevision &+= 1
        let request = readRevision
        do {
            let inventory = try await store.inventory(now: .now)
            guard request == readRevision else { return }
            archivedFiles = inventory.files
            if generation == token {
                readIssue = inventory.incomplete ? "部分文件暂时无法读取，已保留保存的文件。" : nil
            }
            guard active, generation == token else { return }
            publishVisibleFiles()
        } catch {
            if request == readRevision, generation == token { readIssue = "暂时无法读取文件，已保留保存的文件。" }
        }
    }
    private func publishVisibleFiles() {
        let now = Date()
        files = archivedFiles.filter { file in
            fileDisplaySeconds.map { file.savedAt.addingTimeInterval($0) > now } ?? true
        }
        expiry?.cancel()
        if let duration = fileDisplaySeconds, let oldest = files.last {
            let seconds = max(0.02, oldest.savedAt.addingTimeInterval(duration).timeIntervalSince(now))
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                guard let self, active else { return }
                // Expiry changes presentation only. The saved file inventory is
                // already current; do not rescan it every minute while idle.
                publishVisibleFiles()
            }
        }
    }
    func importFiles(_ urls: [URL]) async {
        guard active else { return }
        importIssue = nil
        imports += 1
        defer { finishImport() }
        await save(urls, acceptedGeneration: generation)
    }
    @discardableResult public func importDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        guard active else { return false }
        let providers = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !providers.isEmpty else { return false }
        importIssue = nil
        imports += 1
        let token = generation
        Task {
            defer { finishImport() }
            var urls: [URL] = []
            for provider in providers {
                let url: URL? = await withCheckedContinuation { continuation in
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                        continuation.resume(returning: data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
                    }
                }
                if let url, url.isFileURL { urls.append(url) }
                else if generation == token { importIssue = "未能读取拖入的文件，请重新拖入。" }
            }
            await save(urls, acceptedGeneration: token)
        }
        return true
    }
    private func save(_ urls: [URL], acceptedGeneration: UInt64) async {
        var saved: [SavedTrayFile] = []
        for url in urls {
            do { saved.append(try await store.save(url)) }
            catch {
                if generation == acceptedGeneration { importIssue = "部分文件未能保存，请检查文件或重新拖入。" }
            }
        }
        if !saved.isEmpty {
            // The saved records are already authoritative. Publish them before
            // the archive scan and prevent an older in-flight read from removing
            // a completed import. A stopped batch still owns its durable files.
            readRevision &+= 1
            let importedIDs = Set(saved.map(\.id))
            archivedFiles.removeAll { importedIDs.contains($0.id) }
            archivedFiles.append(contentsOf: saved)
            archivedFiles.sort { $0.savedAt > $1.savedAt }
            if active {
                publishVisibleFiles()
                if generation == acceptedGeneration {
                    lastImportedFileIDs = saved.map(\.id)
                    importedFilesRevision &+= 1
                }
            }
        }
        await refresh()
    }
    private func finishImport() {
        imports -= 1
        if imports == 0 { let waiters = pending; pending = []; waiters.forEach { $0.resume() } }
    }
}

public struct FileTraySurface: View {
    let module: FileTrayModule
    let settings: DisplaySettings
    @FileBoardState private var targeted = false
    public init(_ module: FileTrayModule, settings: DisplaySettings = .init()) {
        self.module = module; self.settings = settings
    }
    public var body: some View {
        GeometryReader { geometry in
            let padding = settings.points(.trayPadding, in: geometry.size.width)
            let gap = settings.points(.columnGap, in: geometry.size.width)
            ScrollView(.vertical) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: gap), GridItem(.flexible())], spacing: 6) {
                    ForEach(module.visibleFiles) { file in
                        VStack(spacing: 3) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                                .resizable().scaledToFit().frame(width: 28, height: 28)
                            Text(file.url.lastPathComponent).font(.caption2).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity).frame(height: 63)
                        .contentShape(Rectangle())
                        .onDrag { NSItemProvider(object: file.url as NSURL) }
                        .help(file.url.lastPathComponent)
                        .accessibilityIdentifier("file-board-item-" + file.id.uuidString)
                    }
                }.padding(padding)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.4), lineWidth: 1.5)
                        .padding(1).allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $targeted) { module.importDroppedFiles($0) }
            .help(module.issue ?? "")
            .accessibilityElement(children: .contain).accessibilityLabel("文件板，可拖入文件")
            .accessibilityIdentifier("file-board-content")
        }
    }
}

/// A lightweight main-window search draft, independent of file-board activity.
@MainActor @Observable public final class FileArchiveNavigationState {
    public var query = ""
    public init() {}
}

public struct FileArchiveView: View {
    let module: FileTrayModule
    private let navigation: FileArchiveNavigationState?
    @FileBoardState private var localNavigation = FileArchiveNavigationState()
    public init(module: FileTrayModule, navigation: FileArchiveNavigationState? = nil) {
        self.module = module
        self.navigation = navigation
    }
    public var body: some View {
        @Bindable var state = navigation ?? localNavigation
        VStack(alignment: .leading, spacing: 12) {
            TextField("搜索文件", text: $state.query).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("file-archive-search")
            List(module.archivedFiles.filter { state.query.isEmpty || $0.url.lastPathComponent.localizedCaseInsensitiveContains(state.query) }) { file in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                        .resizable().scaledToFit().frame(width: 24, height: 24)
                    Text(file.url.lastPathComponent).lineLimit(1)
                    Spacer()
                    Button("在 Finder 中显示保存副本") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                        .accessibilityIdentifier("file-archive-reveal-" + file.id.uuidString)
                }
                .onDrag { NSItemProvider(object: file.url as NSURL) }
            }
            if let issue = module.issue { Text(issue).font(.caption).foregroundStyle(.secondary) }
        }.padding().task { await module.refresh() }
    }
}
