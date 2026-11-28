import AppKit
import Foundation

// Disposable native documents. These are real AppKit windows containing original
// fixture text, never a bitmap of an imagined application or a user's document.
final class Documents: NSObject, NSApplicationDelegate {
    let directory: URL
    var windows: [NSWindow] = []
    var timer: Timer?
    var previous = Data()
    let titles = ["工作札记", "Layout.swift", "本周观察", "材料与边界", "阅读清单", "实验记录", "窗口关系", "明日计划"]
    let texts = [
        """
        留一点空间

        窗口之间，留一点清楚的关系。
        工作之外，留一点安静的余地。

        今天的观察

        把正在处理的材料放在眼前，让其他内容自然退到一旁。桌面不必承担所有提示，必要的信息能够随时找到就够了。

        记录一个想法，然后继续手上的事。

        接下来

        · 核对窗口的真实比例
        · 保留自然的文字层次
        · 在浅色和深色环境中逐一检查

        这些文字仅用于原生界面观察，保存于本次临时验收目录。
        """,
        """
        import Foundation

        struct WorkspaceLayout {
            let thickness: Double
            let displayRatio: Double
            let spacing: Double = 8

            var canvasWidth: Double {
                thickness - 16
            }

            var cardHeight: Double {
                canvasWidth / displayRatio + 16
            }

            func length(for spaces: Int) -> Double {
                guard spaces > 0 else { return 0 }
                return Double(spaces) * cardHeight
                    + Double(spaces - 1) * spacing
            }
        }

        // Native visual fixture. No user files are read.
        let layout = WorkspaceLayout(
            thickness: 240,
            displayRatio: 16.0 / 9.0
        )
        """,
        """
        一周的观察

        周一     建立清楚的内容层次
        周二     检查两种显示方向
        周三     核对真实窗口比例
        周四     减少无意义的空白
        周五     完成浅色与深色检查

        待整理

        01   语音按钮的边缘与对齐
        02   截图内容的原始宽高比
        03   空间缩略图的稳定尺寸
        04   工具在有限空间里的收纳

        备注

        只保留帮助工作的内容。
        """
    ]

    init(directory: URL) { self.directory = directory }
    func applicationDidFinishLaunching(_ notification: Notification) {
        update()
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.update() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func update() {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("command.json")),
              let command = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let screen = NSScreen.screens.first else { return }
        // AppKit can return a native window number before WindowServer publishes
        // its geometry. Re-read that handshake even when the command is unchanged.
        guard data != previous else { publish(); return }
        previous = data
        let count = min(8, max(1, command["count"] as? Int ?? 3))
        let dark = command["dark"] as? Bool ?? false
        let horizontal = command["edge"] as? String == "bottom"
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        while windows.count > count { windows.removeLast().close() }
        while windows.count < count { windows.append(makeWindow(windows.count)) }
        let safe = screen.visibleFrame
        let area = NSRect(x: safe.minX + 28, y: safe.minY + (horizontal ? 228 : 28),
                          width: safe.width - (horizontal ? 56 : 300), height: safe.height - (horizontal ? 256 : 56))
        for (index, window) in windows.enumerated() {
            let slot = index % 3
            let width = max(420, area.width * [0.68, 0.61, 0.47][slot])
            let height = max(300, area.height * [0.91, 0.79, 0.70][slot])
            let x = area.minX + (area.width - width) * [0.0, 1.0, 0.76][slot]
            let y = area.minY + (area.height - height) * [0.55, 0.9, 0.0][slot]
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.setFrame(NSRect(x: x, y: y, width: width, height: height).integral, display: true)
            if let scroll = window.contentView as? NSScrollView, let text = scroll.documentView as? NSTextView {
                text.backgroundColor = .textBackgroundColor; text.textColor = .textColor
            }
        }
        for window in windows.reversed() { window.orderFrontRegardless() }
        publish()
    }
    func makeWindow(_ index: Int) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = titles[index]
        window.tabbingMode = .disallowed
        window.isMovable = false
        let scroll = NSScrollView(frame: .zero)
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.borderType = .noBorder
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        text.isEditable = false; text.isSelectable = true
        text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]; text.textContainer?.widthTracksTextView = true
        text.textContainerInset = NSSize(width: index == 1 ? 26 : 36, height: 30)
        text.font = index == 1 ? .monospacedSystemFont(ofSize: 14, weight: .regular) : .systemFont(ofSize: 17)
        text.string = texts[index % texts.count]
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = index == 1 ? 4 : 8
        text.textStorage?.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.string.utf16.count))
        if index != 1, let first = text.string.firstIndex(of: "\n") {
            text.textStorage?.addAttribute(.font, value: NSFont.systemFont(ofSize: 29, weight: .semibold),
                range: NSRange(text.string.startIndex..<first, in: text.string))
        }
        scroll.documentView = text
        window.contentView = scroll
        return window
    }
    func publish() {
        let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
        let ownRows = rows.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
        let records: [[String: Any]] = windows.compactMap { window in
            window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded()
            let matches = ownRows.filter { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber }
            guard window.isVisible, window.windowNumber > 0, matches.count == 1, let row = matches.first,
                  row[kCGWindowIsOnscreen as String] as? Bool == true,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: raw), frame.width > 0, frame.height > 0 else { return nil }
            return ["number": window.windowNumber,
                    "frame": ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]]
        }
        let ready = !windows.isEmpty && records.count == windows.count
        let appKit: [[String: Any]] = windows.map { ["number": $0.windowNumber, "visible": $0.isVisible,
            "onActiveSpace": $0.isOnActiveSpace, "frame": NSStringFromRect($0.frame)] }
        let content: [String: Any] = ["pid": getpid(), "executable": Bundle.main.executableURL!.resolvingSymlinksInPath().path,
                                    "ready": ready, "expectedWindowCount": windows.count,
                                    "windowServerOwnRowCount": ownRows.count, "appKitWindows": appKit,
                                    "command": (try? JSONSerialization.jsonObject(with: previous)) ?? [:],
                                    "windows": ready ? records : []]
        if let data = try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys, .prettyPrinted]) {
            try? data.write(to: directory.appendingPathComponent("windows.json"), options: .atomic)
        }
    }
}

guard CommandLine.arguments.count == 2 else { exit(2) }
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = Documents(directory: URL(fileURLWithPath: CommandLine.arguments[1]))
app.delegate = delegate
app.run()
