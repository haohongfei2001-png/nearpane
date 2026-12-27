import AppKit
import SwiftUI
import RiftletCore
import NearpaneCore
import Observation

private typealias ViewState<T> = State<T>

private extension View {
    func archiveGlyph() -> some View {
        frame(width: 32, height: 32)
            .background(.primary.opacity(0.045), in: Circle())
            .contentShape(Rectangle())
    }
}

/// Browsing position belongs to the retained main window, not a library session.
/// Identifiers and scroll anchors survive closing and reopening the archive.
@MainActor @Observable public final class ScreenshotArchiveNavigationState {
    public var selectedID: UUID? {
        didSet {
            if selectedID != oldValue {
                deletionFailures.removeAll()
                if selectedID != nil { clearReturnedDetailProtection() }
            }
        }
    }
    // Retry scope lives as long as the selection. Recreating the archive
    // must never turn a retry into a deletion of unrelated selected rows.
    fileprivate var deletionFailures = Set<UUID>()
    fileprivate var deleting = false
    var listMode = false
    private var unfiltered: (anchor: UUID?, newest: Bool, limit: Int, ceiling: Int64?)?
    private(set) var parked = Set<UUID>()

    // Only IDs in this exact, successfully loaded page are actionable.
    func reconcile(_ visible: Set<UUID>, hasOlder: Bool) {
        selection.retain(visible)
        selection.ids.formUnion(parked.intersection(visible))
        parked.subtract(visible)
        if query.isEmpty && !hasOlder { parked.removeAll() }
    }

    /// Changing the query preserves choices, but ending selection must clear
    /// both the visible and deferred IDs. This never removes an asset.
    func finishSelection() {
        deletionFailures.removeAll()
        selection = .init()
        parked.removeAll()
        selecting = false
    }

    func forget(_ id: UUID) { forget([id]) }

    func forget(_ removed: Set<UUID>) {
        guard !removed.isEmpty else { return }
        if let id = returnedDetailAnchor, removed.contains(id) { clearReturnedDetailProtection() }
        parked.subtract(removed)
        selection.ids.subtract(removed)
        if let id = selection.anchor, removed.contains(id) { selection.anchor = nil }
        if let id = selectedID, removed.contains(id) { selectedID = nil }
        if let id = unfiltered?.anchor, removed.contains(id) { unfiltered?.anchor = nil }
    }
    public var query = "" {
        didSet {
            guard oldValue != query else { return }
            // A different query owns a different result set, even when the
            // user rapidly returns to a previous string before rendering.
            if oldValue.isEmpty { unfiltered = (scrollID, atNewest, loadedCount, throughSequence) }
            clearReturnedDetailProtection()
            parked.formUnion(selection.ids)
            queryGeneration = UUID()
            deletionFailures.removeAll()
            atNewest = true
            throughSequence = nil
            loadedCount = 200
            scrollID = nil
            selectedID = nil
            selection = .init()
            if query.isEmpty, let saved = unfiltered {
                scrollID = saved.anchor
                atNewest = saved.newest
                loadedCount = saved.limit
                throughSequence = saved.ceiling
                unfiltered = nil
            }
        }
    }
    private(set) var queryGeneration = UUID()
    var loadedCount = 200
    var throughSequence: Int64?
    var scrollID: UUID?
    var selection = ArchiveSelection()
    var selecting = false
    var dragging = false
    var atNewest = true
    private(set) var returnedDetailAnchor: UUID?
    private var returnScrollInteraction = false

    // Returning from detail must first reveal the same image, not turn
    // the temporarily pinned history ceiling into an automatic newest jump.
    func returnFromDetail(_ id: UUID, arrivalsMayBePending: Bool) {
        guard selectedID == id else { return }
        if arrivalsMayBePending {
            returnedDetailAnchor = id
            returnScrollInteraction = false
            scrollID = id
        }
        selectedID = nil
        if !selecting { selection = .init() }
    }

    func clearReturnedDetailProtection() {
        guard returnedDetailAnchor != nil || returnScrollInteraction else { return }
        returnedDetailAnchor = nil
        returnScrollInteraction = false
    }

    func archiveScrollInteracting() {
        guard returnedDetailAnchor != nil else { return }
        // If already below top, a real scroll can resume the ordinary policy
        // safely. At top, wait for actual motion away from it instead of
        // jumping newest just because the user starts scrolling downward.
        if atNewest { returnScrollInteraction = true }
        else { clearReturnedDetailProtection() }
    }

    func archiveTopChanged(_ newest: Bool) {
        atNewest = newest
        if !newest && returnScrollInteraction { clearReturnedDetailProtection() }
    }

    // A first-row ID can change when the grid reflows. Follow arrivals only
    // at the physical top, and never change what an active operation means.
    var followsArrivals: Bool {
        atNewest && !dragging && !selecting && selection.ids.isEmpty && selectedID == nil &&
            returnedDetailAnchor == nil
    }
    public init() {}
}

@MainActor public struct ScreenshotArchiveView: View {
    private let module: TrayModule
    private let openSettings: (() -> Void)?
    private let navigation: ScreenshotArchiveNavigationState?
    @ViewState private var localNavigation = ScreenshotArchiveNavigationState()
    var copyPasteboard: NSPasteboard?

    public init(module: TrayModule, openSettings: (() -> Void)? = nil,
                navigation: ScreenshotArchiveNavigationState? = nil) {
        self.module = module
        self.openSettings = openSettings
        self.navigation = navigation
    }

    public var body: some View {
        content
            .task(id: module.active) { await module.openArchive() }
            .onDisappear { module.closeArchive() }
    }

    @ViewBuilder private var content: some View {
        if let session = module.archiveSession {
            ArchiveBrowser(module: module, session: session, navigation: navigation ?? localNavigation,
                           copyPasteboard: copyPasteboard)
                .id(session)
        } else if module.connecting || module.archiveOpening {
            ProgressView("正在连接截图资料库…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label(module.active ? "截图资料库已断开" : "截图模块已停用", systemImage: "photo.stack")
            } description: {
                if let issue = module.issue { Text(issue) }
            } actions: {
                if module.active {
                    Button("重新读取") { Task { await module.openArchive() } }
                }
                if let openSettings { Button("截图设置", action: openSettings) }
            }
        }
    }
}

/// Passive access uses its own selection and the existing archive reader.
/// It cannot initiate capture, attach, restore, delete, or open an external editor.
@MainActor public struct RetainedScreenshotHistory: View {
    private let module: TrayModule
    @ViewState private var navigation = ScreenshotArchiveNavigationState()

    public init(module: TrayModule) { self.module = module }

    public var body: some View {
        Group {
            if let session = module.archiveSession, !module.active {
                ArchiveBrowser(module: module, session: session, navigation: navigation, readOnly: true)
                    .id(session)
            } else if module.archiveOpening {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("暂时无法读取截图", systemImage: "photo.stack")
                } actions: {
                    Button("重新读取") { Task { if !module.active { await module.openArchive() } } }
                }
            }
        }
        .task { if !module.active { await module.openArchive() } }
        .onDisappear { module.closeArchive() }
    }
}

/// The loaded records and their derived day rows are published together.
struct ScreenshotArchiveGridSnapshot {
    private(set) var entries: [ScreenshotArchiveEntry]
    private(set) var orderedIDs: [UUID]
    private var offsets: [UUID: Int]
    private var calendar: Calendar
    private var groupedDays: [ScreenshotArchiveDay]

    init(_ entries: [ScreenshotArchiveEntry] = [], calendar: Calendar = .current) {
        self.entries = entries
        orderedIDs = entries.map(\.id)
        offsets = Dictionary(orderedIDs.enumerated().lazy.map { ($0.element, $0.offset) },
                             uniquingKeysWith: { first, _ in first })
        self.calendar = calendar
        self.groupedDays = ScreenshotArchiveDay.sections(entries, calendar: calendar)
    }

    /// Pages arrive in descending capture order. Reuse the previous
    /// groups and merge only the day shared at the page boundary.
    mutating func append(_ page: [ScreenshotArchiveEntry], calendar: Calendar = .current) {
        var fresh = [ScreenshotArchiveEntry]()
        for entry in page where offsets[entry.id] == nil {
            offsets[entry.id] = entries.count
            entries.append(entry)
            orderedIDs.append(entry.id)
            fresh.append(entry)
        }
        if self.calendar != calendar {
            self.calendar = calendar
            groupedDays = ScreenshotArchiveDay.sections(entries, calendar: calendar)
            return
        }
        let days = ScreenshotArchiveDay.sections(fresh, calendar: calendar)
        guard let first = days.first else { return }
        if let last = groupedDays.last, first.date >= last.date {
            if first.date > last.date {
                // A non-monotone source must still match a fresh projection.
                groupedDays = ScreenshotArchiveDay.sections(entries, calendar: calendar)
            } else {
                groupedDays[groupedDays.count - 1] = .init(date: last.date, entries: last.entries + first.entries)
                groupedDays.append(contentsOf: days.dropFirst())
            }
        } else {
            groupedDays.append(contentsOf: days)
        }
    }

    // SwiftUI does not promise ordered visibility notifications. Consult
    // only the visible IDs, even near the end of a long browsing session.
    func firstVisible(in visible: [UUID]) -> UUID? {
        var first = entries.count
        for id in visible {
            if let offset = offsets[id], offset < first { first = offset }
        }
        return first < entries.count ? orderedIDs[first] : nil
    }

    func index(of id: UUID) -> Int? { offsets[id] }

    /// Publish a single new index and day grouping for the committed subset.
    /// A deleted scroll anchor follows the next survivor, or the last item.
    mutating func removeCommitted(_ removed: Set<UUID>, anchor: UUID?) -> UUID? {
        guard !removed.isEmpty, !removed.isDisjoint(with: orderedIDs) else { return anchor }
        let moving = anchor.flatMap { removed.contains($0) ? offsets[$0] : nil }
        var fallback: UUID?
        if let moving {
            fallback = orderedIDs[moving...].first { !removed.contains($0) }
        }
        self = Self(entries.filter { !removed.contains($0.id) }, calendar: calendar)
        return moving == nil ? anchor : (fallback ?? orderedIDs.last)
    }

    func sections(calendar: Calendar = .current) -> [ScreenshotArchiveDay] {
        // Match the uncached behavior if the system calendar or time zone
        // changes while the loaded records stay the same.
        if calendar == self.calendar { return groupedDays }
        return ScreenshotArchiveDay.sections(entries, calendar: calendar)
    }
}

/// Retrying an older page only owns its own error. A more recent copy or
/// export result can occupy the feedback slot while that read is running.
enum ArchiveBrowserFeedback: Equatable {
    case pageFailure
    case action(String)

    var message: String {
        switch self {
        case .pageFailure: "暂时无法读取更早截图，请重试。"
        case .action(let text): text
        }
    }

    var afterPageSuccess: Self? { self == .pageFailure ? nil : self }
}

@MainActor private struct ArchiveBrowser: View {
    let module: TrayModule
    let session: UUID
    let navigation: ScreenshotArchiveNavigationState
    var readOnly = false
    var copyPasteboard: NSPasteboard?
    @ViewState private var gridSnapshot = ScreenshotArchiveGridSnapshot()
    private var entries: [ScreenshotArchiveEntry] { gridSnapshot.entries }
    @ViewState private var selectedEntry: ScreenshotArchiveEntry?
    @ViewState private var hasOlder = false
    @ViewState private var hasNewCaptures = false
    @ViewState private var requestedNewest = false
    @ViewState private var gridPosition = ScrollPosition()
    @ViewState private var loadedGeneration: UUID?
    @ViewState private var loadedArchiveRevision: UInt64?
    @ViewState private var loadingMore = false
    @ViewState private var failedGeneration: UUID?
    @ViewState private var retry = 0
    @ViewState private var readToken = UUID()
    @ViewState private var detailPresentation = UUID()
    @ViewState private var feedback: ArchiveBrowserFeedback?
    private var copyNotice: String? {
        get { feedback?.message }
        nonmutating set { feedback = newValue.map(ArchiveBrowserFeedback.action) }
    }
    @ViewState private var copyID: UUID?
    @ViewState private var textCopyTask: Task<Void, Never>?
    private struct ActionTarget {
        let entry: ScreenshotArchiveEntry
        let generation: UUID
        let presentation: UUID
        let selectedID: UUID?
        let inline: Bool
    }
    @ViewState private var recoveryTarget: ActionTarget?
    @ViewState private var restoring = false
    @ViewState private var restorationRetry = 0
    @ViewState private var exportTarget: ActionTarget?
    private var deleting: Bool { navigation.deleting }
    private var deletionFailures: Set<UUID> { navigation.deletionFailures }
    @ViewState private var openingOriginal = false
    @ViewState private var exporting: ArchiveImageExport?
    @ViewState private var showExport = false
    @Environment(\.displayScale) private var displayScale

    private var currentSnapshot: Bool { loadedGeneration == navigation.queryGeneration }
    private var currentFailure: Bool { failedGeneration == navigation.queryGeneration }

    private var headerHeight: CGFloat { readOnly ? 36 : layout.headerHeight }

    var body: some View {
        GeometryReader { viewport in
            // Batch controls and notices reduce the scroll clip, never the
            // tile size. Entering selection must not move the user's target.
            browser(gridHeight: max(0, viewport.size.height - headerHeight - 10))
        }
        // A save panel or recovery confirmation outlives hover and lazy cell reuse.
        .fileExporter(isPresented: $showExport, item: exporting,
                      defaultFilename: exportTarget.map { "截图 \($0.entry.record.sequence)" }) { result in
            defer { exporting = nil; exportTarget = nil }
            guard let target = exportTarget, isCurrent(target) else { return }
            switch result {
            case .success: copyNotice = "已导出图片"
            case .failure: copyNotice = "导出失败，请检查原图和保存位置。"
            }
        } onCancellation: { exporting = nil; exportTarget = nil }
        .confirmationDialog("核对后重新附加", isPresented: Binding(
            get: { recoveryTarget != nil }, set: { if !$0 { recoveryTarget = nil } }
        ), presenting: recoveryTarget) { target in
            Button("已核对，允许再次附加") { restore(target, confirmedRecovery: true) }
            Button("取消", role: .cancel) {}
        } message: { target in
            Text("截图 \(target.entry.record.sequence) · 先检查原草稿，避免重复。确认后回到目标草稿，点托盘里的原图附加。")
        }
    }

    private func browser(gridHeight: CGFloat) -> some View {
        VStack(spacing: 10) {
            if currentSnapshot, let entry = selectedEntry {
                detailHeader(entry)
            } else {
                archiveToolbar
            }
            Group {
                if currentFailure && !currentSnapshot {
                    ContentUnavailableView {
                        Label("暂时无法读取截图仓库", systemImage: "photo.badge.exclamationmark")
                    } actions: { Button("重新读取") { retry += 1 } }
                } else if currentSnapshot {
                    if entries.isEmpty && selectedEntry == nil {
                        ContentUnavailableView(navigation.query.isEmpty ? "还没有截图" : "没有匹配的截图", systemImage: "photo.stack")
                    } else {
                        GeometryReader { geometry in
                            let layout = ScreenshotArchiveLayout(width: geometry.size.width, showingDetail: selectedEntry != nil)
                            library(layout: layout, height: gridHeight)
                                .frame(width: layout.libraryWidth, height: geometry.size.height)
                                .opacity(layout.showsLibrary ? 1 : 0)
                                .disabled(!layout.showsLibrary)
                                .allowsHitTesting(layout.showsLibrary)
                                .accessibilityHidden(!layout.showsLibrary)
                                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                                .overlay(alignment: .trailing) {
                                    if let entry = selectedEntry {
                                        HStack(spacing: ScreenshotArchiveLayout.paneSpacing) {
                                            if layout.showsDivider {
                                                Divider().frame(width: ScreenshotArchiveLayout.dividerWidth)
                                            }
                                            detail(entry).frame(width: layout.detailWidth, height: geometry.size.height)
                                        }
                                    }
                                }
                        }
                    }
                } else {
                    ProgressView(navigation.query.isEmpty ? "正在读取截图…" : "正在搜索截图…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("screenshot-archive-query-loading")
                }
            }
            if confirmingDelete {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("删除选中的 \(pendingDelete.count) 张截图？").fontWeight(.medium)
                        Text("外部原件和已发送的附件不受影响。").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("取消", action: cancelDelete).keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("screenshot-delete-cancel")
                    Button("删除 \(pendingDelete.count) 张", role: .destructive) {
                        defer { cancelDelete() }
                        guard pendingGeneration == navigation.queryGeneration else { return }
                        delete(pendingDelete)
                    }.accessibilityIdentifier("screenshot-delete-confirm")
                }.padding(10).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
            } else if showingSelectionControls { selectionToolbar }
            if !deletionFailures.isEmpty {
                Text("还有 \(deletionFailures.count) 张截图未能删除。点垃圾桶只重试删除这些截图。")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("screenshot-archive-deletion-notice")
            } else if let copyNotice {
                Text(copyNotice).font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("screenshot-archive-copy-notice")
            }
            if currentFailure && currentSnapshot {
                HStack {
                    Text("暂时无法更新截图，已保留当前浏览位置。").font(.caption).foregroundStyle(.secondary)
                    Button("重试") { retry += 1 }
                }
            }
        }
        .task(id: LoadKey(generation: navigation.queryGeneration, revision: module.archiveRevision, retry: retry, deleting: deleting)) {
            // The deletion owns the next coherent read. An intermediate read
            // can temporarily hide a row whose move is about to roll back.
            if !deleting { await reload() }
        }
        .task(id: navigation.selectedID) { await refreshDetail() }
        .onChange(of: hasNewCaptures && navigation.followsArrivals) { _, ready in
            if ready { retry += 1 }
        }
        .onChange(of: navigation.selection.ids) { _, ids in
            cancelDelete()
            if navigation.selectedID == nil { navigation.deletionFailures.formIntersection(ids) }
        }
        .onChange(of: navigation.queryGeneration) { _, _ in
            cancelTextCopy()
            cancelDelete()
            requestedNewest = false
            copyNotice = nil
            recoveryTarget = nil
        }
        .onChange(of: navigation.selectedID) { _, _ in
            cancelTextCopy()
            cancelDelete()
            copyNotice = nil
            recoveryTarget = nil
            detailPresentation = UUID()
            zoomOffset = nil
        }
        .onDisappear {
            cancelTextCopy()
            detailPresentation = UUID()
        }
    }

    @Environment(\.workbenchLayout) private var layout
    private var compact: Bool { layout.compact }
    @ViewState private var pendingDelete: [AssetRecord] = []
    @ViewState private var pendingGeneration: UUID?
    @ViewState private var confirmingDelete = false
    @ViewState private var zoomOffset: CGSize?
    @GestureState private var pan = CGSize.zero

    private func cancelDelete() {
        confirmingDelete = false
        pendingDelete = []
        pendingGeneration = nil
    }

    private func requestDelete(_ records: [AssetRecord]) {
        guard currentSnapshot, !deleting, !records.isEmpty else { return }
        cancelTextCopy()
        pendingDelete = records
        pendingGeneration = navigation.queryGeneration
        confirmingDelete = true
    }

    private var showingSelectionControls: Bool {
        navigation.selectedID == nil && (navigation.selecting || !navigation.selection.ids.isEmpty || !navigation.parked.isEmpty)
    }

    private var archiveToolbar: some View {
        @Bindable var navigation = navigation
        return HStack(spacing: 10) {
            if !readOnly {
                Text("截图").font(.system(size: 23, weight: .semibold)).fixedSize().accessibilityAddTraits(.isHeader)
                if currentSnapshot && !(compact && hasNewCaptures) {
                    Text(hasOlder ? "\(entries.count)+ 张" : "\(entries.count) 张")
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 7) {
                LibrarySearchGlyph()
                LibrarySearchField(text: $navigation.query, prompt: "搜索截图", identifier: "screenshot-archive-search")
                if !navigation.query.isEmpty {
                    Button { navigation.query = "" } label: {
                        LibraryClearGlyph()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除截图搜索")
                    .accessibilityIdentifier("screenshot-archive-clear-search")
                }
            }
            .padding(.leading, 10).padding(.trailing, 4)
            .frame(minHeight: 32)
            .modifier(LibrarySearchChrome())
            .frame(maxWidth: layout.searchWidth)
            Picker("显示方式", selection: $navigation.listMode) {
                Image(systemName: "square.grid.2x2").accessibilityLabel("网格").tag(false)
                Image(systemName: "list.bullet").accessibilityLabel("列表").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 70)
                .accessibilityIdentifier("screenshot-archive-presentation")
            if currentSnapshot && hasNewCaptures {
                Button {
                    // Keep the old anchor until the new snapshot is readable.
                    requestedNewest = true
                    retry += 1
                } label: {
                    Label("查看新截图", systemImage: "arrow.up.to.line")
                }
                .controlSize(.small)
                .accessibilityIdentifier("screenshot-archive-new-captures")
            }
            if showingSelectionControls {
                Button("完成") { navigation.finishSelection() }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                    .accessibilityLabel("取消选择")
                    .accessibilityHint("清除所有选择并退出多选，保留搜索条件")
                    .accessibilityIdentifier("screenshot-archive-selection-done")
                    .disabled(deleting || confirmingDelete)
            } else {
                Button("选择") {
                    guard currentSnapshot else { return }
                    if let selected = navigation.selectedID { navigation.selection.ids.insert(selected) }
                    navigation.selectedID = nil
                    navigation.selecting = true
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
                .disabled(!currentSnapshot || entries.isEmpty)
                .accessibilityIdentifier("screenshot-archive-select")
            }
        }
        .frame(height: headerHeight)
    }

    // A retry owns only failed IDs that are still selected, even after Select All.
    private var batchDeletionIDs: Set<UUID> {
        let selected = navigation.selection.ids
        return deletionFailures.isEmpty ? selected : selected.intersection(deletionFailures)
    }

    private var selectionToolbar: some View {
        let count = navigation.selection.ids.count
        let targets = batchDeletionIDs
        let generation = navigation.queryGeneration
        return HStack(spacing: 10) {
            Text("已选 \(count) 项")
                .font(.subheadline.weight(.medium).monospacedDigit())
                .lineLimit(1)
            Spacer(minLength: 0)
            if !navigation.parked.isEmpty {
                if !navigation.query.isEmpty {
                    Button("另选 \(navigation.parked.count) · 查看全部") { navigation.query = "" }
                } else {
                    Text("另有 \(navigation.parked.count) 项未载入").font(.caption).foregroundStyle(.secondary)
                }
            }
            Button("全选已载入") {
                guard currentSnapshot else { return }
                navigation.selection.ids = Set(gridSnapshot.orderedIDs)
            }
            .disabled(!currentSnapshot || entries.isEmpty)
            .accessibilityIdentifier("screenshot-archive-select-all")
            if !readOnly {
                Button(role: .destructive) {
                    guard generation == navigation.queryGeneration, navigation.selectedID == nil,
                          targets == batchDeletionIDs else { return }
                    requestDelete(entries.filter { targets.contains($0.id) }.map(\.record))
                } label: {
                    Label(deletionFailures.isEmpty ? "删除" : "重试", systemImage: "trash")
                        .fixedSize().frame(minHeight: 24)
                        .contentShape(Rectangle())
                }
                .disabled(targets.isEmpty || deleting || !currentSnapshot)
                .accessibilityLabel(deleting ? "正在删除" : "删除所选截图")
                .accessibilityHint(deletionFailures.isEmpty ? "删除所选的 \(count) 张截图" : "只重试删除失败的 \(targets.count) 张截图")
                .help(deletionFailures.isEmpty ? "删除所选截图。外部原件和已发送的附件不受影响。" : "只重试删除失败的 \(targets.count) 张截图")
                .accessibilityIdentifier("screenshot-archive-delete-selected")
            }
        }
        // Compact batch actions use the system label color rather than a
        // small accent-blue label on the blue-tinted dark control fill.
        // Keep native buttons, focus, enabled states and the destructive role.
        .buttonStyle(.bordered)
        .tint(.primary)
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("screenshot-archive-selection-actions")
    }

    private struct LoadKey: Equatable {
        let generation: UUID
        let revision: UInt64
        let retry: Int
        let deleting: Bool
    }

    private func reload() async {
        let token = UUID()
        let generation = navigation.queryGeneration
        let query = navigation.query
        let sourceRevision = module.archiveRevision
        readToken = token
        failedGeneration = nil
        do {
            // Keep typing responsive, and cancel an obsolete database query.
            if !query.isEmpty && !currentSnapshot { try await Task.sleep(for: .milliseconds(160)) }
            guard generation == navigation.queryGeneration, readToken == token else { return }
            var refreshed: [ScreenshotArchiveEntry] = []
            var last: ScreenshotArchiveBatch?
            let explicit = requestedNewest && currentSnapshot
            let previous = navigation.throughSequence
            let pinned = !explicit && !navigation.followsArrivals
            var ceiling = pinned ? previous : nil
            // Explicitly jumping to the newest captures can push a selection
            // beyond the last loaded page. Keep reading through its old range.
            let retained = explicit ? entries.last { navigation.selection.ids.contains($0.id) } : nil
            var needsSelectionPage = false
            repeat {
                let page = try await module.archiveBatch(query: HistoryQuery(text: query), offset: refreshed.count,
                    throughSequence: ceiling, session: session)
                try Task.checkCancellation()
                guard readToken == token, generation == navigation.queryGeneration else { return }
                refreshed.append(contentsOf: page.entries)
                ceiling = page.throughSequence
                last = page
                if let retained, let tail = page.entries.last {
                    needsSelectionPage = tail.date > retained.date
                        || (tail.date == retained.date && tail.record.sequence > retained.record.sequence)
                }
            } while last?.hasOlder == true && (refreshed.count < navigation.loadedCount || needsSelectionPage)

            // The user can scroll, select or start a drag while the database
            // is reading. In that case re-read using the retained ceiling.
            if !pinned, !explicit, let previous, previous != ceiling, !navigation.followsArrivals {
                retry += 1
                return
            }
            // A pinned archive can receive a new-captures notice while the
            // reader has scrolled away from the selected image. Publishing
            // an identical grid and detail again can bring that image back
            // into view. Compare the complete rows, including attachment
            // status. A detail outside this page still needs a fresh read.
            if currentSnapshot, !explicit, !refreshed.isEmpty, refreshed == entries,
               selectedEntry?.id == navigation.selectedID,
               selectedEntry.map({ refreshed.contains($0) }) ?? true {
                if navigation.throughSequence != ceiling { navigation.throughSequence = ceiling }
                if let last {
                    if !last.hasOlder && feedback == .pageFailure { feedback = nil }
                    if hasOlder != last.hasOlder { hasOlder = last.hasOlder }
                    if hasNewCaptures != last.hasNewCaptures { hasNewCaptures = last.hasNewCaptures }
                    // A pending read can be unrelated to new captures. A
                    // coherent no-arrival result must not leave the latest
                    // archive pinned solely because the user returned.
                    if !last.hasNewCaptures && sourceRevision == module.archiveRevision {
                        navigation.clearReturnedDetailProtection()
                    }
                }
                loadedArchiveRevision = sourceRevision
                return
            }
            if explicit || (!pinned && entries.first?.id != refreshed.first?.id) {
                navigation.scrollID = nil
                navigation.atNewest = true
                // Replace the old row anchor in the same transaction as
                // the new first page. A delayed scroll can undo the first
                // gesture after a burst of arrivals.
                gridPosition.scrollTo(y: 0)
            }
            requestedNewest = false
            if refreshed.isEmpty {
                navigation.atNewest = true
                if query.isEmpty { navigation.selecting = false }
                navigation.scrollID = nil
            }
            if !currentSnapshot { selectedEntry = nil }
            if let anchor = navigation.scrollID, !refreshed.contains(where: { $0.id == anchor }),
               let index = gridSnapshot.index(of: anchor), !refreshed.isEmpty {
                navigation.scrollID = refreshed[min(index, refreshed.count - 1)].id
            }
            gridSnapshot = ScreenshotArchiveGridSnapshot(refreshed)
            navigation.loadedCount = max(navigation.loadedCount, refreshed.count)
            navigation.throughSequence = ceiling
            navigation.reconcile(Set(gridSnapshot.orderedIDs), hasOlder: last?.hasOlder ?? false)
            hasOlder = last?.hasOlder ?? false
            if !hasOlder && feedback == .pageFailure { feedback = nil }
            hasNewCaptures = last?.hasNewCaptures ?? false
            if explicit || (last?.hasNewCaptures == false && sourceRevision == module.archiveRevision) {
                navigation.clearReturnedDetailProtection()
            }
            failedGeneration = nil
            loadedGeneration = generation
            loadedArchiveRevision = sourceRevision
            await refreshDetail()
        } catch {
            if !Task.isCancelled && readToken == token && generation == navigation.queryGeneration {
                failedGeneration = generation
            }
        }
    }

    private func refreshDetail() async {
        let selected = navigation.selectedID
        guard let selected else { selectedEntry = nil; return }
        guard currentSnapshot else { return }
        let generation = navigation.queryGeneration
        if let current = entries.first(where: { $0.id == selected }) { selectedEntry = current; return }
        do {
            // The detail is keyed by record identity, independently of the
            // loaded list. New arrivals cannot dismiss the image being read.
            let current = try await module.archiveEntry(id: selected, session: session)
            guard !Task.isCancelled, generation == navigation.queryGeneration,
                  navigation.selectedID == selected else { return }
            selectedEntry = current
            if current == nil { navigation.selectedID = nil; navigation.selection.ids.remove(selected) }
        } catch { /* Preserve a still-open detail during a transient read failure. */ }
    }

    private func loadMore() async {
        guard currentSnapshot, hasOlder, !loadingMore, !deleting else { return }
        loadingMore = true
        defer { loadingMore = false }
        let token = readToken
        let generation = navigation.queryGeneration
        let query = navigation.query
        do {
            let next = try await module.archiveBatch(query: HistoryQuery(text: query), offset: entries.count,
                throughSequence: navigation.throughSequence, session: session)
            guard !Task.isCancelled, token == readToken, generation == navigation.queryGeneration else { return }
            gridSnapshot.append(next.entries)
            navigation.loadedCount = entries.count
            if !navigation.parked.isEmpty || !navigation.selection.ids.isEmpty || navigation.selection.anchor != nil {
                navigation.reconcile(Set(gridSnapshot.orderedIDs), hasOlder: next.hasOlder)
            }
            feedback = feedback?.afterPageSuccess
            hasOlder = next.hasOlder
            hasNewCaptures = next.hasNewCaptures
        } catch {
            if !Task.isCancelled, token == readToken, generation == navigation.queryGeneration {
                feedback = .pageFailure
            }
        }
    }

    private struct LibraryPresentation: Equatable {
        let selectedID: UUID?
        let columns: Int
        let visible: Bool
    }

    private func library(layout: ScreenshotArchiveLayout, height: CGFloat) -> some View {
        let minimumColumnWidth: CGFloat = layout.libraryWidth >= 588 ? 169 : 140
        let columnSpacing: CGFloat = 16
        let padding: CGFloat = 4
        let presentation = LibraryPresentation(selectedID: selectedEntry?.id,
            columns: navigation.listMode ? 1 : max(1, Int((layout.libraryWidth - padding * 2 + columnSpacing)
                / (minimumColumnWidth + columnSpacing))), visible: layout.showsLibrary)
        let available = layout.libraryWidth - 2 * padding - CGFloat(presentation.columns - 1) * columnSpacing
        // On short windows leave room for the date heading, row gap and
        // two captions. Preserve the image aspect ratio inside that box.
        let twoRows = floor((height - 100) / 2)
        let natural = floor(available / CGFloat(presentation.columns) * 0.625)
        let previewHeight = max(88, min(180, natural, twoRows))
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: navigation.listMode ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: minimumColumnWidth), spacing: columnSpacing)], alignment: .leading, spacing: 14) {
                    ForEach(gridSnapshot.sections()) { section in
                        Section {
                            ForEach(section.entries) { entry in
                                captureButton(entry, previewHeight: previewHeight, visible: layout.showsLibrary)
                            }
                        } header: {
                            Text(section.title()).font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary).padding(.top, 8).padding(.bottom, 1)
                        }
                    }
                }.scrollTargetLayout()
                .dragContainer(for: ArchiveImageExport.self) { ids in
                    guard currentSnapshot, !deleting else { return [ArchiveImageExport]() }
                    let selected = ArchiveSelection.dragItems(ids, in: entries)
                    return ArchiveImageExport.group(selected.map(\.record.image), module: module, session: session)
                }
                .dragContainerSelection(currentSnapshot ? navigation.selection.dragIDs(in: gridSnapshot.orderedIDs) : [])
                .onDragSessionUpdated { drag in
                    switch drag.phase {
                    case .initial, .active:
                        if !navigation.dragging { navigation.dragging = true }
                    case .ended: navigation.dragging = false
                    default: break
                    }
                }
                .onDisappear { navigation.dragging = false }
                if hasOlder {
                    Button("载入更早截图") { Task { await loadMore() } }
                        .disabled(loadingMore).frame(maxWidth: .infinity)
                        .onAppear { Task { await loadMore() } }
                }
            }
            // Anchor the lazy grid itself at document zero. An outer top
            // inset makes AppKit preserve that inset as a scroll offset
            // when a short first page grows beyond the viewport. The day
            // header already supplies the spacing above the first row.
            .padding([.horizontal, .bottom], padding)
        }
        .scrollPosition($gridPosition)
        .scrollIndicators(.never)
        // A retained ID is a bookmark for a *new* grid or a column reflow.
        // Feeding it back as a live .top scroll position snaps partial rows
        // to a whole-row boundary when the notification or snapshots change.
        .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { visible in
            guard layout.showsLibrary, !visible.isEmpty else { return }
            if let first = gridSnapshot.firstVisible(in: visible), navigation.scrollID != first {
                navigation.scrollID = first
            }
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y <= geometry.contentInsets.top + 1
        } action: { _, atNewest in
            if layout.showsLibrary { navigation.archiveTopChanged(atNewest) }
        }
        .onScrollPhaseChange { _, phase in
            if layout.showsLibrary && phase == .interacting { navigation.archiveScrollInteracting() }
        }
        .accessibilityIdentifier("screenshot-archive-grid")
        .onChange(of: presentation, initial: true) { previous, current in
            // Opening the detail changes the grid's column count. Its former
            // top-row anchor can then put the clicked image outside the clip.
            // Reveal it once after reflow, and restore the retained identity
            // when returning from detail or Settings. Ordinary scrolling and
            // archive refreshes do not create another reveal request.
            // A restored selection arrives before its detail and final grid
            // width. Don't enqueue a second reveal for the provisional grid.
            let detail = current.selectedID ?? previous.selectedID
            guard current.visible, current.selectedID == navigation.selectedID,
                  let target = detail ?? (navigation.atNewest ? nil : navigation.scrollID) else { return }
            // Let the native scroll position relinquish this request on
            // the first user gesture. No delayed proxy command survives it.
            guard gridSnapshot.index(of: target) != nil else { return }
            gridPosition.scrollTo(id: target, anchor: detail == nil ? .top : nil)
        }
    }

    private func captureButton(_ entry: ScreenshotArchiveEntry, previewHeight: CGFloat, visible: Bool) -> some View {
        Button {
            select(entry, flags: ArchiveSelectionInput.currentModifiers())
        } label: {
            let layout = navigation.listMode
                ? AnyLayout(HStackLayout(spacing: 16))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            layout {
                ArchiveImage(module: module, session: session, entry: entry, pixels: 480, thumbnail: true,
                    selected: navigation.selection.ids.contains(entry.id))
                    .frame(width: navigation.listMode ? 92 : nil, height: navigation.listMode ? 60 : previewHeight)
                    .padding(.bottom, 2)
                    .overlay(alignment: .topTrailing) {
                        if navigation.selecting {
                            let checked = navigation.selection.ids.contains(entry.id)
                            Image(systemName: checked ? "circle.fill" : "circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                                .background(.regularMaterial, in: Circle())
                                .overlay {
                                    if checked {
                                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .padding(8)
                        }
                    }
                if navigation.listMode {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("截图 \(entry.record.sequence)").font(.body).foregroundStyle(.primary)
                        Text("\(entry.record.image.pixelWidth) × \(entry.record.image.pixelHeight)").monospacedDigit()
                    }.layoutPriority(1)
                }
                let time = Text(entry.date.formatted(date: .omitted, time: navigation.listMode ? .standard : .shortened))
                    .monospacedDigit().fontWeight(.medium).foregroundStyle(.primary)
                let status = Group {
                    if let notice = entry.attachment {
                        Text(notice)
                    }
                }
                if navigation.listMode {
                    // Keep one trailing time column even with mixed sequence
                    // lengths. An attachment never shifts another row's time.
                    VStack(alignment: .trailing, spacing: 5) {
                        time
                        status.fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 3)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            time
                            Spacer(minLength: 0)
                            status
                        }.fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 3) {
                            time
                            status.fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.horizontal, 3)
                }
            }
            .foregroundStyle(.secondary).font(.caption).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(containerItemID: entry.id)
        .help(navigation.selecting
            ? (navigation.selection.ids.contains(entry.id) ? "取消选择" : "选择截图")
            : "查看大图 · \(entry.date.formatted(date: .complete, time: .standard))")
        .accessibilityAddTraits(navigation.selection.ids.contains(entry.id) ? .isSelected : [])
        .accessibilityLabel("截图 \(entry.record.sequence)，\(entry.date.formatted())\(entry.attachment.map { "，" + $0 } ?? "")")
        .accessibilityIdentifier("archive-capture-\(entry.id.uuidString)")
        .accessibilityAction { select(entry, flags: []) }
        .modifier(ArchiveTileTools(listMode: navigation.listMode,
            enabled: visible && !showingSelectionControls && !navigation.dragging &&
                !confirmingDelete && !deleting) {
            let target = actionTarget(entry, inline: true)
            HStack(spacing: 0) {
                ArchiveTileButton(title: "复制原图", icon: "doc.on.doc", id: "copy", entry: entry) { copy(target) }
                if !readOnly {
                    ArchiveTileButton(title: "导出图片", icon: "square.and.arrow.up", id: "export", entry: entry) { export(target) }
                    restoreButton(target)
                }
            }
            .padding(2).background(.regularMaterial, in: Capsule())
        })
        .id(entry.id)
    }

    private func actionTarget(_ entry: ScreenshotArchiveEntry, inline: Bool = false) -> ActionTarget {
        ActionTarget(entry: entry, generation: navigation.queryGeneration, presentation: detailPresentation,
                     selectedID: navigation.selectedID, inline: inline)
    }

    private func isCurrent(_ target: ActionTarget) -> Bool {
        guard currentSnapshot, navigation.queryGeneration == target.generation,
              detailPresentation == target.presentation, module.archiveSession == session,
              !confirmingDelete, !deleting else { return false }
        let entry = target.entry
        guard target.inline else { return navigation.selectedID == entry.id }
        guard navigation.selectedID == target.selectedID, !showingSelectionControls, !navigation.dragging,
              let index = gridSnapshot.index(of: entry.id) else { return false }
        return entries[index].record.image == entry.record.image
    }

    private func copy(_ target: ActionTarget) {
        guard isCurrent(target) else { return }
        cancelTextCopy()
        let request = ArchiveCopyRequest(copyPasteboard ?? .general)
        copyID = request.id
        copyNotice = nil
        Task {
            let copied = await module.copyArchiveImage(target.entry.record.image, session: session, request: request)
            guard copyID == request.id, isCurrent(target) else { return }
            if copied { copyNotice = "已复制原图" }
            else if !request.superseded { copyNotice = "原图暂时不可用" }
        }
    }

    private func cancelTextCopy() {
        guard let task = textCopyTask else { return }
        task.cancel()
        textCopyTask = nil
        copyNotice = nil
    }

    private func copyText(_ target: ActionTarget) {
        guard isCurrent(target), selectedEntry?.record.image == target.entry.record.image else { return }
        cancelTextCopy()
        let request = ArchiveCopyRequest(copyPasteboard ?? .general)
        copyID = request.id
        copyNotice = "正在识别文字…"
        textCopyTask = Task {
            defer {
                if copyID == request.id { textCopyTask = nil }
            }
            let result: ScreenshotTextRecognition.Result
            if let original = await module.archiveOriginalData(target.entry.record.image, session: session),
               !Task.isCancelled, isCurrent(target) {
                result = await ScreenshotTextRecognition.shared.recognize(original)
            } else {
                result = .unavailable
            }
            guard !Task.isCancelled, copyID == request.id, isCurrent(target),
                  selectedEntry?.record.image == target.entry.record.image else {
                _ = request.commitText(nil)
                return
            }
            switch result {
            case .text(let text):
                let copied = request.commitText(text)
                copyNotice = copied ? "已复制图片中的文字" :
                    (request.superseded ? "剪贴板已更新，本次未复制。" : "未能复制文字，请重试。")
            case .noText:
                _ = request.commitText(nil)
                copyNotice = "没有识别到文字"
            case .unavailable:
                _ = request.commitText(nil)
                copyNotice = "暂时无法识别原图，请重试。"
            case .cancelled:
                _ = request.commitText(nil)
                copyNotice = nil
            }
        }
    }

    private func export(_ target: ActionTarget) {
        guard !readOnly, isCurrent(target), !showExport else { return }
        exporting = ArchiveImageExport.group([target.entry.record.image], module: module, session: session).first
        if exporting != nil { exportTarget = target; showExport = true }
        else { copyNotice = "原图暂时无法导出" }
    }

    private func restoreButton(_ target: ActionTarget) -> some View {
        ArchiveRestoreButton(module: module, session: session, entry: target.entry, inline: target.inline,
                             retry: restorationRetry) { requiresReview in
            guard isCurrent(target), !readOnly else { return }
            if target.inline && requiresReview { recoveryTarget = target }
            else { restore(target, confirmedRecovery: requiresReview) }
        }.disabled(restoring || !currentSnapshot || confirmingDelete || deleting)
    }

    private func restore(_ target: ActionTarget, confirmedRecovery: Bool) {
        guard !readOnly, !restoring, isCurrent(target) else { return }
        restoring = true
        Task {
            defer { restoring = false; restorationRetry += 1 }
            guard isCurrent(target) else { return }
            let current = target.inline ? gridSnapshot.index(of: target.entry.id).map { entries[$0] } : selectedEntry
            guard current?.record == target.entry.record else { return }
            let restored = await module.restoreArchiveImage(target.entry.record, session: session,
                                                            confirmedRecovery: confirmedRecovery)
            guard isCurrent(target) else { return }
            copyNotice = restored
                ? (confirmedRecovery ? "请回到目标草稿，点原图附加。" : "已恢复到托盘")
                : "未能恢复，请重新检查原图和截图状态。"
        }
    }

    private func select(_ entry: ScreenshotArchiveEntry, flags: NSEvent.ModifierFlags) {
        guard currentSnapshot, !deleting, gridSnapshot.index(of: entry.id) != nil else { return }
        let extending = flags.contains(.shift)
        let toggling = navigation.selecting || flags.contains(.command)
        navigation.selection.select(entry.id, in: gridSnapshot.orderedIDs, extending: extending, toggling: toggling)
        navigation.selectedID = extending || toggling ? nil : entry.id
    }

    /// The displayed selection is a snapshot of the user's intent. Only
    /// confirmed removals may disappear. A late result cannot overwrite a new
    /// query, close a different detail or clear an unrelated selection.
    private func delete(_ records: [AssetRecord]) {
        guard currentSnapshot, !readOnly, !deleting, !records.isEmpty, module.archiveSession == session else { return }
        let requested = Set(records.map(\.id))
        let allowed: Set<UUID>
        if let detailID = navigation.selectedID {
            guard selectedEntry?.id == detailID else { return }
            allowed = [detailID]
        } else {
            allowed = batchDeletionIDs
        }
        guard requested == allowed else { return }
        let generation = navigation.queryGeneration
        readToken = UUID()
        navigation.deleting = true
        copyNotice = nil
        navigation.deletionFailures = []
        Task { @MainActor in
            // A newly mounted page also waits for the accepted move before
            // reading. Ending the operation invalidates that page's load key.
            defer { navigation.deleting = false }
            let applyCommitted: @MainActor @Sendable (Set<UUID>) -> Void = { removed in
                guard module.archiveSession == session, !removed.isEmpty else { return }
                readToken = UUID()
                navigation.forget(removed)
                if let id = selectedEntry?.id, removed.contains(id) { selectedEntry = nil }
                if generation == navigation.queryGeneration {
                    let anchor = navigation.scrollID
                    let next = gridSnapshot.removeCommitted(removed, anchor: anchor)
                    if next != anchor { navigation.scrollID = next }
                }
            }
            let removed = await module.deleteArchiveImages(records, session: session,
                beforeDragWait: applyCommitted)
            guard module.archiveSession == session else { return }
            applyCommitted(removed)
            guard generation == navigation.queryGeneration else { return }
            let unsuccessful = requested.subtracting(removed)
            if !unsuccessful.isEmpty {
                // Rollback restores the record but advances its revision to
                // fence old clicks. Refresh both the grid and the detail before
                // offering retry, even when a user clicks it immediately.
                await reload()
                guard module.archiveSession == session, generation == navigation.queryGeneration else { return }
            }
            var current = navigation.selection.ids
            if let detail = navigation.selectedID { current.insert(detail) }
            navigation.deletionFailures = unsuccessful.intersection(current)
            if current.isEmpty && !removed.isEmpty { navigation.selecting = !navigation.parked.isEmpty }
        }
    }

    private func isCurrentDetail(_ id: UUID, presentation: UUID) -> Bool {
        currentSnapshot && navigation.selectedID == id && detailPresentation == presentation && module.archiveSession == session
    }

    private func detailHeader(_ entry: ScreenshotArchiveEntry) -> some View {
        HStack(spacing: 8) {
            Button {
                guard !confirmingDelete else { cancelDelete(); return }
                guard navigation.selectedID == entry.id else { return }
                navigation.returnFromDetail(entry.id, arrivalsMayBePending:
                    hasNewCaptures || loadedArchiveRevision != module.archiveRevision)
            } label: {
                Label("返回截图仓库", systemImage: "chevron.left").archiveGlyph()
            }
            .keyboardShortcut(.cancelAction)
            .help("返回截图仓库")
            .accessibilityIdentifier("screenshot-library-back")
            Text("截图 \(entry.record.sequence)")
                .font(.system(size: readOnly ? 15 : 20, weight: .semibold))
                .lineLimit(1).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("screenshot-detail-title-" + entry.id.uuidString)
            Spacer(minLength: 2)
            if hasNewCaptures {
                Button("查看新截图") {
                    navigation.selectedID = nil
                    navigation.finishSelection()
                    requestedNewest = true
                    retry += 1
                }.font(.caption).foregroundStyle(Color.accentColor)
                    .accessibilityIdentifier("screenshot-archive-new-captures")
            }
            Group {
                Button {
                    guard currentSnapshot, navigation.selectedID == entry.id else { return }
                    navigation.selection.ids.insert(entry.id)
                    navigation.selectedID = nil
                    navigation.selecting = true
                } label: {
                    Label("选择", systemImage: "checkmark.circle").archiveGlyph()
                }
                .help("选中这张截图，返回列表继续选择")
                .accessibilityIdentifier("screenshot-archive-select")
                if !readOnly {
                    Button {
                        guard currentSnapshot, navigation.selectedID == entry.id else { return }
                        openingOriginal = true
                        let presentation = detailPresentation
                        Task {
                            defer { openingOriginal = false }
                            let original = await module.archiveOriginalURL(entry.record.image, session: session)
                            guard isCurrentDetail(entry.id, presentation: presentation) else { return }
                            let opened = original.map { NSWorkspace.shared.open($0) } ?? false
                            if !opened { copyNotice = "原图暂时无法打开" }
                        }
                    } label: { Label("查看原图", systemImage: "arrow.up.right.square").archiveGlyph() }
                    .disabled(openingOriginal)
                    .help("在系统应用中查看完整分辨率原图")
                    .accessibilityIdentifier("screenshot-library-open-original")
                }
                Button { copy(actionTarget(entry)) } label: { Label("复制", systemImage: "doc.on.doc").archiveGlyph() }
                .accessibilityIdentifier("screenshot-library-copy").help("复制原图")
                Button {
                    if textCopyTask != nil {
                        cancelTextCopy()
                        copyNotice = "已取消文字识别"
                    } else { copyText(actionTarget(entry)) }
                } label: {
                    Label(textCopyTask == nil ? "复制图片中的文字" : "取消文字识别",
                          systemImage: textCopyTask == nil ? "text.viewfinder" : "xmark.circle").archiveGlyph()
                }
                .accessibilityIdentifier("screenshot-library-copy-text")
                .help(textCopyTask == nil ? "在本机识别并复制图片中的文字" : "取消本次文字识别")
                if !readOnly {
                    Button { export(actionTarget(entry)) } label: {
                        Label("导出图片", systemImage: "square.and.arrow.up").archiveGlyph()
                    }
                    .help("导出图片")
                    .accessibilityIdentifier("screenshot-library-export")
                    Divider().frame(height: 18).padding(.horizontal, 3)
                    Button(role: .destructive) {
                        guard navigation.selectedID == entry.id else { return }
                        requestDelete([entry.record])
                    } label: {
                        Label("删除截图", systemImage: "trash").archiveGlyph().foregroundStyle(.secondary)
                    }
                    .help("删除这张截图。外部原件和已发送的附件不受影响。")
                    .accessibilityIdentifier("screenshot-library-delete")
                }
            }.disabled(deleting || confirmingDelete)
        }
        .labelStyle(.iconOnly).buttonStyle(.plain)
        .frame(height: headerHeight)
    }

    private func detailFooter(_ entry: ScreenshotArchiveEntry) -> some View {
        let index = gridSnapshot.index(of: entry.id)
        let image = entry.record.image
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.date.formatted(date: .abbreviated, time: .standard)).monospacedDigit()
                Text(["\(image.pixelWidth) × \(image.pixelHeight) px",
                      ByteCountFormatter.string(fromByteCount: image.byteCount, countStyle: .file),
                      entry.attachment].compactMap { $0 }.joined(separator: " · "))
                    .lineLimit(1).foregroundStyle(.secondary)
            }.font(.caption)
            Spacer(minLength: 2)
            if let index {
                Button { step(from: entry, by: -1) } label: {
                    Image(systemName: "chevron.left").archiveGlyph()
                }.keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(index == 0)
                    .help("上一张").accessibilityLabel("上一张")
                    .accessibilityIdentifier("screenshot-library-previous")
                Text("\(index + 1) / \(entries.count)\(hasOlder ? "+" : "")")
                    .monospacedDigit().foregroundStyle(.secondary)
                Button { step(from: entry, by: 1) } label: {
                    Image(systemName: "chevron.right").archiveGlyph()
                }.keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(index + 1 == entries.count && !hasOlder)
                    .help("下一张").accessibilityLabel("下一张")
                    .accessibilityIdentifier("screenshot-library-next")
            }
        }.buttonStyle(.plain).disabled(loadingMore || confirmingDelete || deleting)
    }

    private func step(from entry: ScreenshotArchiveEntry, by distance: Int) {
        let token = detailPresentation
        Task {
            guard isCurrentDetail(entry.id, presentation: token), !confirmingDelete, !deleting,
                  let index = gridSnapshot.index(of: entry.id) else { return }
            if index + distance == entries.count && hasOlder { await loadMore() }
            guard isCurrentDetail(entry.id, presentation: token), !confirmingDelete, !deleting,
                  let current = gridSnapshot.index(of: entry.id),
                  entries.indices.contains(current + distance) else { return }
            select(entries[current + distance], flags: [])
        }
    }

    private func detail(_ entry: ScreenshotArchiveEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { preview in
                let size = preview.size
                let geometry = ScreenshotArchivePreview(for: entry.record.image, in: size)
                let magnification = ScreenshotArchivePreview.magnification
                let photo = ArchiveImage(module: module, session: session, entry: entry,
                    pixels: ScreenshotArchivePreview.pixels(for: entry.record.image, in: size, displayScale: displayScale * (zoomOffset == nil ? 1 : magnification)))
                    .frame(width: size.width, height: size.height)
                if let offset = zoomOffset {
                    photo.scaleEffect(magnification)
                        .offset(geometry.offset(offset, translatedBy: pan))
                        .clipped().contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 3)
                            .updating($pan) { value, state, _ in state = value.translation }
                            .onEnded { value in zoomOffset = geometry.offset(offset, translatedBy: value.translation) })
                        .onTapGesture { zoomOffset = nil }
                        .accessibilityAction(named: "还原大小") { zoomOffset = nil }
                } else {
                    photo.contentShape(Rectangle())
                        .onTapGesture { point in
                            zoomOffset = geometry.zoomOffset(at: point)
                        }
                        .accessibilityAction(named: "放大") { zoomOffset = .zero }
                        .onDrag {
                            guard currentSnapshot, !deleting, navigation.selectedID == entry.id else { return NSItemProvider() }
                            return module.archiveDragProvider(entry.record.image, session: session)
                        }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("screenshot-library-preview")
            detailFooter(entry)
            if !readOnly { restoreButton(actionTarget(entry)) }
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The preview and its actions are sibling controls. Only the preview selects
/// or starts a drag. Revealing an action never changes the scroll geometry.
@MainActor private struct ArchiveTileTools<Actions: View>: ViewModifier {
    let listMode: Bool
    let enabled: Bool
    @ViewBuilder var actions: () -> Actions
    @ViewState private var hovered = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityEnabled) private var accessibilityEnabled

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topLeading) {
                if enabled && (hovered || focused || accessibilityEnabled) {
                    actions().padding(listMode ? 4 : 7)
                }
            }
            .focused($focused)
            .onHover { hovered = $0 }
    }
}

@MainActor private struct ArchiveTileButton: View {
    let title: String
    let icon: String
    let id: String
    let entry: ScreenshotArchiveEntry
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(title)
        .accessibilityLabel("\(title)，截图 \(entry.record.sequence)")
        .accessibilityIdentifier("screenshot-inline-\(id)-\(entry.id.uuidString)")
    }
}

@MainActor private struct ArchiveRestoreButton: View {
    let module: TrayModule
    let session: UUID
    let entry: ScreenshotArchiveEntry
    let inline: Bool
    let retry: Int
    let action: (Bool) -> Void

    private struct RestorationKey: Equatable {
        let id: UUID
        let revision: Int64
        let operation: UUID?
        let duration: TimeInterval?
        let retry: Int
    }
    @ViewState private var restoration: (key: RestorationKey, title: String)?
    @ViewState private var sourceFailure: (key: RestorationKey, message: String)?
    @ViewState private var clockChanges = 0

    var body: some View {
        let key = RestorationKey(id: entry.id, revision: entry.record.visibilityRevision,
            operation: entry.record.activeOperationID, duration: module.screenshotDisplaySeconds, retry: retry + clockChanges)
        VStack(alignment: .leading, spacing: 8) {
            if let failure = sourceFailure, failure.key == key {
                if inline {
                    ArchiveTileButton(title: failure.message + " 重新检查原图", icon: "arrow.clockwise",
                                      id: "check-original", entry: entry) { clockChanges += 1 }
                } else {
                    Text(failure.message).font(.caption).foregroundStyle(.secondary)
                    Button("重新检查原图") { clockChanges += 1 }
                        .accessibilityIdentifier("screenshot-library-check-original")
                }
            } else if let offer = restoration, offer.key == key {
                let requiresReview = offer.title == "核对后重新附加"
                if inline {
                    ArchiveTileButton(title: offer.title, icon: "tray.and.arrow.down", id: "restore", entry: entry) {
                        guard restoration?.key == key else { return }
                        action(requiresReview)
                    }
                } else {
                    if requiresReview {
                        Text("先检查原草稿，避免重复。确认后回到目标草稿，点托盘里的原图附加。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(requiresReview ? "已核对，允许再次附加" : offer.title) {
                        guard restoration?.key == key else { return }
                        action(requiresReview)
                    }
                    .accessibilityIdentifier("screenshot-library-restore")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in clockChanges += 1 }
        .task(id: key) {
            restoration = nil
            sourceFailure = nil
            let state = await module.archiveRestorationState(entry.record, session: session)
            guard !Task.isCancelled, module.archiveSession == session, let state else { return }
            if let failure = state.failure {
                sourceFailure = (key, failure.rawValue)
                return
            }
            guard let title = state.title else { return }
            restoration = (key, title)
            // Expiry neither advances the stored revision nor reloads the archive.
            guard title == "恢复到托盘", let duration = key.duration else { return }
            let remaining = entry.record.image.importedAt.addingTimeInterval(duration).timeIntervalSince(module.visibilityNow())
            do { try await Task.sleep(for: .seconds(max(0, min(86_400, remaining)))) } catch { return }
            guard restoration?.key == key else { return }
            let current = await module.archiveRestoration(entry.record, session: session)
            guard !Task.isCancelled, module.archiveSession == session, restoration?.key == key else { return }
            restoration = current.map { (key, $0) }
        }
    }
}

@MainActor private struct ArchiveImage: View {
    let module: TrayModule
    let session: UUID
    let entry: ScreenshotArchiveEntry
    let pixels: Int
    var thumbnail = false
    var selected = false
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var image: CGImage?
    @ViewState private var loaded = false
    @ViewState private var renderedAsset: ImportedAsset?
    @ViewState private var renderedPixels = 0

    private struct PreviewKey: Equatable {
        let asset: ImportedAsset
        let pixels: Int
    }

    var body: some View {
        ZStack {
            let shape = RoundedRectangle(cornerRadius: thumbnail ? 13 : 8, style: .continuous)
            shape.fill(Color(nsColor: .controlBackgroundColor))
                .overlay {
                    let tint = selected ? Color.accentColor : Color.primary
                    let opacity = selected ? 0.14 : (colorScheme == .dark ? 0.045 : 0.018)
                    shape.fill(tint.opacity(opacity * 0.72))
                }
                .overlay {
                    shape.strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(contrast == .increased ? 0.55 : 0.095)),
                                       lineWidth: selected || contrast == .increased ? 2 : 1 / max(1, scale))
                }
            if let image, renderedAsset == entry.record.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .padding(thumbnail ? (selected ? 3 : 1) : ScreenshotArchivePreview.inset)
                    .clipShape(shape)
            } else if loaded && renderedAsset == entry.record.image {
                Label("图像不可用", systemImage: "photo").foregroundStyle(.secondary).font(.caption)
            }
        }
        .task(id: PreviewKey(asset: entry.record.image, pixels: pixels)) {
            guard pixels > 0 else { return }
            if renderedAsset == entry.record.image, image != nil {
                // Keep the existing image visible through resizing; decode a
                // sharper replacement only once the size settles.
                if pixels <= renderedPixels { return }
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            } else {
                loaded = false
                image = nil
            }
            let rendered = await module.archiveImage(entry.record.image, pixels: pixels, session: session, detail: !thumbnail)
            guard !Task.isCancelled else { return }
            image = rendered
            renderedAsset = entry.record.image
            renderedPixels = pixels
            loaded = true
        }
    }
}
