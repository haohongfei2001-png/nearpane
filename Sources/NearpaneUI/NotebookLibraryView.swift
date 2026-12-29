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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var navigation: SettingsNavigation?
    @Environment(\.workbenchLayout) private var layout
    private var compact: Bool { layout.compact }
    @ViewState private var unfilteredTask: UUID?
    @ViewState private var query = ""
    @ViewState private var selectedDate: Date?
    @ViewState private var targetBlockID: UUID?
    @ViewState private var handledLinkRevision: UInt64?
    @ViewState private var focusRevision: UInt64 = 0
    @ViewState private var pendingRemoval: UUID?
    @ViewState private var wordScrollID: UUID?
    @ViewState private var showsSearch = false
    // Restoring a query restores its results, not a new request to start typing.
    @ViewState private var openingSearch = false
    // A result count can arrive after a date jump. Only a new edit of the
    // query grants permission to reposition the paper automatically.
    @ViewState private var pendingFindTerm: String?
    @ViewState private var searchFocusRevision: UInt64?
    @ViewState private var showsDateNavigation = false
    @ViewState private var matchingRanges: [NSRange] = []
    @ViewState private var searchedQuery = ""
    @ViewState private var searchedRevision: UInt64?
    @ViewState private var selectedMatchIndex = 0
    private enum SearchNavigation { case inactive, automatic, explicit }
    @ViewState private var searchNavigation = SearchNavigation.inactive
    @ViewState private var taskFilter = TaskFilter.all
    // Observed row identity is a bookmark, never a scroll command. In
    // particular an outgoing list must not overwrite the new list's target.
    @ViewState private var taskScrollID: UUID?
    @ViewState private var taskViewport: SettingsNavigation.NotebookBookmark.Viewport?
    @ViewState private var unfilteredViewport: SettingsNavigation.NotebookBookmark.Viewport?
    @ViewState private var taskPosition = ScrollPosition()
    @ViewState private var taskViewportRevision: UInt64 = 0
    @ViewState private var taskFindRequest: NotebookTextEditor.TaskFindRequest?
    @ViewState private var addedTaskID: UUID?
    @ViewState private var editingTaskID: UUID?
    @ViewState private var newTaskID: UUID?
    @ViewState private var filteredAdditionID: UUID?
    @ViewState private var localTaskSession = TaskBoardSession()
    @ViewState private var localEditorSession = NotebookTextEditor.Session()

    // Keep the editing measure readable on large displays, and align the
    // document toolbar to the page rather than the enclosing window.
    private let readingColumnWidth: CGFloat = 720
    private var documentInset: CGFloat { compact ? 4 : 8 }

    private var editorSession: NotebookTextEditor.Session {
        navigation?.notebookEditorSession ?? localEditorSession
    }

    private typealias TaskFilter = NotebookTaskSearch.Filter

    init(notebook: SidebarNotebook, kind: NotebookLibraryKind, navigation: SettingsNavigation? = nil) {
        self.notebook = notebook
        self.kind = kind
        self.navigation = navigation
        // Mount the intended list on the first layout. Replacing All with
        // Completed in onAppear can reset a scroll already applied by SwiftUI.
        // A retained view still reads the latest bookmark when it reappears.
        if kind == .vocabulary, let saved = navigation?.notebookBookmark(for: .wordArchive) {
            _query = ViewState(initialValue: saved.query)
            _wordScrollID = ViewState(initialValue: saved.wordScrollID)
        }
        if kind == .tasks, let saved = navigation?.notebookBookmark(for: .tasksArchive) {
            _taskFilter = ViewState(initialValue: TaskFilter(rawValue: saved.taskFilter) ?? .all)
            _query = ViewState(initialValue: saved.query)
            _pendingTaskStep = ViewState(initialValue: saved.pendingTaskStep)
            _restoredTaskScrollID = ViewState(initialValue: saved.taskScrollID)
            _taskViewport = ViewState(initialValue: saved.taskViewport)
        }
    }

    private var searchRequest: NotebookTextSearch.Request {
        .init(query: NotebookTextSearch.normalizedQuery(query), revision: notebook.textRevision)
    }

    private var searchIsCurrent: Bool {
        searchedQuery == searchRequest.query && searchedRevision == searchRequest.revision
    }

    private var editableQuery: Binding<String> {
        Binding(get: { query }, set: { value in
            guard openingSearch else { return }
            let term = NotebookTextSearch.normalizedQuery(value)
            if term != searchRequest.query {
                pendingFindTerm = term.isEmpty ? nil : term
                searchFocusRevision = editorSession.documentFocusRevision
            }
            query = value
        })
    }

    var body: some View {
        Group {
            if !notebook.readable {
                unavailable
            } else if kind == .tasks {
                tasks
            } else if kind == .vocabulary {
                vocabulary
            } else {
                timeline
            }
        }
        .padding(.horizontal, layout.gutter)
        .padding(.bottom, layout.navigationInset + 4)
        .onAppear(perform: restoreNavigation)
        .onDisappear(perform: rememberNavigation)
        .onChange(of: navigation?.notebookNavigationRevision) { _, _ in applyNavigation() }
    }

    private var unavailable: some View {
        let title = switch kind {
        case .notes: "暂时无法打开记事本"
        case .tasks: "暂时无法打开待办"
        case .vocabulary: "暂时无法打开单词本"
        }
        return VStack(spacing: 12) {
            WorkbenchGlyph(kind == .tasks ? .todo : .note, size: 28)
                .foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.system(size: 14, weight: .medium))
            if notebook.issue == nil {
                Text("原有资料已保留，请稍后重试。").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            NotebookSaveStatus(notebook: notebook)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("notebook-library-unavailable")
    }

    // Keep the magnifier, field and clear target on one baseline. Swapping
    // the notebook's focus-safe proxy for its editor must not change the shell.
    private func searchBar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 7) {
            LibrarySearchGlyph()
            content()
        }
        .padding(.leading, 10).padding(.trailing, 2)
        .frame(width: layout.searchWidth, height: 32)
        .modifier(LibrarySearchChrome())
    }

    private func writingLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
            if !compact { Text(title) }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(BoardSymbolStyle(accent: .accentColor, fallback: .primary))
        .frame(width: compact ? 32 : 72, height: 32)
        .background(Color.accentColor.opacity(0.10), in: Capsule())
        .contentShape(Capsule())
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("记事本").font(.system(size: 23, weight: .semibold)).fixedSize().accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if showsSearch {
                    // The minimum main window still fits the match counter.
                    // A second toolbar line would shift the paper on every find.
                    if !searchRequest.query.isEmpty { searchResults }
                    searchBar {
                        if openingSearch {
                            NativeSearchField(text: editableQuery, prompt: "搜索记事本",
                                identifier: "notebook-search", focusWhenAttached: true, onSubmit: {
                                _ = selectSearchMatch(step: 1)
                            })
                            .frame(maxWidth: .infinity)
                        } else {
                            // Restore results without installing an editable field.
                            // AppKit can nominate one automatically on reattachment,
                            // bringing a completion panel over the reading surface.
                            Button { _ = beginSearch() } label: {
                                Text(query).lineLimit(1)
                                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("编辑搜索词").accessibilityValue(query)
                            .accessibilityIdentifier("notebook-resume-search")
                        }
                        NativeActionButton(symbol: "xmark.circle.fill", label: "关闭搜索",
                                           identifier: "notebook-close-search", symbolSize: 13, fillsProposal: true) {
                            editorSession.clearSearchSelection()
                            pendingFindTerm = nil
                            query = ""
                            selectedMatchIndex = 0
                            searchedQuery = ""
                            matchingRanges = []
                            searchNavigation = .inactive
                            showsSearch = false
                            openingSearch = false
                            return true
                        }
                        .frame(width: 28, height: 28)
                    }
                } else {
                    NativeActionButton(symbol: "magnifyingglass", label: "搜索记事本",
                                       identifier: "notebook-show-search", fillsProposal: true, showsSymbol: false) {
                        beginSearch()
                    }
                    .frame(width: layout.searchWidth, height: 32)
                    .overlay {
                        searchBar {
                            Text("搜索记事本").foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                NotebookExportButton(notebook: notebook)
                    .frame(width: 32, height: 32).modifier(LibrarySearchChrome())
                NativeActionButton(symbol: "calendar", label: "定位日期",
                                   identifier: "notebook-date-jump", symbolSize: 13, fillsProposal: true) {
                    showsDateNavigation.toggle()
                    return true
                }
                    .frame(width: 32, height: 32).modifier(LibrarySearchChrome())
                    .popover(isPresented: $showsDateNavigation) {
                        DatePicker("定位日期", selection: Binding(
                            get: { selectedDate ?? Date() },
                            set: { date in
                                editorSession.finishDocumentComposition()
                                pendingFindTerm = nil
                                selectedDate = date
                                targetBlockID = nil
                                searchNavigation = .inactive
                                focusRevision &+= 1
                                showsDateNavigation = false
                            }), displayedComponents: .date)
                            .datePickerStyle(.graphical).labelsHidden().padding(12)
                    }
                NativeActionButton(symbol: "square.and.pencil", label: "到末尾续写",
                                   identifier: "notebook-jump-today", fillsProposal: true, showsSymbol: false) {
                    guard editorSession.resumeWriting() else { return false }
                    pendingFindTerm = nil
                    selectedDate = nil
                    targetBlockID = nil
                    searchNavigation = .inactive
                    return true
                }
                .frame(width: compact ? 32 : 72, height: 32)
                .overlay {
                    writingLabel("续写", symbol: "square.and.pencil")
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                .help("回到记事本末尾，继续书写")
            }
            .frame(height: layout.headerHeight)

            if selectedDate != nil, searchNavigation == .inactive, documentNavigationRange == nil {
                Text("这一天没有记录").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, documentInset)
            }

            NotebookTextEditor(
                text: Binding(get: { [notebook] in notebook.continuousText },
                              set: { [notebook] in _ = notebook.updateContinuousText($0, asynchronously: true) }),
                identifier: "notebook-editor-document",
                fontSize: 15, lineSpacing: compact ? 6 : 8, foreground: SidebarTextColor.primary,
                startsAtEnd: true,
                contextMenuActions: [.init(id: "notebook-insert-text", title: "插入文本文件…",
                                           enabled: notebook.readable) { [weak editorSession, weak notebook] in
                    if let notebook { editorSession?.choosePlainText(for: notebook) }
                }],
                revision: notebook.textRevision,
                dateMarkers: notebook.documentDateMarkers, showsWritingDate: true, position: notebook.editingPosition,
                session: editorSession,
                documentHistory: notebook.documentHistory,
                scrollRequest: focusRevision, scrollRange: documentNavigationRange,
                isAutomaticSearch: searchNavigation == .automatic,
                searchFocusRevision: searchFocusRevision,
                onTextEdit: { [notebook] in notebook.acceptContinuousEdit($0, text: $1) })
                .padding(.horizontal, documentInset).padding(.vertical, compact ? 10 : 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityIdentifier("notebook-continuous-timeline")
                .onAppear { _ = notebook.activate(asynchronously: true) }

            if notebook.issue != nil { NotebookSaveStatus(notebook: notebook).padding(.horizontal, documentInset) }
        }
        .frame(maxWidth: readingColumnWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: searchRequest) { await updateSearch() }
    }

    private var searchResults: some View {
        return Group {
            if !searchIsCurrent {
                ProgressView().controlSize(.small).frame(height: 24)
            } else if matchingRanges.isEmpty {
                Text("没有找到匹配内容")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("notebook-search-no-match")
            } else {
                searchControls(prefix: "notebook", index: selectedMatchIndex, count: matchingRanges.count) {
                    selectSearchMatch(step: $0)
                }
            }
        }
        .frame(height: 24)
    }

    private var documentNavigationRange: NSRange? {
        if searchNavigation != .inactive {
            guard searchIsCurrent, matchingRanges.indices.contains(selectedMatchIndex) else { return nil }
            return matchingRanges[selectedMatchIndex]
        }
        let projection = notebook.continuousProjection
        if let targetBlockID, let section = projection.sections.first(where: { $0.id == targetBlockID }) {
            return NSRange(location: section.bodyRange.location, length: 0)
        }
        if let selectedDate {
            return notebook.documentDateRange(for: Self.dayKey(selectedDate))
        }
        return NSRange(location: (projection.text as NSString).length, length: 0)
    }

    private func updateSearch() async {
        let request = searchRequest
        guard !request.query.isEmpty else {
            if openingSearch { editorSession.clearSearchSelection() }
            matchingRanges = []; searchedQuery = ""; searchedRevision = request.revision
            if openingSearch || query.isEmpty { selectedMatchIndex = 0 }
            searchNavigation = .inactive
            return
        }
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        let projection = notebook.continuousProjection, locale = Locale.current
        let text = projection.text, dayBreaks = projection.dayBreaks
        let worker = Task.detached(priority: .userInitiated) {
            NotebookTextSearch.ranges(in: text, query: request.query, dayBreaks: dayBreaks,
                locale: locale, isCancelled: { Task.isCancelled })
        }
        let result = await withTaskCancellationHandler(operation: { await worker.value },
            onCancel: { worker.cancel() })
        guard !Task.isCancelled, request == searchRequest, let result else { return }
        let queryChanged = searchedQuery != request.query
        if queryChanged && openingSearch {
            selectedMatchIndex = 0
        } else if !queryChanged, searchNavigation != .inactive,
                  let selection = editorSession.selectedRange(at: request.revision),
                  let index = result.firstIndex(of: selection) {
            // Keep the count aligned with the same selected occurrence when
            // an earlier match was inserted or removed on the other surface.
            selectedMatchIndex = index
        }
        matchingRanges = result
        selectedMatchIndex = min(selectedMatchIndex, max(0, result.count - 1))
        searchedQuery = request.query
        searchedRevision = request.revision
        // A user can already be typing in the document by the time the
        // asynchronous search finishes. Publish the count but never select
        // a match over a newer insertion point or marked range.
        let shouldNavigate = openingSearch && pendingFindTerm == request.query
        pendingFindTerm = nil
        if editorSession.editingDocument || searchFocusRevision != editorSession.documentFocusRevision {
            searchNavigation = .inactive
        } else if result.isEmpty {
            editorSession.clearSearchSelection()
        } else if shouldNavigate, queryChanged {
            selectedDate = nil; targetBlockID = nil
            searchNavigation = .automatic
            focusRevision &+= 1
        }
    }

    private func beginSearch() -> Bool {
        guard editorSession.yieldEditingFocus() else { return false }
        openingSearch = true
        showsSearch = true
        return true
    }

    private func selectSearchMatch(step: Int) -> Bool {
        guard searchIsCurrent, !matchingRanges.isEmpty else { return false }
        editorSession.finishDocumentComposition()
        // Committing marked text may invalidate the matching revision. The
        // accepted action must refer to current results, not stale ranges.
        guard searchIsCurrent, !matchingRanges.isEmpty else { return false }
        selectedMatchIndex = (selectedMatchIndex + step + matchingRanges.count) % matchingRanges.count
        selectedDate = nil; targetBlockID = nil
        searchNavigation = .explicit
        focusRevision &+= 1
        return true
    }

    private func searchControls(prefix: String, index: Int, count: Int,
                                move: @escaping (Int) -> Bool) -> some View {
        HStack(spacing: 6) {
            Text("\(index + 1) / \(count)")
                .lineLimit(1)
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityIdentifier("\(prefix)-search-count")
            NativeActionButton(symbol: "chevron.up", label: "上一个匹配",
                identifier: "\(prefix)-search-previous", symbolSize: 13, fillsProposal: true) {
                move(-1)
            }
            .frame(width: 24, height: 24)
            NativeActionButton(symbol: "chevron.down", label: "下一个匹配",
                identifier: "\(prefix)-search-next", symbolSize: 13, fillsProposal: true) {
                move(1)
            }
            .frame(width: 24, height: 24)
        }
    }

    private typealias TaskMatches = NotebookTaskSearch.Matches
    @ViewState private var taskResults = TaskMatches()
    @ViewState private var taskFindKey: NotebookTaskSearch.Request?
    @ViewState private var pendingTaskStep: Int?
    @ViewState private var restoredTaskScrollID: UUID?

    private var taskSearchRequest: NotebookTaskSearch.Request {
        .init(owner: ObjectIdentifier(notebook), query: NotebookTextSearch.normalizedQuery(query),
              revision: notebook.taskRevision, filter: taskFilter)
    }

    private func updateTaskMatches(_ request: NotebookTaskSearch.Request) async {
        guard !Task.isCancelled, request == taskSearchRequest else { return }
        guard !request.query.isEmpty else {
            taskResults = TaskMatches()
            return
        }
        do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
        guard !Task.isCancelled, request == taskSearchRequest else { return }
        let rows = notebook.visibleTaskRecords
        let worker = Task.detached(priority: .userInitiated) {
            NotebookTaskSearch.scan(rows, request: request, isCancelled: { Task.isCancelled })
        }
        let found = await withTaskCancellationHandler(operation: { await worker.value },
            onCancel: { worker.cancel() })
        guard !Task.isCancelled, request == taskSearchRequest, let found else { return }
        let previous = taskResults.hit(at: selectedMatchIndex)
        taskResults = found
        if let step = pendingTaskStep {
            pendingTaskStep = nil
            selectTaskMatch(found, step: step)
        } else {
            // A revision from the other surface may insert earlier hits. Keep
            // the same occurrence without moving the reader or their caret.
            if let previous, let index = found.hits.firstIndex(where: {
                $0.id == previous.id && $0.range == previous.range
            }) { selectedMatchIndex = index }
            else { selectedMatchIndex = min(selectedMatchIndex, max(0, found.hits.count - 1)) }
        }
        if let id = filteredAdditionID, notebook.record(id) == nil || found.ranges[id] != nil {
            filteredAdditionID = nil
        }
    }

    private func selectTaskMatch(_ result: TaskMatches, step: Int) {
        guard result.request == taskSearchRequest else { return }
        taskFindKey = result.request
        let count = result.hits.count
        selectedMatchIndex = count == 0 || step == 0 ? 0 : (min(selectedMatchIndex, count - 1) + step + count) % count
        let hit = result.hit(at: selectedMatchIndex)
        // A mounted row reveals the exact text range in its native editor.
        // Re-anchoring that same row would undo a jump deep into long text.
        if step == 0, hit != nil, editingTaskID == nil, addedTaskID == nil {
            // A new filtered list starts at its first hit. The previous list's
            // lazy row may still be mounted at an entirely different offset.
            taskPosition.scrollTo(edge: .top)
        } else if let hit, taskScrollID != hit.id {
            taskPosition.scrollTo(id: hit.id, anchor: .top)
        }
        taskScrollID = hit?.id
        taskFindRequest = hit.map { NotebookTextEditor.TaskFindRequest(id: $0.id, range: $0.range) }
    }

    private func resetTaskSelection(for term: String) {
        taskFindRequest = nil
        taskFindKey = nil
        restoredTaskScrollID = nil
        pendingTaskStep = term.isEmpty ? nil : 0
        selectedMatchIndex = 0
    }

    // Only an edit from the native field starts a new search. Restoring a
    // bookmark must not overwrite either list position with the other one.
    private func editTaskQuery(_ value: String) {
        let previous = NotebookTextSearch.normalizedQuery(query)
        let next = NotebookTextSearch.normalizedQuery(value)
        query = value
        guard previous != next else { return }
        filteredAdditionID = nil
        targetBlockID = nil
        if previous.isEmpty {
            unfilteredTask = restoredTaskScrollID ?? taskScrollID
            unfilteredViewport = taskViewport
        }
        resetTaskSelection(for: next)
        taskViewport = nil
        if next.isEmpty {
            taskScrollID = nil
            restoredTaskScrollID = unfilteredTask
            taskViewport = unfilteredViewport
            unfilteredTask = nil
            unfilteredViewport = nil
            if restoredTaskScrollID == nil {
                taskPosition = ScrollPosition()
                taskViewportRevision &+= 1
            }
        }
    }

    private func finishTask(_ id: UUID) {
        if editingTaskID == id { editingTaskID = nil }
        if addedTaskID == id { addedTaskID = nil }
        guard newTaskID == id else { return }
        newTaskID = nil
        guard let task = notebook.record(id), !task.isEmpty else { return }
        let request = taskSearchRequest
        if !request.filter.includes(task) || (!request.query.isEmpty &&
            (taskResults.request != request || taskResults.ranges[id] == nil)) {
            filteredAdditionID = id
        }
    }

    private var tasks: some View {
        let request = taskSearchRequest
        let term = request.query
        let pending = !term.isEmpty && taskResults.request != request
        let results = !pending && !term.isEmpty ? taskResults : TaskMatches()
        let active = results.hit(at: selectedMatchIndex)
        // Keep mounted editors during the debounce. Never paint stale ranges.
        let previousList = taskResults.request?.owner == request.owner &&
            taskResults.request?.filter == request.filter && taskResults.request?.query != nil
        let noticeID = filteredAdditionID.flatMap { id -> UUID? in
            guard notebook.issue == nil, let task = notebook.record(id), !task.isEmpty else { return nil }
            if !request.filter.includes(task) { return id }
            return !pending && !term.isEmpty && results.ranges[id] == nil ? id : nil
        }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("待办").font(.system(size: 23, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("\(notebook.currentTasks.count) 项未完成").font(.system(size: 12)).fixedSize().monospacedDigit()
                    .foregroundStyle(.secondary).accessibilityLabel("未完成 \(notebook.currentTasks.count) 项")
                Spacer(minLength: 6)
                searchBar {
                    LibrarySearchField(text: Binding(get: { query }, set: { editTaskQuery($0) }),
                                       prompt: "搜索待办", identifier: "tasks-search",
                                       reference: (navigation?.taskBoardSession ?? localTaskSession).composer) {
                        guard !taskSearchRequest.query.isEmpty else { return }
                        if taskResults.request == taskSearchRequest { selectTaskMatch(taskResults, step: 1) }
                        else {
                            restoredTaskScrollID = nil
                            pendingTaskStep = (pendingTaskStep ?? 0) + 1
                        }
                    }
                    if !query.isEmpty {
                        Button { editTaskQuery("") } label: {
                            LibraryClearGlyph()
                        }.buttonStyle(.plain).accessibilityLabel("清除待办搜索")
                            .accessibilityIdentifier("tasks-search-clear")
                    }
                }
                NotebookExportButton(notebook: notebook, tasks: true)
                    .frame(width: 32, height: 32).modifier(LibrarySearchChrome())
                Button {
                    let board = navigation?.taskBoardSession ?? localTaskSession
                    guard let id = board.beginAddition(in: notebook) else { return }
                    restoredTaskScrollID = nil
                    // Pin the new row while editing, even in a filtered list.
                    // The query and status still describe the surrounding rows.
                    filteredAdditionID = nil
                    newTaskID = id
                    editingTaskID = id
                    targetBlockID = id
                    addedTaskID = id
                    focusRevision &+= 1
                } label: {
                    writingLabel("添加", symbol: "plus")
                }
                .buttonStyle(.plain).accessibilityLabel("添加待办")
                .accessibilityIdentifier("tasks-add")
            }.frame(height: layout.headerHeight)
            HStack(spacing: 8) {
                Picker("待办状态", selection: Binding(get: { taskFilter }, set: {
                    guard taskFilter != $0 else { return }
                    taskFilter = $0
                    filteredAdditionID = nil
                    unfilteredTask = nil
                    unfilteredViewport = nil
                    taskViewport = nil
                    taskViewportRevision &+= 1
                    taskPosition = ScrollPosition()
                    resetTaskSelection(for: term)
                    taskScrollID = nil
                    targetBlockID = nil
                })) {
                    ForEach(TaskFilter.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.large).frame(maxWidth: 212)
                .accessibilityLabel("待办状态")
                .accessibilityIdentifier("tasks-status-filter")
                Spacer(minLength: 0)
                if pending && noticeID == nil {
                    ProgressView().controlSize(.small).accessibilityLabel("正在搜索待办")
                        .accessibilityIdentifier("tasks-search-pending")
                }
                if active != nil && noticeID == nil {
                    searchControls(prefix: "tasks", index: min(selectedMatchIndex, results.hits.count - 1),
                                   count: results.hits.count) {
                        guard results.request == taskSearchRequest else { return false }
                        selectTaskMatch(results, step: $0)
                        return true
                    }
                }
                if let id = noticeID {
                    Text("已添加，不在当前结果中").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    NativeActionButton(title: "查看", label: "查看刚添加的待办",
                        identifier: "tasks-show-filtered-addition", windowAction: { window in
                        // Reuse the existing pin and focus request. Neither
                        // the saved query nor the surrounding list changes.
                        guard filteredAdditionID == id, notebook.record(id) != nil,
                              window?.takeEditingKey() == true else { return false }
                        filteredAdditionID = nil
                        editingTaskID = id
                        addedTaskID = id
                        targetBlockID = id
                        focusRevision &+= 1
                        return true
                    })
                    .frame(width: 36, height: 28)
                }
                TaskRecoveryNotice(notebook: notebook)
            }
            .frame(minHeight: 28)
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    let visible = (notebook.currentTasks + notebook.completedTasks).filter {
                        editingTaskID == $0.id || addedTaskID == $0.id ||
                            (term.isEmpty || (pending && !previousList && restoredTaskScrollID == nil)
                                ? request.filter.includes($0) : taskResults.ranges[$0.id] != nil)
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            if visible.isEmpty && !pending {
                                Text(term.isEmpty ? (taskFilter == .completed ? "还没有已完成的待办" : "没有待办") : "没有匹配的待办")
                                    .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 48)
                            }
                            ForEach(visible) { task in
                                TaskBoardRow(notebook: notebook, task: task, width: min(760, max(1, geometry.size.width - 32)),
                                    isSidebar: false, compact: geometry.size.height < 400, completedOnly: taskFilter == .completed,
                                    // The same native row may still be cached
                                    // after it stopped matching the filter.
                                    focusRequest: addedTaskID == task.id ? Int(clamping: focusRevision) : 0,
                                    onFocusRequestFinished: { if addedTaskID == task.id { addedTaskID = nil } },
                                    onFocusChanged: { editing in
                                        // A search result remains an editor until its native
                                        // session ends, even if the replacement no longer matches.
                                        if editing { editingTaskID = task.id }
                                        else { finishTask(task.id) }
                                    },
                                    searchHighlights: results.ranges[task.id] ?? [],
                                    activeHighlight: active?.id == task.id ? active?.range : nil,
                                    findRequest: taskFindKey == request && taskFindRequest?.id == task.id ? taskFindRequest : nil,
                                    editorSession: (navigation?.taskBoardSession ?? localTaskSession).editor(for: task.id))
                                .id(task.id)
                            }
                        }
                        .scrollTargetLayout()
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, compact ? 4 : 8).padding(.vertical, compact ? 6 : 10)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .scrollIndicators(.never)
                    .scrollPosition($taskPosition)
                    .onScrollGeometryChange(for: CGFloat.self) { scroll in
                        max(0, scroll.contentOffset.y + scroll.contentInsets.top)
                    } action: { _, y in
                        guard !pending, request == taskSearchRequest, restoredTaskScrollID == nil,
                              navigation == nil || navigation?.page == archivePage else { return }
                        taskViewport = .init(request: request, size: geometry.size, y: y)
                    }
                    .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { ids in
                        guard !ids.isEmpty, !pending, request == taskSearchRequest,
                              restoredTaskScrollID == nil, navigation == nil || navigation?.page == archivePage else { return }
                        let shown = Set(ids)
                        if let first = visible.first(where: { shown.contains($0.id) }), taskScrollID != first.id {
                            taskScrollID = first.id
                        }
                    }
                    // Rebuild only for a different filter or a lost bookmark.
                    .id(taskViewportRevision)
                    .onAppear {
                        DispatchQueue.main.async {
                            if taskScrollID == nil && restoredTaskScrollID == nil { scrollToSelection(proxy) }
                        }
                    }
                    .task(id: !pending && restoredTaskScrollID != nil ? request : nil) {
                        // A row can be many screens tall. Restore the actual reading
                        // offset once the same rows are mounted, otherwise use identity.
                        guard !pending, let saved = restoredTaskScrollID else { return }
                        await Task.yield()
                        guard !Task.isCancelled, restoredTaskScrollID == saved,
                              request == taskSearchRequest,
                              navigation == nil || navigation?.page == archivePage else { return }
                        restoredTaskScrollID = nil
                        guard let row = visible.firstIndex(where: { $0.id == saved }) else {
                            taskViewport = nil
                            taskViewportRevision &+= 1
                            return
                        }
                        taskScrollID = saved
                        if let savedView = taskViewport, savedView.request == request,
                           savedView.size == geometry.size {
                            taskPosition.scrollTo(y: savedView.y)
                        } else {
                            taskViewport = nil
                            // Align the list itself for the first row so its
                            // normal top inset survives a reflow or edit.
                            if row == visible.startIndex { taskPosition.scrollTo(edge: .top) }
                            else { taskPosition.scrollTo(id: saved, anchor: .top) }
                        }
                    }
                    .onChange(of: focusRevision) { _, _ in
                        if let addedTaskID, visible.first?.id == addedTaskID {
                            // The draft is first. Reveal it in the same layout
                            // without racing a center animation or old bookmark.
                            taskPosition.scrollTo(edge: .top)
                        } else {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { scrollToSelection(proxy) }
                        }
                    }
                }
            }
            if notebook.issue != nil { NotebookSaveStatus(notebook: notebook) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tasks-library")
        .task(id: request) { await updateTaskMatches(request) }
        .task(id: filteredAdditionID) {
            // A warning or another editor can remove the button at any time.
            // Its lifetime must not own the timeout of the pending ID.
            guard let id = filteredAdditionID else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            if filteredAdditionID == id { filteredAdditionID = nil }
        }
        .background(TaskUndoContext(history: notebook.taskRecovery))
        .onAppear { _ = notebook.activate(asynchronously: true) }
    }

    private var vocabulary: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text(SettingsPage.wordArchive.label).font(.system(size: 23, weight: .semibold))
                    .fixedSize().accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                searchBar {
                    LibrarySearchField(text: $query, prompt: "搜索原文或译文", identifier: "wordbook-search")
                    if !query.isEmpty {
                        NativeActionButton(symbol: "xmark.circle.fill", label: "清除单词本搜索",
                                           identifier: "wordbook-search-clear", symbolSize: 13, fillsProposal: true) {
                            query = ""
                            return true
                        }
                        .frame(width: 28, height: 28)
                    }
                }
            }
            .frame(height: layout.headerHeight)
            .onChange(of: query) { _, _ in pendingRemoval = nil }
            let words = notebook.words(matching: query)
            if words.isEmpty {
                let filtering = !NotebookTextSearch.normalizedQuery(query).isEmpty
                MainWindowEmptyState(symbol: "character.book.closed", title: filtering ? "没有匹配的词条" : "尚无词条",
                    message: filtering ? "试试搜索其他原文或译文。" : "已查询并保存的词句会出现在这里。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(words) { word in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(word.source).font(.system(size: 15, weight: .medium))
                                        .textSelection(.enabled)
                                    Spacer(minLength: 6)
                                    wordActions(word)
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
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $wordScrollID, anchor: .top)
                .scrollIndicators(.never)
            }
        }
    }

    // Reserve identical width before and during destructive confirmation.
    // A long source can otherwise wrap and move the confirmation under the pointer.
    private func wordActions(_ word: SidebarNotebook.Word) -> some View {
        HStack(spacing: 6) {
            if pendingRemoval == word.id {
                Button("删除", role: .destructive) {
                    guard pendingRemoval == word.id else { return }
                    notebook.edit { $0.words.removeAll { $0.id == word.id } }
                    pendingRemoval = nil
                }
                .frame(width: 40, height: 28)
                Button("取消") { pendingRemoval = nil }
                    .frame(width: 40, height: 28)
            } else {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(word.source + "\n" + word.translation, forType: .string)
                } label: { Image(systemName: "doc.on.doc").warehouseToolTarget() }
                    .accessibilityLabel("复制词条")
                Button { pendingRemoval = word.id } label: { Image(systemName: "trash").warehouseToolTarget() }
                    .accessibilityLabel("删除词条")
            }
        }
        .buttonStyle(.borderless)
        .frame(width: 86, height: 28, alignment: .trailing)
    }

    private var archivePage: SettingsPage {
        switch kind {
        case .notes: .memoArchive
        case .tasks: .tasksArchive
        case .vocabulary: .wordArchive
        }
    }

    private func restoreNavigation() {
        if let bookmark = navigation?.notebookBookmark(for: archivePage) {
            openingSearch = false
            query = bookmark.query
            if kind == .vocabulary {
                wordScrollID = bookmark.wordScrollID
                return
            }
            showsSearch = !query.isEmpty
            selectedDate = bookmark.selectedDate
            targetBlockID = bookmark.targetBlockID
            handledLinkRevision = bookmark.handledLinkRevision
            selectedMatchIndex = bookmark.searchMatchIndex
            taskFilter = TaskFilter(rawValue: bookmark.taskFilter) ?? .all
            taskScrollID = bookmark.taskScrollID
            if kind == .tasks {
                pendingTaskStep = bookmark.pendingTaskStep
                restoredTaskScrollID = bookmark.taskScrollID
                taskViewport = bookmark.taskViewport
                unfilteredViewport = bookmark.unfilteredViewport
                taskScrollID = nil
            }
            unfilteredTask = bookmark.unfilteredTaskID
            // A date jump is a one-shot action. The retained native paper
            // already owns the reader's subsequent scrolling and selection.
            if kind == .tasks, taskScrollID == nil, restoredTaskScrollID == nil, targetBlockID != nil {
                focusRevision &+= 1
            }
        }
        applyNavigation()
    }

    private func rememberNavigation() {
        openingSearch = false
        pendingFindTerm = nil
        if kind == .vocabulary {
            navigation?.rememberNotebookBookmark(.init(query: query, wordScrollID: wordScrollID), for: archivePage)
            return
        }
        // A pending query or Return belongs to the next results, not the
        // still-mounted rows. Those rows may have the same IDs as the hits.
        let savePosition = pendingTaskStep == nil
        navigation?.rememberNotebookBookmark(.init(query: query, selectedDate: selectedDate,
            targetBlockID: targetBlockID, handledLinkRevision: handledLinkRevision,
            searchMatchIndex: selectedMatchIndex, taskFilter: taskFilter.rawValue,
            pendingTaskStep: pendingTaskStep,
            taskScrollID: savePosition ? (restoredTaskScrollID ?? taskScrollID) : nil,
            unfilteredTaskID: unfilteredTask, taskViewport: savePosition ? taskViewport : nil,
            unfilteredViewport: unfilteredViewport), for: archivePage)
    }

    private func applyNavigation() {
        guard kind != .vocabulary, let navigation, navigation.page == archivePage,
              let revision = navigation.notebookLinkRevision, revision != handledLinkRevision else { return }
        handledLinkRevision = revision
        if kind == .tasks {
            taskFilter = TaskFilter(rawValue: navigation.notebookFilter) ?? .all
            resetTaskSelection(for: "")
            taskScrollID = nil
            unfilteredTask = nil
            unfilteredViewport = nil
            taskViewport = nil
            filteredAdditionID = nil
        }
        guard let id = navigation.selectedNotebookRecordID, let record = notebook.record(id) else { return }
        pendingFindTerm = nil
        openingSearch = false
        showsSearch = false
        query = ""
        targetBlockID = id
        selectedDate = record.localDayKey.flatMap { Self.date(from: $0) }
        focusRevision &+= 1
    }

    private func scrollToSelection(_ proxy: ScrollViewProxy) {
        if let targetBlockID, notebook.record(targetBlockID) != nil {
            proxy.scrollTo(targetBlockID, anchor: .center)
        } else if kind == .notes {
            if let selectedDate {
                let key = Self.dayKey(selectedDate)
                if let day = notebook.days.first(where: { $0.dateKey == key }) {
                    proxy.scrollTo("day-" + day.id, anchor: .top)
                }
            } else if let id = notebook.days.last?.blocks.last?.id {
                proxy.scrollTo(id, anchor: .bottom)
            }
        }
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

/// MainActor snapshots only the value-typed records. The worker scans them in
/// the same unfinished-first, newest-first order as the two visible lists.
enum NotebookTaskSearch {
    enum Filter: String, CaseIterable, Sendable {
        case all, unfinished, completed
        var title: String {
            switch self { case .all: "全部"; case .unfinished: "未完成"; case .completed: "已完成" }
        }
        func includes(_ task: SidebarNotebook.Record) -> Bool {
            self == .all || (self == .completed) == task.isCompleted
        }
    }

    struct Request: Equatable, Sendable {
        let owner: ObjectIdentifier
        let query: String
        let revision: UInt64
        let filter: Filter
    }

    struct Matches: Sendable {
        var request: Request?
        var ranges = [UUID: [NSRange]]()
        var hits = [(id: UUID, range: NSRange)]()

        func hit(at index: Int) -> (id: UUID, range: NSRange)? {
            hits.isEmpty ? nil : hits[min(max(0, index), hits.count - 1)]
        }
    }

    static func scan(_ rows: [SidebarNotebook.Record], request: Request,
                     isCancelled: () -> Bool = { false }) -> Matches? {
        guard !isCancelled() else { return nil }
        var result = Matches(request: request)
        guard !request.query.isEmpty else { return result }
        for completed in [false, true] {
            for task in rows.reversed() {
                guard !isCancelled() else { return nil }
                guard task.isCompleted == completed, request.filter.includes(task) else { continue }
                guard let ranges = NotebookTextSearch.ranges(in: task.body, query: request.query,
                    isCancelled: isCancelled) else { return nil }
                guard !ranges.isEmpty else { continue }
                result.ranges[task.id] = ranges
                result.hits.append(contentsOf: ranges.map { (task.id, $0) })
            }
        }
        return isCancelled() ? nil : result
    }
}
