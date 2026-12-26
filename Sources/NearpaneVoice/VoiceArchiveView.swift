import AppKit
import SwiftUI
import SaytileKit
import NearpaneCore

private typealias ViewState<Value> = State<Value>

struct VoiceArchiveRow: Identifiable {
    let paragraph: TimelineParagraph
    let preview: String
    let matchedHistoricalText: Bool
    let matchPosition: Int64?
    var id: Int64 { paragraph.id }

    // A recording keeps its original civil day and timezone when the Mac travels.
    func timestamp(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        let zone = TimeZone(secondsFromGMT: paragraph.groupUTCOffset) ?? .gmt
        let locale = time == .omitted ? Locale(identifier: "zh_CN") : Locale(identifier: "en_GB")
        return paragraph.groupStart.formatted(Date.FormatStyle(date: date, time: time, locale: locale, timeZone: zone))
    }

    func detailTimestamp(_ instant: Date, seconds: Bool = false) -> String {
        let zone = TimeZone(secondsFromGMT: paragraph.groupUTCOffset) ?? .gmt
        return instant.formatted(Date.FormatStyle(date: seconds ? .omitted : .numeric,
            time: seconds ? .standard : .shortened, locale: Locale(identifier: "zh_CN"), timeZone: zone))
    }
}

struct VoiceArchivePage {
    let rows: [VoiceArchiveRow]
    let hasOlder: Bool
    let hasNewer: Bool
    var query = ""
}

/// Owned by the profile's module, not by the disposable list or detail view.
/// No row contents, player or database handle survive a navigation change.
struct VoiceArchiveLocation: Equatable {
    private struct Bookmark: Equatable {
        let window: TimelineWindow
        let anchor: Int64?
        let inset: CGFloat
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

    var query = "" {
        didSet {
            guard oldValue != query else { return }
            if oldValue.isEmpty { unfiltered = Bookmark(window: window, anchor: anchor, inset: inset) }
            move(to: .latest)
            if query.isEmpty, let saved = unfiltered {
                window = saved.window
                remember(saved.anchor, inset: saved.inset)
                unfiltered = nil
            }
        }
    }
    private(set) var window: TimelineWindow = .latest
    private(set) var selectedID: Int64?
    var detail: TimelineWindow = .starting(at: 0)

    mutating func move(to page: TimelineWindow) {
        window = page
        remember(nil, inset: 0)
        leaveDetail()
    }

    mutating func select(_ id: Int64, in page: VoiceArchivePage) {
        guard let row = page.rows.first(where: { $0.id == id }), selectedID != id else { return }
        // Pin this page while reading. Incoming paragraphs cannot evict its last row.
        if let newest = page.rows.first { window = .ending(at: newest.id) }
        selectedID = id
        // Use the actual timeline key, never a page index or a row offset.
        // Later background revisions must not move a reader who has paged away.
        detail = .starting(at: row.matchPosition ?? 0)
    }

    mutating func leaveDetail() {
        selectedID = nil
        detail = .starting(at: 0)
    }

    mutating func reconcile(_ page: VoiceArchivePage) {
        if page.rows.isEmpty && window != .latest { move(to: .latest) }
        if let anchor, !page.rows.contains(where: { $0.id == anchor }) { remember(nil, inset: 0) }
        if let selectedID, !page.rows.contains(where: { $0.id == selectedID }) { leaveDetail() }
    }
}

@MainActor
struct VoiceArchiveCopy {
    private let board: NSPasteboard
    private let changeCount: Int

    init(_ board: NSPasteboard) {
        self.board = board
        changeCount = board.changeCount
    }

    func finish(_ text: String) -> String {
        guard !Task.isCancelled, board.changeCount == changeCount else { return "剪贴板已更改，未覆盖新内容。" }
        guard !text.isEmpty else { return "这段语音还没有文字。" }
        board.clearContents()
        return board.setString(text, forType: .string) ? "已复制完整自然段" : "复制未完成，请重试。"
    }
}

extension VoiceModule {
    func archivePage(_ window: TimelineWindow, query: String, limit: Int = 24, pinnedOnly: Bool = false) async throws -> VoiceArchivePage {
        try await withArchiveRead { store in
            let page = try await store.archiveParagraphPage(window, query: query, filter: pinnedOnly ? .pinned : .all, limit: limit)
            var rows: [VoiceArchiveRow] = []
            for paragraph in page.paragraphs.reversed() {
                try Task.checkCancellation()
                let preview = try await Self.archivePreview(paragraph, query: query, store: store)
                rows.append(.init(paragraph: paragraph, preview: preview.text,
                                  matchedHistoricalText: preview.historicalOnly, matchPosition: preview.position))
            }
            return VoiceArchivePage(rows: rows, hasOlder: page.hasOlder, hasNewer: page.hasNewer, query: query)
        }
    }

    /// A natural paragraph may start with failed/silent recordings. Browsing
    /// must show its first actual saved text; searching should show the current
    /// match when possible, not an unrelated first recording or an old draft.
    /// Page only the selected paragraph, and stop as soon as its preview is known.
    private static func archivePreview(_ paragraph: TimelineParagraph, query: String,
                                       store: SaytileStore) async throws -> (text: String, historicalOnly: Bool, position: Int64?) {
        var first: String?
        var window = TimelineWindow.starting(at: paragraph.firstPosition)
        // Most ordinary rows start with text: preserve the cheap one-member
        // read before opening a wider page for audio-only leading fragments.
        var limit = query.isEmpty ? 1 : 32
        while true {
            try Task.checkCancellation()
            let page = try await store.paragraphMembers(paragraphID: paragraph.id, window, limit: limit)
            for entry in page.entries {
                try Task.checkCancellation()
                let text = entry.recording.text
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if first == nil {
                    first = text
                    if query.isEmpty { return (previewSnippet(text), false, nil) }
                }
                if !query.isEmpty, let match = text.range(of: query, options: .caseInsensitive) {
                    return (previewSnippet(text, match: match), false, entry.position)
                }
            }
            guard page.hasNewer, let last = page.entries.last, last.position < Int64.max else { break }
            window = .starting(at: last.position + 1)
            limit = 64
        }
        // The existing archive predicate also matches historical revisions and
        // unsaved drafts. Keep current text truthful and distinguish that match.
        let position = query.isEmpty ? nil : try await store.archiveMatchPosition(paragraphID: paragraph.id, query: query)
        return (first.map { previewSnippet($0) } ?? "", position != nil, position)
    }

    private static func previewSnippet(_ text: String, match: Range<String.Index>? = nil) -> String {
        var start = text.startIndex
        if let match {
            start = text.index(match.lowerBound, offsetBy: -36, limitedBy: text.startIndex) ?? text.startIndex
            if let lineBreak = text[start..<match.lowerBound].lastIndex(where: \.isNewline) {
                start = text.index(after: lineBreak)
            }
        }
        // The list uses three lines; bound the preview rather than rendering
        // every character of an exceptionally long recording in a small row.
        let end = text.index(start, offsetBy: 180, limitedBy: text.endIndex) ?? text.endIndex
        return (start == text.startIndex ? "" : "…") + String(text[start..<end]) + (end == text.endIndex ? "" : "…")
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
    public init(module: VoiceModule) { self.module = module }
    public var body: some View {
        HStack(spacing: 7) {
            Button {
                module.archiveLocation.pinnedOnly.toggle()
            } label: {
                Image(systemName: module.archiveLocation.pinnedOnly ? "star.fill" : "star")
            }.buttonStyle(.plain)
                .accessibilityLabel(module.archiveLocation.pinnedOnly ? "查看全部语音" : "只看收藏")
            LibrarySearchGlyph()
            LibrarySearchField(text: $module.archiveLocation.query, prompt: "搜索语音",
                               identifier: "voice-archive-search")
            if !module.archiveLocation.query.isEmpty {
                Button { module.archiveLocation.query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
                .accessibilityIdentifier("voice-archive-clear-search")
            }
        }
        .padding(.leading, 10).padding(.trailing, 4)
        .frame(height: 34)
        .modifier(LibrarySearchChrome())
        .frame(minWidth: 108, maxWidth: 190)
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

private struct ArchiveRequest: Equatable {
    let window: TimelineWindow
    let revision: Int
    var query = ""
    var pinnedOnly = false
    var attempt = 0
}

private struct VoiceArchiveBrowser: View {
    @Bindable var module: VoiceModule
    let openSettings: () -> Void
    let pasteboard: NSPasteboard
    let inlineSearch: Bool
    private var query: String { module.archiveLocation.query }
    private var window: TimelineWindow { module.archiveLocation.window }
    private var selected: VoiceArchiveRow? { page?.rows.first { $0.id == module.archiveLocation.selectedID } }
    @ViewState private var attempt = 0
    @ViewState private var page: VoiceArchivePage?
    @ViewState private var failed = false
    @ViewState private var refresh = VoiceArchiveRefresh()
    @ViewState private var debouncedQuery = ""

    var body: some View {
        GeometryReader { geometry in
            let sideBySide = geometry.size.width >= 720
            HStack(alignment: .top, spacing: 12) {
                if selected == nil || sideBySide {
                    list.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if let selected {
                    if sideBySide { Divider() }
                    VoiceArchiveDetail(module: module, row: selected, pasteboard: pasteboard,
                        leave: { module.archiveLocation.leaveDetail() },
                        window: $module.archiveLocation.detail)
                        .id(selected.id)
                        .frame(maxWidth: sideBySide ? min(360, geometry.size.width * 0.43) : .infinity,
                               maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .scrollIndicators(.hidden)
        .onChange(of: query) {
            page = nil
            failed = false
        }
        .onChange(of: module.archiveLocation.pinnedOnly) { page = nil; failed = false }
        // The narrow layout removes its list while a detail is open.
        // Keep refresh and restoration on the common parent.
        .onChange(of: module.archiveRevision) { refresh.changed(module.archiveRevision) }
        .task(id: ArchiveRequest(window: window, revision: refresh.trigger, query: query, pinnedOnly: module.archiveLocation.pinnedOnly, attempt: attempt)) {
            let ticket = refresh.begin()
            let location = module.archiveLocation
            var readRevision = module.archiveRevision
            defer { refresh.finish(ticket, readRevision: readRevision, latestRevision: module.archiveRevision, cancelled: Task.isCancelled) }
            do {
                if location.query != debouncedQuery, !location.query.isEmpty { try await Task.sleep(for: .milliseconds(160)) }
                try Task.checkCancellation()
                guard refresh.owns(ticket), location.window == window, location.query == query,
                      location.pinnedOnly == module.archiveLocation.pinnedOnly else { return }
                debouncedQuery = location.query
                readRevision = module.archiveRevision
                let result = try await module.archivePage(location.window, query: location.query, pinnedOnly: location.pinnedOnly)
                try Task.checkCancellation()
                guard refresh.owns(ticket), location.window == window, location.query == query,
                      location.pinnedOnly == module.archiveLocation.pinnedOnly else { return }
                module.archiveLocation.reconcile(result)
                page = result
                failed = false
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled, refresh.owns(ticket), location.window == window, location.query == query,
                   location.pinnedOnly == module.archiveLocation.pinnedOnly { failed = true; page = nil }
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            if inlineSearch { VoiceArchiveSearch(module: module) }
            if failed {
                ContentUnavailableView {
                    Label("无法读取语音仓库", systemImage: "externaldrive.badge.exclamationmark")
                } actions: {
                    Button("重新读取") { failed = false; attempt += 1 }
                    Button("语音设置", action: openSettings)
                }
            } else if let page {
                if page.rows.isEmpty {
                    let favorites = module.archiveLocation.pinnedOnly
                    let title = favorites ? "还没有收藏的语音" : "还没有语音记录"
                    let hint = favorites ? "点星标切回全部语音，右键点击记录即可收藏整段。" : "完成一次收音后，可以在这里查看文字和修订。"
                    ContentUnavailableView(query.isEmpty ? title : "没有匹配的语音", systemImage: "waveform",
                        description: query.isEmpty ? Text(hint) : nil)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        // A page has at most 24 rows. Resolve all variable-height
                        // targets before restoring the bookmarked paragraph.
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(page.rows.enumerated()), id: \.element.id) { index, item in
                                let previous = index == 0 ? nil : page.rows[index - 1].paragraph
                                let startsDay = previous?.groupDay != item.paragraph.groupDay
                                let startsGroup = startsDay || previous?.group != item.paragraph.group
                                VStack(alignment: .leading, spacing: 0) {
                                    if startsDay {
                                        Text(item.timestamp(date: .long, time: .omitted))
                                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                                            .padding(.top, index == 0 ? 5 : 16).padding(.bottom, 7)
                                            .accessibilityAddTraits(.isHeader)
                                    } else if startsGroup {
                                        Divider().padding(.vertical, 4)
                                    }
                                    Button {
                                        module.archiveLocation.select(item.id, in: page)
                                    } label: {
                                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                                            if startsGroup {
                                                Text(item.timestamp(date: .omitted, time: .shortened))
                                                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                                                    .foregroundStyle(.secondary).fixedSize()
                                                    .frame(minWidth: 42, alignment: .leading)
                                            } else {
                                                Color.clear.frame(width: 42, height: 1).accessibilityHidden(true)
                                            }
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(item.preview.isEmpty ? "无转写文字" : item.preview)
                                                    .font(.system(size: 14)).lineSpacing(2)
                                                    .lineLimit(3).multilineTextAlignment(.leading)
                                                if item.matchedHistoricalText {
                                                    Text("匹配历史修订或草稿")
                                                        .font(.caption).foregroundStyle(.secondary)
                                                }
                                            }
                                            Spacer(minLength: 4)
                                            if item.paragraph.isPinned {
                                                Image(systemName: "star.fill").foregroundStyle(.tint).accessibilityLabel("已收藏")
                                            }
                                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                        }
                                        .padding(.horizontal, 6).padding(.vertical, 7)
                                        .background {
                                            if selected?.id == item.id {
                                                RoundedRectangle(cornerRadius: 7).fill(.tint.opacity(0.12))
                                            }
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    .contextMenu {
                                        Button(item.paragraph.isPinned ? "取消收藏" : "收藏整段") {
                                            Task { do { try await module.togglePin(item.id) } catch { failed = true } }
                                        }
                                    }
                                    .accessibilityIdentifier("voice-archive-row-" + String(item.id))
                                }
                                .id(item.id)
                                .anchorPreference(key: VoiceRowBounds.self, value: .bounds) { [item.id: $0] }
                            }
                        }
                        .backgroundPreferenceValue(VoiceRowBounds.self) { rows in
                            GeometryReader { geometry in
                                VoiceListPosition(module: module, query: page.query,
                                    frames: rows.count == page.rows.count ? rows.mapValues { geometry[$0] } : [:])
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    }
                    if page.hasOlder || page.hasNewer {
                        HStack {
                            Button("较新语音") {
                                if let newest = page.rows.first {
                                    self.page = nil
                                    module.archiveLocation.move(to: .starting(at: newest.id + 1))
                                }
                            }.disabled(!page.hasNewer)
                            Button("较早语音") {
                                if let oldest = page.rows.last {
                                    self.page = nil
                                    module.archiveLocation.move(to: .ending(at: oldest.id - 1))
                                }
                            }.disabled(!page.hasOlder)
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

// The clip can emit partial visibility lists before SwiftUI has resolved
// all the variable-height rows. Read one complete layout in document space
// instead. The bookmark identifies the paragraph and the distance into it.
private struct VoiceRowBounds: PreferenceKey {
    static var defaultValue: [Int64: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [Int64: Anchor<CGRect>], nextValue: () -> [Int64: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct VoiceListPosition: NSViewRepresentable {
    let module: VoiceModule
    let query: String
    let frames: [Int64: CGRect]

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ reader: Reader, context: Context) {
        reader.module = module
        if reader.query != query || reader.frames != frames {
            reader.query = query
            reader.frames = frames
            reader.schedule()
        }
    }

    final class Reader: NSView {
        weak var module: VoiceModule?
        var query = ""
        var frames: [Int64: CGRect] = [:] {
            // Reflowing the left column when a wide detail opens may move
            // the target. Retain the same paragraph instead of a raw offset.
            didSet { restored = false }
        }
        private weak var clip: NSClipView?
        private var scheduled = false
        private var restored = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            clip = nil
            restored = false
            guard window != nil, let content = enclosingScrollView?.contentView else { return }
            clip = content
            content.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(schedule),
                name: NSView.boundsDidChangeNotification, object: content)
            if let document = content.documentView {
                document.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(schedule),
                    name: NSView.frameDidChangeNotification, object: document)
            }
            schedule()
        }

        @objc func schedule() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.scheduled = false
                self?.observePosition()
            }
        }

        private func observePosition() {
            guard let module, module.archiveLocation.query == query, let clip,
                  let scroll = enclosingScrollView, scroll.contentView === clip,
                  let document = scroll.documentView, clip.bounds.height > 0,
                  let end = frames.values.map(\.maxY).max(), end > 0,
                  document.bounds.height >= end - 1 else { return }
            if !restored {
                restored = true
                if let id = module.archiveLocation.anchor, let row = frames[id] {
                    let relative = min(module.archiveLocation.inset, max(0, row.height - 1))
                    let maximum = max(0, document.bounds.height - clip.bounds.height)
                    let y = min(maximum, row.minY + relative)
                    clip.scroll(to: CGPoint(x: clip.bounds.minX, y: y))
                    scroll.reflectScrolledClipView(clip)
                }
            }
            let y = max(0, scroll.documentVisibleRect.minY)
            guard let row = frames.first(where: { $0.value.minY <= y && y < $0.value.maxY }) else { return }
            let id = y > 0 ? row.key : nil
            let inset = max(0, y - row.value.minY)
            if module.archiveLocation.anchor != id || module.archiveLocation.inset != inset {
                module.archiveLocation.remember(id, inset: inset)
            }
        }
    }
}

/// A menu can be invoked while the sidebar is key. Follow the actual
/// archive hierarchy across asynchronous preparation and sheet dismissal.
struct VoiceExportAnchor: NSViewRepresentable {
    @MainActor final class Owner {
        weak var view: NSView?
        var window: NSWindow? {
            guard let window = view?.window, window.isVisible, !window.isMiniaturized else { return nil }
            return window
        }
    }
    let owner: Owner
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        owner.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { owner.view = view }
}

private struct VoiceArchiveDetail: View {
    let module: VoiceModule
    let row: VoiceArchiveRow
    let pasteboard: NSPasteboard
    let leave: () -> Void
    @Binding var window: TimelineWindow
    @ViewState private var loadedWindow: TimelineWindow?
    @ViewState private var loadedPage: TimelinePage?
    @ViewState private var refresh = VoiceArchiveRefresh()
    private var members: TimelinePage? { loadedWindow == window ? loadedPage : nil }
    @ViewState private var failed = false
    @ViewState private var attempt = 0
    @ViewState private var copyTask: Task<Void, Never>?
    @ViewState private var copyNotice: String?
    @ViewState private var exportTask: Task<Void, Never>?
    @ViewState private var picker: NSOpenPanel?
    @ViewState private var exportOwner = VoiceExportAnchor.Owner()
    @ViewState private var exportNotice: String?

    private func export(includeAudio: Bool) {
        guard let parent = exportOwner.window, parent.attachedSheet == nil, exportTask == nil else { return }
        let id = row.id
        exportNotice = nil
        exportTask = Task { @MainActor in
            defer { exportTask = nil; picker = nil }
            do {
                let plan = try await module.withArchiveRead { store in
                    try await VoiceParagraphExport.prepare(id: id, includeAudio: includeAudio, store: store)
                }
                guard !Task.isCancelled, exportOwner.window === parent, parent.attachedSheet == nil,
                      module.archiveLocation.selectedID == id else { return }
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
                      exportOwner.window === parent, module.archiveLocation.selectedID == id else { return }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: leave) { Label("返回语音仓库", systemImage: "chevron.left") }
                    .accessibilityIdentifier("voice-archive-back")
                Spacer()
                if let exportTask {
                    Button("取消导出") { picker?.cancel(nil); exportTask.cancel() }
                } else {
                    Menu {
                        Button("仅转写文字…") { export(includeAudio: false) }
                        Button("转写文字与原音…") { export(includeAudio: true) }
                    } label: { Label("导出", systemImage: "square.and.arrow.up") }
                    .fixedSize().disabled(members == nil || failed)
                    .accessibilityIdentifier("voice-library-export")
                }
            }
            .background {
                VoiceExportAnchor(owner: exportOwner).frame(width: 1, height: 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            if let exportNotice {
                Text(exportNotice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text(row.detailTimestamp(row.paragraph.started))
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(copyTask != nil ? "正在复制…" : "复制整段", systemImage: "doc.on.doc") {
                    let request = VoiceArchiveCopy(pasteboard)
                    let token = module.beginVoiceCopyIntent()
                    copyNotice = nil
                    copyTask = Task { @MainActor in
                        defer { copyTask = nil }
                        do {
                            let text = try await module.archiveParagraphText(row.id)
                            guard !Task.isCancelled, module.archiveLocation.selectedID == row.id,
                                  module.isCurrentVoiceCopy(token) else { return }
                            copyNotice = request.finish(text)
                        } catch {
                            if !Task.isCancelled, module.isCurrentVoiceCopy(token) { copyNotice = "暂时无法复制这段文字，请重试。" }
                        }
                    }
                }.disabled(copyTask != nil || members == nil || failed)
                    .accessibilityIdentifier("voice-library-copy-paragraph")
                if row.paragraph.hasAudio {
                    if module.archivePlaybackParagraph == row.id {
                        Button("停止回放", systemImage: "stop.fill") { module.stopArchivePlayback() }
                    } else {
                        Button("回听原音", systemImage: "play.fill") { module.playArchiveParagraph(row.paragraph) }
                            .disabled(!module.canPlayArchive)
                            .help(module.canPlayArchive ? "播放这段语音保存的原音" :
                                (module.active ? "请先暂停收音再回听" : "启用语音模块后可回听；保存的文字仍可浏览和复制。"))
                    }
                }
            }
            if let copyNotice { Text(copyNotice).font(.caption).foregroundStyle(.secondary) }
            if let issue = module.archivePlaybackIssue { Text(issue).font(.caption).foregroundStyle(.secondary) }
            if failed || members?.entries.isEmpty == true {
                Text("当前段落无法读取。").foregroundStyle(.secondary)
                Button("重新读取") { attempt += 1 }
            } else if let members {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(members.entries) { entry in
                            VoiceArchiveFragment(module: module, recording: entry.recording,
                                                 timestamp: row.detailTimestamp(entry.recording.createdAt, seconds: true),
                                                 revealVersions: row.matchedHistoricalText && entry.position == row.matchPosition)
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("voice-archive-fragment-" + String(entry.position))
                            Divider()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                // A different page starts at its first fragment. A revision on
                // the same page must not reset reading position or disclosures.
                .id(members.entries.first?.position)
                if members.hasNewer || members.hasOlder {
                    HStack {
                        Button("上一页") {
                            if let first = members.entries.first { window = .ending(at: first.position - 1) }
                        }.disabled(!members.hasOlder).accessibilityIdentifier("voice-detail-previous")
                        Button("下一页") {
                            if let last = members.entries.last { window = .starting(at: last.position + 1) }
                        }.disabled(!members.hasNewer).accessibilityIdentifier("voice-detail-next")
                    }
                }
            } else { ProgressView() }
        }
        .onChange(of: module.archiveRevision) { refresh.changed(module.archiveRevision) }
        .task(id: ArchiveRequest(window: window, revision: refresh.trigger, attempt: attempt)) {
            let ticket = refresh.begin()
            let requested = window
            let readRevision = module.archiveRevision
            defer { refresh.finish(ticket, readRevision: readRevision, latestRevision: module.archiveRevision, cancelled: Task.isCancelled) }
            do {
                let result = try await module.archiveMembers(of: row.id, window: requested)
                try Task.checkCancellation()
                guard refresh.owns(ticket), window == requested, module.archiveLocation.selectedID == row.id else { return }
                if result.entries.isEmpty && requested != .starting(at: 0) {
                    window = .starting(at: 0)
                    return
                }
                loadedPage = result
                loadedWindow = requested
                failed = false
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled, refresh.owns(ticket), window == requested, module.archiveLocation.selectedID == row.id {
                    failed = true
                    loadedPage = nil
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in
            picker?.cancel(nil)
            exportTask?.cancel()
        }
        .onDisappear {
            picker?.cancel(nil)
            exportTask?.cancel()
            copyTask?.cancel()
            module.stopArchivePlayback()
        }
    }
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
    @ViewState private var removalFailed = false
    @ViewState private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(recording.text.isEmpty ? "无转写文字" : recording.text)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(timestamp)
                Text(state)
                if recording.canRetryTranscription {
                    Button("重新识别") {
                        Task { await module.retry(recording.id) }
                    }
                    .disabled(!module.canRetryArchive)
                    .accessibilityIdentifier("voice-archive-retry")
                    .help(recording.displayedError ?? "重新识别这段录音")
                }
            }.font(.caption).foregroundStyle(.secondary)
            .contextMenu {
                if recording.audioState == .available, !recording.isRecording {
                    Button("仅删除此条原音…", role: .destructive) { confirmAudioRemoval = true }
                        .disabled(!module.canPlayArchive || module.archivePlaybackParagraph != nil)
                }
            }
            .confirmationDialog("仅删除此条原音？", isPresented: $confirmAudioRemoval) {
                Button("删除原音", role: .destructive) {
                    Task {
                        do { try await module.removeAudioOnly(recording.id) }
                        catch { removalFailed = true }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: { Text("原音无法恢复。转写、修订和草稿将保留。") }
            .alert("原音未能删除", isPresented: $removalFailed) { Button("好") {} }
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
