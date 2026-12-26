import Foundation

/// Product destinations describe user content, never implementation caches.
public enum ModuleLibraryKind: String, CaseIterable, Sendable {
    case voice, screenshots, notes, tasks, vocabulary
}

public struct ModuleCapabilities: Equatable, Sendable {
    public let sidebar: Bool
    public let settings: Bool
    public let library: ModuleLibraryKind?
    public init(sidebar: Bool = true, settings: Bool = true, library: ModuleLibraryKind? = nil) {
        self.sidebar = sidebar; self.settings = settings; self.library = library
    }
}

extension ModuleManifest {
    public var capabilities: ModuleCapabilities {
        switch id {
        case BuiltinCatalog.spaceManagement: .init(sidebar: false, settings: false)
        case BuiltinCatalog.voice: .init(library: .voice)
        case BuiltinCatalog.screenshots: .init(library: .screenshots)
        case BuiltinCatalog.memo: .init(library: .notes)
        case BuiltinCatalog.tasks: .init(library: .tasks)
        default: .init()
        }
    }

    public var summary: String {
        switch id {
        case BuiltinCatalog.voice: "随时表达，把连续讲话整理成自然段。"
        case BuiltinCatalog.screenshots: "收录截图，点按附加或拖入正在使用的应用。"
        case BuiltinCatalog.desktop: "在侧栏查看、切换和组合当前桌面的窗口。"
        case BuiltinCatalog.spaceManagement: "让窗口避开侧栏，两个窗口自动分屏。拖动相邻边缘调整比例，下次按相同顺序打开时沿用。"
        case BuiltinCatalog.lyrics: "播放时自动显示歌词，打开其他面板时让出位置。"
        case BuiltinCatalog.memo: "一本连续书写、自动保存的记事本。"
        case BuiltinCatalog.tasks: "直接添加和处理待办。"
        case BuiltinCatalog.clock: "查看当地或指定时区的时间。"
        default: name
        }
    }
}
