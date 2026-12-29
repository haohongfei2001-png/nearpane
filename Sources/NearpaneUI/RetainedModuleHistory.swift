import AppKit
import NearpaneCore
import SwiftUI
import UniformTypeIdentifiers

private typealias HistoryState<Value> = SwiftUI.State<Value>
#if canImport(NearpaneTray)
import NearpaneTray
#endif

/// A disabled module has no live archive destination. Its saved material can
/// still be inspected without changing the registry or navigation bookmarks.
@MainActor struct RetainedModuleHistory: View {
    let manifest: ModuleManifest
    var embedded = false
    let modules: EmbeddedModules
    @Environment(\.dismiss) private var dismiss

    static func available(in modules: EmbeddedModules, disabled: Set<String>) async -> Set<String> {
        var available = Set<String>()
        let writing = disabled.intersection([BuiltinCatalog.memo, BuiltinCatalog.tasks])
        if !writing.isEmpty {
            do {
                let saved = try await modules.retainedNotebookContents()
                // A partial read cannot prove that an empty checkpoint has no
                // history. Keep its existing read-only warning reachable.
                if saved.partialJournalRecovery { available.formUnion(writing) }
                if disabled.contains(BuiltinCatalog.memo),
                   saved.undatedBlocks.contains(where: { !$0.isEmpty }) ||
                   saved.days.contains(where: { $0.blocks.contains(where: { !$0.isEmpty }) }) {
                    available.insert(BuiltinCatalog.memo)
                }
                if disabled.contains(BuiltinCatalog.tasks), saved.taskRecords.contains(where: { !$0.isEmpty }) {
                    available.insert(BuiltinCatalog.tasks)
                }
            } catch {
                // A failed probe cannot establish that there is no history.
                available.formUnion(writing)
            }
        }
        #if canImport(NearpaneTray)
        if disabled.contains(BuiltinCatalog.screenshots), !Task.isCancelled, await modules.tray.hasRetainedScreenshots() {
            available.insert(BuiltinCatalog.screenshots)
        }
        #endif
        #if canImport(NearpaneVoice)
        if disabled.contains(BuiltinCatalog.voice), !modules.voice.active, !Task.isCancelled {
            // Read failures must keep a recovery destination, never imply an empty library.
            if (try? await modules.retainedVoiceText(probe: true).1) != false { available.insert(BuiltinCatalog.voice) }
        }
        #endif
        return available
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(ModulePresentation.title(manifest) + "历史资料").font(.headline)
                Text("只读").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !embedded {
                    NativeActionButton(title: "完成", label: "完成", identifier: "module-history-close",
                                       cancelAction: true, windowAction: { _ in
                        dismiss()
                        return true
                    })
                    .frame(width: 56, height: 28)
                }
            }
            switch manifest.id {
            #if canImport(NearpaneTray)
            case BuiltinCatalog.screenshots:
                RetainedScreenshotHistory(module: modules.tray)
            #endif
            #if canImport(NearpaneVoice)
            case BuiltinCatalog.voice:
                RetainedVoiceHistory(modules: modules)
            #endif
            case BuiltinCatalog.memo, BuiltinCatalog.tasks:
                RetainedWritingHistory(modules: modules, tasks: manifest.id == BuiltinCatalog.tasks)
            default:
                EmptyView()
            }
        }
        .padding(20)
        .frame(width: embedded ? nil : 640, height: embedded ? nil : 460)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("retained-history-" + manifest.id)
        .nativeVerificationAccessibility()
    }
}

/// One consistent, read-only projection for a disabled writing module.
struct RetainedWritingReadback: Sendable {
    let text: String
    let warning: String?
    var incomplete: Bool { warning != nil }

    init(contents: SidebarNotebook.Contents, tasks: Bool) {
        if tasks {
            text = Self.taskText(contents.taskRecords)
        } else {
            let projection = NotebookTextProjection(contents.undatedBlocks + contents.days.flatMap(\.blocks))
            text = Self.noteText(projection.text, dayBreaks: projection.dayBreaks)
        }
        warning = contents.partialJournalRecovery ? "部分记录暂时无法读取。" : nil
    }

    init(isolated: NotebookExport.Isolated?, tasks: Bool) throws {
        guard let isolated, (tasks ? isolated.tasksVerified : isolated.notesVerified) else {
            throw NotebookStorageError.invalidContents
        }
        if tasks {
            text = Self.taskText(isolated.taskRecords)
        } else if let notes = isolated.notes {
            text = Self.noteText(notes.body, dayBreaks: notes.dateMarkers.map(\.offset))
        } else {
            text = ""
        }
        warning = "当前内容已完整核验，其他资料暂时无法读取。"
    }

    // The read-only view, its search ranges and Copy all share the displayed
    // string. Keep the editor's virtual day boundaries out of storage.
    private static func noteText(_ text: String, dayBreaks: [Int]) -> String {
        let source = text as NSString
        var result = "", start = 0
        for offset in dayBreaks where offset > start {
            guard NotebookTextProjection.needsDaySeparator(at: offset, in: source) else { continue }
            result += source.substring(with: NSRange(location: start, length: offset - start))
            result += "\n"
            start = offset
        }
        return start == 0 ? text : result + source.substring(from: start)
    }

    private static func taskText(_ records: [SidebarNotebook.Record]) -> String {
        let newest = records.reversed().filter { !$0.isEmpty }
        return (newest.filter { !$0.isCompleted } + newest.filter(\.isCompleted)).map {
            NotebookRecoveryText.taskText($0, marker: $0.isCompleted ? "✓ " : "○ ")
        }.joined(separator: "\n\n")
    }
}

private struct RetainedWritingHistory: View {
    let modules: EmbeddedModules
    let tasks: Bool
    @HistoryState private var text: String?
    @HistoryState private var warning: String?
    @HistoryState private var failed = false
    @HistoryState private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let text {
                if let warning {
                    Text(warning).font(.caption).foregroundStyle(.secondary)
                }
                RetainedTextReader(text: text, title: tasks ? "待办" : "记事本", warning: warning,
                                   pasteboard: modules.workbenchPasteboard)
            } else if failed {
                ContentUnavailableView {
                    Label("暂时无法读取资料", systemImage: "doc.questionmark")
                } description: {
                    Text("原资料已保留，请检查资料目录后再试。")
                } actions: {
                    Button("重新读取") { failed = false; attempt += 1 }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: attempt) {
            do {
                let snapshot = try await modules.retainedWritingHistory(tasks: tasks)
                guard !Task.isCancelled else { return }
                warning = snapshot.warning
                text = snapshot.text
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

/// No editor binding or persistence callbacks. Matches span the same continuous
/// UTF-16 text as the notebook, so searching across a date remains possible.
#if canImport(NearpaneVoice)
private struct RetainedVoiceHistory: View {
    let modules: EmbeddedModules
    @HistoryState private var page = 0
    @HistoryState private var loaded: (String, Bool)?
    @HistoryState private var failed = false
    @HistoryState private var retry = 0

    var body: some View {
        VStack(spacing: 8) {
            if let (text, more) = loaded {
                RetainedTextReader(text: text, title: "本页转写", warning: nil,
                                   pasteboard: modules.workbenchPasteboard).id(page)
                if page > 0 || more {
                    HStack {
                        Button("上一页") { page -= 1 }.disabled(page == 0)
                        Button("下一页") { page += 1 }.disabled(!more)
                    }
                }
            } else if failed {
                Text("暂时无法读取转写。原资料已保留。")
                Button("重新读取") { retry += 1 }
            } else {
                ProgressView()
            }
        }
        .task(id: [page, retry]) {
            loaded = nil
            failed = false
            do {
                let result = try await modules.retainedVoiceText(page: page)
                if !Task.isCancelled { loaded = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}
#endif

private struct RetainedTextReader: View {
    let text: String
    let title: String
    let warning: String?
    let pasteboard: NSPasteboard
    @HistoryState private var copied = false
    @HistoryState private var query = ""
    @HistoryState private var matches: [NSRange] = []
    @HistoryState private var current = 0

    private func select(_ step: Int) {
        guard !matches.isEmpty else { return }
        current = (current + step + matches.count) % matches.count
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                NativeSearchField(text: $query, prompt: "搜索" + title,
                                  identifier: "history-find", onSubmit: { select(1) })
                    .frame(maxWidth: 240, minHeight: 28)
                if !query.isEmpty {
                    Text(matches.isEmpty ? "无匹配" : "\(current + 1) / \(matches.count)")
                        .monospacedDigit().foregroundStyle(.secondary)
                    ForEach([-1, 1], id: \.self) { step in
                        Button { select(step) } label: {
                            Image(systemName: step < 0 ? "chevron.up" : "chevron.down")
                                .frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).disabled(matches.isEmpty)
                        .accessibilityLabel(step < 0 ? "上一项" : "下一项")
                    }
                }
                Spacer()
                NativeActionButton(title: "导出", label: "导出" + title,
                    identifier: "history-export", windowAction: { window in
                        guard !text.isEmpty, let window, window.attachedSheet == nil else { return false }
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.plainText]
                        panel.nameFieldStringValue = "Nearpane " + title + ".txt"
                        panel.message = (warning ?? "") + "仅导出当前可读文字，请选择新文件。"
                        let snapshot = NotebookExport.Snapshot(body: (warning.map { $0 + "\n\n" } ?? "") + text,
                                                               dateMarkers: [])
                        panel.beginSheetModal(for: window) { response in
                            guard response == .OK, let url = panel.url else { return }
                            NotebookExport.Writer().enqueue(snapshot, to: url, newFileOnly: true) { error in
                                NSAlert(error: error).beginSheetModal(for: window)
                            }
                        }
                        return true
                    }).frame(width: 44, height: 28).disabled(text.isEmpty)
                Button(copied ? "已复制" : "复制全文") {
                    guard !text.isEmpty else { return }
                    pasteboard.clearContents()
                    copied = pasteboard.setString(text, forType: .string)
                }
                .disabled(text.isEmpty)
                .accessibilityIdentifier("history-copy")
                .task(id: copied) {
                    guard copied else { return }
                    do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                    copied = false
                }
            }
            RetainedTextView(text: text, match: matches.indices.contains(current) ? matches[current] : nil)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .task(id: query) {
            let term = query
            let worker = Task.detached(priority: .userInitiated) { [text] in
                NotebookTextSearch.ranges(in: text, query: term, isCancelled: { Task.isCancelled })
            }
            let found = await withTaskCancellationHandler(operation: { await worker.value },
                                                          onCancel: { worker.cancel() })
            guard !Task.isCancelled, let found else { return }
            current = 0
            matches = found
        }
    }
}

struct RetainedTextView: NSViewRepresentable {
    let text: String
    let match: NSRange?
    final class Coordinator {
        var lastMatch: NSRange?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.hasVerticalScroller = false
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isSelectable = true
            view.isRichText = false
            view.allowsUndo = false
            view.font = .systemFont(ofSize: 14)
            view.textContainerInset = NSSize(width: 8, height: 10)
            view.string = text
            view.setAccessibilityIdentifier("history-readonly-body")
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string = text }
        guard context.coordinator.lastMatch != match else { return }
        context.coordinator.lastMatch = match
        if let match {
            view.setSelectedRange(match)
            view.scrollRangeToVisible(match)
        } else if view.selectedRange().length > 0 {
            view.setSelectedRange(NSRange(location: view.selectedRange().location, length: 0))
        }
    }
}
