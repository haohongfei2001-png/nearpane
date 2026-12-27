import AppKit
import SwiftUI
import SaytileKit
import SaytileVoiceUI
import NearpaneCore

private typealias ViewState<Value> = State<Value>

struct VoiceArchiveRow: Identifiable, Equatable {
    let paragraph: TimelineParagraph
    let document: VoiceArchiveDocument
    let readRevision: Int
    let matchedHistoricalText: Bool
    let matchPosition: Int64?
    var id: Int64 { paragraph.id }

    let dayTitle: String?
    let timeTitle: String?

    // Compute once for the actual visible order, including the first hit
    // after filtering or paging. A saved civil day survives travel.
    init(paragraph: TimelineParagraph, document: VoiceArchiveDocument, matchedHistoricalText: Bool,
         matchPosition: Int64?, readRevision: Int, after previous: TimelineParagraph? = nil) {
        self.paragraph = paragraph
        self.document = document
        self.readRevision = readRevision
        self.matchedHistoricalText = matchedHistoricalText
        self.matchPosition = matchPosition
        let zone = TimeZone(secondsFromGMT: paragraph.groupUTCOffset) ?? .gmt
        let startsDay = previous?.groupDay != paragraph.groupDay
        dayTitle = startsDay ? Self.dayLabel(paragraph.groupStart, offset: paragraph.groupUTCOffset) : nil
        let sameMinute = previous.map {
            $0.groupUTCOffset == paragraph.groupUTCOffset &&
            floor($0.started.timeIntervalSince1970 / 60) == floor(paragraph.started.timeIntervalSince1970 / 60)
        } ?? false
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let time = calendar.dateComponents([.hour, .minute], from: paragraph.started)
        timeTitle = startsDay || !sameMinute ? String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0) : nil
    }

    static func dayLabel(_ date: Date, offset: Int) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted,
            locale: Locale(identifier: "zh_CN"), timeZone: TimeZone(secondsFromGMT: offset) ?? .gmt))
    }

    func detailTimestamp(_ instant: Date, seconds: Bool = false, offset: Int? = nil) -> String {
        let zone = TimeZone(secondsFromGMT: offset ?? paragraph.groupUTCOffset) ?? .gmt
        return instant.formatted(Date.FormatStyle(date: seconds ? .omitted : .numeric,
            time: seconds ? .standard : .shortened, locale: Locale(identifier: "zh_CN"), timeZone: zone))
    }
}

struct VoiceArchivePage: Equatable {
    var rows: [VoiceArchiveRow]
    let hasOlder: Bool
    let hasNewer: Bool
    var query = ""
    var pinnedOnly = false
    var window: TimelineWindow = .latest

    // Keep the focused native editor and any unsettled corrections mounted
    // without stalling the rest of the results or duplicating a live row.
    func retaining(_ retained: [VoiceArchiveRow]) -> [VoiceArchiveRow] {
        var ids = Set(rows.map(\.id))
        let missing = retained.filter { ids.insert($0.id).inserted }
        guard !missing.isEmpty else { return rows }
        var previous: TimelineParagraph?
        return (rows + missing).sorted { $0.id > $1.id }.map { row in
            defer { previous = row.paragraph }
            return VoiceArchiveRow(paragraph: row.paragraph, document: row.document,
                                   matchedHistoricalText: row.matchedHistoricalText, matchPosition: row.matchPosition,
                                   readRevision: row.readRevision, after: previous)
        }
    }
}

/// Store only the visible range and bookmark when the reader goes away.
/// No row contents, player or database handle survive a navigation change.
struct VoiceArchiveLocation: Equatable {
    private struct Bookmark: Equatable {
        let window: TimelineWindow
        let anchor: Int64?
        let inset: CGFloat
        let limit: Int
    }
    private var unfiltered: Bookmark?
    var pinnedOnly = false {
        didSet {
            if oldValue != pinnedOnly { unfiltered = nil; move(to: .latest) }
        }
    }
    private(set) var anchor: Int64?
    private(set) var inset: CGFloat = 0

    mutating func remember(_ id: Int64?, inset: CGFloat) {
        anchor = id
        self.inset = id == nil ? 0 : inset
    }

    var includeHistory = false {
        didSet { if oldValue != includeHistory && !searchText.isEmpty { move(to: .latest) } }
    }
    var findStep = 0
    private(set) var searchText = ""

    var query = "" {
        didSet {
            let normalized = VoiceArchiveTextSearch.normalized(query)
            guard normalized != searchText else { return }
            if searchText.isEmpty { unfiltered = Bookmark(window: window, anchor: anchor, inset: inset, limit: limit) }
            searchText = normalized
            findStep = 0
            move(to: .latest)
            if searchText.isEmpty, let saved = unfiltered {
                window = saved.window
                limit = saved.limit
                remember(saved.anchor, inset: saved.inset)
                unfiltered = nil
            }
        }
    }
    private(set) var window: TimelineWindow = .latest
    private(set) var limit = 24
    mutating func move(to page: TimelineWindow) {
        window = page
        limit = 24
        remember(nil, inset: 0)
    }

    // Sliding, overlapping windows cap native editors in long archives.
    // Reuse the old top row and fractional offset through each shift.
    mutating func extend(_ page: VoiceArchivePage, older: Bool) {
        guard page.window == window, page.query == searchText, page.pinnedOnly == pinnedOnly,
              older ? page.hasOlder : page.hasNewer, !page.rows.isEmpty else { return }
        let offset = min(page.rows.count - 1, max(0, page.rows.count - 48))
        if older {
            let start = page.rows[offset].id
            if offset != 0 || window != .latest { window = .ending(at: start) }
        } else {
            window = .starting(at: page.rows[page.rows.count - 1 - offset].id)
        }
        limit = min(72, page.rows.count + 24)
    }

    mutating func reconcile(_ page: VoiceArchivePage) {
        if page.rows.isEmpty && window != .latest { move(to: .latest) }
        if !page.hasNewer, case .starting = window { window = .latest }
        if let anchor, !page.rows.contains(where: { $0.id == anchor }) { remember(nil, inset: 0) }
    }
}

@MainActor
struct VoiceArchiveCopy {
    private let board: NSPasteboard
    private let intent: ClipboardCopyIntent

    init(_ board: NSPasteboard) {
        self.board = board
        intent = ClipboardCopyIntent(board: board.name.rawValue, changeCount: board.changeCount)
    }

    func finish(_ text: String) -> String {
        guard intent.finish(changeCount: board.changeCount) else { return "剪贴板已更改，未覆盖新内容。" }
        guard !text.isEmpty else { return "这段语音还没有文字。" }
        board.clearContents()
        return board.setString(text, forType: .string) ? "已复制完整自然段" : "复制未完成，请重试。"
    }
}

extension VoiceModule {
    func archivePage(_ window: TimelineWindow, query: String, limit: Int = 24,
                     pinnedOnly: Bool = false, includeHistory: Bool = true) async throws -> VoiceArchivePage {
        let query = VoiceArchiveTextSearch.normalized(query)
        let readRevision = archiveEditingHistory.revision
        return try await withArchiveRead { store in
            let page = try await store.naturalArchivePage(window, query: query, pinnedOnly: pinnedOnly,
                                                          limit: limit, includeHistory: includeHistory)
            var rows: [VoiceArchiveRow] = []
            for paragraph in page.paragraphs.reversed() {
                try Task.checkCancellation()
                // The page bounds the number of paragraphs, not the visible text
                // of each one. Preserve every member's original position and ID.
                var entries = [VoiceArchiveEntry]()
                var start = paragraph.firstPosition
                while start <= paragraph.lastPosition {
                    let members = try await store.paragraphMembers(paragraphID: paragraph.id,
                                                                  .starting(at: start), limit: 256)
                    try Task.checkCancellation()
                    entries += members.entries.prefix { $0.position <= paragraph.lastPosition }.map(VoiceArchiveEntry.init)
                    guard let last = members.entries.last, last.position >= start,
                          last.position < paragraph.lastPosition, members.hasNewer else { break }
                    start = last.position + 1
                }
                guard !entries.isEmpty else { continue }
                let document = VoiceArchiveDocument(entries: entries)
                // Locate the first current match in the displayed paragraph,
                // including boundaries and the space between two Latin words.
                let current: Int64?
                if !query.isEmpty, let hit = VoiceArchiveTextSearch.firstMatch(in: document.text, query: query) {
                    current = document.spans.first { NSMaxRange($0.range) > hit.location }?.entry.position
                } else { current = nil }
                var match = current
                if !query.isEmpty, current == nil {
                    guard includeHistory,
                          let history = try await store.archiveMatchPosition(paragraphID: paragraph.id, query: query)
                    else { continue }
                    match = history
                }
                rows.append(.init(paragraph: paragraph, document: document,
                                  matchedHistoricalText: current == nil && match != nil, matchPosition: match,
                                  readRevision: readRevision, after: rows.last?.paragraph))
            }
            return VoiceArchivePage(rows: rows, hasOlder: page.hasOlder, hasNewer: page.hasNewer,
                                    query: query, pinnedOnly: pinnedOnly, window: window)
        }
    }

    func archiveMembers(of id: Int64, window: TimelineWindow, limit: Int = TimelinePage.capacity) async throws -> TimelinePage {
        try await withArchiveRead { try await $0.paragraphMembers(paragraphID: id, window, limit: limit) }
    }

    /// Copy a complete natural paragraph, including members outside the visible
    /// page. Current saved revisions are the same text source used by the panel.
    func archiveParagraphText(_ id: Int64) async throws -> String {
        try await withArchiveRead { store in
            // Saytile's read-only paragraph copy uses one synchronous SQLite
            // statement. Long histories must not stall the main window, yet
            // the archive lease must stay open until the real read ends.
            let read = Task.detached(priority: .userInitiated) {
                try store.paragraphCopy(paragraphID: id, displayed: [:])
            }
            return try await withTaskCancellationHandler {
                try await read.value
            } onCancel: { read.cancel() }
        }
    }

    func archiveVersions(of id: UUID) async throws -> (revisions: [TranscriptRevision], draft: String?) {
        try await withArchiveRead { store in
            let revisions = try await store.revisions(recordingID: id)
            return (revisions, try await currentDraft(id, in: store))
        }
    }
}

/// Uses the same recording store and generation as the edge panel. Opening the archive never starts capture.
public struct VoiceArchiveSearch: View {
    @Bindable private var module: VoiceModule
    @Environment(\.workbenchLayout) private var layout
    private var compact: Bool { layout.compact }
    public init(module: VoiceModule) { self.module = module }
    public var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Menu {
                    Picker("搜索范围", selection: $module.archiveLocation.includeHistory) {
                        Text("当前正文").tag(false)
                        Text("含历史修订与草稿").tag(true)
                    }.pickerStyle(.inline)
                    if !module.archiveLocation.searchText.isEmpty {
                        Divider()
                        Button("上一处正文匹配") { module.archiveLocation.findStep &-= 1 }
                        Button("下一处正文匹配") { module.archiveLocation.findStep &+= 1 }
                    }
                } label: {
                    Image(systemName: module.archiveLocation.includeHistory ? "clock.arrow.circlepath" : "magnifyingglass")
                        .foregroundStyle(module.archiveLocation.includeHistory ? Color.accentColor : Color.secondary)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(module.archiveLocation.includeHistory ? "搜索范围，含历史修订与草稿" : "搜索范围，当前正文")
                .accessibilityIdentifier("voice-archive-search-mode")
                .help("选择搜索范围或定位匹配")
                LibrarySearchField(text: $module.archiveLocation.query,
                                   prompt: module.archiveLocation.includeHistory ? "搜索语音与历史" : "搜索语音",
                                   identifier: "voice-archive-search", onSubmit: { module.archiveLocation.findStep &+= 1 })
                    .frame(minWidth: 0, maxWidth: .infinity)
                if !module.archiveLocation.query.isEmpty {
                    if !compact && !module.archiveLocation.searchText.isEmpty {
                        Button { module.archiveLocation.findStep &-= 1 } label: {
                            Image(systemName: "chevron.up").frame(width: 16, height: 22).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("上一处正文匹配")
                            .accessibilityIdentifier("voice-archive-search-previous")
                        Button { module.archiveLocation.findStep &+= 1 } label: {
                            Image(systemName: "chevron.down").frame(width: 16, height: 22).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("下一处正文匹配")
                            .accessibilityIdentifier("voice-archive-search-next")
                    }
                    Button { module.archiveLocation.query = "" } label: {
                        LibraryClearGlyph()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                    .accessibilityIdentifier("voice-archive-clear-search")
                }
            }
            .padding(.leading, 10).padding(.trailing, 4)
            .frame(minWidth: 108, maxWidth: layout.searchWidth, minHeight: 32, maxHeight: 32)
            .modifier(LibrarySearchChrome())
            Picker("语音范围", selection: $module.archiveLocation.pinnedOnly) {
                Text("全部").tag(false)
                Text("收藏").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 102)
            .accessibilityIdentifier("voice-archive-scope")
        }
    }
}

public struct VoiceArchiveView: View {
    let module: VoiceModule
    let openSettings: () -> Void

    let pasteboard: NSPasteboard

    private let inlineSearch: Bool
    public init(module: VoiceModule, pasteboard: NSPasteboard = .general, inlineSearch: Bool = true, openSettings: @escaping () -> Void) {
        self.module = module
        self.inlineSearch = inlineSearch
        self.pasteboard = pasteboard
        self.openSettings = openSettings
    }

    public var body: some View {
        VoiceArchiveBrowser(module: module, openSettings: openSettings, pasteboard: pasteboard, inlineSearch: inlineSearch)
            .id(ObjectIdentifier(module))
    }
}

/// A revision is a refresh request, not a new navigation intent. Replacing an
/// in-flight search on every recognition event can indefinitely starve it
/// (including its typing debounce). Queue at most one follow-up after a read.
struct VoiceArchiveRefresh {
    private(set) var trigger = 0
    private var active: UUID?
    private var queued = false
    private var readThrough: Int?

    mutating func changed(_ revision: Int) {
        guard revision != readThrough, active == nil, !queued else { return }
        queued = true
        trigger &+= 1
    }

    mutating func begin() -> UUID {
        let ticket = UUID()
        active = ticket
        queued = false
        return ticket
    }

    func owns(_ ticket: UUID) -> Bool { active == ticket }

    mutating func finish(_ ticket: UUID, readRevision: Int, latestRevision: Int, cancelled: Bool) {
        guard active == ticket else { return }
        active = nil
        if !cancelled {
            readThrough = readRevision
            changed(latestRevision)
        }
    }
}

struct VoiceArchiveHit: Equatable {
    let id: Int64
    let range: NSRange
    var initial = false

    // Search only the text visible in the editor. A hit in a past revision
    // cannot position the caret or take precedence over current writing.
    static func next(in page: VoiceArchivePage, after previous: Self?, backwards: Bool) -> Self? {
        guard !page.query.isEmpty else { return nil }
        let rows = backwards ? Array(page.rows.reversed()) : page.rows
        for row in rows where !row.matchedHistoricalText {
            let text = VoiceArchiveTextSearch.searchable(row.document.text) as NSString
            var range = NSRange(location: 0, length: text.length)
            if let previous {
                if backwards ? row.id < previous.id : row.id > previous.id { continue }
                if row.id == previous.id {
                    if backwards { range.length = min(previous.range.location, text.length) }
                    else {
                        range.location = min(NSMaxRange(previous.range), text.length)
                        range.length = text.length - range.location
                    }
                }
            }
            guard range.length > 0 else { continue }
            let options = VoiceArchiveTextSearch.options
            let result = text.range(of: page.query, options: backwards ? options.union(.backwards) : options, range: range)
            if result.location != NSNotFound { return .init(id: row.id, range: result) }
        }
        return nil
    }
}


private struct ArchiveRequest: Equatable {
    let window: TimelineWindow
    let revision: Int
    var query = ""
    var pinnedOnly = false
    var includeHistory = false
    var limit = 24
    var attempt = 0
}

private struct VoiceArchiveBrowser: View {
    @Bindable var module: VoiceModule
    let openSettings: () -> Void
    let pasteboard: NSPasteboard
    let inlineSearch: Bool
    private var query: String { module.archiveLocation.searchText }
    private var window: TimelineWindow { module.archiveLocation.window }
    @ViewState private var editing: VoiceArchiveRow?
    @ViewState private var currentHit: VoiceArchiveHit?
    @ViewState private var locateBackwards: Bool?
    @ViewState private var attempt = 0
    @ViewState private var page: VoiceArchivePage?
    @ViewState private var failed = false
    @ViewState private var refresh = VoiceArchiveRefresh()
    @ViewState private var debouncedQuery = ""

    private var request: ArchiveRequest {
        let location = module.archiveLocation
        return .init(window: location.window, revision: refresh.trigger, query: location.searchText,
                     pinnedOnly: location.pinnedOnly, includeHistory: location.includeHistory,
                     limit: location.limit, attempt: attempt)
    }

    var body: some View {
        list.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .scrollIndicators(.never)
        .onChange(of: query) { resetPage() }
        .onChange(of: module.archiveLocation.pinnedOnly) { resetPage() }
        .onChange(of: module.archiveLocation.includeHistory) { if !query.isEmpty { resetPage() } }
        .onChange(of: module.archiveLocation.findStep) { from, to in
            guard let page, !query.isEmpty, query == page.query else { return }
            // A toolbar button need not resign the native editor. Only an
            // explicit find action may finish editing to reveal another hit.
            if let view = module.focusedArchiveEditor, let window = view.window, window.firstResponder === view {
                guard !view.hasMarkedText(), window.makeFirstResponder(nil) else { return }
            }
            locate(in: page, backwards: to < from)
        }
        .onChange(of: module.archiveRevision) { refresh.changed(module.archiveRevision) }
        .onDisappear { module.stopArchivePlayback() }
        .task(id: request) { await read(request) }
    }

    private func read(_ request: ArchiveRequest) async {
        let ticket = refresh.begin()
        var readRevision = module.archiveRevision
        defer { refresh.finish(ticket, readRevision: readRevision, latestRevision: module.archiveRevision, cancelled: Task.isCancelled) }
        do {
            if request.query != debouncedQuery, !request.query.isEmpty { try await Task.sleep(for: .milliseconds(160)) }
            try Task.checkCancellation()
            guard refresh.owns(ticket), request == self.request else { return }
            debouncedQuery = request.query
            readRevision = module.archiveRevision
            let result = try await module.archivePage(request.window, query: request.query, limit: request.limit,
                                                      pinnedOnly: request.pinnedOnly, includeHistory: request.includeHistory)
            try Task.checkCancellation()
            guard refresh.owns(ticket), request == self.request else { return }
            // The newest paragraph may arrive above an active editor even
            // when the old top was at y=0. Preserve that exact reading point.
            if editing != nil, module.archiveLocation.anchor == nil, let first = page?.rows.first,
               first.id != result.rows.first?.id {
                module.rememberArchivePosition(first.id, inset: 0)
            }
            if editing == nil || !result.rows.isEmpty { module.archiveLocation.reconcile(result) }
            if page == nil {
                var hit = VoiceArchiveHit.next(in: result, after: nil, backwards: false)
                hit?.initial = true
                currentHit = hit
            }
            if page != result { page = result }
            failed = false
            if let backwards = locateBackwards { locate(in: result, backwards: backwards) }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, refresh.owns(ticket), request == self.request { failed = true }
        }
    }

    private func locate(in page: VoiceArchivePage, backwards: Bool) {
        locateBackwards = nil
        guard editing == nil else { return }
        if let next = VoiceArchiveHit.next(in: page, after: currentHit, backwards: backwards) {
            currentHit = next
        } else if backwards ? page.hasNewer : page.hasOlder {
            locateBackwards = backwards
            module.archiveLocation.extend(page, older: !backwards)
        } else {
            // Wrap from the actual end, not from the end of a loaded batch.
            if currentHit != nil && (backwards ? page.hasOlder : page.hasNewer) {
                currentHit = nil
                locateBackwards = backwards
                module.archiveLocation.move(to: backwards ? .starting(at: 0) : .latest)
            } else {
                currentHit = VoiceArchiveHit.next(in: page, after: nil, backwards: backwards)
            }
        }
    }

    private func resetPage() {
        page = nil
        failed = false
        editing = nil
        currentHit = nil
        locateBackwards = nil
    }

    private var displayPage: VoiceArchivePage? {
        let failures = module.failedArchiveEdits
        guard page != nil || !failures.isEmpty else { return nil }
        var result = page ?? .init(rows: [], hasOlder: false, hasNewer: false, query: query)
        if editing != nil || !failures.isEmpty {
            result.rows = result.retaining([editing].compactMap { $0 } + failures.map(\.sourceRow))
        }
        return result
    }


    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            if inlineSearch { VoiceArchiveSearch(module: module) }
            if failed && displayPage == nil {
                ContentUnavailableView {
                    Label("无法读取语音仓库", systemImage: "externaldrive.badge.exclamationmark")
                } actions: {
                    Button("重新读取") { failed = false; attempt += 1 }
                    if inlineSearch { Button("语音设置", action: openSettings) }
                }
            } else if let page = displayPage {
                if failed {
                    Button("读取语音失败，重新读取") { failed = false; attempt &+= 1 }
                }
                if page.rows.isEmpty {
                    let favorites = module.archiveLocation.pinnedOnly
                    let emptyTitle = favorites ? "还没有收藏的语音" : "还没有语音记录"
                    let emptyHint = favorites ? "将指针移到记录上，点按星标就能收藏整段。" : "收音结束后，转写和原音会按日期显示在这里。"
                    let noResults = favorites ? "收藏中没有匹配的语音" : "没有匹配的语音"
                    ContentUnavailableView(query.isEmpty ? emptyTitle : noResults,
                        systemImage: query.isEmpty ? (favorites ? "star" : "waveform") : "magnifyingglass",
                        description: Text(query.isEmpty ? emptyHint : "试试更短的关键词，或清除搜索。"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("voice-archive-empty")
                } else {
                    ScrollView {
                        // Resolve variable heights before restoring the reading point.
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(page.rows) { item in
                                VStack(alignment: .leading, spacing: 0) {
                                    if let title = item.dayTitle {
                                        VoiceDayHeading(title: title, id: item.id, first: page.rows.first?.id == item.id)
                                    }
                                    VoiceParagraphRow(module: module, item: item, pasteboard: pasteboard,
                                                      query: page.query, hit: currentHit?.id == item.id ? currentHit : nil) { focused in
                                        if focused { editing = item }
                                        else if editing?.id == item.id { editing = nil }
                                    }
                                }
                                .id(item.id)
                                .transformAnchorPreference(key: VoiceRowBounds.self, value: .bounds) {
                                    $0.anchors[item.id] = $1
                                }
                            }
                        }
                        .backgroundPreferenceValue(VoiceRowBounds.self) { rows in
                            GeometryReader { geometry in
                                VoiceListPosition(module: module, query: page.query, pinnedOnly: page.pinnedOnly,
                                    sourceWindow: page.window, initial: rows.initial,
                                    frames: rows.anchors.count == page.rows.count ? rows.anchors.mapValues { geometry[$0] } : [:]) { older in
                                        guard let source = self.page, locateBackwards == nil else { return }
                                        module.archiveLocation.extend(source, older: older)
                                    }
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// A date owns the only horizontal rule in the transcript. The time column
// is reserved even when adjacent paragraphs share a minute.
private struct VoiceDayHeading: View {
    let title: String
    let id: Int64
    let first: Bool
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 12) {
            VoiceDayLabel(title: title, id: id).fixedSize()
            Rectangle().fill(Color.primary.opacity(contrast == .increased ? 0.54 : 0.18))
                .frame(height: contrast == .increased ? 1 : 1 / max(1, scale))
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.top, first ? 4 : 18).padding(.bottom, 6)
    }
}

// Keep the day as a real heading in AppKit. SwiftUI can flatten static
// labels inside the same scroll content as editable text views.
private struct VoiceDayLabel: NSViewRepresentable {
    let title: String
    let id: Int64

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: title)
        field.font = .systemFont(ofSize: 13, weight: .semibold)
        field.textColor = .secondaryLabelColor
        field.setAccessibilityElement(true)
        field.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading"))
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.stringValue = title
        field.setAccessibilityLabel(title)
        field.setAccessibilityIdentifier("voice-archive-day-" + String(id))
    }
}

private struct VoiceParagraphRow: View {
    let module: VoiceModule
    let item: VoiceArchiveRow
    let pasteboard: NSPasteboard
    let query: String
    let hit: VoiceArchiveHit?
    let focusChanged: (Bool) -> Void

    @ViewState private var buffer: VoiceArchiveBuffer
    @ViewState private var hovering = false
    @ViewState private var editing = false
    @ViewState private var confirmedPin: Bool?
    @ViewState private var pinPending = false
    @ViewState private var pinFailed = false
    @ViewState private var showHistory = false
    @ViewState private var copyNotice: String?
    @ViewState private var exportTask: Task<Void, Never>?
    @ViewState private var picker: NSOpenPanel?
    @ViewState private var exportOwner = VoiceExportAnchor.Owner()
    @ViewState private var exportNotice: String?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @FocusState private var focusedAction: Action?
    private enum Action { case pin, copy, play, more }
    private var pinned: Bool { confirmedPin ?? item.paragraph.isPinned }
    private var pinLabel: String { pinned ? "取消收藏" : "收藏整段" }
    private var playing: Bool { module.archivePlaybackParagraph == item.id }
    private var revealed: Bool { hovering || editing || focusedAction != nil || voiceOver }

    init(module: VoiceModule, item: VoiceArchiveRow, pasteboard: NSPasteboard,
         query: String, hit: VoiceArchiveHit?, focusChanged: @escaping (Bool) -> Void) {
        self.module = module
        self.item = item
        self.pasteboard = pasteboard
        self.query = query
        self.hit = hit
        self.focusChanged = focusChanged
        _buffer = ViewState(initialValue: module.archiveWrites[item.id] ?? module.archiveEditingHistory.buffer(for: item))
    }

    private func togglePin() {
        guard !pinPending else { return }
        pinPending = true
        Task {
            defer { pinPending = false }
            do { confirmedPin = try await module.togglePin(item.id) }
            catch { pinFailed = true }
        }
    }

    private func export(includeAudio: Bool) {
        guard let parent = exportOwner.window, parent.attachedSheet == nil, exportTask == nil else { return }
        let id = item.id
        exportNotice = nil
        exportTask = Task { @MainActor in
            defer { exportTask = nil; picker = nil }
            do {
                await buffer.flush(module: module)
                try Task.checkCancellation()
                guard module.archiveWrites[id] == nil else {
                    exportNotice = "请先保存本段修改，再导出。"
                    return
                }
                let plan = try await module.withArchiveRead { store in
                    try await VoiceParagraphExport.prepare(id: id, includeAudio: includeAudio, store: store)
                }
                guard !Task.isCancelled, exportOwner.window === parent, parent.attachedSheet == nil else { return }
                let panel = NSOpenPanel()
                panel.title = includeAudio ? "导出转写与原音" : "导出转写"
                panel.message = plan.summary + "。将在所选位置新建文件夹，仅含本段已保存的内容，不含草稿和历史修订。"
                panel.prompt = "导出"
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.allowsMultipleSelection = false
                picker = panel
                let response = await withCheckedContinuation { continuation in
                    panel.beginSheetModal(for: parent) { result in continuation.resume(returning: result) }
                }
                picker = nil
                guard !Task.isCancelled, response == .OK, let folder = panel.url,
                      exportOwner.window === parent else { return }
                _ = try await module.withArchiveRead { store in
                    try await plan.write(to: folder, store: store)
                }
                exportNotice = "已导出 · " + plan.summary
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { exportNotice = "未导出 · " + error.localizedDescription }
            }
        }
    }

    @ViewBuilder private var conflictActions: some View {
        Button("采用已保存版本") { Task { await buffer.adoptReviewedVersion(module: module) } }
            .accessibilityIdentifier("voice-archive-adopt-saved-" + String(item.id))
        Button("另存为当前修订") { Task { await buffer.saveReviewedCorrection(module: module) } }
            .accessibilityIdentifier("voice-archive-keep-local-" + String(item.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Text(item.timeTitle ?? "")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 30, alignment: .leading)
                    .accessibilityHidden(item.timeTitle == nil)
                VoiceArchiveInlineEditor(module: module, row: item, buffer: buffer, query: query,
                                         pasteboard: pasteboard) { active in
                    editing = active
                    focusChanged(active)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                actions
            }
            if let failure = buffer.failure {
                VStack(alignment: .leading, spacing: 6) {
                    if buffer.conflicts.isEmpty {
                        Text(failure).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button("重试保存") { Task { await buffer.flush(module: module) } }
                                .accessibilityIdentifier("voice-archive-save-retry-" + String(item.id))
                            Button("核对新版") { Task { await buffer.compareVersions(module: module) } }
                        }
                    } else {
                        ForEach(buffer.conflicts) { fragment in
                            Text("已保存").foregroundStyle(.secondary)
                            Text(fragment.current).textSelection(.enabled)
                            Text("本次修改").foregroundStyle(.secondary)
                            Text(fragment.local).textSelection(.enabled)
                        }
                        Text("只替换上方有冲突的文字，其他修改会一起保存。")
                        ViewThatFits(in: .horizontal) {
                            HStack { conflictActions }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading, spacing: 6) { conflictActions }
                        }
                    }
                }
                .font(.caption).controlSize(.small).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 46)
            }
            if let copyNotice, copyNotice != "已复制完整自然段" {
                Text(copyNotice).font(.caption).foregroundStyle(.secondary).padding(.leading, 46)
            }
            if let exportNotice {
                Text(exportNotice).font(.caption).foregroundStyle(.secondary).padding(.leading, 46)
            }
            if let issue = module.playbackNotice(for: item.id) {
                Text(issue).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 46)
                    .accessibilityIdentifier("voice-archive-playback-notice-" + String(item.id))
            }
            if item.matchedHistoricalText && !showHistory {
                Button("匹配历史修订或草稿") { showHistory = true }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 46)
                    .accessibilityIdentifier("voice-archive-show-match-" + String(item.id))
            }
            if showHistory || item.document.text.isEmpty ||
                item.document.entries.contains(where: { $0.value.recording.audioState == .deletePending }) {
                fragments.padding(.leading, 46)
            }
        }
        .padding(.leading, 8).padding(.trailing, 3).padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(hovering || editing ? 0.04 : 0))
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onChange(of: item.paragraph.isPinned) { confirmedPin = nil }
        .preference(key: VoiceRowBounds.self, value: .init(initial: hit.flatMap {
            $0.initial ? VoiceInitialMatch(buffer: buffer, range: $0.range) : nil
        }))
        .task(id: hit) {
            guard let hit, !hit.initial else { return }
            await Task.yield()
            guard !Task.isCancelled, let view = buffer.editor, view.window != nil,
                  module.focusedArchiveEditor == nil, !view.hasMarkedText(),
                  NSMaxRange(hit.range) <= view.string.utf16.count,
                  VoiceArchiveTextSearch.searchable((view.string as NSString).substring(with: hit.range))
                    .compare(query, options: VoiceArchiveTextSearch.options) == .orderedSame else { return }
            view.revealArchiveMatch(hit.range)
            view.showFindIndicator(for: hit.range)
        }
        .alert("收藏状态未能更新，请重试。", isPresented: $pinFailed) { Button("好") {} }
        .task(id: copyNotice) {
            guard copyNotice != nil else { return }
            try? await Task.sleep(for: .milliseconds(1200))
            if !Task.isCancelled { copyNotice = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
            picker?.cancel(nil)
            exportTask?.cancel()
        }
        .onDisappear {
            picker?.cancel(nil)
            exportTask?.cancel()
            if playing { module.stopArchivePlayback() }
        }
    }

    private var fragments: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(item.document.entries, id: \.id) { entry in
                let matching = item.matchedHistoricalText && entry.position == item.matchPosition
                if showHistory || entry.value.recording.canRetryTranscription || entry.value.recording.audioState == .deletePending {
                    VoiceArchiveFragment(module: module, recording: entry.value.recording,
                        timestamp: item.detailTimestamp(entry.value.recording.createdAt, seconds: true,
                                                        offset: entry.value.groupUTCOffset),
                        revealVersions: matching && showHistory)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("voice-archive-fragment-" + String(entry.position))
                }
            }
        }
    }

    private func mark(_ symbol: String, active: Bool = false) -> some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .medium))
            .foregroundStyle(active ? Color.accentColor : Color.secondary)
            .opacity(active || revealed ? 1 : 0)
            .frame(width: 26, height: 30).contentShape(Rectangle())
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button {
                copyNotice = VoiceArchiveCopy(pasteboard).finish(buffer.text)
            } label: { mark(copyNotice == "已复制完整自然段" ? "checkmark" : "doc.on.doc", active: copyNotice != nil) }
                .help("复制整段").accessibilityLabel("复制整段").focused($focusedAction, equals: .copy)
                .accessibilityIdentifier("voice-library-copy-" + String(item.id))
            if item.paragraph.hasAudio {
                Button {
                    if playing { module.stopArchivePlayback() }
                    else { module.playArchiveParagraph(item.paragraph) }
                } label: { mark(playing ? "stop.fill" : "play.fill", active: playing) }
                    .disabled(!playing && !module.canPlayArchive)
                    .help(playing ? "停止回听" : module.canPlayArchive ? "回听原音" : "暂停收音后可回听")
                    .accessibilityLabel(playing ? "停止回听" : "回听原音")
                    .accessibilityIdentifier("voice-library-play-" + String(item.id))
                    .focused($focusedAction, equals: .play)
            }
            Button(action: togglePin) { mark(pinned ? "star.fill" : "star", active: pinned) }
                .focused($focusedAction, equals: .pin).disabled(pinPending)
                .help(pinLabel).accessibilityLabel(pinLabel)
                .accessibilityIdentifier("voice-archive-pin-" + String(item.id))
            Button {
                var choices: [(String, () -> Void)] = [
                    (showHistory ? "收起原音与修订" : "查看原音与修订", { showHistory.toggle() })
                ]
                if let exportTask {
                    choices.append(("取消导出", { picker?.cancel(nil); exportTask.cancel() }))
                } else {
                    choices.append(("导出转写文字…", { export(includeAudio: false) }))
                    choices.append(("导出转写与原音…", { export(includeAudio: true) }))
                }
                exportOwner.present(choices)
            } label: { mark("ellipsis", active: showHistory || exportTask != nil) }
                .focused($focusedAction, equals: .more)
                .help("原音、修订与导出").accessibilityLabel("原音、修订与导出")
                .accessibilityIdentifier("voice-library-more-" + String(item.id))
                .background {
                    VoiceExportAnchor(owner: exportOwner).allowsHitTesting(false)
                }
        }
        .buttonStyle(.plain)
    }
}

// The clip can emit partial visibility lists before SwiftUI has resolved
// all the variable-height rows. Read one complete layout in document space
// instead. The bookmark identifies the paragraph and the distance into it.
private struct VoiceInitialMatch {
    let buffer: VoiceArchiveBuffer
    let range: NSRange
}

private struct VoiceRowBounds: PreferenceKey {
    struct Value {
        var anchors: [Int64: Anchor<CGRect>] = [:]
        var initial: VoiceInitialMatch?
    }
    static var defaultValue: Value { .init() }
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.anchors.merge(next.anchors, uniquingKeysWith: { _, new in new })
        if let initial = next.initial { value.initial = initial }
    }
}

private struct VoiceListPosition: NSViewRepresentable {
    let module: VoiceModule
    let query: String
    let pinnedOnly: Bool
    let sourceWindow: TimelineWindow
    let initial: VoiceInitialMatch?
    let frames: [Int64: CGRect]
    let extend: (Bool) -> Void

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ reader: Reader, context: Context) {
        reader.module = module
        reader.extend = extend
        if reader.query != query || reader.pinnedOnly != pinnedOnly {
            reader.didPositionQuery = false
        }
        reader.initial = initial
        if reader.query != query || reader.pinnedOnly != pinnedOnly ||
            reader.sourceWindow != sourceWindow || reader.frames != frames {
            reader.query = query
            reader.pinnedOnly = pinnedOnly
            reader.sourceWindow = sourceWindow
            reader.frames = frames
            reader.schedule()
        }
    }

    final class Reader: NSView {
        weak var module: VoiceModule?
        var query = ""
        var pinnedOnly = false
        var sourceWindow: TimelineWindow = .latest
        var initial: VoiceInitialMatch?
        var didPositionQuery = false
        var extend: ((Bool) -> Void)?
        private var lastY: CGFloat = 0
        private var end: CGFloat = 0
        var frames: [Int64: CGRect] = [:] {
            // Reflow after a resize or an edit can move the target. Retain
            // the same paragraph instead of a raw offset.
            didSet {
                restored = false
                end = frames.values.lazy.map(\.maxY).max() ?? 0
            }
        }
        private weak var clip: NSClipView?
        private var scheduled = false
        private var restored = false
        private var restoring = false

        // A remounted list can receive its clip and row anchors in either
        // order. Apply a ready bookmark in the first layout/draw pass, before
        // a busy main queue can expose the top of the old page.
        override func layout() {
            super.layout()
            if !restored { observePosition() }
        }

        override func viewWillDraw() {
            if !restored { observePosition() }
            super.viewWillDraw()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            clip = nil
            restored = false
            guard window != nil, let content = enclosingScrollView?.contentView else { return }
            clip = content
            content.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(clipMoved),
                name: NSView.boundsDidChangeNotification, object: content)
            if let document = content.documentView {
                document.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(schedule),
                    name: NSView.frameDidChangeNotification, object: document)
            }
            schedule()
        }

        // A query can immediately follow scrolling within one paragraph.
        // Once laid out, record the offset on the clip notification itself
        // so this last gesture wins over any queued layout read.
        @objc private func clipMoved() {
            guard restored, !restoring, let clip else { schedule(); return }
            let previous = lastY
            observePosition()
            // Only the user's direction can request a new batch. Restoring
            // the old top row after a prepend must not load the opposite end.
            let older = lastY > previous
            let threshold = min(240, clip.bounds.height / 2)
            guard older ? lastY + clip.bounds.height > end - threshold : (lastY < previous && lastY < threshold) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, restored, window != nil else { return }
                extend?(older)
            }
        }

        @objc func schedule() {
            guard !scheduled else { return }
            scheduled = true
            if !restored { needsLayout = true }
            DispatchQueue.main.async { [weak self] in
                self?.scheduled = false
                self?.observePosition()
            }
        }

        private func observePosition() {
            guard !restoring, let module, module.archiveLocation.searchText == query,
                  module.archiveLocation.pinnedOnly == pinnedOnly, module.archiveLocation.window == sourceWindow,
                  let clip,
                  let scroll = enclosingScrollView, scroll.contentView === clip,
                  let document = scroll.documentView, clip.bounds.height > 0,
                  end > 0,
                  document.bounds.height >= end - 1 else { return }
            if !restored {
                // Decide the first search position in the same completed layout
                // as bookmark restoration. A later frame callback must never
                // reset a freshly revealed match to the document origin.
                let maximum = max(0, document.bounds.height - clip.bounds.height)
                var y: CGFloat = 0
                if let id = module.archiveLocation.anchor {
                    guard let row = frames[id], row.height > 0 else { return }
                    let relative = min(module.archiveLocation.inset, max(0, row.height - 1))
                    y = min(maximum, row.minY + relative)
                } else if !didPositionQuery, let initial, module.focusedArchiveEditor == nil {
                    guard let field = initial.buffer.editor, field.window === window,
                          field.enclosingScrollView === scroll, !field.bounds.isEmpty else { return }
                    if let rect = field.archiveMatchBounds(initial.range, in: document),
                       rect.maxY > clip.bounds.height,
                       VoiceArchiveTextSearch.searchable((field.string as NSString).substring(with: initial.range))
                        .compare(query, options: VoiceArchiveTextSearch.options) == .orderedSame {
                        let padding = min(8, max(0, clip.bounds.height - rect.height) / 2)
                        y = min(maximum, max(0, rect.minY - padding), rect.maxY - clip.bounds.height + padding)
                    }
                }
                if scroll.documentVisibleRect.minY != y {
                    restoring = true
                    defer { restoring = false }
                    clip.scroll(to: CGPoint(x: clip.bounds.minX, y: y))
                    scroll.reflectScrolledClipView(clip)
                    guard abs(scroll.documentVisibleRect.minY - y) <= 1 else { return }
                }
                didPositionQuery = true
                restored = true
            }
            let y = max(0, scroll.documentVisibleRect.minY)
            guard let row = frames.first(where: { $0.value.minY <= y && y < $0.value.maxY }) else { return }
            lastY = y
            let id = (y > 0 || sourceWindow != .latest) ? row.key : nil
            let inset = max(0, y - row.value.minY)
            if module.archiveLocation.anchor != id || module.archiveLocation.inset != inset {
                module.rememberArchivePosition(id, inset: inset)
            }
        }
    }
}

/// A menu can be invoked while the sidebar is key. Follow the actual
/// archive hierarchy across asynchronous preparation and sheet dismissal.
struct VoiceExportAnchor: NSViewRepresentable {
    @MainActor final class Owner: NSObject {
        weak var view: NSView?
        private var actions = [() -> Void]()

        // Use the same 26-point button as the other paragraph actions. A
        // separate SwiftUI Menu can draw its own always-visible glyph.
        func present(_ choices: [(String, () -> Void)]) {
            guard let view, window != nil, actions.isEmpty else { return }
            let menu = NSMenu()
            actions = choices.map { $0.1 }
            defer { actions = [] }
            for (index, choice) in choices.enumerated() {
                let option = menu.addItem(withTitle: choice.0, action: #selector(choose(_:)), keyEquivalent: "")
                option.target = self
                option.tag = index
            }
            let y = view.isFlipped ? view.bounds.maxY : view.bounds.minY
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: view)
        }

        @objc private func choose(_ item: NSMenuItem) {
            guard actions.indices.contains(item.tag) else { return }
            actions[item.tag]()
        }

        var window: NSWindow? {
            guard let window = view?.window, window.isVisible, !window.isMiniaturized else { return nil }
            return window
        }
    }
    let owner: Owner
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.setAccessibilityElement(false)
        owner.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { owner.view = view }
}

private struct VoiceArchiveFragment: View {
    let module: VoiceModule
    let recording: Recording
    let timestamp: String
    @ViewState private var expanded: Bool

    init(module: VoiceModule, recording: Recording, timestamp: String, revealVersions: Bool) {
        self.module = module
        self.recording = recording
        self.timestamp = timestamp
        _expanded = ViewState(initialValue: revealVersions)
    }

    @ViewState private var versions: [TranscriptRevision]?
    @ViewState private var draft: String?
    @ViewState private var draftGeneration = 0
    @ViewState private var refresh = VoiceArchiveRefresh()
    @ViewState private var confirmAudioRemoval = false
    @ViewState private var failed = false
    @ViewState private var removalFailed = false
    @ViewState private var removalState: AudioState?
    private var audioState: AudioState { removalState ?? recording.audioState }

    private func removeAudio() {
        Task {
            do { removalState = try await module.removeAudioOnly(recording.id) }
            catch { removalFailed = true }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(timestamp)
                Text(state)
                if audioState == .deletePending {
                    Button("重试清理", action: removeAudio)
                        .disabled(!module.canPlayArchive || module.archivePlaybackParagraph != nil ||
                                  module.isEditingOnBoard || module.inserting)
                        .accessibilityIdentifier("voice-archive-delete-retry-" + recording.id.uuidString)
                } else if audioState == .available, recording.canRetryTranscription {
                    Button("重新识别") {
                        Task { await module.retry(recording.id) }
                    }
                    .disabled(!module.canRetryArchive)
                    .accessibilityIdentifier("voice-archive-retry")
                    .help(recording.displayedError ?? "重新识别这段录音")
                }
            }.font(.caption).foregroundStyle(.secondary)
            .contextMenu {
                if audioState == .available, !recording.isRecording {
                    Button("仅删除此条原音…", role: .destructive) { confirmAudioRemoval = true }
                        .disabled(!module.canPlayArchive || module.archivePlaybackParagraph != nil)
                }
            }
            .confirmationDialog("仅删除此条原音？", isPresented: $confirmAudioRemoval) {
                Button("删除原音", role: .destructive, action: removeAudio)
                Button("取消", role: .cancel) {}
            } message: { Text("原音无法恢复。转写、修订和草稿将保留。") }
            .onChange(of: recording.audioState) { removalState = nil }
            .alert("暂时无法处理删除请求", isPresented: $removalFailed) {
                Button("好") {}
            } message: { Text("请结束收音、回听或识别后查看当前原音状态。") }
            if audioState == .deletePending {
                Text("删除请求已登记。重新打开语音板时会继续清理原音，文字和草稿会保留。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("voice-archive-delete-pending-" + recording.id.uuidString)
            }
            if let failure = module.archiveRetryFailure, failure.recordingID == recording.id {
                Text(failure.message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("voice-archive-retry-notice-" + recording.id.uuidString)
            }
            DisclosureGroup("文字修订", isExpanded: $expanded) {
                if expanded {
                    VStack(alignment: .leading, spacing: 8) {
                        if failed {
                            Text("无法读取文字修订。")
                        } else if let versions {
                            if let draft { Text("未保存草稿").font(.caption); Text(draft).textSelection(.enabled) }
                            if versions.isEmpty, draft == nil { Text("没有文字修订").foregroundStyle(.secondary) }
                            ForEach(versions) { version in
                                HStack {
                                    Text(origin(version.origin))
                                    Text(version.createdAt, format: .dateTime.year().month().day().hour().minute().second())
                                    if recording.preferredRevisionID == version.id { Text("当前") }
                                }.font(.caption).foregroundStyle(.secondary)
                                Text(version.text).textSelection(.enabled)
                            }
                        } else { ProgressView().controlSize(.small) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onReceive(module.draftChanges) { change in
                        guard change.id == recording.id else { return }
                        draftGeneration &+= 1
                        draft = change.text
                    }
                    .onChange(of: module.archiveRevision) { refresh.changed(module.archiveRevision) }
                    .task(id: refresh.trigger) {
                        let ticket = refresh.begin()
                        let readRevision = module.archiveRevision
                        let generation = draftGeneration
                        defer { refresh.finish(ticket, readRevision: readRevision, latestRevision: module.archiveRevision, cancelled: Task.isCancelled) }
                        do {
                            let result = try await module.archiveVersions(of: recording.id)
                            try Task.checkCancellation()
                            guard refresh.owns(ticket) else { return }
                            versions = result.revisions
                            if generation == draftGeneration { draft = result.draft }
                            failed = false
                        } catch is CancellationError {
                        } catch {
                            if !Task.isCancelled, refresh.owns(ticket) { failed = true; versions = nil; draft = nil }
                        }
                    }
                }
            }.controlSize(.small)
        }
    }

    private var state: String {
        if audioState == .deletePending { return "原音待清理" }
        if audioState == .deleted { return "原音已删除" }
        if recording.isRecording { return "收音中" }
        return switch recording.recognitionState {
        case .queued: "等待识别"
        case .running: "识别中"
        case .completed: "识别完成"
        case .failed: "识别失败"
        case .cancelled: "识别已取消"
        }
    }

    private func origin(_ value: RevisionOrigin) -> String {
        switch value {
        case .partial: "中间识别"
        case .final: "最终识别"
        case .userEdit: "手工编辑"
        }
    }
}
