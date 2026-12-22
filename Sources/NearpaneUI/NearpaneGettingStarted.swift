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
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(language.text("从侧栏开始", "Start in the sidebar"))
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(language.text("跳过", "Skip")) { navigation.dismissGettingStarted() }
                        .accessibilityLabel(language.text("收起使用帮助，查看权限", "Skip help and view permissions"))
                        .accessibilityIdentifier("start-guide-dismiss")
                }
                Text(language.text("点记事本就能写。要截图，先在「模块」中安装并启用截图板，再点侧栏相机。",
                    "Click 记事本 to write. To take a screenshot, install and enable 截图板 under 模块, then click the camera in the sidebar."))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actions }.fixedSize(horizontal: true, vertical: false)
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow { action(.notes); action(.capture) }
                        GridRow { action(.music); action(.tasks) }
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) { actions }
                }
                Text(language.text("按需开启下方权限。暂时跳过也能记笔记，以后可从「设置 → 关于与更新」重新打开「使用帮助」。",
                    "Grant only the permissions you need below. You can write notes without granting access. Reopen this guide from 设置 → 关于与更新 → 使用帮助."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
            DisclosureGroup(language.text("使用与故障排查", "Tips and troubleshooting")) {
                help
            }
            .accessibilityIdentifier("start-guide-help")
        }
    }

    @ViewBuilder private var help: some View {
        topic(language.text("切换工具", "Switch tools"),
              language.text("在「模块」中启用或停用工具。点侧栏按钮打开，再点一次收起。截图时点 × 取消。播放音乐时，空闲侧栏会显示音乐板。",
                "Turn tools on or off under 模块. Click a sidebar button to open a tool and click again to collapse it. Click × to cancel capture. Music appears during playback when the sidebar is idle."))
        topic(language.text("语音板", "Voice board"),
              language.text("打开语音板不会开始录音。点收音键开始，切到其他板时右键点波形即可暂停。点复制可取当前整段文字。",
                "Opening the voice board does not start recording. Click the microphone to begin. On another board, right-click the waveform to pause. Copy takes the whole current paragraph."))
        topic(language.text("dot 对话", "Chat with dot"),
              language.text("在「设置 → 通用」开启 dot 按钮。点按打开网页并登录，右键打开本地截图草稿。网页使用麦克风后，收起会结束录音并关闭该页面。",
                "Enable dot under 设置 → 通用. Click to sign in on the web, or right-click for a local screenshot draft. After granting microphone access, hiding the page stops recording and closes it."))
        topic(language.text("权限与附加", "Permissions and attachments"),
              language.text("辅助功能用于窗口避让和全屏识别，屏幕录制用于主动截图。浏览器与播放器分别授权。回到这里检查状态。网页附加不可用时，可以直接拖入图片。",
                "Accessibility (辅助功能) lets Nearpane adjust windows and detect full screen. Screen Recording (屏幕录制) enables capture. Approve browser and player access separately. Return here to check status. If a web attachment fails, drag the image into your draft."))
        topic(language.text("离线使用", "Work offline"),
              language.text("记事本和待办保存在本机。下载模块、查找在线歌词和更新需要联网。恢复网络后可重试，无需删除资料。",
                "Notes and tasks are stored on this Mac. Retry module downloads, online lyrics and updates after reconnecting. Keep your local data."))
        topic(language.text("共享屏幕", "Share your screen"),
              language.text("共享前从「设置 → 关于与更新」打开「演示模式」，隐藏侧栏和主窗口。请自行检查其他应用和已经共享的画面。",
                "Before sharing, choose 演示模式 in 设置 → 关于与更新 to hide the sidebar and main window. Check other apps and anything already shared separately."))
        topic(language.text("保存与重装", "Back up, uninstall or reinstall"),
              language.text("先在「设置 → 关于与更新」的「数据与存储」备份资料。此备份不含语音板录音和转写。正常退出后，在「应用程序」中将 Nearpane 移到废纸篓。移除应用会保留本机资料。重装时把官网安装包中的 Nearpane 拖回「应用程序」。",
                "Back up under 数据与存储 in 设置 → 关于与更新. Voice recordings and transcripts are excluded. Quit normally and move Nearpane from Applications to the Trash. This leaves local data in place. To reinstall, drag Nearpane from the official download back into Applications."))
        topic(language.text("启动异常", "Trouble starting"),
              language.text("如果能打开「设置 → 关于与更新」，请查看「启动诊断」。无法启动时可从官网重新安装，保留现有数据目录。",
                "If Settings opens, choose 关于与更新 → 启动诊断. Otherwise reinstall from the official site, leaving your existing data folder intact."))
    }

    private var actions: some View {
        ForEach(Tool.allCases) { tool in action(tool) }
    }

    private func action(_ tool: Tool) -> some View {
        let label = tool.title(ready: canUseModule(tool.id), language: language)
        return Button {
            tool.open(in: navigation, ready: canUseModule(tool.id))
        } label: {
            Label(label, systemImage: tool.symbol)
        }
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
