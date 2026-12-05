import AppKit

/// AppKit routes standard editing shortcuts through the main menu, including
/// when the focused editor lives in an accessory application's sidebar panel.
@MainActor public enum NativeEditingMenu {
    @discardableResult public static func install(on application: NSApplication) -> NSMenu {
        let main = application.mainMenu ?? NSMenu()
        if main.items.isEmpty {
            let applicationItem = NSMenuItem(title: "Nearpane", action: nil, keyEquivalent: "")
            let applicationMenu = NSMenu(title: "Nearpane")
            applicationMenu.addItem(withTitle: "退出 Nearpane", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            applicationItem.submenu = applicationMenu
            main.addItem(applicationItem)
        }
        let identifier = NSUserInterfaceItemIdentifier("nearpane.standard.edit")
        if !main.items.contains(where: { $0.identifier == identifier }) {
            let item = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
            item.identifier = identifier
            let edit = NSMenu(title: "编辑")
            edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
            let redo = edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
            redo.keyEquivalentModifierMask = [.command, .shift]
            edit.addItem(.separator())
            edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            edit.addItem(.separator())
            edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            // Nil targets and AppKit's automatic validation keep commands bound
            // to the real first responder and its native undo manager.
            item.submenu = edit
            main.addItem(item)
        }
        application.mainMenu = main
        return main
    }
}
