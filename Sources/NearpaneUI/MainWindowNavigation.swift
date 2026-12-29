import AppKit
import Foundation
import NearpaneCore
import Observation
#if canImport(NearpaneTray)
import NearpaneTray
#endif

enum MainWindowSection: String, CaseIterable, Identifiable {
    case library, modules, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .modules: "模块"
        case .library: "仓库"
        case .settings: "设置"
        }
    }
    var symbol: String {
        switch self {
        case .modules: "square.grid.2x2"
        case .library: "tray.full"
        case .settings: "slider.horizontal.3"
        }
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case modules, module, voice, tray, lyrics, windowManagement, windowRules, desktop
    case voiceArchive, screenshotArchive, memoArchive, tasksArchive, wordArchive, lyricReader
    case general, dimensions, displays, permissions, data, app, diagnostics
    var id: Self { self }
    var section: MainWindowSection {
        switch self {
        case .modules, .windowManagement, .windowRules, .desktop: .modules
        case .voiceArchive, .screenshotArchive, .memoArchive, .tasksArchive, .wordArchive, .lyricReader: .library
        default: .settings
        }
    }
    var label: String {
        switch self {
        case .modules: "模块"
        case .module: "模块详情"
        case .voice: "语音"
        case .tray: "截图"
        case .lyrics: "音乐板"
        case .lyricReader: "完整歌词"
        case .windowManagement, .windowRules, .desktop: "空间调度"
        case .voiceArchive: "语音"
        case .screenshotArchive: "截图"
        case .memoArchive: "记事本"
        case .tasksArchive: "待办"
        case .wordArchive: "单词本"
        case .general: "通用"
        case .dimensions: "外观"
        case .displays: "侧栏"
        case .permissions: "权限"
        case .data: "资料管理"
        case .app: "关于与更新"
        case .diagnostics: "开发诊断"
        }
    }
    var navigationLabel: String { self == .lyricReader ? "歌词" : label }
    var artwork: WorkbenchGlyph.Kind? {
        switch self {
        case .general: .basic
        case .dimensions: .look
        case .displays: .side
        case .app: .about
        case .permissions: .privacy
        case .data: .storage
        case .memoArchive: .note
        case .tasksArchive: .todo
        case .screenshotArchive, .tray: .shots
        case .lyricReader, .lyrics: .music
        case .modules: .modules
        default: nil
        }
    }
    var symbol: String {
        switch self {
        case .modules, .module: "square.grid.2x2"
        case .voice, .voiceArchive: "waveform"
        case .tray, .screenshotArchive: "photo.on.rectangle"
        case .lyrics, .lyricReader: "music.note"
        case .windowManagement, .desktop: "rectangle.on.rectangle"
        case .windowRules: "list.bullet"
        case .memoArchive: "note.text"
        case .tasksArchive: "checklist"
        case .wordArchive: "character.book.closed"
        case .general: "gearshape"
        case .dimensions: "slider.horizontal.3"
        case .displays: "sidebar.right"
        case .permissions: "hand.raised"
        case .data: "externaldrive"
        case .app: "info.circle"
        case .diagnostics: "wrench.and.screwdriver"
        }
    }
}

/// The retained main window owns navigation. A destination includes its detail
/// selection so a Back action restores the originating archive or settings page.
@Observable @MainActor public final class SettingsNavigation {
    private struct Destination: Equatable {
        var page: SettingsPage
        var moduleID: String?
        var lyricsPage = "settings"
        var notebookFilter = "all"
        var notebookRecordID: UUID?
        var notebookLinkRevision: UInt64?
        var displayID: String?

        static func == (lhs: Self, rhs: Self) -> Bool {
            // Repeating a link refocuses the record without adding a Back step.
            lhs.page == rhs.page && lhs.moduleID == rhs.moduleID && lhs.lyricsPage == rhs.lyricsPage
                && lhs.notebookFilter == rhs.notebookFilter && lhs.notebookRecordID == rhs.notebookRecordID
                && lhs.displayID == rhs.displayID
        }
    }
    struct NotebookBookmark {
        var query: String
        var selectedDate: Date?
        var targetBlockID: UUID?
        var handledLinkRevision: UInt64?
        var searchMatchIndex = 0
        var taskFilter = "all"
        var pendingTaskStep: Int?
        var taskScrollID: UUID?
        var wordScrollID: UUID?
        var unfilteredTaskID: UUID?
        struct Viewport: Equatable {
            let request: NotebookTaskSearch.Request
            let size: CGSize
            let y: CGFloat
        }
        var taskViewport: Viewport?
        var unfilteredViewport: Viewport?
    }
    // A settings visit is one reversible step, independent of detail links.
    private var origin: Destination?
    // A contextual trip from preferences to module management must return
    // to that preference over its original workspace, not over management.
    private struct BackStep {
        let destination: Destination
        let workspace: Destination?
    }
    @ObservationIgnored private var originHistory: [BackStep] = []
    @ObservationIgnored weak var workWindow: NSWindow?
    @ObservationIgnored private weak var editor: NSView?
    // Only a shared field editor is detached and reused. The retained document
    // view owns its live selections, including ranges rebased by peer edits.
    @ObservationIgnored private var fieldSelection: (value: String, ranges: [NSValue])?
    @ObservationIgnored private var focusRevision: UInt64 = 0
    var workspacePage: SettingsPage { origin?.page ?? (section == .settings ? lastLibrary.page : page) }
    var returnLabel: String { workspacePage.navigationLabel }
    public var hasSettingsOrigin: Bool { origin != nil }

    private func crossing(to next: Destination, restoring workspace: Destination? = nil) {
        focusRevision &+= 1
        if next.page.section == .settings, section != .settings {
            origin = workspace ?? destination
            originHistory = history
            if let text = workWindow?.firstResponder as? NSTextView {
                NotebookTextEditor.finishMarkedText()
                if workspace == nil {
                    editor = text.isFieldEditor ? text.delegate as? NSView : text
                    fieldSelection = text.isFieldEditor && !(editor is NSSecureTextField) && !text.hasMarkedText()
                        ? (text.string, text.selectedRanges) : nil
                }
                workWindow?.makeFirstResponder(nil)
            }
        } else if next.page.section != .settings, section == .settings {
            let target = editor
            let field = fieldSelection
            let restore = origin == next
            origin = nil
            originHistory.removeAll()
            editor = nil
            fieldSelection = nil
            guard restore, let target else { return }
            // Layout may reattach the editor on the next turn. A newer navigation
            // or explicit focus (even a fresh click in the same editor) wins.
            let revision = focusRevision
            let exitingResponder = workWindow?.firstResponder
            DispatchQueue.main.async { [weak self, weak target, weak exitingResponder] in
                guard let self, self.focusRevision == revision, self.destination == next,
                      let target, let window = self.workWindow,
                      window.firstResponder == nil || window.firstResponder === window ||
                          window.firstResponder === exitingResponder,
                      target.window === window, !target.isHiddenOrHasHiddenAncestor,
                      window.attachedSheet == nil,
                      (window.firstResponder as? NSTextView)?.hasMarkedText() != true,
                      window.makeFirstResponder(target) else { return }
                // Becoming first responder may itself synchronize the notebook.
                // Never replay a pre-navigation range onto that document.
                guard let field, let text = window.firstResponder as? NSTextView,
                      text.isFieldEditor, (text.delegate as? NSView) === target,
                      !text.hasMarkedText(), field.value.utf16.elementsEqual(text.string.utf16),
                      text.selectedRanges != field.ranges else { return }
                text.selectedRanges = field.ranges
            }
        }
    }

    func exitSettings(availablePages: [SettingsPage]) {
        guard section == .settings else { return }
        NotebookTextEditor.finishMarkedText()
        let next = origin ?? lastLibrary
        let stack = originHistory
        crossing(to: next)
        destination = next
        history = stack
        if availablePages.contains(next.page) { remember(next) }
        else { recoverUnavailableDestination(availablePages: availablePages) }
        showsGettingStarted = false
    }

    private var destination: Destination
    private var history: [BackStep] = []
    private var notebookBookmarks: [SettingsPage: NotebookBookmark] = [:]
    @ObservationIgnored let notebookEditorSession = NotebookTextEditor.Session()
    @ObservationIgnored let taskBoardSession = TaskBoardSession()
    #if canImport(NearpaneLyricsModule)
    @ObservationIgnored let lyricReading = LyricReadingPosition()
    #endif
    #if canImport(NearpaneTray)
    let screenshotArchive = ScreenshotArchiveNavigationState()
    #endif
    private var lastLibrary: Destination
    private var lastSettings = Destination(page: .general)
    @ObservationIgnored private let defaults: UserDefaults?
    private static let lastLibraryKey = "NearpaneLastLibraryPage"

    // A transient section of the live permission page, never a saved route.
    private(set) var showsGettingStarted = false
    public func showGettingStarted() {
        showPermissions()
        showsGettingStarted = true
    }
    func dismissGettingStarted() { showsGettingStarted = false }
    // Persist a page only, never a command, selection, draft or permission prompt.
    @ObservationIgnored private var restoringFirstPage: SettingsPage?
    private static let lastPageKey = "NearpaneLastMainPage"
    @ObservationIgnored private var openingPage: SettingsPage?

    var page: SettingsPage {
        get { destination.page }
        set { navigate(Destination(page: newValue), rememberingOrigin: false) }
    }
    var section: MainWindowSection { page.section }
    var lyricsPage: String { page == .lyricReader ? "fullLyrics" : destination.lyricsPage }
    public var notebookFilter: String { destination.notebookFilter }
    public var selectedNotebookRecordID: UUID? { destination.notebookRecordID }
    var notebookLinkRevision: UInt64? { destination.notebookLinkRevision }
    /// Repeating an exact deep link refocuses its record after local selection changes.
    public private(set) var notebookNavigationRevision: UInt64 = 0
    public var routeID: String { page.rawValue }
    public var selectedPageIdentifier: String { page.rawValue }
    var selectedDisplayID: String? { page == .displays ? destination.displayID : nil }
    public var selectedSectionIdentifier: String { section.rawValue }
    public var canGoBack: Bool { !history.isEmpty }
    public var backTitle: String? { history.last.map { title(for: $0.destination) } }
    public var moduleID: String? {
        switch page {
        case .voice: BuiltinCatalog.voice
        case .tray: BuiltinCatalog.screenshots
        case .lyrics, .lyricReader: BuiltinCatalog.lyrics
        case .windowManagement, .windowRules, .desktop: BuiltinCatalog.desktop
        case .module: destination.moduleID
        default: nil
        }
    }
    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        let restored = defaults?.string(forKey: Self.lastLibraryKey).flatMap(SettingsPage.init(rawValue:))
        let page = restored.flatMap { $0.section == .library ? $0 : nil } ?? .memoArchive
        // Older builds persisted only the archive bookmark. An invalid new
        // destination must not accidentally reopen an unrelated old archive.
        let saved = defaults?.string(forKey: Self.lastPageKey)
        let candidate = saved == nil ? restored : saved.flatMap(SettingsPage.init(rawValue:))
        let ordinary = candidate.flatMap { page -> SettingsPage? in
            switch page {
            case .module, .diagnostics, .windowRules, .desktop: nil
            default: page
            }
        } ?? .modules
        openingPage = ordinary
        let initial = Destination(page: page)
        lastLibrary = initial
        destination = initial
    }

    func select(_ section: MainWindowSection) {
        switch section {
        case .modules: navigate(Destination(page: .modules), rememberingOrigin: false)
        case .library: navigate(lastLibrary, rememberingOrigin: false)
        case .settings: navigate(lastSettings, rememberingOrigin: false)
        }
    }

    /// Close an unavailable module destination without replacing the user's last
    /// library/settings route. Re-enabling the module makes that exact route available again.
    func recoverUnavailableDestination(availablePages: [SettingsPage]) {
        // Keep the last library as a bookmark, never as a Back action to a
        // disabled archive. Settings temporarily holds its own copy of the stack.
        func unavailable(_ step: BackStep) -> Bool {
            let page = step.destination.page
            return page.section == .library && !availablePages.contains(page)
        }
        if history.contains(where: unavailable) { history.removeAll(where: unavailable) }
        originHistory.removeAll(where: unavailable)
        let requested = restoringFirstPage
        restoringFirstPage = nil
        guard !availablePages.contains(destination.page) else { return }
        if requested == destination.page, availablePages.contains(.modules) {
            select(.modules)
            return
        }
        let fallback: SettingsPage?
        if destination.page.section == .library || destination.page == .data {
            fallback = [.screenshotArchive, .memoArchive, .tasksArchive, .voiceArchive, .wordArchive, .lyricReader]
                .first(where: availablePages.contains)
            // Keep the user's last content destination as a bookmark. With
            // zero available libraries the library still owns its empty state.
            if fallback == nil && destination.page.section == .library { return }
        } else {
            fallback = nil
        }
        history.removeAll()
        NotebookTextEditor.finishMarkedText()
        let recovery = Destination(page: fallback ?? (availablePages.contains(.general) ? .general : .modules))
        crossing(to: recovery)
        destination = recovery
    }
    /// Sidebar destinations replace the current location; contextual links keep it.
    func selectModule(_ id: String) {
        showModule(id)
        history.removeAll()
    }
    public func goBack() {
        guard let step = history.popLast() else { return }
        let previous = step.destination
        NotebookTextEditor.finishMarkedText()
        crossing(to: previous, restoring: step.workspace)
        destination = previous
        remember(previous)
        if previous.page.section == .library { notebookNavigationRevision &+= 1 }
    }
    private func navigate(_ next: Destination, rememberingOrigin: Bool = true) {
        // Opening content dismisses the settings overlay, even for a deep
        // link. Only the underlying work belongs in the library's Back path.
        // Explicit module management still returns to its calling preference.
        let leavingSettings = section == .settings && next.page.section != .settings
        let openingContent = leavingSettings && next.page.section == .library
        let previous = openingContent ? origin : destination
        let workspace = leavingSettings && !openingContent ? origin : nil
        if leavingSettings { history = originHistory }
        crossing(to: next)
        openingPage = nil
        restoringFirstPage = nil
        if !rememberingOrigin { history.removeAll() }
        guard next != destination else {
            destination = next
            remember(next)
            return
        }
        if rememberingOrigin, let previous, previous != next {
            history.append(BackStep(destination: previous, workspace: workspace))
        }
        NotebookTextEditor.finishMarkedText()
        destination = next
        remember(next)
    }
    private func remember(_ next: Destination) {
        showsGettingStarted = false
        defaults?.set(next.page.rawValue, forKey: Self.lastPageKey)
        if next.page.section == .library {
            lastLibrary = next
            defaults?.set(next.page.rawValue, forKey: Self.lastLibraryKey)
        }
        if next.page.section == .settings { lastSettings = next }
    }
    private func title(for route: Destination) -> String {
        if route.page == .lyrics {
            switch route.lyricsPage {
            case "source": return "歌词来源"
            case "adjustment": return "时间校准"
            case "candidates": return "选择歌词"
            default: return "音乐板"
            }
        }
        if route.page == .module, let id = route.moduleID,
           let manifest = BuiltinCatalog.manifests.first(where: { $0.id == id }) {
            return ModulePresentation.title(manifest)
        }
        return route.page.label
    }
    public func showModules() { navigate(Destination(page: .modules)) }
    // Keep the row with this Back-stack entry, not as a second module settings
    // page. Selecting the top-level Modules section has no scroll request.
    var managedModuleID: String? { page == .modules ? destination.moduleID : nil }
    var workspaceModuleID: String? { workspacePage == .modules ? (origin ?? destination).moduleID : nil }
    func manageModule(_ id: String) { navigate(Destination(page: .modules, moduleID: id)) }
    public func prepareFirstOpen() {
        guard let target = openingPage else { return }
        navigate(Destination(page: target), rememberingOrigin: false)
        restoringFirstPage = target
    }
    public func showLibrary() { navigate(lastLibrary) }
    public func showLibrary(for moduleID: String?) {
        if let moduleID { showModuleContent(moduleID) }
        else { navigate(lastLibrary) }
    }
    public func showAppearance() { navigate(Destination(page: .dimensions)) }
    public func showDisplays() { navigate(Destination(page: .displays)) }
    public func showDisplays(on displayID: String) { navigate(Destination(page: .displays, displayID: displayID)) }
    public func showVoiceArchive() { navigate(Destination(page: .voiceArchive)) }
    public func showScreenshotArchive() { navigate(Destination(page: .screenshotArchive)) }
    public func showGeneral() { navigate(Destination(page: .general)) }
    public func showPermissions() { navigate(Destination(page: .permissions)) }
    public func showData() { navigate(Destination(page: .data)) }
    public func showApplicationServices() { navigate(Destination(page: .app)) }
    public func showDesktop() { navigate(Destination(page: .desktop)) }
    public func showWindowManagement() { navigate(Destination(page: .windowManagement)) }
    func notebookBookmark(for page: SettingsPage) -> NotebookBookmark? {
        notebookBookmarks[page]
    }
    func rememberNotebookBookmark(_ bookmark: NotebookBookmark, for page: SettingsPage) {
        guard page == .memoArchive || page == .tasksArchive || page == .wordArchive else { return }
        notebookBookmarks[page] = bookmark
    }
    public func showNotebookLibrary(_ kind: String = "all", recordID: UUID? = nil) {
        if kind == "words" || kind == "vocabulary" {
            navigate(Destination(page: .wordArchive))
            return
        }
        notebookNavigationRevision &+= 1
        let linkedID = kind.hasPrefix("record:") ? UUID(uuidString: String(kind.dropFirst("record:".count))) : nil
        let selectedID = recordID ?? linkedID
        let filter: String
        switch kind {
        case "notes": filter = "notes"
        case "tasks", "pending", "unfinished": filter = "unfinished"
        case "completed": filter = "completed"
        default: filter = "all"
        }
        let isTask = ["tasks", "pending", "unfinished", "completed"].contains(kind)
        navigate(Destination(page: isTask ? .tasksArchive : .memoArchive,
            notebookFilter: selectedID == nil ? filter : "all", notebookRecordID: selectedID,
            notebookLinkRevision: notebookNavigationRevision))
    }
    public func showNotebookRecord(_ id: UUID) { showNotebookLibrary(recordID: id) }
    static func contentPage(for id: String) -> SettingsPage {
        switch id {
        case BuiltinCatalog.voice: .voiceArchive
        case BuiltinCatalog.screenshots: .screenshotArchive
        case BuiltinCatalog.memo: .memoArchive
        case BuiltinCatalog.tasks: .tasksArchive
        case BuiltinCatalog.lyrics: .lyricReader
        case BuiltinCatalog.desktop: .windowManagement
        default: .module
        }
    }
    public func showModuleContent(_ id: String) {
        switch id {
        case BuiltinCatalog.memo, BuiltinCatalog.tasks:
            // Opening a workspace resumes its bookmark. Only an explicit
            // filter or record link should replace the user's browsing state.
            navigate(Destination(page: Self.contentPage(for: id)))
        case BuiltinCatalog.lyrics: showLyrics("fullLyrics")
        default:
            let page = Self.contentPage(for: id)
            navigate(Destination(page: page, moduleID: page == .module ? id : nil))
        }
    }
    public func showModule(_ id: String) {
        switch id {
        case BuiltinCatalog.voice: navigate(Destination(page: .voice))
        case BuiltinCatalog.screenshots: navigate(Destination(page: .tray))
        case BuiltinCatalog.memo, BuiltinCatalog.tasks: showModuleContent(id)
        case BuiltinCatalog.lyrics: showLyrics()
        case BuiltinCatalog.desktop: showWindowManagement()
        default: navigate(Destination(page: .module, moduleID: id))
        }
    }
    public func showModule(id: String) { showModule(id) }
    public func showLyrics(_ detail: String = "settings") {
        if detail == "fullLyrics" {
            navigate(Destination(page: .lyricReader))
            return
        }
        let allowed = ["settings", "welcome", "source", "adjustment", "candidates"]
        navigate(Destination(page: .lyrics, lyricsPage: allowed.contains(detail) ? detail : "settings"))
    }
}

enum ModulePresentation {
    /// Read the same installation and runtime facts as module management. This
    /// must not revalidate a signed package on a button or layout path.
    @MainActor static func needsRecovery(_ id: String, registry: ModuleRegistry,
        installation: OfficialModuleStore?) -> Bool {
        if registry.states[id] == .degraded { return true }
        return PublicReleasePreset.moduleIDs.contains(id) && installation?.isInstalled(id) == false
    }

    static func title(_ manifest: ModuleManifest) -> String {
        switch manifest.id {
        case BuiltinCatalog.voice: "语音板"
        case BuiltinCatalog.screenshots: "截图板"
        case BuiltinCatalog.lyrics: "音乐板"
        case BuiltinCatalog.desktop: "空间调度"
        default: manifest.name
        }
    }
    static func brand(_ id: String) -> String? {
        switch id {
        case BuiltinCatalog.voice: "Saytile"
        case BuiltinCatalog.screenshots: "Riftlet"
        case BuiltinCatalog.lyrics: "LyricTile"
        case BuiltinCatalog.desktop: "Spaces"
        case BuiltinCatalog.memo: "Notes"
        default: nil
        }
    }
    static func status(_ state: ModuleState) -> String? {
        switch state {
        case .enabling: "正在启动"
        case .permissionRequired: "需要授权"
        case .suspended: "已暂停"
        case .degraded: "暂不可用"
        default: nil
        }
    }
}
