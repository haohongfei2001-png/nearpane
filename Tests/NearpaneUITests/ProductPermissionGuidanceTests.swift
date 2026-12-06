import AppKit
import SwiftUI
import Testing
@testable import NearpaneUI

@MainActor @Suite(.serialized)
struct ProductPermissionGuidanceTests {
    @Test func guideFitsMinimumMainWindowAndKeepsDismissOutsideScrollingList() async throws {
        _ = NSApplication.shared
        let permissions = ProductPermissions(read: { _ in .notGranted }, request: { _ in }, open: { _ in })
        let requirements = (0..<12).map { index in
            ProductPermissionRequirement(.automation("fixture.\(index)"), title: "测试播放器 \(index)",
                purpose: "读取当前歌曲并响应播放控制；这是用于验证滚动和窗口边界的权限说明。", modules: ["fixture"])
        }
        permissions.start { requirements }
        defer { permissions.stop() }
        await permissions.refresh()
        permissions.guide(moduleID: "fixture")
        for _ in 0..<100 where !permissions.isGuidancePresented { await Task.yield() }
        try #require(permissions.isGuidancePresented)

        // Use the same kind of content host as the product main window. An
        // inactive NSPanel can withdraw its AX tree even after orderFront.
        let panel = NSWindow(contentRect: .init(x: 40, y: 40, width: 740, height: 520),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let hosting = NSHostingView(rootView: Color.clear.frame(minWidth: 740, minHeight: 520)
            .modifier(ProductPermissionGuidanceOverlay(permissions: permissions))
            .environment(\.accessibilityEnabled, true)
            .transaction { $0.disablesAnimations = true })
        hosting.sizingOptions = []
        hosting.frame = .init(x: 0, y: 0, width: 740, height: 520)
        panel.contentView = hosting
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil; panel.close() }

        var nodes: [NSObject] = []
        var close: NSObject?
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        repeat {
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            nodes = accessibility(in: panel)
            close = nodes.first { identifier($0) == "product-permission-guidance-close" }
            if close != nil { break }
            try await Task.sleep(for: .milliseconds(30))
        } while ContinuousClock.now < deadline
        try export(hosting)
        #expect(panel.isVisible && permissions.isGuidancePresented)
        let rendered = nodes.map { [identifier($0), objectValue($0, "accessibilityRole") as? String,
            objectValue($0, "accessibilityLabel") as? String].compactMap { $0 }.joined(separator: ":") }
        let dismiss = try #require(close, "Visible guide AX nodes: \(rendered)")
        #expect(hosting.fittingSize.width <= 742 && hosting.fittingSize.height <= 522)
        let dismissFrame = accessibilityFrame(dismiss)
        let visible = panel.convertToScreen(hosting.bounds)
        #expect(!dismissFrame.isEmpty && visible.contains(dismissFrame))
        let scroll = try #require(nativeViews(hosting).compactMap { $0 as? NSScrollView }.first)
        let document = try #require(scroll.documentView)
        #expect(document.frame.height > scroll.contentSize.height)
        let scrollFrame = panel.convertToScreen(scroll.convert(scroll.bounds, to: nil))
        #expect(visible.contains(scrollFrame))
        #expect(!scrollFrame.intersects(dismissFrame))
        #expect(performPress(dismiss))
        for _ in 0..<100 where permissions.isGuidancePresented { await Task.yield() }
        #expect(!permissions.isGuidancePresented)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.height <= 522)
    }

    private func nativeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nativeViews) }

    private func accessibility(in window: NSWindow) -> [NSObject] {
        var pending: [AnyObject] = [window]
        if let content = window.contentView {
            pending.append(content)
            // SwiftUI can expose an overlay child through semantic hit testing
            // without listing it in AXChildren. This is the existing native
            // render suite's discovery path; no coordinate input is dispatched.
            for view in nativeViews(content) where view === content || view.accessibilityRole() == .group {
                let visible = view.visibleRect.intersection(view.bounds)
                for y in stride(from: visible.minY + 12, to: visible.maxY, by: 24) {
                    for x in stride(from: visible.minX + 12, to: visible.maxX, by: 24) {
                        let point = window.convertPoint(toScreen: view.convert(.init(x: x, y: y), to: nil))
                        if let hit = view.accessibilityHitTest(point) { pending.append(hit as AnyObject) }
                    }
                }
            }
        }
        var visited = Set<ObjectIdentifier>()
        var nodes: [NSObject] = []
        while let object = pending.popLast(), visited.count < 2_400 {
            guard !(object is NSApplication), visited.insert(ObjectIdentifier(object)).inserted,
                  let node = object as? NSObject else { continue }
            if let owner = node as? NSWindow, owner !== window { continue }
            if let owner = objectValue(node, "accessibilityWindow"), (owner as AnyObject) !== window { continue }
            nodes.append(node)
            if let view = node as? NSView { pending.append(contentsOf: view.subviews) }
            for (name, attribute) in [("accessibilityChildren", "AXChildren"), ("accessibilityContents", "AXContents"),
                                     ("accessibilityVisibleChildren", "AXVisibleChildren"),
                                     ("accessibilityChildrenInNavigationOrder", "AXChildrenInNavigationOrder")] {
                let children = objectValue(node, name) as? [Any]
                    ?? legacyValue(node, attribute) as? [Any] ?? []
                pending.append(contentsOf: children.prefix(512).map { $0 as AnyObject })
            }
        }
        return nodes
    }

    private func identifier(_ object: NSObject) -> String? {
        (object as? any NSAccessibilityProtocol)?.accessibilityIdentifier()
            ?? objectValue(object, "accessibilityIdentifier") as? String
            ?? legacyValue(object, "AXIdentifier") as? String
    }

    private func objectValue(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector)?.takeUnretainedValue()
    }

    private func legacyValue(_ object: NSObject, _ name: String) -> Any? {
        let selector = NSSelectorFromString("accessibilityAttributeValue:")
        guard object.responds(to: selector) else { return nil }
        return object.perform(selector, with: name)?.takeUnretainedValue()
    }

    private func accessibilityFrame(_ object: NSObject) -> CGRect {
        if let accessible = object as? any NSAccessibilityProtocol { return accessible.accessibilityFrame() }
        let selector = NSSelectorFromString("accessibilityFrame")
        guard object.responds(to: selector) else { return .zero }
        typealias FrameMethod = @convention(c) (AnyObject, Selector) -> CGRect
        let method = unsafeBitCast(object.method(for: selector), to: FrameMethod.self)
        return method(object, selector)
    }

    private func performPress(_ object: NSObject) -> Bool {
        if let accessible = object as? any NSAccessibilityProtocol { return accessible.accessibilityPerformPress() }
        let selector = NSSelectorFromString("accessibilityPerformPress")
        guard object.responds(to: selector) else { return false }
        typealias PressMethod = @convention(c) (AnyObject, Selector) -> Bool
        let method = unsafeBitCast(object.method(for: selector), to: PressMethod.self)
        return method(object, selector)
    }

    private func export(_ view: NSView) throws {
        guard let directory = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] else { return }
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let bytes = try #require(bitmap.representation(using: .png, properties: [:]))
        try bytes.write(to: root.appendingPathComponent("permission-guidance-minimum-window.png"))
    }
}
