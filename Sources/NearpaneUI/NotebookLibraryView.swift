import AppKit
import SwiftUI
import NearpaneCore

private typealias ViewState<Value> = State<Value>

enum NotebookLibraryKind { case notes, tasks, vocabulary }

/// The main-window view is the complete reader for the same continuous notebook.
/// Search and date navigation move through the timeline; they do not create a
/// second record catalogue or a separate editing store.
struct NotebookLibraryView: View {
    let notebook: SidebarNotebook
    let kind: NotebookLibraryKind
    var navigation: SettingsNavigation?
    @ViewState private var query = ""
    @ViewState private var selectedDate = Date()
    @ViewState private var targetBlockID: UUID?
    @ViewState private var pendingRemoval: UUID?
    @ViewState private var handledLinkRevision: UInt64?
    @ViewState private var revealRange: NSRange?
    @ViewState private var revealRevision: UInt64 = 0

    private struct SearchHit: Identifiable {
        let id: UUID
        let dateKey: String?
        let block: SidebarNotebook.Record
    }

    private var hits: [SearchHit] {
        notebook.search(query).map { value in
            SearchHit(id: value.block.id, dateKey: value.day?.dateKey, block: value.block)
        }
    }

    var body: some View {
        Group {
            if !notebook.readable {
                MainWindowEmptyState(symbol: "exclamationmark.doc",
                    title: "暂时无法打开记事本",
                    message: notebook.issue ?? "原有资料已保留，请稍后重试。")
            } else if kind == .tasks {
                tasks
            } else if kind == .vocabulary {
                vocabulary
            } else {
                timeline
            }
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .onAppear {
            restoreBookmark()
            applyNavigation()
        }
        .onDisappear { rememberBookmark() }
        .onChange(of: query) { _, _ in rememberBookmark() }
        .onChange(of: navigation?.notebookNavigationRevision) { _, _ in applyNavigation() }
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索整本记事本", text: $query)
                        .textFieldStyle(.plain)
                        .accessibilityIdentifier("notebook-search")
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
                .padding(10)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                DatePicker("定位日期", selection: Binding(get: { selectedDate }, set: {
                    selectedDate = $0
                    jump(toDate: $0)
                }), displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .accessibilityIdentifier("notebook-date-jump")
                Button("今天") {
                    NotebookTextEditor.finishMarkedText()
                    selectedDate = Date()
                    jump(toDate: selectedDate)
                }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("notebook-jump-today")

            }

            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResults
            }

            NotebookTextEditor(
                text: Binding(get: { notebook.continuousText },
                              set: { _ = notebook.updateContinuousText($0, asynchronously: true) }),
                identifier: "notebook-document-editor", fontSize: 15, lineSpacing: 3,
                foreground: SidebarTextColor.primary,
                startsAtEnd: navigation?.notebookBookmark(for: .memoArchive) == nil &&
                    navigation?.selectedNotebookRecordID == nil,
                revision: notebook.textRevision,
                onTextEdit: { notebook.acceptContinuousEdit($0, text: $1, undoManager: $2) },
                ownsUndoHistory: true, showsDateDividers: true, dateDividers: notebook.dateDividers,
                initialSelection: navigation?.notebookBookmark(for: .memoArchive)?.selection,
                initialVisibleRange: navigation?.notebookBookmark(for: .memoArchive)?.visibleRange,
                revealRange: revealRange, revealRevision: revealRevision,
                onPositionChanged: { selection, visible in
                    rememberBookmark(selection: selection, visibleRange: visible)
                })
                .frame(maxWidth: 820, minHeight: 220, maxHeight: .infinity)
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityIdentifier("notebook-continuous-timeline")
                .onAppear { _ = notebook.activate() }

            if notebook.issue != nil { NotebookSaveStatus(notebook: notebook) }
        }
    }

    private var searchResults: some View {
        let matches = hits
        return Group {
            if matches.isEmpty {
                Text("没有找到匹配内容")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(matches) { hit in
                            Button {
                                jump(toBlock: hit.id)
                                if let key = hit.dateKey {
                                    selectedDate = Self.date(from: key) ?? selectedDate
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(hit.dateKey ?? "日期不详")
                                        .font(.caption2).foregroundStyle(.secondary)
                                    Text(hit.block.preview.isEmpty ? hit.block.body : hit.block.preview)
                                        .font(.system(size: 12)).lineLimit(2)
                                        .foregroundStyle(.primary)
                                }
                                .padding(9)
                                .frame(width: 180, alignment: .leading)
                                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("notebook-search-hit-" + hit.id.uuidString)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var tasks: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索待办", text: $query).textFieldStyle(.plain)
                    .accessibilityIdentifier("tasks-search")
                Button {
                    NotebookTextEditor.finishMarkedText()
                    _ = notebook.appendTaskBlock()
                } label: { Image(systemName: "plus") }
                .buttonStyle(.borderless).accessibilityLabel("添加待办")
                .accessibilityIdentifier("tasks-add")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(notebook.taskRecords.filter { query.isEmpty || $0.body.localizedStandardContains(query) }) { task in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.localDayKey ?? "日期不详").font(.caption).foregroundStyle(.secondary)
                            TaskBoardRow(notebook: notebook, task: task, width: 700)
                        }
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            if notebook.issue != nil { NotebookSaveStatus(notebook: notebook) }
        }
        .scrollIndicators(.hidden, axes: .vertical)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tasks-library")
        .onAppear { _ = notebook.activate() }
    }

    private var vocabulary: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索原文或译文", text: $query)
                    .textFieldStyle(.plain).accessibilityIdentifier("wordbook-search")
            }
            let words = notebook.words(matching: query)
            if words.isEmpty {
                MainWindowEmptyState(symbol: "character.book.closed", title: query.isEmpty ? "尚无词条" : "没有匹配的词条",
                    message: query.isEmpty ? "已查询并保存的词句会出现在这里。" : "试试搜索其他原文或译文。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(words) { word in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(word.source).font(.system(size: 15, weight: .medium))
                                        .textSelection(.enabled)
                                    Spacer()
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(word.source + "\n" + word.translation, forType: .string)
                                    } label: { Image(systemName: "doc.on.doc") }
                                        .buttonStyle(.borderless).accessibilityLabel("复制词条")
                                    if pendingRemoval == word.id {
                                        Button("删除", role: .destructive) {
                                            notebook.edit { $0.words.removeAll { $0.id == word.id } }
                                            pendingRemoval = nil
                                        }
                                        Button("取消") { pendingRemoval = nil }
                                    } else {
                                        Button { pendingRemoval = word.id } label: { Image(systemName: "trash") }
                                            .buttonStyle(.borderless).accessibilityLabel("删除词条")
                                    }
                                }
                                Text(word.translation).font(.system(size: 13))
                                    .foregroundStyle(.secondary).textSelection(.enabled)
                                if let date = word.committedAt {
                                    Text(date, format: .dateTime.year().month().day())
                                        .font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.vertical, 16)
                            Divider().opacity(0.5)
                        }
                    }
                }
            }
        }
    }

    private var page: SettingsPage {
        switch kind {
        case .notes: .memoArchive
        case .tasks: .tasksArchive
        case .vocabulary: .wordArchive
        }
    }

    private func restoreBookmark() {
        guard let bookmark = navigation?.notebookBookmark(for: page) else { return }
        query = bookmark.query
        if let date = bookmark.selectedDate { selectedDate = date }
        targetBlockID = bookmark.targetBlockID
        handledLinkRevision = bookmark.handledLinkRevision
    }

    private func rememberBookmark(selection: NSRange? = nil, visibleRange: NSRange? = nil) {
        guard let navigation else { return }
        let previous = navigation.notebookBookmark(for: page)
        navigation.rememberNotebookBookmark(.init(query: query, selectedDate: selectedDate,
            targetBlockID: targetBlockID, handledLinkRevision: handledLinkRevision,
            selection: selection ?? previous?.selection, visibleRange: visibleRange ?? previous?.visibleRange), for: page)
    }

    private func jump(toBlock id: UUID) {
        NotebookTextEditor.finishMarkedText()
        guard let section = notebook.continuousProjection.sections.first(where: { $0.id == id }) else { return }
        targetBlockID = id
        revealRange = NSRange(location: section.bodyRange.location, length: 0)
        revealRevision &+= 1
        rememberBookmark()
    }

    private func jump(toDate date: Date) {
        NotebookTextEditor.finishMarkedText()
        if let block = notebook.days.last(where: { $0.dateKey == Self.dayKey(date) })?.blocks.first {
            jump(toBlock: block.id)
        } else {
            targetBlockID = nil
            revealRange = NSRange(location: (notebook.continuousText as NSString).length, length: 0)
            revealRevision &+= 1
            rememberBookmark()
        }
    }

    private func applyNavigation() {
        guard kind != .vocabulary, let navigation,
              handledLinkRevision != navigation.notebookNavigationRevision else { return }
        handledLinkRevision = navigation.notebookNavigationRevision
        if let id = navigation.selectedNotebookRecordID, notebook.record(id) != nil {
            jump(toBlock: id)
        }
        rememberBookmark()
    }

    private static func dayKey(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func date(from key: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: key)
    }
}
