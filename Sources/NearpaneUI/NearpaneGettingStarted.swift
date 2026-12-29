import Foundation
import NearpaneCore
import SwiftUI

/// Help is available offline in two languages. The rest of the app keeps its
/// existing labels, so English instructions include the actual Chinese controls.
enum GettingStartedLanguage {
    case chinese, english

    static func preferred(_ languages: [String] = Locale.preferredLanguages) -> Self {
        let language = languages.first?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        return language?.lowercased() == "en" ? .english : .chinese
    }

    func text(_ chinese: String, _ english: String) -> String {
        self == .english ? english : chinese
    }

    var pageTitle: String { text("使用帮助", "Getting started (使用帮助)") }
}

/// Guide actions only navigate. An unavailable module is always installed or
/// enabled by the user on its existing management row.
@MainActor
struct NearpaneGettingStarted: View {
    static let scrollAnchor = "nearpane-getting-started-top"
    let navigation: SettingsNavigation
    let canUseModule: (String) -> Bool
    var language = GettingStartedLanguage.preferred()

    enum Tool: String, CaseIterable, Identifiable {
        case notes, capture, music, tasks
        var id: String {
            switch self {
            case .notes: BuiltinCatalog.memo
            case .capture: BuiltinCatalog.screenshots
            case .music: BuiltinCatalog.lyrics
            case .tasks: BuiltinCatalog.tasks
            }
        }
        var name: String {
            switch self {
            case .notes: "记事本"
            case .capture: "截图板"
            case .music: "音乐板"
            case .tasks: "待办"
            }
        }
        var symbol: String {
            switch self {
            case .notes: "note.text"
            case .capture: "camera"
            case .music: "music.note"
            case .tasks: "checklist"
            }
        }
        func title(ready: Bool, language: GettingStartedLanguage) -> String {
            let english = switch self {
            case .notes: ready ? "Open notes" : "Manage notes"
            case .capture: ready ? "Screenshot settings" : "Manage screenshots"
            case .music: ready ? "Music settings" : "Manage music"
            case .tasks: ready ? "Open tasks" : "Manage tasks"
            }
            if language == .english { return english + " (" + name + ")" }
            guard ready else { return "管理" + name }
            switch self {
            case .notes, .tasks: return "打开" + name
            case .capture, .music: return name + "设置"
            }
        }
        @MainActor func open(in navigation: SettingsNavigation, ready: Bool) {
            if ready { navigation.showModule(id) }
            else { navigation.manageModule(id) }
        }
    }

    var body: some View {
        PreferenceGroup {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(language.text("从侧栏开始", "Start in the sidebar"))
                        .font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { navigation.dismissGettingStarted() } label: {
                        Text(language.text("收起帮助", "Hide help"))
                            .padding(.horizontal, 6).frame(minHeight: 28)
                    }
                    .buttonStyle(PreferenceActionStyle()).foregroundStyle(.secondary)
                    .accessibilityLabel(language.text("收起使用帮助，查看权限", "Skip help and view permissions"))
                    .accessibilityIdentifier("start-guide-dismiss")
                }
                Text(language.text("点记事本就能写，再点一次收起。拖动呈现板边缘可调整大小。",
                    "Click Notes to write, then click it again to close. Drag a board edge to resize."))
                action(.notes)
                Text(language.text("记笔记无需授权。使用其他功能时再按需开启权限。", "Notes needs no permissions. Allow other features as you use them."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 14)
            Divider()
            DisclosureGroup(language.text("使用与故障排查", "Tips and troubleshooting")) {
                VStack(alignment: .leading, spacing: 14) {
                    shortcutLayout
                    help
                }
                .padding(.top, 10)
            }
            .padding(.vertical, 14)
            .accessibilityIdentifier("start-guide-help")
        }
        .id(Self.scrollAnchor)
    }

    // Keep full bilingual labels on the narrowest window.
    var shortcutLayout: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { shortcuts }.fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 8) { shortcuts }
        }
    }

    private var shortcuts: some View {
        ForEach(Tool.allCases.filter { $0 != .notes }) { tool in
            action(tool)
        }
    }

    @ViewBuilder private var help: some View {
        topic(language.text("切换工具", "Switch tools"),
              language.text("点相机截图，点 × 取消。在「模块」中可把不常用的入口移到状态栏菜单。从菜单或按钮板都能切换工作板。播放音乐时，空闲侧栏会显示音乐板。",
                "Click the camera to capture and × to cancel. Move tools to the menu bar in Modules. Choose a tool from either the menu or the button strip to switch panels. Music appears during playback when the sidebar is idle."))
        topic(language.text("调整侧栏", "Adjust the sidebar"),
              language.text("在左右侧栏或全屏中，从按钮周围的留白上下拖动。拖动呈现板的内侧边缘可调大小。空间变窄时，在按钮板内滚动查看其余工具。",
                "Drag the space around a button up or down on a side dock or in full screen. Drag the inner edge to resize the panel. Scroll within a short button strip to reach other tools."))
        topic(language.text("语音板", "Voice board"),
              language.text("点收音键才开始录音。切板后右键点波形，选择「暂停收音」。取景时若看不到波形，右键点取景按钮板。复制时优先取选中文字，否则复制当前整段。",
                "Click the microphone to start recording. On another board, right-click the waveform and choose 暂停收音. If capture controls replace the waveform, right-click the capture toolbar instead. Copy takes the selection or the current paragraph."))
        topic(language.text("dot 对话", "Chat with dot"),
              language.text("在「设置 → 模块」中启用 Dot，点按钮板上的 Dot 进入对话。首次使用时按网页提示登录。网页使用麦克风后，收起会结束录音并关闭该页面。",
                "Turn on Dot in Settings → Modules (设置 → 模块), then click Dot on the button board. Sign in on the web if prompted. Hiding a page that has used the microphone stops recording and closes it."))
        topic(language.text("权限与附加", "Permissions and attachments"),
              language.text("辅助功能用于窗口避让和全屏识别，屏幕录制用于主动截图。浏览器与播放器分别授权。回到这里检查状态。网页附加不可用时，可以直接拖入图片。",
                "Accessibility (辅助功能) lets Nearpane adjust windows and detect full screen. Screen Recording (屏幕录制) enables capture. Approve browser and player access separately. Return here to check status. If a web attachment fails, drag the image into your draft."))
        topic(language.text("离线使用", "Work offline"),
              language.text("记事本和待办保存在本机。随应用提供的截图板和音乐板可在「模块」中离线恢复。停用保留本机历史。在线歌词和更新需要联网。",
                "Notes and tasks are stored on this Mac. In Modules, you can restore the bundled screenshot and music tools offline. Turning a tool off keeps its history. Online lyrics and updates need a connection."))
        topic(language.text("共享屏幕", "Share your screen"),
              language.text("共享前从 Nearpane 菜单选择「开始演示模式」，隐藏侧栏和主窗口。请自行检查其他应用和已经共享的画面。",
                "Before sharing, choose Start Presentation (开始演示模式) in the Nearpane menu to hide the sidebar and main window. Check other apps and anything already shared separately."))
        topic(language.text("保存与重装", "Back up, uninstall or reinstall"),
              language.text("请在「设置 → 数据与存储」备份。语音默认不备份，可另选已保存的文字或文字与原音，不含草稿和历史修订。正常退出后，在「应用程序」中将 Nearpane 移到废纸篓。移除应用会保留本机资料。重装时把官网安装包中的 Nearpane 拖回「应用程序」。",
                "Back up in 设置 → 数据与存储. Saved transcripts and audio are optional. Drafts and previous revisions are excluded. Quit normally and move Nearpane from Applications to the Trash. This leaves local data in place. To reinstall, drag Nearpane from the official download back into Applications."))
        topic(language.text("启动异常", "Trouble starting"),
              language.text("如果能打开「设置 → 关于与更新」，请查看「启动诊断」。无法启动时可从官网重新安装，保留现有数据目录。",
                "If Settings opens, choose 关于与更新 → 启动诊断. Otherwise reinstall from the official site, leaving your existing data folder intact."))
    }

    private func action(_ tool: Tool) -> some View {
        let label = tool.title(ready: canUseModule(tool.id), language: language)
        return Button {
            tool.open(in: navigation, ready: canUseModule(tool.id))
        } label: {
            Label { Text(label) } icon: { WorkbenchGlyph(.module(tool.id), size: 16, fallback: tool.symbol) }
                .font(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .padding(.horizontal, 6).contentShape(Rectangle())
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule)
        .accessibilityLabel(label)
        .accessibilityIdentifier("start-guide-" + tool.rawValue)
    }

    private func topic(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout.weight(.semibold))
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
