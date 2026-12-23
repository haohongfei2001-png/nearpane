import AppKit

/// Detect a read-only disk image or a Gatekeeper-translocated copy before creating
/// a profile or starting window management. Writable external installations work.
enum InstallationLocation {
    static func requiresCopy(_ url: URL) -> Bool {
        let readOnly = (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly
        return requiresCopy(path: url.standardizedFileURL.path, readOnly: readOnly)
    }

    static func requiresCopy(path: String, readOnly: Bool?) -> Bool {
        let translocated = (path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/"))
            && path.contains("/AppTranslocation/")
        return translocated || (readOnly == true && path.hasPrefix("/Volumes/"))
    }

    @MainActor static func explain() {
        let english = Locale.preferredLanguages.first?.hasPrefix("en") == true
        let alert = NSAlert()
        alert.messageText = english ? "Install Nearpane before opening it" : "请先安装 Nearpane"
        alert.informativeText = english
            ? "Drag Nearpane from the disk image to Applications, then open it there. Quit any older copy before replacing it. Your data is unchanged."
            : "请将安装磁盘中的 Nearpane 拖到「应用程序」，再从那里打开。替换旧版前请先正常退出。现有资料会保留。"
        alert.addButton(withTitle: english ? "Open Applications" : "打开「应用程序」")
        alert.addButton(withTitle: english ? "Quit" : "退出")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
        }
    }
}
