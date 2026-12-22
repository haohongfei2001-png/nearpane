import LyricCore
import AppKit
import SwiftUI

/// NSMenu lifecycle explicitly holds the hover surface open while the pointer is in the menu.
struct LyricSongMenu: NSViewRepresentable {
    @ObservedObject var model: LyricAppModel
    let dark: Bool
    let allowsManagement: Bool
    var onContentUse: () -> Void = {}
    func makeCoordinator() -> Coordinator { Coordinator(model: model, allowsManagement: allowsManagement, onContentUse: onContentUse) }
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.open(_:)))
        button.isBordered = false
        button.bezelStyle = .inline
        button.setButtonType(.momentaryPushIn)
        button.font = .systemFont(ofSize: 12, weight: .medium)
        button.alignment = .left
        button.cell?.lineBreakMode = .byTruncatingTail
        button.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 7, weight: .semibold))
        button.imagePosition = .imageTrailing
        button.imageScaling = .scaleProportionallyDown
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return button
    }
    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.onContentUse = onContentUse
        button.title = model.title
        button.isEnabled = model.snapshot.selection != nil
        button.contentTintColor = LyricPalette.primary(dark: dark)
        button.setAccessibilityLabel(LyricLocalization.text("歌曲菜单，\(model.title)", "Song menu, \(model.title)"))
        button.toolTip = LyricLocalization.text("歌曲操作", "Song actions")
    }
    @MainActor
    final class Coordinator: NSObject, NSMenuDelegate {
        // NSMenu tracks events while the player keeps publishing snapshots.
        // A command always belongs to the recording shown when it opened.
        private final class SongCommand: NSMenuItem {
            var selection: LyricDomain.Selection?
            var documentID: UUID?
        }
        let model: LyricAppModel
        var onContentUse: () -> Void
        let allowsManagement: Bool
        init(model: LyricAppModel, allowsManagement: Bool = true, onContentUse: @escaping () -> Void = {}) {
            self.model = model; self.allowsManagement = allowsManagement; self.onContentUse = onContentUse
        }
        @objc func open(_ sender: NSButton) {
            onContentUse()
            let menu = makeMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 3), in: sender)
        }
        func makeMenu() -> NSMenu {
            let menu = NSMenu()
            menu.delegate = self
            menu.autoenablesItems = false
            add(LyricLocalization.text("打开播放器", "Open player"), "player", to: menu, enabled: model.snapshot.player != nil)
            if allowsManagement {
                add(LyricLocalization.text("完整歌词", "Full lyrics"), "full", to: menu, enabled: model.snapshot.selection != nil)
            }
            menu.addItem(.separator())
            if model.document == nil && model.settings.onlineLyrics {
                add(LyricLocalization.text("重新查找歌词", "Retry lyric lookup"), "retry", to: menu, enabled: !model.isResolving)
            }
            if allowsManagement {
                if model.settings.onlineLyrics {
                    add(LyricLocalization.text("选择歌词版本…", "Choose lyric version…"), "versions", to: menu)
                }
                if model.canAdjustTiming {
                    add(LyricLocalization.text("时间校准…", "Adjust timing…"), "timing", to: menu)
                }
            }
            add(LyricLocalization.text("导入歌词…", "Import lyrics…"), "import", to: menu)
            if allowsManagement {
                add(LyricLocalization.text("查看来源…", "View source…"), "source", to: menu, enabled: model.document != nil)
            }
            add(LyricLocalization.text("歌词不对，停用这份歌词", "Wrong lyrics — stop using this version"), "reject", to: menu, enabled: model.canRejectCurrentLyrics)
            return menu
        }
        private func add(_ title: String, _ key: String, to menu: NSMenu, enabled: Bool = true) {
            let item = SongCommand(title: title, action: #selector(invoke(_:)), keyEquivalent: "")
            item.selection = model.snapshot.selection
            item.documentID = model.document?.id
            item.target = self; item.representedObject = key; item.isEnabled = enabled
            menu.addItem(item)
        }
        func menuWillOpen(_ menu: NSMenu) { model.songMenuIsOpen = true; model.setControlsVisible(true) }
        func menuDidClose(_ menu: NSMenu) { model.songMenuIsOpen = false }
        @objc private func invoke(_ item: NSMenuItem) {
            guard let command = item as? SongCommand, let key = command.representedObject as? String,
                  LyricAppModel.sameSession(command.selection, model.snapshot.selection) else { return }
            if ["reject", "source", "timing"].contains(key), command.documentID != model.document?.id { return }
            switch key {
            case "player": model.openPlayer()
            case "full" where allowsManagement: model.show(.fullLyrics)
            case "retry" where model.settings.onlineLyrics && model.document == nil && !model.isResolving: model.retryLyrics()
            case "versions" where allowsManagement: model.show(.candidates)
            case "timing" where allowsManagement && model.canAdjustTiming: model.show(.adjustment)
            case "import": model.importLyrics()
            case "source" where allowsManagement: model.show(.source)
            case "reject": model.rejectCurrentLyrics()
            default: break
            }
        }
    }
}
