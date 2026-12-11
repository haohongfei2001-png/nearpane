import AppKit
import SwiftUI
import RiftletCore
import Observation

private typealias ViewState<T> = State<T>

/// Browsing position belongs to the retained main window, not a library session.
/// Keeping only identifiers lets the archive close its files while Settings is open.
@MainActor @Observable public final class ScreenshotArchiveNavigationState {
    public var selectedID: UUID?
    public var query = "" {
        didSet {
            guard oldValue != query else { return }
            // A different query owns a different result set, even when the
            // user rapidly returns to a previous string before rendering.
            queryGeneration = UUID()
            atNewest = true
            throughSequence = nil
            loadedCount = 200
            scrollID = nil
            selectedID = nil
            selection = .init()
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

    // A first-row ID can change when the grid reflows. Follow arrivals only
    // at the physical top, and never change what an active operation means.
    var followsArrivals: Bool {
        atNewest && !dragging && !selecting && selection.ids.isEmpty && selectedID == nil
    }
    public init() {}
}

@MainActor public struct ScreenshotArchiveView: View {
    private let module: TrayModule
    private let openSettings: (() -> Void)?
    private let navigation: ScreenshotArchiveNavigationState?
    @ViewState private var localNavigation = ScreenshotArchiveNavigationState()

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
            ArchiveBrowser(module: module, session: session, navigation: navigation ?? localNavigation)
                .id(session)
        } else if module.connecting || module.archiveOpening {
            ProgressView("正在连接截图资料库…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                Label(module.active ? "截图资料库已断开" : "截图模块已停用", systemImage: "photo.stack")
            } description: {
                if let issue = module.issue { Text(issue) }
            } actions: {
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

/// A new item above a pinned snapshot changes the toolbar, not the grid.
/// Invalidating the latter can cause SwiftUI to reapply the last detail
/// reveal even though the user has since scrolled a partial row by hand.
@MainActor @Observable private final class ArchiveArrivals {
    var pending = false
}

@MainActor private struct ArchiveArrivalButton: View {
    let arrivals: ArchiveArrivals
    let navigation: ScreenshotArchiveNavigationState
    let current: Bool
    let request: (Bool) -> Void
    var body: some View {
        Group {
            if current && arrivals.pending {
                Button("查看新截图") { request(true) }
                    .accessibilityIdentifier("screenshot-archive-new-captures")
            }
        }
        .onChange(of: arrivals.pending && navigation.followsArrivals) { _, ready in
            if ready && current { request(false) }
        }
    }
}

@MainActor private struct ArchiveBrowser: View {
    let module: TrayModule
    let session: UUID
    let navigation: ScreenshotArchiveNavigationState
    var readOnly = false
    @ViewState private var entries: [ScreenshotArchiveEntry] = []
    @ViewState private var selectedEntry: ScreenshotArchiveEntry?
    @ViewState private var hasOlder = false
    @ViewState private var arrivals = ArchiveArrivals()
    @ViewState private var requestedNewest = false
    @ViewState private var revealNewest = 0
    @ViewState private var loadedGeneration: UUID?
    @ViewState private var loadingMore = false
    @ViewState private var failedGeneration: UUID?
    @ViewState private var retry = 0
    @ViewState private var readToken = UUID()
    @ViewState private var detailPresentation = UUID()
    @ViewState private var copyNotice: String?
    @ViewState private var copyID: UUID?
    @ViewState private var restoration: String?
    @ViewState private var confirmingRecovery = false
    @ViewState private var deleting = false
    @ViewState private var deletionFailures: Set<UUID> = []
    @ViewState private var openingOriginal = false
    @Environment(\.displayScale) private var displayScale

    private var currentSnapshot: Bool { loadedGeneration == navigation.queryGeneration }
    private var currentFailure: Bool { failedGeneration == navigation.queryGeneration }

    var body: some View {
        @Bindable var navigation = navigation
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if navigation.selectedID == nil && (navigation.selecting || !navigation.selection.ids.isEmpty) {
                    Button("全选已载入") {
                        guard currentSnapshot else { return }
                        navigation.selection.ids = Set(entries.map(\.id))
                    }
                        .disabled(!currentSnapshot || entries.isEmpty).accessibilityIdentifier("screenshot-archive-select-all")
                    Button("取消选择") { navigation.selecting = false; navigation.selection = .init() }
                    if !navigation.selection.ids.isEmpty {
                        Text("已选 \(navigation.selection.ids.count) 项").font(.caption).foregroundStyle(.secondary)
                        if !readOnly {
                            Button(role: .destructive) {
                                delete(entries.filter { navigation.selection.ids.contains($0.id) }.map(\.record))
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 28, height: 28).contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .disabled(deleting || !currentSnapshot)
                            .accessibilityLabel(deleting ? "正在删除" : "删除所选截图")
                            .help("删除所选截图。外部原件和已发送的附件不受影响。")
                            .accessibilityIdentifier("screenshot-archive-delete-selected")
                        }
                    }
                } else {
                    Button("选择") {
                        guard currentSnapshot else { return }
                        navigation.selectedID = nil
                        navigation.selecting = true
                    }.disabled(!currentSnapshot || entries.isEmpty)
                        .accessibilityIdentifier("screenshot-archive-select")
                }
                ArchiveArrivalButton(arrivals: arrivals, navigation: navigation, current: currentSnapshot) { explicit in
                    guard currentSnapshot else { return }
                    // Keep the old anchor until the new snapshot is readable.
                    if explicit { requestedNewest = true }
                    retry += 1
                }
                Spacer(minLength: 8)
                TextField("搜索截图", text: $navigation.query).textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220).accessibilityIdentifier("screenshot-archive-search")
            }
            .frame(minHeight: 30)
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
                            library(layout: layout)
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
            if !deletionFailures.isEmpty {
                Text("还有 \(deletionFailures.count) 张截图未能删除。请稍后再点垃圾桶重试。")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("screenshot-archive-deletion-notice")
            } else if let copyNotice {
                Text(copyNotice).font(.caption).foregroundStyle(.secondary)
            }
            if currentFailure && currentSnapshot {
                HStack {
                    Text("暂时无法更新截图，已保留当前浏览位置。").font(.caption).foregroundStyle(.secondary)
                    Button("重试") { retry += 1 }
                }
            }
        }
        .task(id: LoadKey(generation: navigation.queryGeneration, revision: module.archiveRevision, retry: retry)) {
            // The deletion owns the next coherent read. An intermediate read
            // can temporarily hide a row whose move is about to roll back.
            if !deleting { await reload() }
        }
        .task(id: navigation.selectedID) { await refreshDetail() }
        .onChange(of: navigation.selection.ids) { _, ids in
            deletionFailures.formIntersection(ids)
        }
        .onChange(of: navigation.queryGeneration) { _, _ in
            deletionFailures = []
            requestedNewest = false
            copyNotice = nil
        }
        .onChange(of: navigation.selectedID) { _, _ in
            copyNotice = nil
            detailPresentation = UUID()
        }
        .onDisappear { detailPresentation = UUID() }
    }

    private struct LoadKey: Equatable {
        let generation: UUID
        let revision: UInt64
        let retry: Int
    }

    private func reload() async {
        let token = UUID()
        let generation = navigation.queryGeneration
        let query = navigation.query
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
                    if hasOlder != last.hasOlder { hasOlder = last.hasOlder }
                    arrivals.pending = last.hasNewCaptures
                }
                return
            }
            if explicit || (!pinned && entries.first?.id != refreshed.first?.id) {
                navigation.scrollID = nil
                navigation.atNewest = true
                // A reader already at the top has no move to make. A queued
                // scroll-to-top can otherwise outlive this refresh and undo
                // the first scroll gesture after a burst of arrivals.
                if explicit { revealNewest += 1 }
            }
            requestedNewest = false
            if refreshed.isEmpty {
                navigation.atNewest = true
                navigation.selecting = false
                navigation.scrollID = nil
            }
            if !currentSnapshot { selectedEntry = nil }
            entries = refreshed
            navigation.loadedCount = max(navigation.loadedCount, refreshed.count)
            navigation.throughSequence = ceiling
            navigation.selection.retain(Set(refreshed.map(\.id)))
            hasOlder = last?.hasOlder ?? false
            arrivals.pending = last?.hasNewCaptures ?? false
            failedGeneration = nil
            loadedGeneration = generation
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
            let existing = Set(entries.map(\.id))
            entries.append(contentsOf: next.entries.filter { !existing.contains($0.id) })
            navigation.loadedCount = entries.count
            hasOlder = next.hasOlder
            arrivals.pending = next.hasNewCaptures
        } catch {
            if token == readToken && generation == navigation.queryGeneration { copyNotice = "暂时无法读取更早截图，请重试。" }
        }
    }

    private struct LibraryPresentation: Equatable {
        let selectedID: UUID?
        let columns: Int
        let visible: Bool
    }

    private func library(layout: ScreenshotArchiveLayout) -> some View {
        let minimumColumnWidth: CGFloat = 140
        let columnSpacing: CGFloat = 16
        let padding: CGFloat = 4
        let presentation = LibraryPresentation(selectedID: selectedEntry?.id,
            columns: max(1, Int((layout.libraryWidth - padding * 2 + columnSpacing)
                / (minimumColumnWidth + columnSpacing))), visible: layout.showsLibrary)
        return ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumColumnWidth), spacing: columnSpacing)], alignment: .leading, spacing: 14) {
                    ForEach(ScreenshotArchiveDay.sections(entries)) { section in
                        Section {
                            ForEach(section.entries) { entry in
                                captureButton(entry)
                            }
                        } header: {
                            Text(section.title()).font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary).padding(.top, 6)
                        }
                    }
                }.scrollTargetLayout()
                .dragContainer(for: ArchiveImageExport.self) { ids in
                    guard currentSnapshot else { return [ArchiveImageExport]() }
                    let selected = ArchiveSelection.dragItems(ids, in: entries)
                    return ArchiveImageExport.group(selected.map(\.record.image), module: module, session: session)
                }
                .dragContainerSelection(currentSnapshot ? navigation.selection.dragIDs(in: entries.map(\.id)) : [])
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
            }.padding(padding).id("screenshot-archive-start")
        }
        .scrollIndicators(.never)
        // A retained ID is a bookmark for a *new* grid or a column reflow.
        // Feeding it back as a live .top scroll position snaps partial rows
        // to a whole-row boundary when the notification or snapshots change.
        .onScrollTargetVisibilityChange(idType: UUID.self, threshold: 0.01) { visible in
            guard layout.showsLibrary, !visible.isEmpty else { return }
            let ids = Set(visible)
            if let first = entries.first(where: { ids.contains($0.id) }), navigation.scrollID != first.id {
                navigation.scrollID = first.id
            }
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y <= geometry.contentInsets.top + 1
        } action: { _, atNewest in
            if layout.showsLibrary { navigation.atNewest = atNewest }
        }
        .onChange(of: revealNewest) { _, _ in
            proxy.scrollTo("screenshot-archive-start", anchor: .top)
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
            let generation = navigation.queryGeneration
            DispatchQueue.main.async {
                guard module.archiveSession == session, navigation.queryGeneration == generation,
                      navigation.selectedID == current.selectedID, selectedEntry?.id == current.selectedID,
                      entries.contains(where: { $0.id == target }) else { return }
                proxy.scrollTo(target, anchor: detail == nil ? .top : nil)
            }
        }
        }
    }

    private func captureButton(_ entry: ScreenshotArchiveEntry) -> some View {
        Button {
            select(entry, flags: ArchiveSelectionInput.currentModifiers())
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                ArchiveImage(module: module, session: session, entry: entry, pixels: 480,
                    selected: navigation.selection.ids.contains(entry.id))
                    .frame(height: 108).padding(.bottom, 2)
                    .overlay(alignment: .topTrailing) {
                        if navigation.selecting {
                            Image(systemName: navigation.selection.ids.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(.tint).padding(6)
                        }
                    }
                Text(entry.date, format: .dateTime.hour().minute().second()).monospacedDigit()
                Text(entry.attachment ?? entry.visibility)
            }
            .foregroundStyle(.secondary).font(.caption).contentShape(Rectangle())
        }
        .buttonStyle(.plain).id(entry.id)
        .draggable(containerItemID: entry.id)
        .help(entry.date.formatted(date: .complete, time: .standard))
        .accessibilityLabel("截图 \(entry.record.sequence)，\(entry.date.formatted())，\(entry.attachment ?? entry.visibility)")
        .accessibilityIdentifier("archive-capture-\(entry.id.uuidString)")
        .accessibilityAction { select(entry, flags: []) }
    }

    private func select(_ entry: ScreenshotArchiveEntry, flags: NSEvent.ModifierFlags) {
        guard currentSnapshot, entries.contains(where: { $0.id == entry.id }) else { return }
        let extending = flags.contains(.shift)
        let toggling = navigation.selecting || flags.contains(.command)
        navigation.selection.select(entry.id, in: entries.map(\.id), extending: extending, toggling: toggling)
        navigation.selectedID = extending || toggling ? nil : entry.id
    }

    /// The displayed selection is a snapshot of the user's intent. Only
    /// confirmed removals may disappear. A late result cannot overwrite a new
    /// query, close a different detail or clear an unrelated selection.
    private func delete(_ records: [AssetRecord]) {
        guard currentSnapshot, !readOnly, !deleting, !records.isEmpty, module.archiveSession == session else { return }
        let requested = Set(records.map(\.id))
        let allowed: Set<UUID>
        if let detailID = navigation.selectedID, selectedEntry?.id == detailID {
            allowed = [detailID]
        } else {
            allowed = navigation.selection.ids.intersection(Set(entries.map(\.id)))
        }
        guard requested.isSubset(of: allowed) else { return }
        let generation = navigation.queryGeneration
        readToken = UUID()
        deleting = true
        copyNotice = nil
        deletionFailures = []
        Task { @MainActor in
            var refreshedRevision: UInt64?
            defer {
                deleting = false
                // Coalesce arrivals and search edits made while the move ran.
                if refreshedRevision != module.archiveRevision || generation != navigation.queryGeneration || requestedNewest {
                    retry += 1
                }
            }
            let removed = await module.deleteArchiveImages(records, session: session) { id in
                guard module.archiveSession == session else { return }
                // A load that began before this commit may still hold the row.
                readToken = UUID()
                entries.removeAll { $0.id == id }
                navigation.selection.ids.remove(id)
                if navigation.selection.anchor == id { navigation.selection.anchor = nil }
                if navigation.selectedID == id { navigation.selectedID = nil }
                if selectedEntry?.id == id { selectedEntry = nil }
                if navigation.scrollID == id { navigation.scrollID = nil }
            }
            guard module.archiveSession == session, generation == navigation.queryGeneration else { return }
            let unsuccessful = requested.subtracting(removed)
            if !unsuccessful.isEmpty {
                // Rollback restores the record but advances its revision to
                // fence old clicks. Refresh both the grid and the detail before
                // offering retry, even when a user clicks it immediately.
                refreshedRevision = module.archiveRevision
                await reload()
                guard module.archiveSession == session, generation == navigation.queryGeneration else { return }
            }
            var current = navigation.selection.ids
            if let detail = navigation.selectedID { current.insert(detail) }
            deletionFailures = unsuccessful.intersection(current)
            if current.isEmpty && !removed.isEmpty { navigation.selecting = false }
        }
    }

    private func isCurrentDetail(_ id: UUID, presentation: UUID) -> Bool {
        currentSnapshot && navigation.selectedID == id && detailPresentation == presentation && module.archiveSession == session
    }

    private func detail(_ entry: ScreenshotArchiveEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { navigation.selectedID = nil } label: { Label("返回", systemImage: "chevron.left") }
                    .accessibilityLabel("返回截图仓库")
                    .accessibilityIdentifier("screenshot-library-back")
                Spacer()
                if !readOnly {
                    Button {
                        guard currentSnapshot, navigation.selectedID == entry.id else { return }
                        openingOriginal = true
                        let presentation = detailPresentation
                        Task {
                            defer { openingOriginal = false }
                            let original = await module.archiveOriginalURL(entry.record.image, session: session)
                            let opened = original.map { NSWorkspace.shared.open($0) } ?? false
                            if !opened && isCurrentDetail(entry.id, presentation: presentation) { copyNotice = "原图暂时无法打开" }
                        }
                    } label: { Label("查看原图", systemImage: "arrow.up.right.square") }
                    .disabled(openingOriginal)
                    .help("在系统应用中查看完整分辨率原图")
                    .accessibilityIdentifier("screenshot-library-open-original")
                }
                Button {
                    guard currentSnapshot, navigation.selectedID == entry.id else { return }
                    let presentation = detailPresentation
                    let request = ArchiveCopyRequest(.general)
                    copyID = request.id
                    copyNotice = nil
                    Task {
                        let copied = await module.copyArchiveImage(entry.record.image, session: session, request: request)
                        guard copyID == request.id, isCurrentDetail(entry.id, presentation: presentation) else { return }
                        if copied { copyNotice = "已复制原图" }
                        else if !request.superseded { copyNotice = "原图暂时不可用" }
                    }
                } label: { Label("复制", systemImage: "doc.on.doc") }
                .accessibilityIdentifier("screenshot-library-copy")
            }
            GeometryReader { preview in
                ArchiveImage(module: module, session: session, entry: entry,
                    pixels: ScreenshotArchivePreview.pixels(for: entry.record.image, in: preview.size, displayScale: displayScale))
                    .frame(width: preview.size.width, height: preview.size.height)
                    .onDrag {
                        guard currentSnapshot, navigation.selectedID == entry.id else { return NSItemProvider() }
                        return module.archiveDragProvider(entry.record.image, session: session)
                    }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("screenshot-library-preview")
            Text("截图 \(entry.record.sequence)").font(.title3.weight(.semibold))
            Text(entry.date.formatted(date: .long, time: .standard)).monospacedDigit()
            Text("\(entry.record.image.pixelWidth) × \(entry.record.image.pixelHeight) px · \(ByteCountFormatter.string(fromByteCount: entry.record.image.byteCount, countStyle: .file))")
                .foregroundStyle(.secondary)
            Text([entry.visibility, entry.attachment].compactMap { $0 }.joined(separator: " · "))
            if !readOnly {
                Button(role: .destructive) { delete([entry.record]) } label: {
                    Label(deleting ? "正在删除…" : "删除截图", systemImage: "trash")
                }
                .disabled(deleting || !currentSnapshot)
                .help("删除这张截图。外部原件和已发送的附件不受影响。")
                .accessibilityIdentifier("screenshot-library-delete")
            }
            if !readOnly, let restoration {
                if confirmingRecovery {
                    Text("请先检查原草稿里的已有附件，避免重复。核对后仍需再次点击托盘中的原图；到期图片可在托盘历史中找到。")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("已核对，准备重新附加") {
                        let presentation = detailPresentation
                        Task {
                            let restored = await module.restoreArchiveImage(entry.record, session: session, confirmedRecovery: true)
                            guard isCurrentDetail(entry.id, presentation: presentation) else { return }
                            copyNotice = restored ? "已准备重新附加，请返回原草稿后再点击原图。" : "未能准备再次附加，原图已保留。"
                            confirmingRecovery = false
                        }
                    }
                } else {
                    Button(restoration) {
                        if restoration == "核对后重新附加" { confirmingRecovery = true }
                        else {
                            let presentation = detailPresentation
                            Task {
                                let restored = await module.restoreArchiveImage(entry.record, session: session, confirmedRecovery: false)
                                guard isCurrentDetail(entry.id, presentation: presentation) else { return }
                                copyNotice = restored ? "已恢复到托盘" : "未能恢复，原图已保留。"
                                let nextRestoration = await module.archiveRestoration(entry.record, session: session)
                                guard isCurrentDetail(entry.id, presentation: presentation) else { return }
                                self.restoration = nextRestoration
                            }
                        }
                    }.accessibilityIdentifier("screenshot-library-restore")
                }
            }
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            .task(id: entry.record.id.uuidString + "-" + String(entry.record.visibilityRevision)) {
                confirmingRecovery = false
                restoration = nil
                guard !readOnly else { return }
                let nextRestoration = await module.archiveRestoration(entry.record, session: session)
                guard !Task.isCancelled, navigation.selectedID == entry.id, module.archiveSession == session else { return }
                restoration = nextRestoration
            }
    }
}

@MainActor private struct ArchiveImage: View {
    let module: TrayModule
    let session: UUID
    let entry: ScreenshotArchiveEntry
    let pixels: Int
    var selected = false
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
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            shape.fill(Color(nsColor: .controlBackgroundColor))
                .overlay { shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.018)) }
                .overlay {
                    shape.strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(contrast == .increased ? 0.55 : 0.15)),
                                       lineWidth: selected || contrast == .increased ? 2 : 1)
                }
            if let image, renderedAsset == entry.record.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit().padding(10)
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
            let rendered = await module.archiveImage(entry.record.image, pixels: pixels, session: session)
            guard !Task.isCancelled else { return }
            image = rendered
            renderedAsset = entry.record.image
            renderedPixels = pixels
            loaded = true
        }
    }
}
