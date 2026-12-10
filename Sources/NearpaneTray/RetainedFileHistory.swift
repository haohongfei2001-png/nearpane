import AppKit
import Combine
import SwiftUI

private typealias HistoryState<Value> = SwiftUI.State<Value>

/// Reads only committed saved copies. It never mounts the active board's import,
/// rename, delete, attach or download-collection controls.
@MainActor public struct RetainedFileHistory: View {
    private let module: FileTrayModule
    @HistoryState private var inventory: TrayFileInventory?
    @HistoryState private var index = FileArchiveIndex()
    @HistoryState private var results: FileArchiveSnapshot?
    @HistoryState private var query = ""
    @HistoryState private var preview: SavedTrayFile?
    @HistoryState private var failed = false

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
            } else if let inventory {
                TextField("搜索文件", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("history-search-files")
                if inventory.incomplete {
                    Text("部分文件暂时无法读取。").font(.caption).foregroundStyle(.secondary)
                }
                VStack {
                    if let results {
                        if results.files.isEmpty {
                            ContentUnavailableView(query.isEmpty ? "还没有文件" : "没有匹配的文件",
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
                .task(id: query) {
                    guard let snapshot = try? await index.snapshot(files: inventory.files, revision: 0, query: query),
                          !Task.isCancelled else { return }
                    results = snapshot
                }
            } else if failed {
                ContentUnavailableView("暂时无法读取文件", systemImage: "doc.questionmark")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            do { inventory = try await module.retainedInventory() }
            catch { failed = true }
        }
    }

    private struct ReadOnlyPreview: View {
        @StateObject private var session: FileQuickLookSession

        init(file: SavedTrayFile, root: URL) {
            _session = StateObject(wrappedValue: FileQuickLookSession(file: file, root: root))
        }

        var body: some View {
            Group {
                if let url = session.previewURL {
                    FileQuickLookPreview(url: url, title: url.lastPathComponent,
                                         revision: session.revision, fingerprint: session.fingerprint)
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
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                    .resizable().frame(width: 26, height: 26)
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
            .help("快速查看").accessibilityLabel("快速查看" + file.url.lastPathComponent)
            .accessibilityIdentifier("history-preview-" + file.id.uuidString)
        }
    }
}
