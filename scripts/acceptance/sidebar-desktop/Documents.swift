import AppKit
import CryptoKit
import Foundation

// The document helper starts before the candidate. Only account for an
// already running side dock on the local Mac. Never fit to the candidate's
// response, or a bad frame could pass its own geometry check.
func documentArea(safe: CGRect, horizontal: Bool, existingDocks: [CGRect]) -> CGRect {
    let requested = CGRect(x: safe.minX + 28, y: safe.minY + (horizontal ? 228 : 28),
                           width: safe.width - (horizontal ? 56 : 300),
                           height: safe.height - (horizontal ? 256 : 56))
    var left = requested.minX, right = requested.maxX
    for frame in existingDocks where frame.intersects(safe) && frame.width < safe.width / 2 {
        if abs(frame.minX - safe.minX) <= 1 { left = max(left, ceil(frame.maxX + 8)) }
        if abs(frame.maxX - safe.maxX) <= 1 { right = min(right, floor(frame.minX - 8)) }
    }
    guard right - left >= 640 else { return requested }
    return CGRect(x: left, y: requested.minY, width: right - left, height: requested.height)
}

// Disposable native documents. These are real AppKit windows containing original
// fixture text, never a bitmap of an imagined application or a user's document.
final class Documents: NSObject, NSApplicationDelegate {
    let directory: URL
    var windows: [NSWindow] = []
    var timer: Timer?
    var previous = Data()
    var requestedFrames: [NSRect] = []
    private var initialDocks: [CGRect] = []
    private func localDockFrames() -> [CGRect] {
        guard localGallery, let top = NSScreen.screens.first?.frame.maxY,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
                as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard row[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.floatingWindow)),
                  let pid = row[kCGWindowOwnerPID as String] as? Int32,
                  NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.holdsnow.nearpane.alpha",
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: raw) else { return nil }
            return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
        }
    }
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
        guard NSApp.activationPolicy() == .regular else { fputs("Visual Documents is not a regular application.\n", stderr); exit(3) }
        initialDocks = localDockFrames()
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
        let count = min(16, max(1, command["count"] as? Int ?? 3))
        let dark = command["dark"] as? Bool ?? false
        let horizontal = ["bottom", "top"].contains(command["edge"] as? String ?? "right")
        let layout = command["layout"] as? String ?? "natural"
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        while windows.count > count { windows.removeLast().close() }
        while windows.count < count { windows.append(makeWindow(windows.count)) }
        let area = documentArea(safe: screen.visibleFrame, horizontal: horizontal, existingDocks: initialDocks)
        let groupSizes = command["groupSizes"] as? [Int]
        let frames: [NSRect]
        if let groups = groupSizes, !groups.isEmpty, groups.allSatisfy({ $0 > 0 }), groups.reduce(0, +) == count {
            frames = groups.flatMap { documentFrames(in: area, count: $0, layout: layout) }
        } else { frames = documentFrames(in: area, count: windows.count, layout: layout) }
        requestedFrames = frames.map(\.integral)
        // First ordering may reposition documents around the Stage Manager strip.
        // Place only these owned local windows after the system has ordered them.
        if localGallery { for window in windows.reversed() { window.orderFrontRegardless() } }
        for (index, window) in windows.enumerated() {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.setFrame(requestedFrames[index], display: true)
            if let scroll = window.contentView as? NSScrollView, let text = scroll.documentView as? NSTextView {
                text.backgroundColor = .textBackgroundColor; text.textColor = .textColor
            }
        }
        if !localGallery { for window in windows.reversed() { window.orderFrontRegardless() } }
        publish()
    }
    func documentFrames(in area: NSRect, count: Int, layout: String) -> [NSRect] {
        guard count > 0 else { return [] }
        // These change the actual owned NSWindow frames, not the thumbnail's
        // projection. They make full work-area and split-window density reviewable
        // without inventing a Space membership or dispatching another app's window.
        if (layout == "focused" || layout.hasPrefix("group-")), count == 1 { return [area] }
        if layout == "group-unequal", count == 2 {
            let gap: CGFloat = 16
            let width = (area.width - gap) * 0.64
            return [NSRect(x: area.minX, y: area.minY, width: width, height: area.height),
                    NSRect(x: area.minX + width + gap, y: area.minY, width: area.width - width - gap, height: area.height)]
        }
        if layout == "group-overlap", count == 2 {
            return [NSRect(x: area.minX + area.width * 0.12, y: area.minY + area.height * 0.08,
                           width: area.width * 0.60, height: area.height * 0.78),
                    NSRect(x: area.minX + area.width * 0.38, y: area.minY + area.height * 0.20,
                           width: area.width * 0.62, height: area.height * 0.80)]
        }
        if layout.hasPrefix("group-"), count == 3 {
            let gap: CGFloat = 16
            let width = (area.width - gap) / 2, height = (area.height - gap) / 2
            return [NSRect(x: area.minX, y: area.minY, width: width, height: area.height),
                    NSRect(x: area.minX + width + gap, y: area.minY + height + gap, width: width, height: height),
                    NSRect(x: area.minX + width + gap, y: area.minY, width: width, height: height)]
        }
        if layout.hasPrefix("group-"), count == 4 {
            let gap: CGFloat = 16
            let width = (area.width - gap) / 2, height = (area.height - gap) / 2
            return (0..<4).map { index in
                NSRect(x: area.minX + CGFloat(index % 2) * (width + gap),
                       y: area.maxY - height - CGFloat(index / 2) * (height + gap), width: width, height: height)
            }
        }
        if (layout == "paired" || layout.hasPrefix("group-")), count == 2 {
            let gap: CGFloat = 16
            let width = (area.width - gap) / 2
            return [NSRect(x: area.minX, y: area.minY, width: width, height: area.height),
                    NSRect(x: area.minX + width + gap, y: area.minY, width: width, height: area.height)]
        }
        let widths: [CGFloat] = [760, 740, 640]
        let heights: [CGFloat] = [740, 600, 300]
        if area.width >= 1_200, area.height >= 480 {
            // Keep the note readable on the left, with code and observations on the right.
            // Extra real windows expose their own title bars above each column's front document.
            let depths = (0..<3).map { max(0, (count - 1 - $0) / 3) }
            let columnsWidth = area.width - CGFloat(depths.max() ?? 0) * 12
            let leftWidth = min(widths[0], (columnsWidth - 40) * 0.51)
            let rightWidth = min(widths[1], columnsWidth - leftWidth - 40)
            let rightX = area.minX + leftWidth + 40
            let noteHeadroom = max(80, CGFloat(depths[0]) * 30)
            let noteHeight = min(heights[0], area.height - noteHeadroom)
            let thirdHeight = count >= 3 ? min(heights[2], area.height * 0.33) : 0
            let separator = count >= 3 ? 20 + CGFloat(depths[2]) * 30 : 0
            let codeHeadroom = CGFloat(depths[1]) * 30
            let codeHeight = min(heights[1], area.height - codeHeadroom - separator - thirdHeight)
            let codeY = area.maxY - codeHeadroom - codeHeight
            let thirdWidth = min(widths[2], rightWidth)
            let fronts = [
                NSRect(x: area.minX, y: area.maxY - noteHeadroom - noteHeight,
                       width: leftWidth, height: noteHeight),
                NSRect(x: rightX, y: codeY, width: rightWidth, height: codeHeight),
                NSRect(x: rightX + rightWidth - thirdWidth, y: codeY - separator - thirdHeight,
                       width: thirdWidth, height: thirdHeight)
            ]
            return (0..<count).map { index in
                let depth = CGFloat(index / 3)
                return fronts[index % 3].offsetBy(dx: depth * 12, dy: depth * 30)
            }
        }
        // Smaller desktops keep a natural cascade, with every real title still exposed.
        // The existing bottom-edge area reservation also bounds every window in this path.
        let width = max(1, area.width - CGFloat(count - 1) * 14)
        return (0..<count).map { index in
            let top = area.maxY - CGFloat(count - 1 - index) * 30
            let height = min(heights[index % 3], max(1, top - area.minY))
            return NSRect(x: area.minX + CGFloat(index) * 14, y: top - height,
                          width: min(widths[index % 3], width), height: height)
        }
    }
    func makeWindow(_ index: Int) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = titles[index % titles.count]
        window.tabbingMode = .disallowed
        // Stage Manager can park an inactive fixture in its thumbnail strip.
        // Only the disposable local gallery may join the current app set.
        // Ordinary-window studies and CI keep their native document behavior.
        if #available(macOS 15.0, *), localGallery {
            window.collectionBehavior = [.canJoinAllApplications]
        }
        window.isMovable = localGallery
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
        guard let mainTop = NSScreen.screens.first?.frame.maxY else { return }
        for window in windows {
            window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        }
        // The onscreen API guarantees front-to-back ordering. An all-window
        // inventory can describe the same windows without witnessing their stack.
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
        let ownRows = rows.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }
        func global(_ rect: NSRect) -> CGRect {
            CGRect(x: rect.minX, y: mainTop - rect.maxY, width: rect.width, height: rect.height)
        }
        func values(_ rect: CGRect) -> [String: CGFloat] {
            ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]
        }
        let records: [[String: Any]] = windows.enumerated().compactMap { index, window in
            let matches = ownRows.filter { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber }
            guard requestedFrames.indices.contains(index), window.isVisible, window.windowNumber > 0,
                  matches.count == 1, let row = matches.first,
                  row[kCGWindowIsOnscreen as String] as? Bool == true,
                  row[kCGWindowLayer as String] as? Int == 0,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: raw), frame.width > 0, frame.height > 0,
                  let scroll = window.contentView as? NSScrollView,
                  let text = scroll.documentView as? NSTextView else { return nil }
            let requested = global(requestedFrames[index]), appKit = global(window.frame)
            return ["number": window.windowNumber,
                    "dark": window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
                    "contentSHA256": SHA256.hash(data: Data(text.string.utf8)).map { String(format: "%02x", $0) }.joined(),
                    "frontToBack": rows.firstIndex { ($0[kCGWindowNumber as String] as? Int) == window.windowNumber } ?? 0,
                    "requestedFrame": values(requested), "appKitFrame": values(appKit), "frame": values(frame),
                    "geometryMatchesRequest": frame == requested && appKit == requested]
        }
        // setFrame updates AppKit before WindowServer necessarily publishes the
        // requested bounds. An existing CG row alone is not a ready new command.
        let ready = !windows.isEmpty && requestedFrames.count == windows.count && records.count == windows.count
            && records.allSatisfy { $0["geometryMatchesRequest"] as? Bool == true }
        let appKit: [[String: Any]] = windows.map { ["number": $0.windowNumber, "visible": $0.isVisible,
            "onActiveSpace": $0.isOnActiveSpace, "frame": NSStringFromRect($0.frame)] }
        let content: [String: Any] = ["pid": getpid(), "executable": Bundle.main.executableURL!.resolvingSymlinksInPath().path,
                                    "ready": ready, "expectedWindowCount": windows.count,
                                    "windowServerOwnRowCount": ownRows.count, "appKitWindows": appKit,
                                    "windowOrderSource": "CGWindowListCopyWindowInfo optionOnScreenOnly; documented front-to-back order",
                                    "command": (try? JSONSerialization.jsonObject(with: previous)) ?? [:],
                                    "geometryReadback": records,
                                    "windows": ready ? records : []]
        if let data = try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys, .prettyPrinted]) {
            try? data.write(to: directory.appendingPathComponent("windows.json"), options: .atomic)
        }
    }
}

guard CommandLine.arguments.count == 2 else { exit(2) }
let localGallery = ProcessInfo.processInfo.environment["NEARPANE_LOCAL_GALLERY"] == "1"
let app = NSApplication.shared
// DesktopPreviewOwner only admits ordinary applications, including in the local gallery.
if app.activationPolicy() != .regular { app.setActivationPolicy(.regular) }
let delegate = Documents(directory: URL(fileURLWithPath: CommandLine.arguments[1]))
app.delegate = delegate
app.run()
