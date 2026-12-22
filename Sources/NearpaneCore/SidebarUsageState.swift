import Foundation

/// Ephemeral domain facts, separate from installation, enabled state and saved
/// content. A restored document or a hovering pointer cannot activate a board.
public struct SidebarUsageState: Equatable, Sendable {
    public var voiceInUse: Bool
    public var trayHasContent: Bool
    public var trayInUse: Bool
    public var fileHasContent: Bool
    public var fileInUse: Bool
    public var activeTools: Set<String>

    public init(voiceInUse: Bool = false, trayHasContent: Bool = false,
                trayInUse: Bool = false, fileHasContent: Bool = false,
                fileInUse: Bool = false, activeTools: Set<String> = []) {
        self.voiceInUse = voiceInUse
        self.trayHasContent = trayHasContent
        self.trayInUse = trayInUse
        self.fileHasContent = fileHasContent
        self.fileInUse = fileInUse
        self.activeTools = activeTools
    }

    public func priority(of module: String) -> Int {
        switch module {
        case BuiltinCatalog.voice where voiceInUse: 1
        case BuiltinCatalog.screenshots where trayHasContent: 2
        case BuiltinCatalog.screenshots where trayInUse: 3
        case BuiltinCatalog.files where fileHasContent: 2
        case BuiltinCatalog.files where fileInUse: 3
        case BuiltinCatalog.desktop: 4
        default: activeTools.contains(module) ? 3 : 5
        }
    }
}
