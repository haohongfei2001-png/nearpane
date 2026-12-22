import AppKit
import Combine
import SwiftUI

private typealias HistoryState<Value> = SwiftUI.State<Value>

/// A reload may change the requested revision before its inventory is ready.
struct RetainedFileHistoryRead: Sendable {
    struct Search: Hashable, Sendable {
        let revision: UInt64
        let query: String
    }
    let revision: UInt64
    let inventory: TrayFileInventory

    func search(_ query: String) -> Search { .init(revision: revision, query: query) }

    func snapshot(matching query: String, index: FileArchiveIndex) async throws -> FileArchiveSnapshot {
        try await index.snapshot(files: inventory.files, revision: revision, query: query)
    }
}

/// Reads only committed saved copies. It never mounts the active board's import,
/// rename, delete, attach or download-collection controls.
@MainActor public struct RetainedFileHistory: View {
    private let module: FileTrayModule
    @HistoryState private var read: RetainedFileHistoryRead?
    @HistoryState private var index = FileArchiveIndex()
    @HistoryState private var results: FileArchiveSnapshot?
    @HistoryState private var query = ""
    @HistoryState private var preview: SavedTrayFile?
    @HistoryState private var failed = false
    @HistoryState private var readRevision: UInt64 = 0
    @HistoryState private var resultRequest: RetainedFileHistoryRead.Search?

    public init(module: FileTrayModule) { self.module = module }

    public var body: some View {
        VStack(spacing: 10) {
            if let preview {
                HStack {
                    Button("返回") { self.preview = nil }
                    Text(preview.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                }
                ReadOnlyPreview(file: preview, root: module.savedFilesDirectory).id(preview.url)
            } else if let read, read.revision == readRevision {
                let inventory = read.inventory
                let request = read.search(query)
                TextField("搜索文件", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("history-search-files")
                if inventory.incomplete {
                    HStack {
                        Text("部分文件暂时无法读取。").font(.caption).foregroundStyle(.secondary)
                        Button("重新读取") { readRevision &+= 1 }
                    }
                }
                VStack {
                    if let results, resultRequest == request {
                        if results.files.isEmpty {
                            ContentUnavailableView(inventory.incomplete ? "暂时无法显示全部文件" :
                                                   (query.isEmpty ? "还没有文件" : "没有匹配的文件"),
                                                   systemImage: "doc")
                        } else {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 4) {
                                    ForEach(results.files) { file in
                                        row(file, hint: results.originHints[file.id])
                                    }
                                }
                            }
                            .scrollIndicators(.never)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task(id: request) {
                    guard let snapshot = try? await read.snapshot(matching: request.query, index: index),
                          !Task.isCancelled, request.revision == readRevision, request.query == query else { return }
                    results = snapshot
                    resultRequest = request
                }
            } else if failed {
                ContentUnavailableView("暂时无法读取文件", systemImage: "doc.questionmark")
                Button("重新读取") { readRevision &+= 1 }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: readRevision) { [revision = readRevision] in
            guard !Task.isCancelled, revision == readRevision else { return }
            failed = false
            read = nil
            results = nil
            resultRequest = nil
            do {
                let snapshot = try await module.retainedInventory()
                guard !Task.isCancelled, revision == readRevision else { return }
                read = .init(revision: revision, inventory: snapshot)
            } catch {
                if !Task.isCancelled, revision == readRevision { failed = true }
            }
        }
    }

    private struct ReadOnlyPreview: View {
        @StateObject private var session: FileQuickLookSession

        init(file: SavedTrayFile, root: URL) {
            _session = StateObject(wrappedValue: FileQuickLookSession(file: file, root: root))
        }

        var body: some View {
            ZStack {
                if let url = session.previewURL {
                    FileQuickLookPreview(url: url, title: url.lastPathComponent,
                                         revision: session.revision, session: session)
                } else {
                    ContentUnavailableView("无法预览保存副本", systemImage: "doc.questionmark")
                }
            }
            .onAppear { session.start() }
            .onDisappear { session.stop() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                session.refresh()
            }
        }
    }

    private func row(_ file: SavedTrayFile, hint: String?) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                SavedFileIcon(url: file.url, size: 26)
                VStack(alignment: .leading) {
                    Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    if let hint { Text(hint).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Text(file.savedAt, format: .dateTime.year().month().day().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
            .draggable(ArchiveFileExport(file: file, root: module.savedFilesDirectory))
            .accessibilityIdentifier("history-file-" + file.id.uuidString)
            Button { preview = file } label: {
                Image(systemName: "eye").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("快速查看").accessibilityLabel("快速查看" + file.url.lastPathComponent
                + (hint.map { "，" + file.accessibleOrigin($0) } ?? ""))
            .accessibilityIdentifier("history-preview-" + file.id.uuidString)
        }
    }
}
