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
    case modules, module, voice, tray, files, lyrics, windowManagement, windowRules, desktop
    case voiceArchive, screenshotArchive, fileArchive, memoArchive, tasksArchive, wordArchive, lyricReader
    case general, dimensions, displays, permissions, data, app, diagnostics
    var id: Self { self }
    var section: MainWindowSection {
        switch self {
        case .modules, .windowManagement, .windowRules, .desktop: .modules
        case .voiceArchive, .screenshotArchive, .fileArchive, .memoArchive, .tasksArchive, .wordArchive, .lyricReader: .library
        default: .settings
        }
    }
    var label: String {
        switch self {
        case .modules: "模块"
        case .module: "模块详情"
        case .voice: "语音"
        case .tray: "截图"
        case .files, .fileArchive: "文件"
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
    var navigationLabel: String { label }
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
        case .files, .fileArchive: "doc.on.doc"
        case .wordArchive: "character.book.closed"
        case .general: "gearshape"
        case .dimensions: "slider.horizontal.3"
        case .displays: "display"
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
        var taskScrollID: UUID?
    }
    private var destination: Destination
    private var history: [Destination] = []
    private var notebookBookmarks: [SettingsPage: NotebookBookmark] = [:]
    @ObservationIgnored let notebookEditorSession = NotebookTextEditor.Session()
    @ObservationIgnored let taskBoardSession = TaskBoardSession()
    #if canImport(NearpaneTray)
    let screenshotArchive = ScreenshotArchiveNavigationState()
    let fileArchive = FileArchiveNavigationState()
    #endif
    private var lastLibrary: Destination
    private var lastSettings = Destination(page: .general)
    @ObservationIgnored private let defaults: UserDefaults?
    private static let lastLibraryKey = "NearpaneLastLibraryPage"
    private var hasNavigated = false
    private let restoredLibrary: Bool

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
    public var backTitle: String? { history.last.map { title(for: $0) } }
    public var moduleID: String? {
        switch page {
        case .voice: BuiltinCatalog.voice
        case .tray: BuiltinCatalog.screenshots
        case .files: BuiltinCatalog.files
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
        restoredLibrary = restored?.section == .library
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
        guard !availablePages.contains(destination.page) else { return }
        let fallback: SettingsPage?
        if destination.page.section == .library || destination.page == .data {
            fallback = [.screenshotArchive, .memoArchive, .tasksArchive, .fileArchive, .voiceArchive, .wordArchive, .lyricReader]
                .first(where: availablePages.contains)
            // Keep the user's last content destination as a bookmark. With
            // zero available libraries the library still owns its empty state.
            if fallback == nil && destination.page.section == .library { return }
        } else {
            fallback = nil
        }
        history.removeAll()
        NotebookTextEditor.finishMarkedText()
        destination = Destination(page: fallback ?? (availablePages.contains(.general) ? .general : .modules))
    }
    /// Sidebar destinations replace the current location; contextual links keep it.
    func selectModule(_ id: String) {
        showModule(id)
        history.removeAll()
    }
    public func goBack() {
        guard let previous = history.popLast() else { return }
        NotebookTextEditor.finishMarkedText()
        destination = previous
        remember(previous)
        if previous.page.section == .library { notebookNavigationRevision &+= 1 }
    }
    private func navigate(_ next: Destination, rememberingOrigin: Bool = true) {
        hasNavigated = true
        if !rememberingOrigin { history.removeAll() }
        guard next != destination else {
            destination = next
            remember(next)
            return
        }
        if rememberingOrigin { history.append(destination) }
        NotebookTextEditor.finishMarkedText()
        destination = next
        remember(next)
    }
    private func remember(_ next: Destination) {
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
    func manageModule(_ id: String) { navigate(Destination(page: .modules, moduleID: id)) }
    public func prepareFirstOpen(currentModuleID: String?) {
        guard !hasNavigated else { return }
        hasNavigated = true
        guard !restoredLibrary, let currentModuleID else { return }
        let page = Self.contentPage(for: currentModuleID)
        guard page.section == .library else { return }
        navigate(Destination(page: page), rememberingOrigin: false)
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
    public func showFileArchive() { navigate(Destination(page: .fileArchive)) }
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
        guard page == .memoArchive || page == .tasksArchive else { return }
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
        case BuiltinCatalog.files: .fileArchive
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
        case BuiltinCatalog.files: navigate(Destination(page: .files))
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
        case BuiltinCatalog.voice: "语音"
        case BuiltinCatalog.screenshots: "截图板"
        case BuiltinCatalog.files: "文件板"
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
