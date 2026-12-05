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
            } else if kind == .vocabulary {
                vocabulary
            } else {
                timeline
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .onAppear(perform: applyNavigation)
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

                DatePicker("定位日期", selection: $selectedDate, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .accessibilityIdentifier("notebook-date-jump")
                Button("今天") {
                    NotebookTextEditor.finishMarkedText()
                    selectedDate = Date()
                    targetBlockID = notebook.ensureCurrentWritingBlock()
                }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("notebook-jump-today")
                Button {
                    NotebookTextEditor.finishMarkedText()
                    _ = notebook.appendTaskBlock()
                    _ = notebook.appendTextBlock()
                } label: { Image(systemName: "checklist") }
                    .buttonStyle(.borderless)
                    .help("在今天添加待办")
                    .accessibilityLabel("添加待办")
                    .accessibilityIdentifier("notebook-add-task")
            }

            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResults
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 28) {
                        if !notebook.contents.undatedBlocks.isEmpty {
                            undatedSection
                        }
                        ForEach(notebook.days) { day in
                            daySection(day)
                                .id("day-" + day.id)
                        }
                        Color.clear.frame(height: 1).id("timeline-end")
                    }
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
                }
                .scrollIndicators(.automatic)
                .accessibilityIdentifier("notebook-continuous-timeline")
                .onAppear {
                    _ = notebook.activate()
                    _ = notebook.ensureCurrentWritingBlock()
                    DispatchQueue.main.async {
                        if let targetBlockID { proxy.scrollTo(targetBlockID, anchor: .center) }
                        else if let id = notebook.days.last?.blocks.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
                .onChange(of: targetBlockID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: selectedDate) { _, date in
                    let key = Self.dayKey(date)
                    if let day = notebook.days.first(where: { $0.dateKey == key }) {
                        withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo("day-" + day.id, anchor: .top) }
                    }
                }
                .onChange(of: notebook.days.last?.blocks.last?.id) { _, id in
                    guard targetBlockID == nil, let id else { return }
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id, anchor: .bottom) }
                }
            }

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
                                targetBlockID = hit.id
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

    private var undatedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("日期不详 · 迁移的旧资料")
            ForEach(notebook.contents.undatedBlocks) { block in
                blockEditor(block, width: 760)
                    .id(block.id)
            }
        }
        .accessibilityIdentifier("notebook-undated-legacy")
    }

    private func daySection(_ day: SidebarNotebook.Day) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            sectionHeader(dateTitle(day))
            ForEach(day.blocks) { block in
                blockEditor(block, width: 760)
                    .id(block.id)
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5)
        }
    }

    @ViewBuilder private func blockEditor(_ block: SidebarNotebook.Record, width: Double) -> some View {
        if block.kind == .task {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    NotebookTextEditor.finishMarkedText()
                    _ = notebook.setCompleted(block.id, completed: !block.isCompleted)
                } label: {
                    Image(systemName: block.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(block.isCompleted ? "取消完成" : "完成待办")
                .accessibilityIdentifier("notebook-toggle-" + block.id.uuidString)

                NotebookTextEditor(
                    text: Binding(get: { notebook.record(block.id)?.body ?? "" },
                                  set: { _ = notebook.updateRecord(block.id, body: $0) }),
                    identifier: "notebook-task-editor-" + block.id.uuidString,
                    fontSize: 14, foreground: SidebarTextColor.primary)
                    .frame(height: max(30, min(100, SidebarNotebook.taskRowHeight(block.body, width: width - 40))))
                    .opacity(block.isCompleted ? 0.5 : 1)
                    .overlay(alignment: .topLeading) {
                        if block.body.isEmpty {
                            Text("接下来要做的事…").font(.system(size: 14))
                                .foregroundStyle(.tertiary).padding(.top, 3)
                                .allowsHitTesting(false)
                        }
                    }
            }
        } else {
            NotebookTextEditor(
                text: Binding(get: { notebook.record(block.id)?.body ?? "" },
                              set: {
                                  if block.id == notebook.activeRecordID { _ = notebook.updateSidebarBody(block.id, body: $0) }
                                  else { _ = notebook.updateRecord(block.id, body: $0) }
                              }),
                identifier: "notebook-editor-" + block.id.uuidString,
                fontSize: 15, lineSpacing: 3, foreground: SidebarTextColor.primary)
                .frame(height: max(38, min(420, SidebarNotebook.editorHeight(block.body, width: width))))
                .overlay(alignment: .topLeading) {
                    if block.body.isEmpty {
                        Text("继续写下去…").font(.system(size: 15))
                            .foregroundStyle(.tertiary).padding(.top, 3)
                            .allowsHitTesting(false)
                    }
                }
        }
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

    private var todayBlockID: UUID? {
        notebook.days.last(where: { $0.dateKey == Self.dayKey(Date()) })?.blocks.last?.id
    }

    private func applyNavigation() {
        guard kind != .vocabulary else { return }
        if let id = navigation?.selectedNotebookRecordID, notebook.record(id) != nil {
            targetBlockID = id
        }
    }

    private func dateTitle(_ day: SidebarNotebook.Day) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: day.timeZoneIdentifier) ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: day.dateKey) else { return day.dateKey }
        formatter.dateFormat = "M月d日 · EEEE"
        let label = formatter.string(from: date)
        guard notebook.days.filter({ $0.dateKey == day.dateKey }).count > 1 else { return label }
        return label + " · " + (formatter.timeZone.abbreviation(for: day.firstEntryAt) ?? day.timeZoneIdentifier)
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
